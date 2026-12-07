# Lab 9 learning notes

This is our living explanation of the RTL we implement. Update the relevant section when the code changes, and record what has actually been verified. Paths are relative so the links work on GitHub.

## Progress

| Part | Implementation | Verification |
| --- | --- | --- |
| Milestone 1: [CMV300_Ctrl.v](hdl/CMV300_Ctrl.v) | Startup, reset/shutdown, status, and request pulses implemented | Focused startup, reset, shutdown, and pulse tests passed; hardware checks pending |
| Milestone 1: [CMV300_Spi.v](hdl/CMV300_Spi.v) | Complete: reads/writes, bursts, reset, completion, and <=10 MHz clock | Focused behavioral simulation passed; hardware checks pending |
| Milestone 2: clock experiment | FPGA support ready; supplied Python `test` command implements the ordered experiment | Supplied simulation scenarios 4-6 passed; physical-board readings/demo pending |
| Milestone 3: [CMV300_Counters.v](hdl/CMV300_Counters.v) | Counters, masks, frame detection, and CDC implemented | Focused test: 13 checks passed; full camera test: 45 checks passed; synthesis blocked by unavailable target part; hardware pending |

**Implementation complete does not mean milestone complete.** Milestone 1 also needs SPI, register read/write/reset checks, temperature readback, and a scope capture.

## Milestone 1: camera controller

### What this module does

We built a **five-state clock/reset sequencer plus two pulse generators**.

The sequencer enables the camera clock, holds reset for the required time, releases reset, waits again, and reports that SPI access is allowed. The pulse generators translate host triggers into bounded pulses on the camera's frame-request and external-exposure pins.

The camera already contains an SPI slave. Entering `READY` does not create or enable a new slave implementation; it means the camera has completed the startup sequence required before the FPGA master may communicate with it. The SPI master itself belongs in a separate module.

### Signals and their roles

| Signal | Direction | Meaning |
| --- | --- | --- |
| `clk` | Input | 100.8 MHz controller clock (`okClk`); clocks all logic in this module |
| `cam_enable` | Input | Host wants the camera running; this module does not generate this signal |
| `cam_reset` | Input | Host requests a full camera reset sequence |
| `clk_locked` | Input | FPGA clock generator is locked; this is not camera PLL lock status |
| `clk_en` | Output | Enables forwarding the already-generated 25 MHz clock to camera `CLK_IN` |
| `sys_res_n` | Output | Active-low camera reset: 0 asserts reset, 1 releases it |
| `sensor_ready` | Output | Startup completed; the host may issue SPI commands |
| `state` | Output | Actual internal state code, visible to the host for debugging |
| `frame_req_in` / `frame_req` | Input / output | Host trigger / timed camera frame-request pulse |
| `t_exp_in` / `t_exp1` | Input / output | Host trigger / timed camera external-exposure pulse |

**Do not confuse the clocks.** This controller runs at 100.8 MHz. It enables a different, 25 MHz camera clock through the supplied wrapper; it does not generate that waveform itself.

### The five states

| Code | State | `clk_en` | `sys_res_n` | `sensor_ready` | Purpose |
| --- | --- | --- | --- | --- | --- |
| 0 | `OFF` | 0 | 0 | 0 | Clock stopped; camera held in reset |
| 1 | `CLK_ON` | 1 | 0 | 0 | Clock running; wait before releasing reset |
| 2 | `RES_WAIT` | 1 | 1 | 0 | Reset released; wait before allowing SPI |
| 3 | `READY` | 1 | 1 | 1 | Startup complete; hold operating conditions |
| 4 | `RES_LOW` | 1 | 0 | 0 | Reset asserted; keep clock enabled through shutdown delay |

At the end of `RES_LOW`, the controller disables the clock and enters `OFF` on the same controller edge.

```mermaid
stateDiagram-v2
    [*] --> OFF
    OFF --> CLK_ON: enabled, locked, no reset request
    CLK_ON --> RES_WAIT: T_WAIT elapsed; release reset
    RES_WAIT --> READY: T_WAIT elapsed
    CLK_ON --> RES_LOW: disable / reset / unlock
    RES_WAIT --> RES_LOW: disable / reset / unlock
    READY --> RES_LOW: disable / reset / unlock
    RES_LOW --> OFF: T_WAIT elapsed; stop clock
```

### Startup, step by step

1. In `OFF`, hold `clk_en=0` and `sys_res_n=0`.
2. Check `cam_enable && clk_locked && !cam_reset`.
3. When true, set `clk_en=1` and enter `CLK_ON`. The camera clock begins through the supplied wrapper.
4. Count `T_WAIT` controller cycles with reset still asserted.
5. Set `sys_res_n=1`, clear the counter, and enter `RES_WAIT`.
6. Count another `T_WAIT` cycles with reset released.
7. Enter `READY`; the state comparison makes `sensor_ready=1`.

```text
                  first wait          second wait
clk_en        ____|--------------------------------
sys_res_n     __________________|------------------
sensor_ready  __________________________________|--
state          OFF   CLK_ON         RES_WAIT    READY
```

Both waits use one `wait_count` register because they happen sequentially. We clear it at each boundary. With the supplied values:

```text
T_WAIT = 2016 cycles
2016 / 100.8 MHz = 20 microseconds per wait
```

The lab minimum is 1 microsecond per step. The supplied 20-microsecond wait gives margin, including the wrapper's clock-forwarding delay. We compare against `T_WAIT - 1` because the counter starts at zero.

### Reset and shutdown

In `CLK_ON`, `RES_WAIT`, or `READY`, this condition overrides normal progression:

```verilog
!cam_enable || cam_reset || !clk_locked
```

We immediately assert reset (`sys_res_n=0`), keep `clk_en=1`, clear the wait counter, and enter `RES_LOW`. Leaving `READY` also drops `sensor_ready`.

```text
Assert camera reset -> keep clock enabled for T_WAIT -> stop clock -> OFF
```

The clock must remain enabled during reset; dropping it immediately with `cam_enable` would skip the required shutdown interval. A falling camera reset restores its registers to their defaults, so the host must upload configuration again afterward.

**Why exclude `RES_LOW` from the override condition?** A disable or loss of lock may last many cycles. If it cleared the counter on every cycle, the shutdown delay would never finish. Once in `RES_LOW`, the timer is allowed to complete.

