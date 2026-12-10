# /espalier — Triage (lane selection)

> Loaded by the espalier router at Before Starting step 4, when the
> invocation carries no lane flag (`--quick`, `--simple`, `--full`). Read
> once, before Stage 0. `espalier/pipeline.md` stays the contract for the
> stages that run. Verbatim procedure.

The triage step does two things for a plain `/espalier <requirement>`, in
this order: it GRILLS the requirement — the questions only the requester
can answer are asked here, once, whichever lane follows — and then it picks
the lane for the requirement as grilled: the quick lane (`stages/quick.md`
— no spec review, no approval gate, no security auditor; the change is
made, reviewed once, RECORDED in its change folder and delivered as the
usual two pull requests) or the full pipeline. The pick measures REACH —
how far the change lands. Vagueness is the grill's to remove, not a reason
by itself to run the full pipeline. `--simple` is never triage's pick: that
lane is the human's to ask for.

### When triage does not run

Checked in this order; the first that holds decides, and none of them
prints a triage line:

| Condition | Lane |
|-----------|------|
| `--full` on the invocation | full |
| `--quick` on the invocation | quick (`- Routed: flag`), with no grill — the human's call; the reach check and the reviewer still guard it |
| `--simple` on the invocation | simple, exactly as `stages/simple.md` writes it |
| Session Resumption found a tail-matching `IN_PROGRESS` run | the lane that run's state file records |
| `interactivity_mode` = unattended (CI, a maprun worker, a headless run) | full |
| `stage_opt triage` = off (the key is absent or not `on`) | full |
| the requirement adopts a `Status: FILED` skeleton (Session Resumption step 5) | full — a filed slice or cut arrives with a contract to honour |

```bash
. espalier/hooks/drift-helpers.sh
[ "$(interactivity_mode)" = unattended ] && TRIAGE=off || TRIAGE=$(stage_opt triage)
```

When the step does not run, the grill is where it always was: Stage 1 of
the lane that runs (`espalier-requirements` step 5).

### The grill (first — before the estimate)

**A record an earlier session saved is used, not asked again.** Before
grilling, look for one:

```bash
find espalier/changes -mindepth 3 -maxdepth 3 -name triage-grill.md 2>/dev/null
```

A hit whose folder tail (the part after the `YYYY-MM-DD-` prefix) matches
this requirement's `{kebab}`, in a folder with no `pipeline-state.md`, is
this requirement grilled by a session that ended before Stage 1: print
that file as the grill record, do NOT run the grill, keep that folder —
its `{slug}`, date included — as this run's change folder, and go to the
estimate. No hit → grill now.

Run `espalier/skills/espalier-grill/SKILL.md` in `spec` mode on the request
text, with `reqs_path: pending` — its Steps 0 to 2 as written: the signal
count and tier, the blind-spot pass against `rules/` and `wiki/`, the
requester brief when it applies, and the questions, one at a time, each
answered from the code first and asked only when the code cannot answer.
`--no-grill` on the invocation skips it (`SKIPPED: --no-grill`).

No change folder exists yet, so the grill's Step 3 has nowhere to write.
End the grill by printing its record — this block, verbatim, is what
Stage 1 writes into `requirements.md` / `requirements-notes.md` as its
FIRST act, before anything else is drafted:

```
grill: {GRILLED (light) | GRILLED (full) | SKIPPED: crisp | SKIPPED: --no-grill}
- decided: {one line per resolved decision — the criterion or scope line it becomes}
- asked: {each question and its answer, one line}
- open: {each unanswered question with its conservative default — or none}
- convention notes: {each rules/ or wiki/ path consulted and its verdict — or none}
```

**Save it before the estimate** — when the grill asked anything (`GRILLED
(light)` / `GRILLED (full)`; a `SKIPPED` verdict holds no answer and
writes nothing). The printed block lives only in this conversation, and a
session that ends before Stage 1 would lose the requester's answers.
Derive `{type}` and `{slug}` now, exactly as the router's State File
Format derives them, and write the block, verbatim, with the Write tool
to `espalier/changes/{type}/{slug}/triage-grill.md`. That is the only
thing this step puts on disk: no state file, no branch, nothing else in
the folder. Stage 1 copies the record into the two requirement files and
leaves this file where it is — the raw answers, part of the change's
record.

