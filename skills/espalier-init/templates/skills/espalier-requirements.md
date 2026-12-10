---
name: espalier-requirements
description: Requirements analysis skill - decompose requirements into actionable specs
---

# Requirements Analysis

## Purpose
Transform a user requirement into a structured specification that coding and review
agents can execute against without ambiguity.

## Output Format

For every requirement, produce:

### 1. Requirement Summary
- **What:** One sentence describing the feature/fix
- **Why:** Business motivation
- **Who:** Affected users/systems

### 2. Acceptance Criteria
List concrete, verifiable conditions:
- [ ] When {action}, then {expected result}
- [ ] {boundary condition} is handled by {behavior}
- [ ] {error case} results in {specific response}

### 3. Scope Definition
- **In scope:** {exactly what will be changed}
- **Out of scope:** {explicitly excluded to prevent scope creep}
- **Files likely touched:** {predicted based on architecture knowledge}
- **Layers involved:** {which architectural layers}

### 4. Technical Considerations
- Dependencies on external services?
- Data model changes needed?
- Breaking changes / backwards compatibility?
- Performance implications?

### 5. Task Decomposition
One line in `requirements.md` — `Tasks: tasks.md ({N} tasks)` — and the plan
itself in `tasks.md` beside it, written AFTER the grill has resolved the
requirement (step 6 below). `tasks.md` is the order of work, not the
contract: the coder builds to the acceptance criteria above, in the order
`tasks.md` gives.

```markdown
# Tasks: {slug}

## T1 — {what this task delivers, one clause}
- After: none
- Files: {path} (new) · {path} (edit)
- Signatures: `{name}({params}): {return}` — every function, type, route or
  schema field this task adds or changes, as it will read in the code;
  `none` when the task changes bodies only
- Done when: {one observable condition — a named test passes, a command
  prints X, a criterion above holds}
- Criteria: {the acceptance criteria this task serves, quoted short}

## T2 — …
- After: T1
```

Rules for the list:
- **Dependency order.** `After:` names the tasks whose output this one needs
  (`none`, or `T1, T3`). No cycles; a task never needs one listed later.
- **Atomic.** One task is one coder's bounded work — one seam: a schema list
  with its hooks and tests; one screen with its hook and its GraphQL
  documents; one resolver with its abuse tests — usually three to five
  files. The test of a good size is that a coder starting fresh finishes it
  with its instructions still at full strength. When unsure, split.
- **Concrete.** Real paths from the code you read, never a directory or
  "the service layer". A signature you cannot write yet is a question for
  the grill, not a blank.
- **Verifiable.** `Done when:` is something the exit gate or a reader can
  check without judgement. "Works correctly" is not a done condition.
- **Complete.** Every acceptance criterion is served by at least one task,
  and tests ride the task whose code they prove.
- A change that is one seam has ONE task. Do not invent a second.

Splitting changes DISPATCH only: the panel still reviews the COMBINED diff
once. The contract phase stays one spawn; a contract too large for one
spawn hands off (the coder's Handoff protocol).

### References (when the requester named a model)

When the requirement points at code as the model — "like `X` does", "the
same semantics as `vendor/rate-limiter`", a file, a folder, a library, a
URL — record it, one line each, under `## References`: the path (or URL)
and what to take from it (semantics, a shape, a protocol — never "copy
it"). The section exists only when the requester named one; the context
pack carries it as `- References:`, the coder reads it before the layer's
reference files, the reviewer checks fidelity to it. A reference that
contradicts a project convention is settled here, by the grill, not by
the coder.

### Contract and notes (what requirements.md holds)

The five sections above — plus `## Open Questions`, `## Convention Notes`,
`## Known Pitfalls` when knowledge was recalled,
`## References` when the requester named a model, and `## Retired
Surface` when a simplify cut filed the change — are the CONTRACT: what the coder builds to, what the reviewer checks against, the
text the human approves at the Requirements Approval Gate. Derivation,
alternatives considered, what was settled for next time, and the grill's
full question-and-answer record go to `requirements-notes.md` in the same
change directory, under the same headings, linked once from the Requirement
Summary as `Notes: requirements-notes.md`. Frontmatter is unchanged. The
Stage 2 review files a heading outside the contract set as a P2 with Fix =
"move to requirements-notes.md"; before the first coder spawn the
orchestrator prints the same list (`req_shape_check`) as information only —
nothing is refused on size, the human approved this text.

## Process
1. Read the requirement carefully
2. Read relevant wiki/ files for business context
3. Read engineering-structure.md to understand affected modules
4. Produce the structured output above — draft the FULL requirements doc first,
   so the grill has a document for its inline writes to land in (same order as
   the fix lane: draft, then grill).
5. **Grill the requirement — once.** When the triage step already grilled
   it (the orchestrator holds a `grill:` record — `stages/triage.md` → The
   grill), do NOT invoke the grill again: write the record into the draft
   first — each `decided:` line into the criterion or scope line it
   resolves, each `open:` line under `## Open Questions` with its default,
   the convention notes under `## Convention Notes`, the `asked:` lines
   into `requirements-notes.md` under `## Resolved by grill` — and record
   the record's verdict. Otherwise:
   unless the pipeline passed `--no-grill`, invoke the
   `espalier-grill` skill in `spec` mode on the draft. Pass `familiarity: low`
   ONLY when the requester's own words say the area is new to them ("I don't
   know this module", "never touched the auth code") — never from your read
   of them; the grill then reads the map to them first (its Step 1.6). Grill interrogates the
   requirement (adaptive depth — it may skip a crisp one) and writes resolved
   decisions into the Acceptance Criteria and Scope Definition sections above.
   Record its verdict (`GRILLED (light)` / `GRILLED (full)` /
   `SKIPPED: <reason>`) — the orchestrator logs it to pipeline-state.md.
6. **Write `tasks.md`** from the resolved requirement (section 5 above) and
   set the `Tasks:` line. A decision the grill changed changes the tasks —
   write them last, never before the grill.

## Anti-Patterns
- NEVER start coding without acceptance criteria
- NEVER assume scope — ask if unclear
- NEVER combine unrelated changes in one requirement