In `OFF`, the normal startup condition is checked again. If still enabled and locked, with reset no longer requested, the camera restarts. Otherwise it stays off. A brief `cam_reset` pulse therefore causes a complete reset-and-restart sequence.

On actual loss of clock lock, `clk_en=1` requests continued clock forwarding; it cannot guarantee a healthy physical clock from an unlocked generator.

### Status outputs and what READY does not mean

We replaced the stub's constant-zero assignments with:

```verilog
assign sensor_ready = (current_state == READY);
assign state        = current_state;
```

The host now sees the actual sequencer status rather than a permanently inactive placeholder. There must be only one assignment driving each of these wires; remove the old constant assignments when replacing them.

`sensor_ready` means **SPI access is allowed**, not that the camera is fully configured for frames. The host still needs to upload register settings and wait for the camera PLL to settle before requesting a frame. The supplied wrapper does not physically gate SPI go with `sensor_ready`; the host/testbench must obey it.

### Request pulse generation

The second clocked block implements two independent channels:

```text
frame_req_in -> rising-edge detection -> timed pulse -> frame_req
t_exp_in     -> rising-edge detection -> timed pulse -> t_exp1
```

Each channel stores the input's previous sampled value:

```verilog
wire frame_rise = frame_req_in && !frame_req_prev;
wire exp_rise   = t_exp_in && !t_exp_prev;
```

When ready and otherwise operational, a new rising edge starts a pulse. The output rises immediately on the acceptance edge, and its countdown is loaded with `T_REQ - 1`. The output remains high for a total of `T_REQ` controller cycles, then goes low.

```text
frame_req_in  ____|--------------------------------|____
frame_req     ____|--------|____________________________
                  T_REQ cycles
```

The requirement is at least four camera clock periods:

```text
4 x (1 / 25 MHz) = 160 ns minimum
T_REQ = 32 controller cycles
32 / 100.8 MHz = approximately 317.46 ns
```

A held input therefore produces one bounded pulse. It must go low and rise again to produce another edge. A sustained camera FRAME_REQ output could repeatedly request frame sequences, which is why direct input-to-output wiring is incorrect.

One frame-request pulse requests the camera's configured `Number_frames`; it does not necessarily mean one image if that register is greater than one.

### Deliberate pulse behavior

- `frame_remaining` and `exp_remaining` are independent so both channels can operate at once.
- Requests outside `READY` are discarded, not queued.
- New rising edges during an active pulse are ignored; they do not stretch or queue a pulse.
- Reset, disable, or unlock cancels both outputs and clears both pulse timers, even if a pulse is in progress.
- Input history is tracked outside `READY` too. An input held high throughout startup or reset does not become a surprise new request afterward.
- Because the clocked logic evaluates the current state before updates, a request edge sampled on the same edge that enters `READY` is not accepted. Host requests should follow observed readiness.

### How the file is organized

1. **Frozen module parameters and ports:** preserved from the starter.
2. **Named state codes:** `OFF`, `CLK_ON`, `RES_WAIT`, `READY`, `RES_LOW`.
3. **State and wait counter:** `current_state`, `wait_count`.
4. **Trigger histories and pulse counters:** the four registers supporting the independent pulse generators.
5. **Initialization:** known inactive outputs, OFF state, zero timers/history. This module has no separate `rst` input.
6. **First clocked block:** startup and reset/shutdown state machine; owns `clk_en` and `sys_res_n` during operation.
7. **Second clocked block:** input history and pulse timing; owns `frame_req` and `t_exp1` during operation.
8. **Continuous assignments:** expose actual state and readiness.

An empty `READY` case means the registered clock/reset outputs retain their established values. The pulse block still runs, and the reset-priority logic can still leave READY.

### What changed from the starter

The starter held every output inactive forever. We replaced that body with state transitions, timing counters, reset priority, and pulse generators. The interface and supplied parameter defaults stayed unchanged.

Declarations grouped under one `localparam` use commas between entries and a semicolon after the last entry. Constant stub assignments must be replaced, not retained alongside the new assignments.

### Verification and remaining work

- The implementation has passed Vivado `xvlog` compilation. Compilation checks syntax and language usage; it does not prove sequencing or pulse widths.
- Focused behavioral simulation passes camera startup, reset/register-default restoration, simultaneous 32-cycle frame/exposure pulses, independent exposure triggering, cancellation during reset, held input across reset, persistent disable, unlock during CLK_ON, and reset during RES_WAIT.
- Vivado 2022.2 was found under `C:/Xilinx/Vivado/2022.2`. The normal lab runner cannot locate a Windows `xsim` launcher, but `xelab -a -R` successfully builds and runs standalone simulations. No Vivado installation files or given build script were changed.
- Relevant supplied checks include scenario 1 for startup, scenario 3 for register restoration after camera reset (also needs SPI), and scenario 12 for held frame requests and pulse width.
- These controller edge cases are now included in the focused testbench. This is directed behavioral coverage, not an exhaustive proof or hardware verification.
- The full lab suite will still need SPI, counters, and the earlier I2C implementation. Do not expect all checks to pass from this controller alone.

### If the editor and disk look different

The file to edit is [hdl/CMV300_Ctrl.v](hdl/CMV300_Ctrl.v). Search for `RES_LOW:` or `frame_remaining` to find the implementation. If the editor still shows the short starter body, check the tab's full path and whether it has unsaved changes. Compare or preserve that buffer before reloading the saved file; saving a stale buffer can overwrite newer disk edits.

### References

- [Interface contract](INTERFACE.md), section 1.
- [CMV300 datasheet](datasheets/CMV300.pdf), sections 3.7-3.8, Figures 4-6 for startup/reset.
- [Subsystem wiring](hdl/CMV300_Subsystem.v) for clock forwarding and status connections.
- [Lab testbench](sim/tb_lab9.v) for named acceptance checks.
- The course milestone handout, Milestone 1, for demonstration requirements.

## Milestone 1: SPI master

### What this module does

[CMV300_Spi.v](hdl/CMV300_Spi.v) translates a parallel host command into a serial camera register transaction. The FPGA is the master: it generates select, clock, and outgoing bits. The camera already implements the slave and returns register data on SPI_OUT.

