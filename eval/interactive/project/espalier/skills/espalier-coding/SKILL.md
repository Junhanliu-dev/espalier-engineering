---
name: espalier-coding
description: >-
  How shop-orders implements features — the per-layer spec map, the
  project-specific implementation checklist, and the lean solution-selection
  rule. Load BEFORE writing any code in shop-orders; used by harness-coder at
  Stage 3 (implementation — including its folded test-writing duty), the
  contract phase, and on fix rounds.
  Triggers: "implement", "add feature", "write code", "which layer does this
  go in", "layer spec".
---

# Coding Skill

## How This Project Adds Features
A feature is built bottom-up through the three layers, touching only the ones it needs:

1. **Store** (`src/store/orders-store.js`) — only if the feature needs a new way to read or
   write the file. Most features do not: they reuse `loadOrders` / `saveOrders`.
2. **Service** (`src/service/orders.js`) — add an exported function taking `path` first.
   Guards at the top, then load → change → save, return the affected order. A status
   change is a one-line call to `transition(path, id, from, to)`. Output shaping goes
   in `src/service/format.js`.
3. **CLI** (`src/cli/main.js`) — add an `else if (cmd === '...')` branch that converts
   the arguments, calls the service, and prints through `formatOrder`; add the command
   to the usage line.
4. **Test** (`test/orders.test.js`) — a `test()` for the new rule and one for its
   rejection, against a fresh temp file.

## Layer Specs
- Read `espalier/skills/espalier-coding/specs/cli.md` when working in `src/cli/`
- Read `espalier/skills/espalier-coding/specs/service.md` when working in `src/service/`
- Read `espalier/skills/espalier-coding/specs/store.md` when working in `src/store/`

## Implementation Checklist
- [ ] The rule lives in `src/service/`; the CLI branch only converts, calls, and prints
- [ ] No `node:fs` import outside `src/store/`; no `console.log` outside `src/cli/`
- [ ] Service function takes `path` first and throws `Error` with a readable message on bad input
- [ ] Guards run before `loadOrders`/`saveOrders`, so a rejected call leaves the file unchanged
- [ ] Status changes go through `transition()`; a new status is added to `STATUSES`
- [ ] Amounts stay integer cents in `amountCents`; dollars appear only in `formatAmount`
- [ ] A new stored field is readable when absent from orders already on disk
- [ ] New CLI command is listed in the usage line in `src/cli/main.js`
- [ ] A new `src/` file is added to the `build` script in `package.json`
- [ ] Relative imports end in `.js`; built-ins use the `node:` prefix; named exports only
- [ ] No new dependency — the project has none

## Before Writing Code
The canonical pre-coding sequence (identify layer → read spec → find 1-2
reference files → follow the template exactly → climb the Solution Selection
Ladder) lives in `espalier/agents/harness-coder.md` ("Before Writing ANY
Code") — follow it from there; it is deliberately not restated here so the two
files cannot drift. This skill adds the project-specific parts: the Layer
Specs map and the Implementation Checklist above. Verification is one
call — `exit_gate` with your test files ("Verify in One Call" in the same
agent file) — never a runner, a type-checker, and a formatter in three.

## How This Skill Applies by Stage

The layer map above is stage-agnostic; which parts carry the weight changes
with the context the pipeline loaded this skill in:

- **Stage 3 — implementation (code AND, folded, its tests).** The whole
  skill applies: the layer spec for
  every layer touched, the full Implementation Checklist, the Solution
  Selection Ladder before choosing the change's shape.
- **Test writing (Stage 3 folded duty / contract phase / serial test
  pass).** Layer specs still govern WHERE tests live and
  what naming/structure they follow; the ladder applies to test code too —
  reuse the project's existing test helpers, fixtures, and factories before
  writing new ones, and a new test-only dependency is still a NEW dependency
  (needs its `requirements.md` line). The test recipes themselves (abuse
  tests, failure-mode tests) are canonical in
  `espalier/agents/harness-coder.md` and
  `espalier/skills/espalier-security/SKILL.md`, not here.
- **Fix rounds — review re-spawns.** Scope is the findings, nothing else:
  re-read only the spec(s) for the layers the fix touches, make the smallest
  convention-compliant change that clears the finding, and never "improve"
  adjacent code the finding didn't name. The checklist applies to what the
  fix DID touch; record the delta in coding-report.md.

## Solution Selection (keep it lean)
Best convention-compliant solution wins: conventions first, correctness within
them, clarity then brevity break ties. Reuse what the project already has
(reference files, `espalier/wiki/`) before writing new code; where conventions
are silent on the mechanism, prefer stdlib → native platform feature →
already-installed dependency; NEVER add a new dependency without a
`requirements.md` line naming it. Build nothing the requirement didn't ask
for. The full ladder lives in `espalier/agents/harness-coder.md` — it is the
coder's rule, and the reviewer checks against it (advisory, plus the
new-dependency and cryptic-public-name gates). Write it readable as you go:
named constants over magic values, guard clauses over nesting, small
intent-named functions — defaults canonical in
`espalier/agents/harness-coder.md` ("Write It Readable") and
`espalier/rules/coding-standards.md` ("Readable by Default").
