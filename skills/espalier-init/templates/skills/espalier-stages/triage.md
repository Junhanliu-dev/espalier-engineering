# /espalier — Triage (lane selection)

> Loaded by the espalier router at Before Starting step 3, when the
> invocation carries neither `--simple` nor `--full`. Read once, before
> Stage 0, and kept resident until the re-check below has run.
> `espalier/pipeline.md` stays the contract for the stages that run.
> Verbatim procedure.

Triage picks the lane for a plain `/espalier <requirement>`: the simple
lane (`stages/simple.md` — the result stays uncommitted for a human, no
records, no pull request, no security auditor) or the full pipeline. It
measures REACH — how far the change lands — not how vague the request is;
vagueness is the grill's question and is answered in either lane.

### When triage does not run

Checked in this order; the first that holds decides, and none of them
prints a triage line:

| Condition | Lane |
|-----------|------|
| `--full` on the invocation | full |
| `--simple` on the invocation | simple, exactly as `stages/simple.md` writes it (its pre-checks REFUSE — the human asked for the lane) |
| Session Resumption found a tail-matching `IN_PROGRESS` run | the lane that run's state file records |
| `interactivity_mode` = unattended (CI, a maprun worker, a headless run) | full |
| `stage_opt triage` = off (the key is absent or not `on`) | full |
| the requirement adopts a `Status: FILED` skeleton (Session Resumption step 5) | full — a simple run never adopts one |

```bash
. espalier/hooks/drift-helpers.sh
[ "$(interactivity_mode)" = unattended ] && TRIAGE=off || TRIAGE=$(stage_opt triage)
```

### The estimate (read-only, before any folder exists)

No agent spawn, no file write. Read what the requirement names and nothing
more: the request text; `espalier/rules/engineering-structure.md` (the
layers); the sections of `espalier/wiki/critical-paths.md` and
`espalier/wiki/data-models.md` the request touches; a glob or grep to find
the files the request names. Then answer four questions.

| # | Question | Simple only when |
|---|----------|------------------|
| 1 | Reach | the change lands in at most 3 source files (tests and their fixtures are not counted), all in ONE layer of `engineering-structure.md` |
| 2 | Shape | no data-model change (a schema, a migration, a persisted field added, removed or retyped) and no public-interface change (a route, an exported signature other modules call, an event or message shape, a config key, a CLI flag) |
| 3 | Sensitive floor | it reads or writes no value on the five risk axes (money / identity / permission / owner / state) and touches no file or flow `wiki/critical-paths.md` names |
| 4 | Fit | it is one change — not several bundled, not a `simplify_from` cut, not work `/espalier-map` should plan |

All four hold → `simple`. Any one fails → `full`. **Unsure on any → `full`**:
a file you could not locate, a layer you could not name, a field whose axis
you could not rule out. The full pipeline on a small change costs time; the
simple lane on a change that crosses a trust boundary costs the auditor.

### The line, and the fallback

Print ONE line, then proceed — no question:

```
triage: simple — {n} file(s) in {layer}; no data-model or interface change; nothing sensitive. The result stays uncommitted and no PR opens (--full for the full pipeline)
triage: full — {the first failing question, with the path or the wiki/rules citation behind it} (--simple for the human-review lane)
```

The requester may push back in their next message ("run it in full", "this
is trivial") before the approval gate: adopt their lane. Toward full, that
is the promotion below; toward simple, it is allowed only while nothing has
been written — otherwise say so and continue.

On `simple`, run the dirty-tree pre-check of `stages/simple.md` BEFORE its
folder is created. A triage-routed run never refuses on it — it falls back:

```bash
DIRTY=$(git status --porcelain -- . ':(exclude)espalier/')
[ -n "$DIRTY" ] && echo "triage: simple is not available — the tree is dirty outside espalier/ ($(printf '%s\n' "$DIRTY" | wc -l | tr -d ' ') path(s)); running the full pipeline"
```

Dirty → the full pipeline, from Stage 0, as if triage had said `full`.
Clean → read `stages/simple.md` now and run as a simple run, with ONE extra
line in the Status block, directly under `- Mode: simple`:

```markdown
- Routed: triage
```

That line is what resumption and the re-check key off. A run the human
started with `--simple` never carries it.

### The re-check (after Stage 1, before Stage 2 — triage-routed runs only)

The estimate was made before the requirement was written. When Stage 1
returns (grill verdict recorded), read the finished `requirements.md` —
`Files likely touched`, `Layers involved`, `## Technical Considerations`,
the acceptance criteria — against the same four questions. The grill's tier
is not one of them: a vague small change stays simple.

- **Still simple** → append `; triage: simple confirmed` to the Stage 1 row's
  Notes and continue to Stage 2.
- **No longer simple** → promote, in ONE bash with no agent in flight:

  ```bash
  . espalier/hooks/drift-helpers.sh
  triage_promote "$SLUG" "$TYPE" "{the failing question, ≤ 80 chars}"
  ```

  `triage_promote` moves `espalier/.simple/{slug}/` to
  `espalier/changes/{type}/{slug}/`, drops `- Mode: simple`, rewrites the
  routing line to `- Routed: triage (promoted: {reason})`, and prints the
  new folder. It refuses (exit 1, nothing moved) when the destination
  exists or the run has reached Stage 3. Then print
  `triage: promoted to the full pipeline — {reason}`, drop `stages/simple.md`
  from consideration (every path reads `espalier/changes/{type}/{slug}/`
  again), run the router's Stage 0 Pre-Flight now — it was skipped — and
  continue at Stage 2 as a full run: two-question approval gate, the
  two-agent panel, the contract phase, Stages 7–10.

Promotion is one-way and ends at the approval gate. Once Stage 3 starts the
lane is fixed: a simple run that turns out to touch a sensitive value is
caught by the reviewer's Security-Aware checks (`stages/simple.md` →
Stage 4), not by a late move — nothing is committed in that lane to move.

### Resumption

A plain invocation resumes a tail-matching simple run only when its state
file carries `- Routed: triage`; a run started with `--simple` still
resumes only under `--simple`. A promoted run is an ordinary change folder
and resumes as one.