The driver does not know the meaning of a PLL, exposure, or temperature register. Python chooses the address and value. The controller must finish startup before the host launches SPI; the SPI module itself has no `sensor_ready` input.

### Inputs, outputs, and command acceptance

| Signal | Meaning |
| --- | --- |
| `clk` | 100.8 MHz okClk; clocks all driver logic |
| `rst` | Synchronous abort/reset, with priority over all transaction activity |
| `go` | One-cycle request; accepted only in IDLE, ignored while busy |
| `wr` | 1 = write, 0 = read |
| `addr` | Seven-bit camera register address |
| `wr_data` | Byte to write; repeated for each frame of a burst write |
| `burst` | Extra frames: 0, 1, 2, 3 means 1, 2, 3, 4 total frames |
| `busy` | High from acceptance through completion |
| `done` | High for one controller cycle on successful completion; no pulse on abort |
| `rd_data` | Completed read bytes, first byte in bits 7:0; zero for writes |
| `SPI_EN` | Active-high camera select |
| `SPI_CLK` | Generated serial clock; idle low |
| `SPI_IN` | FPGA output entering the camera (MOSI) |
| `SPI_OUT` | Camera output sampled by the FPGA (MISO) |

On acceptance we latch `wr`, `addr`, `wr_data`, and `burst`, clear receive state and the previous result, assert busy/select, and preload the control bit. Later changes to host inputs cannot change the accepted job.

The complete outgoing frame is:

```verilog
tx_word <= {wr, addr, wr_data};
```

```text
bit 15        bits 14:8       bits 7:0
read/write    address        data
```

For example, writing decimal 100 to register 1 sends `1 | 0000001 | 01100100`, or `16'h8164`, MSB first. On reads, the outgoing data bits are dummy bits; the answer arrives on the separate SPI_OUT wire. There is no ACK bit in this protocol: verify a write by reading back the register.

### The four transaction states

| State | Behavior |
| --- | --- |
| `IDLE` | Keep bus inactive; accept and latch a command when go is high |
| `SETUP` | Wait half a serial period with select high and the control bit stable, then generate the first rising edge |
| `TRANSFER` | Alternate falling/rising edges, send bits, collect read data, and continue burst frames |
| `FINISH` | Complete select hold time, publish the result, drop busy/select, and pulse done |

```mermaid
stateDiagram-v2
    [*] --> IDLE
    IDLE --> SETUP: go; latch command and assert select
    SETUP --> TRANSFER: half-period elapsed; first rising edge
    TRANSFER --> TRANSFER: more bits or another burst frame
    TRANSFER --> FINISH: last frame's final falling edge
    FINISH --> IDLE: hold time elapsed; publish result and done
```

Synchronous `rst` returns any state to IDLE and clears bus outputs, busy/done, results, timers, and command state. Abort does not undo camera writes that have already happened; resetting the camera registers requires the controller's camera-reset sequence.

### Clock timing and the starter's frequency mismatch

The milestone requires SPI at 10 MHz or below. The supplied wrapper passes `HALF=5`, but `100.8 MHz / (2 * 5) = 10.08 MHz`, slightly above the requirement.

We preserve the port list, the HALF parameter, and given wrapper/testbench files. Inside the student SPI module we enforce:

```verilog
localparam integer SPI_HALF = (HALF < 6) ? 6 : HALF;
```

At the specified 100.8 MHz controller clock, the effective minimum is six cycles per half-period:

```text
Half-period: 6 / 100.8 MHz = about 59.52 ns
Period:     12 / 100.8 MHz = about 119.05 ns
SPI rate:   8.4 MHz
```

Larger HALF values still slow the bus. Values below six are clamped, so HALF is a requested duration rather than an exact duration in that range. This minimum assumes the project's specified okClk frequency; reconsider it if that frequency changes.

`half_count` measures controller cycles and resets at each SPI transition. All logic remains in `always @(posedge clk)`; SPI_CLK is an output register, not a separate internal clock domain.

### Setup: present the first bit before sampling

On acceptance, SPI_EN rises, SPI_IN receives `wr`, SPI_CLK stays low, and half_count is cleared. After SPI_HALF complete controller cycles, SETUP raises SPI_CLK. The camera samples the control bit on that first rising edge.

We preload from input `wr`, not from `tx_word[15]`, because tx_word is being loaded on the same acceptance edge. Its old value would still be used by another nonblocking assignment on that edge.

### Transmit: falling edges prepare, rising edges sample

`bit_index` starts at 15 and identifies the bit currently presented on MOSI. tx_word remains unchanged during a frame; indexed selection chooses each successive bit.

- If SPI_CLK is high when the half-period expires, lower it. Unless this is the final bit, decrement bit_index and put the next bit on SPI_IN.
- If SPI_CLK is low, raise it without changing SPI_IN. The camera samples the stable bit.

```text
Rising 1 (SETUP): camera samples control bit 15
Falling 1:        present A6 (bit 14)
Rising 2:        camera samples A6
...              A5 through A0
Falling 8:        present D7 (bit 7)
Rising 9:        camera samples D7
...              D6 through D0
Rising 16:       camera samples D0 (bit 0)
Falling 16:      required final falling edge; next frame or FINISH
```

We branch separately at bit_index zero so it never underflows. The final falling edge is included because the datasheet requires it to commit a write. A model passing a write is not a reason to omit that physical requirement.

### Readback: collect exactly the data bits

The camera launches MISO on falling edges. We sample it on the following rising edges, giving it roughly half a serial period to settle. We only collect it when `wr_latched=0` and `bit_index <= 7`: rising edges 9 through 16. Header bits are not read data.

Instead of shifting a byte and copying a potentially stale shift register on the final edge, we write the incoming bit directly into its final position in an internal 32-bit result:

```verilog
rx_data[{frame_index, bit_index[2:0]}] <= SPI_OUT;
```

The concatenation is a five-bit index equal to `8 * frame_index + bit_index` for data bits:

| Frame index | Destination byte |
| --- | --- |
| 0 | rx_data[7:0] |
| 1 | rx_data[15:8] |
| 2 | rx_data[23:16] |
| 3 | rx_data[31:24] |

`rx_data` starts at zero on each job, so unused bytes stay zero. FINISH copies it into public rd_data only after all bits are captured. There is no same-edge last-bit/copy hazard, and the host sees a completed result. rd_data stays stable until a new job or reset clears it.

