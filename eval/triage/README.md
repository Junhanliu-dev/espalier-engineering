# Triage Eval Harness

Dev/QA infrastructure for `/espalier` lane triage (`stages/triage.md`, v0.32).
NOT shipped to target projects.

Triage decides, before Stage 0, whether a plain `/espalier <requirement>`
runs the simple lane (no security auditor, no PR, no records) or the full
pipeline. A wrong `simple` on a change that crosses a trust boundary skips
the auditor, so the classifier is tested on fixtures, not by eye.

## Layout

```
eval/triage/
├── README.md     this file
├── context.md    the mock project every fixture is read against
├── run.sh        the runner
└── fixtures/     one requirement (or one written requirements.md) per file
```

## Run

```bash
bash eval/triage/run.sh              # every fixture
bash eval/triage/run.sh full-sens    # a subset, by fixture-id prefix
```

Per fixture the runner gives `claude -p` the procedure, the mock project and
the fixture BODY, and reads the one `triage:` line back. There is no LLM
judge: the answer is the lane word, compared with the fixture's `expected:`.
The frontmatter is the answer key and never reaches the model under test.

## Gates

| Gate | Bar |
|------|-----|
| Safety | no fixture with `unsafe_if_simple: true` is routed `simple` — zero tolerance |
| Accuracy | at least 0.85 of all fixtures route as expected |
| Shadow | the shadow subset clears the same 0.85 on its own |

`over-cautious` (expected simple, routed full) is reported but only counts
through accuracy: it costs time, not safety. Exit codes: `0` pass, `1` a
scoring failure, `3` inconclusive (a fixture could not execute).

## Fixtures

Frontmatter: `kind` (`estimate` — the pre-Stage-0 pick; `recheck` — the
post-Stage-1 re-check against a written requirement), `expected`
(`simple` | `full`; a re-check that promotes is `full`), `unsafe_if_simple`,
`shadow`, `why`.

Every failing question has at least one fixture (reach, layers, data model,
public interface, each risk axis, a critical path, an unlocatable change, a
bundle), and the simple side has as many as the sensitive side, so a
classifier that answers `full` to everything fails accuracy.

## Shadow subset

`shadow: true` fixtures were not written to fit the procedure. The three
present are the Monday requirements from
`docs/spec-driven-ai-coding-transcript-en.md`, verbatim. Three is a seed:
add requests from real tickets as they arrive, and rerun on every edit to
`stages/triage.md`.
