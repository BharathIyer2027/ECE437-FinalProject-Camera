# FPGA lab handoff — Part 2 motor/tracking

This handoff describes what is in the published source and the checks required before loading it. A source commit or passing simulation is not a bitstream or a hardware result.

## What the published commit contains

The `main` branch of `https://github.com/BharathIyer2027/ECE437-FinalProject-Camera` contains the project source under `finalproject/`, including Part 1 capture, Part 2A sensors/timeline, Part 2B motor control and host tracking, constraints, build scripts, simulations and documentation. The Part 2B RTL is included. The commit does **not** contain a newly built Part 2 bitstream or evidence of a successful target-device route. Do not use a Part 1 bitstream to test the new motor endpoints.

The host-side tests, offline verifier, motor simulation and 12 current RTL suites passed on December 7, 2026. The full LVDS system test was interrupted before its PASS marker. No new target Vivado route or physical camera/motor test was completed in this environment.

## 1. Get the exact source and record its identity

In PowerShell, from a short path to avoid Windows path-length issues:

```powershell
git clone --config core.longpaths=true --single-branch --branch main `
  https://github.com/BharathIyer2027/ECE437-FinalProject-Camera.git C:\ece437-camera
cd C:\ece437-camera\finalproject
git rev-parse --short HEAD
git status --short --branch
```

The initial published source snapshot was `bd0e1b5`; documentation commits may make `main` newer. Record the actual hash used for the lab build and include it in every test log.

## 2. Check dependencies and digital regressions

Use Python compatible with the lab's Opal Kelly FrontPanel SDK. Install the vendor Python binding from the SDK supplied for that computer; it is not the same thing as the included FrontPanel Vivado IP.

```powershell
python --version
python .\build.py --check
python .\build.py --sim motor
python -m unittest tests.test_part2_tracking_motor
python .\verify.py
```

`--check` verifies build inputs and vendor IP availability. `--sim motor` checks the motor controller's digital behavior. `verify.py` runs the offline Python checks. None of these commands checks the actual board timing, motor wiring, optical tracking, eye margin, or frame rate.

If the full simulation run is too long, at minimum preserve its output and run the focused commands above; do not describe skipped suites as passing.

## 3. Build a fresh Part 2 LVDS bitstream

Use the lab's supported Vivado installation with the `xc7a75tfgg484-1` device family/package installed and the correct FrontPanel IP repository. If auto-detection fails, set paths for that machine:

```powershell
$env:VIVADO_ROOT = 'C:\Xilinx\Vivado\2022.2'
$env:FRONTPANEL_IP_REPO = 'C:\PATH\TO\FrontPanel-Vivado-IP-Dist-v1.0.6'
python .\build.py --check
python .\build.py --build lvds
```

Replace the example IP path with the lab's actual repository root. Run `--build lvds` from this checked-out source. Use only the bitfile created by that successful run. The build script gates export on nonnegative routed setup and hold slack and the severe-DRC check; keep those checks enabled.

### Timing result that needs special attention

The earlier LVDS route reported a **-4.807 ns setup slack** in the 80 MHz `pix_clk` deskew path and a **-2.347 ns hold slack** on the serial input path from `CVM300_Out2_P` through IBUFDS/IDELAYE2 to ISERDESE2. The deskew arithmetic was subsequently simplified, but no fresh routed report is available here to establish that the setup path is fixed. The input-delay envelope of ±0.600 ns is provisional and was not measured from the camera/board.

If the build rejects timing, stop and save the timestamped `build\lvds\...` directory. Inspect `post_route_timing.rpt`, `check_timing.rpt`, `post_route_drc.rpt`, `post_route_cdc.rpt`, and any unconstrained-path report. Record setup and hold separately. Do not load a stale bitfile, change the clock period to force a pass, or suppress the timing gate. A successful route still does not establish a calibrated camera eye or stable motor tracking.

## 4. Confirm the eye scan before image testing

After a fresh build passes, program only that generated bitfile and run the existing camera initialization/calibration workflow. Save the eye-scan JSON and report all five lane widths in taps and picoseconds, selected centers, and left/right margins. Repeat at the intended 40 MHz camera configuration. A passing word-align simulation does not establish an electrical eye.

Use the Part 1 lab procedure for a short image acquisition first. Confirm sensor ID, image dimensions, line/frame status, no unexpected drops, and stable image contents before enabling the motor. Keep the bitfile hash, eye scan, timing reports, camera settings and acquisition output together.

## 5. Verify the motor interface with the mechanism safe

The adapted interface uses FrontPanel wire-ins WI0B–WI0D, wire-out WO38–WO3B and trigger A5. WI0B bit 0 arms, bit 1 sets DIR, bit 3 selects continuous mode, and bits 17:8 hold duty in permille (0–1000). WI0C supplies a finite burst duration in 0.1 ms ticks; WI0D supplies the 32-bit camera capture ID. A5 event signature is `0xEC420105`. Motor PWM is generated in the FPGA; the RTL bench verifies digital gating/watchdog behavior, not electrical Pmod operation.

Before power is applied, confirm the PMOD A1/A2/A7/A8 connections against the board and motor-driver pinout, motor-driver supply/current limits, common ground, and safe mechanical travel with the lab supervisor. Keep the mechanism unloaded or restrained. Check the enable output is low after configuration and test the watchdog/safe-off path before optical tracking.

Begin with a brief, low-duty, finite command and verify actual EN, DIR and motor motion. Do not begin closed-loop operation until direction polarity and safe movement are known. Then run tracking for short intervals, inspect the recorded frame IDs and A5 events, and stop immediately if motion is reversed, oscillatory, or uncontrolled. Closed-loop stability, latency, and long-duration behavior need real motor/camera evidence.

## 6. Run the Part 2B tracking test

Use the tracking entry point only after image capture and a controlled motor test work. Supply a fresh eye calibration and choose a bright target with adequate contrast. For example, adapt the lab's actual ROI and output directory:

```powershell
python .\part2.py acquire --help
python .\part2.py acquire --bitfile $lvdsBit --video --clock 40 `
  --calibration .\measurements\eye_scan.json --seconds 31 --track `
  --roi 0,0,648,488 --threshold 400 --min-contrast 180 --deadband 8 `
  --out .\measurements\tracking_trial
```

Only add `--motor` after confirming the low-level direction and enable wiring with a short, controlled command. Use a physical emergency stop and keep a hand on power. Analyze the saved trial with the tracking-analysis command shown by `python .\part2.py --help`; retain the raw frames, tracking log, sensor/event records, command line and source/bitfile hashes.

The final demonstration requirement is at least 350 **delivered hardware frames per second** for 30 seconds at 648×488, with drop count. Do not infer that result from simulation or a short test. The project also requires measured lane eye widths/margins, parallel/LVDS image correlation, exposure linearity, SNR/crossover, photon-transfer conversion gain/read noise, dynamic range and QE with measured optical inputs.

## What to send back if a check fails

Send the source commit hash, exact command, complete error, new build directory name, and relevant reports/logs. For motor issues, include a photo or wiring diagram, motor-driver supply/current details, measured EN/DIR pins, captured A5 event words, and whether the image detector selected the intended target. Keep the original files; they are evidence needed to distinguish RTL, constraints, wiring and calibration problems.