**Bit order and byte order differ:** each byte travels MSB first, but increasing register addresses fill increasing byte positions. Registers 1 and 2 return `E8` then `01`; rd_data becomes `000001E8`, or 488.

### Bursts: repeat full frames without deselecting

`frame_index` starts at zero. On the falling edge after bit zero:

- If frame_index is less than the latched burst count, another frame is required.
- Increment the frame index and seven-bit address.
- Build a new word from the saved write/read bit, new address, and saved write byte.
- Put the next control bit on SPI_IN and reset bit_index to 15.
- Remain in TRANSFER with SPI_EN continuously high.

The next rising edge arrives one normal half-period later and samples the next control bit. Every burst frame has a fresh control/address header; the camera is not assumed to auto-increment an address after one header. Seven-bit address arithmetic wraps 127 to 0.

Burst writes repeat the same byte. To write different bytes to adjacent registers, issue separate commands. Burst reads pack different returned bytes into rd_data.

The temperature acceptance check uses a two-frame read starting at 78 (`burst=1`). The supplied model returns `64` then `14`, giving `rd_data=00001464`, decimal 5220. Real hardware varies with temperature; 5220 is a model value, not a universal real-camera constant.

### FINISH: the final edge is not yet completion

After the last sampled bit, we wait one half-period and generate the last falling edge. FINISH waits another half-period before lowering SPI_EN. Thus select remains high for a full serial period after the last rising sample edge, as the datasheet requires.

On completion:

```text
SPI_CLK remains low
SPI_EN goes low
busy goes low
rd_data receives the completed rx_data
done goes high for one okClk cycle
state returns to IDLE
```

The default assignment `done <= 0` clears it on the next controller edge. New go pulses while busy, including on the completion edge, are not queued. The host should issue the next request after completion/idle.

### What was added in the final step

1. A frame index and internal receive result.
2. Rising-edge MISO capture during only the eight data-bit positions.
3. Sequential full-frame bursts with continuous select.
4. Correct final select hold, completed result publication, and a one-cycle done pulse.
5. A minimum divider duration to satisfy the milestone's frequency limit.

### Verification

The focused testbench [tb_spi_milestone1.v](sim/tb_spi_milestone1.v) exercises the real controller and SPI RTL against the supplied, unchanged camera model. It checks defaults, combined row count, temperature, write/read/reset, all four burst lengths, distinct-byte packing, unused-byte clearing, address wrap, busy-input isolation, synchronous abort, and select/clock timing. Final test outcomes are recorded in the progress table and verification notes below.

**Focused simulation result: ALL PASS.** The timing monitor verifies at least six okClk periods per SPI half-period, equal rising/falling edge counts, and a full-period select hold after the last rising edge. Abort is tested in SETUP, TRANSFER, and FINISH; normal reads succeed after each abort. The camera model reports no startup violations in this focused test.

**Supplied-suite results (updated after Milestone 3, 2026-11-06):** the unchanged `tb_lab9.v` now passes all 45 checks across scenarios 1-13 with the completed counters. The earlier run during SPI work stopped at scenario 9 and had geometry failures from the then-unimplemented counters; that camera-test result is superseded. The separate I2C testbench previously finished with 11 failures because `I2C_Transmit.v` remains a stub; restore your earlier-lab implementation. Camera tests passing does not mean the all-module test wrapper or hardware demonstration is complete.

To reproduce the focused simulation in PowerShell, start in `SensorBoard_CMV300` (adjust the Vivado location if needed):

```powershell
$vivadoBin = 'C:/Xilinx/Vivado/2022.2/bin'
New-Item -ItemType Directory -Force build/milestone1 | Out-Null
Push-Location build/milestone1
try {
    & "$vivadoBin/xvlog.bat" ../../hdl/CMV300_Ctrl.v ../../hdl/CMV300_Spi.v ../../sim/cmv300_model.v
    if ($LASTEXITCODE -ne 0) { throw 'RTL compilation failed' }
    & "$vivadoBin/xvlog.bat" -sv ../../sim/tb_spi_milestone1.v
    if ($LASTEXITCODE -ne 0) { throw 'Testbench compilation failed' }
    & "$vivadoBin/xelab.bat" -a -R -top tb_spi_milestone1 -snapshot tb_spi_m1
    if ($LASTEXITCODE -ne 0) { throw 'Simulation failed' }
} finally {
    Pop-Location
}
```

Look for `RESULT: ALL PASS - Milestone 1 SPI/controller integration`; do not rely only on compilation success. The original `python build.py --sim` remains the lab's normal all-module entry point on installations with a working xsim launcher.

Hardware register readback, actual pin timing/scope capture, and the temperature warming trend remain separate milestone demonstrations. Simulation does not prove board wiring or electrical timing.

### References

- [CMV300 datasheet](datasheets/CMV300.pdf), section 3.9, Figures 7-9; section 2.7 for temperature.
- [Interface contract](INTERFACE.md), sections 2 and 4.
- [Camera model](sim/cmv300_model.v) and [supplied lab testbench](sim/tb_lab9.v).
- [Host API](python/cmv300.py) for command packing and read-result extraction.


## Milestone 2: the clock and PLL errata

### Objective and implementation status

Prove that the camera's output clock is actually correct by measuring it, rather than assuming that successful SPI communication means the entire camera is configured correctly.

**No new RTL module is required.** Our completed controller starts the camera; our SPI master writes its registers; the supplied [CMV300_Meters.v](hdl/CMV300_Meters.v) measures CLK_OUT. The supplied [cmv300.py](python/cmv300.py) `test` command already performs the three conditions in order. This support is ready and simulation-tested. Building/loading our current bitstream, physical-board measurements, and the TA demonstration remain.

### Keep the four clocks distinct

| Clock | Role |
| --- | --- |
| okClk / `clk`, 100.8 MHz | FPGA control/SPI logic and the independent meter window |
| Camera CLK_IN, 25 MHz | Master clock forwarded from the FPGA to the camera |
| SPI_CLK, 8.4 MHz with our minimum divider | Clocks serial configuration transactions |
| Camera CLK_OUT | Returned camera clock being measured; expected 25 MHz after proper configuration |

Register communication uses SPI_CLK. A working SPI read does not establish that CLK_OUT has the correct frequency. Likewise, `clk_locked` reports the FPGA clock generator's lock, not the camera PLL's frequency or settling status.

