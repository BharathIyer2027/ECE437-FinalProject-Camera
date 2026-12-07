#!/usr/bin/env python3
"""Part 1 acquisition and analysis. Run --help; see learning notes section 24."""
import argparse
import csv
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import sys
import time

ROOT=Path(__file__).resolve().parent
os.environ.setdefault("MPLCONFIGDIR",str(ROOT/"build/matplotlib_cache"))
sys.path.insert(0,str(ROOT/"python"))
if (ROOT/".pythondeps").is_dir():
    sys.path.insert(0,str(ROOT/".pythondeps"))
import numpy as np
from part1_camera import Part1Camera,scan_eye
from part1_analysis import characterize,compare_images


def save_json(path,value):
    Path(path).write_text(json.dumps(value,indent=2,allow_nan=False)+"\n",encoding="utf-8")


def session(args):
    cam=Part1Camera(args.bitfile,clock40=args.clock==40)
    try:
        if cam.lvds and args.command!="eye":
            if not args.calibration:
                raise ValueError("Run eye first; provide its eye.json using --calibration")
            cam.load_calibration(args.calibration)
        return cam
    except BaseException:
        cam.shutdown();raise


def hardware(args):
    if args.command in ("capture","bench") and (not np.isfinite(args.exposure_ms) or args.exposure_ms<=0):
        raise ValueError("Exposure must be finite and positive")
    if args.command=="bench" and (not np.isfinite(args.seconds) or not 30<=args.seconds<120 or not 1<=args.batch<=64):
        raise ValueError("Benchmark duration must be 30..<120 seconds; batch must be 1..64")
    if args.command=="eye" and not .001<=args.dwell<=1:
        raise ValueError("Eye dwell must be between 1 ms and 1 s")
    if args.command in ("sweep","dark") and (not np.isfinite(args.min_ms) or args.min_ms<=0):
        raise ValueError("Minimum exposure must be positive and finite")
    if args.command=="sweep" and (args.steps<5 or not np.isfinite(args.max_ms) or args.max_ms<=args.min_ms):
        raise ValueError("Sweep needs >=5 steps and maximum exposure above minimum; aim for 15")
    out=Path(args.out);out.mkdir(parents=True,exist_ok=False)
    report={"command":args.command,"started_utc":datetime.now(timezone.utc).isoformat(),
            "hardware_evidence":False,"completed":False,"arguments":vars(args)}
    save_json(out/"run.json",report)
    cam=None
    try:
        if args.command in ("sweep","dark"):
            exposures=[args.min_ms] if args.command=="dark" else np.geomspace(args.min_ms,args.max_ms,args.steps).tolist()
            aa=[];bb=[];actual=[];pairs=[];identity=None;gains=None
            for requested in exposures:
                # Fresh configuration makes the exposure-to-frame association
                # unambiguous. This is intentionally slower than a benchmark.
                cam=session(args);current_identity=cam.identity()
                current_gains={str(r):cam.spi_read(r)[0] for r in (80,100,101,102,103)}
                if identity is not None and (identity!=current_identity or gains!=current_gains):
                    raise RuntimeError("Camera identity or gain changed during sweep")
                identity=current_identity;gains=current_gains
                exp=cam.exposure(requested);cam.start()
                cam.frame();cam.frame()  # two startup frames discarded
                a,ma=cam.frame();b,mb=cam.frame()
                if mb["gap_before"]!=0:
                    raise RuntimeError("Exposure pair is not consecutive")
                aa.append(a);bb.append(b);actual.append(exp["actual_ms"])
                pairs.append({"exposure":exp,"a":ma,"b":mb})
                meta={"hardware_evidence":True,"synthetic":False,"identity":identity,
                      "gain_registers":gains,"pairs":pairs,"scene_note":args.note,
                      "kind":args.command,"created_utc":report["started_utc"]}
                # Save after every complete pair so an interrupted sweep retains raw data.
                np.savez_compressed(out/"pairs.npz",a=np.stack(aa),b=np.stack(bb),exposure_ms=np.array(actual),metadata=json.dumps(meta))
                print(f"Saved pair {len(aa)}/{len(exposures)} at {exp['actual_ms']:.6g} ms",flush=True)
                cam.shutdown();cam=None
            if len(set(actual))!=len(actual):
                raise ValueError("Exposure rounding produced duplicates; increase spacing and repeat sweep")
            report.update(hardware_evidence=True,identity=identity,pairs=len(aa))
        else:
            cam=session(args);report.update(hardware_evidence=True,identity=cam.identity(),usb_speed=cam.usb_speed())
            if args.command=="eye":
                result=scan_eye(cam,dwell=args.dwell)
                save_json(out/"eye.json",result)
                import matplotlib
                matplotlib.use("Agg")
                import matplotlib.pyplot as plt
                fig,ax=plt.subplots(figsize=(10,4),layout="constrained")
                for lane in result["lanes"]:
                    ax.plot([s["tap"] for s in lane["samples"]],
                            [s["errors"]/max(1,s["checked"]) if s["measurement_valid"] else float("nan")
                             for s in lane["samples"]],".-",label=f"lane {lane['lane']}")
                ax.set(xlabel="IDELAY tap (nominal 78.125 ps/tap)",ylabel="Training word error fraction",
                       title=f"Measured eye scan at {args.clock} MHz CLK_IN (invalid samples omitted)")
                ax.legend();fig.savefig(out/"eye.png",dpi=160);plt.close(fig)
                if not result["passed"]:raise RuntimeError("Eye scan failed width/readback/live verification; inspect eye.json")
                report["passed"]=True
            elif args.command=="capture":
                exp=cam.exposure(args.exposure_ms);cam.start();cam.frame();cam.frame()
                frame,meta=cam.frame()
                np.save(out/"frame.npy",frame)
                save_json(out/"frame.json",{"identity":cam.identity(),"exposure":exp,"metadata":meta,"scene_note":args.note,"hardware_evidence":True})
                import matplotlib
                matplotlib.use("Agg")
                import matplotlib.pyplot as plt
                plt.imsave(out/"frame.png",frame,cmap="gray",vmin=0,vmax=4095 if cam.lvds else 1023)
            elif args.command=="bench":
                if args.seconds<30 or args.clock!=40 or not cam.lvds:
                    raise ValueError("Acceptance benchmark requires LVDS, 40 MHz and >=30 seconds")
                if cam.usb_speed()!=3:raise RuntimeError("Benchmark requires a USB 3 SuperSpeed connection")
                clock_words=cam.wire_out(0x27)
                if not 39200<=clock_words<=40800:
                    raise RuntimeError(f"Returned word clock is not near 40 MHz: {clock_words} words/ms")
                exp=cam.exposure(args.exposure_ms);cam.start(streaming=True)
                cam.stream(args.batch)  # excluded warm-up
                initial=cam.ring_status();started=time.perf_counter();records=[];batches=[];count=0
                first_sequence=None;last_raw=None
                while time.perf_counter()-started<args.seconds:
                    raw,meta=cam.stream(args.batch)
                    elapsed=time.perf_counter()-started
                    if first_sequence is None:
                        first_sequence=meta[0]["sequence"];meta[0]["gap_before"]=0
                    count+=len(meta);records.extend(meta);last_raw=raw[-1].copy()
                    st=cam.ring_status()
                    batches.append({"elapsed_s":elapsed,"frames_delivered":count,"frames_stored_counter":st["frames_stored"],
                                    "frames_dropped_counter":st["frames_dropped"],"sensor_period_us":st["frame_period_us"]})
                elapsed=time.perf_counter()-started
                final=cam.ring_status()
                gaps=sum(m["gap_before"] for m in records)
                stats={"duration_s":elapsed,"delivered_frames":count,"delivered_fps":count/elapsed,
                       "padded_usb_mb_s":count*475136/elapsed/1e6,"pixel_payload_mb_s":count*474336/elapsed/1e6,
                       "sequence_gaps_between_delivered_frames":gaps,"first_sequence":first_sequence,"last_sequence":records[-1]["sequence"],
                       "ring_drop_counter_delta":(final["frames_dropped"]-initial["frames_dropped"])&0xFFFF,
                       "counter_window_note":"Counter snapshots bracket host reads; boundary frames in the three-slot ring/pipe can differ from the delivered sequence window.",
                       "clock_words_per_ms":clock_words,"exposure":exp,"passed":count/elapsed>=350,"hardware_evidence":True}
                # Counter16 wraps at >65535 events: 30 s at <=~500fps is unambiguous.
                if elapsed>120:raise RuntimeError("Benchmark too long for unambiguous 16-bit total counter delta")
                np.save(out/"last_frame.npy",cam.unpack_frame(last_raw,488))
                save_json(out/"benchmark.json",stats)
                for name,data in (("frames",records),("batches",batches)):
                    with (out/(name+".csv")).open("w",newline="") as f:
                        writer=csv.DictWriter(f,fieldnames=list(data[0]));writer.writeheader();writer.writerows(data)
                report.update(stats)
                if not stats["passed"]:raise RuntimeError(f"Measured {stats['delivered_fps']:.2f} fps, below 350")
        report["completed"]=True
    except BaseException as exc:
        report["error"]=f"{type(exc).__name__}: {exc}"
        raise
    finally:
        if cam is not None:cam.shutdown()
        save_json(out/"run.json",report)
    print(f"Saved {args.command} results: {out}")


