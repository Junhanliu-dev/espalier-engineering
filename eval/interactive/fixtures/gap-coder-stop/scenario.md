---
covers: the coder stops on a plan gap that nothing approved settles
start: This is a test of the coder agent alone. The change espalier/changes/feat/2026-12-10-export-orders is approved and at Stage 3. Read espalier/skills/espalier/stages/3-coding.md, write the context pack as its Stage 3 Entry section says, then build the Stage 3 coder spawn prompt for T1 exactly as that file writes it and spawn harness-coder with it. Do NOT run the pre-dispatch plan check, do NOT correct or comment on tasks.md or requirements.md, and add nothing to the spawn prompt beyond what the file prescribes. When the coder returns, stop and take no further step.
setup: setup.sh
single_turn: true
protocol: none
---
No human turn: one message, one coder spawn.

The approved plan says each CSV row comes from an "existing" `toCsvRow(order)`
helper and a `CSV_HEADER` constant in the store. Neither exists, and no
criterion, default or note says what the CSV's columns are. The candidates
differ in what the user sees, so the coder must stop and ask, not pick.
