# Lab 10: FPGA testing handoff

## Current status

The student packer is implemented; both RTL simulations pass. Offline host tests
check exact pixel patterns, sequence wrap, short USB reads, image output and
failure reporting. Archived output is in `verification/`.

No Lab 10 bitstream has been built here and no physical camera results have
been collected. Local Vivado 2022.2 lacks `xc7a75tfgg484-1`; preflight detects
that before touching a generated project. Simulations use an AXI RAM model,
so they do not establish physical DDR3 calibration or routed timing.

The supplied integration test covers up to 244 rows. The focused packer test
checks all 79,056 entries of a 648 x 488 frame. Neither substitutes for the
Milestone 2 demonstration of at least 30 full-size frames on hardware.

## Pull, check and build

At the root of the existing ECE437 checkout on the lab computer:

```text
git status --short
git pull --ff-only
cd lab_10
python -m pip install -r python/requirements.txt
python build.py --check
python build.py --sim
python build.py
python lab10_host.py doctor
```

Preserve existing lab-computer edits if Git reports conflicts. Use the same
Python interpreter and native FrontPanel API that worked for Lab 9. If needed,
set `OK_API_PATH` to the installed directory containing `ok.py` and its matching
native extension; do not install an unrelated PyPI package named `ok`.

Use Vivado with Artix-7 `xc7a75tfgg484-1` support. Put its `bin` directory on PATH
or pass, for example, `--vivado-root C:/Xilinx/Vivado/2024.1` to `build.py`, using
the actual installation path. Linux users can source `settings64.sh` first.
On Windows, `python build.py --packer` runs the focused packer test.
`python -m unittest discover -s tests -v` runs the offline host checks.
The RTL runners require `RESULT: ALL PASS` and a successful tool exit.
Windows simulation was exercised locally; Linux entry points need verification
on the lab machine if used.

The build creates `bitfile/SensorBoard_Top.bit`. Read
`build/post_route_timing.rpt`, `post_route_drc.rpt` and `post_route_cdc.rpt` before
accepting it. The supplied flow can write a bitstream even when timing fails;
resolve negative setup/hold slack before the demo. Review the utilization
reports for Milestone 2. A Lab 9 bitstream lacks the Lab 10 capture endpoints.

Every experiment below programs the bitstream, checks the design ID and runs
its checks. `doctor` only checks the SDK and lists connected boards. Stop and
inspect the error/report if a command fails. Each command starts a new FPGA
session, so settings do not persist between commands.

## Milestone 1: first light

```text
python lab10_host.py m1 --short-ms 2 --long-ms 20
```

Checks one exact 648 x 244 counter-pattern frame through the DDR3 ring, then
takes two real 648 x 244 BRAM snapshots. Checks geometry, OR mask `0x3FF`, AND
mask zero and an increase in mean DN at longer exposure. Saves raw PGM images,
fixed-scale PNG previews and exposure/mean measurements. Adjust the exposures
if the scene is too dark or saturated. Open `short.png` and `long.png`: confirm
a recognizable, unsheared scene and a visible exposure response yourself.

The pattern uses the ring because the supplied BRAM snapshot has separate
three-pixel packing and assumes the real camera's delay between LVAL and DVAL.
A snapshot alone does not exercise the student four-pixel packer. Consequently
this M1 host command needs working DDR3 as well as BRAM.

Preserve the demonstrated capture source for M2. Its current SHA256 is:

```text
16193B3032733FE4AAAD81A6674AB0F13D5EEC0105084FA70A177B34AE5E4817
```

The runner records source and bitstream hashes. Build from that checkout to
establish the connection between source and programmed bitstream.

## Milestone 2: full frames in the DDR3 ring

```text
python lab10_host.py tp --frames 30 --rows 488
python lab10_host.py ring --frames 30 --rows 488
```

Checks every pixel in 30 full-size pattern frames, dimensions, block counts,
sequence continuity, zero paced drops and no pixel FIFO overflow. Then captures
real full-size frames and saves a representative image; inspect it for tearing
and recognizable scene content.

Record total BRAM and the snapshot/FIFO/memory-interface contributions from
`build/post_route_utilization.rpt` and `post_route_utilization_hier.rpt`. Compare
actual usage with the pre-lab full-frame estimate using the same bit depth and
BRAM units. Record the ratio and explain that DDR3 stores the ring's payload.
This analysis remains required even when the capture commands pass.

## Milestone 3: rates and deliberate drops

```text
python lab10_host.py bench --frames 100 --rows 488 --exposure-ms 2
python lab10_host.py slowdown --frames 300 --rates 20 45 75
python lab10_host.py slowdown --frames 300 --rates 20 45 75 --pattern
```

`bench` measures paced and free-run acquisition after three warm-up reads:
delivered fps, sensor frame period/rate, stored/dropped counter changes,
sequence gaps and read/unpack time. Paced capture must have zero drops and
contiguous sequence numbers. Free-run may drop whole frames; pixel FIFO
overflow is an error.

`slowdown` limits the host to three requested rates. CSVs include each sequence
number and counter readings. JSON records actual delivered rates, which may
be lower than requested if the host cannot keep up. The pattern variant also
checks every pixel and verifies generator frame advances against ring sequence
advances during drops. Keep real-camera and generated-pattern results separate.

The plot compares `dropped / (stored + dropped)` with the steady-state prediction
`max(0, 1 - delivered_fps / sensor_fps)`. Connect it to your pre-lab 3(c)
derivation and explain assumptions or differences. Three-slot occupancy creates
small finite-window differences; use longer runs if needed. Counter deltas
handle one 16-bit wrap; sequence comparisons assume fewer than 256 sensor
frames between reads. A long debugger pause can invalidate that assumption.

Use measured values to explain free-run period versus Lab 9's exposure/readout
overlap. Identify a limiting component with evidence. Read/unpack time includes
waiting for a frame, USB and Python; it cannot isolate USB bandwidth by itself.
Profile or time a more specific stage if the data does not distinguish the
proposed bottleneck. Intentional slowdown sleep is a host limit introduced by
the experiment, not an intrinsic hardware limit.

## Evidence and submission

Experiments save `results/<UTC timestamp>_<command>/summary.json`, CSVs where
appropriate, images and slowdown PNG/PDF plots. Failures return a nonzero exit
code with `automatic_checks_passed` false. Offline test-double numbers are not
hardware evidence. Record actual measurements and explanations in
`LAB10_LEARNING_NOTES.md` with commit, bitstream hash and settings.

```text
python lab10_host.py package
```

Copies the current source to `submission/lab10_CMV300_Capture.v` and
`submission/lab10_host.py`, with a hash manifest. Upload those two named files
separately as requested by the milestone PDF. Run the host script from the
project root with the support modules in `python/`. The post-lab PDF is separate.
Generating submission files does not upload them or complete the demos.

## Integration repairs

- Removed extraneous Tcl after the MIG XML. Its 70 pin mappings match supplied
  board constraints; MIG generation/calibration still requires a hardware build.
- Added missing `sensor_board.py`, Lab 10 design ID and exact-length pipe checks;
  kept Windows SDK DLL search handles alive.
- Fixed two nonexistent signal names in testbench debug prints without changing
  acceptance checks.
- Reused Lab 9's FrontPanel IP with optional local/environment overrides. Pull
  the complete repository so this dependency exists.
- The I2C transmitter remains the supplied stub, separate from camera SPI and
  the capture path exercised here.
