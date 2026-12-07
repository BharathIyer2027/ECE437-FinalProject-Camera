# ECE437 final project

**Part 2 implementation:** two-bus sensor scheduling/telemetry, camera frame markers, and a Part 2B DC-motor PWM/watchdog controller with host target tracking are implemented and focused-simulated. The controller follows the PWM/EN/DIR pattern and host tracking approach in the newly supplied friend ZIP; this verifies digital behavior only. Start with the [Part 2 lab guide](docs/PART2_LAB_GUIDE.md), [interface](docs/PART2_INTERFACE.md), [checklist](PART2_CHECKLIST.md), and [Part 2 folder](part2/README.md). Physical wiring, motor response, tracking quality, target-board build/timing, and Part 1 LVDS timing closure remain to be tested.

Start with [the nine-item demo walkthrough](FINAL_PROJECT_LEARNING_NOTES.md#25-nine-item-demo-walkthrough-november-28-2026), then follow [the lab checklist](PART1_SATURDAY.md). Detailed implementation and verification are in learning notes section 24.

Part 1 source and offline tests are implemented. Both full-frame LVDS integration and the parallel regression passed. **The actual Part 1 bitstream/timing reports, measured eye, 30-second throughput/drop test, cross-port images and camera characterization still require board evidence in this checkout. You report that a recent committed version generated a bitstream and is being tested.**

**Part 1 status reported December 5:** you said a recent committed version produced a bitstream and that you are testing it. Its exact commit, hash and routed timing reports were not supplied, so this Part 2 source's correspondence to that build cannot be verified. It keeps the timing/DRC export guards. Treat a Part 2 build as unverified until the target Artix-7 build passes and the full report is inspected.

## Get the lab copy

From a short local parent directory (for example `C:\ece437-work`), clone the repository's main branch:

```text
git clone --config core.longpaths=true --single-branch --branch main https://github.com/shl1411/ECE437.git
cd ECE437/finalproject
```

If you already have the repository, check `git status` and preserve lab changes, then run `git switch main; git pull --ff-only origin main` and enter `finalproject`. Windows long-path support may be needed for the nested vendor references; a short checkout path helps.

## Python on a new Windows lab computer

Python 3.12 is the tested version. Install/use a Python version compatible with the lab computer's FrontPanel binding. The commands below use a virtual environment directly, so PowerShell script activation is unnecessary.

```powershell
py -3.12 -m venv .venv
$projectPython = Join-Path $PWD '.venv\Scripts\python.exe'
& $projectPython -m pip install -r python/requirements.txt
$env:FINAL_PROJECT_PYTHON = $projectPython
& $projectPython verify.py
& $projectPython part1.py --help
```

If the Python launcher `py` is absent, invoke the installed Python executable explicitly for the first command. On Linux/macOS, use `python3 -m venv .venv`, `.venv/bin/python -m pip install -r python/requirements.txt`, and `.venv/bin/python verify.py` instead. The same Python entry points work across platforms; native SDK/FPGA tools must match the machine.

## FPGA and FrontPanel setup

1. Install/use Vivado with **Artix-7 `xc7a75tfgg484-1`** support. The development PC's Vivado 2022.2 lacks that device package; confirm the lab installation independently. Set `VIVADO_ROOT` to the Vivado version directory if automatic discovery fails.
2. Install the **vendor FrontPanel Python SDK and USB driver** for the lab computer's OS, Python version and architecture. Use the vendor's classic `ok` binding. A platform-specific native SDK is intentionally not bundled. See [the official Python instructions](https://docs.opalkelly.com/fpsdk/frontpanel-api/programming-languages/python-api/). Install the vendor wheel from its local SDK folder, for example:

   ```powershell
   & $projectPython -m pip install --no-index --find-links 'C:\PATH_TO_SDK\API\Python' ok
   & $projectPython -c "import ok; print('FrontPanel Python binding available')"
   ```

   Replace the example SDK path. Do not install an unrelated public PyPI package named `ok`. Older bindings may require `OK_API_PATH` to point to their module/DLL directory. Test SDK import with the same interpreter used for acquisition.
3. Run the prerequisite check and build both camera variants:

   ```powershell
   & $projectPython build.py --check
   & $projectPython build.py --build parallel
   & $projectPython build.py --build lvds
   ```

4. Inspect each build's timing, DRC, CDC and pin reports. The LVDS input-delay constraints are provisional until qualified against the sensor/board. Then use the **new build outputs** with the commands in [PART1_SATURDAY.md](PART1_SATURDAY.md).

The included Lab 9 FrontPanel **Vivado IP sources** and MIG configuration are FPGA build inputs; they are different from the host computer's native Python SDK. Required simulation models and lab reference sources are included under `ExternalFiles/` at the paths expected by `build.py`. No sibling checkout, submodule initialization or copy from this development PC is required.

## What is included

- `hdl/`, `constraints/`, `vivado/`: final-project RTL, pin/timing constraints and build integration.
- `python/`, `part1.py`: SPI/USB helpers, LVDS calibration/acquisition and characterization tools.
- `sim/`, `tests/`, `verify.py`: reproducible RTL and offline Python checks. `verify.py --rtl` reruns all RTL suites and can take tens of minutes.
- `FINAL_PROJECT_LEARNING_NOTES.md`, `PART1_SATURDAY.md`: study guide, evidence and bench procedure.
- `LVDS_DEBUG_NOTES.md`: current LVDS timing/calibration status, test results and lab diagnostic commands.
- `ExternalFiles/` and root PDFs/slides: original source/reference material, retaining existing paths.
- `evidence/`: selected original test logs/results and explicitly synthetic analysis fixtures. See its README for the mapping from historical `build/...` paths.
- `SOURCE_MANIFEST.json`: SHA256 inventory of the published project files, excluding itself, generated build products and machine-specific dependencies.

Build caches, old bitstreams, nested Git clones, local Python installs and native SDK binaries are excluded. New builds go into ignored `build/`; lab data goes into ignored `measurements/`. Keep measured data backed up, and deliberately add the selected results for submission when ready. The inherited `ExternalFiles` code is reference material; edit the working root `hdl/` and `python/`.
