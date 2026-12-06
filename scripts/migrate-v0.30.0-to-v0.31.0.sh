#!/bin/bash
# Migrate a v0.30.0 Espalier install to v0.31.0.
#
# v0.31.0 moves the verification a human review waits on from CI to the
# machine the pipeline runs on:
#
#   The full suite, before anything is pushed. Stage 7 (both lanes) and the
#   --simple Final Gate start with `full_gate`: the installed gate's build,
#   typecheck and lint as concurrent jobs, then EVERY test — not the scoped
#   tests the coder's exit gate ran. Red → back to the coder; no pull request
#   opens on a tree that has not passed it. The result is written to
#   verify-result.md and copied into the delivery brief.
#
#   Typecheck is a fourth gate command. `run_typecheck` sits beside
#   run_build / run_lint / run_tests in pre-push-gate.sh; the push hook, the
#   coder's exit gate and the full suite all run it.
#
#   CI and deploy verification are opt-in. Stage 8 runs only with
#   `ci-verify: on` and Stage 9 only with `deploy-verify: on` in
#   espalier/.espalier-config; off (the default, and what this migration
#   writes) records a clean SKIPPED row for each.
#
# THIS CHANGES BEHAVIOUR for an existing install: after it, a pipeline run no
# longer waits on CI or deploys. To keep either, set its key to `on`.
#
#   - Pure-copy refresh (backup-on-diff → <file>.pre-v0.31.bak) — these ship
#     verbatim, so a migrated install ends byte-identical to a fresh one:
#       espalier/pipeline.md
#       espalier/skills/espalier/SKILL.md                    the router
#       espalier/skills/espalier/stages/1-2-requirements.md  (deploy question only when deploy-verify is on)
#       espalier/skills/espalier/stages/3-coding.md          (exit gate wording)
#       espalier/skills/espalier/stages/5-6-contract.md      (exit gate wording)
#       espalier/skills/espalier/stages/7-10-delivery.md     (step 0 full suite; opt-in Stages 8 / 9)
#       espalier/skills/espalier/stages/simple.md            (Final Gate runs the full suite)
#       espalier/skills/espalier-fix/SKILL.md                (Stage 7 step 0)
#       espalier/hooks/drift-helpers.sh                      full_gate, stage_opt, exit_gate's typecheck job
#       espalier/.scout-prompts.md                           scout 1.5 returns ci_checks.typecheck
#       espalier/skills/espalier-prune/SKILL.md              (a gate refresh substitutes four commands)
#   - Anchored edit of espalier/hooks/pre-push-gate.sh (it carries the
#     install's own discovered commands and is never copied; backup →
#     pre-push-gate.sh.pre-v0.31.bak): `run_typecheck` is inserted after
#     `run_lint` with a clean no-op body, and the two section functions
#     (`gate_build_lint_section`, `gate_parallel_section`) are replaced by the
#     template's, which run it. The discovered run_build / run_lint /
#     run_tests bodies are untouched. No command is guessed: set the real
#     typecheck command in run_typecheck afterwards (the migrate skill offers
#     to). A gate without the stock section functions is SKIPPED with a
#     record in espalier/.migrations-skipped, never mangled — exit_gate and
#     full_gate report `typecheck: none` there.
#   - espalier/.espalier-config gains `ci-verify: off` and
#     `deploy-verify: off` (append-if-missing; a value already there stays).
#   - In-flight changes are reported, never touched.
#   One new validation check (73 local-verify): totals 63 / 68 / 73.
#
# Usage:
#   bash migrate-v0.30.0-to-v0.31.0.sh [--dry-run] [--yes] [--plugin-dir=<path>]

set -u

DRY_RUN=no
SKIP_PROMPT=no
PLUGIN_DIR="${ESPALIER_PLUGIN_DIR:-}"

for arg in "$@"; do
  case "$arg" in
    --dry-run)       DRY_RUN=yes ;;
    --yes)           SKIP_PROMPT=yes ;;
    --plugin-dir=*)  PLUGIN_DIR="${arg#--plugin-dir=}" ;;
    -h|--help)       sed -n '2,56p' "$0"; exit 0 ;;
    *) echo "ERROR: unknown flag: $arg (use --help)" >&2; exit 2 ;;
  esac