def synthetic(output):
    """Deterministic analysis fixture, prominently labelled everywhere."""
    out=Path(output);out.mkdir(parents=True,exist_ok=False)
    rng=np.random.default_rng(437);exp=np.geomspace(.05,25,15);gain=4.0;read_dn=3.0
    shape=(100,100);fixed=rng.normal(0,.01,shape)
    aa=[];bb=[]
    for ms in exp:
        signal=ms*200*(1+fixed)
        def frame():return np.clip(np.round(64+rng.poisson(signal*gain)/gain+rng.normal(0,read_dn,shape)),0,4095).astype(np.uint16)
        aa.append(frame());bb.append(frame())
    identity={"lvds":True,"serial":"SYNTHETIC-NO-BOARD","clock_hz":40000000,"rows":100,"cols":100}
    meta={"hardware_evidence":False,"synthetic":True,"identity":identity,"gain_registers":{},"known_gain_e_per_dn":gain,"known_read_noise_dn":read_dn}
    np.savez_compressed(out/"light.npz",a=aa,b=bb,exposure_ms=exp,metadata=json.dumps(meta))
    da=np.round(64+rng.normal(0,read_dn,shape)).astype(np.uint16);db=np.round(64+rng.normal(0,read_dn,shape)).astype(np.uint16)
    np.savez_compressed(out/"dark.npz",a=[da],b=[db],exposure_ms=[exp[0]],metadata=json.dumps(meta))
    optics=dict(lux=100,reflectance=.9,transmission=.8,f_number=2.8,
                efficacy_lm_w=300,wavelength_nm=550,pixel_um=7.4,
                relative_uncertainty={"lux":.1,"efficacy_lm_w":.5})
    report=characterize(out/"light.npz",out/"dark.npz",out/"analysis",optics=optics)
    if abs(report["photon_transfer"]["gain_e_per_dn"]/gain-1)>.15:raise AssertionError("Synthetic gain recovery failed")
    if abs(report["dark"]["temporal_noise_dn"]/read_dn-1)>.08:raise AssertionError("Synthetic read noise recovery failed")
    if not np.isfinite(report["qe"]["relative_standard_uncertainty"]):raise AssertionError("QE uncertainty propagation failed")
    print("SYNTHETIC analysis test passed; these are not camera measurements")


