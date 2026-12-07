# Project working instructions

The user wants `FINAL_PROJECT_LEARNING_NOTES.md` to be a detailed study guide
for presenting and defending this project. Every implementation change must
include an update there explaining:

- What changed, the relevant files, and why the design was chosen.
- The signal/data flow, interfaces, clocks, units, and important edge cases.
- How it was tested, the actual result and evidence location, and what that
  result does and does not prove.
- Remaining work and hardware checks, plus useful presentation questions.

Keep the current-status summary consistent with the dated implementation log.
Distinguish proposed designs, implemented code, passing simulation, successful
implementation/timing, and measured hardware results. Never report simulation
throughput or synthetic data as hardware measurements.

The user wants to understand and participate in the implementation, not receive
unexplained finished code. Before implementing the next functional block, open
the relevant code when possible and walk through its purpose, inputs/outputs,
and the proposed change in small steps. Explain existing code using concrete
line references and examples. Follow the user's pace; do not move into another
implementation milestone while they are asking for a code walkthrough.

There are no additional course-provided starter files to wait for. Reuse the
existing lab sources in `ExternalFiles/` as references and make final-project
changes in the working project. Do not silently change the inherited pixel
FIFO/DMA contract. Document any new interface before integrating it.