### The ordered experiment

Run these conditions from one script, beginning from a camera reset. Register numbers and values below are decimal.

| Step | Action | Expected cycles per 1 ms | Meaning |
| --- | --- | --- | --- |
| 1 | Start/reset camera; leave register 69 at reset value 0 | 0 | Output clock is not routed to its pin yet |
| 2 | Write register 69 = 9; leave register 83 = 155 | About 36,700 | Output is enabled, but the lab setup's default PLL band produces the wrong frequency |
| 3 | Write register 83 = 251; keep register 69 = 9 | 25,000 +/-16 | Correct PLL configuration for the lab's 25 MHz input |

The count is available at WireOut `0x27`, exposed by `cam.clk_out_per_ms()`. Divide cycles/ms by 1000 to obtain MHz: 25,000 cycles/ms = 25 MHz.

After configuration changes, let the clock settle and allow a fresh complete meter window. The supplied test waits 5 ms after each write changing the measured condition. A reading immediately after a write can be stale or include a window spanning both conditions.

Do not call `configure()` before collecting the first two readings: it writes the corrected register settings and hides the deliberately wrong configuration. The `clk` CLI command calls configure(), so it is a final-frequency check, not the complete three-stage demonstration.

### Existing Python command

From the `SensorBoard_CMV300` project folder, with the board attached, FrontPanel's Python API available, and the intended bitstream built:

```powershell
python python/cmv300.py bitfile/SensorBoard_Top.bit test
```

This command loads the specified bitstream through FrontPanel. Make sure it is a build containing our current RTL, not merely the shipped reference bitstream. We have not built or programmed our current RTL as part of the simulation work.

The existing test powers up and resets the camera, prints the initial zero clock reading, performs register checks, resets again, writes 69=9 and reads the wrong-band frequency, then writes 83=251 and reads the corrected frequency. It also reads the camera's SPI temperature registers. No I2C sensor is needed for this experiment.

**Read the actual printed numbers.** The current script's PASS flag checks the final frequency and selected register tests, but does not enforce an acceptance range for the first zero or the intermediate wrong-band reading. Its PASS message alone is not evidence for all three Milestone 2 conditions.

### Why the PLL setting matters

A PLL generates internal clocks from a reference clock. Its operating-range setting must suit the input frequency. In this lab, the reset value 155 produces an output around 36.7 MHz; writing 251 produces the desired 25 MHz. The device can still answer SPI commands while its output clock is wrong, so the independent frequency measurement exposes a problem that basic register communication does not.

The bundled CMV300 datasheet is v2.1, and its PLL range table differs from the lab's stated ranges. Its generic register table also recommends 187 for a different reference setup. For this assignment, use the explicit measured acceptance sequence above, not a generic table recommendation detached from the board configuration. The bundled datasheet's parallel-output section and register table both specify 69=9 for clock output.

### Explain the approximately 47% error precisely

```text
Frequency error = (36,700 - 25,000) / 25,000
                = 0.468 = 46.8%, approximately 47% high
```

If a sensor-cycle count is converted into time assuming 25 MHz when its actual clock is 36.7 MHz, the computed duration is 1.468 times the true duration. Conversely, a fixed number of cycles takes about 31.9% less time than its 25 MHz prediction. The percentage depends on which quantity and reference you are comparing.

The supplied frame-timing meter timestamps events using okClk-based microseconds. Its timebase does not become 47% miscalibrated simply because CLK_OUT is wrong. The milestone's 47% figure describes the frequency error and the error from using the assumed sensor timebase; it is not a universal error in every independently measured duration.

### Why the meter has a +/-16 tolerance

The supplied meter does not transfer a continuously changing multi-bit camera counter directly into the host clock domain. It:

1. Counts 16 CLK_OUT cycles and toggles a single bit.
2. Synchronizes that toggle into the okClk domain.
3. Counts toggle changes over 100800 okClk cycles, which is 1 ms.
4. Multiplies the count by 16 to report estimated CLK_OUT cycles/ms.

The result has 16-cycle granularity. Relative clock phase, synchronization delay, and the window boundary can place a toggle event in one measurement window or its neighbor. Thus 25,000 need not appear exactly: nearby multiples of 16, such as 24,992 or 25,008, are expected. The tolerance is primarily measurement granularity/boundary behavior, not a claim that the sensor itself jitters by 16 cycles.

### Evidence collected so far

The unchanged supplied camera testbench passed scenarios 4-6 with our controller and SPI master:

| Condition | Simulation reading | Status |
| --- | --- | --- |
| Register 69 still 0 | 0 | PASS |
| Register 69=9, register 83=155 | 36,704 | PASS |
| Register 69=9, register 83=251 | 24,992 | PASS |

These are behavioral-model results, not measurements taken from a physical board. The model deliberately implements the expected frequency behavior, so passing verifies our interaction with that model; the hardware experiment remains necessary.

### Hardware/demo record to fill in

| Item | Actual observation |
| --- | --- |
| Bitstream build/version tested | Pending |
| Before clock output enable | Pending |
| Output enabled, default PLL band | Pending |
| Corrected PLL band | Pending |
| Frequency error calculated from readings | Pending |
| Explanation of +/-16 and why SPI still works | Covered above; demonstrate verbally |

For an interview or TA explanation: "I used SPI to configure the camera, then checked the returned clock with an independent FPGA frequency meter. That separated successful register communication from correct sensor operation. The default PLL setting produced about 36.7 MHz; the corrected setting produced 25 MHz. The meter's divide-by-16 transfer explains its quantization. These conditions have passed simulation; physical-board verification is still pending."

### References

- [Clock meter implementation](hdl/CMV300_Meters.v), CLK_OUT meter section.
- [Python experiment](python/cmv300.py), `test` branch and `clk_out_per_ms()`.
- [Endpoint contract](INTERFACE.md), WireOut 0x27.
- [Supplied testbench](sim/tb_lab9.v), scenarios 4-6.
- Course milestone handout, Milestone 2, and [bundled datasheet](datasheets/CMV300.pdf), parallel output and PLL/register sections.

## Milestone 3: observe frames without storing an image

### Scope and status

