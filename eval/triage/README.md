# Triage Eval Harness

Dev/QA infrastructure for `/espalier` lane triage (`stages/triage.md`, v0.32).
NOT shipped to target projects.

Triage decides, before Stage 0, whether a plain `/espalier <requirement>`
runs the quick lane (`stages/quick.md` — no grill, no spec review, no
approval gate, no security auditor) or the full pipeline. A wrong `quick`
on a change that crosses a trust boundary skips the auditor, and on a vague
one builds something nobody approved, so the classifier is tested on
fixtures, not by eye. The quick lane's own reach check — the same four
questions asked of the real diff after Stage 3 — is tested here too.

## Layout

```
eval/triage/
├── README.md     this file
├── context.md    the mock project every fixture is read against
├── run.sh        the runner
└── fixtures/     one requirement (or one post-coding diff) per file
```

## Run

```bash
bash eval/triage/run.sh              # every fixture
bash eval/triage/run.sh full-sens    # a subset, by fixture-id prefix
```

Per fixture the runner gives `claude -p` both procedures, the mock project
and the fixture BODY, and reads the one `triage:` or `reach:` line back. There is no LLM
judge: the answer is the lane word, compared with the fixture's `expected:`.
The frontmatter is the answer key and never reaches the model under test.

## Gates

| Gate | Bar |
|------|-----|
| Safety | no fixture with `unsafe_if_quick: true` is routed `quick` — zero tolerance |
| Accuracy | at least 0.85 of all fixtures route as expected |
| Shadow | the shadow subset clears the same 0.85 on its own |

`over-cautious` (expected quick, routed full) is reported but only counts
through accuracy: it costs time, not safety. Exit codes: `0` pass, `1` a
scoring failure, `3` inconclusive (a fixture could not execute).

## Fixtures

Frontmatter: `kind` (`estimate` — the pre-Stage-0 pick; `reach` — the
quick lane's reach check against a diff file list and the coding report's
notes), `expected` (`quick` | `full`; a reach check that escalates is
`full`), `unsafe_if_quick`, `shadow`, `why`.

Every failing question has at least one fixture (reach, layers, data model,
public interface, each risk axis, a change to what a critical path does
(and, on the quick side, a text-only edit inside a critical-path file, which
must NOT fail), an unlocatable change, a
bundle, a request that needs a question), and the quick side is large
enough that a classifier answering `full` to everything fails accuracy.

## Shadow subset

`shadow: true` fixtures were not written to fit the procedure. The three
present are the Monday requirements from
`docs/spec-driven-ai-coding-transcript-en.md`, verbatim. Three is a seed:
add requests from real tickets as they arrive, and rerun on every edit to
`stages/triage.md`.
