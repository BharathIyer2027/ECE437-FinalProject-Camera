# Lab 9: FPGA testing handoff

## Start here on the lab computer

Clone https://github.com/shl1411/ECE437.git and open `lab_9` in Codex. Read this file and `LAB9_LEARNING_NOTES.md` before changing RTL. Codex is installed on the computer, not inside this repository.

Suggested first prompt: "Read FPGA_TESTING_HANDOFF.md and LAB9_LEARNING_NOTES.md. Help me check the FPGA toolchain and test this lab on the connected camera, explaining each step and recording actual results."

## Current status

- `hdl/CMV300_Ctrl.v`: startup/reset sequencing, status, and one-shot FRAME_REQ/T_EXP1 pulses implemented.
- `hdl/CMV300_Spi.v`: register reads/writes, 1-4 frame bursts, completion/reset behavior implemented. Effective half-period is clamped to at least six host clocks to stay below 10 MHz.
- `hdl/CMV300_Counters.v`: falling-edge sampling, valid-pixel/row counting, frame-gap detection, OR/AND masks, and coherent clock-domain handshakes implemented.
- Supplied camera test `sim/tb_lab9.v`: all 45 checks passed, zero failures, on 2026-11-06. Focused counters test: 13 checks passed. Focused controller/SPI test also passed.
- No physical camera measurements have been collected for our RTL. No new bitstream has been built from it.
- Synthesis with local Vivado 2022.2 failed because it could not find `xc7a75tfgg484-1`. Use an installation with Artix-7 device support. The supplied build script says it was verified with Vivado 2024.1.
- `hdl/I2C_Transmit.v` is still the supplied stub; the separate I2C test previously failed 11 checks. Bring the earlier lab's working implementation if testing I2C. Camera SPI temperature readback is separate from the board's I2C temperature sensor.

## Files and rules

Read `INTERFACE.md` for frozen ports/endpoints and `CLAUDE.md` for package guidance. Preserve the given wrapper and meters. This lab measures the pixel stream; it does not store images. Keep explanations and hardware evidence in `LAB9_LEARNING_NOTES.md`.

The included `bitfile/SensorBoard_Top.bit` is the **supplied reference**, not a build of our edited modules. Preserve a copy before running the build, which replaces that path. A reference-bitstream pass establishes a baseline, not proof that our RTL works.

## Testing order

Run commands from `lab_9` unless stated otherwise.

1. Confirm the physical board is the expected XEM7310-A75 and check camera cabling/power against the supplied board documentation. Confirm Vivado can find `xc7a75tfgg484-1` and that its `bin` directory is on PATH.
2. Install the appropriate Opal Kelly FrontPanel drivers and Python API for the lab computer. The bundled API binaries are macOS binaries; Windows needs its own matching Python/native API. `OK_API_PATH` can point to the installed API directory. Inspect `python/fp_api.py` if import fails; do not try to install an unrelated PyPI package named `ok`.
3. Preserve the reference bitstream, then run the supplied smoke test against that copy:

   ```powershell
   Copy-Item bitfile/SensorBoard_Top.bit bitfile/SensorBoard_reference.bit
   python python/smoke_test.py bitfile/SensorBoard_reference.bit
   ```

   Do not overwrite an existing preserved reference with a later student build. Record design ID, READY, SPI reset/read/write, clock, and geometry results. A baseline failure needs diagnosis before blaming student RTL.
4. Review simulations. `python build.py --sim` invokes both camera and I2C suites, so the existing I2C stub prevents an all-suite pass. See the learning notes for standalone camera/counter simulation commands and the `xelab -a -R` fallback used locally when the `xsim` launcher was absent. Require the final testbench PASS message, not just a process exit code.
5. Build our current RTL with `python build.py`. Check synthesis/implementation logs, constraints, timing, and clock-domain crossings before treating the bitstream as validated. Do not substitute the reference bitstream if the build fails.
6. Run `python python/smoke_test.py bitfile/SensorBoard_Top.bit` against the newly built design. Then use the commands below for milestone experiments.

   ```powershell
   python python/cmv300.py bitfile/SensorBoard_Top.bit test
   python python/cmv300.py bitfile/SensorBoard_Top.bit temp
   python python/cmv300.py bitfile/SensorBoard_Top.bit geom
   python python/cmv300.py bitfile/SensorBoard_Top.bit period
   python python/cmv300.py bitfile/SensorBoard_Top.bit expsweep
   python python/cmv300.py bitfile/SensorBoard_Top.bit masks
   ```

7. Collect the required oscilloscope captures, failure demonstrations, and short/long-exposure masks. Each CLI invocation reprograms the FPGA; experiments requiring persistent configuration must use one Python session. Record settings, bitstream provenance, measurements, and screenshots in the learning notes.

## Expected results and caveats

- Camera clock experiment: no returned clock before configuration, approximately 36,700 cycles/ms in the wrong PLL band, then 25,000 +/- 16 cycles/ms with the required registers.
- Geometry: 488 rows and 648 valid pixels per row. The mid-row DVAL-low slot must neither count nor restart the pixel counter.
- Ramp-model masks: OR=0x3FF, AND=0x000. Real-scene masks depend on illumination/exposure and do not alone prove all image data is correct.
- Distinguish one-frame latency from pipelined frame period. See the Milestone 3 notes for exposure/readout overlap and the exposure sweep.
- Important timing mismatch: supplied Python configuration writes register 58 to 44, while the simulation uses default 4. The model ties this value to frame overhead. Review the notes and intended hardware configuration with the TA before comparing numeric timings; do not blindly change analog configuration to match a simulation number.
- The supplied model does not establish the early post-upload PLL-lock failure demonstration. That requires actual hardware timing evidence.
- Counter clear preserves completed geometry/masks. A stale completed result does not prove that a new frame arrived; inspect count changes too.
- Pending: complete hardware demonstrations, target-device synthesis/implementation, routed timing/CDC validation, and earlier-lab I2C restoration where required.
