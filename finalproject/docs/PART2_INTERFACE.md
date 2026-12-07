# Part 2 sensor interface, version 1

Design recorded before integration, December 4, 2026. Implementation and test status belong in the learning notes and checklist. This interface adds sensor telemetry without changing image Pipe A1 or frame-metadata Pipe A2.

## Clock, ownership and scheduling

All sensor logic uses okClk, nominally 100,800,000 Hz. A 64-bit counter advances every clock. Each physical I2C bus has one I2C_Master instance, shared between manual requests and its automatic scheduler. A manual request captures parameters while idle. An automatic owner rejects manual requests on its bus with the existing done/error response; it never switches pads in the middle of a transaction. Disabling acquisition lets an already-started status/data pair finish. Reset releases both buses and clears telemetry/state.

Each sensor has a 32-bit period in clock ticks and an independent deadline. Deadlines advance by period, not transaction completion time. Comparisons use modulo-32-bit time with periods below 2^31 ticks. Each sensor can queue one pending job. A further deadline while that job is pending/active is counted as missed and advances its sequence; skipped jobs therefore leave sequence gaps. Round-robin arbitration shares a bus between its three sensors. FIFO backpressure cannot silently change the desired periods.

Each job reads status first, then data, even if no new conversion is ready (needed for the 100 Hz temperature experiment). Status-read failure emits an error record without attempting the payload read. A data-ready flag is the status observed before the read, not proof of exact conversion time. Compare scheduled/read rates and fresh-data rates separately. The timestamp is scheduler dispatch of the status transaction, not optical exposure, sensor conversion or USB receipt time.

## FrontPanel additions

| Endpoint | Meaning |
| --- | --- |
| WI08 | bit 0 run; bits 13:8 enabled sensors 0..5. Other bits reserved |
| WI09 | bits 2:0 selected sensor; other bits reserved |
| WI0A | requested period in ticks; zero restores that sensor's default |
| TI40 bit 2 | apply selected period (one-clock trigger); existing bits 0/1 remain manual start/reset |
| WI0B | bit 0 arm; bit 1 direction; bit 3 continuous mode; bits 17:8 PWM duty in permille (0..1000) |
| WI0C | bounded motor run duration in 100.8 MHz `okClk` ticks (0..100,800,000) |
| WI0D | capture boundary ID associated with the requested command |
| WO31 | [31:24]=0x21 capability/version, bit 23 scheduler or record serializer active, [22:17] enabled mask, bit 16 sticky fault, [15:0] committed FIFO words |
| WO32 | total missed sensor deadlines (unsigned counter) |
| WO33 | total failed automatic I2C jobs (protocol fault or any NACK) |
| WO34 | telemetry read-underflow count |
| WO35 | selected sensor's actual period in ticks (invalid selection returns zero) |
| WO36 | complete records committed to telemetry FIFO |
| Pipe A3 | 32-byte sensor records, standard PipeOut read latency as existing A2 |

Period updates are accepted only while both schedulers and manual traffic are idle and the run mask is zero. Invalid index/period or an update while active sets the sticky configuration fault. Read back WO35. Valid periods are 16..0x7fffffff ticks; very short periods intentionally expose overload through missed-deadline counts. Software uses practical periods appropriate to bus capacity. Only reset clears counters/faults; stopping acquisition retains buffered records for draining.

Read an integral number of 32-byte records, never more than floor(WO31.words / 8) records. The FIFO commits all eight words together after writing them, so a host cannot read a partial newly generated record. Full FIFO applies backpressure; the scheduler counts deadlines it cannot retain. This differs from silently discarding an error or reporting synthetic sensor data.

## Record format

Eight little-endian 32-bit transport words, in this order:

