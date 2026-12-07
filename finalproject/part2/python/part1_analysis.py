"""Offline Part 1 measurements. Inputs are saved pairs, never invented camera data."""
import csv
import json
from pathlib import Path
import numpy as np


def roi(frame, size=100):
    frame = np.asarray(frame, dtype=np.float64)
    if frame.ndim != 2 or min(frame.shape) < size or not np.isfinite(frame).all():
        raise ValueError("Expected a finite image at least 100x100")
    y, x = ((n-size)//2 for n in frame.shape)
    return frame[y:y+size, x:x+size]


def pair_stats(a, b):
    a, b = roi(a), roi(b)
    if a.shape != b.shape:
        raise ValueError("Pair geometry mismatch")
    average = (a+b)/2
    return {"mean_dn": float(average.mean()),
            "temporal_noise_dn": float(np.std(a-b, ddof=1)/np.sqrt(2)),
            "spatial_spread_dn": float(np.std(average, ddof=1)),
            "pair_drift_dn": float(a.mean()-b.mean())}


def linear_fit(x, y):
    x, y = np.asarray(x), np.asarray(y)
    if len(x) < 3 or np.ptp(x) <= 0:
        raise ValueError("Fit needs at least three distinct x values")
    slope, intercept = np.polyfit(x, y, 1)
    predicted = slope*x+intercept
    ss = np.sum((y-y.mean())**2)
    residual = y-predicted
    slope_se = np.sqrt(np.sum(residual**2)/(len(x)-2)/np.sum((x-x.mean())**2))
    return {"slope": float(slope), "intercept": float(intercept),
            "r_squared": float(1-np.sum(residual**2)/ss) if ss else None,
            "slope_standard_error": float(slope_se), "n": len(x)}


def qe_estimate(signal_dn, gain, seconds, optics):
    """Lambertian target + on-axis thin-lens estimate; not a spectral QE measurement."""
    required = ("lux", "reflectance", "transmission", "f_number", "efficacy_lm_w", "wavelength_nm", "pixel_um")
    if any(k not in optics or optics[k] is None or not np.isfinite(optics[k]) or optics[k] <= 0 for k in required):
        raise ValueError("QE requires positive lux, reflectance, transmission, f-number, efficacy, wavelength, pixel size")
    if optics["reflectance"] > 1 or optics["transmission"] > 1:
        raise ValueError("Reflectance and transmission must be <= 1")
    target_luminance = optics["lux"]*optics["reflectance"]/np.pi
    image_lux = np.pi*target_luminance*optics["transmission"]/(4*optics["f_number"]**2)
    watts_m2 = image_lux/optics["efficacy_lm_w"]
    photon_energy = 6.62607015e-34*299792458/(optics["wavelength_nm"]*1e-9)
    photons = watts_m2*(optics["pixel_um"]*1e-6)**2*seconds/photon_energy
    efficiency = signal_dn*gain/photons
    uncertainty = optics.get("relative_uncertainty", {})
    # f-number enters squared; other listed factors enter to first power.
    relative = np.sqrt(sum((float(v)*(2 if k in ("f_number", "pixel_um") else 1))**2
                           for k, v in uncertainty.items())) if uncertainty else None
    return {"qe": float(efficiency), "electrons": float(signal_dn*gain),
            "photons_per_pixel": float(photons), "image_illuminance_lux": float(image_lux),
            "relative_standard_uncertainty": None if relative is None else float(relative),
            "assumptions": optics, "plausible_0_to_1": bool(0 < efficiency <= 1),
            "interpretation": "Order-of-magnitude broadband estimate; spectrum, vignetting and lens geometry may dominate."}


def characterize(light_path, dark_path, output, optics=None, fit_low=0.10, fit_high=0.70):
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    output = Path(output); output.mkdir(parents=True, exist_ok=False)
    with np.load(light_path, allow_pickle=False) as light, np.load(dark_path, allow_pickle=False) as dark:
        a, b, exposure = light["a"], light["b"], light["exposure_ms"]
        metadata = json.loads(str(light["metadata"]))
        dark_meta = json.loads(str(dark["metadata"]))
        da, db = dark["a"][0], dark["b"][0]
        dark_exposure = float(dark["exposure_ms"][0])
    if a.shape != b.shape or a.ndim != 3 or len(a) != len(exposure):
        raise ValueError("Light dataset must have matching N x rows x columns pairs")
    if len(a) < 5 or not np.all(np.diff(exposure) > 0):
        raise ValueError("Need >=5 strictly increasing exposure times; aim for 15")
    if not np.isfinite(exposure).all() or np.min(exposure)<=0:
        raise ValueError("Exposure times must be finite and positive")
    if da.shape!=a.shape[1:] or db.shape!=a.shape[1:]:
        raise ValueError("Dark/light image geometry mismatch")
    if not np.isclose(dark_exposure,float(exposure[0]),rtol=1e-6,atol=1e-9):
        raise ValueError("Dark pair must use the shortest light-sweep exposure")
    for field in ("identity", "gain_registers"):
        if metadata.get(field) != dark_meta.get(field):
            raise ValueError(f"Light/dark {field} mismatch; use identical configuration")
    if not 0 <= fit_low < fit_high <= 1:
        raise ValueError("Fit fractions must satisfy 0 <= low < high <= 1")
    max_dn = 4095 if metadata["identity"]["lvds"] else 1023
    if np.min(a) < 0 or np.max(a) > max_dn or np.min(b) < 0 or np.max(b) > max_dn:
        raise ValueError("Light values outside declared ADC range")
    dark_stats = pair_stats(da, db)
    results = []
    for aa, bb, ms in zip(a, b, exposure):
        st = pair_stats(aa, bb)
        st.update(exposure_ms=float(ms), signal_dn=st["mean_dn"]-dark_stats["mean_dn"],
                  clipped_fraction=float(np.mean(np.concatenate((roi(aa).ravel(),roi(bb).ravel())) >= max_dn-1)))
        st["variance_dn2"] = st["temporal_noise_dn"]**2
        st["snr"] = st["signal_dn"]/st["temporal_noise_dn"] if st["temporal_noise_dn"] > 0 else 0
        results.append(st)
    col = lambda k: np.array([r[k] for r in results])
    mean, signal, noise, variance = (col(k) for k in ("mean_dn", "signal_dn", "temporal_noise_dn", "variance_dn2"))
    unclipped = (col("clipped_fraction") < .01) & (mean < .95*max_dn)
    linear_mask = unclipped & (signal > 3*dark_stats["temporal_noise_dn"])
    fit = linear_fit(exposure[linear_mask], mean[linear_mask])
    residual = mean-(fit["slope"]*exposure+fit["intercept"])
    indices = np.flatnonzero(linear_mask)
    worst = indices[np.argmax(abs(residual[indices]))]
    gain_mask = unclipped & (signal >= fit_low*max_dn) & (signal <= fit_high*max_dn)
    # Shot-limited points must exceed twice the independently measured dark variance.
    gain_mask &= variance > 2*dark_stats["temporal_noise_dn"]**2
    ptc = linear_fit(signal[gain_mask], variance[gain_mask])
    if ptc["slope"] <= 0:
        raise ValueError("Nonpositive photon-transfer slope; check sweep, lighting, gain, and fit region")
    gain = 1/ptc["slope"]
    read_dn = dark_stats["temporal_noise_dn"]
    saturation = np.flatnonzero(~unclipped)
    full_well_dn = float(signal[saturation[0]]) if len(saturation) else None
    peak_i = np.flatnonzero(unclipped & (signal > 0))[np.argmax(col("snr")[unclipped & (signal > 0)])]
    report = {"hardware_evidence": bool(metadata.get("hardware_evidence") and dark_meta.get("hardware_evidence")),
              "synthetic": bool(metadata.get("synthetic",False) or dark_meta.get("synthetic",False)),
              "roi": "central 100x100", "adc_max_dn": max_dn, "dark": dark_stats,
              "linearity": {**fit, "indices": indices.tolist(), "max_deviation_percent_fullscale": float(abs(residual[worst])/max_dn*100),
                            "max_deviation_exposure_ms": float(exposure[worst])},
              "photon_transfer": {**ptc, "indices": np.flatnonzero(gain_mask).tolist(), "gain_e_per_dn": float(gain),
                  "gain_standard_error": float(ptc["slope_standard_error"]/ptc["slope"]**2),
                  "read_noise_from_intercept_dn": float(np.sqrt(ptc["intercept"])) if ptc["intercept"] >= 0 else None,
                  "intercept_note": "Negative intercept is reported, never silently clamped into a valid read-noise estimate."},
              "read_noise_e": float(read_dn*gain), "full_well_dn": full_well_dn,
              "full_well_e": full_well_dn*gain if full_well_dn is not None else None,
              "saturation_exposure_ms": float(exposure[saturation[0]]) if len(saturation) else None,
              "dynamic_range_ratio": full_well_dn/read_dn if full_well_dn is not None and read_dn > 0 else None,
              "peak_snr": float(col("snr")[peak_i]), "peak_snr_db": float(20*np.log10(col("snr")[peak_i])),
              "peak_snr_exposure_ms": float(exposure[peak_i]),
              "read_shot_crossover_dn": float(read_dn**2*gain),
              "input_metadata": metadata,
              "datasheet_reference": {"source":"ExternalFiles/Lab9_SensorBoard_CMV300/SensorBoard_CMV300/datasheets/CMV300.pdf, v2.1 section 1.3",
                  "full_well_e":20000,"dark_noise_e_rms":20,"conversion_dn_per_e":0.2,"dynamic_range_db":60,
                  "note":"Reference specifications at recommended conditions; measured gain/spectrum/temperature may differ."},
              "limitations": ["Two frames per exposure provide one spatial estimate of temporal variance.",
                  "Pair mean drift indicates illumination drift; inspect before accepting fit.",
                  "Clipping may be ADC saturation rather than physical pixel full well.",
                  "Shortest-exposure dark includes quantization and may differ from long-exposure dark current.",
                  "Compare fitted/dark read noise, inspect residuals and choose shot-limited fit bounds explicitly."]}
    dr=report["dynamic_range_ratio"]
    report["dynamic_range_db"] = float(20*np.log10(dr)) if dr else None
    if optics:
        pick = np.flatnonzero(gain_mask)[len(np.flatnonzero(gain_mask))//2]
        qe_optics=dict(optics)
        uncertainty=dict(optics.get("relative_uncertainty",{}))
        uncertainty.setdefault("gain",float(ptc["slope_standard_error"]/ptc["slope"]))
        uncertainty.setdefault("signal",float(noise[pick]/np.sqrt(20000)/signal[pick]))
        clock_hz=metadata["identity"].get("clock_hz")
        if clock_hz:
            uncertainty.setdefault("exposure",float(325/clock_hz/np.sqrt(12)/(exposure[pick]*1e-3)))
        qe_optics["relative_uncertainty"]=uncertainty
        report["qe"] = qe_estimate(signal[pick], gain, exposure[pick]*1e-3, qe_optics)
        report["qe"]["exposure_ms"] = float(exposure[pick])
    title = "SYNTHETIC TEST — not camera measurements" if report["synthetic"] else "CMV300 measurements"
    fig, ax = plt.subplots(figsize=(9,5),layout="constrained")
    ax.errorbar(exposure, mean, yerr=noise, fmt="o",label="pair mean ± temporal noise")
    ax.plot(exposure,fit["slope"]*exposure+fit["intercept"],label="unclipped linear fit")
    ax.plot(exposure,col("spatial_spread_dn"),"s--",label="spatial spread of pair mean")
    ax.set(xlabel="Exposure (ms)",ylabel="DN",title=title);ax.legend();ax.grid(alpha=.2)
    fig.savefig(output/"linearity.png",dpi=160);plt.close(fig)
    fig,ax=plt.subplots(figsize=(8,5),layout="constrained")
    good=(signal>0)&(col("snr")>0)
    ax.loglog(signal[good],col("snr")[good],"o-",label="measured SNR")
    xx=np.geomspace(max(signal[good].min(),.01),signal[good].max(),100)
    ax.loglog(xx,xx/np.sqrt(read_dn**2+xx/gain),"--",label="read + shot noise model")
    ax.axvline(report["read_shot_crossover_dn"],color="gray",label="read/shot equality")
    ax.set(xlabel="Dark-subtracted mean (DN)",ylabel="SNR (ratio)",title=title);ax.legend();ax.grid(alpha=.2)
    fig.savefig(output/"snr.png",dpi=160);plt.close(fig)
    fig,ax=plt.subplots(figsize=(8,5),layout="constrained")
    ax.plot(signal,variance,"o",label="all pairs");ax.plot(signal[gain_mask],variance[gain_mask],"s",label="fit points")
    ax.plot(signal,ptc["slope"]*signal+ptc["intercept"],label="variance fit")
    ax.axhline(read_dn**2,color="gray",label="dark variance")
    ax.set(xlabel="Dark-subtracted mean (DN)",ylabel="Temporal variance (DN²)",title=title);ax.legend();ax.grid(alpha=.2)
    fig.savefig(output/"photon_transfer.png",dpi=160);plt.close(fig)
    (output/"analysis.json").write_text(json.dumps(report,indent=2,allow_nan=False)+"\n")
    with (output/"measurements.csv").open("w",newline="") as f:
        writer=csv.DictWriter(f,fieldnames=list(results[0]));writer.writeheader();writer.writerows(results)
    return report


def compare_images(parallel, lvds, output):
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    p,l=np.asarray(parallel,dtype=float),np.asarray(lvds,dtype=float)
    if p.shape!=l.shape or p.ndim!=2 or min(p.shape)<100:
        raise ValueError("Matching raster images of at least 100x100 required")
    if not np.isfinite(p).all() or not np.isfinite(l).all() or np.std(p)==0 or np.std(l)==0:
        raise ValueError("Correlation requires finite nonconstant images; use a textured static scene")
    output=Path(output);output.mkdir(parents=True,exist_ok=False)
    fit=linear_fit(p.ravel(),l.ravel())
    result={"pearson_r":float(np.corrcoef(p.ravel(),l.ravel())[0,1]),
            "affine_lvds_from_parallel":fit,"shape":list(p.shape),
            "alignment":"same raster coordinates; no rotation, flip or shift search"}
    fig,axs=plt.subplots(1,3,figsize=(13,4),layout="constrained")
    axs[0].imshow(p,cmap="gray");axs[0].set_title("Parallel");axs[1].imshow(l,cmap="gray");axs[1].set_title("LVDS")
    axs[2].plot(p.ravel()[::31],l.ravel()[::31],".",ms=1);axs[2].set(xlabel="Parallel DN",ylabel="LVDS DN",title=f"Pearson r = {result['pearson_r']:.6f}")
    fig.savefig(output/"correlation.png",dpi=160);plt.close(fig)
    (output/"correlation.json").write_text(json.dumps(result,indent=2)+"\n")
    return result