done

log() { echo "[migrate v0.30.0→v0.31.0] $*"; }
die() { echo "[migrate v0.30.0→v0.31.0] ERROR: $*" >&2; exit 1; }

[ -d espalier ] || die "no espalier/ dir — run from the target project root."

# --- Locate plugin templates --------------------------------------------------
if [ -z "$PLUGIN_DIR" ]; then
  _self_root="$(cd "$(dirname "$0")/.." && pwd)"
  [ -d "$_self_root/skills/espalier-init/templates" ] && PLUGIN_DIR="$_self_root"
fi
[ -n "$PLUGIN_DIR" ] || die "cannot locate the plugin. Pass --plugin-dir=<espalier-engineering root>."
TPL="$PLUGIN_DIR/skills/espalier-init/templates"
HTPL="$PLUGIN_DIR/skills/espalier-init/hook-templates"
SKIPFILE="espalier/.migrations-skipped"

# --- v0.31.0 markers (also the idempotency check) ---------------------------
# Each names text only the FINAL v0.31.0 shape of its file carries.
PIPE_MARK='stage_opt ci-verify'
ROUTER_MARK='the full suite before anything is pushed (`full_gate`'
REQ_MARK='stage_opt deploy-verify'
CODING_MARK='build ∥ typecheck ∥ lint'
CONTRACT_MARK='build + typecheck + lint'
STAGE7_MARK='**0. The full suite'
SIMPLE_MARK='full_gate "$DIR"'
FIX_MARK='full_gate "espalier/changes/fix/'
HELP_MARK='full_gate() {'
SCOUT_MARK='"typecheck":'
PRUNE_MARK='{typecheck_command}'
GATE_FN='run_typecheck() {'
GATE_SKIP='gate-typecheck'

grep -qF -- "$PIPE_MARK"     "$TPL/pipeline.md" 2>/dev/null \
  && grep -qF -- "$ROUTER_MARK"   "$TPL/skills/espalier.md" 2>/dev/null \
  && grep -qF -- "$REQ_MARK"      "$TPL/skills/espalier-stages/1-2-requirements.md" 2>/dev/null \
  && grep -qF -- "$CODING_MARK"   "$TPL/skills/espalier-stages/3-coding.md" 2>/dev/null \
  && grep -qF -- "$CONTRACT_MARK" "$TPL/skills/espalier-stages/5-6-contract.md" 2>/dev/null \
  && grep -qF -- "$STAGE7_MARK"   "$TPL/skills/espalier-stages/7-10-delivery.md" 2>/dev/null \
  && grep -qF -- "$SIMPLE_MARK"   "$TPL/skills/espalier-stages/simple.md" 2>/dev/null \
  && grep -qF -- "$FIX_MARK"      "$TPL/skills/espalier-fix.md" 2>/dev/null \
  && grep -qF -- "$HELP_MARK"     "$HTPL/drift-helpers.sh" 2>/dev/null \
  && grep -qF -- "$SCOUT_MARK"    "$TPL/scout-prompts.md" 2>/dev/null \
  && grep -qF -- "$PRUNE_MARK"    "$TPL/skills/espalier-prune.md" 2>/dev/null \
  && grep -qF -- "$GATE_FN"       "$HTPL/pre-push-gate.sh" 2>/dev/null \
  || die "plugin dir $PLUGIN_DIR is not v0.31.0 (templates lack the full-suite gate / typecheck command). Update the plugin first."

GATE=espalier/hooks/pre-push-gate.sh
CONFIG=espalier/.espalier-config

