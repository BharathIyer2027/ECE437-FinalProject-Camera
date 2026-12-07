# ECE 437 Final Project — Technical Study Guide and Learning Notes

**Purpose:** explain how the camera acquisition and control system works so you can trace signals, read the RTL, defend the design, and test it on the XEM7310. This is organized as a study guide, not a running chat transcript. The specific current Part 2B implementation and test evidence are at the end.

## Current status: code, simulation, FPGA implementation, hardware

- The working design targets the Opal Kelly XEM7310-A75 (`xc7a75tfgg484-1`), CMV300 camera, 648 × 488 image, 40 MHz camera input, and at least 350 delivered frames/s.
- Part 1 has a parallel camera path and a four-data-lane-plus-control-lane LVDS path. A previous LVDS route produced a **-4.807 ns setup slack** on the 80 MHz receiver clock and a **-2.347 ns input hold slack** on the serial interface. The RTL deskew arithmetic was simplified after that report, but this checkout has no new routed target report. LVDS timing closure is **not confirmed**.
- Part 2A adds two I2C buses, six scheduled sensor streams, timestamped sensor records, and camera-boundary-to-DDR-delivery records.
- Part 2B adapts the friend ZIP's brushed-DC-motor PWM/EN/DIR controller, watchdog, and image-based tracking approach. The code is integrated and focused-simulated. The ZIP’s own tracking results were insufficient to claim successful closed-loop tracking.
- Local checks on December 7 passed: the focused motor XSim bench (11 checks), focused Python tracking/motor tests (11 tests), the offline verifier, and 12 current RTL suites. The full LVDS-system bench was stopped during a long frame simulation before it produced a result. The target-device build and physical tests were not run here.
- The target build script still enforces both post-route setup and hold slack >= 0 and no severe DRC errors before exporting a bitstream. No timing check was disabled.

## How to study the project

1. Read this guide’s data-flow diagram and clock table.
2. Trace one camera pixel from the sensor pins to the host in [CMV300_LvdsLane.v](hdl/CMV300_LvdsLane.v), [CMV300_WordAlign.v](hdl/CMV300_WordAlign.v), [CMV300_LvdsDeskew.v](hdl/CMV300_LvdsDeskew.v), [CMV300_LvdsCapture.v](hdl/CMV300_LvdsCapture.v), and [CMV300_Subsystem.v](hdl/CMV300_Subsystem.v).
3. Trace one frame through [CMV300_FrameRing.v](hdl/CMV300_FrameRing.v), [CMV300_WriteDma.v](hdl/CMV300_WriteDma.v), and [CMV300_ReadDma.v](hdl/CMV300_ReadDma.v).
4. Trace one scheduled sensor read through [Sensor_Hub.v](hdl/Sensor_Hub.v), [Sensor_Sequencer.v](hdl/Sensor_Sequencer.v), [I2C_Master.v](hdl/I2C_Master.v), and [part2_sensors.py](python/part2_sensors.py).
5. Trace one tracking update through [part2.py](part2.py), [part2_tracking.py](python/part2_tracking.py), [part2_motor.py](python/part2_motor.py), [Motor_Controller.v](hdl/Motor_Controller.v), and [Motor_Pwm.v](hdl/Motor_Pwm.v).
6. Use the tests as executable examples, then compare every simulation claim with its stated limits below.

## 1. System map

```mermaid
flowchart LR
    Cam[CMV300 sensor] -->|parallel pixels OR 5 LVDS pairs| RX[Receiver: I/O buffers, ISERDES, word align, lane deskew]
    RX --> CAP[Frame/control validation and 4-pixel packer]
    CAP --> PF[49-bit async pixel FIFO: {EOF, 48-bit data}]
    PF --> WD[AXI write DMA]
    WD --> DDR[DDR3: three 1 MiB frame slots]
    DDR --> RD[AXI read DMA]
    RD --> USB[FrontPanel A1 packed frame + A2 metadata]
    RX --> TL[Gray-counter capture EOF event]
    WD --> TL2[Ring delivery event with sequence and geometry]
    TL --> A4[Pipe A4: 32-byte frame events]
    TL2 --> A4
    I2C0[Bus 0: temp, humidity, pressure] --> HUB[Sensor hub: scheduler + one master per bus]
    I2C1[Bus 1: capacitance, magnetometer, accelerometer] --> HUB
    HUB --> A3[Pipe A3: timestamped sensor records]
    USB --> HOST[Python acquisition, target detector, analysis]
    A2 --> HOST
    A3 --> HOST
    A4 --> HOST
    HOST -->|WI0B..WI0E, TI40[3]| MC[Motor wrapper and PWM/watchdog]
    MC -->|PMOD A1/A7 PWM; A2/A8 DIR| MOTOR[DHB1 + brushed DC motor]
    MC --> A5[Pipe A5: applied-command record with capture ID]
    A5 --> HOST
```

