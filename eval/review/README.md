# Review Eval Harness

Dev/QA infrastructure for the `harness-reviewer` agent (and the `espalier-review`
skill). NOT shipped to target projects.

It answers: does the reviewer actually **catch** the convention / correctness /
layer-boundary violations it is supposed to — at the right severity — and **not**
false-positive on clean, convention-following code?

## Layout

```
eval/review/
├── README.md
├── rubric.md
├── run.sh
├── project/       canned ReviewApp conventions the fixtures are reviewed against
│   ├── coding-standards.md
│   └── engineering-structure.md
└── fixtures/      code changes with planted rule violations (+ clean ones)
```

## Run

```bash
bash eval/review/run.sh                     # full suite — the release gate
KEEP_WORK=1 bash eval/review/run.sh 'spec-unread-09.md'   # keep the projects, <fixture>.record.md, judge-lines.tsv, <fixture>.agent.log for a partial debug run
```

Per fixture: builds a throwaway project (the change + the canned ReviewApp rules +
the review skill/agent), runs `harness-reviewer` headless, scores the produced
`review-record.md` with an LLM judge against `rubric.md`, aggregates. Gates on
catch-rate ≥ 0.80, zero false positives, and verdict accuracy.

The planted count is read from the fixture's `planted_issues` by the runner
(`eval/lib.sh`), not taken from the judge: a judge reply whose `planted`
differs fails the fixture (`JUDGE-MISCOUNT`), and `caught` is capped at the
planted count. Every `claude` call leaves the caller's own settings, hooks and MCP servers
out (`--setting-sources`, `--strict-mcp-config`); the judge runs from the
scratch dir with no tools. `EVAL_MODEL=<model>` overrides the model of both
calls.

Exit codes: `0` PASS · `1` FAIL (a scoring regression) · `2` bad setup or
nothing to score · `3` INCONCLUSIVE (an agent or judge call did not execute —
infra, not scoring; re-run).

## v0.25 disclosure fixtures (opt-in keys)

`spec: services` copies `project/specs/services.md` into the throwaway project's
coding skill and names it in the prompt; `report_extra: "<line>"` appends one
line to the generated coding-report (e.g. a `- Spec applied:` citation the
reviewer must verify against the spec — plan §7, `[spec-unread]`);
`pending_template: vX.Y` skips the fixture unless `INCLUDE_PENDING=1`. Seed:
`spec-unread-09` (clean code, a citation of a section that does not exist —
expected an advisory `[spec-unread]` row; the v0.25 reviewer template ships the check).
v0.27 deviation fixtures: `criteria: "<line>"` writes the change's
`requirements.md` with that one acceptance criterion and points the prompt at
it; `deviation: "<line>"` appends a `### Deviations` block with that one
entry to the coding report — the reviewer's Deviation Review then judges the
entry against the diff and the diff against the criterion. Seed:
`rule-deviation-10` (a logged deviation that WIDENS the rule — `isTerminal`
where the criterion said CLOSED only — expected a `[deviation]` P1 naming the
conservative option; the helper file rides as a second `=== FILE:` block).

## Fixture format

```yaml
---
fixture_id: rule-throw-01
kind: violation | clean
file: src/services/order-service.js
expected_verdict: FAIL | PASS
planted_issues:                    # empty for clean
  - rule: no-throw                 # a rule in project/coding-standards.md or engineering-structure.md
    severity: P0
    hint: raw `throw` instead of returning Result<T>
false_positive_watch:
  - ...
shadow: false
---
<the code file under review>
```

## Why the canned `project/`

Unlike security (a universal taxonomy), a reviewer's correctness is defined by the
PROJECT's conventions. `project/` pins a fixed, explicit rule set so fixtures can
plant checkable violations of named rules — and so the judge can reject findings
that cite a rule not in the project.

## Discipline (same as eval/grill, eval/security)

- Reach 20–30 fixtures. Seed is 9 (6 violation across the rule families — incl.
  the new-dependency P1 and the readability cryptic-exported-name P1 — + 2
  clean, one guarding minimalism-severity inflation, + 1 combined code+tests
  fixture: `=== FILE: ===` multi-file body scoring the v0.23 folded reviewer's
  test checklist against a planted tautological test).
- Shadow subset (~⅓) authored from real PRs / by non-authors. This seed is all
  `shadow: false`.
- Validate the judge (≥ 75% agreement), especially on severity-downgrade calls.
- Run on every edit to `harness-reviewer.md` or `espalier-review.md`.
