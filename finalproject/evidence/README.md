# Retained offline evidence

These are original records, not new hardware measurements. Paths beginning `build/` in the learning notes map to `evidence/` here for the runs listed below. Compiler caches and obsolete unlisted runs remain on the development PC.

Source manifests retain their original paths/hashes, including Windows paths to vendor tools. The source revision and qualification of each run are explained in learning notes sections 24 and 27-30. Earlier failed runs are deliberately retained where they explain a fixed bug or an environment blocker.

Synthetic images, raw pairs and fitted values are algorithm tests, not camera data. `hardware_evidence` remains false in the offline records.

| Original record | Result | Retained copy |
| --- | --- | --- |
| `build/lvds/20261125T061445_135659Z_f0a585/result.json` | FAILED / BLOCKED (see log) | [result](lvds/20261125T061445_135659Z_f0a585/result.json) |
| `build/lvds_timing_fix_20261203/original_regression/result.json` | PASS | [result](lvds_timing_fix_20261203/original_regression/result.json) |
| `build/preflight/20261203T171645_554282Z_692bce/result.json` | FAILED / BLOCKED (see log) | [result](preflight/20261203T171645_554282Z_692bce/result.json) |
| `build/sim/align/20261124T225359_783711Z_4db5d5/result.json` | PASS | [result](sim/align/20261124T225359_783711Z_4db5d5/result.json) |
| `build/sim/align/20261203T172001_491825Z_f56494/result.json` | PASS | [result](sim/align/20261203T172001_491825Z_f56494/result.json) |
| `build/sim/capture/20261124T225014_114057Z_5f83db/result.json` | PASS | [result](sim/capture/20261124T225014_114057Z_5f83db/result.json) |
| `build/sim/capture/20261203T172013_633384Z_ce715d/result.json` | PASS | [result](sim/capture/20261203T172013_633384Z_ce715d/result.json) |
| `build/sim/deskew/20261125T061625_035665Z_c3cfe3/result.json` | PASS | [result](sim/deskew/20261125T061625_035665Z_c3cfe3/result.json) |
| `build/sim/deskew/20261203T171905_139899Z_8c67e3/result.json` | PASS | [result](sim/deskew/20261203T171905_139899Z_8c67e3/result.json) |
| `build/sim/deskew/20261203T172027_130800Z_5c20f7/result.json` | PASS | [result](sim/deskew/20261203T172027_130800Z_5c20f7/result.json) |
| `build/sim/lvds/20261126T024911_938789Z_094421/result.json` | PASS | [result](sim/lvds/20261126T024911_938789Z_094421/result.json) |
| `build/sim/lvds/20261203T172927_425129Z_6c0ac5/result.json` | PASS | [result](sim/lvds/20261203T172927_425129Z_6c0ac5/result.json) |
| `build/sim/metadata/20261125T061731_709759Z_1e43cd/result.json` | PASS | [result](sim/metadata/20261125T061731_709759Z_1e43cd/result.json) |
| `build/sim/metadata/20261203T172141_497525Z_306e00/result.json` | PASS | [result](sim/metadata/20261203T172141_497525Z_306e00/result.json) |
| `build/sim/packer/20261124T225028_400303Z_8d02a3/result.json` | PASS | [result](sim/packer/20261124T225028_400303Z_8d02a3/result.json) |
| `build/sim/packer/20261203T172310_733446Z_e3003f/result.json` | PASS | [result](sim/packer/20261203T172310_733446Z_e3003f/result.json) |
| `build/sim/parallel/20261126T024941_552340Z_c2b286/result.json` | PASS | [result](sim/parallel/20261126T024941_552340Z_c2b286/result.json) |
| `build/sim/parallel/20261203T172328_108322Z_4ee680/result.json` | PASS | [result](sim/parallel/20261203T172328_108322Z_4ee680/result.json) |
| `build/sim/sequence/20261126T024552_367221Z_f7d9c4/result.json` | FAILED / BLOCKED (see log) | [result](sim/sequence/20261126T024552_367221Z_f7d9c4/result.json) |
| `build/sim/sequence/20261126T024858_644037Z_76f335/result.json` | PASS | [result](sim/sequence/20261126T024858_644037Z_76f335/result.json) |
| `build/sim/sequence/20261126T025815_604613Z_23d5ab/result.json` | PASS | [result](sim/sequence/20261126T025815_604613Z_23d5ab/result.json) |
| `build/sim/sequence/20261203T172236_934103Z_7e8e65/result.json` | PASS | [result](sim/sequence/20261203T172236_934103Z_7e8e65/result.json) |
| `build/syntax/20261126T032411_329312Z_9d9655/result.json` | PASS | [result](syntax/20261126T032411_329312Z_9d9655/result.json) |
| `build/verification/20261126T032507_975586Z_b5bcc0/result.json` | PASS | [result](verification/20261126T032507_975586Z_b5bcc0/result.json) |
| `build/verification/20261203T172516_333325Z_cfa46c/result.json` | PASS | [result](verification/20261203T172516_333325Z_cfa46c/result.json) |
| `build/verification/20261203T182405_536101Z_2d3798/result.json` | PASS | [result](verification/20261203T182405_536101Z_2d3798/result.json) |
| `build/verification/20261129T030558_954297Z_3bade3/result.json` | PASS | [result](verification/20261129T030558_954297Z_3bade3/result.json) |
| `build/verification/20261203T184144_119041Z_d7415f/result.json` | PASS | [result](verification/20261203T184144_119041Z_d7415f/result.json) |

## December 3 LVDS repair records

The full `build/lvds_timing_fix_20261203/` and `build/lvds_audit_20261203/` report/log/source records map to `lvds_timing_fix_20261203/` and `lvds_audit_20261203/` here. Bitstreams, checkpoints, ZIP duplicates and simulator caches are excluded. Historical scripts/manifests retain their original development paths; they are records, not new lab measurements.

See [the audit summary](lvds_audit_20261203/verification_summary.json) and [the input-delay model table](lvds_audit_20261203/full_tap_model_experiment/tap_model_sweep.csv). The PHY fixture uses an available Spartan-7 part, NOT the board's Artix-7; it establishes model behavior only. No target timing closure is claimed.

Six unsuccessful MMCM clocking experiments are retained under `lvds_phy_repair_20261203/`; see summary.json and learning notes section 30. These are not production PHY changes or target signoff.

The early `calibration_before.log` includes sandbox file-permission failures; `calibration_reproduced.log` is the clean synthetic bug reproduction. The passing new host suite is listed above. The original export-guard failure and blocked target preflight are likewise retained as explicitly unsuccessful evidence.
