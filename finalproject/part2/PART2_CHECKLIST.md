# Part 2 implementation and lab checklist

Updated December 7, 2026. Based on the saved `Part 2 – The System.pdf`, pages 1–5. Part 2 is 75 points: sensors/timeline 25, tracking and measurements 50. Submit the Verilog and Python as separate files before the demonstration; the saved assignment lists December 15 at 1:30 p.m.

Checked boxes apply only to the task named. Implementation boxes mean code exists; no hardware acceptance checkbox is implied by simulation. You report that a recent Part 1 commit produced a bitstream and is being tested; its exact commit/report are not available here. This Part 2 branch starts at ccb747f. The target board build and all hardware acceptance measurements remain pending.

## 1. Transport and wiring foundation

- [x] Adapt the completed midterm I2C engine into a reusable open-drain core, with a compatibility wrapper for the existing host interface.
- [x] Support register writes and 1–8-byte reads; preserve the legacy wrapper's 1–4-byte result format.
- [x] Simulate ACK/NACK, repeated START, final-byte NACK, byte order, stretching, timeout, reset, contention, busy-start rejection and recovery.
- [x] Pass the seven-transaction compatibility bench: `verification/part2_i2c/i2c/20261204T072740_909941Z_3db005/result.json`.
- [x] Pass 1,963 additional checks, zero failures: `verification/part2_i2c/i2c_faults/20261204T073119_890633Z_5b1539/result.json`.
- [x] Locate and inspect the newly supplied sensor-board schematic and layout under `ExternalFiles/`.
- [x] Reuse the Lab 8 XEM7310 Pmod A pin assignment in the top/XDC; actual header, cable and DHB1 channel continuity still need bench verification.
- [x] Integrate one I2C master per bus with explicit ownership between manual host requests and automatic scheduling.
- [ ] Verify both physical buses, sensor identities, electrical rise times and reliable transactions on the lab board.

## 2. Six sensors on a shared timeline — 25 points

### Implementation

- [x] Configure and read back the operating mode of every sensor, including output rate, byte ordering and fresh-data handling.
- [x] Implement a hardware per-sensor period table and independent deadlines. Arbitration must not accumulate transaction-time drift.
- [x] Provide a common hardware timestamp counter and document the event represented by each timestamp.
- [x] Emit fixed-size sensor records containing sensor ID, sequence number, ACK/error status, timestamp and payload.
- [x] Emit capture-EOF boundary and exact ring-delivery records with shared counter ticks and explicit IDs; document dropped/rejected/timeout cases.
- [x] Define the new telemetry interface before integration; preserve Part 1 image FIFO, DDR3, metadata and existing endpoints.
- [x] Implement telemetry buffering, overflow/drop counters and host decoding.
- [x] Display every sensor value with its measured rate while video runs.
- [x] Simulate concurrent deadlines, bus conflicts, failed transactions, timestamp/sequence handling, FIFO backpressure and reset/restart.

| Function | Bus | Required rate | Nominal period |
| --- | --- | --- | --- |
| ADT7420 temperature | 0 | about 4.2 Hz | 240 ms, equivalent to about 4.1667 Hz |
| HTS221 humidity | 0 | 12.5 Hz | 80 ms |
| LPS35HW pressure | 0 | 75 Hz | 13.333333 ms |
| AD7156 capacitance | 1 | about 50 Hz | about 20 ms |
| LSM303 magnetometer | 1 | 220 Hz | 4.545455 ms |
| LSM303 accelerometer | 1 | 400 Hz | 2.5 ms |

Final sensor-milestone results and source hashes are retained in `verification/part2_sensors/rtl/index.json` and `verification/part2_sensors/host_tests.json`; detailed limits are in learning notes section 34.

Use the specified 240 ms temperature conversion interval; do not silently grade against exactly 4.2000 Hz. Record the exact configured periods and the reference used for the 0.5% comparison. Reading a register more often does not create new sensor conversions.

### Lab acceptance

- [ ] Record at least 30 seconds with all six sensor rates within 0.5% of the applicable targets **while the camera delivers at least 350 fps**; retain delivered sequence gaps and the ring-drop counter delta.
- [ ] Show zero I2C acknowledgment errors and zero dropped telemetry records over that run.
- [ ] Show frame-marker count/rate agrees with the frame events it represents, using the common counter; reconcile any image drops.
- [ ] Plot a consecutive-reading interval histogram for one sensor; report mean and jitter with units.
- [ ] Poll temperature at 100 Hz, save the repeated-value result and explain conversion rate versus polling rate.
- [ ] Measure each bus's rise time and capacitance; compare the actual faster bus operation with the relevant I2C limits and explain any noncompliance.
- [ ] Save raw records, configuration, clock frequency, run duration and calculated rates together.

## 3. Motor control and actuator characterization — 15 points

### Implementation and bench setup

