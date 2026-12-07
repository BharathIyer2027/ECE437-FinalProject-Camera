# Part 2 source package

This folder collects the current Part 2 implementation and the project files it changes so the assignment source is easy to review and submit. The buildable integrated project remains the parent directory (`..`); Part 2 extends the existing Part 1 design and preserves its camera pixel FIFO, DDR3 frame ring, metadata, and host interfaces.

Package subfolders mirror the parent sources and are refreshed before publication. For builds and tests, use the parent project:

```powershell
Set-Location (Join-Path $PWD '..')
python .\build.py --sim all
python .\verify.py
```

The Part 2B controller adapts the friend ZIP's DHB1 DC motor PWM/EN/DIR pattern to the existing FrontPanel and A5 event interfaces. Focused tests verify logic and digital protocol only. They do not prove an Artix-7 bitstream, LVDS timing closure, PMOD/cable continuity, electrical safety, motor motion, or tracking success. See `FPGA_LAB_HANDOFF.md`, `docs/PART2_LAB_GUIDE.md`, `docs/PART2_INTERFACE.md`, `PART2_CHECKLIST.md`, and `FINAL_PROJECT_LEARNING_NOTES.md` before lab validation.