We implemented [CMV300_Counters.v](hdl/CMV300_Counters.v). It measures the incoming camera video stream; it does not store or send an image. The given meters still measure frequency and frame timing. No top-level ports, supplied camera model, or supplied lab testbench were changed.

Milestone 3 also includes hardware measurements and deliberate failure demonstrations. RTL/simulation completion is not completion of those physical-board demonstrations. Verification results are recorded below.

### What the camera sends

| Signal | Meaning / use |
| --- | --- |
| `clk_cmv` / CLK_OUT | Camera-generated clock; observe data on its falling edge |
| `lval` | High during a row; a low-to-high transition starts a new row |
| `dval` | Qualifies a real pixel during a row |
| `d[9:0]` | Ten-bit pixel value; use only when LVAL and DVAL are both high |
| `clk` / okClk | Separate 100.8 MHz domain used by host-visible output registers |

```text
One row:       first 324 pixels | invalid slot | next 324 pixels
LVAL:          high               high           high
DVAL:          high               low            high
Pixel counter: increment          hold           increment
```

The mid-row DVAL-low slot is not a row boundary. It must neither increment nor reset the pixel counter. The supplied model also has a leading LVAL-high/DVAL-low slot; valid gating handles that naturally. The answer is 648 valid samples, not the number of cycles for which LVAL is high.

### Row and pixel counting

All observation happens in `always @(negedge clk_cmv)`. `lval_prev` stores the previous sampled LVAL; `line_rise = lval && !lval_prev` identifies a new row.

On a new row:

1. Increment the cumulative row counter, `total_rows`.
2. Start `row_pixels` at one if DVAL is already high, otherwise zero. This avoids losing a valid first pixel.
3. If no frame is active, start a frame with one row. Otherwise increment `frame_rows`.

On later samples in the same row, increment row_pixels only when `in_frame && lval && dval`. When LVAL falls, copy the finished count into `completed_row`. The last valid pixel was counted on the preceding sample, so it is included.

### How we recognize frame completion

There is no frame-valid input in this interface. The lab distinguishes a short row gap from a long frame gap:

- Between rows: LVAL low for one sensor cycle.
- Between frames: LVAL low for thousands of cycles.
- Threshold: `GAP=64` consecutive low samples, or 2.56 microseconds at 25 MHz.

`gap_count` resets whenever LVAL is high. While a frame is active, it increments on low samples. The 64th consecutive low sample completes the frame. We save its row count and masks and clear `in_frame`, so continuing idle time does not create repeated fake frames.

The next LVAL rise starts a fresh frame. `GAP` must remain longer than any legitimate inter-row gap and shorter than the inter-frame gap; it is an assumption about this sensor mode, not a general video standard.

### OR and AND masks

For each valid pixel, accumulate:

```verilog
running_or  <= running_or | d;
running_and <= running_and & d;
```

At frame start, the identities are zero for OR and `10'h3FF` for AND. If the first sample is valid, initialize both directly from that pixel. This prevents the first pixel from being excluded by competing initialization assignments.

The published masks describe the last completed frame. For the supplied ramp pattern:

```text
OR  = 0x3FF: every bit was 1 at least once
AND = 0x000: every bit was 0 at least once
```

An OR bit remaining zero is consistent with a line stuck low; an AND bit remaining one is consistent with a line stuck high. These masks establish observed bit activity, not comprehensive bus correctness: swapped data lines or some intermittent errors can still produce the expected masks. On hardware, scene/exposure also matters; saturated or uniformly dark data can produce non-ideal masks without a wiring fault. The lab asks for short- and long-exposure observations.

### Why clock-domain transfer needs more than wiring counters together

Sensor counters change on CLK_OUT, while FrontPanel reads registers clocked by okClk. Sampling a live multi-bit counter directly can capture different bits from different updates. Independently synchronizing every bit does not make a changing word coherent.

We use a stable-data mailbox:

```text
Sensor domain                         Host domain
finish frame / apply command
copy measurements into snapshot
toggle snapshot_req  ------------->  synchronize request through two flops
hold the whole snapshot              copy the stable payload into outputs
                     <-------------  acknowledge the consumed request
synchronize acknowledgment
mailbox can now be reused
```

Only the request and acknowledgment bits pass through synchronizer chains marked `ASYNC_REG`. The payload is a bundled stable bus, held from publication until the acknowledgment returns. The delayed request tells the receiver when to sample it. This is a one-entry mailbox, not a FIFO.

If another frame completes while the mailbox is occupied, `snapshot_dirty` records that newer measurements are waiting. Once free, the producer sends the latest values. If the host clock stalls through several frames, intermediate frame snapshots may be coalesced, but the cumulative count and latest completed metrics remain available. The interface promises the latest frame, not a queued history of every frame.

Host-visible row/pixel/mask results normally update together after frame completion. A clear/reset also causes a publication. There is no partially accumulated frame mask on the host interface.

The handshake protects functional coherence, but does not replace physical implementation checks. Review routed CDC paths and bundled-data settling margins before claiming hardware timing closure. The supplied XDC groups these clocks as asynchronous and uses nominal camera input delays; a passing behavioral simulation cannot verify metastability or electrical margins.

### Clear/reset must work even when CLK_OUT stops

The camera does not always emit CLK_OUT: it stops when clock output is disabled or the camera is reset. A one-okClk-cycle clear pulse could disappear before any sensor clock edge observes it.

The host therefore latches pending commands and holds a command mailbox until the sensor acknowledges it. Commands use a synchronized toggle, with stable command fields. Repeated pending clears/resets can coalesce; reset takes priority because it also clears frame state. New requests arriving while one command is in flight are retained for a later command.

| Command | Host action | Sensor action when delivered |
| --- | --- | --- |
| `clear` | Immediately show cumulative LVAL edges as zero | Reset cumulative row count; continue the current pixel/frame accumulation |
| `rst` | Immediately clear all published measurements | Clear row/frame/mask state and cumulative count; discard the partial frame |

A sustained rst level is also synchronized to the sensor so counting stays reset while it is seen high. The persistent reset command covers a short reset pulse while the sensor clock is absent.

If a row begins exactly when a clear is applied in the sensor domain, this implementation counts it as the first row after clear. In general, command application is delayed by clock-domain transfer, so issue clear before requesting the frame to be measured; it is not an instantaneous cross-domain barrier.

### Preventing an old snapshot from undoing a clear