The camera pixels, sensors, frame markers, and motor events use separate streams. The host joins streams by sequence/capture IDs; it must never infer that two records belong together just because they arrived next to each other over USB.

### Clock domains and units

| Clock/domain | Rate or unit | Purpose |
| --- | --- | --- |
| `okClk` | 100.8 MHz; 9.9206 ns/tick | FrontPanel, sensor hub, common 64-bit timestamp counter, DDR-side frame ring, motor controller |
| Camera `CLK_IN` | 40 MHz for the LVDS target mode | Drives the sensor and sets its frame-rate operating point |
| Returned LVDS serial clock | 240 MHz; 4.1667 ns period | ISERDES high-speed clock; DDR samples at 480 Mbit/s per lane |
| LVDS divided clock `pix_clk` | 80 MHz; 12.5 ns period | 6-bit ISERDES chunks, word alignment, lane deskew, capture validation |
| `clk200` | 200 MHz | IDELAYCTRL reference calibration clock |
| MIG `ui_clk` | board/MIG generated | Pixel FIFO reads, AXI DMA, DDR frame ring |
| Sensor/I2C periods | `okClk` ticks | Scheduler deadlines and record lateness; not sensor conversion time unless the sensor configuration guarantees a new conversion |
| Motor durations | `okClk` ticks at WI0C, rounded to 0.1 ms in RTL | One-shot burst duration; continuous mode is bounded by a watchdog |

### Throughput arithmetic

A 648 × 488 frame contains 316,224 pixels. At 350 delivered frames/s that is **110,678,400 pixels/s**. At 12 bits/pixel the image payload is **1,328,140,800 bit/s** or **166,017,600 byte/s** (about 166 MB/s) before metadata, USB framing, and protocol overhead. Four pixels form one 48-bit/6-byte capture word, so one full frame is 79,056 words and 474,336 bytes of packed 12-bit image data. A 40 MHz camera clock does not by itself prove 350 delivered fps; check the frame count, elapsed time, sequence gaps, and ring-drop counter on the actual board.

## 2. Camera receiver: from differential pins to pixel words

### 2.1 Electrical and clock path

The five differential pairs are the forwarded camera clock, four data lanes, and the control lane. In [CMV300_Lvds.v](hdl/CMV300_Lvds.v), the forwarded clock enters an `IBUFDS`; `BUFIO` supplies the ISERDES high-speed clock, while `BUFR` divides by three to make the 80 MHz receive clock. The 200 MHz reference feeds `IDELAYCTRL`. Each data/control pair enters an `IBUFDS`, programmable `IDELAYE2`, and `ISERDESE2` configured for DDR and six bits per divided-clock beat ([CMV300_LvdsLane.v](hdl/CMV300_LvdsLane.v)). The runtime eye scan sweeps delay taps and chooses a passing region; a tap number is not a timing proof without measured passing/failing edges and live verification.

`IODELAYE2` can be loaded dynamically. Vivado timing analysis does not know which tap the host will later choose for a particular board/temperature/eye scan. Static timing can check the modeled clock and delay configuration in the implemented netlist; the actual calibrated sampling point and lane eye width require hardware scan evidence for that exact bitstream. Do not invent input delays to make a report pass. The current ±0.600 ns XDC envelope was explicitly an assumption, not a measured camera/board timing specification.

### 2.2 Recovering word boundaries

An ISERDES chunk is six serial bits. `CMV300_WordAlign` pairs chunks to form a raw 12-bit group, keeps a 24-bit rolling window, and checks all twelve possible bit offsets against the configured training word. It rejects ambiguous patterns instead of accepting the first match. Sixteen repeated unique matches establish lock by default; four consecutive bad training words can release lock when alignment is not being held. Once locked, image data is passed through; image values are not themselves judged as training failures. The aligner assumes all lanes receive chunks in the same clock/reset phase. A per-lane lock alone does not establish common word timing.

