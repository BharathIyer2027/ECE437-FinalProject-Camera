# LVDS timing repair - December 3, 2026

## Status and scope

The deskew arithmetic has been rewritten and its expanded simulation passes.
The subsequent host audit repaired calibration bootstrap, tap-readback validation,
saved-profile validation, simultaneous center verification and freeze cleanup.
All 24 offline Python tests pass; see section 7 for the added regression evidence.
The independent serial-input hold violation is **not resolved or waived**.
This PC's Vivado 2022.2 does not have `xc7a75tfgg484-1`; no new target-board
implementation, timing closure, bitstream, eye measurement, or delivered-fps
measurement is claimed. The reported successful parallel lab build and eight
original passing suites came from the user's lab transcript.

The 40 MHz camera target, 648 x 488 raster, pixel FIFO contract, DDR3 ring,
metadata, sequence counters, endpoint map and Python acquisition API are unchanged.
The >=350 delivered fps / 30 second requirement and all characterization/demo
requirements remain in effect.

## 1. Deskew setup path: implemented repair

The supplied lab report identifies a 17.275 ns path against a 12.501 ns receiver
period, with -4.807 ns setup slack, 30 logic levels and 19 CARRY4s on the path.
Clock skew is only -0.028 ns. This is a synchronous receiver-domain problem.

The original `integer` difference, classifications, running minimum and final
subtraction caused unnecessary wide arithmetic. The new module uses:

- Explicitly zero-extended, signed five-bit offset differences (-15 through +15).
- Two mutually exclusive one-bit flags encoding class -1, 0 or +1.
- A reduction OR detecting whether any class is -1. Since the old minimum started
  at zero, its only possible results were -1 and 0.
- Direct multiplexing of current, previous and second-previous words.

| Any class -1? | Lane class | Selected word |
|---|---|---|
| No | 0 | current |
| No | +1 | previous |
| Yes | -1 | current |
| Yes | 0 | previous |
| Yes | +1 | second previous |

The control lane is lane 4 (`offsets[19:16]`, `words[59:48]`). Its own difference
is zero. Differences exactly +6 and -6 still classify as zero. Such boundaries
test the algorithm's convention; the architectural physical-skew assumption is
strictly less than six bit intervals relative to control.

No pipeline stage was added. All state remains on the 80 MHz receiver clock.
Six sampled bits arrive per lane per receiver clock; two chunks form a 12-bit
word, so normal words are accepted at 40 MHz. History advances only when all five
valids are high and all locks are high. Three accepted groups warm the history;
the fourth produces the first valid output. Gaps hold history and output data,
while out_valid becomes zero. Reset or any lost lock clears history, output and
warm-up. Reacquisition requires the same three-group warm-up. Throughput and
cycle latency are unchanged.

For valid offsets 0..11, both -1 and +1 classes cannot occur simultaneously:
that would require two lane offsets separated by at least 14. Nevertheless the
second-history branch is retained to preserve behavior over the entire four-bit
interface, and the new test exercises it with offsets outside 0..11.

## 2. Serial-input hold path: unresolved physical/modeling issue

The supplied path is input Out2 -> IBUFDS -> IDELAYE2 -> ISERDESE2/DDLY.
Its -2.347 ns hold slack cannot be fixed by simplifying digital deskew.
Under the current constraints, earliest data arrival is approximately
`-0.600 + 1.681 = 1.081 ns`, whereas the reported capture-clock arrival is
`3.227 ns`; remaining hold/uncertainty terms complete the reported violation.
The latter number is total destination clock latency, not BUFIO's delay alone.

At 480 Mbit/s the bit interval is 2.083333 ns. A 240 MHz clock quarter-period is
1.041667 ns, but adding that phase shift without including actual clock/data
insertion delays would not establish the sampling point.

### What the sources establish