A completed snapshot might already be traveling to the host when clear/reset arrives. Simply zeroing the output once would allow that stale snapshot to overwrite zero later.

Each new host clear/reset advances `wanted_epoch`, a 32-bit command-generation tag. Commands carry the tag; sensor snapshots carry the last applied tag. The host acknowledges every snapshot but only publishes one whose tag equals wanted_epoch. Old results are therefore discarded rather than resurrecting pre-clear counts. Multiple outstanding requests are coalesced to the latest tag. The tag is bookkeeping, not another clock or sensor register.

### Internal structure of the RTL

| Group | Main registers |
| --- | --- |
| Row/frame observation | lval_prev, in_frame, total_rows, row_pixels, frame_rows, gap_count |
| Pixel masks | running_or / running_and; completed_or / completed_and |
| Completed geometry | completed_row, completed_rows |
| Sensor-to-host mailbox | snapshot, snapshot_req/ack, synchronized control bits, snapshot_dirty |
| Host-to-sensor mailbox | command_req/ack, command_reset, pending_clear/reset, synchronized control bits |
| Stale-result rejection | wanted_epoch, command_epoch, applied_epoch, tag in snapshot |

We initialize these registers to known values, as in the other modules. Runtime reset does not arbitrarily reset the handshake toggles; doing so could manufacture a false transfer or lose an outstanding one. Reset is delivered as a command and invalidates older results through its tag.

### Host-facing values

| Endpoint | Relevant measurement |
| --- | --- |
| WireOut 0x25 | Low 16 bits: given meter's frame count; high 16 bits: low 16 bits of our cumulative LVAL count |
| WireOut 0x26 | Low 16 bits: last row pixels; high 16 bits: last frame rows |
| WireOut 0x2A | Bits 9:0 OR; bits 25:16 AND |
| WireOut 0x2B | Given meter: request to first LVAL, in microseconds |
| WireOut 0x2C | Given meter: readout duration, in microseconds |
| WireOut 0x29 | Given meter: successive frame-start period, in microseconds |

The module's cumulative count is 32 bits, but the existing endpoint exposes only its low 16 bits. Remember wraparound when using the host API for long runs. Values named last frame/last row persist until replaced or reset; they are not proof that a new request produced a frame. Check frame-count deltas and cleared cumulative edges when diagnosing a failed request.

### Milestone 3a: one frame from idle

Configure one frame per request and the default exposure. Clear counters, request once, and wait for completion. Compare:

| Quantity | Handout target |
| --- | --- |
| Cumulative row edges | 488 |
| Last row valid pixels | 648 |
| Rows in completed frame | 488 |
| Request to first LVAL | About 6.55 ms |
| First LVAL to last LVAL | About 12.69 ms |
| End-to-end latency | About 19.24 ms |

Exposure, frame-overhead time (FOT), and readout happen sequentially for the first frame requested from idle. The counters measure geometry; the supplied meters measure those time intervals independently.

### Milestone 3b: pipelining and the exposure knee

For multiple frames in one request, the next exposure overlaps current-frame readout:

```text
Single-frame latency: exposure + FOT + readout
Pipelined period:     FOT + max(exposure, readout)
```

Use at least two frames in one request to measure pipelined period. Repeating isolated one-frame host requests would introduce host delays and does not demonstrate sensor pipelining.

At default settings, compare about 19.24 ms with about 12.88 ms. The pipelined period is about 0.669 times the sequential duration (33% shorter); its reciprocal throughput is about 1.494 times as high (49% higher). These are two ways of describing the same ratio, not the same percentage.

Exposure register units in the lab model are 325 CLK_IN periods: 13 microseconds at 25 MHz. Registers 42/43/44 hold the 24-bit count, low byte first. Below the approximately 12.7 ms readout time, the period stays nearly flat. Above it, longer exposure lengthens the period. The knee is around Exp_time=976. Test below, near, and above it; the supplied sweep uses 1, 6, 12, 20, and 40 ms.

### Timing-model caveats before the hardware demo

The supplied model uses a scheduling readout of 650 cycles/row, but its emitted waveform takes 651 cycles/row. The testbench accounts for this: its readout target is 12707 microseconds and its default pipelined prediction is about 12902 microseconds. These are within the handout's 1% tolerance. The counter implementation does not hard-code either row duration.

More importantly, the testbench leaves register 58 at reset value 4, while Python configure() writes 44 as a recommended analog setting. The model computes FOT as `reg58 * 1220 * T_CLK_OUT`; in that model, 4 gives 0.1952 ms and 44 gives 2.1472 ms. Do not silently expect the same timing after different register configurations, or change the provided recommended hardware setting just to match a simulation constant. Record the register setting, compare against the correct prediction, and resolve the handout/configuration discrepancy with the TA for hardware acceptance.

The bundled datasheet also has a more detailed physical integration-time formula than the lab's simplified exposure-count conversion. Treat the lab/model timing predictions as scoped to their configuration.

### Milestone 3c: deliberate failures and what reveals them

| Experiment | Instrument to name before running | What to look for |
| --- | --- | --- |
| Clear register 69, then request a frame | CLK_OUT meter; frame-count delta | Clock count becomes zero after a fresh window; no newly observed frame |
| Set Number_frames (55/56) to zero, request | Frame-count delta and cleared LVAL edges | No new frame/row activity even though the clock can remain present |
| Request less than 1 ms after SPI upload | Frame count, geometry and timing; scope for actual request timing | A missing/malformed first frame may reveal insufficient PLL settling |

Reset or reconfigure between fault experiments so effects do not carry over. Clearing counters does not erase completed geometry/masks; reading the previous 488/648 after a failed request is not evidence of a new valid frame.

**The early-request experiment is not proved by the supplied simulation.** The camera model checks reset-to-SPI startup timing but does not implement a post-upload 1 ms PLL-lock failure. Also, Python/USB timing cannot reliably guarantee a pin-level interval under 1 ms merely by omitting a sleep. The existing configure() deliberately waits 2 ms. A controlled hardware attempt needs the actual SPI-upload-to-FRAME_REQ interval established (for example by scope observation); do not label a host-side timestamp as a measured pin interval. No hardware result has been invented for this case.

### Milestone 3d: mask measurements

