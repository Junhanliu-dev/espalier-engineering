---
name: espalier-doctor
description: Periodically re-scout the codebase to catch Espalier-artifact drift that file-diff detection misses — silent refactors and pre-clone drift
---

# Espalier Doctor

A periodic deep check. Catches what the post-merge file-diff detector and the
reviewer cannot: silent refactors that change no file structure, and drift that
landed before this clone existed (the drift sidecar is per-clone).

The doctor only FLAGS — it writes sidecar rows and a report, it never edits a
doc. Refresh is always `/espalier-prune`.

## When to Use

- "/espalier-doctor" — run a drift scan now
- Surfaced by the Stage 0 pre-flight when `doctor_due()` is true
- A non-blocking reminder at `git push` time when a scan is overdue

## Trigger

```
/espalier-doctor [--quick | --full | --since <sha>]
```

| Mode | Scope | Cost |
|------|-------|------|
| `--quick` (default) | re-scout architecture, CI, data-models, critical-paths, external-services | ~3 min |
| `--full` | every shipped scout prompt (also coding-patterns, unwritten-rules, per-layer specs) | ~8 min |
| `--since <sha>` | the `--quick` artifacts, plus the layer spec (`skills/espalier-coding/specs/{layer}.md`) of every layer whose directory — its `dir` in `rules/engineering-structure.md` — holds a file listed by `git diff --name-only <sha>..HEAD`; when that list has no file outside `espalier/`, no scout runs (stamp and report only) | varies |

## What It Does

```bash
. espalier/hooks/drift-helpers.sh
```

For each artifact in scope (see Scout Mapping):