The sensor control lane uses training/control words and the data lanes use the configured training pattern. Bit order reversal is a configuration option. See the comments and state machine in [CMV300_WordAlign.v](hdl/CMV300_WordAlign.v).

### 2.3 Deskewing five lanes

The control lane (lane 4) is the reference. Each lane reports a 4-bit offset modulo 12. The difference of two offsets can range from -15 to +15, so it must be extended to a signed 5-bit value before subtraction. Offsets more than six bits before the reference are classified `earlier`, more than six after are `later`, and the ±6 boundaries remain in the middle class (strict comparisons). Current, previous, or second-previous 12-bit words are selected so all five outputs refer to the same sensor interval.

The old RTL used Verilog `integer` arithmetic in combinational classification and generated a long carry chain. The current [CMV300_LvdsDeskew.v](hdl/CMV300_LvdsDeskew.v) uses sized signed differences, two boolean class bits, a reduction OR for any earlier lane, and direct word muxing. It warms up history before asserting `out_valid`; reset or loss of any lane lock clears history. Functional simulation validates the digital selection rules, not routed timing or physical lane skew.

### 2.4 Control decoding, geometry, and pixels

[CMV300_LvdsCapture.v](hdl/CMV300_LvdsCapture.v) receives five already aligned 12-bit words. The control word contains FVAL/LVAL/DVAL; it validates legal combinations, arms only after a valid idle interval, checks frame row count, and expects 324 four-pixel groups per LVAL burst (two 648-pixel rows). A missing-word watchdog, loss of lock, invalid control, invalid geometry, or explicit abort latches a fault and suppresses later EOF/data until reset. This prevents a partial/corrupt frame from being silently treated as complete.

The legacy parallel front end samples sensor signals in I/O registers and uses [CMV300_CaptureCore.v](hdl/CMV300_CaptureCore.v) for row/frame counts and test pattern. Both front ends feed the same four-pixel contract: 48 data bits `{px3,px2,px1,px0}` with the first pixel in bits 11:0, plus a separate EOF token. [CMV300_Capture.v](hdl/CMV300_Capture.v) is the packer used by the parallel path; LVDS already supplies four pixels as one group. The async FIFO is 49 bits wide: `{pix_eof,pix_data}`.

### 2.5 LVDS timing failure: what the report actually says

The old routed report recorded two independent problems:

1. **Synchronous setup path, `pix_clk`:** -4.807 ns slack, 12.501 ns clock period, 17.275 ns data delay, 30 logic levels including 19 CARRY4s. It ran from a replicated lane bit-offset register through aligner/deskew selection to `u_deskew/out_words_reg[7]`. This is not a CDC path. The arithmetic rewrite targets this logic depth, but only a new routed report can show whether it closed.
2. **Serial input hold path, `cmv_serial`:** -2.347 ns slack from `CVM300_Out2_P` through IBUFDS and IDELAYE2 to ISERDESE2 `DDLY`. Reported data delay was 1.681 ns, input minimum delay -0.600 ns, destination clock insertion 3.227 ns. The assumed input-delay envelope and the real source-synchronous clock/data edge relationship need documentation/datasheet/board verification and a live eye scan. The `BUFIO` insertion, IDelay tap state, and capture edges all matter.

The two failures cannot be fixed by suppressing a timing check, declaring a synchronous path false, loosening the clock, or relying on a simulation. The build script retains setup/hold and DRC gates. The lab handoff explains the report path and the evidence needed to resolve it.

## 3. Frame buffering and host image contract

### 3.1 Pixel FIFO and AXI DMA

The 49-bit asynchronous FIFO crosses from the camera pixel clock to the MIG user interface clock. The write DMA consumes each four-pixel word, assembles DDR-compatible beats, and treats EOF as a separate frame terminator. The pixel FIFO width, EOF semantics, and A1/A2 FrontPanel contracts are inherited interfaces; Part 2 additions must not change them silently.

### 3.2 Three-slot DDR frame ring

[CMV300_FrameRing.v](hdl/CMV300_FrameRing.v) owns three 1 MiB slots. Each slot moves through `FREE → WRITING → READY → READING → FREE`. In request-per-frame mode, the ring allocates a free slot before issuing `FRAME_REQ`; the writer reports exact pixel and block counts. If there is no free slot, a timeout occurs, or an incoming frame is dropped, counters and sequence gaps expose it. The reader selects the oldest ready frame and frees its slot after acknowledgement. A READY frame can remain available after capture stops. The ring is a producer/consumer queue backed by DDR; it is not a promise that USB always keeps pace with the sensor.