OUTSIDE=no
if [ -L espalier ]; then
  _lt="$(readlink espalier)"; case "$_lt" in /*) ;; *) _lt="$PWD/$_lt" ;; esac
  [ -f "$(dirname "$_lt")/.espalier-origin" ] && OUTSIDE=yes
fi
grep -q '^outside-root:' "$CONFIG" 2>/dev/null && OUTSIDE=yes

# The gate needs the edit only when it is a REAL gate (it defines run_build —
# the greenfield placeholder and a hand-written stub do not) that has no
# run_typecheck yet and no skip record.
gate_pending() {
  [ -f "$GATE" ] && grep -q '^run_build()' "$GATE" 2>/dev/null || return 1
  grep -q '^run_typecheck()' "$GATE" 2>/dev/null && return 1
  grep -qF "v0.31.0-$GATE_SKIP" "$SKIPFILE" 2>/dev/null && return 1
  return 0
}

missing=""
mark() { missing="$missing
  - $1"; }
grep -qF -- "$PIPE_MARK"     espalier/pipeline.md 2>/dev/null                              || mark "pipeline.md (Stage 7 full suite; opt-in Stages 8 / 9)"
grep -qF -- "$ROUTER_MARK"   espalier/skills/espalier/SKILL.md 2>/dev/null                 || mark "espalier SKILL (stage table)"
grep -qF -- "$REQ_MARK"      espalier/skills/espalier/stages/1-2-requirements.md 2>/dev/null || mark "stages/1-2-requirements.md (deploy question only when deploy-verify is on)"
grep -qF -- "$CODING_MARK"   espalier/skills/espalier/stages/3-coding.md 2>/dev/null       || mark "stages/3-coding.md (exit gate runs the typecheck)"
grep -qF -- "$CONTRACT_MARK" espalier/skills/espalier/stages/5-6-contract.md 2>/dev/null   || mark "stages/5-6-contract.md (exit gate wording)"
grep -qF -- "$STAGE7_MARK"   espalier/skills/espalier/stages/7-10-delivery.md 2>/dev/null  || mark "stages/7-10-delivery.md (step 0 full suite; opt-in Stages 8 / 9)"
grep -qF -- "$SIMPLE_MARK"   espalier/skills/espalier/stages/simple.md 2>/dev/null         || mark "stages/simple.md (Final Gate runs the full suite)"
grep -qF -- "$FIX_MARK"      espalier/skills/espalier-fix/SKILL.md 2>/dev/null             || mark "espalier-fix SKILL (Stage 7 step 0)"
grep -qF -- "$HELP_MARK"     espalier/hooks/drift-helpers.sh 2>/dev/null                   || mark "drift-helpers.sh (full_gate, stage_opt)"
grep -qF -- "$SCOUT_MARK"    espalier/.scout-prompts.md 2>/dev/null                        || mark ".scout-prompts.md (ci_checks.typecheck)"
grep -qF -- "$PRUNE_MARK"    espalier/skills/espalier-prune/SKILL.md 2>/dev/null           || mark "espalier-prune SKILL (gate refresh substitutes four commands)"
gate_pending                                                                               && mark "pre-push-gate.sh — run_typecheck"
grep -q '^ci-verify:' "$CONFIG" 2>/dev/null                                                || mark ".espalier-config key ci-verify"
grep -q '^deploy-verify:' "$CONFIG" 2>/dev/null                                            || mark ".espalier-config key deploy-verify"

if [ -z "$missing" ]; then
  log "already at v0.31.0 (every marker present). Nothing to do."
  exit 0
fi

# --- In-flight changes: reported, never touched ------------------------------
inflight=""
while IFS= read -r st; do
  [ -f "$st" ] || continue
  grep -qE '^- Status:[[:space:]]*(COMPLETE|ABORTED|ABORTED_LATE|ESCALATED|ESCALATED_LATE|FILED|PARTIAL_FIX)\b' "$st" && continue
  stage=$(grep -E '^(- )?Current Stage:' "$st" 2>/dev/null | head -1 | grep -oE '[0-9]+' | head -1)
  inflight="$inflight
  - ${st#espalier/changes/} (Stage ${stage:-?})"
done << EOF_ST
$(find espalier/changes -mindepth 3 -maxdepth 3 -name pipeline-state.md -not -path "*/_template/*" 2>/dev/null)
EOF_ST
INFLIGHT_NOTE="pick up the new procedure at their next stage — one not yet pushed runs the full suite first at Stage 7; one waiting at Stage 8 or 9 records SKIPPED there unless its key is on:"

BEHAVIOUR_NOTE="CI verification (Stage 8) and deploy verification (Stage 9) are now OPT-IN and this migration leaves both OFF: set 'ci-verify: on' / 'deploy-verify: on' in $CONFIG to keep either."

if [ "$DRY_RUN" = yes ]; then
  log "DRY RUN — missing:$missing"
  log "DRY RUN — would refresh up to 11 pure-copy files (pipeline.md, the espalier router + 5 stage files, the espalier-fix and espalier-prune SKILLs, drift-helpers.sh, .scout-prompts.md; backups: .pre-v0.31.bak), anchored-edit pre-push-gate.sh (run_typecheck as a no-op + the two section functions; skip-with-record if customised), and append ci-verify: off / deploy-verify: off to $CONFIG"
  log "DRY RUN — $BEHAVIOUR_NOTE"
  [ -n "$inflight" ] && log "DRY RUN — in flight, these $INFLIGHT_NOTE$inflight"
  exit 0
fi

if [ "$SKIP_PROMPT" != yes ]; then
  echo "This migration will:"
  echo "  - refresh pipeline.md, the espalier SKILL and its stages/ files, the espalier-fix and espalier-prune SKILLs, drift-helpers.sh and .scout-prompts.md (backups: <file>.pre-v0.31.bak)"
  echo "  - add run_typecheck (a no-op until you set the command) to pre-push-gate.sh and run it beside build and lint (a customised gate is skipped, never mangled; discovered commands untouched)"
  echo "  - append 'ci-verify: off' and 'deploy-verify: off' to $CONFIG (values already there stay)"
  echo "  - BEHAVIOUR CHANGE: $BEHAVIOUR_NOTE"
  [ -n "$inflight" ] && echo "  - NOTE: these in-flight changes $INFLIGHT_NOTE$inflight"
  printf "Proceed? [y/N] "
  read -r ans
  case "$ans" in y|Y|yes|YES) ;; *) log "aborted."; exit 0 ;; esac
fi

skip() {  # skip <label> <reason>
  printf '%s\t%s\n' "v0.31.0-$1" "$2" >> "$SKIPFILE"
  log "SKIPPED $1 — $2 (recorded in $SKIPFILE)"
}

BACKUPS=""
refresh() {  # refresh <template> <installed>
  [ -f "$1" ] || die "template missing: $1"
  if [ -f "$2" ] && cmp -s "$1" "$2"; then
    log "$2 already current"; return 0
  fi
  if [ -f "$2" ]; then
    cp "$2" "$2.pre-v0.31.bak" || die "could not back up $2"
    BACKUPS="$BACKUPS
  - $2.pre-v0.31.bak"
  fi
  mkdir -p "$(dirname "$2")" || die "could not create $(dirname "$2")"
  cp "$1" "$2" || die "could not write $2"
  log "refreshed $2"
}

# --- 1. The gate FIRST (text extracted from the template at run time) --------
# The extraction happens before any file is written, so a plugin whose gate
# template lacks a block dies here with the install untouched.
GATE_TYPECHECK_SET=no
if gate_pending; then
  GATE_RESULT=$(HTPL="$HTPL" GATE="$GATE" python3 - << 'PYGATE'
import os, pathlib, shutil, subprocess, sys

tpl_path = pathlib.Path(os.environ["HTPL"]) / "pre-push-gate.sh"
gate = pathlib.Path(os.environ["GATE"])
NOOP = "true  # no typecheck command discovered — set it here (see /espalier-migrate, v0.31.0)"


def fn_span(lines, name):
    """(start, end) line indexes of `name() { … }` by brace depth, or None."""
    head = name + "() {"
    start = next((i for i, l in enumerate(lines) if l.startswith(head)), None)
    if start is None:
        return None
    depth = 0
    for i in range(start, len(lines)):
        depth += lines[i].count("{") - lines[i].count("}")
        if depth <= 0:
            return start, i
    return None


try:
    tpl = tpl_path.read_text().split("\n")
    ty = fn_span(tpl, "run_typecheck")
    bl = fn_span(tpl, "gate_build_lint_section")
    pa = fn_span(tpl, "gate_parallel_section")
    if not (ty and bl and pa):
        raise ValueError("run_typecheck / gate_build_lint_section / gate_parallel_section")
    # the comment block directly above run_typecheck travels with it
    c = ty[0]
    while c > 0 and tpl[c - 1].startswith("#"):
        c -= 1
    block = tpl[c:ty[1] + 1]
    if not any("{typecheck_command}" in l for l in block):
        raise ValueError("{typecheck_command} placeholder")
    TYPECHECK = [l.replace("{typecheck_command}", NOOP) for l in block]
    BUILD_LINT = tpl[bl[0]:bl[1] + 1]
    PARALLEL = tpl[pa[0]:pa[1] + 1]

    def tpl_lines(first, last):
        """Template lines from the one starting `first` to the one starting `last`."""
        a = next(i for i, l in enumerate(tpl) if l.startswith(first))
        b = next(i for i in range(a, len(tpl)) if tpl[i].startswith(last))
        return tpl[a:b + 1]

    # Comment blocks that describe the commands: the stock v0.30 wording →
    # the template's. Wording only — replaced where the stock text is present
    # verbatim, left alone anywhere it was edited.
    COMMENTS = [
        (["# The three {command} placeholders below were substituted from",
          "# DISCOVERY.ci_checks at init. A kind the repo did not have (null) was",
          "# substituted as a clean no-op for build/lint (`true  # none discovered`) or a",
          "# fail-closed, actionable stub for test — never an invented command. Refresh",
          "# via /espalier-prune when the project gains one."],
         tpl_lines("# The four {command} placeholders below", "# command. Refresh via /espalier-prune")),
        (["# espalier/.espalier-config runs build/lint/tests as concurrent jobs",
          "# (sum → max wall-clock). The key is written at init only when discovery",
          "# judged the three commands independent AND the human confirmed. Every check",
          "# still runs and still blocks on failure — only the overlap changes. Key",
          "# absent (the default): build and lint overlap, tests follow a green build."],
         tpl_lines("# espalier/.espalier-config runs build/typecheck/lint/tests", "# green build.")),
        (["# Build and lint overlap by default (v0.26) — the same pair `exit_gate`",
          "# runs concurrently on every coder return; both must still pass, the build",
          "# failure reports first so multi-failure output stays deterministic. Tests"],
         tpl_lines("# Build, typecheck and lint overlap by default", "# stays deterministic. Tests")),
        (["# Parallel gate execution (hook-parallel-gates: yes) — the SAME three checks",
          "# with the SAME messages and the same exit-2 blocking; build/lint/tests",
          "# overlap instead of queue. Failures report in the serial order (build first)"],
         tpl_lines("# Parallel gate execution (hook-parallel-gates: yes) — the SAME four checks",
                   "# tests overlap instead of queue.")),
    ]
except (OSError, ValueError, StopIteration) as e:
    print(f"TEMPLATE\t{e}")
    sys.exit(3)

lines = gate.read_text().split("\n")
lint = fn_span(lines, "run_lint")
if lint is None or fn_span(lines, "gate_build_lint_section") is None \
        or fn_span(lines, "gate_parallel_section") is None:
    print("skip\tthe stock run_lint / gate_build_lint_section / gate_parallel_section functions")
    sys.exit(0)

# bottom-up so earlier indexes stay valid
edits = sorted(
    [(fn_span(lines, "gate_parallel_section"), PARALLEL),
     (fn_span(lines, "gate_build_lint_section"), BUILD_LINT)],
    key=lambda e: e[0][0], reverse=True)
for (a, b), new in edits:
    lines[a:b + 1] = new
lint = fn_span(lines, "run_lint")
lines[lint[1] + 1:lint[1] + 1] = [""] + TYPECHECK
for old, new in COMMENTS:
    for i in range(len(lines) - len(old) + 1):
        if lines[i:i + len(old)] == old:
            lines[i:i + len(old)] = new
            break

backup = str(gate) + ".pre-v0.31.bak"
shutil.copyfile(gate, backup)
gate.write_text("\n".join(lines))
if subprocess.run(["bash", "-n", str(gate)], capture_output=True).returncode != 0:
    shutil.copyfile(backup, gate)
    os.remove(backup)
    print("skip\tthe edited gate did not parse (bash -n) — original restored")
    sys.exit(0)
print(f"done\t{backup}")
PYGATE
)
  rc=$?
  case "$rc" in
    0) ;;
    3) die "plugin gate template lacks a block this migration extracts (${GATE_RESULT#*	}) — nothing was changed. Update the plugin." ;;
    *) die "gate edit failed (python3 exit $rc) — check that python3 is installed" ;;
  esac
  case "$GATE_RESULT" in
    done*) chmod +x "$GATE" 2>/dev/null || true
           log "edited $GATE — run_typecheck added (no-op), build ∥ typecheck ∥ lint"
           GATE_TYPECHECK_SET=yes
           BACKUPS="$BACKUPS
  - ${GATE_RESULT#*	}" ;;
    skip*) skip "$GATE_SKIP" "$GATE: missing ${GATE_RESULT#*	}" ;;
    *)     die "gate edit returned an unexpected result: $GATE_RESULT" ;;
  esac
fi

# --- 2. Pure-copy refresh ----------------------------------------------------
refresh "$TPL/pipeline.md"                                 espalier/pipeline.md
refresh "$TPL/skills/espalier.md"                          espalier/skills/espalier/SKILL.md
refresh "$TPL/skills/espalier-stages/1-2-requirements.md"  espalier/skills/espalier/stages/1-2-requirements.md
refresh "$TPL/skills/espalier-stages/3-coding.md"          espalier/skills/espalier/stages/3-coding.md
refresh "$TPL/skills/espalier-stages/5-6-contract.md"      espalier/skills/espalier/stages/5-6-contract.md
refresh "$TPL/skills/espalier-stages/7-10-delivery.md"     espalier/skills/espalier/stages/7-10-delivery.md
refresh "$TPL/skills/espalier-stages/simple.md"            espalier/skills/espalier/stages/simple.md
refresh "$TPL/skills/espalier-fix.md"                      espalier/skills/espalier-fix/SKILL.md
refresh "$HTPL/drift-helpers.sh"                           espalier/hooks/drift-helpers.sh
refresh "$TPL/scout-prompts.md"                            espalier/.scout-prompts.md
refresh "$TPL/skills/espalier-prune.md"                    espalier/skills/espalier-prune/SKILL.md

# --- 3. Config: the two opt-in stage keys, OFF ---------------------------------
_append_key() {  # _append_key <key> <value> — append-if-missing, never rewrite
  grep -q "^$1:" "$CONFIG" 2>/dev/null && return 0
  if [ -s "$CONFIG" ] && [ -n "$(tail -c1 "$CONFIG")" ]; then printf '\n' >> "$CONFIG"; fi
  printf '%s: %s\n' "$1" "$2" >> "$CONFIG"
  log "added '$1: $2' to $CONFIG"
}
if ! grep -q '^ci-verify:' "$CONFIG" 2>/dev/null && ! grep -q '^deploy-verify:' "$CONFIG" 2>/dev/null; then
  if [ -s "$CONFIG" ] && [ -n "$(tail -c1 "$CONFIG")" ]; then printf '\n' >> "$CONFIG"; fi
  printf '\n# Optional delivery stages (v0.31) — `on` or `off`, both OFF by default. The\n# Stage 7 full suite (build, typecheck, lint, every test) is what verifies a\n# change before its pull requests open. Turn one on to have the pipeline also\n# wait on CI (Stage 8) or deploy and health-check (Stage 9).\n' >> "$CONFIG"
fi
_append_key ci-verify off
_append_key deploy-verify off

log "done. v0.31.0: the full suite (build, typecheck, lint, every test) runs before anything is pushed; typecheck is a gate command."
log "BEHAVIOUR CHANGE — $BEHAVIOUR_NOTE"
[ "$GATE_TYPECHECK_SET" = yes ] && log "run_typecheck is a NO-OP until you set it: edit the body in $GATE to the repo's standalone type check (tsc --noEmit, mypy, pyright, go vet, cargo check — or leave it when the build already type-checks)."
[ -n "$BACKUPS" ] && log "backups of every file this run replaced or edited (customisations to port by hand live here):$BACKUPS"
[ -n "$inflight" ] && log "in flight — these $INFLIGHT_NOTE$inflight"
[ "$OUTSIDE" = yes ] && log "outside install: commit this migration into the outside repo — bash espalier/hooks/espalier-outside.sh commit \"\$(git rev-parse --show-toplevel)\" 'chore(espalier): migrate to v0.31.0'"
exit 0
