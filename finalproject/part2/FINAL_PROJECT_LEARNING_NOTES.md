# Final project learning notes: understand the system before writing RTL

Prepared from the project files and your Lab 9/10 materials on November 17, 2026.

Scope corrected November 23, 2026: you confirmed that there are no additional course-provided files. The existing lab sources are the starting point; we must implement the missing final-project blocks and build integration ourselves.

**You are building a camera-based tracking instrument, then measuring what limits it.** The camera must deliver full images quickly, six other sensors must run alongside it, and a motor must turn the camera to keep a bright target centered. A working picture and a moving motor are the starting point. The project also asks you to defend the camera's noise performance, the timing of the loop, and the tracking error using your own measurements.

This guide follows the step-by-step style of your earlier notes. It includes conceptual preparation and a dated implementation/test record. Only the tests explicitly recorded as passing have been verified; calculated examples are not bench results. Paths are relative to this file.

The working sources are in `hdl/`. The November 24 aligner/decoder now have physical LVDS input logic, subsystem integration, frame metadata, and Part 1 Python tools. See **section 24** for the overnight implementation and its verification. Section 23 remains the historical checkpoint before this work. The SPI master is still the reused lab implementation.

**Returning to the project? Start at sections 27-30 and [LVDS_DEBUG_NOTES.md](LVDS_DEBUG_NOTES.md).** On December 3 you reported that the lab parallel build succeeded, while LVDS routed but failed setup (-4.807 ns deskew) and hold (-2.347 ns serial input), so no LVDS bitstream was exported. The deskew arithmetic is now narrowed; all eight RTL suites, the expanded deskew regression, 24 host tests and 11 export-guard cases pass. Section 27 records the initial repair; section 28 records additional calibration repairs and a Vivado variable-delay experiment. Sections 29-30 record publication and six unsuccessful physical clocking experiments. The serial-input hold problem remains unresolved. This development PC still lacks the `xc7a75tfgg484-1` device package, so it cannot establish target-board timing closure. No new hardware eye, throughput or characterization measurements have been obtained in this session. Sections 24-26 preserve earlier implementation, demo and setup history.

**Part 2 current status (December 7, 2026):** the Lab 8 stepper attempt is superseded by the friend ZIP's DC motor PWM/EN/DIR pattern, integrated with the existing Part 2A FrontPanel, capture-ID, and A5 event interfaces. Target detection now uses local centroid/background-contrast checks and bounded, watchdog-refreshed PWM requests. Focused verification passed 11 RTL checks and 11 Python tests. See section 37 for interfaces, evidence, and limitations. The current integration run passed 12 of 13 RTL suites; the long LVDS system bench was stopped before a result. Host verification passed. Target Artix-7 implementation and all physical motor/tracking tests remain pending; no physical motor motion or tracking success is claimed.

## Reading route

For a first pass, read sections **1-7** to understand the hardware you will connect. Then read **8-12** for camera characterization, **13-15** for scheduling and timestamps, and **16-18** for tracking. Sections **19-22** turn that background into a work plan and self-check.