### 3.3 Packed image and metadata endpoints

- Pipe A1 carries row-major packed 12-bit pixels: two pixels in three bytes. Parallel 10-bit values occupy the low bits of each 12-bit field.
- Pipe A2 carries 16-byte frame metadata with magic/version, sequence, pixel count, and block count. The host checks the metadata geometry against the image bytes and detects sequence gaps.
- The A1 image block count is rounded to the transport's 1024-byte block size. The host must trim pad bytes using the declared image geometry; pad is not image data.
- The legacy snapshot/test-pattern interface is separate from normal streaming and is useful for isolating camera-vs-DMA faults.

`part1_camera.py` validates device identity, reads complete metadata/image transfers, checks board status, and unpacks 12-bit pixels. A valid image does not prove the LVDS input margins; receiver status, calibration file/bitfile hash, and timing reports must also be checked.

## 4. Part 2A: two-bus sensor acquisition

### 4.1 One physical master per bus

[Sensor_Hub.v](hdl/Sensor_Hub.v) contains two scheduler instances, one `I2C_Master` per physical bus, and manual-host arbitration. It never switches a live SCL/SDA waveform between two masters. Manual requests are refused while automatic ownership or a bus transaction is active. The I2C pins are open drain: the FPGA pulls a line low or releases it; it never actively drives logic high. NACK, timeout, contention, missed deadline, FIFO underflow, and invalid configuration have explicit status/counters.

### 4.2 Six periodic sensor jobs

The 100.8 MHz `okClk` periods in [part2_sensors.py](python/part2_sensors.py) are:

| ID | Sensor | Bus/address | Period | Nominal read rate |
| --- | --- | --- | ---: | ---: |
| 0 | ADT7420 temperature | 0 / 0x48 | 24,192,000 ticks = 240 ms | 4.167 Hz |
| 1 | HTS221 humidity | 0 / 0x5F | 8,064,000 ticks = 80 ms | 12.5 Hz |
| 2 | LPS35HW pressure | 0 / 0x5C | 1,344,000 ticks = 13.333 ms | 75 Hz |
| 3 | AD7156 capacitance | 1 / 0x48 | 2,016,000 ticks = 20 ms | 50 Hz |
| 4 | LSM303 magnetometer | 1 / 0x1E | 458,182 ticks = 4.545 ms | about 220 Hz |
| 5 | LSM303 accelerometer | 1 / 0x19 | 252,000 ticks = 2.5 ms | 400 Hz |

Rates are scheduled read rates, not necessarily conversion rates. For example, polling a temperature register at 100 Hz does not make the sensor produce new temperature conversions at 100 Hz. Timestamp intervals and a sensor's configured ODR/fresh flag must be considered together.

`Sensor_Sequencer` uses absolute next-deadline scheduling, so time spent on an I2C transaction does not permanently shift every later job. If the scheduler is busy at a deadline, the miss is counted instead of inventing a sample. Each complete 32-byte sensor record includes magic `EC420100`, sensor ID, payload length, ACK/error status, raw status/flags, per-sensor sequence, common timestamp ticks, payload bytes, and lateness. Pipe A3 transports complete eight-word records. The host reads only committed whole records and reports rate/error/freshness statistics.

### 4.3 What sensor acceptance must measure

For the required simultaneous 30-second camera run, retain the six measured sensor rates, ACK/error/drop counters, interval histogram, frame rate, sequence gaps, DDR ring-drop delta, bitfile SHA, configuration and timing evidence. Measure I2C SCL high/low widths, rise time, and bus capacitance with a scope; divider math alone is not electrical compliance. A successful host read is not proof of a fresh conversion.

## 5. Common time and frame-to-image association

[CMV300_FrameTimeline.v](hdl/CMV300_FrameTimeline.v) timestamps capture EOF using the continuously running 64-bit `okClk` counter. A Gray-code representation crosses from `okClk` into `pix_clk` through synchronizers, reducing the chance of a multi-bit binary transition being sampled inconsistently. The boundary record (kind 1, magic `EC420101`) carries capture ID and synchronized tick. The frame-ring delivery record (kind 2, magic `EC420102`) carries that same capture ID plus A2 sequence, pixel count, and block count. Pipe A4 contains 32-byte records.

