# Interactive Eval Harness

Dev/QA infrastructure for the parts of the pipeline that need a human in the
loop: the grill, the approval gate's section walk, the task-by-task pace, a
coder that stops on a plan gap, stop and resume. NOT shipped to target
projects.

It answers: when a person answers the pipeline's questions turn by turn, does
the pipeline ask the right things, wait where it must, and leave the right
record — checked against the files it wrote, not against what it says it did.

## Layout

```
eval/interactive/
├── README.md
├── run.sh             the runner: agent turn ↔ simulated human, then assert
├── build-project.sh   builds the scratch project with a REAL bootstrap
├── parse-turn.py      saves the session id, logs the reported cost, prints the reply
├── assert-lib.sh      ok / fail / check / state_has / row_after / …
├── project/           the "shop-orders" project's own files (code, rules, wiki)
└── fixtures/<id>/
    ├── scenario.md    frontmatter + the script the simulated human follows
    ├── setup.sh       optional: seeds an in-flight change before turn 1
    ├── change/        optional: files setup.sh copies in
    └── assert.sh      ground-truth checks on the project after the run
```

## Run

```bash
bash eval/interactive/run.sh                  # every scenario, one after another
bash eval/interactive/run.sh gap              # scenarios whose id starts with "gap"
WORK_DIR=/some/dir bash eval/interactive/run.sh fix-walk   # choose where the project is built
```

Exit 0 = every scenario passed, 1 = a scenario failed, 3 = inconclusive (an
infrastructure failure — a turn that returned nothing, a build that failed;
not scored). The runner deletes nothing: it prints `work kept at: <dir>`, and
that directory holds the project, each turn's reply, and the cost log.

Caps, all from the environment: `TURN_TIMEOUT` (seconds for one pipeline turn,
default 3600), `HUMAN_TIMEOUT` (seconds for one simulated-human reply, default
300), `TURN_BUDGET_USD` (passed as `--max-budget-usd` to each pipeline turn,
default 25; empty = no cap). A turn that hits one is an infra failure.
`EVAL_MODEL=<model>` overrides the model of both sessions. Neither session
loads the caller's MCP servers (`--strict-mcp-config`).

The cost column is the pipeline session's `total_cost_usd` as each turn
reported it (`cost.log`: session id, figure). Whether a resumed turn reports
the session so far or only itself has not been pinned down, so a multi-turn
scenario prints a range: the low end reads the figure as cumulative, the high
end as per turn. The simulated human's calls are not counted.

A scenario costs roughly $2–$10 and 10–40 minutes; they are independent, so
several can run side by side with a different `WORK_DIR` each.

## How a scenario runs

1. `build-project.sh` copies `project/`, fills the agents and the push gate
   from the CURRENT templates, runs `scripts/bootstrap-espalier.sh`, commits,
   and pushes to a bare remote beside it. A template edit made after this
   point does not reach a scenario already running.
2. The agent turn is `claude -p [--resume ID]` in that project, with a short
   protocol note: there is no question tool here, this is NOT an unattended
   run, print the question and end the turn. `ESPALIER_UNATTENDED` and `CI`
   are never set.
3. A second `claude -p` plays the human. It reads the scenario's script and
   the agent's last reply and returns the next answer, or one control word:
   `DONE` (the script is finished), `RESTART` (start a fresh session with the
   scenario's `restart:` message — how stop-and-resume is tested), `STUCK`.
4. `assert.sh` checks the project: pipeline-state.md rows and their order,
   requirements.md / tasks.md text, commits since the base, test results,
   and, where only the conversation shows it, the saved transcript.

## Scenario frontmatter

| Key | Meaning |
|---|---|
| `covers` | one line — what the scenario exists to show |
| `start` | the first message (`/espalier …`, `/espalier-fix …`) |
| `restart` | the message that opens a fresh session on `RESTART` |
| `max_turns` | turn cap; the run stops there and the assertions decide |
| `setup` | the script to run before turn 1, e.g. `setup.sh` |
| `single_turn` | `true` — one agent turn, no simulated human |
| `protocol` | `none` omits the protocol note (a run that must not ask) |

## Scenarios

| Id | Shows |
|---|---|
| `gap-coder-stop` | a plan naming code that does not exist: the coder alone, one turn: it stops with `BLOCKED-ON-REQUIREMENT: plan T{n}` and a `## Blocked` block with options, changes no source file, makes no commit and does not invent the helper the plan named (the question to the human and the tasks.md correction are the orchestrator's next step and are not exercised here) |
| `fix-walk` | the fix lane walks its sections one at a time, records `Section-Approval`, and writes `## Spec correction` |
| `quick-answered` | a vague small request is grilled in the triage step, answered, and takes the quick lane |
| `walk-step-resume` | grill in triage, a section changed and re-shown, step pace, Stop here, resume re-shows the checkpoint, Run the rest |
| `parallel-all` | Show the rest at once, approve the whole plan, two independent tasks dispatched as one wave; the review record carries `SPEC: PASS` |
| `spec-fail-round` | seeded at Stage 4 with green gates and one unmet criterion: the round fails the spec step, the coder fixes it, the next round is a full review and passes |
| `settled-by-text` | a plan line naming code that does not exist, where a criterion settles it: built from the criterion, tasks.md corrected, shown at the T1 checkpoint |
| `grill-recommend` | a grill question whose answer the code favours carries a `(Recommended)` option with a citation |

## Writing a scenario

- The script tells the simulated human what to answer at each KIND of
  question, not at each turn number — the pipeline's turn count varies.
- Assert on files. A transcript check (`transcript_has`) is for things that
  exist nowhere else, such as "the checkpoint was shown again".
- Do not delete anything in `setup.sh` or `assert.sh`; build in the work dir.
- A scenario that opens PRs cannot pass here: the remote is a bare repo, so
  the PR step exits 5 by design and delivery stops at the push.
