# ECE 437 Lab 10: Getting the Pixels Out

Start with [FPGA_TESTING_HANDOFF.md](FPGA_TESTING_HANDOFF.md) on the lab computer.
This follows Lab 9's workflow: implement and simulate, push source, pull in the
lab, build a bitstream, then run the milestone commands from the terminal.

The four-pixel packer in `hdl/CMV300_Capture.v` is implemented. Both the focused
packer simulation and supplied integration simulation pass. Lab 9's controller
and SPI modules are included, along with the Python transport and experiment
commands. **All three hardware demonstrations remain pending.** This checkout
does not include a built or reference Lab 10 bitstream.

## Lab computer quick start

From the existing ECE437 repository, using the working Lab 9 Python/FrontPanel
environment and a Vivado installation with Artix-7 support:

```text
git pull --ff-only
cd lab_10
python -m pip install -r python/requirements.txt
python build.py --check
python build.py --sim
python build.py
python lab10_host.py doctor
python lab10_host.py m1
python lab10_host.py tp --frames 30
python lab10_host.py ring --frames 30
python lab10_host.py bench --frames 100
python lab10_host.py slowdown --frames 300 --rates 20 45 75
python lab10_host.py slowdown --frames 300 --rates 20 45 75 --pattern
python lab10_host.py package
```

Stop if a command fails. Inspect routed timing, DRC and CDC reports before using
the bitstream. Each experiment programs `bitfile/SensorBoard_Top.bit` itself.
Results go into dated folders under `results/`. Open the saved real images and
complete the resource/timing analysis described in the handoff.

`--bitfile PATH` and `--out PATH` are global host options and precede the command.
For example: `python lab10_host.py --bitfile bitfile/SensorBoard_Top.bit m1`.

## Code map

| File | Role |
| --- | --- |
| `hdl/CMV300_Capture.v` | Student RTL: four valid 10-bit pixels become one 48-bit entry |
| `hdl/CMV300_Ctrl.v`, `hdl/CMV300_Spi.v` | Implementations carried forward from Lab 9 |
| `hdl/CMV300_CaptureCore.v` | Supplied sampling, geometry, pattern generator and BRAM snapshot |
| `hdl/CMV300_WriteDma.v`, `CMV300_ReadDma.v`, `CMV300_FrameRing.v` | Supplied DDR3 transfers and three-slot ownership |
| `hdl/CMV300_Subsystem.v`, `SensorBoard_Top.v` | Supplied integration and board wiring |
| `lab10_host.py` | Milestone commands, assertions, images, CSV/JSON measurements and drop plots |
| `python/sensor_board.py` | Lab 9 host transport adapted to Lab 10's design ID and pipe reads |
| `sim/tb_cmv300_packer.v`, `sim/run_sim.ps1` | Focused verification and Windows simulation runner |
| `verification/` | Archived local simulation and offline test evidence |

Read [INTERFACE.md](INTERFACE.md) for frozen ports and packing, and
[LAB10_LEARNING_NOTES.md](LAB10_LEARNING_NOTES.md) for the conceptual walkthrough.
The capture RTL stays unchanged between Milestones 1 and 2. `.gitattributes`
preserves its exact bytes across Git checkouts.

The course repository reuses FrontPanel HDL IP from `../lab_9/opalkelly/`.
Keep the complete repository when pulling. A standalone package can instead
provide the same IP locally or set `FRONTPANEL_IP_REPO` to its component directory.
The native FrontPanel Python API is a separate dependency that must match the
lab computer's OS and Python version.