- [Requirements and deadlines](#1-what-the-project-requires)
- [What is actually in this folder](#2-what-you-can-reuse-and-what-is-missing)
- [System diagram](#3-how-the-pieces-fit-together)
- [Bandwidth and pixel format](#4-why-the-pixel-format-matters)
- [LVDS fundamentals](#5-what-changes-when-you-switch-to-lvds)
- [Alignment and the eye scan](#6-how-to-find-reliable-bits-and-word-boundaries)
- [Pixel order and the parallel comparison](#7-how-four-lanes-become-an-image)
- [Camera noise and the exposure sweep](#8-what-a-pixel-number-means)
- [Six-sensor scheduler](#13-six-sensors-on-two-i2c-buses)
- [Common timestamps](#15-putting-everything-on-one-timeline)
- [Tracking and motor control](#16-how-the-tracking-loop-works)
- [Before-RTL checklist](#20-what-to-write-down-before-writing-rtl)
- [Questions and short answers](#22-check-your-understanding)
- [November 24 implementation and presentation notes](#23-implementation-record-november-24-2026)
- [Current Part 1 implementation and verification](#24-part-1-overnight-implementation-november-24-25-2026)
- [Remaining bench acceptance checklist](#2411-remaining-acceptance-checklist)
- [Nine-item demo walkthrough](#25-nine-item-demo-walkthrough-november-28-2026)
- [Git publication and lab-computer setup](#26-git-publication-and-lab-computer-setup-november-28-2026)

## 1. What the project requires

The project has 200 points. The following comes from the saved [project overview][brief], [Part 1][p1], and [Part 2][p2], rather than a live Canvas check.

| Part | Points | What you must establish |
| --- | ---: | --- |
| 1a: fast camera link | 40 | LVDS at 40 MHz `CLK_IN`; full 648 x 488 frames delivered to the host at at least 350 fps for at least 30 seconds; counted drops; measured eye scan; parallel/LVDS image correlation; justified pixel format |
| 1b: camera characterization | 45 | Exposure sweep, linearity, SNR, conversion gain, read noise, full well, dynamic range, and a QE estimate with assumptions and uncertainties |
| 2a: six sensors | 25 | All six scheduled at their required rates within 0.5%, concurrently with at least 350 fps video; common timestamps; frame markers; no ACK errors or lost telemetry records |
| 2b: closed-loop tracking | 50 | Actuator characterization (15), measured tracking (15), latency (10), and a measured error budget (10) |
| Individual report | 40 | Explain the results, include all three tracking trials, compare timing limits, and identify the dominant limitation |

### Dates recorded in the PDFs

| Item | Saved requirement |
| --- | --- |
| Part 1 upload | Overview says **December 8 and 9**; the Part 1 assignment header says **December 9 at 10 a.m.** |
| Part 2 upload | **December 15 at 1:30 p.m.**, before the demonstration |
| One live demonstration covering both parts | **December 15, 2026, 1:30-4:30 p.m. Central** |
| Report | **December 15 by midnight**, one PDF named `final_report.pdf` |

The overview's later upload table says Part 1 is due before the demonstration, but its schedule and the detailed Part 1 instructions explicitly require the earlier milestone upload. **Plan around the earlier Part 1 deadline and confirm the December 8/9 assignment for your section.** These saved documents do not resolve that distinction.

Part 1 needs separate Verilog/Python files **plus data and plots**. Part 2 needs separate Verilog/Python files. The handouts state a 10% penalty per 5 hours of lateness and zero for a demonstrated part with no code submitted. Nothing is due during Thanksgiving break or in the first days afterward. [Sources: overview pp. 1-2, 5; Part 1 pp. 1, 6; Part 2 pp. 1, 4.]

## 2. What you can reuse and what is missing

### Your earlier work

| Resource | Why it matters now |
| --- | --- |
| [Lab 9 learning notes][lab9] | Camera startup/reset, request pulses, SPI transactions, counters, and clock-domain crossings |
| [Lab 10 learning notes][lab10] | Four-pixel entries, FIFOs, DDR3, DMA, the frame ring, USB transport, and bandwidth |
| [Lab 10 interface contract][contract] | Exact 48-bit pixel payload and end-of-frame convention |
| [CMV300 controller][ctrl] and [SPI master][spi] | Reusable camera control; the faster data path does not replace SPI configuration |
| [Parallel capture module][capture] and [capture core][core] | A reference for frame handling and a working approach to the same camera's parallel interface |
| [Write DMA][wdma], [read DMA][rdma], [frame ring][ring] | Supplied downstream image transport that the final handout says stays unchanged |
| [Camera Python][camera_py] | Register setup, packed-12-bit decoding, lane remapping, and existing LVDS diagnostic helpers |
| [I2C interface placeholder][i2c] and [sensor-board reference][board] | The copied master is still a stub; its header describes the interface, while the board reference covers addresses, registers, byte ordering, and conversion formulas |

The earlier notes record simulation successes and hardware work that was still pending when they were written. Treat that as historical status. The November 17 review did not run a new FPGA build, simulation, or board test. Later checks and implementation results are recorded in the dated implementation section below.

### Our starting point and the missing implementation

There is no separate course starter package to obtain. The local Lab 10 copy contains the reusable DDR3 path, but **the final-project additions still need to be implemented**:

- Its [camera subsystem][subsystem] explicitly instantiates the parallel capture core and ties `lvds_status` to zero.
- Its [top level][top] says the six-sensor scheduler belongs to the final project. Scheduler bus outputs, telemetry output data, and status are tied off.
- Its `I2C_Transmit.v` is also a stub that leaves the bus released and never completes a transaction. Part 2 needs a completed master adapted to the required interface; the file's presence does not establish working I2C support.
- I did not find `CMV300_Lvds.v`, `Sensor_Sequencer.v`, a final-project telemetry implementation, or the referenced `constraints/lvds/cmv300_lvds.xdc` in this folder.
- Python commands, HDL comments, and optional testbench branches mention LVDS features. Those references do not supply the missing implementation.

**We own the receiver wrapper, sensor sequencer, telemetry record contract/FIFO, LVDS constraints, and build integration.** Define their interfaces explicitly against the existing top level and host helpers. FPGA input buffers, delays, deserializers, and other vendor primitives are building blocks instantiated or generated through Vivado; they are not evidence that a course-written receiver wrapper exists. Reuse the existing FrontPanel/MIG resources and image-transport contract. Do not wait for another download to begin implementation.

### Datasheet version matters

The local [CMV300 PDF][cmv] is v2.1. It has old/conflicting clock and PLL information. The manufacturer's [v2.11 datasheet][cmv_new], section 5.10, puts PLL setting **155** in the 32-50 MHz range, consistent with the existing host code's 40 MHz setting. That newer document also changes the reduced-bit-depth alignment examples. Use **12-bit LVDS** for the architecture discussed here and confirm configuration against the applicable sensor documentation, our receiver design, and the board's sensor variant. Do not copy the old PLL table indiscriminately.

## 3. How the pieces fit together

```mermaid
flowchart TD
    CAM[CMV300 camera] -->|Four data lanes and control lane| RX[Your LVDS receiver]
    RX -->|48-bit payload plus EOF token| FIFO[Given pixel FIFO]
    FIFO --> WD[Given write DMA]
    WD --> DDR[DDR3 frame buffers]
    DDR --> RD[Given read DMA and USB pipe]
    RD --> PC[Host acquisition and image processing]
    PC -->|Direction and duty command| PWM[FPGA motor control and timeout]
    PWM --> DRIVER[Pmod DHB1 and motor]
    DRIVER -->|Rotates camera| CAM
    PC -->|Configuration over SPI| CAM
    SENS[Six I2C sensor functions] --> SEQ[Hardware scheduler and I2C masters]
    SEQ --> TEL[Telemetry FIFO]
    TEL --> PC
    TIME[Common FPGA timestamp counter] -.-> SEQ
    TIME -.-> MARK[Frame and applied-command events]
    MARK --> TEL
```

This is a conceptual division of responsibilities. The handout does not require this exact placement of the centroid/controller; host processing is one practical starting point. We must define how the timestamp and telemetry interfaces connect and keep the RTL and host decoder consistent.

Three flows coexist:

1. **Control:** startup, SPI register settings, exposure, acquisition enable, and motor commands.
2. **Image data:** sensor pixels, receiver, FIFO, DDR3, USB, and host arrays.
3. **Measurement records:** sensor readings, frame identities, timestamps, errors, and motor events.

SPI carries configuration rather than image pixels. A timestamp describes an event rather than the time Python happens to display it. Keeping these meanings clear makes the later measurements possible.

### Terms you will keep seeing

| Term | Meaning here |
| --- | --- |
| LVDS | Low-voltage differential signaling: a bit is represented by the difference between two wires |
| Source-synchronous | The sensor sends a clock alongside its data |
| DDR sampling | Capture data on both clock edges; separate from the DDR3 frame-buffer memory |
| Deserializer | Converts a fast stream of serial bits into slower parallel groups |
| Data eye | Range of sample timing over which the bits decode reliably |
| Word alignment | Finding which serial bit starts each 12-bit word |
| CDC | Clock-domain crossing: moving an event or data between different clocks safely |
| DN | Digital number: a raw pixel code, not yet a count of electrons |
| ROI | Region of interest: the selected image patch used for analysis |
| ODR | Output data rate: how often a sensor produces a new conversion |
| PWM | Pulse-width modulation: switching the motor drive on for a selected fraction of each period |
| Latency | Elapsed time between specified events |
| Jitter | Variation in timing or measured position across repetitions; always say which |

## 4. Why the pixel format matters

### Work out the required traffic first

```text
Pixels per full frame = 648 * 488 = 316,224
Pixels per second at 350 fps = 110,678,400
Frame interval at 350 fps = 1 / 350 = 2.857 ms
```

| Transport representation | Bytes per frame, before block padding | Payload rate at 350 fps |
| --- | ---: | ---: |
| One 16-bit word per pixel | 632,448 | 221.3568 MB/s |
| Packed 12-bit pixels | 474,336 | 166.0176 MB/s |
| Tightly packed 10-bit pixels, hypothetical | 395,280 | 138.3480 MB/s |
| One byte per pixel, hypothetical | 316,224 | 110.6784 MB/s |

Here MB/s means decimal millions of bytes per second. The last two rows illustrate the arithmetic; they are **not interchangeable formats for the supplied DMA**.

The inherited transport already packs 12-bit values. Each full frame is padded to 1024-byte BTPipe blocks:

```text
ceil(474336 / 1024) = 464 blocks
464 * 1024 = 475,136 transferred bytes/frame
Padding = 800 bytes/frame
475136 * 350 = 166,297,600 bytes/s = 166.2976 MB/s
```

The sustainable pipe rate must exceed that requirement with room for the rest of the workload. **Use your measured sustained bandwidth**, not the USB nameplate rate. The handout expects 16-bit transport to be too expensive and packed transport to fit, but this folder does not establish your actual bench bandwidth.

For a measured pipe throughput `B` in bytes/s, the transport-only upper bound is:

```text
fps_limit = B / 475136
```

This ignores host processing costs and other bottlenecks. At 480 fps, the same padded format would require about **228.07 MB/s**, so sensor output rate and host delivery rate can differ substantially.

### Preserve the Lab 10 boundary

The [interface contract][contract] defines:

```text
pix_data[47:36] = pixel/lane 3
pix_data[35:24] = pixel/lane 2
pix_data[23:12] = pixel/lane 1
pix_data[11:0]  = pixel/lane 0

FIFO word[48]   = end-of-frame token
FIFO word[47:0] = payload
```

In parallel mode, a 10-bit pixel was zero-extended into each 12-bit field. In the proposed LVDS mode, each field holds a full 12-bit value. One complete image still contains **79,056 four-pixel entries**.

The write DMA produces a packed byte stream. For two 12-bit values `p0` and `p1`:

```text
byte 0 = p0[7:0]
byte 1 = {p1[3:0], p0[11:8]}
byte 2 = p1[11:4]

Example: p0 = 0x123, p1 = 0xABC -> bytes 23 C1 AB
```

Python may unpack these into `uint16` arrays for convenience. That does not mean 16 bits per pixel went over USB. Bit depth, FIFO field width, wire representation, and host array type are distinct choices.

### A ring buffer handles temporary delays

The three-slot ring lets acquisition and host reading overlap. It cannot fix a permanent mismatch between production and consumption. Track complete-frame sequence numbers and drops. A dropped whole frame should produce a detectable gap; corrupted or mixed frame contents are a different failure.

For tracking, a large queue also makes the controller act on old pictures. Log the acquisition rate, host delivery rate, frames actually evaluated by the controller, and any frames deliberately skipped. Do not silently count display refreshes as delivered frames.

## 5. What changes when you switch to LVDS

### Parallel versus serial

Lab 10 received one 10-bit sample on ten data wires. LVDS sends each pixel's bits serially over differential pairs, with four data lanes operating together. The sensor also supplies one serialized control lane and one differential clock pair.

At the required 40 MHz input clock in 12-bit LVDS operation:

| Quantity | Value and meaning |
| --- | --- |
| Camera `CLK_IN` | 40 MHz, supplied by FPGA clocking |
| Serial rate per lane | `12 * 40 MHz = 480 Mbit/s` |
| Returned differential clock | 240 MHz, with data on both edges |
| Bit interval, or UI | `1 / 480 MHz = 2.083 ns` |
| Complete words per data lane | 40 million 12-bit words/s |
| Four-lane active pixel rate | 160 million pixels/s, before blanking and exposure overhead |

These relationships are in the local CMV300 datasheet, sections 3.5-3.6 and 4.1. The data is sent **LSB first**. The serializer/deserializer output pin order must still be checked; “LSB first” alone does not tell you which FPGA `Q` output contains which bit.

**40 MHz is not the clock rate at which you can sample the serial input directly.** The receiver's dedicated input circuitry handles the fast sampling and hands slower groups to the fabric.

### The receiver stages

```text
Differential pins
    -> differential input buffer
    -> adjustable input delay
    -> dedicated deserializer
    -> assemble and align 12-bit words
    -> interpret control word
    -> emit valid four-pixel entries and frame-end tokens
```

| Stage | What you need to understand before configuring it |
| --- | --- |
| Differential buffer | Uses the P/N pair and the correct I/O standard/termination for the actual bank |
| Input delay | Moves the sampling relationship away from transitions; each lane can need a different tap |
| Deserializer | Uses the incoming clock to collect serial bits; produces groups for fabric logic |
| Word assembler/aligner | Establishes bit order and 12-bit boundaries across successive groups |
| Control decoder | Decides which words are image data and which mark line/frame activity |
| FIFO interface | Preserves payload width, ordering, EOF semantics, reset behavior, and CDC |

Do not assume `ISERDESE2` has a native 12-bit DDR setting. AMD lists DDR widths of **4, 6, 8, 10, and 14**. A possible architecture is 6-bit DDR deserialization followed by assembling pairs into 12-bit words; we must design and verify the wrapper's clocking and bit order. At 480 Mbit/s, those 6-bit groups arrive at 80 MHz. [AMD ISERDESE2 reference][iserdes].

### Configuration topics to recognize

The camera still needs the Lab 9 startup/reset sequence and SPI upload. Relevant registers include:

| Camera setting | Purpose |
| --- | --- |
| `Enable_LVDS` pin | Select the LVDS interface |
| Register 57 | Select number of output channels; four-lane setting is 0 |
| Registers 61-62 | Data-lane training word; default is `0x055` |
| Register 68 | Select output bit mode; 0 selects 12-bit |
| Register 81 | Enable the required output channels |
| Register 83 | PLL range appropriate to the chosen input clock and sensor documentation |
| Registers 1-2, 35-38 | Row count and subsampling; the acceptance run needs full 648 x 488 data |
| Registers 42-44 | Exposure setting |

Define and verify the clock-switch/reset procedure with our receiver. The existing host code changes the 25/40 MHz clock selection while the camera is reset and then configures the matching PLL range. A fast link does not overcome an exposure that limits frame production.

## 6. How to find reliable bits and word boundaries

There are two separate alignment problems.

**Bit timing:** sample each bit far enough from the transition that noise, skew, and jitter do not change the decision.

**Word timing:** decide which of the serial bits is bit zero of the 12-bit word. You can sample every individual bit correctly while grouping them into the wrong words.

### Training gives you a known answer

The sensor sends the programmable training word on the four data lanes when they are not carrying valid pixels. Compare the reconstructed words with the expected value and search candidate boundaries until they agree repeatedly.

The control lane is different. It continuously sends status. When the camera is idle, its expected word is **`0x080`**, because bit 7 is one and the other bits are zero. It does not emit the programmable data-lane training word. [Local datasheet sections 4.1.4-4.1.5, pp. 21-22.]

Repeated all-zero or all-one patterns cannot identify a word boundary. A pattern with a shorter repeating period can leave several rotations indistinguishable. Use a pattern whose rotations distinguish the alignment being tested.

### A useful conceptual sequence

1. Establish stable clocks, reset the receive logic, and wait for delay calibration readiness.
2. Hold the sensor in an idle/training condition.
3. For each data lane and the control lane, sweep delay taps and evaluate candidate word alignments.
4. At each candidate, observe many words and record tested-word and error counts.
5. Identify a contiguous passing interval and choose its middle.
6. Recheck the chosen settings, then admit image data only after all lanes are ready.
7. Hold the alignment during valid image traffic. Retrain deliberately after reset or loss of reliable lock.

This is a suggested design sequence, not a port contract. Depending on the wrapper, the boundary search may use primitive BITSLIP, a fabric word window, or both. When using `ISERDESE2` BITSLIP, AMD specifies a one-`CLKDIV`-cycle assertion and waiting at least three `CLKDIV` cycles in DDR mode before evaluating the result. Its DDR shifts are not a simple one-position rotation on every invocation. [UG471, BITSLIP discussion][ug471].

### What the eye scan measures

For every tap, ask: **does the expected training word decode correctly over the whole observation window?** Record the data, not just the first successful setting.

Example only, using nominal 78 ps steps:

```text
Tap:       0 ... 7 | 8 9 10 11 12 13 14 15 16 17 18 19 20 | 21 ... 31
Result:     fail  |                 pass                 |    fail
Chosen tap: 14

First-to-last passing-tap span = 20 - 8 = 12 steps
Estimated span = 12 * 78 ps = 936 ps
Left margin  = (14 - 8) * 78 ps = 468 ps
Right margin = (20 - 14) * 78 ps = 468 ps
```

There are **13 passing settings but 12 intervals between their centers**. State your convention rather than silently treating them as the same eye width. The true failure boundaries lie between sampled taps, so report the scan's resolution and whether the passing interval reaches a scan limit. An eye that reaches the scan boundary may be only partially measured.

The existing Lab 10 LVDS interface comments assume a 200 MHz IDELAY reference and nominal 78 ps taps. Confirm the final wrapper's reference and the device timing specification before converting your results to ps. Delay control calibrates the delay elements; it does not automatically discover the best tap for your board. `IDELAYE2` supports tap settings 0-31. [AMD IDELAYE2 reference][idelay].

Temperature, cable/board skew, jitter, and setup/hold requirements consume timing margin. A passing ideal simulation cannot measure the physical eye. Conversely, a good eye cannot prove that you put the pixels in the right image positions.

## 7. How four lanes become an image

### Decode the control lane

| Control-word bit | Meaning |
| --- | --- |
| 0 | `DVAL`: image data valid |
| 1 | `LVAL`: active line readout |
| 2 | `FVAL`: active frame readout |
| 3 | Frame overhead timing (`FOT`) |
| 4-5 | Integration status |
| 7 | Constant one |
| 6, 8-11 | Constant zero |

Use the validity information to distinguish image pixels from training words. LVDS supplies an explicit frame-valid bit; the parallel core's “long LVAL-low gap” detector is not automatically the right framing method here. Define the frame-end event and emit exactly one EOF token per accepted frame, after its data.

A single LVDS line burst spans **two image rows** in four-lane mode. Do not reuse the parallel interpretation “one LVAL burst equals one row” without adapting it.

### The four simultaneous words are not adjacent raster pixels

The datasheet's Figure 19 and Python's `_frame_from_flat()` use this arrangement. With zero-based software indices, for row-pair `k` and burst index `j = 0..323`:

| Lane | Destination |
| --- | --- |
| Out1 | `image[2*k, j]` |
| Out2 | `image[2*k, j + 324]` |
| Out3 | `image[2*k + 1, j]` |
| Out4 | `image[2*k + 1, j + 324]` |

For the first word group:

```text
Out1 = row 0, column 0
Out2 = row 0, column 324
Out3 = row 1, column 0
Out4 = row 1, column 324
```

One burst gives `324 * 4 = 1296` pixels, or two rows. A full frame contains `488 / 2 = 244` such bursts. The inherited host reconstruction expects Out1 in the lowest 12-bit field and Out4 in the highest. Check physical orientation and any image-flip settings separately.

This is why keeping the same FIFO format does not mean keeping the same raster interpretation. The DMA can store lane-order data without knowing its image coordinates; Python rearranges it after unpacking.

### Use the parallel image as an independent check

Capture the same static, textured scene through both interfaces. Keep the camera, focus, illumination, and exposure as comparable as possible. Reconstruct both into the same spatial coordinates and calculate Pearson correlation over matching pixels:

```text
r = covariance(parallel, LVDS) / (std(parallel) * std(LVDS))
```

Use a scene with spatial variation; a completely uniform image has little or no useful variance for correlation. Avoid saturation. Account for the 10-bit versus 12-bit code scales; correlation tolerates a positive linear scale/offset, but it does not prove exact gain or every pixel's correctness.

Report the correlation, show both images, and inspect a suitably scaled difference image. Row-pair swaps, half-image swaps, bit reversal, inversion, or a one-word lane skew can all produce plausible-looking but incorrect pictures. Investigate and document any remapping instead of selecting whichever arrangement gives a pleasing image. [Part 1 p. 2; local datasheet pp. 18-22; camera Python.]

## 8. What a pixel number means

The physical chain is:

```text
Light reaches pixel -> photoelectrons accumulate during exposure
    -> charge becomes voltage -> ADC produces a digital number (DN)
```

A 12-bit output provides codes from 0 through 4095. That range says nothing by itself about how many electrons produced a code or how much noise it contains.

| Quantity | Meaning |
| --- | --- |
| Conversion gain `K`, electrons/DN | Number of electrons corresponding to one DN; this is the convention used by the assignment |
| Read noise | Random variation from reading/converting the pixel, present even in darkness |
| Shot noise | Randomness in detected photon/electron counts; for mean `N` electrons, variance is approximately `N` |
| Fixed pattern | Repeatable pixel-to-pixel offsets or sensitivity differences |
| Full well | Charge capacity before the usable response saturates |
| Dark offset | Baseline DN even without illumination |
| Dark current | Thermally generated signal that accumulates during exposure |

Some references define conversion gain in **DN/electron**, the reciprocal of `K`. Always carry units. The local datasheet quotes approximately 0.2 LSB/electron at the recommended 12-bit gain, corresponding to **5 electrons/DN**. Those are comparison values, not your measurement.

The lecture's nominal example uses 20,000 electrons of full well and 20 electrons of read noise. Your analog gain, ADC configuration, temperature, and clipping can change the observed result. Preserve raw linear data for analysis; a contrast-stretched display image is not suitable input.

## 9. The exposure sweep and why you need two frames

### Capture a reproducible dataset

Following Part 1 pp. 3-5:

1. Illuminate a white target evenly or use a diffuser. Set focus, then keep the setup fixed.
2. Measure target illuminance in lux and record the meter/app used.
3. Fix gain, bit depth, clock configuration, target position, lighting, and ROI.
4. Sweep about 15 exposure settings, from the minimum to slightly beyond saturation.
5. Save consecutive raw frames `A` and `B` at every setting, with exposure and frame identity.
6. Capture a dark pair with the lens capped at the shortest exposure.
7. Record camera temperature before and after the sweep.

### Exposure setting versus actual integration time

The existing host helper uses the nominal mapping `exposure = register_value * 325 / CLK_IN`. One count is 8.125 microseconds at 40 MHz, versus 13 microseconds at 25 MHz. However, actual integration includes light-sensitive frame overhead. For `reg58 = 44`, the newer datasheet gives:

```text
t_actual = ((E - 1)*325 + 163 + 48*44) / f_CLK_IN
         = (E + 6)*325 / f_CLK_IN
```

Here `E` is the exposure register value. Verify the applicable timing before labeling plots or estimating QE; save the actual register settings. [Manufacturer datasheet, section 5.1][cmv_new].

The lecture also recommends long-exposure dark frames. Take those when practical to check dark-current growth; the detailed Part 1 minimum explicitly asks for the shortest-exposure dark pair. If dark signal changes appreciably with exposure, use matched dark measurements or a documented dark model.

For an image shaped `(488, 648)`, one exact central 100 x 100 ROI is `image[194:294, 274:374]`. That is 10,000 pixels. Use the same ROI throughout.

### Compute these quantities

Convert unsigned image arrays to floating point **before** addition or subtraction to avoid overflow or unsigned wraparound.

```python
# Conceptual analysis snippet, assuming A, B, dark_A, dark_B are ROI arrays.
a = A.astype(float)
b = B.astype(float)
pair_mean = (a + b) / 2
mu_raw = pair_mean.mean()
sigma_temporal = (a - b).std(ddof=1) / (2 ** 0.5)
sigma_spatial = pair_mean.std(ddof=1)
dark_mean = ((dark_A.astype(float) + dark_B.astype(float)) / 2).mean()
signal = mu_raw - dark_mean
```

Store both raw mean and dark-subtracted signal. The handout writes “mean signal” in several formulas. For physical photon-transfer/SNR analysis, distinguish actual light-generated signal from the electronic baseline, and state the convention on your plots.

### The subtraction argument

For one pixel, model two stable-scene frames as:

```text
A = true signal + fixed pixel offset + random noise A
B = true signal + fixed pixel offset + random noise B

A - B = random noise A - random noise B
```

If the random components are independent and have the same variance `sigma^2`:

```text
variance(A - B) = sigma^2 + sigma^2 = 2 * sigma^2
sigma = std(A - B) / sqrt(2)
```

That is the reason for `sqrt(2)`. Fixed pattern cancels only to the extent that it and the illumination remain stable. Flicker, motion, or temperature drift between frames contaminate the difference.

The spatial spread of `(A+B)/2` still includes fixed pattern and illumination nonuniformity. Its random temporal variance is halved by averaging the pair. It is useful for comparison, but it is not a direct read-noise measurement.

## 10. Extracting linearity, gain, and read noise

### Linearity

Below saturation, doubling exposure should approximately double the light-generated signal. Fit a straight line versus exposure in a stated unsaturated range. Report:

- The fit and `R^2`.
- The largest absolute residual as a percentage of full scale, and its exposure.
- Temporal-noise error bars as requested by the assignment.
- Spatial spread versus exposure on the same axes, with clear units/legend.

For 12-bit DN, a stated full-scale convention is 4095 DN:

```text
nonlinearity_percent = 100 * max(abs(measured - fitted)) / 4095
```

Use the fitted range when reporting fit residuals and identify the excluded saturated samples. Check the **maximum pixel value and clipped-pixel count**, not only the ROI mean. A partly saturated ROI already biases noise measurements. The requested temporal-noise bars describe pixel noise, not the standard error of the 10,000-pixel mean.

### Photon transfer: variance versus signal

Let the mean detected charge be `N` electrons and the conversion gain be `K` electrons/DN:

```text
Signal S in DN = N / K
Shot variance in DN^2 = N / K^2 = S / K

Total temporal variance V = S / K + sigma_read_DN^2
```

Fit the unsaturated, shot-noise-dominated region:

```text
V = m*S + b
K = 1/m                         [electrons/DN]
read noise in DN = sqrt(b)
read noise in electrons = K*sqrt(b)
```

This straight-line fit uses **variance**, not standard deviation. Use dark-subtracted signal for `S`; a nonzero baseline otherwise shifts the intercept and prevents reading it directly as read-noise variance.

Example only:

```text
Measured fit assumed for illustration: m = 0.20, b = 16 DN^2
K = 5 electrons/DN
Read noise = 4 DN = 20 electrons
```

Cross-check with the shortest-exposure dark pair:

```text
read_noise_dark_DN = std(dark_A - dark_B) / sqrt(2)
read_noise_dark_e = K * read_noise_dark_DN
```

A negative fit intercept is a warning about uncertainty, fit selection, or model assumptions. Do not take its absolute value to manufacture a read-noise number. Compare the two estimates, repeat when needed, and discuss differences such as drift, flicker, clipping, or a poorly isolated shot-noise region.

### Full well

Locate the departure from linear response near saturation. Convert a stated usable saturation signal into electrons:

```text
N_full_well_estimate = K * (saturation_DN - dark_DN)
```

Distinguish the physical pixel full well from ADC/output clipping. Your measured limit may be the configured camera system's usable charge range. State the onset criterion rather than assuming that code 4095 proves the photodiode is full. [Part 1 pp. 4-5; lecture slides 3-9.]

## 11. SNR and dynamic range

For light-generated signal `S` in DN:

```text
SNR = S / sigma_temporal
SNR_dB = 20 * log10(SNR)
```

Plot SNR against signal on log axes. In the read-noise-dominated region, noise is approximately constant, so SNR grows in proportion to signal: **slope 1**. In the shot-noise-dominated region, noise grows as the square root of signal, so SNR grows as its square root: **slope 1/2**.

The crossover occurs when shot-noise variance equals read-noise variance:

```text
N_crossover = read_noise_e^2
S_crossover = N_crossover / K
```

With the lecture's illustrative 20-electron read noise and `K=5`, the crossover is 400 electrons or 80 DN above dark. Report your own measured crossover, peak SNR as a ratio and dB, and the exposure where that peak occurs. Do not accept the artificially small variance of clipped pixels as excellent SNR.

Dynamic range describes the range from the noise floor to the usable maximum signal:

```text
DR = full_well_e / read_noise_e
DR_dB = 20 * log10(DR)
```

The lecture example gives:

```text
DR = 20000 / 20 = 1000 -> 60 dB
Shot-limited peak SNR approximately sqrt(20000) = 141 -> 43 dB
```

These numbers differ because peak SNR includes shot noise at high signal, whereas dynamic range compares maximum signal with the low-signal read-noise floor. If measured DR is lower, determine whether usable full well is smaller, read noise is larger, or both. [Part 1 pp. 4-5; lecture slide 9.]

## 12. Quantum efficiency and the additional lecture topics

QE is detected photoelectrons divided by incident photons. Conversion gain tells you the electrons; the lighting and optics model estimates the photons.

### Follow the units through the photometric chain

Let `E_target` be measured target illuminance in lux, `rho` the target reflectance, `tau` lens transmission, `F` the lens f-number, `eta_v` the assumed source luminous efficacy in lm/W, and `lambda` an effective wavelength.

```text
Target luminance L = E_target * rho / pi                 [cd/m^2]
Image-plane illuminance E_image = pi * L * tau / (4*F^2) [lux]
Image-plane irradiance H = E_image / eta_v               [W/m^2]
Photon energy = h*c/lambda                              [J/photon]
Pixel area = (7.4e-6 m)^2 = 5.476e-11 m^2
Photon rate per pixel = H * pixel_area / photon_energy  [photons/s]
Photons during exposure = photon_rate * exposure_s     [photons]
Photoelectrons = (mean_DN - dark_DN) * K                 [electrons]
QE = photoelectrons / photons_during_exposure           [dimensionless]
```

**Multiply photon rate by exposure time.** Dividing electrons by photons/second does not produce QE. Use a nonsaturated exposure well inside the linear region. Constants are `h = 6.62607015e-34 J*s` and `c = 299792458 m/s`.

The handout uses a diffuse-target, near-axis optics approximation. Record each assumption and uncertainty: lux measurement, reflectance, transmission, f-number, source efficacy/spectrum, effective wavelength, and geometry. State exposure and measured `K` uncertainty too. White light is not monochromatic; the effective wavelength and efficacy are approximations.

A useful sensitivity check is that inferred QE scales with `F^2` under this model. A 10% f-number error can produce about a 20% QE error. Evaluate reasonable upper/lower assumptions and show a range. A value above 100% signals a problem with the assumptions, gain, units, or measurement; do not silently clip it to 100%.

This is explicitly an **order-of-magnitude estimate**, not a calibrated spectral QE measurement. Compare honestly with the datasheet's wavelength-dependent response. [Part 1 p. 5; lecture slide 10.]

### Topics in the lecture beyond the detailed Part 1 checklist

| Topic | What to learn | Scope in the supplied handouts |
| --- | --- | --- |
| Dark current | Dark mean versus exposure; slope times `K` estimates electrons/pixel/s; temperature matters | Useful diagnostic; long darks are recommended by the lecture |
| DSNU | Variation of pixel dark offsets after averaging away temporal noise | Background for understanding fixed pattern |
| PRNU | Variation of pixel sensitivity under uniform illumination | Background; uneven illumination can imitate it |
| MTF | Contrast retention versus spatial frequency; slanted edge -> edge spread -> derivative -> line spread -> Fourier magnitude | Lecture suggests bringing a target; detailed Part 1 grading checklist does not explicitly require MTF |
| Global-shutter leakage | Light reaching storage during readout can leave artifacts | Lecture background, not an explicit standalone requirement here |

If measuring MTF, report a normalized curve and MTF50 with units. The 7.4 micrometer pitch gives a Nyquist frequency of about 67.6 cycles/mm, or 0.5 cycles/pixel. The lecture's slanted-edge method uses roughly a 5-degree edge to sample different subpixel phases across rows. Do not let this optional extension displace the required exposure sweep and fast-link measurements.

Global shutter means the pixels share an exposure interval. It does **not** make exposure duration zero or make frame delivery instantaneous. That distinction matters for motion blur and timestamps later. [Lecture slides 11-19.]

## 13. Six sensors on two I2C buses

The six entries are six sensor functions. The LSM303 contains the accelerometer and magnetometer in one package, but they have different I2C addresses, rates, and data formats.

| Sensor | Bus | 7-bit address on this board | Project rate | Corresponding period |
| --- | ---: | --- | ---: | ---: |
| ADT7420 temperature | 0 | `0x48` with address pins low | Approximately 4.2 Hz | 240 ms means **4.1667 Hz** |
| HTS221 humidity | 0 | `0x5F` | 12.5 Hz | 80 ms |
| LPS35HW pressure | 0 | `0x5C` with SDO low | 75 Hz | 13.3333 ms |
| AD7156 capacitance | 1 | `0x48` | Approximately 50 Hz | Approximately 20 ms |
| LSM303 magnetometer | 1 | `0x1E` | 220 Hz | 4.54545 ms |
| LSM303 accelerometer | 1 | `0x19` | 400 Hz | 2.5 ms |

Rates come from Part 2 p. 1; addresses and register behavior are in the [board reference][board] and its underlying [sensor datasheets][sensor_sheets]. The two `0x48` devices can coexist because they are on different buses. The accelerometer's 400 Hz is the configured project target, not a claim that every accelerometer operating mode tops out there.

### Sensor setup must match the requested rate

A scheduler cannot make a powered-down sensor convert or turn a low-ODR setting into a high-ODR setting. Before scheduling reads, inspect the corresponding configuration and data-ready behavior.

| Sensor | Configuration/data detail to verify |
| --- | --- |
| ADT7420 | Conversion mode and resolution; temperature high/low bytes; 240 ms conversion cadence |
| HTS221 | Leave power-down, select 12.5 Hz, configure block-data update; use calibration registers for physical units; multi-byte subaddress auto-increment |
| LPS35HW | Select 75 Hz and coherent output reads; pressure is a 24-bit quantity; verify address auto-increment |
| AD7156 | Channel selection and conversion timing; determine whether the record contains one or both channels and whether both are fresh |
| Magnetometer | Continuous mode and 220 Hz ODR; output byte order is **X, Z, Y**, high byte first |
| Accelerometer | Select 400 Hz, axes and resolution/range; output is little-endian and its meaningful bits depend on the selected mode |

A 7-bit I2C address is not the same as the transmitted address byte. For address `0x48`, the write address byte is `0x90` and the read address byte is `0x91`. Match the existing master's interface rather than shifting an already-shifted address again.

Block-data update and appropriate multi-byte reads prevent combining bytes from different conversions. ACK success establishes a completed bus transaction, not that a new physical sample was available.

### Poll rate, conversion rate, and changing values

These are three different observations:

- The scheduler attempted a read.
- The sensor completed a new conversion.
- The numeric result changed.

At 100 Hz polling, the ADT7420 is read every 10 ms, but a nominal conversion takes 240 ms. Expect roughly 24 polls per conversion and repeated register contents. At a steady temperature, even genuinely new conversions may return the same quantized value. Use status/data-ready information when available rather than counting only value changes as new samples.

The assignment asks for this oversampling demonstration precisely because a stream of successful reads can look like a fast sensor. The saved requirement's “approximately 4.2 Hz” should be interpreted alongside its explicit 240 ms period. **4.2000 and 4.1667 differ by about 0.8%, larger than the 0.5% tolerance**; confirm the grading reference rather than rounding that away.

## 14. How the scheduler should think about time

### Each sensor needs its own deadline

A software loop that reads each sensor and sleeps afterward adds transaction and software time to the requested period. A hardware schedule should define when each read is due and separately handle when its bus becomes available.

Conceptually:

```text
For each sensor:
    keep next_deadline and period

For each bus:
    when idle, select a due sensor according to a defined policy
    launch its transaction
    keep the transaction identity until it completes
    emit one complete result/error record

Advance recurring deadlines from their previous scheduled time.
Record lateness and decide explicitly what happens to missed deadlines.
```

Advancing `next_deadline += period` preserves the intended cadence. Replacing it with `completion_time + period` adds transaction duration repeatedly and lowers the achieved rate. If the system is late, do not issue a burst of back-to-back reads and pretend those are evenly timed fresh conversions.

The two buses can work concurrently, but each bus serves its devices one transaction at a time. Define arbitration for simultaneous deadlines and hand bus ownership between host access and the sequencer only when the affected masters are idle. The final handout calls for one master per bus; the copied Lab 10 top currently uses a single host-selected master.

### Rounded milliseconds can fail the tolerance

The handout's period list is illustrative. In fact some periods do divide others; its practical point is that one simplistic divider chain is a poor fit for the whole set.

For the magnetometer:

```text
Required: 220 Hz -> 4.54545... ms
If rounded to 4.5 ms: 222.222 Hz -> +1.01% error
Allowed rate error: 0.5%
```

The inherited top-level comments mention 0.1 ms period overrides, but that scheduler is absent. We must choose and document the period representation. Use finer ticks or a fractional-period accumulator if needed; a round number in a register is not proof of meeting the rate.

At the inherited `okClk = 100.8 MHz`, illustrative periods in counter ticks are:

| Sensor | Period ticks |
| --- | ---: |
| Temperature, 240 ms | 24,192,000 |
| Humidity, 80 ms | 8,064,000 |
| Pressure, 75 Hz | 1,344,000 |
| Capacitance, 50 Hz | 2,016,000 |
| Magnetometer, 220 Hz | 458,181.818... |
| Accelerometer, 400 Hz | 252,000 |

Rounding the magnetometer to a nearby whole FPGA clock tick introduces a tiny error. Rounding it to a coarse 0.1 ms tick does not. A fractional accumulator can distribute adjacent integer intervals to obtain the intended long-run average.

### Bus timing still matters

For a common register read with a write address, register pointer, repeated start, read address, and `n` returned bytes, the main clock count is approximately:

```text
I2C SCL periods approximately 9 * (3 + n)
```

That counts address/data bytes plus ACK/NACK bits; start/stop, bus-free timing, stretching, and any extra status/configuration transactions add time. A six-byte read takes about 81 SCL periods, or 202.5 microseconds at 400 kHz before those additions. Calculate the utilization **per bus** from the actual transaction list:

```text
bus_utilization = sum(read_rate_i * transaction_duration_i)
```

The copied master is configured for 100 kHz in Lab 10. The final asks you to run faster and compare your measured rise time/capacitance with the selected mode's timing limits. The local sensor references specify up to 400 kHz for these devices; that is a device limit, not proof that the assembled bus meets every electrical requirement.

For an approximately first-order open-drain bus:

```text
t_rise_30_to_70_percent approximately 0.8473 * R_pullup * C_bus
```

Use measured rise time and the actual effective pull-up. Shortening the master's divider does not make the released line charge faster. Evaluate high/low timing and valid voltage levels using the relevant device/I2C timing tables. If the required experiment operates outside a specification, document the measured violation and observed behavior; a successful run does not make it compliant.

### Measure the schedule

For timestamps `t[0] ... t[N-1]` in seconds:

```text
intervals = diff(t)
mean_interval = mean(intervals)
jitter_std = std(intervals)
measured_rate = (N - 1) / (t[N-1] - t[0])
rate_error_percent = 100 * (measured_rate - target_rate) / target_rate
```

Run for at least 30 seconds concurrently with video. At the slow temperature rate, a one-record counting ambiguity over a 30-second gate is around 0.8%, so `N/30` alone can mislead. Use the timestamp interval estimate and report the observation duration. Plot an interval histogram for at least one sensor; an acceptable average can hide bursts, delays, or missing reads.

Report successful sample rates, ACK errors, FIFO drops, and sequence gaps separately. Log data-ready/freshness evidence where the sensor supports it. [Part 2 pp. 1-2.]

## 15. Putting everything on one timeline

### The common counter

Different FPGA clock domains still exist: camera receive clocks, memory controller clocks, and FrontPanel/control clocks. “One timeline” means timestamps share one defined reference counter or a documented mapping, not that every flip-flop must use one physical clock.

For a counter incrementing at frequency `f_time`:

```text
elapsed_seconds = delta_timestamp / f_time
timestamp_resolution = 1 / f_time
counter_wrap_time = 2^width / f_time
```

At 100.8 MHz, a 32-bit counter wraps in about **42.61 seconds**. That is close enough to the required run length that resets, warm-up, or longer trials matter. Choose the timestamp width as part of our telemetry contract. Use wrap-aware differences/unwrapping or a wider counter and matching record fields; record reset epochs as well.

### Every timestamp needs an event definition

| Record/event | Possible definition to choose and document |
| --- | --- |
| Sensor reading | Read launch, data-ready observation, or completed transaction |
| Frame marker | Start or end of the sensor's frame readout |
| Host arrival | Completion of the USB read in the host clock |
| Applied motor command | FPGA latches direction/duty or starts applying them at a PWM boundary |
| First camera motion | Timestamp of the first frame where a fixed reference exceeds a stated displacement threshold |

These are not equivalent. A completed I2C read can return a conversion made earlier. A frame-end marker follows exposure and readout. A Python command-send timestamp precedes the FPGA actually applying that command.

If you use host times, synchronize/map them to the hardware timebase or use aligned bench measurements, as the assignment permits. Do not subtract unrelated Python and FPGA counters.

### Cross clock domains deliberately

A short pulse can disappear when sampled by a slower/unrelated clock. A multi-bit binary counter sampled bit by bit can produce a value that never existed. Use an appropriate event toggle/handshake or FIFO and preserve associated metadata atomically. A two-flop synchronizer is useful for a stable single-bit level; it does not by itself make an arbitrary pulse or multi-bit timestamp safe.

If you synchronize a camera event into the timestamp domain and timestamp its arrival there, report that definition and its synchronization latency/uncertainty. A very fine counter tick does not remove the uncertainty in exposure timing or in identifying the first visible motion.

### Telemetry records and frame identity

Part 2 requires fixed-size records with sensor ID, sequence number, I2C error flag, timestamp, and payload. It also requires frame-marker records with the frame sequence number from the same timebase.

The Lab 10 comments describe a possible 16-byte record and PipeOut `0xA2`, but its implementation is tied off. Treat that as an inherited interface proposal. We must establish the byte layout, timestamp units, sequence widths, IDs, and overflow behavior, then implement both the RTL producer and host decoder against that contract.

Preserve the relationship:

```text
frame sequence -> frame timestamp -> centroid/error
               -> requested command -> applied command timestamp
```

Use the actual frame identity, not the index of the host's receive loop. USB batching and dropped frames otherwise break that relationship. The copied `read_stream()` returns raw frames without a per-frame sequence alongside each one; inspect the final metadata path before relying on batch position as identity.

Frame markers are required on every frame boundary. With no image drops, marker rate and delivered-frame rate should agree. If the sensor produces frames faster than the host retains them, emitted markers may count generated frames while delivery counts only retained frames. Document that distinction and reconcile the sequence/drop counters rather than manufacturing markers only for received images.

## 16. How the tracking loop works

The loop repeatedly measures target position and commands the motor to reduce its displacement from the center along the controlled axis.

```text
Receive identified frame -> detect target -> calculate signed error
    -> choose bounded command -> apply direction/PWM -> camera moves
    -> next frame measures the result
```

### Detect the bright target

A reasonable starting detector thresholds brightness above a local/background estimate, identifies a candidate blob, and computes its centroid. For weights `w(x,y)` that are positive only on the selected target:

```text
x_centroid = sum(x * w) / sum(w)
y_centroid = sum(y * w) / sum(w)
```

Binary weights give the centroid of the selected shape; brightness weights emphasize brighter pixels. Reject a detection when the denominator is zero or the candidate fails your stated area, brightness, shape, or location checks. Saturation and multiple bright objects need explicit handling.

Because the camera turns, the **background moves too**. Whole-frame differencing alone can mistake that motion for the target. Use the target's brightness/appearance and a documented candidate-selection rule. Keep a stationary scene reference visible for the separate motion/latency measurement.

### Signed error and an initial controller

For zero-based coordinates on a 648-pixel horizontal axis:

```text
image_center = (648 - 1) / 2 = 323.5
error_pixels = x_centroid - 323.5
```

Use the vertical equivalent if that is the controlled axis. Define the sign convention, then verify experimentally which motor direction reduces a positive image error. Optical image motion can make a guessed sign wrong.

An initial proportional controller can use `command = Kp * error`, clipped to an allowed magnitude, with a small zero-command region near the center. That is a starting architecture, not a requirement or a tuned solution. The final gain, minimum useful duty, maximum duty, update period, and timeout must follow measured actuator behavior and bench limits.

A deadband can reduce chatter from centroid noise, but too large a deadband leaves visible position error. Excessive gain plus delay can cause oscillation. If adding an integral term, consider saturation and windup; complexity is useful only if measurements show it solves a problem.

### Motor drive requirements

The supplied brief specifies a **Shayang Ye IG220053X00085R 6 V brushed DC gearmotor**, approximately 53:1 reduction, driven by one **Digilent Pmod DHB1** channel:

- `DIR` chooses direction.
- PWM goes to `EN`.
- Begin with `EN` low.
- Bring `EN` low before changing direction.
- Bring `EN` low when tracking stops or target updates become stale.
- Use the TA's supply settings, current limit, and travel range; start near mid-travel and stay clear of mechanical stops.
- End the command if the arm stops responding.

Implement stale-command protection where PWM is generated so a stopped host cannot leave an old command running. Define a safe state for reset, lost target, stopped acquisition, and timeout. Exact PWM frequency, timeout, reversal interval, and pin mapping remain design/bench decisions to confirm; the provided handouts do not assign universal values.

PWM duty is the on-time fraction of a repeating period. It changes the drive applied to the motor, but does not directly specify a position. Load, friction, gearbox behavior, supply, and the starting state all influence movement. [Overview p. 4; Part 2 pp. 2-3.]

## 17. The measurements needed for tracking

### Characterize the actuator before tuning the loop

Apply short, repeatable bursts across several duty cycles and durations, in both directions, within the TA's limits. Start each repeated condition from a comparable position and state.

Record:

```text
PWM frequency, duty, duration, direction, starting position,
previous movement direction, applied-command time,
settled reference-image displacement, detection threshold
```

For each condition, calculate mean displacement and standard deviation. Find the **smallest tested command that reliably produces detectable motion**, with “reliably” and “detectable” defined. Compare matched same-direction and reversal trials. Extra reversal delay or displacement differences provide evidence for gearbox effects; low-command failures can support a friction/stiction interpretation.

Use the image shift of a fixed reference after the arm settles. For an angle reference, use the accelerometer only with the rig stationary and oriented so rotation changes measured gravity components. A suitable axis pair can give an angle through `atan2`; determine axis signs and zero for the actual mount. Acceleration during motion contaminates a gravity-only angle estimate, and rotation about gravity cannot be inferred that way.

Pixels are the required tracking-error units. If also reporting degrees, measure degrees/pixel near the image center across several settled positions and report the calibration uncertainty. Do not assume one constant is valid across the whole image without checking.

### Run the three required trials

1. One stationary target trial.
2. A moving target along a marked path at one speed.
3. The same marked path at a different speed.

Record duration and endpoint-to-endpoint traversal time. For valid detections with signed errors `e_i`:

```text
RMS error = sqrt(mean(e_i^2))
95th-percentile absolute error = percentile(abs(e_i), 95)
Loss fraction = evaluated frames without a valid detection / evaluated frames
```

For each trial, report those three metrics, delivered fps, and controller update rate. State the evaluated-frame count and any skipped frames. Lost detections are not zero error and must not disappear from the report. Verify representative detections in saved frames and show the target and center line in the live display.

### Measure both latency intervals

Define repeated events:

```text
t0 = timestamp associated with the first frame showing the target change
t1 = first corresponding command actually applied by the FPGA
t2 = timestamp associated with the first frame showing detectable camera motion

L_processing_and_transport = t1 - t0
L_actuator_and_motion_detection = t2 - t1
L_total = t2 - t0
```

Use a fixed reference to detect camera motion so target movement is not confused with arm movement. Report the threshold, the timestamp event definitions, mean delays, spread across trials, and timing resolution. These are the operational intervals requested by Part 2; they do not automatically include the time from a real-world target change until its first exposure.

At 350 fps, consecutive frames are about 2.857 ms apart. Even with a nanosecond-scale counter tick, detecting the first visible movement is limited by frame cadence, exposure, image noise, and the threshold. Queueing and USB batching can add delay before image processing begins.

### Build the error budget from measurements

| Contributor | How to estimate it | What it represents |
| --- | --- | --- |
| Centroid jitter | Fixed camera and stationary target; spread of detected position | Image/detector variation |
| Motor variability | Spread of displacement under repeated identical commands | Actuator repeatability |
| Reversal/low-command effects | Matched trials with and without reversal; small-command trials | Direction-dependent delay, ineffective commands, or hysteresis |
| Latency lag | Measured latency times target image speed with camera fixed | Motion during the loop delay |

```text
lag_pixels approximately target_speed_pixels_per_second * latency_seconds
```

Example only: 200 pixels/s with 30 ms total latency implies approximately 6 pixels of lag. Compare this prediction with the two moving trials. Faster motion should make a latency contribution more visible.

Use root-sum-square only for contributors that can reasonably be modeled as independent random errors. Signed lag, deadband, and reversal bias are not automatically independent zero-mean noise. Also avoid counting the same mechanism twice, for example adding reversal delay separately after it is already included in the measured total latency.

The final explanation should compare **delivered frame rate**, **controller update rate**, and **motor response time**. A 350 fps camera does not imply 350 useful mechanical corrections per second. [Overview pp. 4-5; Part 2 pp. 3-4.]

## 18. Data worth saving from the first bench session

The project needs evidence that can be reanalyzed after the hardware session. A screenshot alone usually cannot provide that.

| Experiment | Minimum useful saved information |
| --- | --- |
| LVDS eye scan | Lane, tap, candidate alignment, words tested, error count, chosen tap, reference clock/tap conversion |
| Throughput | Elapsed time, geometry, format, bytes/frame, generated/delivered sequences or counts, drops, FIFO/error status, host processing mode |
| Parallel comparison | Both raw images, exposure/gain/configuration, remapping, correlation, comparison region |
| Exposure sweep | Raw pairs, dark pairs, exposure, gain, bit depth, ROI, lux measurement, temperature, clipping flags |
| Sensor schedule | Sensor ID, sequence, timestamp units/event, payload, ACK/error, freshness/status where available, FIFO drops |
| Actuator | Command settings, starting conditions, repeated displacements, reversal state, threshold |
| Tracking | Trial/path/speed, frame IDs/timestamps, target validity and position, signed error, requested/applied commands, losses, fixed-reference motion |

Keep units, configuration/version identifiers, and timestamp definitions alongside the data. If the host cannot save every raw frame at full rate, benchmark that limitation and deliberately choose what to retain. Preserve counters/logs for the complete run and representative frames for detection checks. Do not let a slow plotting or disk-writing loop silently change the system being measured.

## 19. A sensible order for doing the work

| Step | Goal | Evidence that lets you move forward |
| --- | --- | --- |
| 1 | Define the missing receiver/scheduler/telemetry interfaces and final build; preserve the earlier parallel reference | Written contracts, reviewed pin/clock constraints, and available build dependencies |
| 2 | Recheck the parallel camera and raw host transport | Known scene, correct dimensions/format, baseline bandwidth and drops |
| 3 | Bring up LVDS clocks, deserialization, training, and alignment | Repeatable lock on all four data lanes and control lane; recorded eye scan |
| 4 | Recover images through the unchanged DDR3 path | Correct word/EOF counts, lane mapping, cross-port correlation |
| 5 | Establish full-resolution host throughput | At least 350 fps for 30 seconds, actual format/bandwidth justification, counted drops |
| 6 | Capture and analyze the characterization sweep | Reproducible raw dataset, required fits/plots, gain/read-noise cross-check, DR and QE |
| 7 | Configure/schedule six sensors and frame markers | Rates, interval histogram, common timestamps, zero ACK/telemetry errors with video running |
| 8 | Characterize motor and verify stop/timeout behavior | Repeated displacement data, smallest reliable command, reversal comparison |
| 9 | Close and tune the tracking loop | Correct control sign, bounded commands, detection/loss handling |
| 10 | Run all three tracking trials and repeated latency tests | Metrics, aligned event logs, measured error budget, supported limiting-factor conclusion |

Learning the scheduler and control concepts can happen before the fast camera is complete. However, Part 1 is on the critical path: the tracking loop needs reliable identified frames, and the Part 1 upload comes earlier.

## 20. What to write down before writing RTL

For each module you will create or modify, write a short contract first. That is the bridge between understanding the project and coding it.

| Design area | Questions your contract should answer |
| --- | --- |
| LVDS clocking | Which pins/clocks feed which primitives? What are the serial, chunk, and word rates? How are resets released? |
| Lane receive logic | What bit order does the wrapper output? How are groups combined? What identifies a passing alignment? |
| Training/calibration | What pattern is expected per lane? How long is each test? What is the lock/retrain policy? |
| Pixel output | Exact 48-bit field order, valid conditions, EOF event, behavior on incomplete/damaged frames, acquisition enable |
| FIFO/CDC | Which side owns each signal? How are events/metadata transferred? What happens at full/overflow/reset? |
| Scheduler | Per-sensor configuration/period, deadline precision, bus arbitration, lateness policy, transaction completion |
| Telemetry | Exact record layout, units, event meaning, sequence rollover, error/drop accounting, host decoder |
| Motor output | PWM clock/frequency, command update point, sign mapping, direction transition, timeout and stop state |
| Host | Raw-frame format/remapping, metadata association, processing budget, logging and display behavior |

### Before-RTL checklist

- [ ] I can trace a pixel from the sensor to the host array.
- [ ] I can explain 40 MHz input, 240 MHz returned clock, and 480 Mbit/s lane rate.
- [ ] I know why correct sampling and correct word grouping are separate problems.
- [ ] I know the data-lane and idle control-lane training values differ.
- [ ] I have chosen and verified our deserializer wrapper's supported width, clocking, and bit order instead of assuming a 12-bit primitive mode.
- [ ] I can map Out1-Out4 into row pairs and reconstruct a full frame.
- [ ] I can explain the four-pixel FIFO contract and packed-byte order.
- [ ] I know the required USB rate and where my measured bandwidth will come from.
- [ ] I can explain why two-frame noise uses division by `sqrt(2)`.
- [ ] I can derive `K = 1/slope` and keep electrons/DN distinct from DN/electron.
- [ ] I can distinguish required characterization from optional lecture extensions.
- [ ] I know each sensor's bus, rate, register-read shape, and new-data behavior.
- [ ] I can calculate scheduler quantization error before choosing a timer unit.
- [ ] I have defined timestamp events and a plan for wraparound and CDC.
- [ ] I can associate a centroid and applied command with a specific input frame.
- [ ] I know how motor drive becomes inactive on reset, stop, loss, and stale commands.
- [ ] I know which quantities I must measure to explain the tracking error.

## 21. Verification to plan for later

This was the November 17 verification plan. The dated implementation record in section 23 now identifies which digital tests have actually been implemented and run; the remaining items are still planned checks.

| Area | Useful simulation or offline check | What still requires the bench |
| --- | --- | --- |
| Word alignment | Known serial words at candidate offsets; correct bit order; timeout/recovery; no false lock on image data | Actual eye width, jitter, stable operation across resets/conditions |
| Image framing | Correct lane mapping, 244 row-pair bursts, 79,056 entries, one correctly ordered EOF, no training words as pixels | Correlation with the parallel capture and full-rate images |
| Transport | Known byte patterns, padding, resets, FIFO pressure, complete-frame drop behavior | Sustained host throughput with the real USB/software workload |
| Scheduler | Simultaneous deadlines, bus busy, NACKs, fractional timing, sequence/timestamp rollover, FIFO overflow | Fresh sensor data, measured ODR/read rate and bus rise time |
| Timestamp association | Frame/command metadata stays paired through buffering and CDC | Alignment with observable events and uncertainty |
| Motor control | Duty limits, reset/stop/timeout, direction changes only after enable is low | Mechanical motion, repeatability, reversal effects, safe travel |
| Analysis | Synthetic arrays with known offsets/noise; exact unpacking/remapping; no unsigned subtraction | Physical noise, optical assumptions, actual tracking metrics |

Passing compilation proves syntax and elaboration. Passing a behavioral model proves behavior within that model. Neither measures the electrical eye, camera conversion gain, or motor response.

## 22. Check your understanding

Try answering these aloud before reading the short answer.

| Question | Short answer |
| --- | --- |
| Why can the final use the Lab 10 DMA unchanged? | The receiver preserves the same four 12-bit fields and EOF interface; the DMA transports the format without needing the lane-to-image geometry. |
| Are the first four LVDS samples four adjacent columns? | No. They are the two halves of each of two neighboring rows. |
| Why isn't changing a Python flag enough to enable LVDS here? | The copied Lab 10 receiver is parallel-only; the optional host interface does not supply missing HDL/constraints. |
| Why can a lane pass training at one tap and still be unreliable? | That tap may be near a transition, or the observation window may be too short. Measure the passing interval and choose its center. |
| Can the control lane align against `0x055`? | Its idle signature is `0x080`; it continuously carries status rather than the data-lane training word. |
| Does a 12-bit `uint16` image imply two bytes/pixel on USB? | No. The transport packs two 12-bit pixels into three bytes; the host can expand them afterward. |
| What bandwidth must the inherited full-frame format sustain at 350 fps? | About 166.30 MB/s including 1024-byte block padding, before additional workload considerations. |
| Why does subtracting frames help measure conversion gain? | It removes stable fixed pattern, leaving temporal variance for the shot-noise model. |
| Why divide the difference's standard deviation by `sqrt(2)`? | Two independent frame noises contribute twice the single-frame variance. |
| If the variance-versus-signal slope is 0.25, what is `K`? | 4 electrons/DN, using the assignment's convention. |
| Why subtract the dark baseline before interpreting the photon-transfer intercept? | A horizontal offset in signal changes the fitted intercept; raw zero DN may not mean zero photoelectrons. |
| Why are 60 dB DR and 43 dB peak SNR compatible? | They use different noise comparisons: low-signal read noise versus high-signal shot noise. |
| What is missing if QE divides electrons by a photon rate? | Exposure time; the denominator must be the photons arriving during that exposure. |
| What does polling temperature at 100 Hz demonstrate? | Readout cadence can exceed conversion cadence; many reads repeat the stored result. |
| Why is 4.5 ms unsuitable as an exact 220 Hz period? | It gives 222.22 Hz, about 1.01% high, outside the 0.5% target tolerance. |
| Is Python receive time the exposure time? | No. Exposure, readout, buffering, transport, and software delay separate those events. |
| Can target loss be included as zero tracking error? | No. Compute valid-detection error metrics and report lost-detection fraction separately. |
| What does a 20 ms delay imply at 300 pixels/s? | Approximately 6 pixels of lag under a constant-speed approximation. |
| Why might higher camera fps stop improving tracking? | The controller update rate, queueing delay, motor response, reversal behavior, or image noise may dominate. |

## 23. Implementation record: November 24, 2026

### 23.1 What this milestone is intended to establish

We began the first implementation milestone: **a repeatable final-project build/test entry point and a tested digital LVDS receiver boundary**. This is useful work without an FPGA. It establishes how sampled bits become words and how already-aligned lane words become the entries our existing DMA expects.

The electrical receiver is a separate remaining step. Neither a passing word-aligner test nor a passing frame-decoder test establishes correct differential pin assignments, input delays, ISERDES Q ordering, clock routing, cross-lane timing, or an eye opening on the board. The new blocks are deliberately not selected by `CMV300_Subsystem.v` yet. Its active path remains the inherited parallel camera.

There is no additional course starter package. Our new [AGENTS.md](AGENTS.md) records your standing instruction that future changes must update this study guide with the reasoning, behavior, tests, and remaining work.

### 23.2 Files and ownership

| File | What we added or adapted |
| --- | --- |
| [build.py](build.py) | Root command line for focused/all simulations, build preflight, and the parallel baseline build; records source hashes and results |
| [vivado/check_environment.tcl](vivado/check_environment.tcl) | Checks target-device availability and build dependencies before creating a project |
| [vivado/build.tcl](vivado/build.tcl) | Adapted Lab 10 project/IP/build flow using our working `hdl/`; refuses known setup/hold failures and severe DRC findings before exporting a bitstream |
| [vivado/mig_xem7310_a75.prj](vivado/mig_xem7310_a75.prj) | Unchanged copy of the existing Lab 10 DDR3 configuration |
| [constraints/xem7310_parallel.xdc](constraints/xem7310_parallel.xdc) | Derived parallel-board constraints; removed active references to nonexistent reset, USER, PMOD, and obsolete LVDS-clock ports |
| [constraints/sensor_board.xdc](constraints/sensor_board.xdc) | Unchanged Lab 10 side-band pins and parallel-camera timing constraints |
| [hdl/CMV300_WordAlign.v](hdl/CMV300_WordAlign.v) | Pure digital six-bit-chunk to aligned 12-bit-word logic |
| [hdl/CMV300_LvdsCapture.v](hdl/CMV300_LvdsCapture.v) | Pure digital five-lane-word to four-pixel/EOF logic, with geometry and fault checks |
| [sim/tb_word_align.sv](sim/tb_word_align.sv) | Independent serialized-bit stimulus and word scoreboard across every bit phase |
| [sim/tb_lvds_capture.sv](sim/tb_lvds_capture.sv) | Full-frame payload checks, frame gating, malformed-frame tests, and recovery cases |

The runner also uses the inherited packer/integration testbenches and camera/AXI RAM models from `ExternalFiles/`. Those tests compile the **working `hdl/` files**, not an old duplicate source tree. Existing reference sources and the DMA/ring/parallel capture implementations are preserved.

### 23.3 Why split the receiver here?

```text
Physical pins -> IBUFDS / delay / deserializer / receive clocking
                   [still to implement and verify]
       -> six-bit chronological chunks
       -> CMV300_WordAlign, one per lane [implemented as a standalone block]
       -> words from the SAME sensor word interval across all five lanes
                   [cross-lane alignment/integration still to verify]
       -> CMV300_LvdsCapture [implemented as a standalone block]
       -> {EOF, Out4, Out3, Out2, Out1}
       -> existing pixel FIFO, write DMA, DDR3 ring, read DMA, USB
                   [connection of the new front end still to implement]
```

This division lets a failed test tell us which assumption is wrong. A framing error can be diagnosed from known lane words without involving pin delays. A bit-boundary error can be diagnosed from an independently generated serial stream without involving DDR3. Later we must join these stages and test the complete path; isolated tests do not substitute for that integration.

### 23.4 Word aligner: how it works

`CMV300_WordAlign` runs on a receive-side fabric clock. A `chunk_valid` pulse accepts six sampled bits. **Bit 0 is the earliest bit in time and bit 5 is the latest.** The future primitive wrapper must arrange its outputs into this convention; the simulation does not prove a particular ISERDES Q-pin order.

Two accepted chunks form one raw 12-bit group:

```text
raw_group = {second_chunk[5:0], first_chunk[5:0]}
window    = {current_raw_group, previous_raw_group}
candidate word at offset s = window[s +: 12], for s = 0..11
```

We keep a 24-bit window because a sensor word may straddle a raw-group boundary. This is a selection from consecutive bits, not a rotation of one arbitrary image word: a simple rotation would incorrectly mix bits when consecutive pixels differ.

During training the logic compares all 12 candidates to `training_word`. It accepts a candidate only when **exactly one** matches. The same candidate must match for `LOCK_WORDS` consecutive windows (default 16). Ambiguous patterns such as all zeros, all ones, or `0x555` do not establish a unique boundary, even if they look stable. The normal data-lane pattern is `0x055`; the idle control-lane pattern is `0x080`.

After lock, the selected offset is held and one aligned word is produced for every two accepted chunks. `word_valid` is a pulse; consumers must not treat stale `word_data` as another sample. At the proposed 80 MHz chunk rate this corresponds to a 40 MHz word rate. These are design rates, not measured hardware throughput.

| Input/control | Meaning |
| --- | --- |
| `training` | Search/check only while the lane really carries its expected training value; clear during image acquisition |
| `hold_alignment` | Freeze the established offset/lock during an eye test while still counting mismatches; it cannot create a new lock |
| `retrain` | Synchronously clear assembly history, lock, candidate history, and measurement counters |
| `rst` | Same digital state reset; the future wrapper also needs its own primitive/clock reset sequence |
| `chunk_valid` | Advances bit history only on accepted chunks; bubbles do not advance assembly |

While locked and training, `checked_words` counts tested windows and `error_words` counts unequal words. Both saturate at `2^32-1`. Without `hold_alignment`, `LOSS_WORDS` consecutive mismatches (default 4) clear lock and permit another search. With training disabled, arbitrary image values do not count as training errors. Changing the training word or primitive ordering requires an explicit retrain.

**Important limitation:** five independent locks do not prove five words belong to the same instant. Repeated training cannot reveal a whole-word delay. The PHY integration must share reset/chunk phase and verify cross-lane correspondence with a changing image/test pattern. This milestone tests lane alignment and frame decoding separately; it does not silently claim cross-lane deskew is solved.

### 23.5 Frame decoder: what the interface promises

`CMV300_LvdsCapture` takes four aligned data words in `lane_words[47:0]` and one aligned `control_word[11:0]`. `word_valid` means all five belong to the same sensor interval. All inputs, including configuration, must already be synchronous to `clk`. There are no CDC synchronizers inside this block.

Control decoding follows the sensor's control-channel table: DVAL is bit 0, LVAL bit 1, FVAL bit 2, bit 7 must be one, and bits 6 and 8..11 must be zero. Bits 3..5 are informational and may change. DVAL requires LVAL and FVAL; LVAL requires FVAL. Violations latch a fault while acquisition is enabled or a frame is active.

In four-lane mode a line burst represents two rows. We require exactly **324 valid groups per LVAL burst**. Each group contains four pixels, so one burst is 1,296 pixels, or two rows of 648. A full frame has 244 bursts and 79,056 groups. `frame_rows=0` selects 488; explicit values must be even and between 2 and 488. The setting is latched at frame start so a mid-frame configuration update cannot change the acceptance test halfway through an image.

| Output | Meaning |
| --- | --- |
| `pix_valid`, `pix_data` | One registered payload request: `{Out4, Out3, Out2, Out1}` with 12 bits per field, no truncation to 10 bits |
| `pix_eof` | Separate registered end token after the final payload and only after geometry checks pass |
| `frame_start` | One-clock event when this block accepts a new frame |
| `frame_done` | Same event as a successful EOF; this is not yet a host-domain pulse |
| `active` | A frame has been accepted and is still being received |
| `frames_completed` | Counts successful frames accepted by this decoder; it is not a count of all sensor frames, ring stores, or USB deliveries |
| `last_frame_groups`, `last_frame_rows` | Geometry of the last successfully completed frame |
| `fault`, `error_code` | Sticky failure requiring explicit reset and downstream recovery |

The block must first see a valid idle control word with FVAL low. Enabling acquisition after a frame has already started therefore skips that frame's tail. The first payload may occur on the same word as the FVAL/LVAL rise; it is preserved. DVAL gaps within an active line do not count as pixels. LVAL and FVAL may fall together after the last payload; the final line is still checked and counted exactly once.

**Normal stop is graceful:** `acq_enable` is sampled when a frame starts. Lowering it during an accepted frame allows that frame to finish and produce EOF, then prevents another from starting. This avoids silently leaving a partial frame in the DMA when a user presses stop. An urgent `abort_capture` instead terminates an active frame immediately and raises a fault. These semantics must be carried into the future host/subsystem integration; they are not a claim about the old parallel stop behavior.

### 23.6 Faults, EOF, and the partial-frame problem

| Error code | Cause |
| ---: | --- |
| 1 | Unsupported row count |
| 2 | Lane-lock indication lost during an active frame |
| 3 | Invalid constant/reserved control bits or impossible DVAL/LVAL/FVAL nesting |
| 4 | Short/long line, wrong number of row pairs, or wrong total payload count |
| 5 | Explicit abort of an active frame |
| 6 | No `word_valid` for `MAX_WORD_GAP` consecutive clocks during an active frame (default 16) |

On a fault, no EOF is emitted and no further frame data is admitted until reset. The watchdog detects missing word strobes only while this module's clock is still running; a stopped receive clock requires detection from another clock domain later.

Why not simply return to idle after a bad frame? Some of that frame may already have entered the FIFO or DDR3. Admitting the next frame without discarding the partial one could join two images into one DMA transaction. The 49-bit format has a normal EOF flag but no invalid-frame token. The future subsystem recovery must stop acquisition, discard/reset the partial FIFO/DMA/ring state using a reviewed sequence, reset/retrain the receiver, and only then resume at a clean frame boundary. Resetting only the decoder is insufficient. The decoder also has no backpressure input: the downstream FIFO must sustain the stream, and overflow must trigger that same recovery policy. This integration is outstanding.

### 23.7 Build and verification workflow

Run these from the project root with a Python interpreter that exists on your machine:

```powershell
python build.py --sim
python build.py --sim align
python build.py --sim capture
python build.py --sim packer
python build.py --sim parallel
python build.py --check
python build.py --build parallel
```

The first command runs all four suites. `align` and `capture` are the new digital tests. `packer` checks the inherited four-pixel packer; `parallel` checks the inherited camera/FIFO/DMA/ring path against a camera model and AXI RAM model. It does not use real DDR3 or USB. Simulations do not require the target FPGA device package; a device-specific build does.

The build runner uses Python 3.9 or newer. On this computer the plain `python` command resolved to the Microsoft Store alias, so the verified interpreter invocation is:

```powershell
& 'C:/Users/mail4/.cache/codex-runtimes/codex-primary-runtime/dependencies/python/python.exe' build.py --sim
```

Vivado is found from `--vivado-root`, `VIVADO_ROOT`, PATH, or the standard Windows installation directories. Our local installation is `C:/Xilinx/Vivado/2022.2`. The script uses `xvlog` for compilation and `xelab -R` for elaboration/execution, since the local installation does not need a separate `xsim.bat` launcher for this flow. Windows is the exercised platform; Linux execution remains unverified.

Each run creates a new directory under `build/sim/<suite>/`, `build/preflight/`, or `build/parallel/`. No old generated project is recursively deleted. Logs and `result.json` record success/failure, source SHA-256 hashes, and `hardware_evidence: false`. The runner requires both a successful process exit and the testbench's `RESULT: ALL PASS` marker; an empty or interrupted run cannot become a pass. A failed suite stops an `--sim` run so its failure is visible.

The parallel build reuses the existing FrontPanel IP and copied MIG configuration. It selects the working HDL, generates the vendor IP, synthesizes, routes, writes reports, and checks worst setup/hold slack and severe DRC findings before exporting a bitstream into that run's directory. `check_timing.rpt` and CDC/I/O reports still require engineering review: the guard does not establish that every external timing assumption is correct. In particular, the inherited parallel input-delay values are assumptions recorded in the original constraint file, not new measurements.

`--build lvds` currently exits with an explicit not-implemented error. This prevents producing a parallel image under an LVDS filename while the physical front end and constraints are missing. Completing this command is a next milestone, not an FPGA-access dependency.

### 23.8 Verification evidence

Digital test coverage includes:

- Every starting bit phase (0..11) for both the data-lane and control-lane training patterns, followed by changing image words; independent serial-bit construction supplies the expected words.
- Refusal to lock on ambiguous patterns; ignored invalid chunks; frozen-alignment error counting; loss/reacquisition of lock; explicit retrain; no search on arbitrary image data.
- Every payload of a 648 x 488 frame, with values above 1023 so accidental 10-bit truncation is detected; exactly one separate EOF.
- DVAL gaps, invalid-cycle garbage, simultaneous first-pixel/frame start and simultaneous line/frame end, row-setting changes, graceful stop, and enabling mid-frame.
- Short/long/empty frames, extra or missing row pairs, invalid control values, lane-lock loss, explicit abort, missing-word timeout, sticky faults, and reset recovery.

The initial compile exposed that `matches` is a SystemVerilog keyword. We renamed the temporary comparison count to `match_count`; the interface and algorithm did not change. Compile failures are kept in their own run directory and are not counted as passing evidence.

The first aligner run used shorter training thresholds for development. We then reran its complete suite with the production defaults (16 matching windows to lock, four consecutive failures to lose lock); the evidence below refers to that final testbench.

| Check | Observed result on November 24 | Evidence |
| --- | --- | --- |
| Word aligner, production defaults | PASS: all 12 phases for both patterns, 12,846 checks, 2,232 independently checked words | [Result and source hashes](build/sim/align/20261124T225359_783711Z_4db5d5/result.json) |
| LVDS digital frame decoder | PASS: 422,601 checks, 81,687 payloads across full/partial test cases, four successful EOF tokens; includes every group of a 648 x 488 frame | [Result and source hashes](build/sim/capture/20261124T225014_114057Z_5f83db/result.json) |
| Inherited packer using working source | PASS: 335,378 checked cycles, 79,056 full-frame entries | [Result and source hashes](build/sim/packer/20261124T225028_400303Z_8d02a3/result.json) |
| Inherited parallel integration using working source | PASS: zero failures through camera control/SPI, snapshot, FIFO, DMA, simulated memory, ring ownership, and intentional drops; its largest integrated image has 244 rows | [Result and source hashes](build/sim/parallel/20261124T225042_232510Z_944d7a/result.json) |
| Build preflight | FAIL due to missing `xc7a75tfgg484-1` support in local Vivado 2022.2; no project was created or deleted | [Preflight result](build/preflight/20261124T224942_909451Z_743853/result.json) |
| `--build lvds` | Correctly refused because physical LVDS implementation/integration is not ready | Run the command to reproduce the explicit error |
| Source preservation and documentation | All 11 inherited HDL files, MIG configuration, and side-band constraints byte-identical to their references; Python syntax and inline documentation links checked | Direct comparison against `ExternalFiles/` |

All four simulation suites have passed. The full-resolution checks are the digital frame decoder and focused packer tests; the inherited integrated parallel test reaches 244 rows. Full synthesis, placement/routing, timing closure, bitstream export, electrical LVDS behavior, and physical camera/DDR3 operation have **not** been established by these results. The build flow beyond preflight cannot be exercised for this board until device support is installed.

### 23.9 What to say when presenting this milestone

> We reused the earlier camera-control and memory-transport path. Our new digital receiver first finds a 12-bit word boundary from a known training stream, then validates the control lane and emits four 12-bit pixel fields per FIFO entry. We test those stages with independent bit and frame stimulus, including bad inputs. A complete hardware LVDS receiver still needs the physical input primitives, clocking, lane correspondence, constraints, CDC, and recovery integration. Simulation establishes the digital rules; the board establishes timing margins and delivered throughput.

Questions to practice:

| Question | Answer to be able to explain |
| --- | --- |
| Why use a 24-bit window? | A 12-bit sensor word may cross a raw-group boundary; neighboring words can differ. |
| Why require a unique training match repeatedly? | One match can be accidental, and periodic patterns can match multiple rotations. |
| Why stop comparing against training during an image? | Real pixel values naturally differ from the training constant. |
| Does lane lock prove correct image timing? | No; it does not prove cross-lane whole-word alignment or electrical margin. |
| Why does one LVAL burst count as two rows? | Four lanes simultaneously carry the two halves of two rows, with 324 groups per burst. |
| Why not emit EOF after a short frame? | EOF would let downstream logic publish incomplete data as if the frame completed normally. |
| Why preserve the 48-bit payload? | The inherited DMA already packs and transports that format correctly. |
| What is actually tested at full resolution? | Every digital decoder payload and the inherited packer contract; not a physical full-rate LVDS acquisition. |
| What still prevents a board test today? | Device-support installation, physical receiver/constraints and subsystem integration, then actual FPGA access. |

### 23.10 Next implementation steps

1. Instantiate/configure differential buffers, delays, delay calibration, deserializers, and receive clocking. Verify the bit-order adapter and 25/40 MHz startup/reset behavior against vendor models and sensor timing.
2. Connect five aligners with a common chunk cadence and verify same-interval lane words using changing patterns. Add host-accessible calibration controls, counters, and status.
3. Connect the decoder to the existing FIFO/DMA, with explicit CDC and a recovery sequence that cannot publish a partial or merged frame. Preserve the parallel build for the required cross-port check.
4. Create and review LVDS pin/timing constraints from the existing board/sensor documentation. Add device support and run synthesis, implementation, timing/CDC review, and bitstream generation.
5. Add the host eye-scan/throughput/characterization runner, then measure actual lock, eye margin, lane layout, delivered fps, and drops on Saturday.

### 23.11 Where we stopped: November 24, 2026

**We have written and simulated the first two digital blocks of the LVDS image receiver. The current top-level design still uses the inherited parallel receiver.** No new FPGA bitstream has been generated and no physical LVDS acquisition has been demonstrated.

| Piece | Status at this checkpoint |
| --- | --- |
| `CMV300_Spi.v` and `CMV300_Ctrl.v` | Existing Lab 9 camera configuration/startup/reset logic, reused unchanged |
| Parallel capture, FIFO, DDR3 DMA/ring, USB path | Existing Lab 10 implementation, reused; packer and parallel integration simulations pass |
| `CMV300_WordAlign.v` | New standalone digital block; training search and pixel-word reconstruction pass simulation |
| `CMV300_LvdsCapture.v` | New standalone digital block; control decoding, geometry, payload/EOF, and fault tests pass |
| `CMV300_LvdsLane.v` | Planned next implementation: physical input buffers, sampling delay, and deserializer; file does not exist yet |
| Complete LVDS receiver wrapper and subsystem connection | Still to implement: receive clocks/reset, five-lane correspondence, calibration/status, CDC, and partial-frame recovery |
| Board build | Preflight stops because local Vivado lacks `xc7a75tfgg484-1` device support; LVDS constraints/integration also remain unfinished |
| Python camera code | Existing helpers are available in `ExternalFiles/`; final-project host extensions have not been implemented |
| Six-sensor acquisition and motor/tracking | Not integrated or implemented for the final project yet; current working I2C master is still a stub |

All four simulation suites pass. At this checkpoint we compared each latest passing run's source hashes with the current files: they matched. Section 23.8 links the exact results. This is digital simulation evidence, not a measured frame rate, eye margin, or board demonstration.

**How we will work when you return:** open the actual code and explain it together in small steps before adding another functional block. Start with `hdl/CMV300_WordAlign.v`, then `hdl/CMV300_LvdsCapture.v`. The next implementation after that walkthrough is the physical LVDS lane wrapper. Your preference for understanding the code as we work is also recorded in `AGENTS.md`.

### 23.12 SPI versus LVDS: the explanation behind this work

The Lab 9 SPI driver already exists. SPI sends camera commands such as exposure, gain, and output-mode settings, and reads configuration/status registers. We are not rewriting it to receive images.

The camera converts the light at each pixel into a digital brightness value. In our planned 12-bit LVDS mode that value is between 0 and 4095. The four data lanes carry those numbers as serial bits. A separate control lane identifies valid data, line activity, and frame activity; the returned clock supplies sampling timing. The image path is camera -> LVDS receiver -> existing FIFO/DDR3/USB transport -> Python image reconstruction.

SPI describes a serial communication interface using clock, data, and chip-select signals. LVDS describes the electrical signaling: each bit is carried by the voltage difference between two wires. LVDS itself does not define pixel values or word boundaries. The CMV300 defines its own bit order, training words, and control-word format on top of LVDS. Our receiver must recover that format.

To begin the code walkthrough, look at these actual lines in `CMV300_WordAlign.v`:

```verilog
wire [11:0] current_group = {chunk, first_half};
wire [23:0] window_bits = {current_group, previous_group};
wire [11:0] aligned = window_bits >> bit_offset;
```

The future physical receiver supplies six sampled bits at a time. `first_half` holds the first six; the next `chunk` supplies the next six. Their concatenation makes a raw 12-bit group, which may still be misaligned. Combining two consecutive groups makes a 24-bit window so a complete sensor word can be selected even when it crosses the arbitrary group boundary. Shifting by the learned `bit_offset` and retaining the low 12 bits extracts that word. The training-search logic decides the offset; assembling two chunks alone does not establish correct pixel boundaries.

### 23.13 Part 1 completion checklist

Part 1 has two outcomes: **receive trustworthy images quickly (1a, 40 points)** and **measure the camera's response/noise from those images (1b, 45 points)**. The six-sensor scheduler and motor tracker are Part 2 work. The list below records remaining work at the November 24 checkpoint; it does not mark the whole receiver complete because its isolated digital blocks pass.

#### Part 1a: finish the camera image path

Already available:

- [x] Reusable Lab 9 SPI configuration and camera startup/reset logic.
- [x] Reusable Lab 10 parallel reference and FIFO/DDR3/DMA/USB transport.
- [x] Standalone digital word aligner with passing simulation.
- [x] Standalone digital frame decoder with passing simulation, including full 648 x 488 geometry.
- [x] A root simulation/build entry point and passing inherited regression tests.

Still to implement or integrate:

- [ ] **Physical lane receiver:** instantiate the differential input buffer, adjustable input delay, and deserializer; turn the serial bits into chronological six-bit chunks for our aligner. Verify primitive output ordering with a serialized test stream.
- [ ] **Receive clock/reset handling:** use the returned camera clock correctly, provide delay-calibration reference/reset handling, and verify startup and 25/40 MHz transitions. Reuse and review the existing camera clock-generation logic.
- [ ] **Five-lane integration:** connect four data lanes plus control, their word aligners, and the frame decoder. Prove the words refer to the same sensor interval; repeated training alone cannot establish whole-word correspondence.
- [ ] **Delay calibration and diagnostics:** make delay settings, alignment controls, lock status, and comparison/error counts accessible to Python. Reuse/adapt the inherited eye-scan helper, choose the center of a passing interval, and save the observations behind that choice.
- [ ] **Subsystem connection and recovery:** select the LVDS path in `CMV300_Subsystem.v`, connect its output to the existing FIFO, and implement CDC and partial-frame/overflow recovery without joining damaged and subsequent frames. Retain a separate parallel build for comparison.
- [ ] **Constraints and build:** establish LVDS pin assignments, electrical settings, and timing constraints; install target FPGA device support; run synthesis/implementation and review timing, CDC, DRC, and I/O reports before accepting a bitstream.
- [ ] **Host validation runner:** extend the existing Python helpers for full-frame decoding/remapping, sustained acquisition, frame/drop accounting, eye-scan files, cross-port correlation, and reproducible settings/source/bitstream metadata. Avoid treating the existing Lab 10 benchmark as final acceptance without adapting its 10-bit assumptions and acquisition method.
- [ ] **Integrated simulation:** test the physical primitive models, new digital blocks, and inherited transport together. Today's isolated block tests plus parallel regression do not cover that combined LVDS path.

Physical evidence still required:

- [ ] Run at 40 MHz `CLK_IN` and deliver **648 x 488 frames at at least 350 fps for at least 30 seconds**. Measure delivered frames, not GUI refreshes or requested camera settings.
- [ ] Count/report dropped frames and sequence gaps; demonstrate complete surviving frames rather than silently corrupted or merged images.
- [ ] Measure the eye scan, report width in taps and picoseconds, choose the center operating point, and report left/right margin.
- [ ] Capture the same static scene through parallel and LVDS paths, reconstruct consistent image orientation/layout, and report the image correlation.
- [ ] State the chosen pixel format and justify it using measured pipe bandwidth. Our inherited packed-12-bit full-frame transfer needs about 166.30 MB/s at 350 fps including block padding; this calculation is a requirement, not proof of available bandwidth.

#### Part 1b: acquire one reproducible characterization dataset

The next host programs can be written and checked with synthetic data before lab access. They must preserve the raw frames and experiment metadata so analysis can be repeated without rerunning the bench experiment.

- [ ] Write an acquisition routine that sweeps approximately 15 exposures from the shortest supported value through slightly beyond saturation, captures two consecutive frames A/B per exposure, and saves raw data plus actual configuration.
- [ ] Capture two lens-capped dark frames at the shortest exposure.
- [ ] Use a stationary, uniformly illuminated white target and keep lighting, focus, and gain fixed during the sweep. Record target illuminance in lux, the meter used, lens f-number, and the assumptions needed for QE.
- [ ] Analyze the central 100 x 100-pixel ROI consistently. Preserve the full frames for later inspection.
- [ ] Compute mean signal from `(A+B)/2`, temporal noise from `std(A-B)/sqrt(2)`, and spatial spread from the ROI in `(A+B)/2`. Convert raw integer arrays to a suitable signed/floating type before subtraction to avoid unsigned wraparound.

Required analysis outputs:

| Output | What the program/report must include |
| --- | --- |
| Linearity | Mean DN versus exposure, temporal-noise error bars, fit below saturation, R-squared, worst deviation as a percentage of full scale and its exposure; spatial spread on the same axes as requested |
| SNR | SNR versus mean on log axes, read-/shot-noise regions and crossover, peak SNR as ratio and dB with exposure, and explanation of the shot-limited slope |
| Conversion gain and read noise | Temporal variance versus signal, selected shot-limited fit region, gain in electrons/DN from reciprocal slope, read noise from the intercept, and comparison against the dark-pair estimate |
| Full well and dynamic range | Saturation/full-well estimate, conversion to electrons, full well divided by read noise, ratio and dB, and comparison with the datasheet |
| Quantum efficiency estimate | Lux-to-photons calculation using the target/lens/source assumptions, dark-subtracted signal converted to electrons using measured gain, QE at a linear exposure, uncertainty discussion, and honest datasheet comparison |

- [ ] Test analysis routines against synthetic data with known signal/noise and against malformed inputs. Synthetic plots must remain clearly labeled and separate from final measured results.
- [ ] Inspect the real sweep and preliminary plots before dismantling the bench setup, so insufficient exposure range, clipping, uneven lighting, or missing metadata can be corrected immediately.
- [ ] Prepare the Part 1 submission: separate Verilog/Python files, the required plots, and the measured data behind them. The live demonstration additionally needs the sustained camera run and explanations of the measurements.

#### Practical order for the next sessions

First finish the code walkthrough of the aligner and frame decoder, then design the physical LVDS lane wrapper together. Follow with complete receiver/subsystem integration, constraints/build verification, and the host acquisition/analysis routines. Before Saturday we can write and simulate those components and test analysis with synthetic data. Real eye margin, actual USB throughput, parallel/LVDS correlation, and camera characterization require hardware. A complete Part 1 result needs both the implemented code and those measurements.

## Source map and suggested reading

| Source | Read for |
| --- | --- |
| [Final Project.pdf][brief], especially pp. 2-5 | Schedule, scope, supplied components, rig, report expectations |
| [Part 1 - The Camera][p1], pp. 1-2 | Fast-link acceptance, eye scan, cross-port validation |
| [Part 1 - The Camera][p1], pp. 3-6 | Exact exposure-sweep method and required analysis |
| [Part 2 - The System][p2], pp. 1-2 | Six-sensor schedule, telemetry, timestamp and concurrency requirements |
| [Part 2 - The System][p2], pp. 3-4 | Actuator trials, tracking metrics, latency, error budget |
| [Lecture 11][lecture], slides 3-10 | Photon statistics, pair subtraction, gain, SNR, DR, QE |
| [Lecture 11][lecture], slides 11-19 | Dark current, fixed pattern, MTF, global shutter, measurement pitfalls |
| [Local CMV300 datasheet][cmv], sections 4.1 and 5.7-5.10 | Serial timing, validity, training, lane remapping; apply the version cautions above |
| [Manufacturer CMV300 v2.11][cmv_new], sections 5.1, 5.9-5.10 | Exposure overlap and updated bit-mode/PLL information |
| [AMD ISERDESE2][iserdes], [IDELAYE2][idelay], [UG471][ug471] | Primitive capabilities and timing; use documentation matching the actual FPGA/tool configuration when implementing |
| [Lab 9 notes][lab9] and [Lab 10 notes][lab10] | Earlier explanations and the existing implementation history |
| [Lab 10 interface][contract] and [camera Python][camera_py] | Concrete packing and reconstruction reference |
| [Board reference][board] and [sensor datasheets][sensor_sheets] | Sensor addresses, configuration, byte order, calibration, electrical timing |

The main project PDFs and all 19 lecture slides were reviewed, along with the earlier learning notes and relevant source/interface files. Generated build products, duplicate publish trees, and vendor IP internals are not additional project requirements. No measured performance numbers were inferred from their presence.

[brief]: <Final Project.pdf>
[p1]: <Part 1 – The Camera.pdf>
[p2]: <Part 2 – The System.pdf>
[lecture]: <ECE437_Lecture11_SensorCharacterization.pptx>
[lab9]: <ExternalFiles/Lab9_SensorBoard_CMV300/SensorBoard_CMV300/LAB9_LEARNING_NOTES.md>
[lab10]: <ExternalFiles/SensorBoard_CMV300_Capture/LAB10_LEARNING_NOTES.md>
[contract]: <ExternalFiles/SensorBoard_CMV300_Capture/SensorBoard_CMV300_Capture/INTERFACE.md>
[ctrl]: <ExternalFiles/SensorBoard_CMV300_Capture/SensorBoard_CMV300_Capture/hdl/CMV300_Ctrl.v>
[spi]: <ExternalFiles/SensorBoard_CMV300_Capture/SensorBoard_CMV300_Capture/hdl/CMV300_Spi.v>
[capture]: <ExternalFiles/SensorBoard_CMV300_Capture/SensorBoard_CMV300_Capture/hdl/CMV300_Capture.v>
[core]: <ExternalFiles/SensorBoard_CMV300_Capture/SensorBoard_CMV300_Capture/hdl/CMV300_CaptureCore.v>
[wdma]: <ExternalFiles/SensorBoard_CMV300_Capture/SensorBoard_CMV300_Capture/hdl/CMV300_WriteDma.v>
[rdma]: <ExternalFiles/SensorBoard_CMV300_Capture/SensorBoard_CMV300_Capture/hdl/CMV300_ReadDma.v>
[ring]: <ExternalFiles/SensorBoard_CMV300_Capture/SensorBoard_CMV300_Capture/hdl/CMV300_FrameRing.v>
[subsystem]: <ExternalFiles/SensorBoard_CMV300_Capture/SensorBoard_CMV300_Capture/hdl/CMV300_Subsystem.v>
[top]: <ExternalFiles/SensorBoard_CMV300_Capture/SensorBoard_CMV300_Capture/hdl/SensorBoard_Top.v>
[camera_py]: <ExternalFiles/SensorBoard_CMV300_Capture/SensorBoard_CMV300_Capture/python/cmv300.py>
[i2c]: <ExternalFiles/SensorBoard_CMV300_Capture/SensorBoard_CMV300_Capture/hdl/I2C_Transmit.v>
[board]: <ExternalFiles/SensorBoard_CMV300_Capture/SensorBoard_CMV300_Capture/docs/SENSOR_BOARD.md>
[sensor_sheets]: <ExternalFiles/Lab9_SensorBoard_CMV300/SensorBoard_CMV300/datasheets/>
[cmv]: <ExternalFiles/Lab9_SensorBoard_CMV300/SensorBoard_CMV300/datasheets/CMV300.pdf>
[cmv_new]: https://look.ams-osram.com/m/3bd4ae911e4f47b4/original/CMV300-DS000739.pdf
[iserdes]: https://docs.amd.com/r/en-US/ug953-vivado-7series-libraries/ISERDESE2
[idelay]: https://docs.amd.com/r/en-US/ug953-vivado-7series-libraries/IDELAYE2
[ug471]: https://docs.amd.com/api/khub/documents/IbGcnPFe6eF19RHma_Y~IA/content

## 24. Part 1 overnight implementation, November 24-25, 2026

You explicitly asked to finish the remaining Part 1 implementation autonomously overnight and explain everything here. That authorizes this work without pausing at each walkthrough checkpoint. It does not turn unmeasured hardware performance into a completed experimental result. When you return, use this section as the code walkthrough route.

### 24.1 Files and responsibilities

| File | Role and design reason |
| --- | --- |
| `hdl/CMV300_LvdsLane.v` | Differential buffer, adjustable delay and six-bit DDR deserializer. Converts physical pin bits into chronological chunks. |
| `hdl/CMV300_Lvds.v` | Returned-clock routing, delay calibration/reset, five word aligners, command/snapshot crossings, frame decoder and diagnostics. |
| `hdl/CMV300_LvdsDeskew.v` | Compensates whole-word differences between independently aligned lanes. |
| `hdl/CMV300_FrameMetadata.v` | Ordered metadata FIFO accompanying the unchanged packed image pipe. |
| `hdl/CMV300_Subsystem.v` | Selects parallel/LVDS capture and latches faults; reuses pixel FIFO and DDR DMAs. |
| `hdl/CMV300_FrameRing.v` | Widens sequence bookkeeping from 8 to 32 bits, including oldest-frame comparisons. |
| `hdl/SensorBoard_Top.v` | Connects metadata to formerly unused A2/WO30; design ID becomes EC437008. Part 2 telemetry must get another endpoint. |
| `constraints/*lvds.xdc`, `vivado/build.tcl`, `build.py` | Separate pin variants, CMV_LVDS define, explicit build mode and retained source-hashed logs. |
| `python/cmv300.py`, `sensor_board.py`, `fp_api.py` | Working copies of lab camera/SPI/USB code. Acquisition control now preserves the 40 MHz selection bit. |
| `python/part1_camera.py` | Receiver diagnostics, board/clock/bitstream-specific calibration, metadata checks and fresh sessions. |
| `python/part1_analysis.py` | Offline ROI statistics, fits, plots, correlation and optional optical QE estimate. |
| `part1.py` | Eye, capture, benchmark, light sweep, dark pair, analysis, comparison and explicitly synthetic test commands. |

The earlier '11 inherited files unchanged' statement described the November 24 checkpoint. Integration now changes the subsystem, ring and top. The original copies under ExternalFiles remain reference material. SPI was not rewritten: register configuration still uses the existing Lab 9/10 master.

### 24.2 Trace one pixel and understand the clocks

`Out1..4 pins -> IBUFDS -> IDELAYE2 -> ISERDESE2 -> 6-bit chunks -> WordAlign -> whole-word deskew -> LvdsCapture -> 49-bit FIFO -> write DMA -> DDR ring -> read DMA -> A1 USB pipe -> unpack/deinterleave -> NumPy image`.

The fifth lane follows the same physical path but contains control flags. Low bits 0, 1, 2 are DVAL, LVAL, FVAL; fixed high bits help detect malformed words. One valid interval contains four 12-bit pixels. The existing FIFO entry stays `{EOF,Out4,Out3,Out2,Out1}`. EOF is a separate entry after exact expected geometry, not an extra pixel.

At CLK_IN = 40 MHz the returned clock is nominally 240 MHz. DDR samples 480 million bits/s/lane. Six bits per ISERDES output give an 80 MHz fabric clock. Two chunks form a 12-bit word: four pixels arrive at 40 million groups/s during DVAL. At 25 MHz, fabric clock is 50 MHz. These are clock/rate calculations, NOT measured host fps.

BUFIO drives the fast sampling clock; BUFR divide by 3 drives CLKDIV/fabric. IDELAYCTRL uses the board 200 MHz oscillator. Reference reset lasts 63 reference cycles; PHY reset lasts 127 host cycles. BUFR reset releases using the running host domain, avoiding a reset that needs its own stopped output clock to release. Receiver reset asserts asynchronously and deasserts through four receiver-clock stages after delay calibration.

Primitive Q6 is the earliest sampled bit and Q1 the latest. chunk[0] receives Q6. The reversal switch is a bring-up aid, not automatic image correction. Varying-pixel simulation/readback is essential: constant training alone cannot establish correct pixel order.

### 24.3 Why independent locks are not sufficient

Each word aligner finds an offset modulo 12. Control offset 11 and data offset 0 can represent a data stream one bit later whose reconstructed output is a whole word older. Concatenating both outputs would attach the pixel to the wrong DVAL.

Deskew uses the nearest signed offset relative to control, assuming physical lane skew strictly less than six bit periods. Difference>6 means a newer word, difference<-6 an older word. Zero/one/two-word histories delay each lane to the oldest. Three warm-up words precede valid output. This bounded-skew assumption still needs physical justification; training is periodic and cannot uniquely establish unbounded whole-word latency. Correlation and changing-pixel tests check the assumed correspondence.

### 24.4 New endpoint contract and safe recovery

| Endpoint | Meaning |
| --- | --- |
| WireIn07 | tap4:0, lane7:5, reverse8, freeze9, training27:16 (normally055). Control trains on080. |
| Trigger41 bit9 | Latch/load selected tap through request/acknowledge crossing. |
| Trigger41 bit10 | Reset/retrain PHY; only while acquisition is off. |
| Trigger41 bit11 | Coherent selected-lane checked/error snapshot. |
| WireOut29 / 2A in LVDS | 32-bit checked/error training-word counts. Parallel retains snapshot/mask diagnostics. |
| WireOut2F | lock4:0, delay-ready5, clock-running6, reverse7, error11:8, reserved15:12, offset19:16, tap24:20, control27:25, active28, freeze29, busy30, LVDS31. |
| WireIn06 | Expected LVDS output rows; must match SPI Number_lines. 0 means 488, otherwise even 2..488. |
| WireOut24 bit31 | Fatal acquisition fault, sticky until FPGA reload; replaces old free-run echo. |
| PipeOutA2 | Four little-endian words/frame: C3010001 magic, full 32-bit sequence, pixels, padded 1024-byte blocks. |
| WireOut30 | bit31 present; bit15 metadata overflow; bits11:0 available metadata words. |
| WireOut2B31:24 | Compatibility low 8 sequence bits. Use A2 for full sequence. |

Tap/snapshot data is latched in the host domain and held while its request toggle crosses. The receiver latches counters before acknowledgement returns. The host waits for busy to clear, then reads the held result. Other configuration is set while idle and held throughout acquisition; arbitrary changes during a frame are unsupported.

A metadata record is queued when the read DMA starts its matching frame. The FIFO holds 2048 words / 512 records. The near-full threshold reserves room for all four record words. Host checks magic, geometry, monotonic sequence and exact transfer lengths. At 350 fps metadata payload is 5600 bytes/s, plus USB call overhead. Image payload format stays unchanged.

Receiver framing faults, stopped acquisition clock, pixel FIFO overflow or metadata overflow stop new acquisition work and latch fatal status. Recovery is a fresh FPGA configuration resetting FIFO, DMA and ring together. Clearing only the aligner risks joining a partial old frame to a new frame. Normal stop may discard the current tail, so each new hardware CLI session reloads the FPGA. We do not claim transport-wide graceful drain of the final frame.

### 24.5 Eye scan procedure and interpretation

A common-tap search establishes initial lock. Alignment is then frozen while each lane's 32 tap settings are measured. Per tap: load, settle, snapshot counters, dwell, snapshot again. Passing means at least 1000 checked words and zero word errors. Report tested count/dwell; finite zero-error observations do not prove zero BER.

Choose the longest NONWRAPPING passing interval. First 5, last 19 means 15 passing samples but 14 tap spacings. Nominal span=14*78.125ps. Center 12 has seven spacings to each observed edge. Edge 0 or 31 is labelled scan-limited: the true eye boundary was not measured. A minimum four-spacing span is our bring-up criterion, not a manufacturer specification. The ps scale is nominal and needs bench qualification.

Calibration JSON includes every sample, selected tap, margins, board serial, clock frequency and bitstream SHA256. A 25 MHz scan cannot silently calibrate 40 MHz; another board or rebuilt bitstream also requires a new scan. After loading all centers, retrain and require all lanes ready.

### 24.6 What the Python measurements calculate

Benchmark warms up, then times complete multi-frame USB reads for at least 30 seconds with a monotonic clock, including metadata/status overhead. It saves delivered fps, padded USB MB/s, useful pixel MB/s, sequence gaps and ring drop-counter delta. Counter and delivered-sequence windows differ at boundaries because frames can already be buffered. Both are recorded without pretending they count exactly the same interval. Full 488-row frames occupy 475136 padded bytes; 350 fps needs 166.2976 MB/s image-pipe traffic. Simulation throughput is never substituted for this measurement.

Light sweep saves full-resolution raw A/B pairs, actual quantized exposure, gain readbacks, frame metadata and scene notes. Each exposure uses a fresh configuration, discards two startup frames and saves the next two consecutive frames. This avoids stale images from the previous exposure. Dark pair is a separate command because YOU must physically cap the lens. Lux, focus, target uniformity and lighting stability are measurements/setup actions, not software assumptions.

Analysis converts to floating point BEFORE subtracting, preventing unsigned wrap. For central 100 x 100 ROI:

- Mean: mean((A+B)/2).
- Temporal noise: std(A-B,ddof=1)/sqrt(2).
- Spatial spread: std((A+B)/2,ddof=1).
- Pair drift: mean(A)-mean(B), to reveal illumination changes.

Two frames provide a spatial estimate of temporal variance, not a long time series at each pixel. Linearity fits unclipped mean versus actual exposure; report fit indices, R-squared, worst absolute residual/ADC full scale*100 and its exposure. SNR is dark-subtracted signal/temporal noise. Read-noise domination predicts log-log slope 1; shot-noise domination predicts 1/2. Peak before clipping is reported as ratio and 20*log10(ratio).

Photon-transfer fit is temporal variance versus dark-subtracted mean. Defaults restrict signal to 10-70% ADC range, exclude clipping, and require variance>2*darkvariance. Slope is DN/electron; K=1/slope is electrons/DN. Record slope standard error, fit points and R-squared. Negative intercept is reported as invalid for an intercept-derived noise estimate, never silently clamped. Compare sqrt(intercept) with independently measured dark pair noise; multiply by K for electrons.

First near-clipped exposure gives apparent full well. Without observed saturation, full well and DR remain unavailable; collect longer exposures. ADC clipping can occur before physical pixel full well. DR=full_well_DN/dark_noise_DN; dB=20log10DR. Datasheet comparisons must acknowledge gain, spectrum and operating conditions.

Optional QE requires explicit optical JSON: measured lux, Lambertian target reflectance, lens transmission, f-number, luminous efficacy, representative wavelength, pixel size and relative uncertainties. Target luminance=E*rho/pi; image illuminance=pi*L*T/(4N^2); divide by lm/W for W/m^2. Multiply pixelarea*exposure and divide by hc/lambda to obtain photons. Electrons=signalDN*K; QE=electrons/photons. An estimate outside 0..1 is flagged, not hidden. Independent relative uncertainties combine in quadrature; f-number and pixel size enter with factor 2. Correlated errors and broadband spectral approximations need discussion.

### 24.7 Verification record

Final test evidence and the Saturday command sequence follow below. Historical failed runs are retained in build/. Folder existence is not success: inspect result.json and logs. Synthetic fixtures/plots explicitly say they are NOT camera measurements.

### 24.8 Run the code and collect the missing evidence

`run.ps1` finds this machine's working Python executable, but its launch test failed because Windows disables PowerShell scripts. The plain python command also points to the Windows Store alias. The commands below therefore invoke the installed interpreter directly without changing execution policy. `verify.py` saves stdout logs, exit codes and source SHA256 hashes in a unique build/verification directory. It runs offline protocol/statistics tests, a deterministic synthetic analysis and CLI help; --rtl also runs every Vivado suite. NumPy/Matplotlib are installed locally in .pythondeps for Python 3.12, and python/requirements.txt lists portable requirements. FrontPanel remains a separate hardware-only native SDK dependency. FINAL_PROJECT_PYTHON can select another interpreter, but a different Python version needs compatible native dependency builds instead of the current .pythondeps binaries.

```powershell
$projectPython = Join-Path $env:USERPROFILE '.cache\codex-runtimes\codex-primary-runtime\dependencies\python\python.exe'
if ($env:FINAL_PROJECT_PYTHON) { $projectPython = $env:FINAL_PROJECT_PYTHON }
& $projectPython verify.py
& $projectPython verify.py --rtl
& $projectPython build.py --check
& $projectPython build.py --build parallel
& $projectPython build.py --build lvds
& $projectPython part1.py --help
```

The build commands require Artix-7 support for xc7a75tfgg484-1. The attempted LVDS build stopped at preflight; it did not create a bitstream. The installed updater also refused to run without a Windows administrator session. This is an environment blocker, not a successful synth/route result. Do not substitute another FPGA part. After installing support, review setup/hold, DRC, CDC and pin reports; the LVDS +/-0.6ns input launch envelope is provisional, not a measured sensor/PCB timing specification. A clean report under assumed constraints alone is insufficient physical signoff.

The complete bench procedure is in [PART1_SATURDAY.md](PART1_SATURDAY.md). Set $lvdsBit and $parallelBit to the new successful bitfiles. Its commands cover:

```powershell
& $projectPython part1.py eye --bitfile $lvdsBit --clock 25 --out measurements/eye25
& $projectPython part1.py eye --bitfile $lvdsBit --clock 40 --out measurements/eye40
& $projectPython part1.py bench --bitfile $lvdsBit --clock 40 --calibration measurements/eye40/eye.json --seconds 30 --batch 16 --exposure-ms 0.1 --out measurements/benchmark
& $projectPython part1.py capture --bitfile $parallelBit --clock 25 --exposure-ms 1 --note 'Actual static-scene setup' --out measurements/parallel_scene
& $projectPython part1.py capture --bitfile $lvdsBit --clock 40 --calibration measurements/eye40/eye.json --exposure-ms 1 --note 'Same unchanged scene' --out measurements/lvds_scene
& $projectPython part1.py compare measurements/parallel_scene/frame.npy measurements/lvds_scene/frame.npy --out measurements/correlation
& $projectPython part1.py sweep --bitfile $lvdsBit --clock 40 --calibration measurements/eye40/eye.json --min-ms 0.01 --max-ms 20 --steps 15 --note 'Actual lux, white target, lens, focus, gain, temperature' --out measurements/light
# Physically cap the lens before this command:
& $projectPython part1.py dark --bitfile $lvdsBit --clock 40 --calibration measurements/eye40/eye.json --min-ms 0.01 --note 'Lens capped; actual setup observations' --out measurements/dark
& $projectPython part1.py analyze measurements/light/pairs.npz measurements/dark/pairs.npz --out measurements/analysis
```

Exposure bounds above are examples. Preview to choose a maximum slightly beyond saturation on YOUR target. Use the same shortest exposure for dark and light; analysis checks identity, gain, geometry and matching shortest exposure. A new output directory is required to avoid overwriting evidence. A failed sweep checkpoints all completed raw pairs. The hardware run.json records completion or the actual exception. Fill optics.example.json's null lux and actual lens values before passing a copied file with --optics to analyze. Default optical numbers are explicitly examples, not measurements.

Manual frame reads now wait for a fresh A2 record before reading A1 bytes. The old length register can still contain a previous frame's size while a request crosses domains. Fresh metadata is the acknowledgement for this dispatch. A2 magic/geometry/sequence and image padding are checked; only a complete read is acknowledged to free its DDR slot. Stream reads likewise check zero padding and matching metadata. USB timeout is 5 seconds; missing metadata/commands have separate bounded waits.

The supplied v2.1 datasheet section 1.3 lists 20 ke- full well, 20 e- RMS dark noise, 0.2 DN/e- conversion at recommended 12-bit gain, and 60 dB DR. These are reference specifications, NOT our results. The analysis includes them beside measured outputs for comparison. Use the actual camera revision and explain gain/temperature/spectrum differences. QE uncertainty also includes the fitted gain error, pair-mean random error and nominal exposure quantization unless explicitly supplied; large optical systematic uncertainties still dominate many setups.

### 24.9 Debugging lessons and presentation questions

1. **Why did we keep SPI?** It already programs camera registers. LVDS carries high-rate pixel/control data, so its receiver is the new hardware block. SPI and LVDS serve different paths.
2. **What was wrong with the old start call?** It built a new control word without bit 2, silently clearing 40 MHz selection. The working driver preserves it and the benchmark checks the measured returned word clock.
3. **Why does the build flag need special treatment?** Before powering the camera, there is no returned receiver clock. The host still needs to know which bitfile it loaded. Wire 2F bit 31 is therefore driven independently of receiver-domain status updates.
4. **Does IDELAY_VALUE(10) mean tap 10 at startup?** Not in VAR_LOAD mode: the vendor model initializes its counter at zero. We now state zero explicitly and load calibrated taps through LD/CNTVALUEIN. REGRST resets the optional pipeline register, not the loaded delay counter; a test checks tap survival across retraining.
5. **Why widen sequence numbers?** An eight-bit signed oldest-slot comparison can misorder READY frames after a large drop gap. Full32-bit sequence bookkeeping plus metadata makes gaps visible and avoids this short rollover horizon. The regression creates 400 dropped frames while old slots remain queued.
6. **What does a passing simulation establish?** Correct decoded words, geometry, FIFO/DMA/metadata behavior against a digital model and vendor primitive models. It does not establish actual bank voltage, PCB eye opening, device timing closure, USB performance or sensor noise.
7. **Why is a stopped clock special?** Logic clocked by that clock cannot time out when it stops. A Gray-coded receiver counter crosses to the independent host clock, whose measurement window can detect no progress and latch a fault.
8. **Why not clear a fault and keep going?** Partial image data may already be in FIFO/DDR. Reloading the FPGA resets the entire transport, preventing accidental concatenation. A retrain/counter-clear test must leave the fatal latch set.
9. **Why use A-B for temporal noise?** Static scene and fixed spatial structure largely cancel. Dividing its standard deviation by sqrt(2) accounts for two independent noisy frames. Casting before subtraction prevents uint16 wrap.
10. **What remains before saying Part 1 is finished?** A routed board build and actual eye, 30-second throughput/drop, static-scene correlation, uniform-light/dark sweep, plots and qualified parameter estimates. No synthetic fixture can satisfy those experimental requirements.

### 24.10 Verification evidence and qualification

Verification evidence is recorded below. All entries marked offline/simulation have hardware_evidence=false. The three synthetic plots were visually inspected: labels/units are legible and every title explicitly states that they are synthetic, not camera measurements.

| Verification | Actual result | Evidence |
| --- | --- | --- |
| Word alignment, unchanged digital RTL | PASS: 12,846 checks, all 12 offsets and both training patterns | build/sim/align/20261124T225359_783711Z_4db5d5/result.json |
| LVDS digital frame decoder, unchanged RTL | PASS: 422,601 checks, including full 648x488 geometry and fault cases | build/sim/capture/20261124T225014_114057Z_5f83db/result.json |
| Inherited four-pixel packer | PASS: 335,378 cycles including 79,056 full-frame entries | build/sim/packer/20261124T225028_400303Z_8d02a3/result.json |
| Whole-word deskew | PASS: 5,232 comparisons, every capture phase, lanes earlier/later than control | build/sim/deskew/20261125T061625_035665Z_c3cfe3/result.json |
| Metadata FIFO | PASS: 1,200 record-word checks plus full-FIFO overflow/sticky fault | build/sim/metadata/20261125T061731_709759Z_1e43cd/result.json |
| Sequence/ring ordering | PASS: 400 drops, reads 0, 1, 2, 403 in order, and no stale frame dispatch after restart | build/sim/sequence/20261126T025815_604613Z_23d5ab/result.json |
| Parallel integration after final ring fix | PASS: inherited regression, zero failures, pixel/padding and drop checks | build/sim/parallel/20261126T024941_552340Z_c2b286/result.json |
| Offline host/statistics/CLI | PASS: 12 unit tests, synthetic analysis including QE uncertainty, CLI help | build/verification/20261126T032507_975586Z_b5bcc0/result.json |
| Board top-level syntax, both conditional branches | PASS: xvlog compiled parallel and CMV_LVDS variants; syntax only, not vendor-IP elaboration or timing | build/syntax/20261126T032411_329312Z_9d9655/result.json |
| LVDS physical-primitives + DDR integration | PASS: zero failures; short 25 MHz frames, two full 40 MHz frames, every pixel/padding byte, metadata, tap checks and stopped-clock fault/recovery behavior | build/sim/lvds/20261126T024911_938789Z_094421/result.json |
| Board build | BLOCKED: target Artix-7 device package absent; no bitstream | build/lvds/20261125T061445_135659Z_f0a585/result.json |
| Hardware eye/fps/correlation/characterization | NOT RUN: board and lab equipment unavailable | No measured data exists yet |

The deterministic synthetic test uses known 4 e-/DN conversion and 3 DN read noise. It recovered 3.994772 e-/DN and 3.012026 DN dark noise, with photon-transfer R-squared 0.998646. These numbers validate the analysis algorithm only; they are NOT CMV300 measurements. The final synthetic fixture also exercises QE uncertainty propagation using explicitly assumed optics.

Test development exposed missing simulator library selection (secureip is required alongside unisims_ver), unconnected metadata read in the inherited parallel test, and XPM startup/reset assertions before operational FIFO use. The working metadata FIFO follows the other inherited XPM FIFOs with SIM_ASSERT_CHK=0; explicit post-reset record, ordering, capacity and overflow checks are in tb_frame_metadata.sv. Do not count the earlier run containing startup errors as a clean pass. The superseded long LVDS run was stopped after a new extended test was launched; its partial logs are debugging evidence, not a passing final result.

The extended LVDS test uses the actual vendor IBUFDS/IDELAYE2/ISERDESE2/BUFIO/BUFR models. Only the diagnostic frequency window is shortened from 100800 to 1008 host cycles to reduce idle simulation time; production remains 1 ms. It tests build identity before the returned clock starts, all-lane lock, coherent counters, loading tap 10 and preserving it across retrain, short 25 MHz frames, full 40 MHz frames, metadata, zero padding, stopped-clock fault and refusal to clear that fault by counter reset/retrain. A passing run still cannot establish physical eye/timing/USB performance.

The legacy command-line entry at python/cmv300.py is deliberately disabled because its old eye-scan status interpretation differs from EC437008. The reused class remains the low-level library. Run part1.py for the current receiver. ExternalFiles retains the original lab CLI unchanged.

### 24.11 Remaining acceptance checklist

- [ ] Install the missing Artix-7 device support in an administrator session.
- [ ] Install the vendor FrontPanel Python SDK for the selected interpreter and verify `import ok`.
- [ ] Build both actual board variants, inspect timing/DRC/CDC/pin reports and validate the provisional LVDS timing envelope.
- [ ] Confirm physical board/camera variant, bank voltage, wiring/termination and USB3 link.
- [ ] Measure each lane's eye and report observed width, center, margins and scan-limited edges.
- [ ] Deliver full 648x488 images at at least 350 fps for at least 30 seconds; retain raw sequence/counter evidence and explain drops/boundary accounting.
- [ ] Capture an unchanged textured scene through both interfaces and inspect correlation, orientation and seams.
- [ ] Measure illuminance, collect about 15 light exposure pairs through saturation plus the matching shortest-exposure dark pair.
- [ ] Inspect/finalize fits, noise/gain/full-well/DR estimates and optional QE assumptions/uncertainties; compare with the correct datasheet revision.
- [ ] Submit the requested separate Verilog/Python files with raw data and plots.

Part 2 sensors, scheduling, motor control and tracking remain outside this Part 1 implementation. I2C_Transmit.v is still the inherited stub; this work does not claim six-sensor functionality.

### 24.12 A real integration bug found by restarting streaming

The extended LVDS test changes from short 25 MHz frames to full 40 MHz frames. That exposed an inherited ring hazard: READY/oldest selection is registered, so it can still refer to an old frame one cycle AFTER acquisition startup has cleared that slot. Starting acquisition and streaming together could dispatch that stale selection and prepend an old short frame to a new full-frame stream.

A focused reproduction in tb_ring_sequence.sv fills old READY slots, stops acquisition, then starts acquisition and streaming together without producing any new frame. Before the fix it logged `TB: FAIL stale frame dispatched during acquisition restart` (build/sim/sequence/20261126T024552_367221Z_f7d9c4). This failure is retained as evidence; it was not weakened or removed.

The fix in CMV300_FrameRing.v introduces can_read: the registered selection must still name a slot whose CURRENT state is READY, the read DMA must be idle, the acquisition-start edge must be absent, and the writer must not be in W_FLUSH. Both manual and automatic read dispatch use that predicate. Checking only the acquisition-start edge missed the following stale pipeline cycle. Rechecking current ownership also prevents dispatching a slot already consumed by a previous read.

The updated regression still checks 400 drops and full 32-bit ordering, and additionally rejects any read dispatch during restart before a new frame exists. Parallel and physical-input LVDS integration are rerun because they share this ring. Earlier passing runs above describe their exact earlier source revisions; the final reruns below supersede them for the shared-ring change.

Host environment check: `import ok` failed; no Windows FrontPanel installation was found under the normal Program Files locations. This is a second setup prerequisite, separate from the missing FPGA device package. The [official Python API instructions](https://docs.opalkelly.com/fpsdk/frontpanel-api/programming-languages/python-api/) describe installing the classic binding from the SDK's local API/Python wheel directory; use that binding for this reused driver. The current documentation supports Python 3.11+, including this launcher’s3.12. The SDK comes from the [Pins portal](https://pins.opalkelly.com/downloads) or the [Platform development-kit workflow](https://docs.opalkelly.com/fpplatform/frontpanel-sdk/). The FrontPanel SDK installation has not been completed. The Vivado updater separately refused to run without Windows administrator rights. PART1_SATURDAY.md has the exact setup guidance. All offline tests remain independent of the native SDK.

Simulator infrastructure: disposable compilation files now go to a uniquely named Windows temporary directory; each result.json records simulation_work_dir. Logs and source manifests remain under the project's build/sim folder. The sequence/restart test also passed using that location (build/sim/sequence/20261126T025815_604613Z_23d5ab). Existing full integration runs retain their original working directory and will finish there. Temporary caches are not deleted automatically.

### 24.13 Concrete pixel and clock walkthrough for your presentation

Suppose one valid four-lane interval contains Out1=0x123, Out2=0xABC, Out3=0x456, Out4=0xDEF. The 48-bit FIFO payload is `DEF456ABC123`. The packed USB bytes are `23 C1 AB 56 F4 DE`. For the first interval of the first row pair, Python places those values at (row 0, col 0), (row 0, col 324), (row 1, col 0), and (row 1, col 324). They are not four adjacent horizontal pixels. EOF is a separate FIFO entry with bit 48 set; its lower 48 bits are ignored, so EOF cannot become a displayed pixel.

```mermaid
flowchart LR
    subgraph RX[Returned-clock domain: 50 or 80 MHz fabric]
        A[Five differential lanes] --> B[Input delays and DDR deserializers]
        B --> C[Six-bit chunks]
        C --> D[12-bit word alignment and deskew]
        D --> E[Control/geometry checks]
    end
    E --> F[49-bit asynchronous pixel FIFO]
    subgraph DDR[DDR user domain: 100 MHz]
        F --> G[Write DMA and three-slot ring]
        G --> H[Read DMA]
        G --> M[Sequence and geometry record]
    end
    H --> I[32-bit asynchronous image FIFO]
    M --> N[32-bit asynchronous metadata FIFO]
    subgraph HOST[FrontPanel domain: approximately 100.8 MHz]
        I --> J[A1 block pipe]
        N --> O[A2 metadata pipe]
    end
    J --> K[Python unpack and raster mapping]
    O --> L[Python sequence/geometry validation]
```

At full 488 rows there are 316224 pixels and 79056 four-lane groups. Packed 12-bit pixels require 474336 useful bytes, padded to 475136 bytes / 464 USB blocks. At 350 fps the padded image transfer is 166.2976 MB/s. Storing every pixel as 16 bits would require 632832 padded bytes/frame, or 221.4912 MB/s at 350 fps. This arithmetic explains the packed format; only the real benchmark can establish available bandwidth.

The benchmark reads every counted frame into host RAM, validates metadata and padding, and saves the last representative image plus per-frame sequences and per-batch counters. It does not save a multi-gigabyte raw movie or measure live display speed. Unpacking every frame, plotting or disk-writing inside the timed loop would measure additional software work; the recorded result states the actual delivered-to-host scope.

When explaining the code, open files in this order: LvdsLane (pins/chunks), WordAlign (word boundary), LvdsDeskew (matching word age), LvdsCapture (frame validity), Subsystem (FIFO and DMA connection), FrameRing/FrameMetadata (ownership and frame identity), part1_camera.py (host handshake), then part1_analysis.py (measurement formulas). The 32-bit ordering comparisons change the ring's timing path, so timing closure must be rechecked on the real FPGA part.

Final shared-ring reruns: the restart/sequence regression passed at build/sim/sequence/20261126T024858_644037Z_76f335/result.json, and the complete parallel regression passed with zero failures at build/sim/parallel/20261126T024941_552340Z_c2b286/result.json. These supersede the earlier pre-fix ring/parallel evidence. The final full LVDS run also passed with zero failures at build/sim/lvds/20261126T024911_938789Z_094421/result.json, including both full-frame readbacks and stopped-clock checks.

### 24.14 Final setup and verification details

The top-level syntax check now explicitly compiles SensorBoard_Top.v both with and without CMV_LVDS. The integration testbench directly instantiates the subsystem with LVDS=1, so it exercises the receiver regardless of the top-level macro; however, its previous compiler invocation only parsed the top-level parallel branch. build.py now includes the macro for future LVDS-suite compilation. Separate syntax checks passed for both branches at build/syntax/20261126T032411_329312Z_9d9655/result.json. These checks do not elaborate generated FrontPanel/MIG IP or prove placement, routing or timing. The completed full integration test used the same functional HDL; this late runner change adds top-level syntax coverage only. A post-run SHA256 comparison confirmed every tested HDL/model/testbench file still matches the passing run; only build.py differs because of the documented runner improvements.

The first standalone syntax attempt failed because Vivado could not open its log in the sandbox-created temporary directory (build/syntax/20261126T032342_469291Z_982a18). Retrying with the approved unrestricted tool invocation succeeded; this was a filesystem access issue, not a Verilog failure. No Windows execution policy was changed. The optional run.ps1 launcher is blocked by the machine's current script policy, so section 24.8 and PART1_SATURDAY.md now use the Python executable directly. The interpreter and offline CLI were verified through those direct invocations.

A further local search found the inherited macOS FrontPanel .dylib files and Python wrappers, but no usable Windows native SDK in the project or Downloads. Copying ok.py alone cannot replace the required Windows native library. Install the vendor Windows SDK and matching Python binding before connecting to the camera.

### 24.15 Where we leave Part 1

The final LVDS run ended with `RESULT: ALL PASS (0 failures)`. It checked all 316224 pixels and zero padding in each of two full 648 x 488 frames at the simulated 40 MHz input setting. Their metadata identified sequences 4 and 5 after the earlier short-frame/restart exercise, with 316224 pixels and 464 blocks each. Geometry remained 488 rows, and FIFO/metadata/fatal error flags stayed clear during valid capture. Forcing the returned differential clock to stop then set the fatal latch; clearing counters and retraining did not clear that latch. This is the intended requirement to reload the whole FPGA after a broken acquisition.

The final offline run at build/verification/20261126T032507_975586Z_b5bcc0/result.json passed all 12 Python tests, deterministic synthetic analysis (including QE uncertainty), and CLI help. No hardware test remains secretly running in the background. The files, commands, evidence paths, design choices, discovered bugs and remaining limits are recorded above.

When you return, start with the pixel/clock walkthrough in 24.13 and the file map in 24.1. Before Saturday, install the missing Artix-7 support and Windows FrontPanel SDK, then generate and inspect the real board builds. On Saturday, follow PART1_SATURDAY.md to measure eyes, throughput/drops, image correlation and camera characterization. The code and offline verification are ready for that next stage; full Part 1 experimental completion still requires those real results and the associated submission files.

## 25. Nine-item demo walkthrough, November 28, 2026

This is a presentation guide requested after implementation. No new RTL or Python behavior was changed for this walkthrough, and no new hardware measurements were made. The numerical eye example below is illustrative. Use the actual lab outputs for the demo.

We retained the Lab 9 SPI register interface and the Lab 10 DDR/USB transport, then added the LVDS receiver, integration/metadata/fault handling and Part 1 host tools. SPI tells the camera how to operate. Four LVDS data lanes carry pixel values; a fifth lane carries control information. The FPGA samples and aligns those bits, identifies valid image pixels, buffers complete frames in DDR and sends packed data over USB. Python reconstructs the image and performs the measurements. A DN (digital number) is an ADC output count; our 12-bit LVDS image ranges from 0 to 4095 DN.

### 25.1 Thirty-second acquisition: did complete images reach the host fast enough?

The `bench` command in [part1.py](part1.py) measures complete frames received by the computer divided by elapsed wall-clock time. At least 350 fps for 30 seconds means at least 10500 frames over exactly 30 seconds; if the actual run lasts longer, divide by its actual duration. We check full 648 x 488 geometry, metadata and padding. Warm-up is excluded. This measures transfer into host memory, including metadata/status overhead, rather than the sensor clock rate or a live-display frame rate.

The FPGA attaches a 32-bit frame sequence. A jump from sequence 100 to 103 means two intervening frames are missing from the delivered stream. We also record the ring's drop-counter change. Those two windows can differ at acquisition boundaries because some frames were already buffered. Report both with that explanation, using benchmark.json, frames.csv and batches.csv. A simulated frame rate is not acceptable evidence.

### 25.2 Pixel format: why packed 12-bit?

Two 12-bit pixels occupy three bytes. We preserve every sensor bit without allocating a partly unused 16-bit word per pixel.

- Pixels/frame = 648 * 488 = 316224.
- Useful bytes/frame = 316224 * 12/8 = 474336.
- The USB block interface pads that to 475136 bytes/frame.
- At 350 fps, the image pipe needs 475136 * 350 = 166297600 bytes/s, or about 166.3 MB/s.
- A 16-bit-per-pixel transport would need about 221.5 MB/s with block padding at the same frame rate.

Packing cuts the traffic by approximately 25 percent and provides more USB/transport margin. The arithmetic supports the choice; it does not prove that 16-bit transfer is impossible or that this board already sustains the required bandwidth. The benchmark establishes actual delivery.

### 25.3 Eye scan: when should the FPGA sample each lane?

An adjustable input delay changes the sampling time. [scan_eye](python/part1_camera.py) tests 32 tap settings on each data/control lane against known training words. It records checked words and errors, finds the widest passing interval and chooses its middle. This is a digital timing/error scan, not an oscilloscope voltage eye.

Example only: passing taps 5 through 19 span 14 tap intervals, not 15. At the nominal 78.125 ps/tap scale, the observed width is 1093.75 ps. Center tap 12 has seven tap intervals, or 546.875 ps, of margin to each observed edge. Actual results are per lane in eye.json; eye.png plots training errors. If a passing region reaches tap 0 or 31, that edge is scan-limited, so we have not located its true boundary. Zero errors during a finite dwell is a measured observation, not a guarantee of zero bit error rate forever.

Presentation idea: 'I sample near the middle of the reliable timing window, leaving room for timing variation on either side.'

### 25.4 Cross-port comparison: did LVDS reconstruct the correct image?

Capture the same stationary, textured scene using the parallel and LVDS paths, holding lens, lighting and exposure as consistent as possible. [compare_images](python/part1_analysis.py) compares corresponding raster positions and reports Pearson correlation r. A result near +1 indicates the same spatial brightness pattern. It helps expose lane swaps, row ordering errors and image seams; inspect the images as well.

The parallel path is 10-bit and LVDS is 12-bit, so equal raw DN values are not expected. Correlation tolerates a positive scale/offset difference. The tool does not search for a flip, rotation or shift that could conceal a mapping error. Show correlation.png and the exact r from correlation.json.

### 25.5 Linearity: does twice the exposure give twice the signal?

At fixed illumination, collect pairs of images across about 15 exposures. Analyze a central 100 x 100 region. Plot the average DN against actual, quantized exposure in milliseconds and fit the useful unsaturated region. A straight response supports proportionality between collected light and output signal; the intercept can include a black offset.

Report the fit, R-squared, the worst deviation and its exposure. Our deviation is 100 * abs(measured mean - fitted mean) / ADC full scale, so it is percent full scale, not percent of that point's reading. The plot is linearity.png; exact fit metrics and selected indices are under linearity in analysis.json. These numbers are saved separately rather than all being automatically printed on the plot, so include them beside it in the demo.

### 25.6 SNR: how large is the signal compared with random noise?

Signal is the light mean minus the dark mean, in DN. Noise is the temporal standard deviation from the two-frame difference, also in DN. SNR = signal / noise; its dB value is 20*log10(SNR).

At weak illumination, approximately constant read noise dominates. At higher signal, random photon arrivals produce shot noise whose standard deviation grows approximately as the square root of signal. SNR therefore improves differently in the two regions. We mark the estimated point where read-noise variance equals shot-noise variance. With K in electrons/DN and dark noise sigma_dark in DN, crossover signal = K * sigma_dark^2 DN. Show snr.png, its crossover marker, and peak_snr_db from analysis.json. The reported peak excludes the clipped region.

### 25.7 Variance against signal: how do DN relate to electrons?

In the shot-limited region, fit temporal variance v (DN squared) against dark-subtracted signal s (DN):

    v = m*s + b
    K = 1/m                  electrons/DN
    fitted read noise = sqrt(b)       DN RMS
    fitted read noise = K*sqrt(b)     electrons RMS

Random photon arrivals have variance equal to their mean in electrons; converting both axes into DN produces that slope relationship. State which gain convention you use: m is DN/electron, whereas our K is electrons/DN. The fitted intercept estimates the signal-independent noise variance. Compare its square root with the independent dark-pair noise. A negative intercept is not a physical read-noise estimate and is reported as invalid, not silently repaired.

Show photon_transfer.png with the selected fit points and analysis.json's photon_transfer values. The script saves fitted read noise in DN and K separately; multiply them to quote fitted noise in electrons. Its main read_noise_e field instead uses the independently measured dark-pair noise multiplied by K. Keep those two estimates distinct when explaining agreement or disagreement.

### 25.8 Why subtract two frames before measuring noise?

An image contains scene structure, pixel-to-pixel sensitivity differences and random noise. Under unchanged illumination, the first two largely repeat in consecutive frames; subtracting A-B cancels those fixed patterns. The remaining differences estimate temporal fluctuations. Independent equal-noise frames contribute two noise variances:

    Var(A-B) = Var(A) + Var(B) = 2*sigma^2
    sigma = std(A-B) / sqrt(2)

That division converts the noise of the difference back to the noise of one frame. Python casts to floating point before subtraction so unsigned image values cannot wrap. Motion or illumination drift breaks the fixed-pattern cancellation assumption, so inspect pair drift and keep the target still.

In your own words: 'A pixel that is consistently brighter than its neighbors is not necessarily noisy. I subtract two unchanged views to remove that repeatable pattern and measure how the pixels fluctuate between frames.'

### 25.9 Dynamic range and quantum efficiency

Dynamic range compares the largest usable signal with the smallest signal scale set by read noise:

    DR = full-well signal / read noise       dimensionless ratio
    DR_dB = 20*log10(DR)                     dB

Use electrons for both numerator and denominator, or DN for both with unchanged gain. Our full-well estimate is an apparent saturation limit: ADC clipping can precede the pixel's physical charge capacity. Without observed saturation, the script leaves full well and DR unavailable rather than inventing them.

QE = collected photoelectrons / incident photons, a dimensionless fraction usually stated as a percentage. Collected electrons come from dark-subtracted DN times K. Incident photons are estimated through this chain:

    Measured target illuminance (lux)
      -> target luminance using reflectance and a Lambertian reflection model
      -> sensor illuminance using lens transmission and f-number
      -> irradiance (W/m^2) using the source's assumed luminous efficacy (lm/W)
      -> energy per pixel using pixel area (m^2) and actual exposure (s)
      -> photons using assumed representative photon energy hc/lambda
      -> QE using the measured signal and fitted K

Name and justify every input/assumption: lux-meter reading and source stability; target reflectance and diffuse/Lambertian behavior; lens transmission; f-number; on-axis lens geometry and neglected vignetting; source spectrum/luminous efficacy; representative wavelength; square-pixel dimensions/area; actual exposure; dark subtraction; conversion gain from the fit; and uncertainties in those quantities. The current independent-error propagation assumes uncorrelated input uncertainties. Broadband spectrum and optical geometry can introduce systematic errors beyond that simplified propagation.

Run analysis with a filled optical-input JSON using --optics; the software cannot infer these measurements from an image alone. QE is required for this demo even though the CLI permits analysis without it. Quote the estimate and uncertainty as a broadband model-based estimate, not a calibrated wavelength-resolved QE measurement. Values outside 0 to 1 are flagged for investigation.

The main distinction to remember: items 1-4 establish trustworthy image delivery; items 5-9 characterize the camera using those images. Section 24.10 contains the existing offline test evidence. All demo performance and characterization numbers still require actual lab data.

## 26. Git publication and lab-computer setup, November 28, 2026

You requested that all project work be pushed under a finalproject folder so it can be used in the lab. The destination is the existing https://github.com/shl1411/ECE437 repository, on main, with the project under finalproject/. A fresh checkout was based on remote commit 641e046, which contains newer lab material than the old copied repositories. The publication only adds finalproject/; existing lab folders are preserved. The Git commit and push result are reported in the conversation, and can be checked with `git log -1 -- finalproject` from the repository root.

### 26.1 What travels with the project

The package includes working RTL, Python, simulations, tests, constraints, build scripts, the complete learning notes, the demo walkthrough, the lab checklist, original assignment PDFs/slides and lab reference sources. Required FrontPanel Vivado IP and camera/AXI simulation models stay at their existing ExternalFiles paths, so build.py does not rely on a sibling lab checkout or machine-specific source location.

Selected original verification logs/results and synthetic fixtures are preserved under evidence/. For those records, replace the historical build/ prefix with evidence/ when browsing the Git copy. evidence/README.md lists the retained runs, including the stale-frame failure reproduction and the blocked actual-board build. Failed runs are labeled as such; synthetic numbers are not hardware results. Large simulator caches, old bitstreams, nested Git clones, Python installs and native FrontPanel SDK binaries are excluded. The native SDK must match the lab computer's operating system, architecture and Python version.

SOURCE_MANIFEST.json lists the SHA256 of every published project file except itself and excluded generated/environment files. .gitattributes preserves source bytes across Git checkouts so hashes remain meaningful. A staging audit checked the exact Git blob contents against the files on disk, and an inventory audit checked that no intended file was silently dropped by ignore rules. The package was scanned for private-key and common access-token patterns without finding any. No global Git settings or existing lab sources were changed.

### 26.2 Setup changes and why they were needed

README.md is the new entry point for a lab computer. It explains cloning/pulling, creating an isolated Python environment, installing requirements, installing the matching vendor SDK, checking Vivado device support, building both modes and proceeding to measurements. PART1_SATURDAY.md now prefers the local .venv Python or FINAL_PROJECT_PYTHON before falling back to the original development machine's interpreter path. Direct interpreter commands avoid relying on PowerShell script activation. The filename remains PART1_SATURDAY.md, but its procedure applies to the requested next lab session regardless of the weekday.

The source-copy step encountered Windows' legacy long-path limit in deeply nested vendor directories. The publication copy used extended-length Windows paths, and the clone uses Git long-path support. The README recommends a short lab checkout location. This is a packaging/path-handling adjustment; no camera RTL, timing constraint or analysis formula was changed for publication.

### 26.3 Verification of the independent lab copy

A new Python 3.12 virtual environment was created inside the publication checkout, without copying .pythondeps from the development workspace. Installing python/requirements.txt succeeded. Running verify.py using that environment passed all 12 host tests, synthetic analysis and CLI help. The retained result is evidence/verification/20261129T030558_954297Z_3bade3/result.json; its UTC timestamp is November 29, while the local session date is November 28. The environment includes NumPy 2.5.5 and Matplotlib 3.11.2. This confirms that the packaged Python tools run from their own checkout with their declared dependencies.

The original RTL simulation evidence remains applicable because the functional source was copied unchanged. Those long-running suites were not redundantly rerun just for moving the files. The new Python verification remains hardware_evidence=false. Artix-7 device installation, actual board builds/timing, platform-specific FrontPanel access and measured camera acceptance/characterization are still required in the lab. Publishing source code does not remove those outstanding requirements.

## 27. LVDS lab timing failure and targeted repair, December 3, 2026

### 27.1 What the lab result does and does not say

You reported a successful parallel build and all eight passing simulations on the lab computer. The LVDS implementation reached routing but had setup slack -4.807 ns in digital deskew and hold slack -2.347 ns on Out2 -> ISERDESE2/DDLY. The build correctly withheld its LVDS bitstream. These figures are from your pasted lab transcript; the full routed reports are not present in this working directory. They are implementation results, not measured sensor throughput or eye margins.

The 80 MHz deskew clock gives about 12.5 ns between register edges. The reported data path needed 17.275 ns, including 6.533 ns logic and 10.742 ns routing, with 19 CARRY4s along that path. The very small -0.028 ns clock skew does not explain the large failure. A separate two-element input path can fail hold because timing compares data arrival with the delayed sampling clock, not because that path has too many logic levels.

### 27.2 Follow the repaired data path

`CMV300_Lvds.v:75` instantiates each input lane. The returned 240 MHz clock feeds BUFIO for DDR sampling and BUFR divide-by-three for the 80 MHz receiver clock. Each of five lanes supplies a six-bit chunk per receiver clock. `CMV300_WordAlign` combines two chunks, finds a modulo-12 bit offset and produces 12-bit words normally every other receiver cycle. Its offset registers feed `CMV300_LvdsDeskew`; the deskew output feeds capture with four pixel words plus the control word. The capture/FIFO/DMA contract has not changed.

Before this edit, `CMV300_LvdsDeskew.v:9` declared differences, classes and the minimum as 32-bit integers. The revised `g_class` generate block computes four-bit unsigned lane offset minus control offset using **five signed bits**, after extending each operand with a zero. This order matters: casting four bits directly to signed would make offset 11 mean -5. The result range -15..15 fits in five signed bits, whose representable range is -16..15.

Two flags encode a lane's three possible classifications: difference < -6, difference > +6, or neither. Exactly +/-6 remains class zero. Instead of a chain of wide minimum comparisons, a reduction OR detects whether any class is -1. The old minimum started at zero, so it could never become +1. Direct multiplexing replaces the final wide subtraction. The truth table is in [LVDS_DEBUG_NOTES.md](LVDS_DEBUG_NOTES.md).

Concrete examples: with control offset 1 and a lane offset 11, difference +10 means class +1. If no negative class exists, use that lane's previous accepted word and the control lane's current word. With control 11 and lane 1, difference -10 means class -1: use that lane's current word and delay the control lane by one accepted word. The aim is that all five output words describe one sensor interval, not simply that each lane independently matches training.

### 27.3 Latency, state and edge cases

No new stage, clock, interface or enable was introduced. All history/output registers remain on the same receiver clock. `prev1` and `prev2` advance only with all locks and all valids high. The three accepted-group warm-up remains intact; the fourth accepted group asserts out_valid. An invalid gap deasserts out_valid but holds history/output data. Reset or any missing lock clears history, output and warm-up. Reacquisition must refill history. Sustained throughput remains one output group per accepted input group after warm-up, normally 40 million groups/s at the 40 MHz camera target. That is a design rate, **not measured delivered frame rate**.

There cannot be both a -1 and +1 lane class with all offsets in 0..11: doing so requires an offset spread of at least 14. The old second-history case remains implemented for full four-bit input compatibility and is explicitly tested using values 12..15. Passing such tests does not extend the physical inter-lane skew assumption beyond strictly less than six bits.

### 27.4 What changed and why

| File | Change and purpose |
|---|---|
| `hdl/CMV300_LvdsDeskew.v` | Sized signed differences, class flags, reduction and direct data selection remove wide combinational arithmetic without changing latency. |
| `sim/tb_lvds_deskew.sv` | Existing lane integration test retained; independent integer oracle checks every four-bit offset vector, boundaries, gaps, reset and each lane's lock loss/recovery. |
| `vivado/build.tcl` | Detailed unconstrained-path summary; LVDS-specific reports; both slacks printed before refusal; non-finite slack rejected; severe DRC gate retained. |
| `vivado/report_lvds_timing.tcl` | Separate setup/hold input paths for five lanes plus clocks/interactions/exceptions. No constraint or physical behavior changes. |
| `vivado/inspect_lvds_run.tcl` | Read an already-routed lab project and write diagnostics without rebuilding or exporting a bitstream. |
| `build.py` | Require and hash the new report helper as a build input. |
| `tests/test_timing_guard.tcl` | Exercise actual export-guard code in an isolated Tcl interpreter with controlled slack/DRC values and a write stub. |
| `LVDS_DEBUG_NOTES.md`, this guide | Diagnosis, exact lab commands, evidence, limits and remaining work. |

The parallel camera path, DDR3 ring, packer, metadata, sequence counters and host endpoints were not modified. No XDC arrival values, PHY tap initialization or phase shifts were guessed. The distinction is intentional: the setup logic has an implemented repair; the hold issue still needs a defensible physical/timing model.

### 27.5 Verification and interpretation

The expanded deskew test passes for both the old saved source and the revised source: **5,232 lane comparisons; 1,049,102 arithmetic/state checks; 1,048,576 offset vectors**. Every one of the 12^5 valid modulo-12 combinations is included. Data is checked on invalid cycles too, so output hold/reset behavior is verified. Directed sequences cover all 32 valid masks and loss of each lock at each warm-up position and after warm-up. This establishes exhaustive offset-domain behavior plus tested state transitions; it is not a formal proof of all possible temporal sequences or metastability behavior.

The structural synthesis experiment used the installed **Spartan-7 xc7s50csga324-1**, expressly not the XEM7310 target. CARRY4 primitives fell from **53 to 0**, LUT primitives from **347 to 87**, combining-adjusted Slice LUTs from **299 to 76**, and flip-flops from **183 to 171**. No latches were inferred. Synthesis eliminated additional unneeded state/logic after simplification; there is no RTL pipeline latency change. This corroborates the arithmetic diagnosis but is not routed timing or a promise of Artix-7 closure.

All **11 export-guard scenarios pass**, including negative setup, negative hold, both negative, missing max/min paths, Inf, NaN, unknown slack, severe DRC, zero slack and positive slack. The test first exposed an existing weakness: Tcl accepts Inf as a double. The finite-slack check now rejects it. Guard tests use stubs, so they prove export/refusal decisions, not physical timing or actual DRC cleanliness.

All **12 Python host tests**, synthetic analysis and CLI help pass. The full **eight-suite RTL regression passes**: align, capture, deskew, metadata, sequence, packer, parallel and LVDS. The LVDS test checks two full 648 x 488 frames at the 40 MHz camera setting, metadata, and stopped-clock fault persistence; the parallel integration test has zero failures. These are RTL/vendor functional-model simulations without routed SDF delays, not physical timing or delivered-fps measurements. Exact counts and all eight result links are in [LVDS_DEBUG_NOTES.md](LVDS_DEBUG_NOTES.md); the [handoff summary](build/lvds_timing_fix_20261203/verification_summary.json) records their paths.

Evidence locations:

- [Revised focused deskew](build/sim/deskew/20261203T171905_139899Z_8c67e3/result.json)
- [Original RTL with expanded bench](build/lvds_timing_fix_20261203/original_regression/result.json)
- [Before synthesis](build/lvds_timing_fix_20261203/deskew_before_utilization.rpt) and [after synthesis](build/lvds_timing_fix_20261203/deskew_after_utilization.rpt)
- [Export guard tests](build/lvds_timing_fix_20261203/timing_guard_fixed_console.log)
- [Offline Python verification](build/verification/20261203T172516_333325Z_cfa46c/result.json)
- [Blocked actual-board preflight](build/preflight/20261203T171645_554282Z_692bce/result.json)

### 27.6 Remaining input timing and hardware work

The input hold failure remains unresolved. The existing +/-0.600 ns delays are assumptions, not new measurements. The manufacturer's timing diagram describes lane-dependent typical skew and receiver training, not a guaranteed uniform worst-case envelope. AMD documents that IDELAY_VALUE is ignored in VAR_LOAD; LD/CNTVALUEIN controls the live delay. A different numeric parameter alone is not a repair. The exact routed Vivado 2022.2 timing model for operating tap settings, external min/max timing, DDR edge association, clock/data insertion, and setup/hold margin must be checked before changing XDC or PHY. Specifications and the reasoning are linked in LVDS_DEBUG_NOTES.md.

This machine's target preflight fails because `xc7a75tfgg484-1` is not installed. Therefore neither new target-board mode has been routed here; no target timing/DRC/CDC/unconstrained-path signoff or bitstream is claimed. Use the lab inspector on the existing failed project first to save implementation time, then build the corrected sources. All important unconstrained paths and clock exceptions still require review. A passing worst-slack check cannot validate a missing external constraint.

Hardware acceptance still requires five-lane eye scans with tap/error counts and margins tied to board/bitstream/frequency; simultaneous centered operation and changing-data lane correspondence; 648 x 488 at >=350 delivered fps for 30 seconds with drop counts; parallel/LVDS correlation; and all exposure/noise/photon-transfer/dynamic-range/QE measurements in section 25. Neither structural synthesis nor synthetic analysis substitutes for any of those measurements.

### 27.7 Questions to practice before presenting

- Why can a small-looking Verilog integer expression create a long hardware path? Which report evidence supported this diagnosis?
- Why is five bits enough for the difference, and why must the unsigned offset be extended before the signed cast?
- Why can the running minimum be replaced by an OR, and how does that determine which historical word to select?
- Why do valid gaps hold history, and why does lock recovery require warm-up?
- Why can digital setup improve while serial-input hold still fails?
- Why does a 240 MHz DDR clock mean a 2.083 ns bit interval, and why is a nominal quarter-cycle phase shift not automatically correct after clock insertion?
- What does a zero-error eye scan demonstrate, and what does it leave unproven about PVT, word correspondence and delivery rate?
- What did the isolated Spartan-7 synthesis experiment prove, and why is it not board timing closure?
- Why must Inf slack be refused even though Tcl identifies it as a number?

### 27.8 Tonight and the next session

Your stated schedule is Part 1 lab testing tonight, followed immediately by Part 2 work, with this Codex access ending tomorrow night. Keep this guide and LVDS_DEBUG_NOTES.md with the project so the remaining blocker is explicit. Do not spend the next lab session rerunning unchanged characterization scripts before obtaining the missing clock/input timing reports. Part 2 work and its hardware results have not been implemented or claimed by this timing repair.

The next code walkthrough should start at `hdl/I2C_Transmit.v`, which is still a stub, and its existing instance in `SensorBoard_Top.v:287`. Its documented contract supports 1..4 received bytes and open-drain SCL/SDA, so six-byte accelerometer/magnetometer bursts require an explicitly designed extension or transaction strategy. Reuse the completed I2C lab source in ExternalFiles as a reference; do not wait for new starter files. Then define the six-sensor scheduler and timestamped telemetry transport. Check actual endpoint assignments: old top-level comments mentioning a sensor sequencer are not proof it exists, and Part 1 already uses 0xA2 for frame metadata. Preserve that working contract when designing Part 2 transport. Review motor/tracking requirements against Part 2 after establishing the sensor interface; do not claim any of these blocks implemented from comments alone.

Reference audit while the final LVDS simulation ran: `ExternalFiles/SensorBoard_I2C/SensorBoard_I2C/hdl/I2C_Transmit.v` implements only the address/ACK transaction, as its header explicitly states. The fuller `ExternalFiles/Lab9_SensorBoard_CMV300/SensorBoard_CMV300/hdl/I2C_Transmit_Finished.v` contains the older temperature transaction state machine, but it is a standalone top with its own ClockGenerator and FrontPanel host. Its SCL is driven directly (`assign I2C_SCL_0 = SCL`), while SDA is open-drain. Use its transaction sequence as a reference; it cannot be dropped into the current master interface unchanged. The next block must keep the existing top-level pin ownership, use the real sampled bus levels, and implement both SCL and SDA as open-drain commands through the current pads.

## 28. Follow-up LVDS calibration audit - December 3, 2026

### 28.1 What was actually fixed

After the first timing repair, you asked for a broader LVDS bug audit before tonight's lab. The additional implementation is in `python/part1_camera.py`, `part1.py`, `tests/test_lvds_calibration.py`, `vivado/sweep_lvds_timing.tcl`, and the optional mode of `vivado/inspect_lvds_run.tcl`. This guide and LVDS_DEBUG_NOTES.md were updated. The deskew repair from section 27 remains unchanged, and no new production HDL or XDC changes were made in this follow-up.

The original host scan required one tap that locked every lane before it would scan any lane. That is unnecessarily restrictive when each lane has its own IDELAY. For example, five usable windows at taps 1..7, 7..13, 13..19, 19..25 and 25..31 have no common count. The new code bootstraps one lane at a time, requiring its lock plus the common clock and delay-ready signals. It retrains all aligners, so the final combined settings always undergo a fresh all-lane alignment and error check. The windows in this example are test fixtures, not observed camera eyes.

The old loader also iterated `enumerate(cal["lanes"])`: file order determined which lane got each count. An empty list could reach alignment without loading anything. The complete profile is now validated before hardware writes: hardware/pass flags, matching board serial, frequency, bitstream hash and LVDS mode, exactly five unique lane IDs, integer tap/window bounds, and sufficient span. Loading uses lane IDs, so reordered JSON works correctly. Invalid or partial profiles fail before the first tap load. An old complete compatible profile can still load, but must pass a fresh live check.

### 28.2 Follow the host-to-FPGA signal flow

Start at `python/part1_camera.py:58` (`tap`) and `:65` (`diagnostics`). WireIn 0x07 holds the selected lane in bits 7:5, tap count in bits 4:0, reverse in bit 8, freeze in bit 9 and the data training word in bits 27:16. TriggerIn 0x41 bit 9 requests a load; bit 10 requests realignment; bit 11 requests a counter snapshot. The existing request/acknowledge crossing in `hdl/CMV300_Lvds.v` transfers commands from the FrontPanel clock to the 80 MHz receiver domain. No endpoint was added or reassigned.

An IDELAY load changes the sampling delay before ISERDES. At the 40 MHz camera setting, the forwarded clock is 240 MHz, sampling both edges gives 480 Mbit/s, and each 80 MHz receiver cycle supplies six bits per lane. Two chunks become one 12-bit word. Training counters therefore count checked words, not bits, and normally advance at about 40 million words/s when locked and idle. A scan's dwell is seconds. The minimum 1,000 checked words catches ineffective/stalled measurements; it is not a claimed bit-error-rate bound.

WireOut 0x29 is the snapshotted checked-word count; 0x2A is the corresponding error count. WireOut 0x2F exposes actual delay count, alignment offset and status. The host waits for each snapshot handshake before reading. Relevant bits are lock[4:0], IDELAY ready[5], clock live[6], offset[19:16], tap[24:20], active[28], freeze[29], busy/reset[30]. These definitions are unchanged. The tap readback is the hardware count, not simply the most recently requested value.

### 28.3 Why a passing sample needs more than zero errors

Read `_training_sample` at `python/part1_camera.py:245`. Both before/after snapshots must report the requested tap, a stable offset in 0..11, required locks, a live clock, delay ready, freeze asserted, no command/reset busy, and no active acquisition. Counters must be monotonic and unsaturated, with errors no greater than checked words. A pass additionally requires at least 1,000 new checked words and zero new errors.

Suppose a failed delay load leaves the hardware at tap 10 for all 32 requested values. The old code could label all 32 requests good and claim a huge eye. The new scan marks mismatched readbacks invalid. The plot in `part1.py:93` shows invalid samples as gaps, instead of plotting a misleading zero error fraction. Eye JSON keeps both raw snapshots plus validity/pass, so the reviewer can distinguish a real error from a broken measurement.

The alignment stays frozen while sweeping one lane so the aligner cannot silently move its word offset to chase a different bit interval. The widest contiguous nonwrapping run is selected; span is `last-first` tap intervals, not the number of passing samples. Nominal 200 MHz-reference resolution is 78.125 ps/tap. A 4-tap span means five passing sample locations and 312.5 ps between the first and last. A window touching 0 or 31 is scan-limited and does not locate that physical eye edge.

The final verification at `:261` releases freeze, retrains with all five centers loaded, freezes again, takes five before snapshots, waits one dwell, and takes five after snapshots. Every sample requires all five lock bits. This is an overlapping observation interval across the five lanes, not a claim that USB reads occur simultaneously. Its `final_verification` record is included in eye.json. Loading an existing profile repeats the check; its result is also available as `cam.calibration_verification`. A lane without a bootstrap/window is recorded as failed, and other lanes are still examined. Transport exceptions abort. `finally` releases freeze on success, failure or exception.

The CLI's existing requirement to provide calibration before LVDS capture remains. Low-level API callers must likewise calibrate before acquisition. This does not change the frame data, DDR3 ring, padding, metadata, sequence counter or 0xA1/0xA2 image/metadata contracts. No throughput claim follows from these host checks.

### 28.4 Verification, evidence and its limits

The reproduction against saved original code is `build/lvds_audit_20261203/calibration_reproduced.log`: eight new tests expose 13 assertion failures and one error. The earlier calibration_before.log includes sandbox temporary-file errors and is not the clean bug reproduction. The revised tests mock file reading so filesystem permissions cannot be mistaken for a calibration defect.

After repair, **24 Python tests pass**: twelve existing tests plus twelve calibration tests. The additional cases exercise disjoint per-lane windows, ignored loads, errors that appear only after final combined realignment, empty/partial/duplicate/bad/reordered profiles, invalid centers and identities, fresh validation of saved profiles, freeze release on USB exceptions, invalid clock/lock/readiness/offset/tap/counter samples, failed bootstrap with continued five-lane coverage, invalid parameters before writes, and bootstrap-mask versus all-lane alignment. Existing packed-image ordering, parallel decoding, metadata/sequence and analysis tests still pass. Synthetic analysis and CLI help also pass.

Actual evidence: [verification result](build/verification/20261203T182405_536101Z_2d3798/result.json), [host log](build/verification/20261203T182405_536101Z_2d3798/host_tests.log). All mock results are synthetic; mock scans set hardware_evidence false. Schema-loader fixtures name a mock device and are never saved as sensor measurements. These tests establish software behavior under the injected cases, not USB electrical behavior, physical eyes or error-free image transport.

The eight RTL suites from section 27 are still the applicable passing results. Production RTL has not changed since that run. The latest packaging script checks their source hashes against the current sources instead of spending another full simulation run on host-only edits. All HDL, vendor-model and testbench hashes match. The first four suites recorded build.py before its target-preflight required-file list gained the report helper; reversing that one list edit reproduces the exact original SHA256, confirming that no simulation code changed. This exception is explicit in the handoff summary. Target-board implementation and measured acceptance remain unexecuted here.

### 28.5 What the IDELAY timing experiment established

The installed Vivado 2022.2 routed a one-lane fixture on its available **Spartan-7 xc7s50csga324-1**, using the project's actual lane module, IBUFDS/BUFIO/BUFR, IDELAYCTRL and the existing provisional input delays. This is expressly not an XEM7310 build. In the same routed fixture, modeling IDELAY_VALUE 0, 16 and 31 produced input setup/hold slacks of (+1.809, -2.345), (+0.409, -1.250), and (-0.903, -0.224) ns respectively. All three fail at least one check. Full logs/reports are in `build/lvds_audit_20261203/` and linked from LVDS_DEBUG_NOTES.md.

The evidence answers an important modeling question: this Vivado version changes STA delays when IDELAY_VALUE changes, even in VAR_LOAD. But AMD UG471 and the installed simulation primitive both say VAR_LOAD initializes its count to zero and changes it through LD/CNTVALUEIN. Therefore changing the attribute alone can change the report without establishing the intended live delay. The experiment did not modify the production lane attribute or any input constraint.

The hold example is worst at a slow corner with 3.173 ns destination clock latency; the setup example is worst at a fast corner with 1.100 ns latency. Adding modeled data delay improves hold while consuming setup margin. Neither number is a measurement or a margin applicable to the Artix-7 board. The source timing envelope, relative clock/data insertion, actual loaded taps and operating PVT range all matter. A calibrated operating point must be represented consistently; the runtime eye scan is not an automatic all-taps static proof.

`vivado/sweep_lvds_timing.tcl` supplies an optional diagnostic for the actual failed routed lab project. It finds the IDELAY connected to each timed input endpoint, tries all 32 modeled counts, emits both setup/hold slacks and detailed DDR edge reports, and restores the original attributes even if a report fails. `inspect_lvds_run.tcl ... --tap-sweep` invokes it only on request. It writes reports, never a project/checkpoint/bitstream, and does not change production timing exceptions or external delays. This experiment helps choose the next justified PHY/model investigation; a passing table row alone is not hardware signoff.

The complete diagnostic sweep and restoration checks also **PASS** on that fixture: [test log](build/lvds_audit_20261203/check_sweep_console.log) and [32-count table](build/lvds_audit_20261203/full_tap_model_experiment/tap_model_sweep.csv). No modeled count passes both setup and hold in this fixture under the provisional envelope. The forced-error test starts from modeled count 7, changes it to 0, injects a reporting error and verifies restoration to 7. This verifies script cleanup, not Artix-7 timing or live delay loading.

### 28.6 Next lab evidence and presentation questions

The next required evidence is the actual failed project's Out2 setup AND hold full-clock reports, all five input reports, clock relationships, check_timing/unconstrained paths, DRC/CDC, and optionally the tap-model table. Then re-route the revised deskew RTL on the correct target. No physical closure or new LVDS bitstream is claimed in this record. Keep the 40 MHz, 648 x 488, >=350 delivered fps over 30 seconds and full characterization requirements unchanged.

Once legitimate target timing/DRC permit a bitstream, collect a fresh five-lane eye at 40 MHz, check all centers together, test changing-data lane correspondence and parallel-image correlation, then obtain the benchmark, exposure, noise, photon-transfer, dynamic-range and QE evidence. Record actual board/environment conditions and repeat calibration when those change. Part 2 code preparation does not require these measurements first; concurrent camera/sensor throughput validation later does.

Questions to practice:

- Why can five good individual eyes have no common tap?
- Why can a zero error delta be meaningless when no words were checked or the requested tap never loaded?
- Why freeze word alignment during the tap sweep, then retrain once at the selected centers?
- Why check all five centers together after independent scans?
- What is the difference between an input-delay XDC value, an IDELAY modeled attribute and the runtime CNTVALUEIN count?
- Why does static hold improve while static setup worsens as modeled data delay grows?
- Which results in this record are software tests, which are an isolated timing experiment, and which still require actual board measurements?

## 29. Publish the LVDS fixes to the existing Git folder - December 3, 2026

You explicitly requested pushing these fixes over the original project folder so the lab computer can obtain them. The existing destination is `https://github.com/shl1411/ECE437`, branch `main`, folder `finalproject/` (no underscore). The publication checkout was clean and matched fetched remote commit `df82d0c` before copying. This update replaces the corresponding project sources through a normal commit; it does not replace repository history or change the other lab folders.

The update carries the deskew RTL/test repair, timing/export diagnostics, host calibration fixes, new regression tests and explanations from sections 27-28. README.md now points directly to LVDS_DEBUG_NOTES.md and explicitly identifies the unresolved serial-input hold failure. The build still refuses export on negative/non-finite timing or severe DRC. There is no new endpoint, clock, FIFO/DMA contract or camera setting change for publication.

The copy process retains original test logs/results and the diagnostic experiment under `evidence/`. Historical links beginning `build/` in these notes and LVDS_DEBUG_NOTES.md map to `evidence/` in Git. `evidence/README.md` identifies passing tests, failure reproductions and blocked runs. The exact prior source hashes remain in those records. `SOURCE_MANIFEST.json` inventories the current published files. Native SDKs, Python environments, generated build caches, checkpoint files and bitstreams remain excluded.

Publication verification: **PASS**, all 24 host tests, synthetic analysis and CLI help in the publication checkout's own virtual environment. The retained result is [independent checkout verification](evidence/verification/20261203T184144_119041Z_d7415f/result.json) (development location: `build/publish/ECE437/finalproject/build/verification/20261203T184144_119041Z_d7415f/result.json`). The staged-file audit also passes: only finalproject changes, no deletions, exact agreement between the manifest, disk bytes and Git index, and no detected private-key/common GitHub-token patterns in the changed files. Windows extended paths are used to audit the nested vendor IP without changing its bytes. The working-tree RTL/host tests remain recorded in sections 27-28; no hardware result is inferred from publication. The actual commit/push result can be checked using `git log -1 -- finalproject` from the repository root and the conversation handoff.

In the lab, preserve any uncommitted local edits and the failed routed project, update a clean checkout using `git pull --ff-only`, and work inside `finalproject/`. A separate directory copied without Git metadata will not update through Git; use a fresh clone in a short Windows path in that case, and keep the old project for timing inspection. Run `verify.py`, `build.py --check`, then the LVDS build/report commands in LVDS_DEBUG_NOTES.md. Keep the working FRONTPANEL_IP_REPO environment value. The existing failed routed project's `.xpr` can be inspected before paying for another route.

This source publication makes the repairs available for lab testing. It does not establish Artix-7 timing closure, generate a validated LVDS bitstream, measure an eye or establish >=350 delivered fps. Those remain the next required lab results. Presentation question: why is a pushed and tested source revision still different from a timing-clean implemented design and a measured hardware demonstration?

## 30. Physical receiver repair investigation - December 3, 2026

You asked to continue the actual input-timing repair and push a lab-test revision for tomorrow. The earlier commit d86a15c remains a partial repair: it corrects deskew arithmetic and host calibration, but did not change the physical clock/data path. This section records the next implementation work; it must not be read as a measured hardware result.

### 30.1 Clocking experiment and design boundary

The original receiver uses IBUFDS -> BUFIO for the 240 MHz serial clock and IBUFDS -> BUFR/3 for the 80 MHz divided clock (`hdl/CMV300_Lvds.v:24`). Its data path is IBUFDS -> IDELAYE2 -> ISERDESE2. The supplied lab report compares modeled data arrival at 3.164 ns with clock arrival at 5.311 ns on the same falling-edge hold check. The prior isolated tap sweep established that increasing data delay alone does not meet both timing directions under the existing provisional external envelope.

The new feasibility fixtures are in `build/lvds_phy_repair_20261203/`. They use the real lane module and an MMCM generating the serial and divided clocks through matching BUFGs, with a BUFG feedback path. UG471's NETWORKING clocking rules allow both clocks from one MMCM when their buffers match and their edges are nominally aligned. The clock generation retains the 3:1 frequency ratio. With multiplier 4, VCO frequency is 960 MHz at the 40 MHz camera setting and 600 MHz at 25 MHz. A serial phase P and divided phase P/3 give the same time shift, because the divided period is three times longer. These are configuration calculations, not sensor measurements.

The first direct-input MMCM fixture routes successfully on the installed Spartan-7, but fails input setup at all 32 tested phase settings. At phase zero its input setup/hold are -2.524/+0.641 ns. The full setup report shows -1.966 ns destination clock insertion at the slow corner; this topology's compensation advances the clock too far for the assumed data window. It is therefore not adopted as a production fix. Additional fixtures insert a BUFH or a bypass BUFR ahead of the MMCM to investigate the tool-selected compensation and relative insertion. Their results, plus three regional-output variants, are recorded below. None qualified as a production fix.

No external timing numbers, false paths, multicycle exceptions or camera frequencies were changed for these experiments. The +/-0.600 ns envelope remains provisional. The fixtures use xc7s50csga324-1 only because target Artix-7 support is absent locally; none of their results is XEM7310 timing signoff. The required next validation is a routed target design plus real five-lane calibration, image correspondence and delivered-throughput/characterization evidence.

References: [AMD UG471, NETWORKING clocking](https://docs.amd.com/api/khub/documents/IbGcnPFe6eF19RHma_Y~IA/content), [AMD UG472, clock compensation and reset](https://docs.amd.com/api/khub/documents/1kFbRqzm2fhwGy~cLQG2yA/content), [CMV300 v2.11 section 4.1.5](https://look.ams-osram.com/m/3bd4ae911e4f47b4/original/CMV300-DS000739.pdf). The sensor document describes typical skew and training; it does not supply a guaranteed replacement min/max envelope. MMCM lock loss must invalidate reception, and a reset is required after lock loss before reacquisition.

### 30.2 Completed physical clocking experiments

All six one-lane fixtures completed routing and 32 static phase evaluations on the installed Spartan-7. Each evaluation queried worst input setup and hold independently, including DDR edges. The table selects the sampled phase maximizing the smaller slack. Units are degrees for serial phase and ns for slack. The modeled data delay count stayed zero; external min/max stayed -0.600/+0.600 ns on both edges.

| Fixture | Clock/feedback arrangement | Selected phase | Setup | Hold | Both nonnegative / 32 |
|---|---|---:|---:|---:|---:|
| direct | Direct input; BUFG outputs and BUFG feedback | 0 | -2.524 | +0.641 | 0 |
| bufh | BUFH input; BUFG outputs and feedback | 11.25 | -0.183 | -0.786 | 0 |
| bufr | Bypass BUFR input; BUFG outputs and feedback | 33.75 | -0.203 | -0.294 | 0 |
| regional | Direct input; BUFIO and BUFR/3 outputs; BUFG feedback | 0 | -3.155 | +1.080 | 0 |
| regional_fb | BUFIO and BUFR/3 outputs; unshifted same-frequency CLKOUT1 through bypass BUFR feedback | 0 | -2.107 | +0.603 | 0 |
| internal | BUFIO and BUFR/3 outputs; direct CLKFBOUT-to-CLKFBIN feedback | 11.25 | +0.391 | -2.347 | 0 |

[Machine-readable comparison](build/lvds_phy_repair_20261203/summary.json) records the results and CSV hashes. Exact Verilog/Tcl fixtures, tool logs, all phase CSVs and detailed reports are in that directory. Git retains source, logs, CSVs, DRC and phase-zero/selected-phase clock-expanded reports under `evidence/lvds_phy_repair_20261203/`. Generated checkpoints and repetitive reports stay local. `summarize_probes.py` verifies 32 finite numeric rows per fixture and computes the comparison.

These are post-route timing-model sensitivity experiments: phase attributes were changed on a routed in-memory fixture before update_timing. They are not 192 separately implemented board configurations, measurements, or a proof that every possible MMCM circuit fails. The regional-feedback circuit is an investigated topology, not a production recommendation. None was integrated into `hdl/CMV300_Lvds.v`.

The fixture DRC reports retain UCIO-1 for unassigned package pins and CFGBVS-1 for unspecified board configuration voltage. No checks were disabled. Unrelated control/output timing is not a fully constrained board design. The scripts never invoke write_bitstream. Their only purpose is comparative input-path modeling, not target DRC, CDC or timing signoff.

### 30.3 Published lab revision and remaining decision

Production HDL, Python, XDC and the export guard remain the tested section 27-28 implementations. This follow-up changes documentation and retained experimental evidence only. It leaves the 40 MHz camera, 240/80 MHz receiver clocks, data/valid/reset behavior, FrontPanel map, DDR3/FIFO/metadata contracts and parallel implementation unchanged. The previous eight passing RTL suites, 24 host tests and 11 guard cases remain applicable; source hashes are rechecked during publication. A passing functional simulation is not a physical timing margin.

README.md and LVDS_DEBUG_NOTES.md now identify this as a **lab-debug source revision**, with unresolved input hold. The latter consistently uses the Git checkout and removes the stale statement that no push occurred. Commit d86a15c already published the code repairs; this follow-up preserves the unsuccessful clocking investigation. Source publication is not a finished Part 1 hardware release.

The quickest useful lab step is report-only inspection of the existing failed routed XPR, including the optional tap sweep, before another implementation run. Collect both setup and hold from all five inputs with full clock paths, clock relationships, exceptions, unconstrained paths, DRC and CDC. Re-route the deskew repair on xc7a75tfgg484-1 to determine its actual setup result. Actual pin/clock insertion and qualified camera/board launch bounds must justify the subsequent PHY/XDC change. Typical sensor skew and a guessed phase/tap are not guaranteed replacement min/max values.

No new target bitstream was generated. The serial-input hold failure remains unresolved. Once legitimate target timing/DRC permit an LVDS bitstream, the five-lane eye, simultaneous-center check, changing-data lane correspondence, parallel correlation, 30-second >=350 delivered-fps test with drops, exposure/noise/photon-transfer characterization, dynamic range and QE still require hardware.

Presentation questions: Why evaluate setup and hold together? How can clock buffer/feedback topology move the sampling point without changing frequency? Why is post-route phase sensitivity on another part not a verified receiver? Which evidence applies to the actual XEM7310, and which is only an isolated model experiment?

## 31. Part 2 sensor foundation - December 4, 2026

Work is isolated on branch `part2/sensor-foundation`, based on the Part 1 lab-debug revision ccb747f. The original main branch and working Part 1 sources are unchanged. Part 1 LVDS input hold remains unresolved. This milestone starts the I2C transport; it does not implement or validate all of Part 2.

### 31.1 Interface and design before integration

The old `hdl/I2C_Transmit.v` was a stub: both lines released, no busy/done, and zero received data. The top also connected its 32-bit result to a 64-bit wire and exposed only the zero-extended upper half. `hdl/I2C_Master.v` now implements single-controller register transactions in the 100.8 MHz okClk domain. It captures address, subaddress, write byte, read length and direction at start; produces START, address-write, subaddress, write-data or repeated-START/address-read, receive bytes, final NACK and STOP; and retains done/results until the next accepted request/reset. Six-byte motion reads fit its eight-byte maximum. Incoming bytes occupy the high end of the 64-bit result, first byte [63:56]; unused bytes remain zero. Zero length becomes one and counts above eight clamp to eight.

`hdl/I2C_Transmit.v` is now a compatibility adapter. Its original 32-bit ports and 1..4 count behavior remain; it takes the core result's high 32 bits. `SensorBoard_Top.v` now uses a 32-bit i2c_rx_data wire and exposes it directly at WireOut 0x21. The camera endpoints, DDR3 ring, pixel packing and frame metadata contracts do not change. The future scheduler will instantiate one full-width core per bus; that integration and its new telemetry endpoint are not implemented in this milestone.

Only pull-low/release commands leave the core. Existing top-level registered pads remain the sole owners of the bidirectional lines. Two-stage synchronizers sample actual SCL/SDA. Four quarter-period phases transmit/sample a bit; SCL high intervals begin from the observed pin level, so stretching extends them. Default TICK_DIVIDE=252 means 2.5 us per quarter at 100.8 MHz; protocol/setup and synchronization overhead make actual SCL slightly below nominal 100 kHz. START hold, repeated-START setup, STOP setup and bus-free waits use two quarters. Future fast-mode instances need at least 66 clocks per quarter to provide >=1.3 us low time; electrical rise times remain a hardware check.

A NACK is recorded in the appropriate ACK_frames bit and leads to STOP. A 10 ms continuous wait for a released clock or free bus times out, releases both outputs, clears partial data and sets error_bit/done. A transmitted one observed as zero also releases the bus and reports failure. This is not a multi-controller arbitration/retry implementation or an automatic nine-pulse bus-clear circuit. Reset releases the lines; retry begins only after the bus-free check succeeds. Starts during busy cannot alter the captured transaction.

Protocol reference: [NXP UM10204 rev. 7](https://www.nxp.com/docs/en/user-guide/UM10204.pdf), sections 3.1 and 6.1. Lab register transaction sequence and baseline slave/testbench are reused from ExternalFiles/Lab9_SensorBoard_CMV300/SensorBoard_CMV300. The older I2C_Transmit_Finished.v is a standalone top with directly driven SCL, so it cannot be substituted for the open-drain core interface.

### 31.2 Verification status

The draft core and adapter passed the existing seven-transaction lab bench with zero failures: build/sim/i2c/20261204T072020_626445Z_9f6a28/result.json. That run covers basic one/two-byte reads, write/readback, absent-address NACK, zero-count handling and a second address. It does not cover six/eight-byte reads, stretching, timeouts or the top-level width correction. After that run, build.py removed an unimplemented fault-suite registration; tested HDL/model/bench bytes are unchanged. No target timing, sensor reading, scheduling rate, telemetry result or motor behavior is claimed. The existing seven-transaction lab bench is copied into sim/ as a compatibility regression. build.py adds the focused i2c suite; the proposed fault suite is not yet registered because its bench has not been implemented; the existing camera suites remain available. Results and source hashes will be recorded here when complete.

Remaining Part 2 milestones are two-bus scheduling at the required six rates; sensor configuration and freshness handling; a separately defined timestamped telemetry FIFO/endpoint with frame markers; host decoding/rate checks; motor PWM/watchdog and tracking/control measurements. Simulated timing/rates will not be represented as board measurements. Questions: why does the adapter keep four bytes while the shared core accepts eight, why must high time depend on observed SCL, and why does a NACK differ from a stuck bus?

### 31.3 User clarification and source provenance

You pointed out that your Lab 9/10 implementation worked. The local main-project I2C_Transmit.v and both sibling camera-lab copies are the same 71-line stub (SHA256 prefix 338028d9bc5d); the published lab_9/lab_10 copies also contain the stub. The saved Lab 9 FPGA_TESTING_HANDOFF.md line 17 and Lab 10 handoff line 165 explicitly distinguish unfinished I2C from working camera SPI. This does not contradict successful camera tests or establish that a different lab-computer I2C file was faulty.

The earlier SensorBoard_I2C master is a 219-line address/ACK-only exercise, not a full register reader. A complete 1..6-byte register transaction engine exists in the midterm_p1_i2c.v reference (also in the sibling ECE437_Midterm2_Demo_20261027/ECE437_Midterm2_Demo/fpga project). It is embedded in a different top with its own endpoints, FIFO and byte ordering, so adapting its engine requires preserving the final-project interfaces rather than replacing the entire top. The newly written core remains an unpublished draft on the Part 2 branch while that reuse choice is reviewed. No main-branch I2C file was overwritten and no Part 2 completion is claimed. Further replacement work is held at this code-discussion checkpoint, before scheduler/telemetry integration.

## 32. Reuse the completed midterm I2C engine - December 4, 2026

After the source clarification you authorized continued implementation. Section 31's compact engine was an initial draft, now superseded by the adapted midterm engine in hdl/I2C_Master.v. The exact source is retained in reference/midterm_i2c_20261027.v with its original path/SHA256 in reference/midterm_i2c_provenance.json. The reference is not compiled. States 1..188 retain the explicit four-state-per-bit transmit and receive sequences. States 194..197 retain the midterm's extended START/repeated-START/STOP setup/hold phases. Its old top-level USB endpoints, accelerometer stream logic and FIFO are removed from the reusable core.

The request captures address/register/write value/read count/direction while idle; done remains asserted until the next request/reset. ACK samples at states 37,73,113,185 map to the existing per-frame ACK bits. Counts are clamped to 1..8. The old first-byte-low 48-bit storage is explicitly adapted to first-byte-high 64-bit storage; the legacy I2C_Transmit adapter returns [63:32] to preserve the host contract. Two observed bus-free phases precede START and follow STOP. Stretch waiting restarts the phase timer and has a bounded raw-clock timeout; transmitted-one contention and illegal state release both lines and invalidate data. These adaptations require fresh regression; the section 31 passing result applies to the earlier draft only.

The original main/Part 1 revision remains unchanged. The current Part 2 implementation is in build/part2/finalproject on branch part2/sensor-foundation. Further scheduler, telemetry and hardware-validation status will be recorded as those blocks are implemented.

The adapted engine passes the original seven-transaction lab compatibility bench with zero failures (build/sim/i2c/20261204T072740_909941Z_3db005/result.json). sim/tb_i2c_faults.sv adds an independent pin-level target and protocol/timing scoreboard; it covers 0/1/2/4/6/8/oversized counts, byte ordering/padding, every transmitted-frame NACK, writes, finite stretching, stuck SCL/SDA, mid-transfer timeout, reset, contention, ignored busy starts and recovery. The new i2c_faults suite is now registered in build.py. It completed with **1,963 checks, zero failures**, recorded in build/sim/i2c_faults/20261204T073119_890633Z_5b1539/result.json. Its accelerated divider tests sequencing and relative phase widths, not physical bus rise time or electrical compliance. SHA256 verification on December 4 confirms all tested HDL/model/testbench files still match both successful runs. The compatibility run's build.py hash differs because the fault suite was subsequently added; the fault run matches the current build.py. The top-level result-wire correction is not exercised by these isolated benches. No new full camera regression, target synthesis/timing or hardware test is claimed for this Part 2 revision.

## 33. Part 2 acceptance checklist and board references - December 4, 2026

You supplied ExternalFiles/Sensor_Board_Layout.PNG and ExternalFiles/Sensor_Board_Schematic.pdf, then asked for a Part 2 checklist. Both references were visually inspected, including enlarged Pmod and XEM connector details, and copied unchanged into the isolated Part 2 project. The schematic is ECE 437 Sensor Board drawing 100134, revision A01, dated July 10, 2017. J1 carries PMOD_A1/A2/A3/A4/A7/A8/A9/A10 and J2 carries the corresponding PMOD_B nets. Pins 5 and 11 are ground; pins 6 and 12 are +3.3VDD. The drawing documents the board nets, not the actual DHB1 channel/cable connection on the user's rig. No motor pin assignment has been enabled from an assumed connection.

The schematic's I2C buses agree with the existing board arrangement: ADT7420, HTS221 and LPS35HW on bus 0; AD7156 and the LSM303's two functions on bus 1. It shows four 10 kohm pull-ups to +3.3VDD. Those component values are design evidence, not measured bus rise time or capacitance. Existing package-pin constraints remain unchanged. The supplied layout/schematic also does not establish measured camera launch skew or guaranteed LVDS timing bounds, so it does not resolve Part 1's input hold failure by itself.

PART2_CHECKLIST.md translates the saved five-page Part 2 assignment into implementation tasks and separate lab acceptance tasks. It retains all six target rates, the simultaneous 30-second/350-fps requirement, ACK/drop counts, common-counter frame markers, temperature oversampling and bus-electrical checks. The tracking portion separately covers actuator repeatability (15 points), three tracking trials (15), repeated latency measurements (10) and the measured error budget (10). Motor EN/DIR ordering, stale-command handling, TA bench constraints and submission-before-demo remain explicit. Temperature's 240 ms period corresponds to approximately 4.1667 Hz; the assignment's rounded '~4.2 Hz' must not silently become an inconsistent exact acceptance reference.

The current signal flow stops at the reusable I2C request/response interface: captured address/register/count -> 100.8 MHz-domain transaction engine -> pull-low/release pins -> synchronized pin observations -> first-byte-high result and ACK/error status. The future scheduler must drive two independent engines, timestamp records on a defined common counter, and keep the image/metadata interface intact. Frame and motor timestamps need event definitions before their latency can be compared. Those integrations remain unchecked, not implicitly completed by the transport tests.

Verification: the checklist was compared against all five pages of the saved assignment; the board image and schematic connector regions were visually inspected; both completed I2C result manifests were checked against current source hashes as recorded in section 32. This checkpoint changes documentation/reference material only. It adds no hardware performance evidence and no new RTL changes. Remaining work follows the checklist, beginning with sensor configuration and independent two-bus scheduling, then telemetry/frame markers and motor/tracking integration.

Presentation questions: What distinguishes a verified transaction engine from a verified sensor sample rate? Why can a 100 Hz poll repeat a 240 ms conversion? What exactly does a frame timestamp represent, and does it include FIFO/USB delay? Which wiring facts come from the board schematic, and which require inspecting the connected rig? Why must the motor log record the applied command rather than only the host request?

The two successful I2C runs are also retained under verification/part2_i2c/ (result manifests, compiler logs and simulation logs), so their evidence can accompany the Part 2 source branch even when build/ is ignored.

## 34. Two-bus scheduling and sensor telemetry - December 4, 2026

This milestone is implemented on part2/sensor-foundation. docs/PART2_INTERFACE.md was written before top-level integration and is the authoritative new record/endpoint contract. Verification results and their limits are recorded below. No hardware rate, timing closure, frame-marker association or motor result is implied.

hdl/Sensor_Sequencer.v maintains three independent 32-bit modulo-clock deadlines per bus. A due job gets its sequence before arbitration; missed deadlines advance sequence and an explicit counter. Each sensor retains one pending job. Round-robin dispatch prevents a fixed-priority sensor from monopolizing a bus. Deadlines advance by period, never by completion time. A 64-bit okClk counter timestamps dispatch of the status read, and record lateness allows reconstructing its deadline. The subsequent payload read proceeds even if status reports no fresh conversion, making repeated temperature values at a 100 Hz poll observable. Protocol/NACK failures suppress payload/freshness. Status bits and byte order are documented against the sensor datasheets in the interface document.

hdl/Sensor_Hub.v owns exactly one I2C_Master per physical bus. Manual host requests and automatic jobs select captured request fields; no live serial waveform is switched between separate masters. A request to an automatically owned bus is rejected through the existing done/error interface. Stopping disables new jobs and lets an active status/data pair finish. Both bus cores use 66 ticks per quarter phase at nominal 100.8 MHz. The nominal 381.8 kHz rate and 1.3095 us low interval are calculated, not measured; the board's 10 kohm pull-ups and real bus capacitance still require electrical qualification.

hdl/Sensor_TelemetryFifo.v arbitrates two complete records and serializes each into eight 32-bit BRAM words. The available-word count increases only after the entire record is stored. Concurrent reads consume already committed words. Full FIFO backpressures producers; pending/active jobs then cause visible missed deadlines rather than invented samples. Pipe A3 and WO31..36 expose telemetry and counters. SensorBoard_Top.v and vivado/build.tcl add those endpoints; image A1, frame metadata A2/WO30, legacy I2C result packing and the camera data path retain their existing contracts. Configuration uses previously unused WI08..0A. Updates are rejected while running; software must read back periods. Frame boundary records and motor events remain a separate integration milestone.

sim/sensor_i2c_target.sv models three addresses per physical bus with synthetic registers, controllable status and NACKs. sim/tb_sensor_hub.sv checks request ownership, concurrent buses, descriptor payload ordering, deadline reconstruction, low-word timestamp rollover, stale/overrun flags, backpressure, NACKs, stuck-bus timeout, stop/recovery and reset. build.py registers the sensors suite. These tests use accelerated periods/dividers and cannot establish real sensor ODR, physical bus timing, target resource/timing closure or simultaneous 350 delivered camera fps. Results will be recorded after execution; no passing result is assumed.

Presentation questions: why are scheduled sequence numbers allocated before a read? What is the difference between a successful I2C transfer and a fresh sensor conversion? Why commit all eight words before exposing a record to USB? What happens to deadlines when the host stops draining telemetry? Why does changing ownership at a request boundary avoid glitches on SCL/SDA?

### 34.1 First integration result and host tools

The first sensor-hub simulation found three stop/drain failures: the scheduler had handed off its last record and looked idle while the record serializer still had uncommitted words. The FIFO now exports writing, and WO31.active includes that signal. The corrected integration run passed 2,621 checks with zero failures: build/sim/sensors/20261204T080410_123778Z_db319f/result.json. Later changes use explicit initial blocks for output registers (avoiding simulator port-initializer warnings), an explicit TI40[2] period-apply trigger instead of a host-maintained toggle, and a two-bit sum of missed events before incrementing the 32-bit counter. The completed full RTL run checks these final source bytes: sensors/20261204T172210_732645Z_5e1498 passes 2,621 checks, and both final I2C suites also pass. The initial integration result alone did not certify those later edits.

python/part2_sensors.py adds strict 32-byte record decoding, signed sensor/axis conversions, HTS221 factory-calibration decoding, sensor identity/configuration/readback, period programming and rate/jitter analysis. It separates successful reads from fresh readings and requires at least 30 seconds of timestamp span plus the 0.5% rate check; stale polls cannot masquerade as fresh conversions. AD7156 values remain raw codes because automatic CAPDAC changes do not provide an absolute capacitance calibration by themselves. Register choices and references are in docs/PART2_INTERFACE.md. AD7156 power-down-timer register 0x10 is set to 0x40: required bit 6 stays one and the six timeout bits stay zero (disabled).

part2.py acquire can collect sensors alone or interleave them with Part1Camera streaming on one USB connection. It saves raw binary, decoded records, configuration, timestamp-derived statistics, delivered-frame metadata and failures, and stops sensor acquisition/closes the board on exceptions. It does not set full Part 2 acceptance true: common-counter frame markers and motor/tracking integration remain outstanding. part2.py analyze recomputes statistics and produces an interval histogram from saved raw data. docs/PART2_LAB_GUIDE.md provides concrete PowerShell commands and the current limitations.

A Python name collision was fixed in python/sensor_board.py: the inherited run() called self.start(), but Part1Camera.start() starts video. I2C run() now explicitly pulses the I2C trigger, preserving independent camera start behavior. This is covered by a camera-like test object whose start() deliberately fails if called. The host suite now passes 41 tests: 24 existing Part 1 tests plus 17 Part 2 tests. Cleanup also attempts device close if stopping the camera raises; a fake-device failure test verifies this path. Evidence and source hashes are retained in verification/part2_sensors/host_tests.log and host_tests.json. A Windows restricted-token temporary-directory ACL issue affected an initial test attempt; the fixture now uses an ordinary checked workspace directory, and the complete run passed.

A deliberately synthetic analysis fixture contains 12,401 records spanning 31 seconds at exactly 400 Hz. The analysis returned 400 Hz, 2.5 ms mean interval and zero interval standard deviation, and the histogram was visually inspected. Its run and analysis metadata set hardware_evidence=false and its plot is labelled synthetic/unverified. This checks decoding/statistics/plot generation only. It is not a sensor or camera measurement. Evidence is in build/part2_analysis_synthetic/.

### 34.2 Reading the new blocks in small steps

Start with hdl/Sensor_Hub.v. Its inputs are the host's run/mask, period-programming strobe, manual I2C request and observed SCL/SDA pins. Its outputs are pull-low enables, legacy manual results, telemetry and diagnostics. The 64-bit ticks register increments on each nominal 100.8 MHz okClk edge: one tick is approximately 9.9206 ns. A global reset clears the counter and sensor sequences, so do not concatenate reset-separated captures as one continuous timeline. WI08 is a level control; clear run before resetting if automatic jobs must stay disabled afterwards.

Follow one accelerometer read through hdl/Sensor_Sequencer.v. ID 5 belongs to bus 1, address 0x19. Its default period is 252,000 ticks = 2.5 ms. The scheduler first reads status 0x27, then reads six bytes starting at 0xA8 (address auto-increment enabled). Status bit 3 indicates all axes are fresh; bit 7 indicates an overrun. The six payload bytes are X-low, X-high, Y-low, Y-high, Z-low, Z-high. Python interprets each signed little-endian pair, shifts away the four unused low bits in high-resolution mode, and applies the configured nominal 1 mg/LSB scale. These are engineering units derived from the selected mode, not a measured sensor calibration.

A deadline is independent of bus completion. For an illustrative 20,000-tick period, a job due at tick 20,000 and dispatched at 20,004 records timestamp 20,004 and lateness 4. Its following deadline stays 40,000. If the next deadline arrives while that function already has a pending/active job, the scheduler advances its sequence and missed counter; it does not overwrite the earlier job or invent a successful reading. Unsigned 32-bit subtraction and the sign bit handle low-counter rollover while periods remain below 2^31 ticks. The test deliberately crosses the low-word rollover; it does not claim a multi-minute hardware acquisition.

Next follow the record through hdl/Sensor_TelemetryFifo.v. Both buses can finish together. Round-robin arbitration accepts one held-valid 256-bit record, writes eight 32-bit words, then increases the readable count by eight. A host read can consume an older committed record concurrently. On the last new write plus a host read, the net count increase is seven. A full queue backpressures producers; acquisition cannot quietly discard a record and still report success. WO32 records missed deadlines and WO31.fault prevents an apparently clean restart. WO31.active includes the serializer so stop/drain cannot return before its final eight-word commit.

Finally follow python/part2_sensors.py and part2.py. Host configuration verifies identities where documented, reads HTS221 calibration, writes each mode and reads it back, then programs the six periods using TI40[2]. Acquisition uses one USB device connection for A1 video, A2 image metadata and A3 sensor records. USB arrival time is not substituted for the sensor's dispatch timestamp. The live console shows successful read rates and values; saved analysis separately reports fresh readings, stale polls, errors, sequence gaps, interval mean/standard deviation and lateness. A 100 Hz temperature poll intentionally demonstrates repeats rather than 100 independent temperature conversions.

The new 0x21 capability byte in WO31 prevents the host tool from using these endpoints against the older Part 1 bitstream. The Part 1 design ID and image/metadata formats remain unchanged. No change was made to CMV300_Subsystem, either DMA, the frame ring, pixel packer, camera PHY or production XDC in this milestone. The additional top-level FrontPanel connections still require generation/elaboration and implementation on the real Artix-7 installation; the camera subsystem benches do not instantiate the complete board top.

### 34.3 Structural synthesis and export-gate evidence

The final isolated Sensor_Hub synthesis completed in Vivado 2022.2 for the locally installed xc7s50csga324-1: 2,708 LUTs, 2,714 flip-flops, four RAMB36 primitives, no DSPs and no inferred latches. Evidence and source hashes are retained in verification/part2_sensors/synthesis/. The script vivado/synth_sensor_hub.tcl never routes or exports a bitstream. Its estimated internal setup slack is +3.188 ns and estimated hold slack +0.130 ns; 83 input and 321 output ports have no I/O delays in this isolated fixture. These estimates do not establish full-design, I/O, CDC or target-board timing closure. The actual xc7a75tfgg484-1 package is still absent locally.

The actual export guard extracted from vivado/build.tcl passes all 11 mocked timing/DRC scenarios, retained in verification/part2_sensors/timing_guard_result.json and corresponding logs. It checks both max and min paths and rejects negative/missing/nonfinite slack and severe DRC. Passing these injected cases proves refusal behavior, not that a real routed build passes. The only functional build.tcl changes are additional FrontPanel sensor endpoints; the timing/DRC gate and device target are preserved.

README.md, hdl/README.md, docs/PART2_INTERFACE.md, docs/PART2_LAB_GUIDE.md and PART2_CHECKLIST.md now describe the implemented sensor milestone. The deliberately synthetic histogram and analysis are retained in verification/part2_sensors/synthetic_analysis/ with hardware_evidence=false. No target bitstream, physical sensor rate, electrical bus rise time or motor result was produced. Remaining integration is common-counter camera boundary/sequence association, applied motor events, PWM/watchdog, target detection/control and their measurements. In particular, a frame-read completion timestamp must not be presented as an optical exposure timestamp.

Presentation questions: reconstruct a scheduled deadline from a record's timestamp and lateness. Why can read rate pass while fresh-data rate fails? What changes when a status read NACKs? Explain the count update when USB reads during the last word of a new record. Why does an inferred BRAM and positive post-synthesis slack on another FPGA not establish board timing? How will actual frame IDs remain associated when the camera ring drops a frame?

verify.py now includes part2.py in its source-hash manifest and checks the Part 2 CLI help as well as Part 1. The complete offline verifier passed in build/verification/20261204T171713_020069Z_c7402e/: the same 41 host tests, the existing synthetic Part 1 analysis, and both CLI entry points. These are not 41 additional distinct tests. Retained logs/manifests are in verification/part2_sensors/offline_verification/. The static endpoint audit in verification/part2_sensors/interface_audit.json confirms 12 WireIns, 24 WireOuts and three normal PipeOut address/count connections match the top. It does not replace vendor-IP elaboration. Lab commands now select the exact newly exported run-directory bitfile and stop on build failure rather than using a potentially stale path.

## 35. Part 2 frame timeline, motor safety and tracking - December 6, 2026

This is the December 6 historical state. Section 36 supersedes its motor implementation, motor endpoint map, tracking request semantics, and verification totals. The frame timeline and pixel-stream contract below remain current.

This milestone completes the locally implementable Part 2 logic and host tooling on the isolated `part2/sensor-foundation` branch. It is not the same as completing the lab acceptance: no target-board build, motor wiring, six-sensor physical run, tracking trial, actuator calibration, or Part 2 measurements have been produced. You report a recent Part 1 commit generated a bitstream; its SHA/report are still not available here. Do not label a simulation, local synthesis, or that user-reported Part 1 image as evidence that this newer integrated Part 2 top was built.

### 35.1 Frame events and image contract

The original image stream contract remains unchanged: the pixel FIFO is still 49 bits, DDR3 frame ring and A1 12-bit packed frames retain their existing behavior, and A2 remains the Part 1 metadata endpoint. `hdl/CMV300_FrameTimeline.v` samples the always-running 64-bit common `okClk` counter through Gray-code synchronization in the returned pixel-clock domain. It records each recognized capture EOF (kind 1, A4) with a monotonically increasing capture ID and whether the pixel FIFO accepted it. At the DDR/ring side, each actually consumed EOF token is associated with its capture ID; when a READY ring slot is dispatched, kind 2 records that same ID together with the exact A2 ring sequence, pixel count and block count. Timeouts without an EOF do not invent a marker. Rejected EOFs, pixel-FIFO overflow, event-queue loss and post-boundary reset set sticky invalid status rather than fabricating a join.

All A4 records are 32 bytes/eight little-endian words. The A4 tick is a synchronized snapshot of the common 100.8 MHz `okClk` counter sampled at capture EOF; CDC latency means it is neither exact exposure time nor USB arrival time. `constraints/frame_timeline.xdc` bounds Gray-bus delay/skew; the local isolated synthesis previously measured 0.494 ns skew against 9 ns. This is a pre-route Spartan-7 result, not full target timing. `python/part2_frames.py` checks record version, continuity, monotonic ticks, explicit IDs and A2 geometry, and refuses to associate missing/duplicate records. It joins by capture ID and ring sequence, never by assuming the two streams arrive in the same order.

### 35.2 Historical motor output core and event log (superseded by section 36)

`hdl/Motor_Controller.v` runs on `okClk`, nominally 100.8 MHz, sharing the common 64-bit tick counter. WI0B contains arm, DIR and requested duty in permille; WI0C is the bounded duration in clock ticks; WI0D is the source capture ID; TI40[3] latches the host command. A 10,080-tick PWM period is 10 kHz, duty is 0..1000, DIR changes wait at least 100,800 ticks (1 ms), and any run is limited to 100,800,000 ticks (1 s). Reset, disarm or an unmapped output gates PWM low. A command record must be accepted by the atomic eight-word FIFO before the PWM state can start. New tracking updates replace the pending request during direction or FIFO waits while PWM remains disabled; replacement during RUN first gates duty off and follows the same record/direction-safe path. Duration expiration returns to IDLE.

The eight-word A5 record uses magic `EC420103`, run/direction flags, applied-command sequence, duty, requested duration, applied FPGA ticks, and the originating capture ID. New frames can update a pending request while direction settles or the event FIFO is full; the record handshake is suppressed on that update edge, so the controller does not log the superseded command as applied. Direction changes restart the full 1 ms setup interval. The event tick is the FPGA edge at which the controller releases its internal PWM gate. It does not measure the external driver pin, camera exposure, or physical motion. The host `python/part2_motor.py` validates capability `WO38=0x23`, rejects commands unless the bitstream advertises a pin mapping, validates all ranges and reads only whole records. In `SensorBoard_Top.v`, WO38 mapping is hard-tied low and no physical motor ports are present. A reviewed top/XDC change must add the verified connector pinout before exposing the output capability; the supplied schematic does not establish the DHB1 connector/channel/cable.

### 35.3 Historical tracking and host association (motor details superseded by section 36)

`python/part2_tracking.py` takes a 2D unpacked 12-bit image, an exclusive-bound ROI `(x0,y0,x1,y1)`, and a DN threshold. It calculates an intensity-weighted bright-target centroid, rejects too few foreground pixels or a foreground fraction above 35%, and returns the centroid in full-image pixel coordinates. The signed error is target x minus `(width-1)/2`; a deadband requests a zero-duty stop, and outside the deadband a bounded proportional request selects a direction and 100..500 permille duty. The acquisition default uses a 2.86 ms burst (`100.8 MHz / 350`) as a starting parameter. Pixel-to-angle/motor-speed mapping, direction sign, threshold, ROI and deadband are not calibrated. The detector is not a background-motion estimator, so its behavior under camera rotation must be inspected in the lab.

With `part2.py acquire --video --track --roi ...`, the host reads one packed frame per transfer, obtains its explicit A4 capture ID/EOF tick, unpacks 648x488 pixels, records target validity/error/request in `tracking.jsonl`, and continues sensor reads on the same USB connection. Optional `--display` renders the center line and target centroid at up to 15 Hz using the optional `opencv-python` package. Optional `--motor` submits the bounded request with the same capture ID; it fails safely on the current unmapped bitstream. Applied A5 records return the capture ID and controller tick. `part2.py analyze-tracking` joins them by ID, reports RMS/p95 pixel error, target-loss fraction, and frame-EOF-to-applied-PWM delay. The latter excludes exposure-to-EOF and command-to-detectable-motion; only repeated hardware trials can establish the complete loop latency. A 350 fps acceptance run must use the measured delivered FPS, since per-frame host decoding and GUI preview may reduce throughput.

### 35.4 December 6 verification snapshot (superseded for motor details by section 36)

The host regression passes 58 tests in `verification/part2_completion/host/result.json`; it includes synthetic optical analysis, CLI help and a static endpoint-map audit, but no hardware evidence. All 13 registered RTL suites passed when run individually; `verification/part2_completion/index.json` links every result and source hash. The focused motor simulation passed 16 checks, including request replacement during direction settling and event backpressure, delayed event acceptance, 50% PWM over a period, bounded expiration, immediate disarm, stop, invalid duty/time and unmapped gating. The timeline bench passed 25 checks, including rollover, explicit ring ID association, timeout gaps, stop/restart, loss, reset and overflow. The sensor-hub bench passed 2,629 checks. Full LVDS simulation checked two full 648x488 frames and stopped-clock fatal handling; the parallel camera regression also passed after the motor capability was hard-tied low. `build.py --check` ran in Vivado 2022.2 and failed because `xc7a75tfgg484-1` is not installed; the preflight created no project. These results do not establish target vendor-IP elaboration, routed timing closure, electrical safety, real frame rate, sensor ODR, tracking quality or actuator motion.

FrontPanel build configuration now maps 14 WireIns (0x00..0x0D), 29 WireOuts (0x20..0x3B plus 0x3F), A4/A5 normal PipeOuts alongside A0/A2/A3, and the inherited A1 block PipeOut. The testbench parser caught and fixed a parameter-declaration syntax error while validating the board top. The current local Vivado lacks the `xc7a75tfgg484-1` package, so even clean XSim syntax and unit simulation do not prove the generated FrontPanel IP's top-level port compatibility or a target build. The timing/DRC export gate remains in place.

Remaining required lab work: build the exact Part 2 commit on the Artix-7 host; inspect setup, hold, DRC, CDC, `check_timing` and unconstrained paths; obtain a fresh five-lane eye for the exact LVDS bitstream; confirm the J1/J2 to DHB1 wiring and XEM pin assignment; measure I2C rise time/capacitance; test all six sensor rates with a 30-second, >=350 fps video run and drops; characterize motor burst/reversal/travel; collect stationary and moving tracking trials, applied-command and motion-onset latency repeats, error budget, and optical exposure/noise/photon-transfer/QE evidence. Preserve raw frame, event, sensor, command and setup data with each commit/bitfile hash.

Presentation questions: What does capture EOF measure, and how does it differ from sensor exposure? Why are frame IDs joined independently of the ring sequence? What makes the motor record represent an applied FPGA command rather than a motor motion? Why must output mapping stay disabled until the Pmod path is traced? Which detector failures appear as invalid measurements instead of zero error? Which part of the loop latency is not covered by capture-to-command ticks? Why might host decode lower the frame rate even when the camera interface itself is unchanged?

### 34.4 Final sensor-milestone regression

The complete build.py --sim run exited successfully with all 11 suites passing. verification/part2_sensors/rtl/index.json links each retained result, compile log and simulation log. Results: align 12,846 checks/2,232 words; capture 422,601 checks/81,687 payloads/four EOFs; deskew 5,232 lane comparisons plus 1,049,102 arithmetic/state checks; metadata 1,200 record-word checks; sequence 400 drops plus 32-bit ordering/restart; packer 335,378 cycles/79,056 full-frame entries; parallel zero failures; LVDS zero failures including two full 648 x 488 frames and stopped-clock fault behavior; I2C seven compatibility transactions; I2C faults 1,963 checks; sensors 2,621 checks. These counts are simulation coverage, not measured rates or delivered hardware frames.

The final I2C and sensor manifests match all their current source bytes. Some earlier metadata/parallel/LVDS manifests include different hashes for sensor modules and the board top that were compiled but not elaborated by those benches. The index records each difference explicitly. All elaborated camera sources match, and all 19 CMV300 RTL/production-XDC files remain byte-for-byte the Part 1 baseline. The sensor bench verifies the final Sensor_Hub hierarchy; it does not substitute for actual FrontPanel/MIG board-top elaboration.

Remaining unexecuted checks: complete Artix-7 top synthesis/place/route with setup and hold separately, DRC/CDC/check_timing and unconstrained-path review, sensor electrical/identity/fresh-rate measurements, the concurrent 30-second camera test, and all frame-marker/motor/tracking hardware acceptance. The original LVDS input hold problem remains unresolved. No bitstream or hardware success has been fabricated. SOURCE_MANIFEST.json records the source snapshot. The implementation was pushed to `shl1411/ECE437` on branch `part2/sensor-foundation` at commit `1520e8a3790a7d02ae2c7d785b60055642576759`. This is a separate Part 2 branch; `main` was not overwritten.

## 36. Historical Lab 8 stepper attempt - December 7, 2026 (superseded by section 37)

The user identified the current motor HDL as incorrect and supplied their previously working Lab 8 source and two motor/driver data sheets. The selected fix reuses the Lab 8 controller core directly and adapts its wrapper and pins to the existing Part 2 host interface. The existing camera pixel FIFO, DDR3 frame ring, frame metadata, sensor paths, and host acquisition APIs are untouched. The previous PWM implementation and its event magic are historical only; section 35's motor paragraphs have been explicitly marked as superseded.

### 36.1 Core and signal flow

`hdl/Lab8_StepperCore.v` is copied from the Lab 8 `lab8_stepper_core` implementation. The only source-line addition inside that module is `` `timescale 1ns/1ps`` so Vivado XSim can compile it alongside the timed testbench; the state machine, safety logic and phase sequence are unchanged. At the wrapper, host WireIns WI0B/WI0C/WI0D and TI40[3] feed `Motor_Controller.v`. A command is range-checked, retained with its capture ID, and entered in the eight-word A5 event FIFO before the core start edge. `Lab8_StepperCore` then controls EN1/DIR1/EN2/DIR2. The four outputs are exposed as PMOD_A1/A2/A7/A8 and assigned the same package pins and LVCMOS33 standard used by the Lab 8 XDC. The existing PMOD map is Y13, AA13, AA14, AB13. The top advertises mapped capability only with these ports present.

Both wrapper and core use the 100.8 MHz `okClk`; all durations and periods are integer clock ticks (9.9206 ns/tick nominal). The retained host command field `duty_permille` is now a speed selector, not PWM duty. The wrapper maps speed buckets 100/200/300/400/500 to core periods 336000/288000/252000/224000/201600 ticks (3.333/2.857/2.500/2.222/2.000 ms). A nonzero request means one complete phase step. The wrapper also requires a deadline long enough for the selected period, two direction blanking intervals (each at least 101 ticks, about 1 us), the Lab 8 100800-tick coil hold (1 ms), and 16 guard ticks; the maximum deadline remains 100800000 ticks (1 s). A stop is speed=0 and deadline=0. WI0E carries a changing host watchdog heartbeat and TI40[4] clears a sticky fault explicitly. Reset, disarm, mapping loss, or fault gates both ENs low.

The new A5 record magic is `EC420104`: word 0 magic; word 1 run and direction flags; word 2 event sequence; word 3 one-step count; word 4 core period; words 5/6 common-tick acceptance timestamp; word 7 capture boundary ID. This event means the FPGA accepted the command and issued the core-start handshake. It does not measure the first energized output or motor motion. That distinction matters when computing tracking-loop latency.

### 36.2 Host and regression changes

`python/part2_motor.py` decodes the new record, validates the exact period table and one-step shape, sends WI0E heartbeat updates while status is polled, exposes explicit fault clearing, and rejects too-short deadlines. `python/part2_tracking.py` keeps the existing command dictionary field for compatibility but documents it as a speed selection and changes the default deadline to 500000 ticks, enough for the slowest period, dead time and hold. `build.py` now compiles the added Lab 8 source in the focused motor suite. The testbench covers A5 layout, reverse phase, paired H-bridge enables, run/hold completion, stop, too-short deadline, explicit fault clear, and unmapped outputs.

Focused result: Vivado 2022.2 XSim passed all 9 motor checks. Evidence is `build/sim/motor/20261207T175925_298414Z_553c2e/`; the first simulation run exposed the missing timescale directive, and the rerun passed. The complete offline verifier passed 59 host tests and the endpoint audit (`build/verification/20261207T180226_308713Z_2e4381/`). The full registered RTL run passed align, capture, deskew, metadata, sequence, packer, and parallel camera; it was stopped during the slower full-frame LVDS test. A subsequent `build.py --check` preflight failed because this checkout lacks `xc7a75tfgg484-1` support and the FrontPanel IP files. These results do not constitute an Artix-7 implementation result or a hardware motor test. The source manifest was regenerated for the Part 2 package.

### 36.3 Limits, bench steps and presentation prompts

Mapped HDL pins do not prove cable continuity, correct physical connector orientation, voltage behavior or mechanical response. Before powering, use the same PMOD header/cable orientation as the working Lab 8 bench and the driver/motor documentation, then apply TA-approved supply/current/travel limits. Try a single low-speed step in both directions, verify both enables and direction pins electrically, then check actual travel, hold behavior and safe stop. Record starting position, selected speed/period, capture ID, A5 tick, visible motion-onset tick, supply/current, and measured travel. Calibrate image-motion sign/gain and settle time only from repeated measured trials. Do not call the event timestamp motor-motion onset.

Presentation questions: Which Lab 8 state machine was reused unchanged? What does the host's “permille speed” field select now? How do the 9.92 ns `okClk` tick and period table convert to time? Why must the deadline cover the phase, direction blanking and coil hold? Which FPGA event is timestamped, and what extra experiment is needed to measure command-to-motion delay? What evidence is still needed before claiming the PMOD path or motor works on the final-project rig?

## 37. Adapt the friend's DHB1 PWM controller for Part 2B tracking — December 7, 2026

The supplied `ExternalFiles/ECE437_Final_Project-main.zip` contains a Part 2 project that uses a brushed DC motor with PWM/EN and DIR, a direction reversal blanking interval, a watchdog for continuous tracking, and a camera-frame host control loop. This matches the DHB1/DC motor approach the user says to use. I replaced the earlier Lab 8 stepper phase controller integration with `hdl/Motor_Pwm.v` and kept the existing Part 2 host endpoints, SensorBoard_Top integration, A5 event FIFO, and image/pixel DMA contract. The Lab 8 source remains in `ExternalFiles/` only as the board/Pmod pin-map reference. The ZIP's own measurement notes report a largest settled image shift of only 0.13 px in one actuator dataset, poor stationary tracking error, and no usable moving-trial or latency archive; the copied design is therefore a code pattern, not evidence of a successful tracker.

### Signal flow and interfaces

The clock domain is the existing 100.8 MHz `okClk`. `python/part2.py` reads one frame at a time while tracking, unpacks 12-bit camera pixels, assigns a target centroid from a user ROI, compares target x with `(frame_width-1)/2`, and converts the signed error to a bounded direction/duty request. When `--motor` is selected, each valid out-of-deadband frame writes WI0B and WI0D, sets WI0C=0 for continuous mode, and pulses TI40[3]. WI0D carries that frame's capture ID. A valid target inside the deadband or a rejected detection writes the safe-off request, which drops the arm bit. Thus one invalid frame intentionally interrupts continuous motor drive; the next valid request goes through direction/deadtime handling again.

WI0B bits are: bit 0 arm, bit 1 DIR, bit 2 is unused, bit 3 continuous mode, and bits 17:8 host duty in 0..1000 permille. This separated layout avoids overlap between continuous mode and duty. WI0C is one-shot duration in 100.8 MHz ticks (0..1 second); continuous requests use zero. WI0D is a 32-bit source frame capture ID. WI0E[15:0] is the PWM divider and WI0E[31:16] is watchdog milliseconds. Default divider 20 produces `100.8 MHz/(256×20)=19.6875 kHz`. The wrapper converts permille to an 8-bit duty and rounds burst duration up to 0.1 ms units. Because the RTL watchdog counter stores 0.1 ms units in 16 bits, the host accepts 1..6553 ms.

`Motor_Pwm` applies a request, holds EN low while changing direction, changes DIR halfway through its default 200-cycle blanking interval, then enables PWM after the remaining interval. At 100.8 MHz the blanking totals about 1.98 us. In continuous mode, a new command refreshes a 150 ms default watchdog and generates an A5 applied-command event even when direction and duty are unchanged. The event uses magic `EC420105`, flags (run, direction, continuous), sequence, raw PWM8 duty, duration in 0.1 ms, 64-bit `okClk` ticks, and capture ID. Event ticks identify RTL command application; they are not motor-pin edge, camera exposure, or mechanical motion timestamps. PMOD_A1/A7 receive the same PWM/EN, and PMOD_A2/A8 receive the same DIR. The inherited pin assignment is Y13/AA13/AA14/AB13, LVCMOS33; actual header, cable, channel and motor wiring need a continuity check.

### Host detector and control law

`python/part2_tracking.py` samples the ROI every fourth pixel for background median and 95th percentile. A candidate must exceed the 12-bit absolute peak floor (default 400 DN) and the sampled background p95 by at least the contrast margin (default 180 DN). It computes an intensity-weighted centroid using a 31×31 window around the brightest pixel, with a local threshold at halfway between background median and peak. Detections with fewer than four pixels or foreground fraction above 35% are rejected. `--threshold` and `--min-contrast` are starting settings that must be tuned from recorded sensor images.

Outside the 8-pixel default deadband, the default law is `PWM8 = clamp(round(95 + 0.9*(abs(error)-8)),95,210)`. Image-to-motor polarity is explicit through `--direction-sign {1,-1}`; neither sign nor gain has been calibrated on the rig. The host API encodes PWM8 through permille and the RTL maps it back to PWM8. The thresholds, local brightest-point choice, per-frame background estimate, duty bounds, USB load and target continuity all need physical evaluation with the actual light source and scene.

### Verification and what it proves

On December 7 the focused XSim suite `python .\\build.py --sim motor` passed: **11 checks**. The bench verifies continuous startup, event magic/flags/capture ID, duty encoding, paired/mirrored output behavior, direction reversal blanking, watchdog timeout and output gating, explicit fault clearing, one-shot duration encoding/expiry, and unmapped-output gating. The focused Python suite `python -m unittest tests.test_part2_tracking_motor -v` passed: **11 tests**, covering ROI and local centroid behavior, contrast rejection, direction sign/deadband/PWM clamp, capture-ID association, host command encoding and record validation. Run evidence is under `build/sim/motor/` (newest December 7 run); source hashes are in each run's `result.json`.

These tests do not verify target-device timing or DRC, physical pin/cable continuity, actual motor current or polarity, whether 95/255 duty overcomes stiction, target detection on real frames, delivered camera rate while decoding images, or closed-loop stability. No Part 2 bitstream was built in this environment. The Part 1 LVDS failure is independent and remains a lab validation issue; no LVDS timing closure is claimed.

### Remaining work and presentation questions

1. Complete the full RTL and host regression suites after the new motor integration; then perform the real target Vivado build and inspect setup, hold, DRC, CDC, check_timing and unconstrained paths.
2. With TA-approved supply current and arm-travel limits, verify the PMOD connector and cable, begin with short low-duty bursts, measure both direction polarities, and find the minimum reliable duty and repeatable displacement.
3. Tune threshold, contrast margin, ROI, direction sign, deadband and gain from retained camera frames and step-response data. Run stationary and two moving-target trials; record FPS, frame gaps, tracking RMS/p95/loss, command-to-motion latency and actuator backlash/stiction.
4. Keep A5 event data joined by capture ID. State clearly that its FPGA tick measures command application, while full loop latency requires separate motion-onset observation.
5. Push the tested source and notes to the requested `BharathIyer2027/ECE437-FinalProject-Camera` repository after preserving any existing remote contents.

Presentation prompts: Why is PWM emitted on EN while DIR remains stable? Why does the watchdog need a refresh on every processed camera frame? Why change DIR only while EN is low? Which timestamps are FPGA-accurate, and which require camera/motion measurement? What happens if the detector loses the target for one frame? Which ZIP measurements argue against calling its tracker successful?