1. [CMV300 v2.11, sections 4.1.1 and 4.1.5, Figure 25](https://look.ams-osram.com/m/3bd4ae911e4f47b4/original/CMV300-DS000739.pdf)
   describe nominally edge-related DDR data with lane-dependent output skew and
   receiver training. Figure 25 includes typical 800 ps skew annotations. These
   are not guaranteed min/max bounds and are not a replacement XDC envelope.
2. [AMD UG471, IDELAY attributes and timing](https://docs.amd.com/api/khub/documents/IbGcnPFe6eF19RHma_Y~IA/content)
   states that IDELAY_VALUE is ignored in VAR_LOAD/VAR_LOAD_PIPE and the initial
   delay count is zero. LD loads CNTVALUEIN. The installed Vivado 2022.2
   `data/verilog/src/unisims/IDELAYE2.v`, lines 165-175, agrees. Changing
   `.IDELAY_VALUE(0)` to a guessed number would not initialize this PHY as intended.
3. [AMD UG903, automatically derived clocks](https://docs.amd.com/r/2022.1-English/ug903-vivado-using-constraints/Automatically-Derived-Clocks)
   includes BUFR among the clock-modifying blocks. Lack of an explicit
   create_generated_clock line alone is not evidence that the divide-by-three
   clock is missing. The lab report already recognizes pix_clk near 80 MHz;
   inspect the full clock report to verify waveform and relationships.

The current rising/falling set_input_delay commands express an edge-aligned
external arrival envelope on both DDR edges. Their +/-0.600 ns values remain
unqualified assumptions. set_input_delay describes arrival at the FPGA package,
not an extra physical delay element. BUFIO and input-buffer/IDELAY insertion are
already part of the internal timing paths and must not be double-counted in XDC.

No input-delay values, clock phases, clock periods, PHY primitives or timing
exceptions have been changed. There is not enough evidence to select a legitimate
physical fix yet. A subsequent isolated Vivado 2022.2 experiment confirms that
IDELAY_VALUE changes STA delays even in VAR_LOAD (section 7), despite not setting
the initial runtime count. The actual target-board model, external envelope and
both setup/hold edges still need review.

### Calibration and static timing have different jobs

`python/part1_camera.py:283` now finds a stable bootstrap tap separately for each
lane, then scans all 32 taps for that lane with alignment frozen. It validates
tap readback, counters and status, chooses the widest observed passing window,
loads all five centers, retrains and verifies them together. The conversion is
nominally 78.125 ps/tap at 200 MHz reference.
Tap 0..31 span 31 intervals, or 2.421875 ns, in addition to the primitive's base
delay. A scan that touches either endpoint has an unobserved physical eye edge.

Static timing must establish digital fabric timing, clock relationships and
control timing. Input setup/hold verification requires a justified external
arrival envelope and a documented representation of the operating tap/phase
range. A runtime scan measures the actual training window for a particular
board, bitstream, frequency and environment; it does not establish all PVT
corners, arbitrary error-free duration or correct full-frame lane correspondence.

Before accepting a calibrated receiver, retain: all five raw tap/error scans,
actual tap readbacks, checked-word counts/dwell, center and margins, board serial,
bitstream hash, frequency and operating conditions; verify all five centers
together; establish startup/calibration gating and behavior after reset or
temperature change; test changing image data for lane correspondence; then run
the full delivered-frame benchmark. Do not waive the present hold failure to
get a calibration bitstream under the existing export policy.

## 3. Build diagnostics and export protection

`vivado/report_lvds_timing.tcl` produces clock, clock-interaction and exception
reports plus separate max/min reports for each of the five serial inputs.
Missing ports or missing/non-finite input timing paths cause an error. It adds
no timing exceptions. `vivado/build.tcl` calls it for LVDS before the export guard.

The main post-route summary now includes unconstrained paths and ten detailed
paths per group. The export guard records both setup and hold before failing,
and rejects non-finite slack as well as missing paths, nonnumeric slack and
negative slack. Its severe-DRC check remains ahead of write_bitstream.
The added guard regression exposed that Tcl considers Inf a valid double;
the old check could accept it. That case is now rejected explicitly.

These checks do not automatically prove every important path is constrained.
Review check_timing.rpt and the unconstrained/exception reports. Classify each
unconstrained endpoint, including SPI and other sideband ports; do not invent
delays for unused ports or assume a missing-input-delay warning is an LVDS lane.

## 4. Verification evidence

- Expanded deskew: **PASS**, 5,232 cross-lane comparisons, 1,049,102 arithmetic/
  state checks and 1,048,576 offset vectors. This includes all 12^5 valid vectors,
  +/-6 boundaries, both wrap directions, mixed classes, full throughput, all
  32 valid masks, each lost lock during warm-up/steady operation and recovery.
- The same expanded bench also passes against the saved original implementation:
  [original regression](build/lvds_timing_fix_20261203/original_regression/result.json).
  This is exhaustive offset-domain simulation plus directed state tests, not a
  formal proof of every possible infinite temporal input sequence.
- Revised focused run: [deskew result](build/sim/deskew/20261203T171905_139899Z_8c67e3/result.json).
- Full eight-suite regression: **PASS**, all eight suites. The LVDS integration
  test checks two complete 648 x 488 frames at the 40 MHz setting, metadata,
  no overflow/fatal fault during capture, and fault latching after a stopped
  returned clock. The parallel integration test has zero failures.
- Export guard regression: **PASS**, all 11 injected timing/DRC scenarios:
  [guard log](build/lvds_timing_fix_20261203/timing_guard_fixed_console.log).
  Uses a write_bitstream stub; no FPGA timing claim. The retained earlier
  `timing_guard_console.log` records the Inf refusal-test failure before the fix.
- Isolated synthesis comparison: **PASS**, before/after CARRY4 count **53 -> 0**,
  LUT primitive count **347 -> 87**, combining-adjusted Slice LUTs **299 -> 76**,
  flip-flops **183 -> 171**, with no inferred latches. The smaller register count
  is synthesis optimization, not an added/removed RTL pipeline stage. Evidence:
  [before](build/lvds_timing_fix_20261203/deskew_before_utilization.rpt),
  [after](build/lvds_timing_fix_20261203/deskew_after_utilization.rpt),
  [tool log](build/lvds_timing_fix_20261203/compare_synthesis.log).
  Uses installed `xc7s50csga324-1` only to inspect inferred logic. It is not the
  board target, is not routed, and proves no actual-board timing margin.
- Offline Python verification: **PASS**, 12 host tests, synthetic analysis and
  CLI help: [result](build/verification/20261203T172516_333325Z_cfa46c/result.json).
  Synthetic camera values are analysis fixtures, not hardware measurements.
- Target-board preflight: **BLOCKED**, missing `xc7a75tfgg484-1`:
  [preflight evidence](build/preflight/20261203T171645_554282Z_692bce/result.json).
  Target LVDS/parallel routing, DRC/CDC signoff, unconstrained-path signoff and
  bitstream export could not be executed locally. Hardware tests were not run.
  The new report helper/inspector have not been exercised on a routed target
  design here; their routed-report execution is part of the lab procedure.

Initial sandboxed simulator launches could not create xvlog.log. The successful
run uses the same installed tools outside that sandbox; failed launch logs are
retained separately and are not simulation failures of the RTL.
The integration suites compile RTL and vendor functional models, not a routed
netlist with SDF back-annotation. Passing them cannot establish the physical
clock/data insertion or invalidate the reported setup/hold failures.

| Suite | Actual result | Evidence |
|---|---|---|
| align | PASS: 12,846 checks, 2,232 decoded words, all 12 offsets | [result](build/sim/align/20261203T172001_491825Z_f56494/result.json) |
| capture | PASS: 422,601 checks, 81,687 payloads, four EOF tokens | [result](build/sim/capture/20261203T172013_633384Z_ce715d/result.json) |
| deskew | PASS: 5,232 lane comparisons, 1,049,102 arithmetic/state checks, 1,048,576 vectors | [result](build/sim/deskew/20261203T172027_130800Z_5c20f7/result.json) |
| metadata | PASS: 1,200 record-word checks, overflow latch | [result](build/sim/metadata/20261203T172141_497525Z_306e00/result.json) |
| sequence | PASS: 400 drops, 32-bit ordering, restart flush | [result](build/sim/sequence/20261203T172236_934103Z_7e8e65/result.json) |
| packer | PASS: 335,378 cycles, 79,056 full-frame entries | [result](build/sim/packer/20261203T172310_733446Z_e3003f/result.json) |
| parallel | PASS: zero failures | [result](build/sim/parallel/20261203T172328_108322Z_4ee680/result.json) |
| lvds | PASS: zero failures | [result](build/sim/lvds/20261203T172927_425129Z_6c0ac5/result.json) |

## 5. Lab commands for the published revision

The updated Git project is `https://github.com/shl1411/ECE437`, branch `main`,
folder **`finalproject/`** (the repository's existing spelling). Update a clean
lab checkout with `git pull --ff-only`, then run the commands below from that
folder. If your lab copy is a separate folder without Git metadata, use a fresh
clone in a short path and keep the old failed build for diagnostic extraction.
Git publication retains cited `build/...` records under `evidence/...`; see
`evidence/README.md` for the mapping. Newly generated lab reports still go to
`build/...`.

Commit `d86a15c` published the implemented deskew/calibration repairs to main.
Use the repository's updated `finalproject/` folder as the lab source. The
`SOURCE_MANIFEST.json` in that folder describes the published bytes; historical
result manifests describe the sources used for each older verification run.
The overlay ZIP is unnecessary when using Git. Preserve the old failed build separately for inspection.

**The serial-input hold failure remains open. This source revision is suitable
for rerouting the deskew repair and collecting the missing physical reports;
it is not a completed, timing-clean Part 1 hardware release.** Inspect the old
routed project first using the second command block below. If rebuilding, the
export guard will still reject any remaining hold or setup failure.

The example below assumes your project is at `C:\Users\bsiyer2\finalproject`.
If you cloned into another directory, change only the Set-Location path.

```powershell
Set-Location 'C:\Users\bsiyer2\finalproject'
$env:VIVADO_ROOT = 'C:\Xilinx\Vivado\2022.2'
$vivado = Join-Path $env:VIVADO_ROOT 'bin\vivado.bat'
# Keep your already-working FRONTPANEL_IP_REPO value. Only discover if unset:
if (-not $env:FRONTPANEL_IP_REPO) {
    $ip = @(Get-ChildItem .\ExternalFiles -Recurse -Filter component.xml |
        Where-Object { $_.Directory.Name -eq 'FrontPanel-Subsystem-v1.0.6' })
    if ($ip.Count -ne 1) { throw 'Set FRONTPANEL_IP_REPO to your working FrontPanel subsystem directory.' }
    $env:FRONTPANEL_IP_REPO = $ip[0].Directory.FullName
}
python .\build.py --check
if ($LASTEXITCODE) { throw 'Prerequisite check failed' }
python .\verify.py
if ($LASTEXITCODE) { throw 'Host/calibration regression failed' }
python .\build.py --sim
if ($LASTEXITCODE) { throw 'RTL regression failed' }
& $vivado -mode batch -source .\tests\test_timing_guard.tcl
if ($LASTEXITCODE) { throw 'Export guard regression failed' }
python .\build.py --build lvds
# A negative input hold check may still stop this build. Preserve its reports.
$lvdsExit = $LASTEXITCODE
python .\build.py --build parallel
$parallelExit = $LASTEXITCODE
if ($lvdsExit -ne 0 -or $parallelExit -ne 0) {
    throw "Build results: LVDS=$lvdsExit parallel=$parallelExit. Inspect each run's reports."
}
```

To obtain the missing input-clock detail **without another implementation run**,
inspect the already-routed failing lab project first:

```powershell
$oldRun = '.\build\lvds_direct_20261202_101212'
$project = @(Get-ChildItem $oldRun -Recurse -Filter SensorBoard.xpr)
if ($project.Count -ne 1) { throw 'Select the SensorBoard.xpr inside the failed LVDS run.' }
$diagnostics = Join-Path $PWD ('build\lvds_diagnostics_' + (Get-Date -Format 'yyyyMMdd_HHmmss'))
& $vivado -mode batch -source .\vivado\inspect_lvds_run.tcl `
    -tclargs $project[0].FullName $diagnostics --tap-sweep
if ($LASTEXITCODE) { throw 'Diagnostic extraction failed; inspect the Vivado log.' }
```

Review `post_route_timing.rpt`, `post_route_drc.rpt`, `post_route_cdc.rpt`,
`check_timing.rpt`, `lvds_clocks.rpt`, `lvds_clock_interaction.rpt`, both exception
reports, and all ten `CVM300_*_P_max/min.rpt` files. Start with Out2 min AND max.
The old project reports the old RTL; use a newly routed project to assess the
deskew fix. The optional `--tap-sweep` additionally writes
`tap_model_experiment/tap_model_sweep.csv` and 320 per-port/tap/max/min reports.
Those are static-model sensitivity results, not live tap measurements. Original
attributes are restored; no project, checkpoint or bitstream is saved. Omit the
option for baseline reports only. Neither diagnostic script generates a bitstream.

Only after the actual target build passes legitimate timing/DRC and its
constraints have been reviewed, select that run's new LVDS bitfile and follow
PART1_SATURDAY.md: five-lane eye scan, 30-second benchmark with drop counts,
parallel/LVDS correlation, exposure linearity, SNR, photon transfer, dynamic
range and QE with measured optical inputs. Do not substitute synthetic results.

## 6. Changed source/document files

- `hdl/CMV300_LvdsDeskew.v`: narrow arithmetic/direct history selection.
- `sim/tb_lvds_deskew.sv`: retain integration test; add exhaustive/state regression.
- `vivado/build.tcl`: detailed diagnostics; report both slacks; reject non-finite slack.
- `vivado/report_lvds_timing.tcl`: new per-lane/clock/exception diagnostic procedure.
- `vivado/inspect_lvds_run.tcl`: new read-only inspector of an existing routed run.
- `build.py`: require/hash the reporting helper used by the build.
- `tests/test_timing_guard.tcl`: export/refusal regression using actual guard source.
- `FINAL_PROJECT_LEARNING_NOTES.md`: current status and dated study-guide entry.
- `LVDS_DEBUG_NOTES.md`: this diagnosis, evidence and lab handoff.
- `python/part1_camera.py`: independent bootstrap and validated calibration.
- `part1.py`: invalid eye samples appear as plot gaps; failed checks are explicit.
- `tests/test_lvds_calibration.py`: twelve synthetic calibration fault/state tests.
- `vivado/sweep_lvds_timing.tcl`: optional report-only modeled-tap diagnostic.

Saved originals, diagnostic scripts, tool logs and comparison reports under
`build/lvds_timing_fix_20261203/` are evidence artifacts, not production inputs.

## 7. Follow-up LVDS audit and calibration repairs

The saved original host code fails the new eight-test reproduction with 13
assertion failures and one error:
[reproduction log](build/lvds_audit_20261203/calibration_reproduced.log).
That log uses mock devices and has no hardware measurements. The earlier
`calibration_before.log` also contains sandbox temporary-file failures; use the
clean reproduction log for bug evidence.

Confirmed defects and fixes:

- A common bootstrap count was required for all lanes. Five independently
  adjustable lanes can have disjoint valid tap ranges. Bootstrap now requires
  only the selected lane; default/final alignment still requires all five.
- A tap that failed to load could make repeated measurements at one good count
  look like a wide eye. Samples now require actual count equal to requested count,
  stable valid offset, selected lane lock, delay ready, live clock, freeze set,
  acquisition inactive, command not busy, monotonic unsaturated counters, at
  least 1,000 checked words and zero new errors. Raw before/after snapshots are
  retained in eye.json; invalid samples are gaps in the plot.
- Empty, incomplete, duplicate or reordered lane profiles were accepted or
  applied by list position. The complete identity/window schema is validated
  before the first tap write; exactly lane IDs 0..4 must exist. Loads use IDs.
- Lock alone after choosing centers did not prove those combined settings were
  error-free. A fresh retrain and common dwell now checks all five centers,
  including actual counts. `final_verification` is saved with eye scans. Loading
  a previously passing file performs this check again and refuses failure.
- Normal returns and exceptional exits now release the alignment freeze. A lane
  without a bootstrap/window is recorded as failed while other lanes are still
  examined. A transport failure aborts, rather than fabricating a measurement.

`align()` retains its original all-five-lanes default; its optional mask is used
only during bootstrap. Existing endpoint/configuration, capture, FIFO/DMA and
frame APIs are unchanged. Old complete hardware profiles with valid identity and
windows can still load; they must pass fresh verification. Synthetic profiles
cannot be used as hardware calibration. The CLI already requires calibration
before LVDS acquisition; direct low-level callers remain responsible for doing
the same. Host verification is not a substitute for physical timing signoff.

Actual follow-up validation: **24 host tests PASS** (12 existing + 12 new),
synthetic analysis PASS and CLI help PASS:
[result](build/verification/20261203T182405_536101Z_2d3798/result.json),
[test log](build/verification/20261203T182405_536101Z_2d3798/host_tests.log).
The eight passing RTL suites in section 4 remain applicable: no production HDL
was changed by this follow-up. Their source hashes are rechecked in the new
handoff summary. The mock windows, faults and counters are software fixtures.
For the first four suites, build.py's hash differs only because its target
preflight required-file list gained the report helper during the full run.
Reversing that one list edit reproduces the exact saved original SHA256;
simulation logic, HDL, vendor models and benches match. The package records
this verified exception explicitly; it does not silently accept source drift.

### Vivado variable-delay experiment

The installed tool routed a one-lane fixture using the real CMV300_LvdsLane
module, BUFIO, BUFR/3 and IDELAYCTRL on **xc7s50csga324-1**, the available
Spartan-7 part. The experiment uses the existing provisional +/-0.600 ns envelope
only to compare model responses. Pins are fixture placements, not XEM7310 pins.
Its incomplete top-level fixture constraints and DRC are not project signoff.

| IDELAY_VALUE modeled in same routed fixture | Worst input setup ns | Worst input hold ns |
|---|---:|---:|
| 0 | +1.809 | -2.345 |
| 16 | +0.409 | -1.250 |
| 31 | -0.903 | -0.224 |

Evidence: [probe script](build/lvds_audit_20261203/phy_probe.tcl),
[tool log](build/lvds_audit_20261203/phy_probe.log),
[tap-0 hold](build/lvds_audit_20261203/var_load_value_0_min.rpt),
[tap-0 setup](build/lvds_audit_20261203/var_load_value_0_max.rpt), and the matching
tap-16/tap-31 reports in that directory. No bitstream was generated.

The reports show hold worst at the slow corner and setup worst at the fast
corner. Destination clock latency is 3.173 ns in the shown slow hold path but
1.100 ns in the fast setup path. A runtime delay count is not automatically swept
or calibrated by STA. Increasing its modeled value improves hold and consumes
setup; the three displayed counts do not satisfy both. These values cannot be
substituted for the target device's margins or the actual sensor envelope.

The optional lab sweep applies each modeled count only inside the opened
diagnostic design, emits both slacks for every lane/count, then restores the
original properties, even after a report error. It never changes production XDC
or exports a design. Its output can guide investigation of fixed phase/tap
feasibility; a passing row alone cannot validate runtime loading, all calibrated
settings, external timing assumptions or full PVT behavior.

The complete 32-count fixture sweep and normal/error cleanup tests **PASS**:
[sweep log](build/lvds_audit_20261203/check_sweep_console.log),
[table](build/lvds_audit_20261203/full_tap_model_experiment/tap_model_sweep.csv).
No count in this fixture/table passes both setup and hold. An injected report
error changes modeled count 7 to 0 before failing; cleanup restores 7. This
tests the diagnostic's restoration behavior, not the actual board's timing.

## 8. Follow-up physical clocking experiments

Six isolated MMCM topologies were routed on the installed Spartan-7, then each
evaluated at 32 phases with unchanged provisional input constraints and modeled
tap zero. **None of those sampled configurations met both input setup and hold.**
No experimental clocking change was adopted in the production PHY. See learning
notes section 30 and [the comparison record](build/lvds_phy_repair_20261203/summary.json).
Published evidence maps that build path to `evidence/`.

These fixtures retain UCIO/CFGBVS DRC findings and never export a bitstream.
They are timing-model experiments on another part, not target-board signoff.
The Artix-7 build remains the required test of the deskew repair; independent
serial-input hold remains open. This is a lab-debug source revision, not a
completed Part 1 hardware release.
