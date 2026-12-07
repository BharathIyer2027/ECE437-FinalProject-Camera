# Part 2 sensor verification

All evidence here is offline simulation, software testing or isolated synthesis. No file establishes a target-board bitstream or physical measurements.

- host_tests.log/json: 41 Python tests, including 24 existing Part 1 tests, with source hashes.
- timing_guard_*: 11 injected setup/hold/DRC export-gate cases; the FPGA timing values are mocked.
- synthesis/: isolated Sensor_Hub on xc7s50csga324-1, four BRAMs and no latches. Not routed; ports lack board I/O timing. Actual target is xc7a75tfgg484-1.
- synthetic_analysis/: 12,401 synthetic accelerometer records over 31 seconds. The 400 Hz rate, 2.5 ms intervals and zero jitter are constructed test inputs, not measured performance.

The learning notes section 34 explains the stop/drain defect found by the first integration test, final source changes, test limits and hardware work remaining. Individual result manifests retain the exact source hashes and original local build paths.

- rtl/index.json: all 11 RTL suites pass. Sensor/I2C source hashes match; differences in unused sensor/board-top definitions included by earlier camera benches are recorded explicitly.
- offline_verification/: complete verify.py success, including the same 41 host tests and both CLI entry points.
- interface_audit.json: static endpoint address/count consistency, not vendor-IP elaboration.
