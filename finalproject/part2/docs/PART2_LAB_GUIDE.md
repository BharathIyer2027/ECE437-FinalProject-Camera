# Part 2 implementation: lab commands and evidence

This branch implements two-bus sensor scheduling/telemetry, explicit capture EOF-to-ring-delivery associations, a DC motor PWM controller adapted from the supplied friend ZIP, and optional frame-based tracking. The PMOD A pins follow the existing Lab 8 XEM7310 package mapping, but physical header/cable/channel continuity and motor polarity must be checked before power. The focused motor bench and host tests pass; they do not establish target Part 2 bitstream timing or physical motion. Vivado 2022.2 is installed, but this machine lacks the target Artix-7 part package.

Run commands from the `finalproject` directory on branch `part2/sensor-foundation`. Until that branch is published, these instructions describe the local worktree. Use a separate checkout from the Part 1 lab-debug source if comparing builds.

## Build and regression

```powershell
$env:VIVADO_ROOT = 'C:\Xilinx\Vivado\2022.2'
$env:FRONTPANEL_IP_REPO = (Resolve-Path '.\ExternalFiles\opalkelly\ip_repos\FrontPanel-Vivado-IP-Dist-v1.0.6\FrontPanel-Subsystem-v1.0.6').Path
python -m pip install -r .\python\requirements.txt
python .\build.py --check
python .\build.py --sim
python .\verify.py
if ($LASTEXITCODE -ne 0) { throw 'Offline verification failed; stop here.' }
python .\build.py --build parallel
if ($LASTEXITCODE -ne 0) { throw 'Parallel build failed; stop here.' }
$parallelRun = Get-ChildItem -LiteralPath .\build\parallel -Directory | Sort-Object Name -Descending | Select-Object -First 1
$parallelResult = Get-Content -LiteralPath (Join-Path $parallelRun.FullName 'result.json') -Raw | ConvertFrom-Json
$parallelBit = Join-Path $parallelRun.FullName 'bitfile\SensorBoard_Top.bit'
if (-not $parallelResult.passed -or -not (Test-Path -LiteralPath $parallelBit)) { throw 'No verified export in that build.' }
```

The FrontPanel path above is the user's lab installation layout. If that directory is elsewhere, set FRONTPANEL_IP_REPO to the directory containing its component.xml. The build scripts retain the actual xc7a75tfgg484-1 target and mandatory routed setup/hold/DRC gates. A failed build must not be used as if it exported a new bitstream. Inspect setup and hold separately, check_timing, DRC and CDC. The new I2C pads are asynchronous inputs sampled through synchronizers; the low-rate bus protocol and electrical edges also need bench verification. No I2C timing exception is added by this milestone.

The development PC has only a Spartan-7 device package. The optional vivado/synth_sensor_hub.tcl run checks the isolated module's synthesis/RAM inference on that part; it cannot establish XEM7310 timing or replace either lab build.

## Sensor-only first run

Use the new branch's successfully built parallel bitstream first, to test sensors independently of LVDS closure. The commands use the exact run selected above, not an old bitfile from another directory. The FrontPanel Python SDK must match the Python interpreter.

```powershell
python .\part2.py acquire --bitfile $parallelBit --seconds 31 --out .\measurements\part2_sensors_first
python .\part2.py analyze .\measurements\part2_sensors_first --sensor 5
```

The command configures and reads back sensor registers, reads HTS221 factory coefficients, programs/readbacks periods, starts scheduling and prints live values/rates once per second. It stores sensors.bin, decoded sensors.jsonl and run.json. Analysis recomputes rates from raw timestamps and produces sensor_analysis.json plus an interval histogram. It rejects the old Part 1 image because that image has no WO31=0x21 capability signature.

Check all six functions, raw/fresh rates, sequence gaps, ACK/protocol errors and scheduler missed deadlines. A bus ACK does not prove the sensor converted a new sample. AD7156 is displayed as raw 12-bit channel codes with CAPDAC-change indicators, not an invented absolute-pF calibration. Any sensor-config identity/readback failure stops the run. Fix physical wiring/configuration before treating data as valid.

31 seconds leaves enough time for the first and last temperature samples to span at least 30 seconds. Shorter runs are useful diagnostics, but the analysis does not mark the 30-second rate check passed without enough timestamp coverage. Console rate labels explicitly describe reads per second; the saved report also includes fresh conversions observed per second.

## Required temperature oversampling demonstration

```powershell
python .\part2.py acquire --bitfile $parallelBit --seconds 31 --temperature-100hz --out .\measurements\part2_temperature_100hz
python .\part2.py analyze .\measurements\part2_temperature_100hz --sensor 0
```

Only the temperature polling period changes to 1,008,000 clock ticks (10 ms). The sensor remains in normal continuous conversion. Compare repeated payloads, stale flags and fresh rate with read rate. This intentional oversampling run does not qualify as the normal six-rate acceptance run.

## Concurrent sensor and video rate test