The host [FrameTimeline](python/part2_frames.py) joins the two asynchronous event streams by explicit IDs and checks monotonic time, sequence order, geometry, missing/duplicate events, and sticky invalid status. It never assumes that a ring sequence equals a camera capture ID. A rejected EOF, overflow, reset after events begin, timeline FIFO overflow, or underflow invalidates the association. The timestamp represents synchronized **capture EOF**, not optical exposure time, USB delivery time, or motion onset.

## 6. Part 2B: camera-to-motor tracking

### 6.1 Motor PWM core and electrical outputs

The current [Motor_Pwm.v](hdl/Motor_Pwm.v) implements the friend's brushed DC motor pattern for the DHB1: PWM/EN plus DIR, mirrored to PMOD A1/A7 and A2/A8. [Motor_Controller.v](hdl/Motor_Controller.v) adapts this core to this repository's FrontPanel endpoints, capability status, capture ID and A5 telemetry. The earlier copied Lab 8 stepper HDL was removed from the active design; Lab 8 files remain reference material under `ExternalFiles/`.

The PWM counter advances an 8-bit phase after a programmable divider. The default divider 20 gives `100.8 MHz / (20 × 256) = 19,687.5 Hz`, near the requested 20 kHz. The host uses duty 0..1000 permille; the wrapper rounds this to 8-bit PWM 0..255. Do not interpret permille as step speed or motor RPM.

If DIR must change, EN is low while the default 200 `okClk`-cycle deadtime runs. DIR changes halfway through (after 100 cycles), then the remaining 100 cycles complete before PWM resumes. At 100.8 MHz each half is about 0.992 µs, about 1.984 µs total. This is the RTL interval; verify the actual driver requirement and scope pins on the bench.

### 6.2 FrontPanel motor command interface

| Endpoint | Meaning |
| --- | --- |
| WI0B bit 0 | Arm/enable request |
| WI0B bit 1 | Direction: 0 or 1; polarity must be measured on the real rig |
| WI0B bit 3 | Continuous/watchdog mode |
| WI0B bits 17:8 | Duty request, 0..1000 permille (kept separate from mode bits) |
| WI0C | One-shot burst duration in 100.8 MHz ticks; range 0..1 second; zero for continuous mode |
| WI0D | Source camera capture ID for the command |
| WI0E bits 15:0 | PWM divider; zero selects default divider 20 |
| WI0E bits 31:16 | Watchdog milliseconds; zero selects default 150 ms; host accepts 1..6553 ms |
| TI40[3] | Apply command or refresh watchdog |
| TI40[4] | Explicitly clear a stopped sticky fault |
| WO38 | Capability `0x23`, mapped/active/fault/state/direction/applied duty |
| WO39 | Applied-event sequence |
| WO3A | A5 FIFO word count and underflows |
| Pipe A5 | Eight-word/32-byte motor applied-command events |

Burst duration is rounded up to 0.1 ms units inside the RTL. The maximum 1-second burst is a design guard, not a recommended first motor test. The 16-bit watchdog counter stores tenths of a millisecond; that is why the supported watchdog maximum is 6553 ms.

### 6.3 Motor safety and events

Reset, disarm, unmapped state, invalid request, watchdog trip, or sticky event overflow must gate PWM/EN low. A continuous request is refreshed for each accepted tracking frame. If fresh frames stop arriving, the watchdog expires after the configured interval and stops the motor. A loss/invalid target or entering the deadband causes the host to disarm the motor rather than hold a stale command. Direction reversal includes deadtime before the new output is enabled.

The 32-byte A5 event magic is `EC420105`: word 1 flags (bit 0 run, bit 1 direction, bit 2 continuous), word 2 sequence, word 3 raw PWM8 duty, word 4 burst duration in 0.1 ms, words 5/6 common `okClk` tick, word 7 source capture ID. Continuous mode emits an event for each accepted refresh, even if the duty is unchanged. This makes capture-ID joins possible. It marks FPGA command acceptance, not a measured PMOD edge, camera exposure, or physical motor motion.

### 6.4 Host detector and control law