| Word | Contents |
| --- | --- |
| 0 | 0xEC420100: magic EC42, version 1, kind 0 (sensor). Other kinds reserved |
| 1 | [31:24] sensor ID; [23:20] payload length; [19:16] ACK/NACK bits; [15:8] raw pre-read status; [7:0] flags |
| 2 | per-sensor scheduled sequence, starting at zero; increments at every deadline, including missed jobs |
| 3,4 | dispatch timestamp low/high, in okClk ticks |
| 5,6 | payload bytes: first received byte at word 5 [31:24], then descending bytes, followed by word 6; unused bytes zero |
| 7 | dispatch lateness in ticks relative to the scheduled deadline |

Flags: bit 0 protocol fault (timeout/contention), bit 1 any NACK, bit 2 new data available in pre-read status, bit 3 sensor overrun indication (where available), bit 4 dispatch at least one period late, bit 5 status read failed. Bits 6..7 reserved. Failed data reads have payload length zero and zero data. ACK bits are accumulated across status and payload transactions. Fresh is suppressed for any failed transaction.

## Sensor descriptors and configuration references

| ID | Function | Bus/address | Default ticks | Status register | Payload register/count | Fresh condition |
| --- | --- | --- | --- | --- | --- | --- |
| 0 | ADT7420 temperature | 0/0x48 | 24192000 | 0x02 | 0x00 / 2 | status bit 7 = 0 |
| 1 | HTS221 humidity (+ temperature) | 0/0x5F | 8064000 | 0x27 | 0xA8 / 4 | status bit 1 = 1 |
| 2 | LPS35HW pressure | 0/0x5C | 1344000 | 0x27 | 0x28 / 3 | status bit 0 = 1 |
| 3 | AD7156 both capacitance channels | 1/0x48 | 2016000 | 0x00 | 0x01 / 4 | status bits 1:0 = 0 |
| 4 | LSM303 magnetometer | 1/0x1E | 458182 | 0x09 | 0x03 / 6 | status bit 0 = 1 |
| 5 | LSM303 accelerometer | 1/0x19 | 252000 | 0x27 | 0xA8 / 6 | status bit 3 = 1 |

