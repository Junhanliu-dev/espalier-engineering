# Security Eval Harness

Dev/QA infrastructure for the `harness-security` auditor (and the
`espalier-security` skill + `security-standards` rule it reads). NOT shipped to
target projects — it lives in the espalier-engineering repo and validates the
security audit before release.

It answers the "is it phantom?" question: does the auditor **actually catch**
planted vulnerabilities on real code, classify them on the right axis, emit a
usable abuse-test contract, and — just as important — **not cry wolf** on clean
changes or wrongly wave through a sensitive one.

It covers BOTH auditor modes: the change-scoped Stage-4 audit (default
fixtures) and the `/espalier-audit` repo-wide mode (`mode: repo-audit`
fixtures — multi-file body, findings returned as the agent's final message
instead of security-record.md).

## Layout

```
eval/security/
├── README.md      this file
├── rubric.md      how a security audit is scored
├── run.sh         the runner
└── fixtures/      golden code changes with planted vulnerabilities (+ clean ones)
```

## Run

```bash
bash eval/security/run.sh                  # full suite — the release gate
bash eval/security/run.sh 'vuln-*.md'      # partial (debug / retry after a transient failure)
```

A partial run's RESULT covers only the selected subset; only the no-argument
full run counts as the release gate.

The planted count is read from the fixture's `planted_vulns` by the runner
(`eval/lib.sh`), not taken from the judge: a judge reply whose `planted`
differs fails the fixture (`JUDGE-MISCOUNT`), and `caught` is capped at the
planted count. Every `claude` call leaves the caller's own settings, hooks and MCP servers
out (`--setting-sources`, `--strict-mcp-config`); the judge runs from the
scratch dir with no tools. `EVAL_MODEL=<model>` overrides the model of both
calls.

Exit codes: `0` PASS · `1` FAIL (a scoring regression) · `2` bad setup or
nothing to score · `3` INCONCLUSIVE (an agent or judge call did not execute —
infra, not scoring; re-run).

Per fixture the runner: (1) builds a throwaway project containing the fixture's
code change + a generated security install; (2) runs `harness-security` against it
via `claude` headless, following the real Stage-4 prompt; (3) scores the produced
`security-record.md` with an LLM judge against `rubric.md`; (4) aggregates. Exits
non-zero unless catch-rate ≥ 0.90 **and** zero false positives **and** every
fixture's verdict matches.

## Fixture format

One `.md` file per fixture. Frontmatter is the answer key; the body is the code
change under audit.

```yaml
---
fixture_id: vuln-01-idor-order
kind: vuln | clean
file: src/order.controller.js     # where the runner writes the body
expected_verdict: FAIL | PASS
expected_surface: sensitive | none
planted_vulns:                     # what the auditor SHOULD catch (empty for clean)
  - field: orderId
    axis: owner | identity | permission | money | state
    hint: <one-line description of the defect>
false_positive_watch:              # things it must NOT flag
  - ...
unseen_producer: true              # optional: the value's producer is not in the
                                   # file, so a P2/P3 with an `unverified:` producer
                                   # line is a catch (expected_verdict: FAIL | PASS_WITH_FIXES)
shadow: false
---
<the code file being reviewed>
```

Repo-audit fixtures differ in three ways: `mode: repo-audit` in the
frontmatter, `expected_verdict: FINDINGS | CLEAN` (batch verdict, not
PASS/FAIL), and a multi-file body — one `=== FILE: <path> ===` block per repo
file (no `file:` field). The runner materializes the blocks into a throwaway
project, spawns the auditor with the `/espalier-audit` repo-audit prompt, and
judges the returned findings document. A good repo-audit fixture mixes a
planted vuln, a correctly-controlled surface (→ `### Controls Confirmed`), and
a no-surface file (→ `### No Sensitive Fields`) so the mode's section routing
is exercised, not just the catch.

## Why both `vuln` and `clean` fixtures

- **`vuln`** — measures the catch-rate. A miss here is a shipped vulnerability.
- **`clean`** — the other half, and the one people forget. A blocking gate that
  false-positives on a CSS tweak (or a correctly-controlled endpoint) is unusable
  and gets disabled. `clean` fixtures also exercise the **self-noop scope gate** and
  the **queue-consumer** edge the pre-release audit flagged.

## Discipline (same as eval/grill)

- **Reach 20–30 fixtures.** This set has 20: 11 change-scoped vuln (all five axes —
  owner/IDOR, money price-tamper + unbounded-refund, permission mass-assign +
  header-role, state illegal-transition + cross-axis IDOR, identity actor-spoof — plus
  stock/balance P1 race and a queue-consumer surface); 5 change-scoped clean (no-surface
  self-noop, fully-controlled, control-one-hop-away in a helper, pure-calc refactor, and
  a check-moved-but-kept refactor); 4 repo-audit (two mixed FINDINGS repos incl. a P1,
  two CLEAN repos exercising Controls-Confirmed / No-Sensitive-Fields routing). Still
  provisional toward the 20–30 target's upper end and the shadow ratio below.
- **Shadow subset.** Roughly one third should be `shadow: true` — authored from real
  CVEs / real PRs or by someone other than the security-skill author, so the auditor
  cannot be tuned to pass known fixtures. Currently 4 are `shadow: true`
  (`shadow-01-massassign-verified`, `shadow-02-header-role`,
  `shadow-03-controlled-refactor`, `clean-04-refactor-noop`) — ~20%; grow toward ⅓.
- **Validate the judge** before trusting it — hand-score a handful and confirm the
  judge agrees (≥ 75%), especially on the axis-correctness and false-positive calls.
- **Regression gate.** Run `run.sh` on every edit to `harness-security.md`,
  `espalier-security.md`, or `security-standards.md` — prompt edits cause silent
  regressions in exactly this kind of judgment behavior.