[part2_tracking.py](python/part2_tracking.py) accepts a 2D 12-bit image and an exclusive-bound ROI `(x0,y0,x1,y1)`. It samples every fourth ROI pixel to estimate background median and p95, requires a peak above an absolute brightness floor (default 400 DN) and a contrast margin above background p95 (default 180 DN), then computes a weighted centroid in a 31 × 31 neighborhood around the brightest pixel. It rejects too few pixels and overlarge/saturated blobs. These settings are starting values; inspect saved images and tune them for the lab lighting/target.

Horizontal error is `target_x - (width-1)/2`. Inside the 8-pixel default deadband the host turns the motor off. Outside it, the starter law is `PWM8 = clamp(round(95 + 0.9 × (abs(error)-8)), 95, 210)`. `--direction-sign` chooses the polarity from image error to DIR. The duty floor, gain, sign, ROI, exposure, background threshold and deadband need experimental calibration. Simulation cannot prove this detector rejects reflections or that the motor overcomes stiction.

With `--track`, the host processes one video frame per read to reduce control latency. With `--motor`, it sends continuous PWM requests tagged with capture ID and saves applied A5 records. Tracking can reduce camera throughput because host-side frame unpacking/detection and USB writes add work; the acceptance test must measure delivered fps while tracking is actually enabled.

## 7. Part 1 measurements: what the analysis calculates

The host tools in [part1.py](part1.py) and [part1_analysis.py](python/part1_analysis.py) are measurement tools, not substitutes for raw data. Retain the source frames, exposure metadata, gain registers, board identity, bitfile hash, and lighting notes.

- **Linearity:** fit mean pixel DN versus exposure only over the selected unclipped region. Report fit slope/intercept, R² and worst residual/deviation; inspect clipped pixels and pair drift.
- **Noise/SNR:** paired frames estimate temporal noise after accounting for their mean difference; subtract dark mean for signal. SNR is signal DN divided by temporal noise DN. Plot against signal, identify read-noise/shot-noise crossover and report peak SNR.
- **Photon-transfer curve:** fit temporal variance versus dark-subtracted mean in an unclipped shot-noise region. The analysis uses the inverse slope as electrons per DN conversion gain. It reports a negative intercept rather than silently forcing it into a plausible read-noise number.
- **Read noise/full well/dynamic range:** dark-pair temporal noise estimates read noise in DN; convert through the fitted gain. Saturation is an ADC-clipping estimate of full well, not necessarily physical pixel full well. Dynamic-range ratio is estimated full-well DN / read-noise DN; dB is `20 log10(ratio)`.
- **QE:** requires measured photon flux/optical power, wavelength, illuminated area, exposure, and conversion gain. `optics.example.json` is a placeholder; never report QE from it as a measurement.
- **Parallel/LVDS correlation:** use the same static textured scene and matching raster coordinates; the analysis intentionally does not search for shifts/flips. Report Pearson correlation and affine mapping and retain the images.

Required final-demo evidence still includes a 30-second >=350 fps capture with drop counts, bandwidth justification, five-lane eye widths in taps and ps with centers/margins, parallel-vs-LVDS correlation, exposure linearity, SNR, photon-transfer/conversion gain/read noise, dynamic range, and QE with inputs/uncertainties. None is supplied by simulation logs.

## 8. How the tests map to claims

| Test/evidence | What a pass supports | What it does not establish |
| --- | --- | --- |
| Word-align and deskew SV benches | Simulated offset training, wraparound, lane history/data selection and digital edge cases | Electrical eye, camera timing, routed slack, physical same-word skew |
| Capture/metadata/sequence/packer benches | Digital frame geometry, 4-pixel packing, EOF/metadata/sequence/drop contracts | DDR3 board timing or sustained USB fps |
| Parallel camera system bench | Existing parallel front-end and frame path behavior in simulation | LVDS bit timing or board operation |
| LVDS camera system bench | LVDS digital path only if the full bench reaches its PASS marker | Input hold, routed timing, or an eye scan |
| I2C/sensor/timeline benches | Protocol, scheduler, record layout, frame-event association behavior | Sensor electrical rise time, real sensor ODR, synchronized optics |
| Motor XSim bench | PWM, DIR deadtime, watchdog, burst expiry, output gating and A5 record format | Pmod continuity, safe current, motor direction/motion, tracking stability |
| Python unit/offline verification | Host input validation, data decoding, detector/control math, CLI and synthetic cases | Hardware measurements or physical tracking |
| Vivado `--check` | Necessary files, part and vendor IP are available before a project is made | Synthesis, route, timing, DRC, bitstream |
| Vivado `--build lvds` with report review | A bitstream only when real routed timing/DRC checks pass | Camera eye or stable physical fps by itself |

