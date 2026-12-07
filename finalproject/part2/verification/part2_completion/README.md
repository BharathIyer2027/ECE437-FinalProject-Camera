# Part 2 completion evidence

All files here are reproducible simulation, software-test, or static-audit evidence. Each result manifest records `hardware_evidence: false`. None of these files claims a routed Artix-7 build, electrical sensor measurements, eye width, delivered camera fps, motor motion or tracking performance.

- `host/`: final 58-test Python suite, synthetic optical-analysis check, CLI checks, endpoint static audit and source hashes.
- `motor/`: bounded PWM/watchdog/request-coalescing simulation.
- `timeline/`: capture-boundary/ring-sequence ID, timestamp CDC and invalidation simulation.
- `sensors/`: two-bus six-sensor scheduler, record and backpressure simulation.
- `parallel/` and `lvds/`: integrated camera regressions; these are simulation only.
- `index.json`: links the captured result manifests and their limits.

Run `python verify.py` and `python build.py --sim` to create fresh local output. Copy only the chosen result folders here after checking their source hashes; generated caches and waveforms remain ignored under `build/`.
