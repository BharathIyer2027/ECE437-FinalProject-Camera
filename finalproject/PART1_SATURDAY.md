# Part 1 bench sequence

Read section 24 of [the learning notes](FINAL_PROJECT_LEARNING_NOTES.md) for the design and formulas. These are instructions for measurements still to be performed, not measured results.

On a new lab computer, first follow [README.md](README.md) to install Python dependencies and the matching FrontPanel SDK. Open PowerShell in this project folder and select the installed Python directly. The development PC disables `.ps1` scripts, so these commands do not depend on `run.ps1` or change execution policy:

```powershell
$projectPython = Join-Path $PWD '.venv\Scripts\python.exe'
if ($env:FINAL_PROJECT_PYTHON) { $projectPython = $env:FINAL_PROJECT_PYTHON }
elseif (-not (Test-Path -LiteralPath $projectPython)) {
    $projectPython = Join-Path $env:USERPROFILE '.cache\codex-runtimes\codex-primary-runtime\dependencies\python\python.exe'
}
& $projectPython part1.py --help
```

This machine's local `.pythondeps` packages were installed for Python 3.12. If choosing a different Python version, use packages built for that version; do not reuse incompatible native NumPy binaries.

1. Add **Artix-7 device support** to Vivado 2022.2 using an administrator session. Target must be `xc7a75tfgg484-1`. Do not build for another FPGA to bypass the check.
2. Run `& $projectPython verify.py`, then `& $projectPython build.py --check`. Retained RTL results are listed in learning notes section 24.10. Add `--rtl` to verification after HDL changes or to reproduce the full suite; vendor-primitives integration simulation can take tens of minutes on this machine.
3. Build both modes: `& $projectPython build.py --build parallel` and `& $projectPython build.py --build lvds`. Each creates a separate `build/<mode>/<run>/bitfile/` folder. Read timing, DRC, CDC and pin reports. The LVDS input-delay envelope is provisional; verify it against the actual sensor/board timing before treating a timing pass as physical signoff.
4. **The Windows FrontPanel Python SDK is not installed on this machine** (the offline `import ok` check failed). Obtain it through the [official Pins portal](https://pins.opalkelly.com/downloads) or the [FrontPanel Platform development-kit workflow](https://docs.opalkelly.com/fpplatform/frontpanel-sdk/). Use the classic `ok` binding, which this project reuses; the current SDK documents Python 3.11+ support. Install the vendor wheel from its local `API/Python` folder using `pip install --no-index --find-links <sdk>/API/Python ok`, with the same Python used by this project. Do not install an unrelated public package just because it is named `ok`. For older SDKs, set `OK_API_PATH` to the compatible module/DLL folder. The launcher uses Python 3.12; `FINAL_PROJECT_PYTHON` can select another compatible interpreter. See the [official Python binding instructions](https://docs.opalkelly.com/fpsdk/frontpanel-api/programming-languages/python-api/).
5. Connect the XEM7310 with a USB 3 SuperSpeed cable. Confirm the camera/board variant, bank 34 supply and differential termination from the schematic before powering/using the high-speed interface. Set the actual lens/focus and target lighting.

In PowerShell, set these to the **new successful build outputs**, not old lab bitfiles:

```powershell
$lvdsBit = 'build/lvds/YOUR_SUCCESSFUL_RUN/bitfile/SensorBoard_Top_lvds.bit'
$parallelBit = 'build/parallel/YOUR_SUCCESSFUL_RUN/bitfile/SensorBoard_Top.bit'
```

Every hardware command configures the FPGA anew, uses a new output directory and fails on transport/receiver errors. A failed receiver session must be reloaded, not merely retrained during acquisition.

## Eye and full-frame throughput

```powershell
& $projectPython part1.py eye --bitfile $lvdsBit --clock 25 --out measurements/eye25
& $projectPython part1.py eye --bitfile $lvdsBit --clock 40 --out measurements/eye40
& $projectPython part1.py bench --bitfile $lvdsBit --clock 40 --calibration measurements/eye40/eye.json --seconds 30 --batch 16 --exposure-ms 0.1 --out measurements/benchmark
```

Inspect every lane's error counts, window width, center and margins in `eye.json` and `eye.png`. Scan-limited edges are lower bounds, not fully measured eye boundaries. Save actual board/clock observations. `benchmark.json` must say at least 350 delivered fps for at least 30 seconds at 648x488; `frames.csv` records full sequences/gaps and `batches.csv` records hardware counters. Do not use a synthetic plot or simulated rate as this evidence.

## Same static scene, both interfaces

Use a textured, stationary scene. Keep target, lens, focus, illumination and gain settings unchanged. The two captures use different clock rates, but request the same physical exposure duration and save actual quantized timing.

```powershell
& $projectPython part1.py capture --bitfile $parallelBit --clock 25 --exposure-ms 1 --note 'REPLACE: static scene, lighting, focus and lens' --out measurements/parallel_scene
& $projectPython part1.py capture --bitfile $lvdsBit --clock 40 --calibration measurements/eye40/eye.json --exposure-ms 1 --note 'REPLACE: same unchanged scene' --out measurements/lvds_scene
& $projectPython part1.py compare measurements/parallel_scene/frame.npy measurements/lvds_scene/frame.npy --out measurements/correlation
```

Inspect orientation, seams, row/column correspondence and Pearson correlation. The comparison does not search for a flip/rotation/shift that could hide a receiver mapping bug. A uniform white image is useful for characterization but a poor correlation target.

## Uniform target, exposure sweep and dark pair

Choose a fixed white target, constant illumination and fixed focus/gain. Measure target illuminance with the lux meter and record the lens f-number. Preview captures to choose a minimum exposure and a maximum just beyond saturation. The numbers below are examples, **not a claim that your setup saturates at 20 ms**.

```powershell
& $projectPython part1.py sweep --bitfile $lvdsBit --clock 40 --calibration measurements/eye40/eye.json --min-ms 0.01 --max-ms 20 --steps 15 --note 'REPLACE: white target, measured lux, lamp, lens/f-number, focus, gain, temperature' --out measurements/light
```

Cap the lens physically; leave gain and other camera settings unchanged. Use the same shortest exposure:

```powershell
& $projectPython part1.py dark --bitfile $lvdsBit --clock 40 --calibration measurements/eye40/eye.json --min-ms 0.01 --note 'Lens capped; REPLACE: temperature/setup observations' --out measurements/dark
& $projectPython part1.py analyze measurements/light/pairs.npz measurements/dark/pairs.npz --out measurements/analysis
```

Each exposure saves two consecutive raw frames after discarding two startup frames. `pairs.npz` is checkpointed after every completed pair. Read `analysis.json` and `measurements.csv`, then inspect all three plots. Check pair drift, fit residuals, clipping, shot-limited fit points and agreement between dark-pair noise and the variance-fit intercept. If too few points qualify, collect a better sweep or supply justified `--fit-low` and `--fit-high` fractions; never choose bounds only to force a desired gain.

Copy `optics.example.json` to a measurement folder, fill measured lux and actual lens values, and replace/justify the optical assumptions and uncertainties. Then rerun analysis into a new folder with `--optics measurements/optics.json`. Null lux is intentionally rejected. QE is an order-of-magnitude broadband estimate, not a calibrated spectral measurement.

The supplied CMV300 v2.1 section 1.3 lists 20 ke- full well, 20 e- RMS dark noise, 0.2 DN/e- at recommended 12-bit gain, and 60 dB DR. Compare your measured numbers and explain gain, illumination, temperature and spectral differences. Use the appropriate actual sensor revision for the final comparison.

## Upload evidence

Submit the working Verilog and Python source files separately as requested by the assignment, plus raw data, JSON/CSV records and plots. Include eye scan, throughput/drop evidence, both scene images/correlation and the characterization analysis. Keep vendor IP/build dependencies available for rebuilding. Full Part 1 is complete only after the board build and measured acceptance/characterization evidence exist.