December 7 current run: focused motor simulation **11 checks passed**; focused host motor/tracker tests **11 passed**; offline `verify.py` passed; 12 RTL suites passed (align, capture, deskew, metadata, sequence, packer, parallel, I2C, I2C faults, sensors, timeline, motor). The full LVDS system suite was stopped before its PASS marker because it is a very long frame simulation. The exact LVDS run is under `build/sim/lvds/`; it has no passing result for this commit. Do not report “all 13 current suites pass.”

## 9. FPGA handoff and evidence status — December 7, 2026

The published source commit `bd0e1b5` includes the Part 2B motor/tracking RTL, host software, build inputs, constraints and tests under `finalproject/`. It does not include a fresh Part 2 bitstream. A Part 1 bitstream predates the motor integration and cannot test the new motor registers. The lab must build LVDS from the checked-out source and program the newly generated bitfile only after the build's timing and DRC gates pass.

Use [`FPGA_LAB_HANDOFF.md`](FPGA_LAB_HANDOFF.md) for PowerShell clone, prerequisites, regressions, fresh Vivado build, timing report review, eye scan, safe motor bring-up and tracking steps. The handoff's sample settings are examples; camera calibration and motor direction/current must be verified on the actual bench. Do not enable closed-loop movement before a short finite motor command confirms safe direction and enable behavior.

Status distinctions for presentation: RTL is implemented; the focused motor simulation and 12 RTL suites listed above passed; offline Python verification passed; the full LVDS system simulation did not finish; no new routed LVDS timing/DRC result is attached; no Part 2 motor bitstream, five-lane eye record, 30-second 350-fps acquisition, or physical tracking result is available here. The old `-4.807 ns` setup and `-2.347 ns` hold findings remain unresolved until a fresh target report and measured/calibrated input timing evidence are reviewed. Never present the code/simulation results as physical validation.

## 10. Lab discussion questions

1. Why is the LVDS receiver clock 80 MHz while the serial input clock is 240 MHz?
2. What does `BUFIO` do that the divided `BUFR` clock does not? Which flops use each?
3. Why must a 4-bit modulo-12 offset difference be extended before subtraction? What does exactly ±6 mean in the current classification?
4. Why can each lane be individually word-locked while the five lanes still describe different sensor samples?
5. What exactly does the capture EOF event timestamp? Which path contributes CDC latency?
6. How can a ring sequence skip while capture IDs remain continuous? Which counter records each event?
7. Why are sensor read rate and sensor conversion rate different?
8. What bus behavior makes I2C open drain? Why must a manual request not take ownership in the middle of an automatic transaction?
9. How is 20 kHz PWM computed from an 8-bit phase? Why is a DIR reversal performed while EN is low?
10. What happens after the host stops sending valid tracking updates? Which event timestamp does A5 provide, and which loop delays remain unmeasured?
11. Why does the previous LVDS report contain two timing errors with different path groups? What evidence is needed to decide whether each is real at the pin?
12. Which of your final numerical results are fitted estimates, which are direct measurements, and which are datasheet reference values?

## 11. Short glossary

- **DDR:** data captured on both rising and falling clock edges; here 240 MHz clock gives 480 Mbit/s per lane.
- **ISERDES:** FPGA input primitive that deserializes high-speed bits into a parallel chunk.
- **IDELAY tap:** digitally selectable input delay step; nominal scale in this device family is about 78 ps/tap, but measured tap behavior and eye location are board-dependent.
- **Word alignment:** chooses bit position so a chunk stream forms the intended multi-bit words.
- **Deskew:** delays/advances lane words so the control and four data lanes describe the same sample interval.
- **EOF:** end-of-frame token, distinct from a pixel group.
- **CDC:** crossing between unrelated clock domains; synchronize control or encode multi-bit state (Gray code) so sampling cannot observe arbitrary bit mixtures.
- **Deadline/lateness:** scheduler target tick and actual dispatch tick difference, respectively.
- **SNR:** signal divided by noise standard deviation, a ratio (often also shown in dB).
- **Photon-transfer gain:** conversion factor derived from the slope of temporal variance against mean signal in a shot-noise-dominated unclipped region.
- **Watchdog:** timeout that forces a safe state when periodic host commands stop arriving.