This requires a legitimately exported LVDS bitstream, a new five-lane eye calibration matching that exact bitstream, and verified camera operation. Do not reuse a calibration whose bitfile hash differs.

```powershell
python .\build.py --build lvds
if ($LASTEXITCODE -ne 0) { throw 'LVDS build failed; no new bitstream can be tested.' }
$lvdsRun = Get-ChildItem -LiteralPath .\build\lvds -Directory | Sort-Object Name -Descending | Select-Object -First 1
$lvdsResult = Get-Content -LiteralPath (Join-Path $lvdsRun.FullName 'result.json') -Raw | ConvertFrom-Json
$lvdsBit = Join-Path $lvdsRun.FullName 'bitfile\SensorBoard_Top_lvds.bit'
if (-not $lvdsResult.passed -or -not (Test-Path -LiteralPath $lvdsBit)) { throw 'No verified export in that build.' }
python .\part1.py eye --bitfile $lvdsBit --clock 40 --out .\measurements\part2_eye
if ($LASTEXITCODE -ne 0) { throw 'Eye calibration failed; stop here.' }
python .\part2.py acquire --bitfile $lvdsBit --video --clock 40 --calibration .\measurements\part2_eye\eye.json --seconds 31 --batch 8 --out .\measurements\part2_concurrent
python .\part2.py analyze .\measurements\part2_concurrent --sensor 5
```

Video and sensor PipeOut reads use one FrontPanel connection in one process. Do not run a second camera script against the same board. The delivered-fps window excludes camera warm-up. `run.json` reports both A2 sequence gaps and the modulo-16-bit camera ring-drop counter delta, bracketing the measured interval after warm-up. `frame_events.bin/jsonl` retains A4 boundary and delivery records; each A2 image row joins by explicit capture ID. A4 timestamps are synchronized capture-EOF ticks, not sensor exposure. The 49-bit pixel FIFO and A1 frame-transfer format are unchanged.

## Optional target tracking

For a tracking-only trial, select an ROI containing one bright target and decode one frame per USB transfer:

```powershell
python .\part2.py acquire --bitfile $lvdsBit --video --clock 40 --calibration .\measurements\part2_eye\eye.json --seconds 31 --track --roi 240 160 408 328 --threshold 400 --min-contrast 180 --deadband 8 --out .\measurements\part2_tracking_only
python .\part2.py analyze-tracking .\measurements\part2_tracking_only
```

Replace the ROI, brightness floor and contrast margin after inspecting recorded frames; these are starting values in 12-bit DN, not calibrated values. The detector estimates ROI median and 95th-percentile background, checks peak contrast, and uses a 31x31 local window for its weighted centroid. Add `--display` to draw the centerline and target centroid at up to 15 Hz; install `opencv-python` for that optional preview. `tracking.jsonl` contains capture ID, EOF tick, centroid validity, signed image error and proposed control request. Analysis reports RMS/p95 image error, target loss and any recorded frame-to-command delay. That interval ends at the FPGA PWM command marker; it excludes exposure-to-EOF, host USB time before command submission, and motor-motion onset. Decoding every frame may reduce camera rate, so check the measured fps field.

Physical motor requests use `--motor`. The controller drives a single PWM/EN signal and DIR, mirrored to PMOD_A1/A7 and A2/A8, and advertises mapping capability in WO38. It uses a nominal 19.7 kHz PWM carrier (requested 20 kHz), 8-bit duty, about 2 us DIR reversal blanking, one-shot bursts, and a 150 ms default watchdog refreshed on every accepted tracking command. Host duty is transmitted in permille and converted to 8-bit PWM in the wrapper. Direction polarity and the 95..210 PWM tracking range are starting settings; calibrate with one short low-duty burst in each direction under TA-approved current/travel limits. Use `MotorController.clear_fault()` only after the motor is stopped and inspected. A5 records carry capture ID, applied PWM, direction, mode and common `okClk` tick; they mark FPGA command application, not physical motion onset.

For optional parallel-camera diagnostics, use its bitstream with `--video --clock 25` and omit calibration. Parallel debug cannot satisfy the 40 MHz LVDS/350-fps acceptance requirement.

## Still required at the bench

Measure SCL frequency, low/high widths, rise times and capacitance on both buses; calculated divider settings do not establish electrical compliance. Retain voltage/time scales and probe/loading information. Verify reset, stop and retry behavior with real sensors. Collect the actual target timing/DRC/CDC/unconstrained reports and the exact source commit, bitfile hash and configuration for every acquisition.

Before testing, confirm the connected board header, DHB1 channel and cable orientation against the exact working Lab 8 wiring. The source ZIP documents insufficient tracking evidence (maximum settled shift 0.13 px in one dataset and no usable moving-trial/latency archive), so use it as a code reference only. This implementation has no physical tracking validation; verify electrical continuity, motor response, direction sign, stiction threshold, travel limits and sustained tracking on the lab setup.
