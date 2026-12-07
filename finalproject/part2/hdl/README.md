# Final project HDL and Part 1 module overview

This is the working HDL folder for the final project. It started with 11 Lab 10 files, including the reused Lab 9 camera modules. The subsystem, ring and top now include the Part 1 integration. Original files in `ExternalFiles/` remain the reference copies.

The receiver, sensor scheduler, telemetry, camera frame markers, motor control and tracking integration are implemented in the working source. Part 2B uses `Motor_Pwm.v`, a single brushed DC motor PWM/EN/DIR controller with direction deadtime and watchdog, adapted by `Motor_Controller.v` to the existing FrontPanel and A5 event interfaces. The focused RTL simulation passes; target Artix-7 build, actual Pmod/cable verification, and physical motor/tracking measurements remain outstanding. The checked-in Lab 8 source remains in `ExternalFiles/` as reference only.

The Lab 9 controller, SPI and counter files remain reused. `CMV300_LvdsLane.v`, `CMV300_Lvds.v` and `CMV300_LvdsDeskew.v` now connect physical input primitives to the previously tested aligner/decoder. The subsystem selects that path when LVDS=1. `CMV300_FrameMetadata.v` accompanies the existing image pipe with full sequence/geometry records. See [learning notes section 24](../FINAL_PROJECT_LEARNING_NOTES.md#24-part-1-overnight-implementation-november-24-25-2026) for interfaces, test evidence and hardware limitations. No routed board bitstream or measured camera results have been obtained.

Source directory: [Lab 10 HDL](../ExternalFiles/SensorBoard_CMV300_Capture/SensorBoard_CMV300_Capture/hdl/).

For the full conceptual background, read [FINAL_PROJECT_LEARNING_NOTES.md](../FINAL_PROJECT_LEARNING_NOTES.md). The scope below comes from [Part 1 - The Camera](<../Part 1 – The Camera.pdf>).

## What is already here

| Copied file | Role | How we expect to use it |
| --- | --- | --- |
| [CMV300_Ctrl.v](CMV300_Ctrl.v) | Camera startup, reset, clock enable, and request pulses | Reuse the Lab 9 control logic; review timing with the final clock configuration |
| [CMV300_Spi.v](CMV300_Spi.v) | Read/write camera configuration registers | Reuse; Python selects the LVDS, PLL, exposure, and gain settings |
| [CMV300_Counters.v](CMV300_Counters.v) | Lab 9 parallel-camera measurements and CDC | Keep as a reference; it is not instantiated by the copied Lab 10 capture path |
| [CMV300_Capture.v](CMV300_Capture.v) | Packs four successive 10-bit parallel pixels into 48 bits | Preserve for the parallel reference path |
| [CMV300_CaptureCore.v](CMV300_CaptureCore.v) | Parallel sampling, framing, test pattern, counters, and snapshot | Preserve for parallel capture and the required parallel/LVDS comparison |
| [CMV300_WriteDma.v](CMV300_WriteDma.v) | Packs FIFO payloads into DDR3 writes | Given transport; retain unchanged |
| [CMV300_ReadDma.v](CMV300_ReadDma.v) | Reads completed frame data from DDR3 | Given transport; retain unchanged |
| [CMV300_FrameRing.v](CMV300_FrameRing.v) | Three-slot frame ownership, sequences, and drops | Sequence bookkeeping widened to 32 bits |
| [CMV300_Subsystem.v](CMV300_Subsystem.v) | Camera integration, pixel/output FIFOs, DMAs, ring, and status | Selects LVDS/parallel capture; adds metadata and fatal-fault handling |
| [SensorBoard_Top.v](SensorBoard_Top.v) | Board pins, clocking, FrontPanel, MIG, and camera integration | Connects both receiver variants and metadata endpoints |
| [I2C_Transmit.v](I2C_Transmit.v) | Legacy 32-bit result adapter | Wraps the completed midterm-derived I2C_Master; retains 1-4-byte API |
| [I2C_Master.v](I2C_Master.v) | Open-drain register transaction engine | Up to eight bytes; ACK/NACK, stretching, timeout and recovery |
| [Sensor_Sequencer.v](Sensor_Sequencer.v) | Three independently scheduled sensor functions per bus | Status then payload, deadline-based sequences and dispatch timestamps |
| [Sensor_Hub.v](Sensor_Hub.v) | Two bus masters and manual/automatic ownership | Common counter, period configuration and diagnostic counters |
| [Sensor_TelemetryFifo.v](Sensor_TelemetryFifo.v) | Atomically commit 32-byte records into BRAM | Separate Pipe A3 preserves image A1 and metadata A2 |

The existing four-pixel packer collects pixels over four parallel clock cycles. LVDS delivers four lane words together. Its output format is reusable, but its serial collection behavior is not the new LVDS capture algorithm.

The Part 2 top now instantiates Sensor_Hub with one physical master per bus. The legacy I2C wrapper remains available for compatibility testing. See [the Part 2 interface](../docs/PART2_INTERFACE.md) and learning notes section 34 for clocks, record layout, tests and remaining hardware checks.

## Part 1a: the new receiver

The LVDS receiver plugs into the existing pixel FIFO. Its physical lane, aligner, deskew, capture and wrapper are implemented; calibration scanning runs in Python through FPGA commands and coherent diagnostic snapshots. The names are our design choices, not course-mandated interfaces. Vendor-model simulation and physical-board qualification remain distinct.

| Working module | Responsibility | Main information passing through it |
| --- | --- | --- |
| `CMV300_LvdsLane.v` | Instantiate and configure one data/control lane's differential input, adjustable delay, and vendor deserializer primitive | Serial P/N input and returned receive clock become parallel bit groups; expose tap/reset controls |
| [CMV300_WordAlign.v](CMV300_WordAlign.v) | Implemented digital chunk assembly, unique word-boundary search, repeated training checks, and lock/error counters | Chronologically ordered six-bit chunks become aligned 12-bit words; the physical lane wrapper and deskew stage complete its integration |
| `CMV300_LvdsDeskew.v` | Match whole-word age across lanes after modulo-12 alignment | Zero/one/two-word histories align all data to control under the bounded-skew assumption |
| `python/part1_camera.py` | Run measured tap scans and choose the center of a passing interval | FPGA tap commands and checked/error snapshots; calibration JSON tied to board, clock and bitstream |
| [CMV300_LvdsCapture.v](CMV300_LvdsCapture.v) | Implemented digital control decoding, geometry validation, four-lane payload formatting, EOF, and sticky fault handling | Four same-interval aligned data words plus control become `pix_data`, `pix_valid`, `pix_eof`, and frame status; fatal transport faults require FPGA reload |
| `CMV300_Lvds.v` | Connect receiver clock/reset handling, all five lanes, alignment/calibration, capture, and diagnostic controls | One receiver interface for `CMV300_Subsystem.v` |

`CMV300_LvdsLane.v` and `CMV300_WordAlign.v` are each instantiated for **five lanes**: Out1-Out4 and control. The differential clock pair feeds the receiver clocking; it is not a sixth image-data lane.

```mermaid
flowchart TD
    PINS[Four data pairs and one control pair] --> LANES[Lane input and deserialization x5]
    CLOCK[Returned differential clock] --> LANES
    LANES --> ALIGN[Word assembly and alignment x5]
    CAL[Calibration and training control] -.-> LANES
    CAL -.-> ALIGN
    ALIGN --> DESKEW[Whole-word deskew]
    DESKEW --> CAP[Control decoding and four-pixel formatting]
    CAP --> FIFO[Existing 49-bit pixel FIFO]
    FIFO --> DMA[Existing write DMA]
    DMA --> DDR[DDR3 and existing frame ring]
    DDR --> READ[Existing read DMA and USB output]
```

### 1. Receive the electrical signals

The input buffer interprets a differential pair. The adjustable delay moves the sample timing within the bit interval. The deserializer uses dedicated FPGA circuitry to turn the fast serial stream into groups the fabric can process.

Vivado provides vendor primitives for these dedicated FPGA resources. We write their instantiation/configuration and surrounding RTL; there is no course-written wrapper to wait for. Choose a supported deserializer width and clocking arrangement, then verify bit order and assembly into 12-bit words in simulation.

### 2. Find the word boundary

A correctly sampled bit stream can still be grouped incorrectly. The aligner searches until repeated reconstructed words match the known pattern, then maintains that alignment during image capture.

The data lanes use the programmable training word, default `0x055`. The control lane uses its idle status word, `0x080`. The reconstructed lane words must also correspond to the same sensor word interval when capture combines them.

### 3. Find a reliable sampling point

Sweep delay taps, measure decoding success over a defined observation window, locate the passing interval, and choose its center. Expose enough information for Python to save an eye scan and report its width, operating point, and left/right margins.

The sweep is host-driven in `python/part1_camera.py`; the receiver wrapper provides command handshakes and coherent counters. No separate `CMV300_LvdsCal.v` is needed. The requirement is measured calibration behavior, not a particular module count.

### 4. Produce the inherited FIFO format

During valid image data, place the four simultaneous lane words into the existing payload:

```text
pix_data[11:0]  = Out1
pix_data[23:12] = Out2
pix_data[35:24] = Out3
pix_data[47:36] = Out4

pix_valid = payload entry is valid
pix_eof   = separate end-of-frame token
```

The existing subsystem constructs the 49-bit FIFO word as `{pix_eof, pix_data}` and requests a write for either a valid payload or an EOF token. Respect that convention: EOF follows the last payload and occurs once per accepted frame. Keep training data out of image payloads, and define acquisition/reset behavior so partial frames cannot be mistaken for complete images.

In four-lane mode, one burst describes two rows. The lane words are the left and right halves of those two rows, not four adjacent columns. Python can reconstruct the raster image using the existing lane-mapping helper. Read the [inherited packing contract](../ExternalFiles/SensorBoard_CMV300_Capture/SensorBoard_CMV300_Capture/INTERFACE.md) and [camera host code](../ExternalFiles/SensorBoard_CMV300_Capture/SensorBoard_CMV300_Capture/python/cmv300.py) together.

### 5. Connect the receiver and expose diagnostics

The receiver wrapper combines the blocks and provides a receive clock, FIFO-facing output, geometry/frame measurements, and lane/calibration status to the camera subsystem. Clock-domain crossings and resets must be explicit at that boundary.

`CMV300_Subsystem.v` now selects the physical LVDS wrapper for LVDS=1 and retains `CMV300_CaptureCore` for LVDS=0. Both builds expose frame metadata; the parallel build remains available for the required independent image comparison.

## Existing modules to integrate, rather than replace

- **`CMV300_Subsystem.v`:** select the front end, route its clock/data/EOF and status, and keep the existing FIFO/DMA/ring interfaces intact.
- **`SensorBoard_Top.v`:** review the existing LVDS pin branch and 25/40 MHz clock selection against our final-project clocking and constraints; connect the receiver controls/status defined by our wrapper.
- **`CMV300_Ctrl.v` and `CMV300_Spi.v`:** retain the implemented control logic unless a demonstrated final-project requirement calls for a change. Selecting LVDS is primarily camera configuration plus a new receive path.

There is no need to invent a new DDR3 controller, DMA, frame ring, or USB pixel format for Part 1. The required new front end must satisfy the format those blocks already consume.

## Part 1b: characterization is mainly Python and bench work

Once the receiver delivers trustworthy raw frames, the second half of Part 1 needs acquisition and analysis workflows:

| Host task | What it does |
| --- | --- |
| Receiver diagnostics | Control/read eye scans and save lane calibration results |
| Throughput and image validation | Measure delivered fps and drops; compare a static scene through LVDS and parallel capture |
| Exposure-sweep acquisition | Configure exposure/gain, save raw image pairs and dark pairs, and record setup metadata |
| Characterization analysis | Calculate linearity, temporal noise, SNR, conversion gain, read noise, dynamic range, and estimated QE; produce plots |

These workflows are implemented in `part1.py`, `python/part1_camera.py` and `python/part1_analysis.py`, using the lab camera helpers. Use the root Part 1 CLI for the current interface; the legacy standalone CLI in the base helper is disabled. The hardware measurements remain unverified until the board is available.

## What this folder does not yet provide

The root [build.py](../build.py) runs the digital suites, the inherited parallel regression, and the physical-primitives LVDS integration simulation against working sources. Both hardware build modes are implemented using the existing FrontPanel resources and copied MIG configuration. `frontpanel_0` and `mig_7series_0` are generated vendor IP, not missing student-written modules to recreate.

Actual board builds remain blocked by missing `xc7a75tfgg484-1` device support, checked by `python build.py --check`. The Windows FrontPanel Python SDK also needs installation before host hardware access. Simulations and synthetic analysis run independently of these prerequisites; they cannot establish physical timing, measured eye opening, USB throughput or camera characterization.

Study **lane reception -> word alignment -> eye calibration -> frame formatting -> existing transport**. The implementation notes distinguish implemented source and simulation evidence from the remaining board build and physical measurements.