- [ ] Document confirmed FPGA pin → board connector → DHB1 channel mappings for EN and DIR.
- [x] Integrate the friend ZIP's brushed DC-motor PWM pattern: 8-bit duty, EN/PWM + DIR, 20 kHz nominal, one-shot bursts, continuous tracking, reversal deadtime and watchdog.
- [x] Map/mirror the drive and direction signals to PMOD_A1/A2/A7/A8 using the existing Lab 8 XEM7310 pin assignment; verify connector/cable/channel continuity before powering.
- [x] Simulate PWM, reversal blanking, watchdog shutdown, burst expiry, mapped-output gating and capture-tagged A5 records (11 checks; `build/sim/motor/`).
- [x] Implement FPGA-tick A5 command-acceptance records carrying the source capture ID; timestamp does not measure coil energization or physical motion.
- [ ] Use the TA's supply setting, current limit and travel range. Begin near mid-travel and stop a command if the arm stops responding.

### Measurements

- [ ] Repeat short bursts at several settings in both directions from comparable starting positions.
- [ ] Record requested PWM duty/frequency, burst duration or watchdog mode, starting position and direction for each trial.
- [ ] Measure a fixed reference's image displacement after settling; report mean and standard deviation per condition.
- [ ] Identify the smallest tested command that reliably produces detectable motion and define the detection threshold.
- [ ] Compare matched same-direction and reversal trials; quantify additional delay or displacement differences.
- [ ] If reporting angles, calibrate degrees per pixel near image center using multiple settled positions and report uncertainty. Use accelerometer angle only when the rig orientation makes gravity informative.

## 4. Tracking — 15 points

- [x] Implement a local ROI centroid, per-frame median/95th-percentile background contrast test, sparse/ambiguous rejection and bounded proportional PWM request; real-scene robustness still needs lab characterization.
- [x] Keep each centroid's capture ID and synchronized EOF timestamp.
- [x] Implement bounded signed proportional image-error requests and log detector/controller outputs; gains/direction need actuator calibration.
- [x] Add optional 15 Hz target/centerline preview; verify it on the lab host and record whether it affects delivered fps.
- [ ] Record one stationary-target trial and two moving-target trials at different speeds, using the same marked path and endpoints.
- [ ] Record trial duration and traversal time between marks.
- [ ] For each trial, report RMS pixel error and 95th-percentile absolute pixel error on valid detections, detection-loss fraction, delivered fps and controller update rate.
- [ ] Inspect representative recorded frames to verify detections; do not count missing detections as zero error.

## 5. Loop latency — 10 points

- [ ] Define and identify three events: first frame showing a target change, corresponding applied motor command, and first detectable camera motion.
- [ ] Use the common FPGA counter or synchronized bench measurements to align those events; document timestamp meaning and timing resolution.
- [ ] Keep a fixed reference visible to distinguish camera motion from target motion.
- [ ] Repeat trials and report frame→command delay, command→motion delay, their sum and their spread.
- [ ] Record the motion-detection threshold and retained evidence for each event.

## 6. Measured error budget — 10 points

- [ ] Quantify stationary centroid jitter in pixels.
- [ ] Include the spread across repeated actuator commands and measured reversal/small-command effects.
- [ ] Measure target image speed with the camera held fixed for an equivalent traversal.
- [ ] Estimate latency-induced lag as measured latency × image speed, keeping units consistent.
- [ ] Compare the budget against stationary and moving tracking errors; support any backlash or stiction explanation with observations.

## 7. Integration, lab handoff and submission

- [ ] Complete the full RTL regression after the December 7 friend-ZIP PWM integration. Twelve current suites passed; the full LVDS system bench was stopped during a long run before its result marker. Focused motor XSim: 11 checks; focused host tracker/motor suite: 11 tests.
- [ ] Obtain a legitimate target Vivado build and inspect setup, hold, DRC, CDC and unconstrained-path reports. The local install lacks the Artix-7 part; physical motor operation is unverified.
- [ ] Obtain a legitimate target Vivado build and inspect setup, hold, DRC, CDC and unconstrained-path reports. Preserve the bitstream export guard.
- [ ] Resolve Part 1 LVDS input timing and verify the required concurrent camera throughput on hardware.
- [ ] Publish the updated Part 2 implementation to `main` under `finalproject/part2`; record the exact commit and bitstream used for every lab run.
- [ ] Prepare reproducible commands for configuration, simultaneous acquisition, actuator trials, tracking trials and analysis.
- [ ] Retain raw logs, plots, representative frames, sensor configuration and measurement definitions.
- [ ] Update `FINAL_PROJECT_LEARNING_NOTES.md` after each implementation milestone and explain remaining limitations.
- [ ] Upload all Part 2 Verilog/Python as separate files before the demonstration; retain the required measurements for the demo and report.

## What can proceed before Part 1 lab measurements?

The scheduler, telemetry, host decoder, friend-ZIP DC motor PWM integration, detector and analysis tools can be developed and simulated now. Full system acceptance needs a successful integrated build, working camera acquisition, verified wiring and actual sensor/motor measurements. Part 1 exposure/linearity/noise results are useful for selecting a reliable target-detection operating point; they do not prevent building the Part 2 infrastructure.

Implementation order is complete through host tracking and PWM controller integration. The next steps are physical: build the exact source on the Artix-7 lab host, inspect timing/DRC/CDC, verify the six sensor buses and rates, confirm the DHB1 motor cable arrangement and polarity, then perform all characterization trials and measurements listed above. Do not mark hardware checks complete from simulation.