1. Spawn the matching scout (prompts in `espalier/.scout-prompts.md`) against the CURRENT codebase —
   each distinct scout ONCE per run, its JSON reused for every artifact
   mapped to it (`--full` maps 1.3, 1.8 and 1.10 to two artifacts each),
   and not at all when its JSON for the current commit is already in this
   session (that file's "Running a scout and rendering its output").
2. Render the proposed content from the scout's JSON by that section's
   render rule — the current artifact, edited where the JSON contradicts
   or adds a fact — and two-way diff it against the current artifact file.
3. If MATERIALLY different (that section's "Material or not": a fact
   changed — never a different example, wording or order), flag it:
   ```bash
   mark_stale "<artifact>" "$(git rev-parse HEAD)" "doctor: scout drift"
   ```
   If the scout confirms the artifact is current AND it carries a stale row
   from an earlier false positive, retire that row:
   ```bash
   clear_stale "<artifact>"
   ```

On completion, stamp the run and write a report:

```bash
doctor_stamp "$(git rev-parse HEAD)"
```

Before stamping, add the rules **contract drift** line — `awk` only, so it
runs in `--quick` too:

```bash
. espalier/hooks/drift-helpers.sh
N=0; M=0
for f in espalier/rules/*.md; do
  n=$(contract_drift_lines "$f" | grep -c .); [ "$n" -gt 0 ] && { N=$((N + n)); M=$((M + 1)); }
done
echo "contract drift: $N line(s) in $M rule file(s)"
```

`contract_drift_lines FILE` lists the lines of a rule file that carry what
the rules Writing Contract (`espalier/.scout-prompts.md`) keeps out — a
commit SHA, a date, a PR number, a shell command, a history phrase — as
`LINE<TAB>KIND<TAB>TEXT`. The report carries the total and the per-file
lines; the Stage 0 pre-flight's STALE line gains ` · drift=N` when N > 0.
Report only — the refresh is `/espalier-prune`, under its Removed-rules
ledger, when the human chooses.

`doctor_stamp` records the run in the gitignored `espalier/.doctor-last-run`, so
`doctor_due()` resets for THIS clone. When the scan runs in the weekly
maintenance lane, ALSO write the tracked shared stamp at session end —
`doctor_stamp_shared` under Multi-Developer Discipline below (clean/dirty
semantics; the end-of-session restamp rule applies). Write a timestamped human
summary to the gitignored `espalier/.drift-report.md`: artifacts scanned,
flagged, confirmed-current.

## Cadence

The cadence is chosen at `/espalier-init` (Phase 0 Q3) and stored in the tracked
`espalier/.doctor-cadence` (one line, e.g. `cadence: weekly`):

| `cadence:` | `doctor_due()` fires |
|-----------|----------------------|
| `every-change` | every Stage 0 pre-flight |
| `weekly` | first activity after 7 days |
| `monthly` | first activity after 30 days |
| `manual` | never automatically — only an explicit `/espalier-doctor` |

`doctor_due()` (in `drift-helpers.sh`) compares the tracked cadence against the
gitignored `espalier/.doctor-last-run` stamp. It is activity-gated — an idle
repo never triggers a scan (no commits = no drift). It is checked at the
`/espalier` and `/espalier-fix` Stage 0 pre-flights and as a non-blocking
reminder in `pre-push-gate.sh`. To change the cadence, edit `.doctor-cadence`
directly — bootstrap writes it once and never auto-rewrites it.

## Multi-Developer Discipline

On a multi-developer repo the doctor is a **scheduled singleton, not a
concurrent free-for-all**: run it as part of the weekly maintenance flow on
the canonical branch (`canonical-branch` in `espalier/.espalier-config`),
via the temporary-worktree flow described in `/espalier-prune`'s
Multi-Developer Discipline section — one scan per interval, one maintenance
PR carrying the scan's prune refreshes. Prune and promotion have their own
lanes (see that section's per-mechanism table).

**The shared stamp (tracked `espalier/.doctor-stamp`).** The doctor is the
stamp's ONLY writer. At the END of the maintenance session, write it and
commit it as its own commit in the weekly maintenance PR:

```bash
. espalier/hooks/drift-helpers.sh
N=$(stale_files | grep -c . || true)
if [ "$N" -eq 0 ]; then
  doctor_stamp_shared "$(git rev-parse HEAD)" clean
else
  doctor_stamp_shared "$(git rev-parse HEAD)" "dirty:$N"
fi
git add espalier/.doctor-stamp
git commit -m "docs: espalier doctor stamp ($( [ "$N" -eq 0 ] && echo clean || echo "dirty:$N" ))"
```

Semantics `doctor_due()` enforces team-wide: only a `clean` stamp satisfies
everyone; a `dirty:<N>` stamp satisfies ONLY this clone (via the local stamp
the doctor keeps writing) — a shared stamp must never mean "scan complete"
while the findings sit unrefreshed. **End-of-session rule:** the stamp records
the state at the end of the maintenance session, not the first scan — if the
same session's prune cleared every finding, RE-RUN the doctor (fast on a
now-clean tree) so the PR carries a `clean` stamp; otherwise a `dirty:N`
stamp whose findings were already fixed in the same PR would keep
`doctor_due()` firing team-wide forever. The file is ONE line, whole-file
last-writer-wins — never append, never union-merge it (no `.gitattributes`
entry may ever be added for it). Two doctors in one interval is a rota
failure; if their stamps conflict, the resolution is one line vs one line:
**keep the newer line** (or either `clean`).

## Scout Mapping

| Artifact | Scout | In `--quick`? |
|----------|-------|---------------|
| `rules/engineering-structure.md` + `wiki/architecture.md` | 1.2 | yes |
| `rules/development-process.md` | 1.5 | yes |
| `wiki/data-models.md` | 1.8 | yes |
| `wiki/critical-paths.md` | 1.9 | yes |
| `wiki/external-services.md` | 1.10 | yes |
| `rules/coding-standards.md` | 1.3 + 1.6 (merge before diff) | `--full` only |
| `rules/security-standards.md` | 1.11 — discovered sections only (see espalier-prune's fixed-vs-discovered note) | `--full` only |
| `rules/production-standards.md` | 1.3 + 1.10 + 1.8 — `{discovered}` cells only (merge before diff) | `--full` only |
| `skills/espalier-coding/specs/{layer}.md` | per-layer spec scout | `--full` only |

## Scout Prompts (shipped file)

Read the prompts from `espalier/.scout-prompts.md` — they are NOT embedded here. The file is copied into this project at init. Spawn the scout(s)
mapped to each artifact in scope (Scout Mapping above); run each as an
Agent/Task scout against the current codebase. `/espalier-prune` reads the same
file, so the two can never drift apart.

## Config Advisories (report-only)

While writing the report, check one shipped-but-unused opt-in and, when it
applies, add ONE plain advisory line (the doctor has no severity levels and
this adds none):

- `hook-parallel-gates` absent from `espalier/.espalier-config` AND ≥ 3
  changes have reached Stage 7 — counted per change, not per row (one
  change writes several `| 7 |` rows: `VERIFIED`, one per commit, …):
  `grep -rlE '^\| 7 \| ' espalier/changes --include=pipeline-state.md 2>/dev/null | wc -l` →
  report: `hook-parallel-gates not set — if build/lint/tests are
  independent, opting in saves ~40% per gated push (see docs). Opt in only
  when the three discovered commands are truly independent (the init-time
  question's caveat).`

Report-only: never write the key — discovery proposes, the human confirms.

## What This Skill Does NOT Do

- Does not edit any artifact — it only flags (`mark_stale`) and reports.
- Does not refresh — that is `/espalier-prune`.
- Does not run on an idle repo — `doctor_due()` is activity-gated.