Host configuration and readback precede automatic ownership. ADT7420 uses 16-bit continuous conversion (config 0x03=0x80); its ready bit clears on an update and is set after a temperature read. [ADT7420, Tables 10–12](https://www.analog.com/media/en/technical-documentation/data-sheets/ADT7420.pdf).

HTS221 uses CTRL_REG1=0x87 (active, BDU, 12.5 Hz); bit 7 of the subaddress enables a burst. Read humidity and temperature together to release both outputs. Factory calibration remains read-only. [HTS221, sections 5.2 and 7](https://www.st.com/resource/en/datasheet/hts221.pdf).

LPS35HW uses CTRL_REG1=0x52 (75 Hz, BDU) and CTRL_REG2=0x10 (address increment). End the pressure burst at PRESS_OUT_H=0x2A to satisfy its BDU requirement. Pressure-overrun is status bit 4. [LPS35HW, sections 6.2 and 8](https://www.st.com/resource/en/datasheet/lps35hw.pdf).

AD7156 uses config 0x0F=0x19 (both channels, continuous). Both ready bits are active low. Payload is channel 1 then channel 2, each high-byte first. Raw codes alone do not establish absolute capacitance while the automatic CAPDAC may change. [AD7156, register descriptions](https://www.analog.com/media/en/technical-documentation/data-sheets/ad7156.pdf).

LSM303 magnetometer uses CRA=0x1C (220 Hz), CRB=0x20 and MR=0x00 (continuous); data order is big-endian X,Z,Y. Accelerometer uses CTRL_REG1=0x77 (400 Hz, axes enabled), CTRL_REG4=0x88 (BDU, high resolution, ±2 g); data are little-endian X,Y,Z, left justified. Acceleration overrun is status bit 7. [LSM303DLHC, section 7](https://www.st.com/resource/en/datasheet/lsm303dlhc.pdf).

The shared master uses 66 clock ticks per quarter phase: nominal 381.8 kHz before synchronizer/stretch overhead, with a nominal 1.3095 us low interval. These are design calculations, not measured bus compliance. Board rise time/capacitance still require measurement.

## Remaining interfaces

## Frame timeline extension (design recorded December 5, before integration)

The pixel FIFO remains exactly 49 bits, including its existing EOF payload semantics; A1 and A2 are unchanged. A separate A4 PipeOut carries eight-word little-endian records. WO37 is `0x22` in bits 31:24, sticky invalid-timeline bit 16, and committed available words in bits 15:0. Read complete 32-byte records only. A timeline fault requires reconfiguration before trusting associations; it does not change legacy camera capture behavior.

Kind 1 (`0xEC420101`): word 1 flags (bit 0 = EOF accepted by pixel FIFO), word 2 capture boundary ID, words 3/4 timestamp low/high, words 5..7 zero. Kind 2 (`0xEC420102`): word 1 zero, word 2 capture boundary ID, words 3/4 zero, word 5 exact A2 ring sequence, word 6 pixel count, word 7 padded blocks. Kind 1 is emitted at every capture `pix_eof` boundary, including frames later discarded for lack of a ring slot or startup flushing. It describes capture EOF generation, not exposure time or USB receipt. It cannot represent a frame whose EOF the receiver never recognized (for example loss of LVDS lock); existing receiver fatal status must also be checked.

The common 64-bit counter now runs continuously from FPGA configuration, including across sensor-controller resets. A registered Gray representation crosses into the pixel domain through two synchronizer stages and a registered binary decoder. The timestamp is the latest synchronized common time sampled at EOF, hence it lags the source clock by the CDC pipeline; it is not cycle-exact optical timing. Explicit Gray bus delay/skew constraints are required and target implementation must verify them.

Capture IDs start at zero and advance at every generated EOF. A separate UI-domain EOF ordinal advances only when the DMA actually removes an EOF token, including drain/flush. These IDs correspond only while every EOF is accepted and the pixel FIFO has not reset after the first boundary. The ring stores the consumed ID with each READY slot and publishes it with the ring's independently allocated sequence on read dispatch. This avoids assumptions that sequence equals boundary count; zero-block completions, aborts, and no-EOF timeouts do not fabricate capture events. A source EOF rejected by the pixel FIFO, pixel FIFO overflow, post-boundary reset, event-queue overflow, or output underflow invalidates the timeline permanently. IDs and time continue across ordinary acquisition stop/start. Event streams may interleave; the host must join explicit IDs, validate flags and faults, and reject missing/duplicate associations rather than zip records by arrival order. Sensor kind 0 remains on A3.

Camera frame-marker association and motor applied-command events are not defined by kind-0 sensor records. They require separate event semantics and integration tests before enabling new record kinds. No sensor timestamp should be mislabeled as a frame exposure or applied-motor timestamp.


## Motor safety/control interface (design recorded December 5, before integration)

> **Superseded motor implementation (December 7):** the original PWM endpoint text below describes the first draft and is retained as design history. The implemented motor interface is defined by the December 7 addendum at the end of this file.

The controller runs on the same 100.8 MHz `okClk` and uses the shared 64-bit tick counter. WI0B carried arm bit 0, direction bit 1 and duty in permille bits 11:2 (0..1000) in that historical draft. WI0C is a bounded run time in `okClk` ticks; WI0D tags the originating capture ID; TI40[3] latches a command. Direction changes turn PWM off, wait at least 1 ms, then wait for an applied-command record to commit before enabling PWM. PWM is 10 kHz. Every run is limited to at most 1 second; expiry, reset, disarm or invalid parameters hold EN low. New host requests during direction settling or event-FIFO backpressure replace the pending request; the FIFO handshake is suppressed on that command edge so the superseded command is not logged as applied. Repeated direction changes restart the setup interval.

Pipe A5 emits fixed 32-byte applied-command events: magic `0xEC420103`, word 1 flags (bit 0 = run command, bit 1 = direction), word 2 applied event sequence, word 3 duty permille, word 4 requested run ticks, words 5/6 the common tick timestamp, and word 7 the originating capture boundary ID (WI0D). A stop event has zero duty and duration. This is the clock edge at which the FPGA releases the motor controller to begin PWM, not a measured driver-pin edge. WO38 reports capability `0x23`, mapping enabled and safe state; WO39 reports event sequence; WO3A reports queue words and underflows; WO3B reports committed records. Sensor data remain on A3 and camera/frame events on A4.

**Motor pins deliberately remain unmapped.** The current SensorBoard_Top has no motor EN/DIR top-level ports, and the supplied sensor-board schematic does not identify which J1/J2 Pmod cable feeds the DHB1 or which DHB1 channel is wired. The mapping capability is hard-tied low in this source, so the host rejects physical output requests. A later reviewed revision must add the top-level ports and XDC locations after the connector, channel and cable orientation are confirmed, then advertise the mapping. The standalone controller simulation verifies logic only; it cannot verify electrical safety, motor direction or motion.

The tracking host can decode a bright target inside a configured ROI, reject sparse/ambiguous detections, associate the image-space error with capture IDs, and compute RMS/p95 error and loss fraction. `--motor` turns those errors into bounded proportional direction/duty requests only if WO38 reports a mapped output. A command's A5 event carries the originating frame ID and common-clock applied timestamp. Direction sign, PWM-to-motion gain, usable ROI, threshold, deadband, actuator travel and detection threshold all require calibration on the actual rig; the software defaults are starting parameters, not accepted experimental results. Host USB/software timestamps do not replace the FPGA counter.

## Historical motor implementation: Lab 8 stepper core, December 7, 2026 (superseded)

The former PWM block was replaced by `hdl/Lab8_StepperCore.v`, copied from the supplied Lab 8 controller source. Its state machine and phase sequence are preserved; the only added line is a simulation timescale directive. `hdl/Motor_Controller.v` adapts the existing WI0B/WI0C/WI0D + TI40[3] host command and A5 event FIFO to that core. The existing pixel FIFO, DDR3 ring, frame metadata, sensors, and host acquisition APIs are not changed.

WI0B bits 0/1/11:2 carried arm/direction/speed request in that historical draft. The 100..500 permille speed request now selects a fixed period table in 100.8 MHz `okClk` ticks: 100→336000, 200→288000, 300→252000, 400→224000, and 500→201600, with range buckets between those points. It is not PWM duty. Each accepted nonzero command requests one complete Lab 8 phase step; WI0C is an absolute deadline, 1..100800000 ticks, and must fit the selected period, two 1 us direction blanking intervals, 1 ms coil hold, and guard ticks. A zero speed/zero deadline is a logged stop. WI0E supplies a changing host watchdog heartbeat; TI40[4] explicitly clears sticky faults. Disarm, reset, fault, or unmapped state gates both EN outputs low.

The wrapper exports PMOD_A1/A2/A7/A8 and maps them to the Lab 8 XDC pins Y13/AA13/AA14/AB13, all LVCMOS33. EN1/DIR1 and EN2/DIR2 connect the two H-bridge outputs. The endpoint map now has 15 WireIns, WI00..WI0E. The eight-word A5 record magic is `EC420104`; word 1 has run/direction flags, word 2 sequence, word 3 step count (0 or 1), word 4 selected period, words 5/6 accepted FPGA tick, and word 7 source capture ID. This timestamp identifies acceptance into the event log and core start handshake, not measured coil energization or mechanical movement.

The tracking API retains the field name `duty_permille` for compatibility with its command call, but it represents a bounded speed request that maps to the period table. Its default 500000-tick deadline is enough for the slowest selected period plus the coil hold and dead time. Host heartbeat updates are sent while status is polled. These choices preserve the existing host call shape while replacing the incorrect PWM behavior with the supplied Lab 8 core.

That implementation was superseded after the friend ZIP was inspected; its stepper-specific endpoint semantics and evidence are historical and no longer describe the build.

## Current Part 2B motor and tracking interface: friend ZIP adaptation, December 7, 2026

`hdl/Motor_Pwm.v` implements the supplied friend's DHB1 brushed-DC motor control pattern. It runs at 100.8 MHz `okClk`. A 16-bit divider advances an 8-bit PWM phase; default divider 20 gives `100.8 MHz / (256 × 20) = 19.6875 kHz` (approximately the requested 20 kHz). Host duty is carried as 0..1000 permille in WI0B[17:8], rounded to 0..255 in `Motor_Controller.v`, and emitted as PWM/EN with direction on DIR. PMOD_A1/A7 carry the same PWM output, and A2/A8 carry the same DIR output. The XDC locations are Y13, AA13, AA14 and AB13 (LVCMOS33), copied from the Lab 8 pin assignment; physical connector/channel/cable continuity still needs confirmation.

On a direction change the core deasserts EN, waits 100 of its default 200 `okClk` cycles before changing DIR, then waits the remainder before reenabling PWM. At 100.8 MHz this is about 0.99 us before the DIR transition and 0.99 us afterward. One-shot commands use WI0C duration in okClk ticks, rounded up to 0.1 ms units, limited to one second. Continuous tracking uses WI0B[3] and WI0E's watchdog timeout (default 150 ms); every applied host refresh restarts the watchdog. A missing refresh trips the watchdog and gates EN off. TI40[3] applies/refreshes a command; TI40[4] clears a stopped sticky fault. The host rejects watchdog settings above 6553 ms because the RTL stores 0.1 ms counts in 16 bits.

The existing endpoint contract is retained: WI0B bit 0 is arm, bit 1 direction, bit 3 continuous mode, and bits 17:8 carry permille duty (chosen to avoid overlap with the mode bits); WI0C carries burst ticks; WI0D carries the source capture ID; WI0E carries PWM divider in bits 15:0 and watchdog milliseconds in bits 31:16. WO38 advertises capability/mapping and state, WO39 the applied event sequence, WO3A FIFO words/underflows, WO3B committed records, and PipeOut A5 carries eight-word records. Record magic is `EC420105`; word 1 flags are bit 0 run, bit 1 direction and bit 2 continuous; word 2 is sequence; word 3 contains raw 8-bit PWM duty; word 4 contains duration in 0.1 ms units; words 5/6 are the common 64-bit `okClk` application tick; word 7 is the source capture ID. In continuous mode the core emits an event for every accepted refresh, including unchanged duty, so frame IDs can be joined. These ticks identify FPGA control acceptance only; they exclude exposure-to-EOF, host submission time and physical motion onset.

`python/part2_tracking.py` uses a local ROI peak, a 12-bit absolute brightness floor (default 400 DN), the ROI's subsampled median and 95th-percentile background, a 180 DN default contrast margin, and a weighted centroid inside a 31×31 window. It rejects too-small or oversized foregrounds. Horizontal error is measured from `(width-1)/2`; the friend controller law has an 8 px default deadband, 95..210 PWM8 clamp, and gain 0.9 PWM counts per pixel beyond deadband. `--direction-sign` switches image-to-motor polarity. These are starting parameters; tune against recorded frames and calibrate sign/duty experimentally. The host sends one continuous refresh per processed frame and commands safe-off on invalid detection or deadband.

Focused verification on December 7 passed the XSim `motor` suite (11 checks) and `tests.test_part2_tracking_motor` (11 Python tests). The tests cover the endpoint/event schema, synthetic image detection, proportional direction/duty, PWM state sequencing, reversal blanking, watchdog stop, one-shot expiry and unmapped gating. Evidence is in the newest `build/sim/motor/` run and the command output; current focused and integration regressions passed except the full LVDS system bench, which was stopped during a long run and is unverified for this commit. No target Artix-7 implementation, LVDS timing closure, Pmod continuity, electrical motor response, tracking trial, or actuator/loop-latency measurement is established by these simulations.