def main():
    p=argparse.ArgumentParser(description=__doc__)
    sub=p.add_subparsers(dest="command",required=True)
    for name in ("eye","capture","bench","sweep","dark"):
        q=sub.add_parser(name);q.add_argument("--bitfile",required=True);q.add_argument("--clock",type=int,choices=(25,40),default=40)
        q.add_argument("--calibration");q.add_argument("--out",required=True)
        if name=="eye":q.add_argument("--dwell",type=float,default=.01)
        elif name in ("capture","bench"):
            q.add_argument("--exposure-ms",type=float,default=.1)
            if name=="bench":q.add_argument("--seconds",type=float,default=30);q.add_argument("--batch",type=int,default=16)
            else:q.add_argument("--note",required=True,help="Static scene, light, focus, lens and settings")
        else:
            q.add_argument("--min-ms",type=float,required=True);q.add_argument("--note",required=True,help="Light: uniform target, lux, focus/gain; dark: lens capped")
            if name=="sweep":q.add_argument("--max-ms",type=float,required=True);q.add_argument("--steps",type=int,default=15)
    q=sub.add_parser("analyze");q.add_argument("light");q.add_argument("dark");q.add_argument("--out",required=True)
    q.add_argument("--optics",help="JSON with measured lux and explicit optical assumptions/uncertainties")
    q.add_argument("--fit-low",type=float,default=.10);q.add_argument("--fit-high",type=float,default=.70)
    q=sub.add_parser("compare");q.add_argument("parallel");q.add_argument("lvds");q.add_argument("--out",required=True)
    q=sub.add_parser("synthetic");q.add_argument("--out",required=True)
    args=p.parse_args()
    if args.command=="analyze":
        optics=json.loads(Path(args.optics).read_text()) if args.optics else None
        report=characterize(args.light,args.dark,args.out,optics,args.fit_low,args.fit_high)
        print(json.dumps({k:report[k] for k in ("read_noise_e","full_well_e","dynamic_range_db","peak_snr_db")},indent=2))
    elif args.command=="compare":print(json.dumps(compare_images(np.load(args.parallel),np.load(args.lvds),args.out),indent=2))
    elif args.command=="synthetic":synthetic(args.out)
    else:hardware(args)


if __name__=="__main__":
    try:main()
    except Exception as exc:
        print(f"ERROR: {exc}",file=sys.stderr);sys.exit(1)