### The estimate (read-only, before any folder exists)

Made on the requirement AS GRILLED — the request plus the record's
`decided:` lines. No agent spawn, no file write. Read what the requirement
names and nothing more: the request text; `espalier/rules/engineering-structure.md` (the
layers); the sections of `espalier/wiki/critical-paths.md` and
`espalier/wiki/data-models.md` the request touches; a glob or grep to find
the files the request names. Then answer four questions.

| # | Question | Quick only when |
|---|----------|------------------|
| 1 | Reach | the change lands in at most 3 source files (tests and their fixtures are not counted), all in ONE layer of `engineering-structure.md` |
| 2 | Shape | no data-model change (a schema, a migration, a persisted field added, removed or retyped) and no public-interface change (a route, an exported signature other modules call, an event or message shape, a config key, a CLI flag) |
| 3 | Sensitive floor | it reads or writes no value on the five risk axes (money / identity / permission / owner / state) and does not change what a flow in `wiki/critical-paths.md` DOES — what it checks, computes, stores, sends or returns, or the order it does it in |
| 4 | Fit | it is one change — not several bundled, not a `simplify_from` cut, not work `/espalier-map` should plan — and the grill left nothing open: its verdict is `SKIPPED: crisp` or `GRILLED (light)` and the record's `open:` line is `none`, so the acceptance criteria can be written from the request and the answers. (`SKIPPED: --no-grill`: only when they can be written from the request alone.) |

Question 3 is about the flow, not the file. A file `critical-paths.md`
names is a reason to look closer, not a failure by itself — in a small
project that page names every source file, and a rule keyed on the file
would send every change to the full pipeline. An edit that is ONLY a
message, a label, a log line or a comment inside such a file does not fail
question 3; an edit to a condition, a calculation, a call, what is stored
or what is returned does. Cannot tell which from the request → it fails.
Passing question 3 decides nothing else: a text-only change still has to
pass Reach, Shape and Fit. "Make the message friendlier" names no wording:
the grill asks for it. Answered, the wording is a `decided:` line and the
change can be quick; unanswered, it is an `open:` default nobody chose, and
the change is `full`, where the approval gate puts that default in front of
the human. A requirement that took a `GRILLED (full)` grill is `full` too:
one that needed that many questions is read back and approved before any
code.

All four hold → `quick`. Any one fails → `full`. **Unsure on any → `full`**:
a file you could not locate, a layer you could not name, a field whose axis
you could not rule out, a request you would have to ask about. The full
pipeline on a small change costs time; the quick lane on a change that
crosses a trust boundary costs the auditor, and on a vague one it builds
the wrong thing with nobody having approved it.

### The line

Print ONE line, then proceed — no question:

```
triage: quick — {grill verdict}; {n} file(s) in {layer}; no data-model or interface change; nothing sensitive, no critical flow changed. No spec or approval gate; the change is recorded and delivered as usual (--full for the full pipeline)
triage: full — {the first failing question, with the path or the wiki/rules citation behind it} (--quick to skip the spec anyway)
```

On `quick`, read `stages/quick.md` now and run as a quick run with
`- Routed: triage` in the Status block; its brief is written from the
grill record. On `full`, Stage 1 writes the record into `requirements.md`
and `requirements-notes.md` first and does NOT grill again — the
requester is never asked the same thing twice. A dirty working tree is no
obstacle: the quick lane commits by path, as the full lane does.

The requester may push back in their next message ("run it in full"):
adopt their lane. Toward full that is the quick lane's escalation, minus
its question — they have just answered it — and, as there, minus a second
grill: this step's record stands.

### After the pick

Triage is an estimate made before any code exists. The quick lane checks it
against the fact twice (`stages/quick.md`): the **reach check** reads the
real diff after Stage 3, and the reviewer files a risk-axis finding as
`[quick-escalate]`. Either one, or a brief that cannot be written without a
question, escalates to the full pipeline — with the human's consent, since
the requirement was never approved.