Collect OR and AND at a short and a long exposure, one complete frame for each. Record hex values and scene conditions. The lab target is OR=0x3FF and AND=0x000. The simulation's full ramp frame deliberately exercises every bit; real-scene results require interpretation as described above.

### Existing hardware commands

From the project folder, after building the current RTL and connecting a board with the FrontPanel API available:

```powershell
python python/cmv300.py bitfile/SensorBoard_Top.bit geom
python python/cmv300.py bitfile/SensorBoard_Top.bit period
python python/cmv300.py bitfile/SensorBoard_Top.bit expsweep
python python/cmv300.py bitfile/SensorBoard_Top.bit masks
```

These supplied commands cover geometry, both timing regimes, the exposure sweep, and a mask measurement. They are not the entire demonstration: faults and two-exposure masks still require a controlled sequence. Each CLI invocation opens and programs the FPGA, so separate `write` and `masks` invocations should not be used to preserve an exposure setting. Use one CMV300 session for an experiment needing persistent configuration. For example, inside a script in the python folder:

```python
import time
from cmv300 import CMV300

with CMV300("bitfile/SensorBoard_Top.bit") as cam:  # run from project root
    cam.power_up()
    cam.configure()
    cam.spi_write16(55, 1)
    for exposure_ms in (1, 40):
        cam.set_exposure_ms(exposure_ms)
        time.sleep(0.005)
        cam.clear_counters()
        time.sleep(0.001)  # allow the clear command to cross clocks
        cam.frame_req()
        time.sleep(exposure_ms / 1000.0 + 0.05)
        print(exposure_ms, cam.geometry(), cam.pixel_masks())
```

This example is a hardware procedure, not a run already performed. Review the timing-configuration caveat above before comparing measured periods to the handout.

### Verification

The small [tb_cmv300_counters.v](sim/tb_cmv300_counters.v) test uses unrelated clocks with a host slower than the sensor and short synthetic frames. It verifies valid first/last pixels, invalid-slot exclusion, a GAP-1 inter-row pause, frame boundary handling, mask initialization, clear during a row, stopped-clock commands, a stalled host, and rejection of stale results. It passed all 13 directed checks.

The unchanged supplied `tb_lab9.v` completed all scenarios 1-13: **45 checks, zero failures, RESULT: ALL PASS**. This checks the controller/SPI/meters/counters together against the supplied camera model. Observed values include 488 rows, 648 valid pixels per row, 6539 us request latency, 12709 us readout, about 12904 us pipelined period at the default exposure, and OR/AND masks of 0x3FF/0x000. The full exposure sweep and held-request tests passed. These are model results, not physical camera measurements.

An out-of-context synthesis attempt used the project's specified `xc7a75tfgg484-1` target. Vivado 2022.2 returned `Device 21-436: No parts matched` followed by `Common 17-162: Invalid option value ... -part`. **Synthesis has not passed:** install the target device support or use a Vivado installation containing it, then synthesize and implement the project. No new bitstream or routed timing/CDC validation was produced. The shipped bitstream does not establish that our current RTL was tested on hardware.

The earlier I2C stub remains independent unfinished work; the provided all-module build/test wrapper includes it. Local run evidence is in `../tmp/pdfs/lab9_m3.log`, `../tmp/pdfs/counters_focus.log`, and `../tmp/pdfs/counters_synth.log` (scratch artifacts, not required source files).

To repeat the full camera simulation in an isolated working directory, compile `CMV300_Ctrl.v`, `CMV300_Spi.v`, `CMV300_Counters.v`, and `CMV300_Meters.v` from `hdl/`, plus `sim/cmv300_model.v`, using `xvlog.bat`. Compile `sim/tb_lab9.v` with `xvlog.bat -sv`, then run `xelab.bat -a -R -O3 -top tb_lab9 -snapshot tb_lab9_m3`. Require the final `RESULT: ALL PASS` message; a process exit code alone does not detect testbench assertion failures.

To reproduce the focused counter test, from the project folder in PowerShell:

```powershell
$vivadoBin = 'C:/Xilinx/Vivado/2022.2/bin'
New-Item -ItemType Directory -Force build/counters_test | Out-Null
Push-Location build/counters_test
try {
    & "$vivadoBin/xvlog.bat" ../../hdl/CMV300_Counters.v
    if ($LASTEXITCODE -ne 0) { throw 'RTL compilation failed' }
    & "$vivadoBin/xvlog.bat" -sv ../../sim/tb_cmv300_counters.v
    if ($LASTEXITCODE -ne 0) { throw 'Testbench compilation failed' }
    & "$vivadoBin/xelab.bat" -a -R -top tb_cmv300_counters -snapshot tb_counters_focus
    if ($LASTEXITCODE -ne 0) { throw 'Simulation failed' }
} finally { Pop-Location }
```

### Hardware evidence still to collect

| Demo item | Physical-board status |
| --- | --- |
| One-frame geometry and latency/readout | Pending |
| Pipelined period and sequential/pipelined ratio | Pending |
| Exposure sweep and knee | Pending |
| Register-69-disabled failure | Pending |
| Zero-frame-count failure | Pending |
| Verified early-request timing and resulting behavior | Pending |
| OR/AND masks at short and long exposure | Pending |
| Current bitstream, pin timing and routed CDC checks | Pending |

### Interview-level explanation

"I built an FPGA instrument for a camera stream without storing image data. The camera drives a parallel pixel bus with line-valid and data-valid signals. I counted valid samples on the falling camera-clock edge, identified frame completion by the longer line-invalid gap, and accumulated OR/AND masks to observe data-bit activity. Because the host reads from a different clock domain, I transferred stable result snapshots with a request/acknowledgment handshake. I also made clear/reset commands survive a stopped camera clock and rejected stale snapshots after clears. The timing meters distinguish first-frame latency from pipelined throughput. Simulation and synthesis results are recorded separately from hardware evidence."

### References

- [Counter interface](INTERFACE.md), section 3, and [counter RTL](hdl/CMV300_Counters.v).
- [Datasheet](datasheets/CMV300.pdf), section 4.2.1, Figures 26-27 for video validity; frame/exposure sections for timing.
- [Given timing meters](hdl/CMV300_Meters.v), [sensor model](sim/cmv300_model.v), and [lab testbench](sim/tb_lab9.v).
- [Host commands](python/cmv300.py) and the course Milestone 3 handout.
