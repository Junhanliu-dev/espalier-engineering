#!/bin/bash
# Smoke tests for bootstrap-espalier.sh.
#
# Creates temp repos, simulates the LLM Write batch (writes minimal placeholder
# substitution files), invokes bootstrap, and asserts:
#   - dry-run is a no-op
#   - --copy-only / --wire-only / full all produce expected state
#   - re-run on complete install runs validation only
#   - safe-symlink refuses to clobber user files
#   - settings.json merge preserves user hooks
#   - portable abspath works without realpath binary
#   - parallel validation produces sorted output + correct exit code
#   - core.hooksPath honored (inside-repo install; outside-repo refusal)
#
# Usage: bash scripts/test-bootstrap.sh [--keep] [--verbose]

set -u

# dispatch pops a live watch TUI window on real runs — never during tests
export MAPRUN_NO_DASHBOARD=1

KEEP=no
VERBOSE=no
for arg in "$@"; do
  case "$arg" in
    --keep)    KEEP=yes ;;
    --verbose) VERBOSE=yes ;;
    *) echo "unknown flag: $arg"; exit 2 ;;
  esac
done

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

# A bare CI container has no git identity, and the fixtures' `git pull` /
# merge commits need one. Set only when none is configured; any `-c
# user.name=…` a test passes still wins over these.
if ! git config user.email >/dev/null 2>&1; then
  export GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0=user.email GIT_CONFIG_VALUE_0=suite@example.test GIT_CONFIG_KEY_1=user.name GIT_CONFIG_VALUE_1=suite
fi
BOOTSTRAP="$SCRIPT_DIR/bootstrap-espalier.sh"
PLUGIN_DIR="$(cd "$SCRIPT_DIR/../skills/espalier-init" && pwd)"

# Validation check totals per platform set. Bump these THREE lines when a
# release adds checks — every total below derives from them (the hardcoded
# totals were missed on two releases in a row).
N_CLAUDE=65   # --platforms=claude (default)
N_CODEX=70    # claude + codex
N_ALL=75      # claude + codex + copilot
PASS=0
FAIL=0
FAILED_TESTS=()

# skip NAME — a test that could not run here (a missing git tag in a shallow
# clone, a python3 without tomllib). Counted and listed in the summary: a
# green run with skips says so. REQUIRE_ALL=1 turns any skip into a failure.
SKIP=0
SKIPPED_TESTS=()
skip() {
  echo "  SKIP $1"
  SKIP=$((SKIP + 1))
  SKIPPED_TESTS+=("$1")
}
# tomllib arrived in Python 3.11; stock macOS ships 3.9.
HAVE_TOMLLIB=no; python3 -c 'import tomllib' >/dev/null 2>&1 && HAVE_TOMLLIB=yes

assert() {
  local name=$1 cmd=$2
  if eval "$cmd" >/dev/null 2>&1; then
    [ "$VERBOSE" = "yes" ] && echo "  OK   $name"
    PASS=$((PASS + 1))
  else
    echo "  FAIL $name"
    [ "$VERBOSE" = "yes" ] && eval "$cmd"
    FAIL=$((FAIL + 1))
    FAILED_TESTS+=("$name")
  fi
}

# esp_all TPL_OR_INSTALL_ROOT — the espalier skill as one text: the router plus
# its stage files (v0.25 split). Pass a templates dir ($TPLnn) or an installed
# espalier/ dir.
esp_all() {
  if [ -f "$1/skills/espalier.md" ]; then cat "$1/skills/espalier.md" "$1"/skills/espalier-stages/*.md
  else cat "$1/skills/espalier/SKILL.md" "$1"/skills/espalier/stages/*.md; fi
}

make_smoke_repo() {
  local dir=$1
  rm -rf "$dir"
  mkdir -p "$dir"
  ( cd "$dir" && git init --quiet --initial-branch=main )
  echo "# Smoke test repo" > "$dir/README.md"
  ( cd "$dir" && git add -A && git -c user.email=t@t -c user.name=t commit -q -m "init" )
}

# Simulate LLM Write batch: write minimal substitution files.
# Bootstrap creates parent dirs in Stage 2 (mkdir -p), so we use a thin sim:
# call --copy-only first to create dirs, then write our placeholders.
simulate_llm_writes() {
  local dir=$1 lang=$2
  ( cd "$dir" && bash "$BOOTSTRAP" --copy-only --lang="$lang" --plugin-dir="$PLUGIN_DIR" >/dev/null 2>&1 )

  # Rules (substitution)
  cat > "$dir/espalier/rules/engineering-structure.md" << 'EOF'
# Engineering Structure
## Language & Stack
- Language: test
EOF
  cat > "$dir/espalier/rules/coding-standards.md"      << 'EOF'
# Coding Standards
EOF
  cat > "$dir/espalier/rules/development-process.md"   << 'EOF'
# Development Process
EOF

  # Orchestrator
  echo "# Agent" > "$dir/espalier/agent.md"

  # Skill SKILL.md files (substitution)
  for s in espalier-coding espalier-review espalier-testing; do
    cat > "$dir/espalier/skills/$s/SKILL.md" << EOF
---
name: $s
description: smoke test
---
EOF
  done

  # Sub-agents (names kept as harness-coder/harness-reviewer). The v0.25
  # spawn-protocol markers (check 65), the v0.26 contract-coverage
  # markers (check 68), the v0.27 unknowns-channel markers (check 69) and
  # the v0.28 ceiling-ledger markers (check 70) ride the stubs — Tests
  # 35/36/37/38's migration fixtures strip them again to exercise the
  # anchored edits.
  cat > "$dir/espalier/agents/harness-coder.md" << 'EOF'
---
name: harness-coder
description: smoke
tools: Read, Write
---
## Handoff: Finish Bounded, Hand Off Clean
## Commit Discipline: Small, Atomic, Named
- Spec applied: smoke
- HANDOFF: true
**Abuse test, now.** smoke
## Verify in One Call
### Deviations
- BLOCKED-ON-REQUIREMENT: smoke
ceiling: smoke (platform-native.md)
EOF
  cat > "$dir/espalier/agents/harness-reviewer.md" << 'EOF'
---
name: harness-reviewer
description: smoke
tools: Read
---
[spec-unread]
[deviation]
[ceiling] shrink:
EOF
  # v0.9.0 security substitution files (checks 30-32, 34)
  cat > "$dir/espalier/agents/harness-security.md" << 'EOF'
---
name: harness-security
description: smoke
tools: Read
---
## Repo-Audit Mode
7. Scoped docs named in the pack
  covered_by: none
### Deviations
EOF
  cat > "$dir/espalier/rules/security-standards.md" << 'EOF'
# Security Standards
EOF
  # production-standards.md is a Phase-2 substitution file (checks 35-36)
  cat > "$dir/espalier/rules/production-standards.md" << 'EOF'
# Production Standards
EOF
  mkdir -p "$dir/espalier/skills/espalier-security"
  cat > "$dir/espalier/skills/espalier-security/SKILL.md" << 'EOF'
---
name: espalier-security
description: smoke test
---
EOF

  # Wiki
  for f in architecture data-models critical-paths external-services; do
    echo "# $f" > "$dir/espalier/wiki/$f.md"
  done

  # Substitution hooks
  cat > "$dir/espalier/hooks/pre-push-gate.sh" << 'EOF'
#!/bin/bash
# Smoke pre-push gate
exit 0
EOF
  cat > "$dir/espalier/hooks/check-layer-boundaries.sh" << 'EOF'
#!/bin/bash
# Smoke boundary check
exit 0
EOF
}

# ─── Test 0: every shipped script parses ──────────────────────────────────
# 22 of the migration scripts have no fixture test of their own, and the
# migrate skill still dispatches every one of them; a syntax error in any is
# caught here at least.
echo "Test 0: every shipped shell script parses (bash -n)"
BAD_SYNTAX=""
for _sh in "$SCRIPT_DIR"/migrate-*.sh "$SCRIPT_DIR"/bootstrap-espalier.sh "$SCRIPT_DIR"/../skills/espalier-init/hook-templates/*.sh; do
  [ -f "$_sh" ] || continue
  bash -n "$_sh" 2>/dev/null || BAD_SYNTAX="$BAD_SYNTAX $(basename "$_sh")"
done
N_MIGRATIONS=$(ls "$SCRIPT_DIR"/migrate-*.sh 2>/dev/null | wc -l | tr -d ' ')
assert "0a every migration script, the bootstrap script and every hook template passes bash -n (bad:${BAD_SYNTAX:- none})" "[ -z '$BAD_SYNTAX' ]"
assert "0b the migrate skill names every migration script that ships, and ships every one it names" \
  "[ \"\$(ls '$SCRIPT_DIR'/migrate-*.sh | xargs -n1 basename | sort)\" = \"\$(grep -oE 'migrate-v[0-9.]+-to-v[0-9.]+\\.sh' '$SCRIPT_DIR/../skills/espalier-migrate/SKILL.md' | sort -u)\" ]"

# ─── Test 1: --dry-run is a no-op ─────────────────────────────────────────
echo "Test 1: --dry-run"
TMP=$(mktemp -d -t smoke1.XXXX)
make_smoke_repo "$TMP"
( cd "$TMP" && bash "$BOOTSTRAP" --dry-run --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --yes >/dev/null 2>&1 )
assert "dry-run made no espalier/" "[ ! -d '$TMP/espalier' ]"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# ─── Test 2: Full happy path (R1 — single invocation) ─────────────────────
echo "Test 2: full single invocation (R1)"
TMP=$(mktemp -d -t smoke2.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --yes --force >/dev/null 2>&1 )
EXIT=$?
assert "bootstrap exit 0"                 "[ $EXIT -eq 0 ]"
assert "espalier/pipeline.md exists"       "[ -f '$TMP/espalier/pipeline.md' ]"
assert "espalier/skills/espalier/SKILL.md exists"     "[ -f '$TMP/espalier/skills/espalier/SKILL.md' ]"
assert "espalier/skills/espalier-fix/SKILL.md exists" "[ -f '$TMP/espalier/skills/espalier-fix/SKILL.md' ]"
assert ".claude/rules symlinks exist"     "[ -L '$TMP/.claude/rules/espalier-structure.md' ]"
assert ".claude/skills/espalier-coding link" "[ -L '$TMP/.claude/skills/espalier-coding' ]"
assert ".claude/skills/espalier (main) link" "[ -L '$TMP/.claude/skills/espalier' ]"
assert "espalier-prune skill copied"        "[ -f '$TMP/espalier/skills/espalier-prune/SKILL.md' ]"
assert ".claude/skills/espalier-prune link" "[ -L '$TMP/.claude/skills/espalier-prune' ]"
assert "espalier-doctor skill copied"       "[ -f '$TMP/espalier/skills/espalier-doctor/SKILL.md' ]"
assert ".claude/skills/espalier-doctor link" "[ -L '$TMP/.claude/skills/espalier-doctor' ]"
assert "espalier-ask skill copied"          "[ -f '$TMP/espalier/skills/espalier-ask/SKILL.md' ]"
assert ".claude/skills/espalier-ask link"   "[ -L '$TMP/.claude/skills/espalier-ask' ]"
assert "espalier-audit skill copied"        "[ -f '$TMP/espalier/skills/espalier-audit/SKILL.md' ]"
assert ".claude/skills/espalier-audit link" "[ -L '$TMP/.claude/skills/espalier-audit' ]"
assert "espalier-simplify skill copied"     "[ -f '$TMP/espalier/skills/espalier-simplify/SKILL.md' ]"
assert ".claude/skills/espalier-simplify link" "[ -L '$TMP/.claude/skills/espalier-simplify' ]"
assert ".claude/agents/harness-security link" "[ -L '$TMP/.claude/agents/harness-security.md' ]"
assert ".claude/rules/espalier-production link" "[ -L '$TMP/.claude/rules/espalier-production.md' ]"
assert "scout-prompts shipped"              "[ -f '$TMP/espalier/.scout-prompts.md' ]"
assert ".doctor-cadence written"            "grep -q '^cadence: ' '$TMP/espalier/.doctor-cadence'"
assert ".claude/agents/harness-coder link"  "[ -L '$TMP/.claude/agents/harness-coder.md' ]"
assert "pre-push-gate.sh executable (R10)"      "[ -x '$TMP/espalier/hooks/pre-push-gate.sh' ]"
assert "check-layer-boundaries.sh executable"   "[ -x '$TMP/espalier/hooks/check-layer-boundaries.sh' ]"
assert "post-edit-wrapper.sh executable"        "[ -x '$TMP/espalier/hooks/post-edit-wrapper.sh' ]"
assert "merge decision persisted"               "grep -q ask-later '$TMP/espalier/.merge-hook-decision'"
assert "CLAUDE.md has Espalier section"         "grep -q '## Espalier' '$TMP/CLAUDE.md'"
assert ".claude/settings.json valid JSON"       "python3 -c 'import json,sys; json.load(open(\"$TMP/.claude/settings.json\"))'"
assert "gitignore has cache entry"              "grep -qxF 'espalier/.commit-index.tsv' '$TMP/.gitignore'"
assert "drift-detect.sh copied"                 "[ -f '$TMP/espalier/hooks/drift-detect.sh' ]"
assert "drift-helpers.sh copied"                "[ -f '$TMP/espalier/hooks/drift-helpers.sh' ]"
assert "parse-drift-blocks.py copied"           "[ -f '$TMP/espalier/hooks/parse-drift-blocks.py' ]"
assert "post-merge dispatcher installed"        "grep -q 'ESPALIER_POSTMERGE_DISPATCH' '$TMP/.git/hooks/post-merge'"
assert "gitignore has drift-state glob"         "grep -qxF 'espalier/.drift-state.tsv*' '$TMP/.gitignore'"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# ─── Test 3: Idempotent re-run (detects complete install → validate only) ─
echo "Test 3: re-run on complete install"
TMP=$(mktemp -d -t smoke3.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --yes --force >/dev/null 2>&1 )
RERUN_OUT=$( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --yes 2>&1 )
RERUN_EXIT=$?
assert "re-run exit 0"                          "[ $RERUN_EXIT -eq 0 ]"
assert "re-run detected complete install"       "echo \"\$RERUN_OUT\" | grep -q 'Existing complete install'"
assert "re-run ran validation only"             "echo \"\$RERUN_OUT\" | grep -q 'Validation:'"
# Regression: a re-run must not nest a self-symlink inside each skill dir.
# Pre-fix, `ln -sf` dereferenced the existing .claude/skills/<X> symlink-to-dir
# and dropped espalier/skills/<X>/<X> -> <X>. -type l at depth 2 catches only
# that — SKILL.md is a file, specs/ is a real dir.
assert "re-run left no nested skill symlinks"   "[ -z \"\$(find '$TMP/espalier/skills' -mindepth 2 -maxdepth 2 -type l)\" ]"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# ─── Test 4: --force overrides re-run detection ───────────────────────────
echo "Test 4: --force override"
TMP=$(mktemp -d -t smoke4.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --yes --force >/dev/null 2>&1 )
FORCE_OUT=$( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --yes --force 2>&1 )
assert "--force does NOT trigger re-run path"   "! echo \"\$FORCE_OUT\" | grep -q 'Existing complete install'"
assert "--force re-run left no nested symlinks" "[ -z \"\$(find '$TMP/espalier/skills' -mindepth 2 -maxdepth 2 -type l)\" ]"
# 4b: --force keeps a customised pure copy as <file>.pre-v0.force.bak (ignored
# by git), once; an untouched file gets no backup.
printf '\n# local rule\n' >> "$TMP/espalier/pipeline.md"
FORCE_BAK=$( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --yes --force 2>&1 )
FORCE_BAK2=$( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --yes --force 2>&1 )
assert "4b --force backs up a customised pure copy before replacing it; the backup is git-ignored; a second --force makes no new backup" \
  "grep -q 'local rule' '$TMP/espalier/pipeline.md.pre-v0.force.bak' && ! grep -q 'local rule' '$TMP/espalier/pipeline.md' \
   && echo \"\$FORCE_BAK\" | grep -q \"differs from the plugin's copy\" && ! echo \"\$FORCE_BAK2\" | grep -q \"differs from the plugin's copy\" \
   && [ -z \"\$( cd '$TMP' && git status --porcelain --ignored=no | grep '\\.bak' )\" ] && [ ! -f '$TMP/espalier/skills/espalier/SKILL.md.pre-v0.force.bak' ]"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# 4c: a first install that cannot merge .claude/settings.json is not marked
# complete, so the same command repairs it once the file is fixed.
TMP=$(mktemp -d -t smoke4c.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
mkdir -p "$TMP/.claude" && printf '{' > "$TMP/.claude/settings.json"
BADSET=$( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --yes 2>&1 ); BADSET_RC=$?
BADSET_MARK=no; [ -f "$TMP/espalier/.merge-hook-decision" ] && BADSET_MARK=yes
printf '{"permissions":{"allow":["Bash(ls:*)"]}}' > "$TMP/.claude/settings.json"
FIXSET=$( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --yes 2>&1 ); FIXSET_RC=$?
assert "4c unparseable settings.json: exit 1, 'NOT marking the install complete', no completion marker; after the file is fixed the same command installs fully ($N_CLAUDE/$N_CLAUDE) and keeps the user's permissions key" \
  "[ $BADSET_RC -ne 0 ] && echo \"\$BADSET\" | grep -q 'NOT marking the install complete' && [ '$BADSET_MARK' = no ] \
   && [ $FIXSET_RC -eq 0 ] && ! echo \"\$FIXSET\" | grep -q 'Existing complete install' && echo \"\$FIXSET\" | grep -q 'Validation: $N_CLAUDE/$N_CLAUDE passed' \
   && grep -q 'Bash(ls:\\*)' '$TMP/.claude/settings.json'"
assert "4d --help prints the whole header, through its last flag" \
  "bash '$BOOTSTRAP' --help 2>&1 | grep -q -- '--ignore-drift-reason' && bash '$BOOTSTRAP' --help 2>&1 | grep -q -- '--greenfield'"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# ─── Test 5: --copy-only debug flag still works ──────────────────────────
echo "Test 5: --copy-only debug flag"
TMP=$(mktemp -d -t smoke5.XXXX)
make_smoke_repo "$TMP"
( cd "$TMP" && bash "$BOOTSTRAP" --copy-only --lang=py --plugin-dir="$PLUGIN_DIR" --yes >/dev/null 2>&1 )
assert "copy-only created espalier/pipeline.md"  "[ -f '$TMP/espalier/pipeline.md' ]"
assert "copy-only did NOT create symlinks"      "[ ! -L '$TMP/.claude/rules/espalier-structure.md' ] || [ ! -e '$TMP/.claude/rules/espalier-structure.md' ]"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# ─── Test 6: --wire-only debug flag still works ──────────────────────────
echo "Test 6: --wire-only debug flag"
TMP=$(mktemp -d -t smoke6.XXXX)
make_smoke_repo "$TMP"
( cd "$TMP" && bash "$BOOTSTRAP" --copy-only --lang=typescript --plugin-dir="$PLUGIN_DIR" --yes >/dev/null 2>&1 )
simulate_llm_writes "$TMP" typescript
( cd "$TMP" && bash "$BOOTSTRAP" --wire-only --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --yes >/dev/null 2>&1 )
WIRE_EXIT=$?
assert "wire-only exit 0"                       "[ $WIRE_EXIT -eq 0 ]"
assert "wire-only created symlinks"             "[ -L '$TMP/.claude/rules/espalier-structure.md' ]"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# ─── Test 7: safe_ln refuses to clobber regular file ─────────────────────
echo "Test 7: safe_ln pre-flight"
TMP=$(mktemp -d -t smoke7.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
mkdir -p "$TMP/.claude/rules"
echo "user content" > "$TMP/.claude/rules/espalier-structure.md"  # regular file, not symlink
SAFE_OUT=$( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --yes --force 2>&1 || true )
assert "safe_ln blocked regular file"           "echo \"\$SAFE_OUT\" | grep -q 'exists as regular file'"
assert "user file preserved"                    "[ \"\$(cat '$TMP/.claude/rules/espalier-structure.md')\" = 'user content' ]"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# ─── Test 8: settings.json merge preserves user hooks ─────────────────────
echo "Test 8: settings.json merge"
TMP=$(mktemp -d -t smoke8.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
mkdir -p "$TMP/.claude"
cat > "$TMP/.claude/settings.json" << 'EOF'
{
  "hooks": {
    "PreToolUse": [{"matcher": "Read", "hooks": [{"type": "command", "command": "echo user-hook"}]}]
  }
}
EOF
( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --yes --force >/dev/null 2>&1 )
assert "user hook survived merge"               "grep -q 'echo user-hook' '$TMP/.claude/settings.json'"
assert "Espalier hook added"                    "grep -q 'post-edit-wrapper' '$TMP/.claude/settings.json'"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# ─── Test 9: portable abspath (no realpath binary needed) ────────────────
echo "Test 9: portable abspath"
TMP=$(mktemp -d -t smoke9.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
# Force absence of realpath by running with restricted PATH
( cd "$TMP" && env PATH="/usr/bin:/bin" bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --yes --force >/dev/null 2>&1 )
ABS_EXIT=$?
assert "bootstrap works without realpath"       "[ $ABS_EXIT -eq 0 ]"
assert "symlink target is relative"             "case \"\$(readlink '$TMP/.claude/rules/espalier-structure.md')\" in ../*) true ;; *) false ;; esac"
# D1: a moved repo keeps every link resolving (relative targets).
MOVED="$TMP-moved"
mv "$TMP" "$MOVED"
DANGLING=$( cd "$MOVED" && find .claude -type l ! -exec test -e {} \; -print )
assert "moved repo: all symlinks resolve"       "[ -z \"\$DANGLING\" ]"
[ "$KEEP" != "yes" ] && rm -rf "$MOVED"

# ─── Test 10: parallel validation output is sorted ────────────────────────
echo "Test 10: parallel validation output order"
TMP=$(mktemp -d -t smoke10.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --yes --force >/dev/null 2>&1 )
VAL_OUT=$( cd "$TMP" && bash "$BOOTSTRAP" --validate-only --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --yes 2>&1 )
# Check that check numbers appear in order (1/24 before 2/24, etc.)
FIRST=$(echo "$VAL_OUT" | grep -oE "\[[0-9]+/$N_CLAUDE\]" | head -3 | sed "s/\[//;s/\/$N_CLAUDE\]//" | tr '\n' ' ')
assert "validation output sorted ascending"     "[ \"\$FIRST\" = '1 2 3 ' ]"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# ─── Test 11: --merge-decision validation ─────────────────────────────────
echo "Test 11: merge-decision validation"
TMP=$(mktemp -d -t smoke11.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
INVALID_OUT=$( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=garbage --plugin-dir="$PLUGIN_DIR" --yes --force 2>&1 || true )
assert "rejects invalid merge-decision"         "echo \"\$INVALID_OUT\" | grep -q \"invalid --merge-decision='garbage'\""
MISSING_OUT=$( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --plugin-dir="$PLUGIN_DIR" --yes --force 2>&1 || true )
assert "rejects missing merge-decision"         "echo \"\$MISSING_OUT\" | grep -q 'required for mode'"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# ─── Test 12: core.hooksPath honored ──────────────────────────────────────
echo "Test 12: core.hooksPath honored"

# 12a — core.hooksPath set INSIDE the repo: the dispatcher must land in that
#       dir, NOT in .git/hooks, and validation check 20 must still pass.
TMP=$(mktemp -d -t smoke12a.XXXX)
make_smoke_repo "$TMP"
( cd "$TMP" && mkdir -p .githooks && git config core.hooksPath .githooks )
simulate_llm_writes "$TMP" typescript
HP_IN=$( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --yes --force 2>&1 )
assert "12a Stage 9 logged hooksPath resolution" "echo \"\$HP_IN\" | grep -q 'core.hooksPath set'"
assert "12a dispatcher at core.hooksPath dir"    "grep -q 'ESPALIER_POSTMERGE_DISPATCH' '$TMP/.githooks/post-merge'"
assert "12a nothing written to .git/hooks"       "[ ! -f '$TMP/.git/hooks/post-merge' ]"
assert "12a check 20 passed"                     "echo \"\$HP_IN\" | grep -qF '[20/$N_CLAUDE] OK'"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# 12b — core.hooksPath set OUTSIDE the repo: bootstrap must refuse to install,
#       warn, write nothing, and validation check 20 must fail (honest red).
TMP=$(mktemp -d -t smoke12b.XXXX)
OUTSIDE=$(mktemp -d -t smoke12bout.XXXX)
make_smoke_repo "$TMP"
( cd "$TMP" && git config core.hooksPath "$OUTSIDE" )
simulate_llm_writes "$TMP" typescript
HP_OUT=$( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --yes --force 2>&1 || true )
assert "12b warns hooksPath outside repo"        "echo \"\$HP_OUT\" | grep -q 'points outside this repo'"
assert "12b no dispatcher in outside dir"        "[ ! -f '$OUTSIDE/post-merge' ]"
assert "12b no dispatcher in .git/hooks"         "[ ! -f '$TMP/.git/hooks/post-merge' ]"
assert "12b check 20 failed (honest red)"        "echo \"\$HP_OUT\" | grep -qF '[20/$N_CLAUDE] FAIL'"
[ "$KEEP" != "yes" ] && rm -rf "$TMP" "$OUTSIDE"

# ─── Test 13: --lang=unsupported writes a no-op boundary hook ─────────────
echo "Test 13: --lang=unsupported no-op hook"
TMP=$(mktemp -d -t smoke13.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
# The unsupported path must provide the hook itself: remove the simulated one.
rm -f "$TMP/espalier/hooks/check-layer-boundaries.sh"
( cd "$TMP" && bash "$BOOTSTRAP" --lang=unsupported --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --yes --force >/dev/null 2>&1 )
assert "13a no-op hook exists"       "[ -f '$TMP/espalier/hooks/check-layer-boundaries.sh' ]"
assert "13b no-op hook executable"   "[ -x '$TMP/espalier/hooks/check-layer-boundaries.sh' ]"
# Write-if-absent: a Phase-2-adapted hook must survive a second run untouched.
echo "# customised marker" >> "$TMP/espalier/hooks/check-layer-boundaries.sh"
( cd "$TMP" && bash "$BOOTSTRAP" --lang=unsupported --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --yes --force >/dev/null 2>&1 )
assert "13c second run does not overwrite a modified hook" \
  "grep -q 'customised marker' '$TMP/espalier/hooks/check-layer-boundaries.sh'"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# ─── Test 14: --platforms=claude,codex wires both platforms ───────────────
echo "Test 14: --platforms=claude,codex"
TMP=$(mktemp -d -t smoke14.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
P_OUT=$( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=claude,codex --yes --force 2>&1 )
P_EXIT=$?
assert "14a exit 0"                          "[ $P_EXIT -eq 0 ]"
assert "14b .agents/skills/espalier link"    "[ -L '$TMP/.agents/skills/espalier' ] && [ -e '$TMP/.agents/skills/espalier' ]"
assert "14c .agents/skills/espalier-fix link" "[ -L '$TMP/.agents/skills/espalier-fix' ]"
assert "14d .claude wiring still present"    "[ -L '$TMP/.claude/skills/espalier' ]"
assert "14e AGENTS.md Espalier section"      "grep -q '## Espalier' '$TMP/AGENTS.md'"
assert "14f AGENTS.md platform mapping"      "grep -q 'Platform mapping (Codex)' '$TMP/AGENTS.md'"
assert "14g codex config hook block"         "grep -q 'espalier/hooks/post-edit-wrapper.sh' '$TMP/.codex/config.toml'"
assert "14h codex config marker"             "grep -q 'ESPALIER HOOKS v1' '$TMP/.codex/config.toml'"
assert "14i coder agent toml"                "grep -q '^name = \"harness-coder\"' '$TMP/.codex/agents/harness-coder.toml'"
assert "14j reviewer agent toml"             "[ -f '$TMP/.codex/agents/harness-reviewer.toml' ]"
assert "14k security agent toml"             "[ -f '$TMP/.codex/agents/harness-security.toml' ]"
assert "14l platforms persisted"             "grep -qx 'claude,codex' '$TMP/espalier/.platforms'"
assert "14m validation total is $N_CODEX"      "echo \"\$P_OUT\" | grep -q 'Validation: $N_CODEX/$N_CODEX passed'"
assert "14n codex checks ran"                "echo \"\$P_OUT\" | grep -qF '[47/$N_CODEX] OK'"
assert "14o CLAUDE.md section still written" "grep -q '## Espalier' '$TMP/CLAUDE.md'"
# TOML sanity: python tomllib parses the generated config + agent files.
if [ "$HAVE_TOMLLIB" = yes ]; then
assert "14p config.toml parses"              "python3 -c 'import tomllib; tomllib.load(open(\"$TMP/.codex/config.toml\",\"rb\"))'"
assert "14q agent toml parses"               "python3 -c 'import tomllib; tomllib.load(open(\"$TMP/.codex/agents/harness-coder.toml\",\"rb\"))'"
else
  skip "14p/14q/25e TOML parse checks (python3 has no tomllib — needs Python 3.11+)"
fi
# Idempotent re-run: no duplicate hook block, agent tomls preserved.
echo "# user tuning marker" >> "$TMP/.codex/agents/harness-coder.toml"
( cd "$TMP" && bash "$BOOTSTRAP" --wire-only --lang=typescript --plugin-dir="$PLUGIN_DIR" --platforms=claude,codex --yes >/dev/null 2>&1 )
assert "14r re-run keeps ONE hook block"     "[ \$(grep -c '>>> ESPALIER HOOKS v1 >>>' '$TMP/.codex/config.toml') -eq 1 ]"
assert "14s re-run preserves agent tuning"   "grep -q 'user tuning marker' '$TMP/.codex/agents/harness-coder.toml'"
assert "14t re-run keeps ONE AGENTS.md section" "[ \$(grep -c '## Espalier' '$TMP/AGENTS.md') -eq 1 ]"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# ─── Test 15: codex added to legacy claude install (additive union) ───────
echo "Test 15: legacy install + --wire-only --platforms=codex"
TMP=$(mktemp -d -t smoke15.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
# Legacy claude-only install: full run WITHOUT --platforms, then delete
# .platforms to simulate a pre-v0.14 install.
( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --yes --force >/dev/null 2>&1 )
rm -f "$TMP/espalier/.platforms"
# Add codex later: wire-only, codex flag only, no --merge-decision (reused).
W_OUT=$( cd "$TMP" && bash "$BOOTSTRAP" --wire-only --lang=typescript --plugin-dir="$PLUGIN_DIR" --platforms=codex --yes 2>&1 )
W_EXIT=$?
assert "15a wire-only exit 0"                "[ $W_EXIT -eq 0 ]"
assert "15b merge decision reused"           "echo \"\$W_OUT\" | grep -q \"reusing persisted merge decision 'ask-later'\""
assert "15c platforms unioned to claude,codex" "grep -qx 'claude,codex' '$TMP/espalier/.platforms'"
assert "15d codex wired"                     "[ -L '$TMP/.agents/skills/espalier' ] && grep -q 'ESPALIER HOOKS' '$TMP/.codex/config.toml'"
assert "15e claude wiring untouched"         "[ -L '$TMP/.claude/skills/espalier' ] && grep -q 'espalier/hooks' '$TMP/.claude/settings.json'"
assert "15f validation total is $N_CODEX"      "echo \"\$W_OUT\" | grep -q 'Validation: $N_CODEX/$N_CODEX passed'"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# ─── Test 16: codex-only install (no .claude litter, claude checks skip) ──
echo "Test 16: --platforms=codex only"
TMP=$(mktemp -d -t smoke16.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
# simulate_llm_writes' --copy-only helper ran with the claude default and made
# empty .claude/ dirs — remove them so we can assert codex-only recreates none.
rm -rf "$TMP/.claude"
C_OUT=$( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=codex --yes --force 2>&1 )
C_EXIT=$?
assert "16a exit 0"                          "[ $C_EXIT -eq 0 ]"
assert "16b no .claude dir created"          "[ ! -d '$TMP/.claude' ]"
assert "16c no CLAUDE.md section"            "! grep -q '## Espalier' '$TMP/CLAUDE.md' 2>/dev/null"
assert "16d codex fully wired"               "[ -L '$TMP/.agents/skills/espalier' ] && [ -f '$TMP/.codex/agents/harness-coder.toml' ] && grep -q '## Espalier' '$TMP/AGENTS.md'"
assert "16e claude checks skipped OK"        "echo \"\$C_OUT\" | grep -qF 'OK   rules-load (skipped — claude not targeted)'"
assert "16f validation passes"               "echo \"\$C_OUT\" | grep -q 'Validation: $N_CODEX/$N_CODEX passed'"
assert "16g platforms = codex"               "grep -qx 'codex' '$TMP/espalier/.platforms'"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# ─── Test 17: --platforms=all wires claude+codex+copilot ──────────────────
echo "Test 17: --platforms=all (three platforms)"
TMP=$(mktemp -d -t smoke17.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
A_OUT=$( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=all --yes --force 2>&1 )
A_EXIT=$?
assert "17a exit 0"                            "[ $A_EXIT -eq 0 ]"
assert "17b platforms normalized+persisted"    "grep -qx 'claude,codex,copilot' '$TMP/espalier/.platforms'"
assert "17c .github/skills/espalier link"      "[ -L '$TMP/.github/skills/espalier' ] && [ -e '$TMP/.github/skills/espalier' ]"
assert "17d copilot agents written"            "grep -q '^name: harness-coder' '$TMP/.github/agents/harness-coder.agent.md' && [ -f '$TMP/.github/agents/harness-reviewer.agent.md' ] && [ -f '$TMP/.github/agents/harness-security.agent.md' ]"
assert "17e hooks json valid + adapter wired"  "python3 -c 'import json; json.load(open(\"$TMP/.github/hooks/espalier-gates.json\"))' && grep -q 'copilot-hook-adapter' '$TMP/.github/hooks/espalier-gates.json'"
assert "17f adapter copied + executable"       "[ -x '$TMP/espalier/hooks/copilot-hook-adapter.sh' ]"
assert "17g copilot-instructions section"      "grep -q '## Espalier' '$TMP/.github/copilot-instructions.md'"
assert "17h claude + codex wiring intact"      "[ -L '$TMP/.claude/skills/espalier' ] && [ -L '$TMP/.agents/skills/espalier' ]"
assert "17i validation total is $N_ALL"        "echo \"\$A_OUT\" | grep -q 'Validation: $N_ALL/$N_ALL passed'"
assert "17j copilot checks ran"                "echo \"\$A_OUT\" | grep -qF '[52/$N_ALL] OK'"
# Idempotent re-run: sections/files not duplicated, user tuning preserved.
echo "<!-- user tuning marker -->" >> "$TMP/.github/agents/harness-coder.agent.md"
( cd "$TMP" && bash "$BOOTSTRAP" --wire-only --lang=typescript --plugin-dir="$PLUGIN_DIR" --platforms=all --yes >/dev/null 2>&1 )
assert "17k re-run keeps ONE instructions section" "[ \$(grep -c '^## Espalier' '$TMP/.github/copilot-instructions.md') -eq 1 ]"
assert "17l re-run preserves agent tuning"     "grep -q 'user tuning marker' '$TMP/.github/agents/harness-coder.agent.md'"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# ─── Test 18: copilot-only (no .claude litter, claude+codex checks skip) ──
echo "Test 18: --platforms=copilot only"
TMP=$(mktemp -d -t smoke18.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
rm -rf "$TMP/.claude"
P_OUT=$( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=copilot --yes --force 2>&1 )
P_EXIT=$?
assert "18a exit 0"                          "[ $P_EXIT -eq 0 ]"
assert "18b no .claude dir created"          "[ ! -d '$TMP/.claude' ]"
assert "18c no AGENTS.md written"            "[ ! -f '$TMP/AGENTS.md' ]"
assert "18d copilot fully wired"             "[ -L '$TMP/.github/skills/espalier' ] && [ -f '$TMP/.github/agents/harness-coder.agent.md' ] && grep -q '## Espalier' '$TMP/.github/copilot-instructions.md'"
assert "18e claude checks skipped OK"        "echo \"\$P_OUT\" | grep -qF 'OK   rules-load (skipped — claude not targeted)'"
assert "18f codex checks skipped OK"         "echo \"\$P_OUT\" | grep -qF 'OK   codex-skills-load (skipped — codex not targeted)'"
assert "18g validation total is $N_ALL"      "echo \"\$P_OUT\" | grep -q 'Validation: $N_ALL/$N_ALL passed'"
assert "18h platforms = copilot"             "grep -qx 'copilot' '$TMP/espalier/.platforms'"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# ─── Test 19: .gitattributes union entry + canonical-ref config keys ──────
echo "Test 19: gitattributes + canonical config keys"
TMP=$(mktemp -d -t smoke19.XXXX)
make_smoke_repo "$TMP"
echo "*.bin binary" > "$TMP/.gitattributes"   # pre-existing user content
simulate_llm_writes "$TMP" typescript
( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --yes --force >/dev/null 2>&1 )
assert "19a ask-gaps union attribute appended" \
  "grep -qxF 'espalier/.ask-gaps.tsv merge=union' '$TMP/.gitattributes'"
assert "19b pre-existing gitattributes content preserved" \
  "grep -qxF '*.bin binary' '$TMP/.gitattributes'"
assert "19c no other union attribute shipped (conventions/doctor-stamp excluded)" \
  "[ \"\$(grep -c 'merge=union' '$TMP/.gitattributes')\" = '1' ]"
( cd "$TMP" && bash "$BOOTSTRAP" --wire-only --lang=typescript --plugin-dir="$PLUGIN_DIR" --yes >/dev/null 2>&1 )
assert "19d re-run adds nothing twice" \
  "[ \"\$(grep -cxF 'espalier/.ask-gaps.tsv merge=union' '$TMP/.gitattributes')\" = '1' ]"
assert "19e canonical-remote key written (printf-appended after quoted heredoc)" \
  "grep -q '^canonical-remote: origin$' '$TMP/espalier/.espalier-config'"
assert "19f canonical-branch key written (no remote HEAD → main fallback)" \
  "grep -q '^canonical-branch: main$' '$TMP/espalier/.espalier-config'"
assert "19g caps heredoc still intact ahead of the appended keys" \
  "grep -q '^max-code-rounds: 3$' '$TMP/espalier/.espalier-config'"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# Preserve-if-exists branch: a pre-existing config keeps its values and gains
# ONLY the missing canonical keys.
TMP=$(mktemp -d -t smoke19b.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
mkdir -p "$TMP/espalier"
printf 'max-code-rounds: 5\ncanonical-remote: upstream\n' > "$TMP/espalier/.espalier-config"
( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --yes --force >/dev/null 2>&1 )
assert "19h user-tuned key preserved"                "grep -q '^max-code-rounds: 5$' '$TMP/espalier/.espalier-config'"
assert "19i present canonical key NOT overwritten"   "grep -q '^canonical-remote: upstream$' '$TMP/espalier/.espalier-config'"
assert "19j missing canonical key appended"          "grep -q '^canonical-branch: main$' '$TMP/espalier/.espalier-config'"
assert "19k no duplicate canonical keys"             "[ \"\$(grep -c '^canonical-remote:' '$TMP/espalier/.espalier-config')\" = '1' ]"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# ─── Test 20: CODEOWNERS generation (marker block, GitHub search order) ───
echo "Test 20: CODEOWNERS generation"
TMP=$(mktemp -d -t smoke20.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --codeowners-rules=alice --codeowners-wiki=@docs-team --yes --force >/dev/null 2>&1 )
assert "20a CODEOWNERS created at .github/ (GitHub search order)" \
  "[ -f '$TMP/.github/CODEOWNERS' ]"
assert "20b rules handle normalized to @alice" \
  "grep -q '^espalier/rules/ @alice$' '$TMP/.github/CODEOWNERS'"
assert "20c wiki handle kept as @docs-team" \
  "grep -q '^espalier/wiki/ @docs-team$' '$TMP/.github/CODEOWNERS'"
( cd "$TMP" && bash "$BOOTSTRAP" --wire-only --lang=typescript --plugin-dir="$PLUGIN_DIR" --codeowners-rules=alice --codeowners-wiki=@docs-team --yes >/dev/null 2>&1 )
assert "20d re-run keeps ONE marker block" \
  "[ \"\$(grep -c '>>> ESPALIER OWNERS v1 >>>' '$TMP/.github/CODEOWNERS')\" = '1' ]"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# Existing root CODEOWNERS is the target (first in search order when .github/
# has none) and user lines survive outside the markers.
TMP=$(mktemp -d -t smoke20b.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
echo "* @global-owner" > "$TMP/CODEOWNERS"
( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --codeowners-rules=@alice --yes --force >/dev/null 2>&1 )
assert "20e existing root CODEOWNERS edited in place"  "grep -q 'ESPALIER OWNERS v1' '$TMP/CODEOWNERS'"
assert "20f user line outside markers untouched"       "grep -qxF '* @global-owner' '$TMP/CODEOWNERS'"
assert "20g no .github/CODEOWNERS created over it"     "[ ! -f '$TMP/.github/CODEOWNERS' ]"
assert "20h unanswered wiki handle → line omitted"     "! grep -q 'espalier/wiki/' '$TMP/CODEOWNERS'"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# No handles → sub-step no-ops, nothing written.
TMP=$(mktemp -d -t smoke20c.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --yes --force >/dev/null 2>&1 )
assert "20i skip path writes no CODEOWNERS" \
  "[ ! -f '$TMP/.github/CODEOWNERS' ] && [ ! -f '$TMP/CODEOWNERS' ] && [ ! -f '$TMP/docs/CODEOWNERS' ]"
# Dry-run stays truthful for the new Stage 10 writes.
TMPD=$(mktemp -d -t smoke20d.XXXX)
make_smoke_repo "$TMPD"
( cd "$TMPD" && bash "$BOOTSTRAP" --dry-run --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --codeowners-rules=@alice --yes >/dev/null 2>&1 )
assert "20j dry-run writes neither gitattributes nor CODEOWNERS" \
  "[ ! -f '$TMPD/.gitattributes' ] && [ ! -f '$TMPD/.github/CODEOWNERS' ]"
[ "$KEEP" != "yes" ] && rm -rf "$TMP" "$TMPD"

# ─── Test 21: linked-worktree install (hooks land in the COMMON git dir) ──
echo "Test 21: linked worktree bootstrap"
TMP=$(mktemp -d -t smoke21.XXXX)
make_smoke_repo "$TMP"
WT="$TMP-wt"
( cd "$TMP" && git worktree add -b wt-branch "$WT" >/dev/null 2>&1 )
simulate_llm_writes "$WT" typescript
WT_OUT=$( cd "$WT" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --yes --force 2>&1 )
WT_EXIT=$?
assert "21a bootstrap from linked worktree exits 0"    "[ $WT_EXIT -eq 0 ]"
assert "21b dispatcher installed in the COMMON hooks dir" \
  "grep -q 'ESPALIER_POSTMERGE_DISPATCH' '$TMP/.git/hooks/post-merge'"
assert "21c full validation passes in the worktree"    "echo \"\$WT_OUT\" | grep -q 'Validation: $N_CLAUDE/$N_CLAUDE passed'"
assert "21d check 20 passes in the worktree"           "echo \"\$WT_OUT\" | grep -qF '[20/$N_CLAUDE] OK'"
[ "$KEEP" != "yes" ] && rm -rf "$WT" "$TMP"

# ─── Test 22: migration v0.15.0 → v0.16.0 (synthetic fixture) ─────────────
echo "Test 22: migrate-v0.15.0-to-v0.16.0.sh fixture"
MIGRATE="$SCRIPT_DIR/migrate-v0.15.0-to-v0.16.0.sh"
TMP=$(mktemp -d -t smoke22.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --yes --force >/dev/null 2>&1 )
# Regress the install to a v0.15.0 shape: strip every v0.16 artifact.
rm -f "$TMP/.gitattributes"
grep -v '^canonical-' "$TMP/espalier/.espalier-config" | grep -v '^# Canonical' > "$TMP/cfg.tmp" \
  && mv "$TMP/cfg.tmp" "$TMP/espalier/.espalier-config"
for f in pipeline.md skills/espalier/SKILL.md skills/espalier-fix/SKILL.md \
         skills/espalier-prune/SKILL.md skills/espalier-doctor/SKILL.md hooks/drift-helpers.sh; do
  echo "# pre-v0.16 stub" > "$TMP/espalier/$f"
done
( cd "$TMP" && git add -A >/dev/null 2>&1 && git -c user.email=t@t -c user.name=t commit -qm "v0.15 fixture" )
FIX_SNAP=$(cd "$TMP" && git status --porcelain | sort)
M_DRY=$( cd "$TMP" && bash "$MIGRATE" --dry-run --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
FIX_AFTER=$(cd "$TMP" && git status --porcelain | sort)
assert "22a dry-run mentions the plan"        "echo \"\$M_DRY\" | grep -qi 'dry'"
assert "22b dry-run writes nothing"           "[ \"\$FIX_SNAP\" = \"\$FIX_AFTER\" ]"
M_OUT=$( cd "$TMP" && bash "$MIGRATE" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
M_EXIT=$?
assert "22c apply exits 0"                    "[ $M_EXIT -eq 0 ]"
assert "22d gitattributes marker landed"      "grep -qxF 'espalier/.ask-gaps.tsv merge=union' '$TMP/.gitattributes'"
assert "22e canonical keys landed"            "grep -q '^canonical-remote: ' '$TMP/espalier/.espalier-config' && grep -q '^canonical-branch: ' '$TMP/espalier/.espalier-config'"
assert "22f Maintenance Commits section landed" "grep -qE 'ESPALIER MAINTENANCE COMMITS v[0-9]+' '$TMP/espalier/rules/development-process.md'"
assert "22g pure-copy files refreshed"        "grep -q 'conv_fold' '$TMP/espalier/skills/espalier/SKILL.md' && grep -q 'conv_fold' '$TMP/espalier/hooks/drift-helpers.sh'"
assert "22h customised files backed up on diff" "[ -f '$TMP/espalier/pipeline.md.pre-v0.16.bak' ]"
M_RERUN=$( cd "$TMP" && bash "$MIGRATE" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
assert "22i re-run is a no-op"                "echo \"\$M_RERUN\" | grep -qi 'nothing to do'"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# Partial-apply: config keys + attribute pre-seeded (e.g. by an earlier
# bootstrap --force with the new plugin) — the surgical rule edit must still land.
TMP=$(mktemp -d -t smoke22b.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --yes --force >/dev/null 2>&1 )
# development-process.md lacks the section (simulate_llm_writes' minimal file),
# attribute + keys are present from the v0.16 bootstrap — a two-marker detector
# would falsely report done.
M_PART=$( cd "$TMP" && bash "$MIGRATE" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
assert "22j partial-apply still applies the surgical edit" \
  "grep -qE 'ESPALIER MAINTENANCE COMMITS v[0-9]+' '$TMP/espalier/rules/development-process.md'"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# ─── Test 23: A3/A5 insertion points present in installed skill text ──────
# Prompt-flow behavior itself can't be unit-tested mechanically (recorded
# exception) — these greps pin the six insertion points instead.
echo "Test 23: multi-dev insertion points in generated text"
TMP=$(mktemp -d -t smoke23.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --yes --force >/dev/null 2>&1 )
assert "23a prune: lane table + worktree flow" \
  "grep -q 'Multi-Developer Discipline' '$TMP/espalier/skills/espalier-prune/SKILL.md' && grep -q 'git worktree add' '$TMP/espalier/skills/espalier-prune/SKILL.md'"
assert "23b prune: conflict recipe (checkout --theirs)" \
  "grep -q 'checkout --theirs' '$TMP/espalier/skills/espalier-prune/SKILL.md'"
assert "23c doctor: singleton lane text" \
  "grep -q 'Multi-Developer Discipline' '$TMP/espalier/skills/espalier-doctor/SKILL.md'"
assert "23d espalier: promotion feature-branch lane + race guard" \
  "grep -q 'Branch lane (multi-dev)' '$TMP/espalier/skills/espalier/SKILL.md' && grep -q 'FETCH_HEAD:espalier/.conventions.tsv' '$TMP/espalier/skills/espalier/SKILL.md'"
assert "23e espalier: unattended Stage 0 continues to Stage 1" \
  "grep -q 'continue to\\s*$' '$TMP/espalier/skills/espalier/SKILL.md' || grep -q 'continue to Stage 1' '$TMP/espalier/skills/espalier/SKILL.md'"
assert "23f fix lane: unattended Stage 0 continues to Auto-Link Discovery" \
  "grep -q 'Stage 0 Auto-Link' '$TMP/espalier/skills/espalier-fix/SKILL.md' && grep -q 'not Stage 1' '$TMP/espalier/skills/espalier-fix/SKILL.md'"
assert "23g fix lane: cross-branch slug-collision pointer" \
  "grep -q 'Slug collisions across branches' '$TMP/espalier/skills/espalier-fix/SKILL.md'"
assert "23h pipeline: maintenance section + slug recipe" \
  "grep -q 'Multi-Developer Maintenance' '$TMP/espalier/pipeline.md' && grep -q 'rebuild-commit-index.sh' '$TMP/espalier/skills/espalier-prune/SKILL.md'"
assert "23i development-process template: Maintenance Commits anchor" \
  "grep -q 'ESPALIER MAINTENANCE COMMITS v2' '$PLUGIN_DIR/templates/rules/development-process.md'"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# ─── Test 24: B-team text + migration v0.16.0 → v0.17.0 fixture ───────────
echo "Test 24: v0.17.0 gardener/per-key text + migration fixture"
MIGRATE17="$SCRIPT_DIR/migrate-v0.16.0-to-v0.17.0.sh"
TMP=$(mktemp -d -t smoke24.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --yes --force >/dev/null 2>&1 )
# B-team generated-text pins (rota, defaults flip, stamp protocol, playbooks).
assert "24a doctor skill carries the shared-stamp protocol" \
  "grep -q '.doctor-stamp' '$TMP/espalier/skills/espalier-doctor/SKILL.md' && grep -q 'doctor_stamp_shared' '$TMP/espalier/skills/espalier-doctor/SKILL.md'"
assert "24b doctor skill states the restamp-clean end-of-session rule" \
  "grep -qi 're-run' '$TMP/espalier/skills/espalier-doctor/SKILL.md' && grep -q 'clean' '$TMP/espalier/skills/espalier-doctor/SKILL.md'"
assert "24c stamp-conflict one-liner present (keep the newer line)" \
  "grep -qi 'keep the newer line' '$TMP/espalier/skills/espalier-doctor/SKILL.md'"
assert "24d prune skill names the gardener rota" \
  "grep -qi 'gardener' '$TMP/espalier/skills/espalier-prune/SKILL.md'"
assert "24e same-key observation-append playbook (keep both lines)" \
  "grep -qi 'keep both lines' '$TMP/espalier/skills/espalier-prune/SKILL.md'"
assert "24f Stage 0 default flips to Proceed with rota pointer (full lane)" \
  "grep -qi 'gardener rota' '$TMP/espalier/skills/espalier/SKILL.md'"
assert "24g Stage 0 default flips to Proceed with rota pointer (fix lane)" \
  "grep -qi 'gardener rota' '$TMP/espalier/skills/espalier-fix/SKILL.md'"
assert "24h promotion flip text targets the key file" \
  "grep -q 'conventions/k-' '$TMP/espalier/skills/espalier/SKILL.md'"
assert "24i race guard reads the per-key file first" \
  "grep -q 'FETCH_HEAD:espalier/conventions/k-' '$TMP/espalier/skills/espalier/SKILL.md'"
assert "24j tracked stamp not gitignored in a fresh install" \
  "( cd '$TMP' && ! git check-ignore -q espalier/.doctor-stamp )"

# Migration fixture: regress the v0.17 install to a v0.16 shape.
for f in pipeline.md skills/espalier/SKILL.md skills/espalier-fix/SKILL.md \
         skills/espalier-prune/SKILL.md skills/espalier-doctor/SKILL.md hooks/drift-helpers.sh; do
  echo "# pre-v0.17 stub" > "$TMP/espalier/$f"
done
( cd "$TMP" && git add -A >/dev/null 2>&1 && git -c user.email=t@t -c user.name=t commit -qm "v0.16 fixture" )
S24=$(cd "$TMP" && git status --porcelain | sort)
M17_DRY=$( cd "$TMP" && bash "$MIGRATE17" --dry-run --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
S24B=$(cd "$TMP" && git status --porcelain | sort)
assert "24k dry-run writes nothing"          "[ \"\$S24\" = \"\$S24B\" ]"
M17_OUT=$( cd "$TMP" && bash "$MIGRATE17" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
M17_RC=$?
assert "24l apply exits 0"                   "[ $M17_RC -eq 0 ]"
assert "24m pure-copy files refreshed to v0.17" \
  "grep -q 'doctor_stamp_shared' '$TMP/espalier/hooks/drift-helpers.sh' && grep -qi 'gardener' '$TMP/espalier/skills/espalier-prune/SKILL.md'"
assert "24n customised files backed up on diff" "[ -f '$TMP/espalier/pipeline.md.pre-v0.17.bak' ]"
M17_RERUN=$( cd "$TMP" && bash "$MIGRATE17" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
assert "24o re-run is a no-op"               "echo \"\$M17_RERUN\" | grep -qi 'nothing to do'"
# Hand-added ignore line must make the migration fail its gitignore assert.
echo "espalier/.doctor-stamp" >> "$TMP/.gitignore"
for f in pipeline.md; do echo "# stub again" > "$TMP/espalier/$f"; done
M17_BAD=$( cd "$TMP" && bash "$MIGRATE17" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1; echo "RC=$?" )
assert "24p ignored .doctor-stamp is refused at run time" \
  "echo \"\$M17_BAD\" | grep -q 'RC=1' && echo \"\$M17_BAD\" | grep -qi 'doctor-stamp'"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# ─── Test 25: v0.18.0 map lane — wiring, greenfield, migration ────────────
echo "Test 25: v0.18.0 map lane (wiring + greenfield + migration)"
MIGRATE18="$SCRIPT_DIR/migrate-v0.17.0-to-v0.18.0.sh"

# 25a-h: fresh full install (all platforms) carries the map lane end to end.
TMP=$(mktemp -d -t smoke25.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
M25_OUT=$( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=all --yes --force 2>&1 )
assert "25a map skill copied"            "grep -q '^name: espalier-map' '$TMP/espalier/skills/espalier-map/SKILL.md'"
assert "25b map skill linked (all three)" "[ -L '$TMP/.claude/skills/espalier-map' ] && [ -L '$TMP/.agents/skills/espalier-map' ] && [ -L '$TMP/.github/skills/espalier-map' ]"
assert "25c map-guard executable"        "[ -x '$TMP/espalier/hooks/map-guard.sh' ]"
assert "25d settings.json map-guard entry" "grep -q 'map-guard' '$TMP/.claude/settings.json'"
assert "25e codex map-guard block"       "grep -q 'ESPALIER MAP GUARD v1' '$TMP/.codex/config.toml' && { [ '$HAVE_TOMLLIB' = no ] || python3 -c 'import tomllib; tomllib.load(open(\"$TMP/.codex/config.toml\",\"rb\"))'; }"
assert "25f copilot gates map-guard"     "grep -q 'map-guard' '$TMP/.github/hooks/espalier-gates.json' && python3 -c 'import json; json.load(open(\"$TMP/.github/hooks/espalier-gates.json\"))'"
assert "25g max-open-tickets key"        "grep -q '^max-open-tickets: 9' '$TMP/espalier/.espalier-config'"
assert "25h checks 59+60 pass"           "echo \"\$M25_OUT\" | grep -qF '[59/$N_ALL] OK' && echo \"\$M25_OUT\" | grep -qF '[60/$N_ALL] OK'"
assert "25i maps dir created"            "[ -d '$TMP/espalier/maps' ]"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# 25j-n: greenfield Pass 1 — no Phase 2 writes; placeholder gate; skips render.
TMP=$(mktemp -d -t smoke25g.XXXX)
make_smoke_repo "$TMP"
G25_OUT=$( cd "$TMP" && bash "$BOOTSTRAP" --lang=unsupported --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=claude --greenfield --yes --force 2>&1 )
G25_RC=$?
assert "25j greenfield bootstrap exits 0"  "[ $G25_RC -eq 0 ]"
assert "25k .greenfield marker recorded"   "[ -f '$TMP/espalier/.greenfield' ]"
assert "25l placeholder gate present"      "grep -q 'greenfield placeholder' '$TMP/espalier/hooks/pre-push-gate.sh'"
assert "25m phase2 checks render as skips" "echo \"\$G25_OUT\" | grep -qF 'phase2-coding-skill (skipped — pending greenfield Pass 2)'"
assert "25n greenfield validation passes"  "echo \"\$G25_OUT\" | grep -q 'Validation: $N_CLAUDE/$N_CLAUDE passed'"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# 25o-t: migration v0.17.0 → v0.18.0 fixture — strip v0.18 bits from a fresh
# install, migrate, verify, re-run is a no-op.
TMP=$(mktemp -d -t smoke25m.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=claude --yes --force >/dev/null 2>&1 )
( cd "$TMP" \
  && rm -rf espalier/skills/espalier-map espalier/hooks/map-guard.sh espalier/maps .claude/skills/espalier-map \
  && grep -v 'mode=decision' espalier/skills/espalier-grill/SKILL.md > g.tmp && mv g.tmp espalier/skills/espalier-grill/SKILL.md \
  && grep -v '^max-open-tickets' espalier/.espalier-config > c.tmp && mv c.tmp espalier/.espalier-config )
M18_DRY=$( cd "$TMP" && bash "$MIGRATE18" --dry-run --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
assert "25o dry-run lists missing markers"  "echo \"\$M18_DRY\" | grep -q 'espalier-map lane skill'"
assert "25p dry-run creates nothing"        "[ ! -f '$TMP/espalier/hooks/map-guard.sh' ]"
M18_OUT=$( cd "$TMP" && bash "$MIGRATE18" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
M18_RC=$?
assert "25q apply exits 0"                  "[ $M18_RC -eq 0 ]"
assert "25r skill + guard + link installed" "grep -q '^name: espalier-map' '$TMP/espalier/skills/espalier-map/SKILL.md' && [ -x '$TMP/espalier/hooks/map-guard.sh' ] && [ -L '$TMP/.claude/skills/espalier-map' ]"
assert "25s config + settings wired"        "grep -q '^max-open-tickets:' '$TMP/espalier/.espalier-config' && grep -q 'map-guard' '$TMP/.claude/settings.json'"
M18_RERUN=$( cd "$TMP" && bash "$MIGRATE18" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
assert "25t re-run is a no-op"              "echo \"\$M18_RERUN\" | grep -qi 'nothing to do'"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# ─── Test 26: v0.19.0 run lane — wiring, engine, dispatch e2e, migration ──
echo "Test 26: v0.19.0 run lane (wiring + engine + stub-CLI dispatch + migration)"
MIGRATE19="$SCRIPT_DIR/migrate-v0.18.0-to-v0.19.0.sh"
TMP=$(mktemp -d -t smoke26.XXXX)
rm -rf "$TMP/../wt26"   # stale worktrees from an aborted prior run poison the resume path
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=claude --yes --force >/dev/null 2>&1 )
assert "26a run skill copied + linked" \
  "grep -q '^name: espalier-maprun' '$TMP/espalier/skills/espalier-maprun/SKILL.md' && [ -L '$TMP/.claude/skills/espalier-maprun' ]"
assert "26b maprun engine present + executable" \
  "[ -f '$TMP/espalier/hooks/maprun.py' ] && [ -x '$TMP/espalier/hooks/maprun-dispatch.sh' ] && [ -x '$TMP/espalier/hooks/maprun-verify.sh' ]"

# Stub CLI: a fake `claude` that reads the outcome path out of the -p prompt
# and writes the sentinel the mode asks for. Dispatch runs it via PATH.
mkdir -p "$TMP/bin"
cat > "$TMP/bin/claude" << 'FAKECLI'
#!/bin/bash
PROMPT="${2:-}"
OUT=$(printf '%s' "$PROMPT" | grep -o 'espalier/changes/[^ ]*\.maprun-outcome' | head -1)
sleep "${FAKE_CLAUDE_SLEEP:-1}"
echo '{"type":"result","subtype":"success","is_error":false,"num_turns":1}'
[ -z "$OUT" ] && exit 0
case "${FAKE_CLAUDE_MODE:-pass}" in
  park)
    printf 'Q: which index?\n' > "$(dirname "$OUT")/.maprun-question.md"
    printf 'PARKED\n' > "$OUT" ;;
  *)
    # Commit real work like a real worker would — merge/verify need commits.
    echo "stub work $$" > "stub-work.txt"
    git add -A >/dev/null 2>&1
    git -c user.email=w@t -c user.name=w commit -qm "feat: stub work" >/dev/null 2>&1
    printf 'PASSED\n' > "$OUT" ;;
esac
FAKECLI
chmod +x "$TMP/bin/claude"

# Map fixture: two tickets, FILED skeletons committed on main (the base branch).
mkdir -p "$TMP/espalier/maps/m26/plan" \
         "$TMP/espalier/changes/feat/2026-01-01-alpha" "$TMP/espalier/changes/feat/2026-01-01-beta"
for s in alpha beta; do
  printf -- '---\ncharted_from: maps/m26\n---\n# req %s\n' "$s" > "$TMP/espalier/changes/feat/2026-01-01-$s/requirements.md"
  printf '# Pipeline State\n\n## Status\n- Current Stage: 0\n- Status: FILED\n' > "$TMP/espalier/changes/feat/2026-01-01-$s/pipeline-state.md"
done
cat > "$TMP/espalier/maps/m26/plan/plan.json" << 'PLAN26'
{
  "map": "m26", "integration_branch": "feat/m26", "base_branch": "main",
  "concurrency": 2, "worktree_root": "../wt26",
  "worker_platform": "claude", "worker_mode": "session", "model": "opus",
  "workspaces": [], "union_merge": [], "worker_env": {"CI": "1"},
  "verify": {"commands": [{"name": "smoke", "dir": ".", "run": "true"}]},
  "tickets": [
    {"key": "a", "slug": "2026-01-01-alpha", "name": "Alpha", "deps": [], "requirement": "feat: alpha"},
    {"key": "b", "slug": "2026-01-01-beta", "name": "Beta", "deps": ["a"], "requirement": "feat: beta"}
  ]
}
PLAN26
( cd "$TMP" && git add -A >/dev/null 2>&1 && git -c user.email=t@t -c user.name=t commit -qm "m26 fixture" )
MP="$TMP/espalier/maps/m26"
assert "26c init + frontier" \
  "( cd '$TMP' && python3 espalier/hooks/maprun.py '$MP' init >/dev/null && [ \"\$(python3 espalier/hooks/maprun.py '$MP' frontier)\" = 'a' ] )"
assert "26d invalid mark rejected" \
  "! ( cd '$TMP' && python3 espalier/hooks/maprun.py '$MP' mark a BOGUS >/dev/null 2>&1 )"
assert "26d2 pause empties frontier; resume restores it" \
  "( cd '$TMP' && python3 espalier/hooks/maprun.py '$MP' pause hold >/dev/null && [ -z \"\$(python3 espalier/hooks/maprun.py '$MP' frontier)\" ] && python3 espalier/hooks/maprun.py '$MP' status | grep -q PAUSED && python3 espalier/hooks/maprun.py '$MP' resume >/dev/null && [ \"\$(python3 espalier/hooks/maprun.py '$MP' frontier)\" = 'a' ] )"

# 26e-i: session-mode dispatch end to end with the stub CLI.
D26=$( cd "$TMP" && PATH="$TMP/bin:$PATH" bash espalier/hooks/maprun-dispatch.sh "$MP" a 2>&1 )
assert "26e dispatch records DISPATCHED + pid + worktree" \
  "python3 -c \"import json;s=json.load(open('$MP/plan/state.json'))['tickets']['a'];assert s['status']=='DISPATCHED' and s['pid'] and s['worktree']\""
SENT="$TMP/../wt26/m26/a/espalier/changes/feat/2026-01-01-alpha/.maprun-outcome"
for i in $(seq 1 20); do [ -f "$SENT" ] && break; sleep 1; done
assert "26f stub worker wrote PASSED sentinel"  "grep -q PASSED '$SENT'"
assert "26g heartbeat written by supervisor"    "[ -s '$MP/plan/logs/a.heartbeat' ]"
assert "26g2 push block is worktree-scoped (shared config untouched)" \
  "[ -z \"\$(git -C '$TMP' config remote.origin.pushurl 2>/dev/null)\" ] && [ \"\$(git -C '$TMP/../wt26/m26/a' config remote.origin.pushurl)\" = 'blocked://maprun-forbids-push' ]"
R26=$( cd "$TMP" && python3 espalier/hooks/maprun.py "$MP" reap 2>&1 )
assert "26h reap classifies PASSED"             "echo \"\$R26\" | grep -q 'a: → PASSED'"
assert "26i merge + verify pass" \
  "( cd '$TMP' && bash espalier/hooks/maprun-merge.sh '$MP' a >/dev/null 2>&1 && python3 espalier/hooks/maprun.py '$MP' mark a MERGED >/dev/null && bash espalier/hooks/maprun-verify.sh '$MP' >/dev/null 2>&1 )"

# 26j-l: resume path — stale sentinel removed, uncommitted work checkpointed.
( cd "$TMP" && python3 espalier/hooks/maprun.py "$MP" mark a TODO >/dev/null )
echo "half-written" > "$TMP/../wt26/m26/a/scratch.txt"
printf 'STALE\n' > "$SENT"   # distinct stale verdict; dispatch must remove it
D26B=$( cd "$TMP" && PATH="$TMP/bin:$PATH" FAKE_CLAUDE_SLEEP=4 bash espalier/hooks/maprun-dispatch.sh "$MP" a 2>&1 )
assert "26j stale sentinel cleared on re-dispatch"  "! grep -q STALE '$SENT' 2>/dev/null"
assert "26k uncommitted work auto-checkpointed" \
  "( cd '$TMP/../wt26/m26/a' && git log --oneline -3 | grep -q 'wip(maprun)' )"
for i in $(seq 1 20); do [ -f "$SENT" ] && break; sleep 1; done
assert "26l re-dispatched worker completed"         "grep -q PASSED '$SENT'"
( cd "$TMP" && python3 espalier/hooks/maprun.py "$MP" reap >/dev/null 2>&1 && python3 espalier/hooks/maprun.py "$MP" mark a MERGED >/dev/null )

# 26m-o: question channel — worker parks in ITS worktree; reap collects.
D26C=$( cd "$TMP" && PATH="$TMP/bin:$PATH" FAKE_CLAUDE_MODE=park bash espalier/hooks/maprun-dispatch.sh "$MP" b 2>&1 )
BSENT="$TMP/../wt26/m26/b/espalier/changes/feat/2026-01-01-beta/.maprun-outcome"
for i in $(seq 1 20); do [ -f "$BSENT" ] && break; sleep 1; done
R26C=$( cd "$TMP" && python3 espalier/hooks/maprun.py "$MP" reap 2>&1 )
assert "26m reap parks the ticket"          "echo \"\$R26C\" | grep -q 'b: → PARKED'"
assert "26n question collected master-side" \
  "[ -f '$MP/plan/questions/b.md' ] && [ ! -f '$TMP/../wt26/m26/b/espalier/changes/feat/2026-01-01-beta/.maprun-question.md' ]"
D26D=$( cd "$TMP" && PATH="$TMP/bin:$PATH" bash espalier/hooks/maprun-dispatch.sh "$MP" b 2>&1; echo "RC=$?" )
assert "26o dispatch refuses while question unanswered (exit 4)" \
  "echo \"\$D26D\" | grep -q 'RC=4'"
[ "$KEEP" != "yes" ] && rm -rf "$TMP/../wt26" "$TMP"   # worktrees FIRST — $TMP/.. is unresolvable once $TMP is gone

# 26u-w: staged worker mode — the wrapper loops one session per stage group.
TMP=$(mktemp -d -t smoke26s.XXXX)
rm -rf "$TMP/../wt26s"   # stale worktrees from an aborted prior run poison the resume path
make_smoke_repo "$TMP"
mkdir -p "$TMP/espalier/hooks" "$TMP/espalier/maps/sm/plan" "$TMP/espalier/changes/feat/2026-01-02-gamma" "$TMP/bin"
cp "$PLUGIN_DIR/hook-templates/"maprun*.* "$TMP/espalier/hooks/"
chmod +x "$TMP/espalier/hooks/"*.sh
printf -- '---\ncharted_from: maps/sm\n---\n# req gamma\n' > "$TMP/espalier/changes/feat/2026-01-02-gamma/requirements.md"
printf '# Pipeline State\n\n## Status\n- Current Stage: 0\n- Status: FILED\n' > "$TMP/espalier/changes/feat/2026-01-02-gamma/pipeline-state.md"
cat > "$TMP/espalier/maps/sm/plan/plan.json" << 'PLAN26S'
{"map":"sm","integration_branch":"feat/sm","base_branch":"main","concurrency":1,
 "worktree_root":"../wt26s","worker_platform":"claude","worker_mode":"staged",
 "model":"opus","workspaces":[],"union_merge":[],"worker_env":{"CI":"1"},
 "tickets":[{"key":"g","slug":"2026-01-02-gamma","name":"Gamma","deps":[],"requirement":"feat: gamma"}]}
PLAN26S
cat > "$TMP/bin/claude" << 'FAKECLI2'
#!/bin/bash
# staged stub: leg 1 advances the stage to 3 (no sentinel); leg 2 writes PASSED
PROMPT="${2:-}"
OUT=$(printf '%s' "$PROMPT" | grep -o 'espalier/changes/[^ ]*\.maprun-outcome' | head -1)
STATE="$(dirname "$OUT")/pipeline-state.md"
sleep 1
CUR=$(grep -m1 '^- Current Stage:' "$STATE" | grep -o '[0-9][0-9]*' | head -1)
echo "leg saw stage=$CUR"
if [ "${CUR:-0}" -lt 3 ]; then
  sed -i '' 's/^- Current Stage:.*/- Current Stage: 3/' "$STATE" 2>/dev/null \
    || sed -i 's/^- Current Stage:.*/- Current Stage: 3/' "$STATE"
else
  # a PASSED ticket carries work: one with no commit is ESCALATED at reap (26w2)
  echo gamma > gamma.txt && git add gamma.txt && git -c user.email=t@t -c user.name=t commit -qm "feat: gamma" >/dev/null 2>&1
  printf 'PASSED\n' > "$OUT"
fi
FAKECLI2
chmod +x "$TMP/bin/claude"
( cd "$TMP" && git add -A >/dev/null 2>&1 && git -c user.email=t@t -c user.name=t commit -qm "staged fixture" )
MPS="$TMP/espalier/maps/sm"
( cd "$TMP" && python3 espalier/hooks/maprun.py "$MPS" init >/dev/null 2>&1 )
( cd "$TMP" && PATH="$TMP/bin:$PATH" bash espalier/hooks/maprun-dispatch.sh "$MPS" g >/dev/null 2>&1 )
GSENT="$TMP/../wt26s/sm/g/espalier/changes/feat/2026-01-02-gamma/.maprun-outcome"
for i in $(seq 1 25); do [ -f "$GSENT" ] && break; sleep 1; done
assert "26u staged wrapper reached the sentinel"   "grep -q PASSED '$GSENT'"
assert "26v staged wrapper ran two legs"           "[ \"\$(grep -c 'leg saw stage=' '$MPS/plan/logs/g.log')\" = '2' ]"
R26S=$( cd "$TMP" && python3 espalier/hooks/maprun.py "$MPS" reap 2>&1 )
assert "26w staged outcome reaped as PASSED"       "echo \"\$R26S\" | grep -q 'g: → PASSED'"

# 26x-z: observability — feed renders stream-json human-readable; watch is read-only
cat >> "$MPS/plan/logs/g.log" << 'OBSLOG'
{"type":"system","subtype":"init","model":"claude-opus-5"}
{"type":"assistant","message":{"content":[{"type":"thinking","thinking":"plan the gamma work"},{"type":"tool_use","name":"Bash","input":{"command":"npm test"}}]}}
{"type":"user","message":{"content":[{"type":"tool_result","content":[{"type":"text","text":"2 passing"}],"is_error":false}]}}
{"type":"result","subtype":"success","is_error":false,"num_turns":3,"total_cost_usd":0.42}
OBSLOG
F26=$( cd "$TMP" && python3 espalier/hooks/maprun.py "$MPS" feed g 2>&1 )
assert "26x feed renders THINK/TOOL/RES lines" \
  "echo \"\$F26\" | grep -q 'THINK plan the gamma work' && echo \"\$F26\" | grep -q 'TOOL  Bash: npm test' && echo \"\$F26\" | grep -q 'RES  2 passing'"
S26_BEFORE=$(cat "$MPS/plan/state.json")
W26=$( cd "$TMP" && python3 espalier/hooks/maprun.py "$MPS" watch --once 2>&1 )
assert "26y watch --once renders a frame" \
  "echo \"\$W26\" | grep -q 'read-only view' && echo \"\$W26\" | grep -q 'PASSED     g'"
assert "26z watch mutates nothing" \
  "[ \"\$(cat '$MPS/plan/state.json')\" = \"\$S26_BEFORE\" ]"
# 26w2-w6: review fixes in the engine — a PASSED with no commits is not a pass,
# an escalation that is resolved unblocks its dependents, the outcome sentinel
# can never be committed, and merge refuses a ticket that did not pass.
cat > "$TMP/bin/claude" << 'FAKECLI3'
#!/bin/bash
# empty-pass stub: reports PASSED without committing anything
OUT=$(printf '%s' "${2:-}" | grep -o 'espalier/changes/[^ ]*\.maprun-outcome' | head -1)
printf 'PASSED\n' > "$OUT"
FAKECLI3
chmod +x "$TMP/bin/claude"
mkdir -p "$TMP/espalier/maps/mx/plan"
for s in eps zeta; do
  mkdir -p "$TMP/espalier/changes/feat/2026-01-03-$s"
  printf -- '---\ncharted_from: maps/mx\n---\n# req %s\n' "$s" > "$TMP/espalier/changes/feat/2026-01-03-$s/requirements.md"
  printf '# Pipeline State\n\n## Status\n- Current Stage: 0\n- Status: FILED\n' > "$TMP/espalier/changes/feat/2026-01-03-$s/pipeline-state.md"
done
cat > "$TMP/espalier/maps/mx/plan/plan.json" << 'PLAN26X'
{
  "map": "mx", "integration_branch": "feat/mx", "base_branch": "main",
  "concurrency": 2, "worktree_root": "../wt26x",
  "worker_platform": "claude", "worker_mode": "session", "model": "opus",
  "workspaces": [], "union_merge": [], "worker_env": {"CI": "1"},
  "verify": {"commands": [{"name": "smoke", "run": "true"}]},
  "tickets": [
    {"key": "e", "slug": "2026-01-03-eps", "name": "Eps", "deps": [], "requirement": "feat: eps"},
    {"key": "z", "slug": "2026-01-03-zeta", "name": "Zeta", "deps": ["e"], "requirement": "feat: zeta"}
  ]
}
PLAN26X
( cd "$TMP" && git add -A >/dev/null 2>&1 && git -c user.email=t@t -c user.name=t commit -qm "mx fixture" )
MPX="$TMP/espalier/maps/mx"
( cd "$TMP" && python3 espalier/hooks/maprun.py "$MPX" init >/dev/null 2>&1 )
( cd "$TMP" && PATH="$TMP/bin:$PATH" bash espalier/hooks/maprun-dispatch.sh "$MPX" e >/dev/null 2>&1 )
ESENT="$TMP/../wt26x/mx/e/espalier/changes/feat/2026-01-03-eps/.maprun-outcome"
for i in $(seq 1 25); do [ -f "$ESENT" ] && break; sleep 1; done
sleep 1
R26X=$( cd "$TMP" && python3 espalier/hooks/maprun.py "$MPX" reap 2>&1 )
assert "26w2 a PASSED outcome with no commit on the ticket branch is reaped as ESCALATED, not PASSED" \
  "echo \"\$R26X\" | grep -q 'e: → ESCALATED' && ! echo \"\$R26X\" | grep -q 'e: → PASSED'"
M26X=$( cd "$TMP" && bash espalier/hooks/maprun-merge.sh "$MPX" e 2>&1 ); M26X_RC=$?
assert "26w3 maprun-merge.sh refuses a ticket that is not PASSED (exit 1, nothing merged)" \
  "[ $M26X_RC -eq 1 ] && ! git -C '$TMP' log --format=%s feat/mx 2>/dev/null | grep -q '^merge(e)'"
S26X=$( cd "$TMP" && python3 espalier/hooks/maprun.py "$MPX" status 2>&1 )
U26X=$( cd "$TMP" && python3 espalier/hooks/maprun.py "$MPX" mark e MERGED 2>&1 )
assert "26w4 the dependent is BLOCKED while the escalation stands; resolving it (mark e MERGED) unblocks it and lifts the halt — the frontier is z again" \
  "echo \"\$S26X\" | grep -q 'BLOCKED' && echo \"\$U26X\" | grep -q 'unblocked: z' \
   && [ \"\$( cd '$TMP' && python3 espalier/hooks/maprun.py '$MPX' frontier )\" = 'z' ] && ! ( cd '$TMP' && python3 espalier/hooks/maprun.py '$MPX' status | grep -qi '^ *halted' )"
# 26w7: a worker still running past max_worker_seconds is stopped, with its
# children, and ESCALATED — a loop that keeps writing is never "silent".
printf '#!/bin/bash\n# hanging stub: writes forever, never reports\nwhile :; do echo working; sleep 1; done\n' > "$TMP/bin/claude"
chmod +x "$TMP/bin/claude"
( cd "$TMP" && PATH="$TMP/bin:$PATH" bash espalier/hooks/maprun-dispatch.sh "$MPX" z >/dev/null 2>&1 )
PID26W7=""; for i in $(seq 1 20); do PID26W7=$(python3 -c "import json;print(json.load(open('$MPX/plan/state.json'))['tickets']['z'].get('pid') or '')" 2>/dev/null); [ -n "$PID26W7" ] && break; sleep 1; done
python3 -c "
import json; p='$MPX/plan/state.json'; s=json.load(open(p))
s['tickets']['z']['started_epoch'] -= 30000; json.dump(s, open(p, 'w'))"
R26W7=$( cd "$TMP" && python3 espalier/hooks/maprun.py "$MPX" reap 2>&1 )
sleep 1
assert "26w7 a worker past max_worker_seconds (default 21600) is stopped and ESCALATED; its process is gone" \
  "[ -n '$PID26W7' ] && echo \"\$R26W7\" | grep -q 'z: → ESCALATED' && echo \"\$R26W7\" | grep -q 'max_worker_seconds' && ! kill -0 '$PID26W7' 2>/dev/null"
assert "26w5 the outcome sentinel is excluded in the shared info/exclude and is in no commit of the ticket branch" \
  "grep -qxF '.maprun-*' '$TMP/.git/info/exclude' && ! git -C '$TMP' log --name-only --format= feat/2026-01-03-eps 2>/dev/null | grep -q 'maprun-outcome'"
printf '{not json' > "$MPX/plan/state.json"
C26X=$( cd "$TMP" && python3 espalier/hooks/maprun.py "$MPX" status 2>&1 ); C26X_RC=$?
( cd "$TMP" && python3 espalier/hooks/maprun.py "$MPX" init --force >/dev/null 2>&1 ); C26X_INIT=$?
assert "26w6 an unreadable state.json is reported (no traceback, non-zero exit) and 'init --force' reseeds it" \
  "[ $C26X_RC -ne 0 ] && echo \"\$C26X\" | grep -q 'unreadable' && ! echo \"\$C26X\" | grep -q 'Traceback' && [ $C26X_INIT -eq 0 ] && ( cd '$TMP' && python3 espalier/hooks/maprun.py '$MPX' frontier >/dev/null 2>&1 )"
[ "$KEEP" != "yes" ] && rm -rf "$TMP/../wt26x"
[ "$KEEP" != "yes" ] && rm -rf "$TMP/../wt26s" "$TMP"   # worktrees FIRST — $TMP/.. is unresolvable once $TMP is gone

# 26p-t: migration v0.18.0 → v0.19.0 fixture.
TMP=$(mktemp -d -t smoke26m.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=claude --yes --force >/dev/null 2>&1 )
( cd "$TMP" \
  && rm -rf espalier/skills/espalier-maprun .claude/skills/espalier-maprun \
            espalier/hooks/maprun-dispatch.sh espalier/hooks/maprun-merge.sh \
            espalier/hooks/maprun-integration.sh espalier/hooks/maprun-verify.sh \
  && echo "# LOCAL ENGINE" > espalier/hooks/maprun.py \
  && grep -v espalier-maprun CLAUDE.md > c.tmp && mv c.tmp CLAUDE.md )
M19_DRY=$( cd "$TMP" && bash "$MIGRATE19" --dry-run --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
assert "26p dry-run lists missing markers"  "echo \"\$M19_DRY\" | grep -q 'espalier-maprun lane skill'"
assert "26q dry-run creates nothing"        "[ ! -f '$TMP/espalier/hooks/maprun-dispatch.sh' ]"
M19_OUT=$( cd "$TMP" && bash "$MIGRATE19" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
M19_RC=$?
assert "26r apply exits 0 + wires the lane" \
  "[ $M19_RC -eq 0 ] && grep -q '^name: espalier-maprun' '$TMP/espalier/skills/espalier-maprun/SKILL.md' && [ -L '$TMP/.claude/skills/espalier-maprun' ] && [ -x '$TMP/espalier/hooks/maprun-dispatch.sh' ]"
assert "26s locally-adapted engine preserved" \
  "grep -q 'LOCAL ENGINE' '$TMP/espalier/hooks/maprun.py'"
M19_RERUN=$( cd "$TMP" && bash "$MIGRATE19" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
assert "26t re-run is a no-op"              "echo \"\$M19_RERUN\" | grep -qi 'nothing to do'"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# ─── Test 27: v0.20.0 slice PRs — engine, config hygiene, stub-gh e2e, migration ──
echo "Test 27: v0.20.0 slice PRs (maprun-pr + config hygiene + stub-gh e2e + migration)"
MIGRATE20="$SCRIPT_DIR/migrate-v0.19.0-to-v0.20.0.sh"
TMP=$(mktemp -d -t smoke27.XXXX)
rm -rf "$TMP/../wt27"   # stale worktrees from an aborted prior run poison the resume path
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=claude --yes --force >/dev/null 2>&1 )
assert "27a maprun-pr.sh shipped + executable" \
  "[ -x '$TMP/espalier/hooks/maprun-pr.sh' ]"

# Bare origin + stub gh: pushes are real (file remote), the forge is faked.
git init --bare -q "$TMP/.origin.git"
( cd "$TMP" && git remote add origin "$TMP/.origin.git" )
mkdir -p "$TMP/bin"
cat > "$TMP/bin/gh" << 'FAKEGH'
#!/bin/bash
echo "gh $*" >> "${GH_LOG:?}"
case "$1" in
  auth) exit 0 ;;
  api)  echo "true" ;;
  pr)
    case "$2" in
      list)   ;;                                        # no existing PR
      create) echo "https://github.com/x/y/pull/7" ;;
    esac ;;
esac
exit 0
FAKEGH
chmod +x "$TMP/bin/gh"
export GH_LOG="$TMP/gh.log"; : > "$GH_LOG"

cat > "$TMP/bin/claude" << 'FAKECLI'
#!/bin/bash
PROMPT="${2:-}"
OUT=$(printf '%s' "$PROMPT" | grep -o 'espalier/changes/[^ ]*\.maprun-outcome' | head -1)
sleep 1
echo '{"type":"result","subtype":"success","is_error":false,"num_turns":1}'
[ -z "$OUT" ] && exit 0
echo "stub work $$" > "stub-work.txt"
git add -A >/dev/null 2>&1
git -c user.email=w@t -c user.name=w commit -qm "feat: stub work" >/dev/null 2>&1
printf 'PASSED\n' > "$OUT"
FAKECLI
chmod +x "$TMP/bin/claude"

mkdir -p "$TMP/espalier/maps/m27/plan" "$TMP/espalier/changes/feat/2026-01-03-delta"
printf -- '---\ncharted_from: maps/m27\n---\n# req delta\n' > "$TMP/espalier/changes/feat/2026-01-03-delta/requirements.md"
printf '# Pipeline State\n\n## Status\n- Current Stage: 0\n- Status: FILED\n' > "$TMP/espalier/changes/feat/2026-01-03-delta/pipeline-state.md"
cat > "$TMP/espalier/maps/m27/plan/plan.json" << 'PLAN27'
{
  "map": "m27", "integration_branch": "feat/m27", "base_branch": "main",
  "concurrency": 1, "worktree_root": "../wt27",
  "worker_platform": "claude", "worker_mode": "session", "model": "opus",
  "workspaces": [], "union_merge": [], "worker_env": {"CI": "1"},
  "pr": { "remote": "origin", "draft": false, "labels": [] },
  "verify": {"commands": [{"name": "smoke", "dir": ".", "run": "true"}]},
  "tickets": [
    {"key": "d", "slug": "2026-01-03-delta", "name": "Delta", "deps": [], "requirement": "feat: delta"}
  ]
}
PLAN27
( cd "$TMP" && git add -A >/dev/null 2>&1 && git -c user.email=t@t -c user.name=t commit -qm "m27 fixture" )
MP27="$TMP/espalier/maps/m27"
( cd "$TMP" && python3 espalier/hooks/maprun.py "$MP27" init >/dev/null 2>&1 )

# setup: creates + pushes the integration branch before any dispatch exists
S27=$( cd "$TMP" && PATH="$TMP/bin:$PATH" bash espalier/hooks/maprun-pr.sh "$MP27" setup 2>&1 )
assert "27b setup pushes the integration branch to origin" \
  "git -C '$TMP/.origin.git' show-ref --verify --quiet refs/heads/feat/m27"

( cd "$TMP" && PATH="$TMP/bin:$PATH" bash espalier/hooks/maprun-dispatch.sh "$MP27" d >/dev/null 2>&1 )
DSENT="$TMP/../wt27/m27/d/espalier/changes/feat/2026-01-03-delta/.maprun-outcome"
for i in $(seq 1 20); do [ -f "$DSENT" ] && break; sleep 1; done
( cd "$TMP" && python3 espalier/hooks/maprun.py "$MP27" reap >/dev/null 2>&1 )

# open BEFORE merge: pushes the ticket branch, opens + records the slice PR
O27=$( cd "$TMP" && PATH="$TMP/bin:$PATH" bash espalier/hooks/maprun-pr.sh "$MP27" open d 2>&1 )
assert "27c open pushes the ticket branch to origin" \
  "git -C '$TMP/.origin.git' show-ref --verify --quiet refs/heads/espalier/2026-01-03-delta"
assert "27d open records the slice PR in state" \
  "python3 -c \"import json;s=json.load(open('$MP27/plan/state.json'))['tickets']['d'];assert s['pr_number']==7 and 'pull/7' in s['pr_url']\""
assert "27e status shows the PR number" \
  "( cd '$TMP' && python3 espalier/hooks/maprun.py '$MP27' status | grep -q 'PR#7' )"

( cd "$TMP" && bash espalier/hooks/maprun-merge.sh "$MP27" d >/dev/null 2>&1 \
  && python3 espalier/hooks/maprun.py "$MP27" mark d MERGED >/dev/null 2>&1 )
SY27=$( cd "$TMP" && PATH="$TMP/bin:$PATH" bash espalier/hooks/maprun-pr.sh "$MP27" sync 2>&1 )
assert "27f sync pushes the merged integration branch (slice branch contained)" \
  "[ \"\$(git -C '$TMP/.origin.git' rev-list --count 'espalier/2026-01-03-delta..feat/m27')\" -ge 1 ] \
   && [ \"\$(git -C '$TMP/.origin.git' merge-base espalier/2026-01-03-delta feat/m27)\" = \"\$(git -C '$TMP/.origin.git' rev-parse espalier/2026-01-03-delta)\" ]"

# F6 regression: creating the integration worktree (merge above) must NOT
# poison the shared git config — the master's own pushes depend on it.
assert "27g shared config never poisoned by the integration worktree" \
  "[ -z \"\$(git -C '$TMP' config remote.origin.pushurl 2>/dev/null)\" ]"
# ...and a config poisoned by a pre-v0.20 engine is healed on the next run.
( cd "$TMP" && git config remote.origin.pushurl "blocked://maprun-forbids-push" )
( cd "$TMP" && bash espalier/hooks/maprun-integration.sh "$MP27" >/dev/null 2>&1 )
assert "27h poisoned shared pushurl healed by maprun-integration.sh" \
  "[ -z \"\$(git -C '$TMP' config remote.origin.pushurl 2>/dev/null)\" ]"

# final opens nothing without a passing verify of the branch's current head
F27N=$( cd "$TMP" && PATH="$TMP/bin:$PATH" bash espalier/hooks/maprun-pr.sh "$MP27" final 2>&1 ); F27N_RC=$?
( cd "$TMP" && bash espalier/hooks/maprun-verify.sh "$MP27" >/dev/null 2>&1 )
I27=$(git -C "$TMP" rev-parse feat/m27)
git -C "$TMP" update-ref refs/heads/feat/m27 "$(git -C "$TMP" -c user.email=t@t -c user.name=t commit-tree "$I27^{tree}" -p "$I27" -m "fix after verify")"
F27S=$( cd "$TMP" && PATH="$TMP/bin:$PATH" bash espalier/hooks/maprun-pr.sh "$MP27" final 2>&1 ); F27S_RC=$?
assert "27i0 final refuses with no verify report, and with a passing report for an older head (exit 1, no assembly PR created either time)" \
  "[ $F27N_RC -eq 1 ] && echo \"\$F27N\" | grep -q 'no passing verify report' && [ $F27S_RC -eq 1 ] && echo \"\$F27S\" | grep -q 're-run maprun-verify.sh' && ! grep -q 'map(m27)' '$GH_LOG'"
( cd "$TMP" && bash espalier/hooks/maprun-verify.sh "$MP27" >/dev/null 2>&1 )
F27=$( cd "$TMP" && PATH="$TMP/bin:$PATH" bash espalier/hooks/maprun-pr.sh "$MP27" final 2>&1 )
assert "27i final opens the assembly PR against the base branch" \
  "grep -q 'pr create' '$GH_LOG' && grep -q -- '--base main' '$GH_LOG' && grep -q 'map(m27)' '$GH_LOG'"

# Opt-in gate: without a `pr` key every subcommand is a silent no-op.
python3 - << PYSTRIP
import json
p = json.load(open("$MP27/plan/plan.json"))
p.pop("pr", None)
json.dump(p, open("$MP27/plan/plan.json", "w"), indent=2)
PYSTRIP
N27=$( cd "$TMP" && PATH="$TMP/bin:$PATH" bash espalier/hooks/maprun-pr.sh "$MP27" open d 2>&1; echo "RC=$?" )
assert "27j no pr config → no-op exit 0" \
  "echo \"\$N27\" | grep -q 'flow disabled' && echo \"\$N27\" | grep -q 'RC=0'"
unset GH_LOG

# 27p-r: inline worker mode — dispatch prepares the worktree, spawns NOTHING.
mkdir -p "$TMP/espalier/maps/m27i/plan" "$TMP/espalier/changes/feat/2026-01-04-echo"
printf -- '---\ncharted_from: maps/m27i\n---\n# req echo\n' > "$TMP/espalier/changes/feat/2026-01-04-echo/requirements.md"
printf '# Pipeline State\n\n## Status\n- Current Stage: 0\n- Status: FILED\n' > "$TMP/espalier/changes/feat/2026-01-04-echo/pipeline-state.md"
cat > "$TMP/espalier/maps/m27i/plan/plan.json" << 'PLAN27I'
{"map":"m27i","integration_branch":"feat/m27i","base_branch":"main","concurrency":1,
 "worktree_root":"../wt27","worker_platform":"claude","worker_mode":"inline",
 "model":"opus","workspaces":[],"union_merge":[],
 "tickets":[{"key":"e","slug":"2026-01-04-echo","name":"Echo","deps":[],"requirement":"feat: echo"}]}
PLAN27I
( cd "$TMP" && git add -A >/dev/null 2>&1 && git -c user.email=t@t -c user.name=t commit -qm "m27i fixture" )
MP27I="$TMP/espalier/maps/m27i"
( cd "$TMP" && python3 espalier/hooks/maprun.py "$MP27I" init >/dev/null 2>&1 )
I27=$( cd "$TMP" && bash espalier/hooks/maprun-dispatch.sh "$MP27I" e 2>&1; echo "RC=$?" )
assert "27p inline dispatch prepares worktree without spawning" \
  "echo \"\$I27\" | grep -q 'RC=0' && echo \"\$I27\" | grep -q 'no worker spawned' \
   && [ -d '$TMP/../wt27/m27i/e' ] && [ ! -f '$MP27I/plan/logs/e.spawn.sh' ] && [ ! -f '$MP27I/plan/logs/e.pid' ]"
assert "27q inline dispatch marks DISPATCHED pid-less" \
  "python3 -c \"import json;s=json.load(open('$MP27I/plan/state.json'))['tickets']['e'];assert s['status']=='DISPATCHED' and not s['pid'] and s['worktree']\""
assert "27r inline worktree push-blocked, branch off integration" \
  "[ \"\$(git -C '$TMP/../wt27/m27i/e' config remote.origin.pushurl)\" = 'blocked://maprun-forbids-push' ] \
   && [ \"\$(git -C '$TMP/../wt27/m27i/e' branch --show-current)\" = 'espalier/2026-01-04-echo' ]"
[ "$KEEP" != "yes" ] && rm -rf "$TMP/../wt27" "$TMP"   # worktrees FIRST — $TMP/.. is unresolvable once $TMP is gone

# 27k-n: migration v0.19.0 → v0.20.0 fixture.
TMP=$(mktemp -d -t smoke27m.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=claude --yes --force >/dev/null 2>&1 )
# Rewind to a v0.19 install: no maprun-pr.sh, a pre-slice-PR SKILL, and the
# stock v0.19 unscoped push block in maprun-integration.sh.
( cd "$TMP" \
  && rm -f espalier/hooks/maprun-pr.sh \
  && printf -- '---\nname: espalier-maprun\n---\n# v0.19 lane doc (no slice PRs)\n' > espalier/skills/espalier-maprun/SKILL.md )
cat > "$TMP/espalier/hooks/maprun-integration.sh" << 'OLDMI'
#!/usr/bin/env bash
# stock v0.19 excerpt — the unscoped push block the migration must patch
if [ ! -d "$IWT" ]; then
  git -C "$REPO" worktree add "$IWT" "$INTEGRATION" >&2
  git -C "$IWT" config remote.origin.pushurl "blocked://maprun-forbids-push" || true
  git -C "$IWT" config push.default nothing || true
fi
OLDMI
M20_DRY=$( cd "$TMP" && bash "$MIGRATE20" --dry-run --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
assert "27k dry-run lists missing markers + patch"  \
  "echo \"\$M20_DRY\" | grep -q 'maprun-pr.sh' && echo \"\$M20_DRY\" | grep -q 'worktree scope'"
assert "27l dry-run creates nothing"        "[ ! -f '$TMP/espalier/hooks/maprun-pr.sh' ]"
M20_OUT=$( cd "$TMP" && bash "$MIGRATE20" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
M20_RC=$?
assert "27m apply installs engine + patches the push block to worktree scope" \
  "[ $M20_RC -eq 0 ] && [ -x '$TMP/espalier/hooks/maprun-pr.sh' ] \
   && grep -qF 'maprun-pr.sh' '$TMP/espalier/skills/espalier-maprun/SKILL.md' \
   && grep -q -- '--worktree' '$TMP/espalier/hooks/maprun-integration.sh' \
   && [ -f '$TMP/espalier/hooks/maprun-integration.sh.pre-v0.20.bak' ]"
M20_RERUN=$( cd "$TMP" && bash "$MIGRATE20" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
assert "27n re-run is a no-op"              "echo \"\$M20_RERUN\" | grep -qi 'nothing to do'"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# ─── Test 28: v0.21.0 pipeline speed — context pack, delta rounds, migration ──
echo "Test 28: v0.21.0 pipeline speed (context pack + delta re-review + migration)"
MIGRATE21="$SCRIPT_DIR/migrate-v0.20.0-to-v0.21.0.sh"
TMP=$(mktemp -d -t smoke28.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=claude --yes --force >/dev/null 2>&1 )

assert "28a espalier SKILL carries the context-pack section" \
  "grep -qF 'Stage 3 Entry: Context Pack' '$TMP/espalier/skills/espalier/SKILL.md'"
assert "28b pipeline.md carries delta-scope doctrine + push pre-auth" \
  "grep -qF 'DELTA SCOPE' '$TMP/espalier/pipeline.md' && grep -qF 'Push-Target' '$TMP/espalier/pipeline.md'"
assert "28c agent TEMPLATES carry context-pack + delta sections" \
  "grep -qF 'CONTEXT PACK' '$SCRIPT_DIR/../skills/espalier-init/templates/agents/harness-coder.md' \
   && grep -qF 'Delta read scope' '$SCRIPT_DIR/../skills/espalier-init/templates/agents/modes/re-review.md' \
   && grep -qF 'Delta mode (when YOUR prior round was clean)' '$SCRIPT_DIR/../skills/espalier-init/templates/agents/modes/re-review.md'"
assert "28d grill batching rule + fix-lane pack/pre-auth present" \
  "grep -qF 'pairwise INDEPENDENT' '$TMP/espalier/skills/espalier-grill/SKILL.md' \
   && grep -qF 'context-pack.md' '$TMP/espalier/skills/espalier-fix/SKILL.md' \
   && grep -qF 'Push-Target' '$TMP/espalier/skills/espalier-fix/SKILL.md'"

# BSD/GNU-portable in-place sed (the suite's established fallback pattern)
sedi() { sed -i '' "$1" "$2" 2>/dev/null || sed -i "$1" "$2"; }

# The smoke install's agent files are stubs without the stock anchors — the
# migration must degrade to skip-with-record, never mangle or fail.
M21_SKIP=$( cd "$TMP" && bash "$MIGRATE21" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
M21_SKIP_RC=$?
assert "28e customised agents skip-with-record (exit 0)" \
  "[ $M21_SKIP_RC -eq 0 ] && grep -qF 'v0.21.0-coder-context-pack' '$TMP/espalier/.migrations-skipped'"
M21_SKIP2=$( cd "$TMP" && bash "$MIGRATE21" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
assert "28e2 re-run after skip-with-record is a no-op" \
  "echo \"\$M21_SKIP2\" | grep -qi 'nothing to do'"

# Simulate a stock v0.20 install: strip pure-copy markers, seed agent files
# carrying the stock anchors, then migrate for real.
( cd "$TMP" \
  && rm -f espalier/.migrations-skipped \
  && sedi '/Stage 3 Entry: Context Pack/d' espalier/skills/espalier/SKILL.md \
  && sedi '/DELTA SCOPE/d' espalier/pipeline.md \
  && sedi '/pairwise INDEPENDENT/d' espalier/skills/espalier-grill/SKILL.md \
  && sedi '/context-pack/d' espalier/skills/espalier-fix/SKILL.md )
cat > "$TMP/espalier/agents/harness-coder.md" << 'V20CODER'
## Before Writing ANY Code

1. Read `espalier/skills/espalier-coding/SKILL.md` for the implementation checklist
2. Identify which layers this task touches
V20CODER
cat > "$TMP/espalier/agents/harness-reviewer.md" << 'V20REV'
## Before Reviewing

1. Read `espalier/skills/espalier-review/SKILL.md` for the review checklist

## Re-review Rounds (you may be re-spawned on a fix)

Never assume the fix is correct because it addresses your previous finding. Review
the new code as fresh code.
V20REV
cat > "$TMP/espalier/agents/harness-security.md" << 'V20SEC'
## Before Auditing

1. Read `espalier/rules/security-standards.md` — the trust boundary, the sensitive
   field taxonomy, and the required control per risk axis.

Never assume the fix is correct because it addresses your prior finding. Audit the
new code as fresh code.
V20SEC
M21_OUT=$( cd "$TMP" && bash "$MIGRATE21" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
M21_RC=$?
assert "28f apply restores every v0.21 marker + backups" \
  "[ $M21_RC -eq 0 ] \
   && grep -qF 'Stage 3 Entry: Context Pack' '$TMP/espalier/skills/espalier/SKILL.md' \
   && grep -qF 'DELTA SCOPE' '$TMP/espalier/pipeline.md' \
   && grep -qF 'CONTEXT PACK' '$TMP/espalier/agents/harness-coder.md' \
   && grep -qF 'Delta read scope' '$TMP/espalier/agents/harness-reviewer.md' \
   && grep -qF 'Delta mode (when YOUR prior round was clean)' '$TMP/espalier/agents/harness-security.md' \
   && [ -f '$TMP/espalier/pipeline.md.pre-v0.21.bak' ] \
   && [ -f '$TMP/espalier/agents/harness-coder.md.pre-v0.21.bak' ]"
assert "28g inserts land BEFORE their anchors" \
  "awk '/CONTEXT PACK/{p=NR} /implementation checklist/{a=NR} END{exit !(p && a && p<a)}' '$TMP/espalier/agents/harness-coder.md' \
   && awk '/Delta read scope/{p=NR} /addresses your previous finding/{a=NR} END{exit !(p && a && p<a)}' '$TMP/espalier/agents/harness-reviewer.md'"
M21_RERUN=$( cd "$TMP" && bash "$MIGRATE21" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
assert "28h re-run is a no-op" "echo \"\$M21_RERUN\" | grep -qi 'nothing to do'"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# ─── Test 29: v0.21.1 comment brevity — templates + migration ─────────────
echo "Test 29: v0.21.1 comment brevity (templates + migration)"
MIGRATE211="$SCRIPT_DIR/migrate-v0.21.0-to-v0.21.1.sh"
TMP=$(mktemp -d -t smoke29.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=claude --yes --force >/dev/null 2>&1 )

assert "29a templates carry the surviving comment-brevity markers (coder bullet superseded by v0.22.1 — Test 31a)" \
  "grep -qF 'OVERLONG comment' '$SCRIPT_DIR/../skills/espalier-init/templates/agents/harness-reviewer.md' \
   && grep -qF 'Keep comments SHORT' '$SCRIPT_DIR/../skills/espalier-init/templates/rules/coding-standards.md'"

# Stub agent/rules files lack the stock anchors → skip-with-record, exit 0.
M211_SKIP=$( cd "$TMP" && bash "$MIGRATE211" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
M211_SKIP_RC=$?
assert "29b customised files skip-with-record (exit 0)" \
  "[ $M211_SKIP_RC -eq 0 ] && grep -qF 'v0.21.1-coder-comment-brevity' '$TMP/espalier/.migrations-skipped'"
M211_SKIP2=$( cd "$TMP" && bash "$MIGRATE211" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
assert "29c re-run after skip-with-record is a no-op" \
  "echo \"\$M211_SKIP2\" | grep -qi 'nothing to do'"

# Seed stock v0.21.0-shaped files (carrying the anchors), then migrate.
rm -f "$TMP/espalier/.migrations-skipped"
cat > "$TMP/espalier/agents/harness-coder.md" << 'V210CODER'
## Your Constraints

- Every new file must match the naming convention in engineering-structure.md
- Report what you did in structured format when done
V210CODER
cat > "$TMP/espalier/agents/harness-reviewer.md" << 'V210REV'
- `comments:` violates the project's discovered comment convention —
  narrating noise where the project comments sparsely, or a missing
  constraint note where the project documents constraints. Cite the
  convention.
V210REV
cat > "$TMP/espalier/rules/coding-standards.md" << 'V210STD'
## Comments & Docstrings
- Match the observed density — a comment states a constraint the code cannot
  show; never narrate what the next line does.

## Required Patterns
V210STD
M211_OUT=$( cd "$TMP" && bash "$MIGRATE211" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
M211_RC=$?
assert "29d apply lands every marker + backups" \
  "[ $M211_RC -eq 0 ] \
   && grep -qF 'Comments: SHORT' '$TMP/espalier/agents/harness-coder.md' \
   && grep -qF 'OVERLONG comment' '$TMP/espalier/agents/harness-reviewer.md' \
   && grep -qF 'Keep comments SHORT' '$TMP/espalier/rules/coding-standards.md' \
   && [ -f '$TMP/espalier/agents/harness-coder.md.pre-v0.21.1.bak' ] \
   && [ -f '$TMP/espalier/rules/coding-standards.md.pre-v0.21.1.bak' ]"
assert "29e edits land at their anchors (before report bullet / after density line / replacing tag line)" \
  "awk '/Comments: SHORT/{p=NR} /Report what you did/{a=NR} END{exit !(p && a && p<a)}' '$TMP/espalier/agents/harness-coder.md' \
   && awk '/never narrate what the next line does/{d=NR} /Keep comments SHORT/{k=NR} END{exit !(d && k && d<k)}' '$TMP/espalier/rules/coding-standards.md' \
   && ! grep -qF 'sparsely, or a missing' '$TMP/espalier/agents/harness-reviewer.md'"
M211_RERUN=$( cd "$TMP" && bash "$MIGRATE211" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
assert "29f re-run is a no-op" "echo \"\$M211_RERUN\" | grep -qi 'nothing to do'"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# ─── Test 30: v0.22.0 pipeline speed II — hook gates + migration (pure-copy markers now v0.23-folded) ──
echo "Test 30: v0.22.0 pipeline speed II (hook parallel/cache + migration; folded pure-copies)"
MIGRATE22="$SCRIPT_DIR/migrate-v0.21.1-to-v0.22.0.sh"
TMP=$(mktemp -d -t smoke30.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=claude --yes --force >/dev/null 2>&1 )

assert "30a lane skills carry the folded stage contract (v0.23 pure-copies; speculative machinery gone)" \
  "grep -qF 'Stage 5/6 (folded)' '$TMP/espalier/skills/espalier/SKILL.md' \
   && grep -qF 'Stage 5/6 (folded)' '$TMP/espalier/skills/espalier-fix/SKILL.md' \
   && ! grep -qF 'coding-report.part-test.md' '$TMP/espalier/skills/espalier/SKILL.md' \
   && ! grep -qF -- '.speculative-tests/' '$TMP/espalier/skills/espalier/SKILL.md'"
assert "30b pipeline.md carries the folded contract + delta scope + CI wait + Deploy-Target" \
  "grep -qF 'Contract Phase (folded)' '$TMP/espalier/pipeline.md' \
   && grep -qF 'delta scope' '$TMP/espalier/pipeline.md' \
   && grep -qF 'Wait protocol' '$TMP/espalier/pipeline.md' \
   && grep -qF 'Deploy-Target' '$TMP/espalier/pipeline.md'"
assert "30c Stage 6 prompts pass the delta line in both lanes" \
  "esp_all '$TMP/espalier' | grep -qF 'CHANGED SINCE LAST REVIEW' \
   && grep -qF 'CHANGED SINCE LAST REVIEW' '$TMP/espalier/skills/espalier-fix/SKILL.md'"
assert "30d agent TEMPLATES are past the speculative dispatch (v0.23 fold)" \
  "! grep -qF 'Speculative & Contract entry points' '$SCRIPT_DIR/../skills/espalier-init/templates/agents/harness-coder.md' \
   && grep -qF 'Contract entry point (post-panel dispatch mode)' '$SCRIPT_DIR/../skills/espalier-init/templates/agents/harness-coder.md' \
   && ! grep -qF 'SPECULATIVE TESTS IN FLIGHT' '$SCRIPT_DIR/../skills/espalier-init/templates/agents/harness-reviewer.md' \
   && ! grep -qF 'SPECULATIVE TESTS IN FLIGHT' '$SCRIPT_DIR/../skills/espalier-init/templates/agents/harness-security.md' \
   && grep -qF 'fixture-data leakage' '$SCRIPT_DIR/../skills/espalier-init/templates/agents/harness-security.md'"
assert "30e hook TEMPLATE carries parallel sections + audit cache; installed stats carries durations" \
  "grep -qF 'hook-parallel-gates' '$SCRIPT_DIR/../skills/espalier-init/hook-templates/pre-push-gate.sh' \
   && grep -qF 'dep-audit-cache' '$SCRIPT_DIR/../skills/espalier-init/hook-templates/pre-push-gate.sh' \
   && grep -qF 'Stage durations' '$TMP/espalier/hooks/espalier-stats.sh'"
assert "30f .gitignore gains the audit-cache entry" \
  "grep -qxF 'espalier/.dep-audit-cache' '$TMP/.gitignore'"
assert "30g default bootstrap writes NO hook-parallel key" \
  "! grep -q '^hook-parallel-gates:' '$TMP/espalier/.espalier-config'"
( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=claude --hook-parallel=yes --yes --force >/dev/null 2>&1 )
assert "30h --hook-parallel=yes writes the config key (append-if-missing)" \
  "[ \"\$(grep -c '^hook-parallel-gates:' '$TMP/espalier/.espalier-config')\" = '1' ] \
   && grep -q '^hook-parallel-gates: yes' '$TMP/espalier/.espalier-config'"

# Migration: stub per-project files lack the stock anchors → skip-with-record.
M22_SKIP=$( cd "$TMP" && bash "$MIGRATE22" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
M22_SKIP_RC=$?
assert "30i customised files skip-with-record (exit 0)" \
  "[ $M22_SKIP_RC -eq 0 ] && grep -qF 'v0.22.0-coder-speculative' '$TMP/espalier/.migrations-skipped'"
M22_SKIP2=$( cd "$TMP" && bash "$MIGRATE22" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
assert "30j re-run after skip-with-record is a no-op" \
  "echo \"\$M22_SKIP2\" | grep -qi 'nothing to do'"

# Simulate a stock v0.21.1 install: strip pure-copy markers, seed stock-shaped
# agent files + a stock-shaped hook excerpt carrying every anchor, then migrate.
( cd "$TMP" \
  && rm -f espalier/.migrations-skipped \
  && sedi '/Stage 4 → Stage 5 handoff/d' espalier/skills/espalier/SKILL.md \
  && sedi '/coding-report.part-test.md/d' espalier/skills/espalier-fix/SKILL.md \
  && sedi '/dispatched SPECULATIVELY/d' espalier/pipeline.md \
  && sedi '/Stage durations/d' espalier/hooks/espalier-stats.sh )
cat > "$TMP/espalier/agents/harness-coder.md" << 'V21CODER'
## Before Writing ANY Code
stub
## Production-Aware Coding (do this WHILE writing, not only at review)
stub
V21CODER
cat > "$TMP/espalier/agents/harness-reviewer.md" << 'V21REV'
## Before Reviewing
stub
## Review Process
stub
V21REV
cat > "$TMP/espalier/agents/harness-security.md" << 'V21SEC'
## Before Auditing
stub
## Scope Gate (self-noop on irrelevant changes)
stub
V21SEC
cat > "$TMP/espalier/hooks/pre-push-gate.sh" << 'V21GATE'
#!/bin/bash
# stock v0.21 excerpt — every anchor the v0.22 migration splices against
# Dependency audit — WARN only, per available tool for the detected stack. Wrapped
# in a timeout when available so a slow / offline advisory fetch can't hang the
# push; a nonzero exit may mean vulnerabilities OR a tool/network error (never blocks).
command -v timeout >/dev/null 2>&1 && _to="timeout 45" || _to=""
if   [ -f package.json ] && command -v npm >/dev/null 2>&1; then
  $_to npm audit --omit=dev --audit-level=high >/dev/null 2>&1 || echo "WARNING: npm audit (non-blocking)." >&2
elif [ -f go.mod ] && command -v govulncheck >/dev/null 2>&1; then
  $_to govulncheck ./... >/dev/null 2>&1 || echo "WARNING: govulncheck (non-blocking)." >&2
fi

STATE_FILE=stub
REVIEWED=$(grep "Reviewed-Diff:" "$STATE_FILE" | tail -1 | sed 's/.*Reviewed-Diff:[[:space:]]*//' | tr -d '[:space:]')
BASE_REF=$(grep "Base-Ref:" "$STATE_FILE" | tail -1 | sed 's/.*Base-Ref:[[:space:]]*//' | tr -d '[:space:]')

# The three {command} placeholders below were substituted from
# DISCOVERY.ci_checks at init.
run_build() {
  true
}
gate_build_section() { BUILD_OUTPUT=$(run_build 2>&1) || { echo "BLOCKED: Build fails" >&2; exit 2; }; }
if [ "${PIPELINE_TRACKED:-yes}" = "yes" ]; then gate_build_section; fi
run_lint() {
  true
}
gate_lint_section() { LINT_OUTPUT=$(run_lint 2>&1) || { echo "BLOCKED: Lint fails" >&2; exit 2; }; }
if [ "${PIPELINE_TRACKED:-yes}" = "yes" ]; then gate_lint_section; fi
run_tests() {
  echo "3 passed"
}
gate_tests_section() { TEST_OUTPUT=$(run_tests 2>&1) || { echo "BLOCKED: Tests fail" >&2; exit 2; }; }
if [ "${PIPELINE_TRACKED:-yes}" = "yes" ]; then gate_tests_section; fi

echo "All gates passed. Push allowed."
exit 0
V21GATE
M22_OUT=$( cd "$TMP" && bash "$MIGRATE22" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
M22_RC=$?
assert "30k apply refreshes pure-copies to the CURRENT (folded) templates + splices agents + backups" \
  "[ $M22_RC -eq 0 ] \
   && grep -qF 'Stage 5/6 (folded)' '$TMP/espalier/skills/espalier/SKILL.md' \
   && grep -qF 'Stage 5/6 (folded)' '$TMP/espalier/skills/espalier-fix/SKILL.md' \
   && grep -qF 'Contract Phase (folded)' '$TMP/espalier/pipeline.md' \
   && grep -qF 'Stage durations' '$TMP/espalier/hooks/espalier-stats.sh' \
   && grep -qF 'Speculative & Contract entry points' '$TMP/espalier/agents/harness-coder.md' \
   && grep -qF 'SPECULATIVE TESTS IN FLIGHT' '$TMP/espalier/agents/harness-reviewer.md' \
   && grep -qF 'SPECULATIVE TESTS IN FLIGHT' '$TMP/espalier/agents/harness-security.md' \
   && [ -f '$TMP/espalier/agents/harness-coder.md.pre-v0.22.bak' ] \
   && [ -f '$TMP/espalier/hooks/pre-push-gate.sh.pre-v0.22.bak' ]"
assert "30l migrated hook parses + carries both hook markers + switched guards" \
  "bash -n '$TMP/espalier/hooks/pre-push-gate.sh' \
   && grep -qF 'hook-parallel-gates' '$TMP/espalier/hooks/pre-push-gate.sh' \
   && grep -qF 'dep-audit-cache' '$TMP/espalier/hooks/pre-push-gate.sh' \
   && [ \"\$(grep -c 'HOOK_PARALLEL' '$TMP/espalier/hooks/pre-push-gate.sh')\" -ge 5 ] \
   && grep -qF 'gate_parallel_section' '$TMP/espalier/hooks/pre-push-gate.sh' \
   && grep -qF -- '(- )?Reviewed-Diff:' '$TMP/espalier/hooks/pre-push-gate.sh'"
M22_RERUN=$( cd "$TMP" && bash "$MIGRATE22" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
assert "30m re-run is a no-op" "echo \"\$M22_RERUN\" | grep -qi 'nothing to do'"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# ─── Test 31: v0.22.1 comment diet — templates + migration ────────────────
echo "Test 31: v0.22.1 comment diet (templates + migration)"
MIGRATE221="$SCRIPT_DIR/migrate-v0.22.0-to-v0.22.1.sh"
TMP=$(mktemp -d -t smoke31.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=claude --yes --force >/dev/null 2>&1 )

assert "31a templates carry the comment-diet markers" \
  "grep -qF 'the default is NO comment' '$SCRIPT_DIR/../skills/espalier-init/templates/agents/harness-coder.md' \
   && grep -qF 'Default to NO comment' '$SCRIPT_DIR/../skills/espalier-init/templates/rules/coding-standards.md' \
   && grep -qF 'EXCESS comments' '$SCRIPT_DIR/../skills/espalier-init/templates/agents/harness-reviewer.md' \
   && ! grep -qF 'SHORT, clear, and few' '$SCRIPT_DIR/../skills/espalier-init/templates/agents/harness-coder.md'"

# Stub per-project files lack the stock anchors → skip-with-record, exit 0.
M221_SKIP=$( cd "$TMP" && bash "$MIGRATE221" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
M221_SKIP_RC=$?
assert "31b customised files skip-with-record (exit 0)" \
  "[ $M221_SKIP_RC -eq 0 ] && grep -qF 'v0.22.1-coder-comment-diet' '$TMP/espalier/.migrations-skipped'"
M221_SKIP2=$( cd "$TMP" && bash "$MIGRATE221" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
assert "31c re-run after skip-with-record is a no-op" \
  "echo \"\$M221_SKIP2\" | grep -qi 'nothing to do'"

# Seed stock v0.22.0-shaped files (both reviewer wraps covered in the fixture
# harness pre-flight; here the fresh-template wrap), then migrate for real.
rm -f "$TMP/espalier/.migrations-skipped"
cat > "$TMP/espalier/agents/harness-coder.md" << 'V220CODER'
## Your Constraints
- Comments: SHORT, clear, and few. One plain line stating the non-obvious
  constraint or the why — never a paragraph, never narration of what the next
  line does, never commentary addressed to the reviewer ("fixed per review").
  If a comment needs several sentences, the explanation belongs in the
  change's docs (requirements.md / coding-report.md), not the code. Density
  and docstring shape follow `coding-standards.md` → Comments & Docstrings —
  a project convention that mandates fuller docs (e.g. JSDoc on exports)
  outranks this brevity default.
- Report what you did in structured format when done
V220CODER
cat > "$TMP/espalier/agents/harness-reviewer.md" << 'V220REV'
- `comments:` violates the project's discovered comment convention —
  narrating noise where the project comments sparsely, an OVERLONG comment
  (a paragraph where one plain line would carry the constraint — name the
  one-line replacement), or a missing constraint note where the project
  documents constraints. Cite the convention.
V220REV
cat > "$TMP/espalier/rules/coding-standards.md" << 'V220STD'
## Comments & Docstrings
- Keep comments SHORT: one plain, easy-to-read line beats a paragraph. A
  comment that needs several sentences is explanation that belongs in the
  change's docs, not the code. (A documented project convention requiring
  fuller docstrings outranks this default.)

## Required Patterns
V220STD
M221_OUT=$( cd "$TMP" && bash "$MIGRATE221" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
M221_RC=$?
assert "31d apply lands every marker + backups + old bullet replaced" \
  "[ $M221_RC -eq 0 ] \
   && grep -qF 'the default is NO comment' '$TMP/espalier/agents/harness-coder.md' \
   && ! grep -qF 'SHORT, clear, and few' '$TMP/espalier/agents/harness-coder.md' \
   && grep -qF 'Default to NO comment' '$TMP/espalier/rules/coding-standards.md' \
   && grep -qF 'EXCESS comments' '$TMP/espalier/agents/harness-reviewer.md' \
   && [ -f '$TMP/espalier/agents/harness-coder.md.pre-v0.22.1.bak' ]"
assert "31e reviewer splice preserves the continuation text" \
  "grep -qF 'constraint note where the project' '$TMP/espalier/agents/harness-reviewer.md'"
M221_RERUN=$( cd "$TMP" && bash "$MIGRATE221" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
assert "31f re-run is a no-op" "echo \"\$M221_RERUN\" | grep -qi 'nothing to do'"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# ─── Test 32: v0.23.0 round economy — the Stage 3/5 fold + migration ──────
echo "Test 32: v0.23.0 round economy (fold templates + tracks + migration)"
MIGRATE23="$SCRIPT_DIR/migrate-v0.22.1-to-v0.23.0.sh"
TPL32="$SCRIPT_DIR/../skills/espalier-init/templates"
HTPL32="$SCRIPT_DIR/../skills/espalier-init/hook-templates"
TMP=$(mktemp -d -t smoke32.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=claude --yes --force >/dev/null 2>&1 )

assert "32a lane templates carry the fold (test-mode read, SKIPPED rows, FAIL routing)" \
  "esp_all '$TPL32' | grep -qF 'test-mode' \
   && esp_all '$TPL32' | grep -qF '| 5 | SKIPPED | {ts} | folded: no contract |' \
   && esp_all '$TPL32' | grep -qF '| 6 | SKIPPED | {ts} | folded: reviewed at Stage 4 |' \
   && esp_all '$TPL32' | grep -qF 'route' \
   && esp_all '$TPL32' | grep -qF 'FULL Stage 4 panel round' \
   && grep -qF 'REGRESSION_VERIFIED_SCOPE' '$TPL32/skills/espalier-fix.md' \
   && grep -qF 'non-test files only' '$TPL32/skills/espalier-fix.md'"
assert "32b legacy-key mapping rows present (absent→folded; off→serial; test-mode wins)" \
  "esp_all '$TPL32' | grep -qF \"speculative-tests\" \
   && esp_all '$TPL32' | grep -qF 'TEST_MODE=serial || TEST_MODE=folded' \
   && esp_all '$TPL32' | grep -qF \"grep '^test-mode:'\" \
   && esp_all '$TPL32' | grep -qF 'using folded'"
assert "32c pipeline + agents + rules + testing/coding re-pointed" \
  "grep -qF 'Contract Phase (folded)' '$TPL32/pipeline.md' \
   && grep -qF 'folded — tests are a Stage 3 duty' '$TPL32/pipeline.md' \
   && grep -qF -- '- Test files:' '$TPL32/agents/harness-coder.md' \
   && grep -qF '## Test Review (folded Stage 4 / serial Stage 6)' '$TPL32/agents/harness-reviewer.md' \
   && grep -qF 'a coding-stage duty' '$TPL32/rules/production-standards.md' \
   && grep -qF 'contract delta' '$TPL32/rules/security-standards.md' \
   && grep -qF 'folded test-writing duty' '$TPL32/skills/espalier-coding.md' \
   && grep -qF 'contract delta review' '$TPL32/skills/espalier-testing.md' \
   && grep -qF 'Write It Readable' '$TPL32/agents/harness-coder.md' \
   && grep -qF 'Readable by Default' '$TPL32/rules/coding-standards.md' \
   && grep -qF 'Write it readable as you go' '$TPL32/skills/espalier-coding.md' \
   && grep -qF -- '- \`structure:\`' '$TPL32/agents/harness-reviewer.md' \
   && grep -qF 'one-line declaration comment' '$TPL32/agents/harness-reviewer.md'"
assert "32d digest + crispness + tier + nudge + maprun boundary markers" \
  "esp_all '$TPL32' | grep -qF 'Known failure patterns (from sibling slices)' \
   && grep -qF 'findings/' '$TPL32/skills/espalier-map.md' \
   && grep -qF 'mode=score' '$TPL32/skills/espalier-map.md' \
   && grep -qF 'LAST, only when every slice' '$TPL32/skills/espalier-map.md' \
   && grep -qF 'mode=score' '$TPL32/skills/espalier-grill.md' \
   && grep -qF 'GRILLED (light)' '$TPL32/skills/espalier-grill.md' \
   && grep -qF 'GRILLED (light)' '$TPL32/skills/espalier-requirements.md' \
   && grep -qF 'untiered' '$HTPL32/espalier-stats.sh' \
   && grep -qF 'hook-parallel-gates not set' '$HTPL32/espalier-stats.sh' \
   && grep -qF 'Config Advisories' '$TPL32/skills/espalier-doctor.md' \
   && grep -qF 'SKIPPED | folded' '$HTPL32/maprun-dispatch.sh' \
   && grep -qF 'findings/' '$HTPL32/maprun-dispatch.sh'"
assert "32e installed lane skills + stats carry the fold after bootstrap" \
  "grep -qF 'test-mode' '$TMP/espalier/skills/espalier/SKILL.md' \
   && grep -qF 'Known failure patterns' '$TMP/espalier/skills/espalier/SKILL.md' \
   && grep -qF 'untiered' '$TMP/espalier/hooks/espalier-stats.sh'"

# Migration triplet, Test 30/31 shape: the smoke install's SUBSTITUTED
# per-project files are simulate_llm_writes stubs (no stock anchors), so the
# first run skip-with-records the anchored edits while pure copies refresh.
M23_SKIP=$( cd "$TMP" && bash "$MIGRATE23" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
M23_SKIP_RC=$?
assert "32f stub per-project files skip-with-record (exit 0) + pure copies stay refreshed" \
  "[ $M23_SKIP_RC -eq 0 ] \
   && grep -qF 'v0.23.0-coder-fold' '$TMP/espalier/.migrations-skipped' \
   && grep -qF 'untiered' '$TMP/espalier/hooks/espalier-stats.sh'"
M23_SKIP2=$( cd "$TMP" && bash "$MIGRATE23" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
assert "32g re-run after skip-with-record is a no-op" \
  "echo \"\$M23_SKIP2\" | grep -qi 'nothing to do'"

# Seed stock v0.22.1-shaped per-project files carrying every anchor, then
# migrate for real.
rm -f "$TMP/espalier/.migrations-skipped"
cat > "$TMP/espalier/agents/harness-coder.md" << 'V221CODER'
## Output Format (when task complete)
- Files created: {list}
- Files modified: {list}
- Layers touched: {list}
### Test-mode self-report (fix lane Stage 5 only)
When running in test-writing mode under `/espalier-fix` Stage 5 AND a meaningful
test needs more scope, say so.
### Writing Abuse Tests (Stage 5)
When you run in testing mode (Stage 5), read the contract. A contracted field
with no such test is a Stage 6 blocker.
### Speculative & Contract entry points (Stage 5 dispatch modes)
- SPECULATIVE DISPATCH: write to the part file.
- CONTRACT PHASE: the panel has passed. Append your test report
  to coding-report.md normally.
### Writing Failure-Mode Tests (Stage 5)
In testing mode, for each NEW external-call path this change introduced, write
at least one failure-mode test. Missing
failure-mode coverage on a new external call is a P1 at Stage 6.
V221CODER
cat > "$TMP/espalier/agents/harness-reviewer.md" << 'V221REV'
If your prompt carries a `SPECULATIVE TESTS IN FLIGHT:` line, a test-writing
agent is running concurrently with you: exclude its files. This narrows
nothing and your license is
unchanged.

## Review Process
6. Run the minimalism review.
7. Test-review rounds only (Stage 6): run the **Security Abuse-Test Coverage**
   check — a gap is a P0 back to Stage 5.
8. Produce findings in the required format

## Security Abuse-Test Coverage (Stage 6 — test review)
When reviewing tests, verify EVERY listed field has a passing negative test.
This is enforced
coverage, not a suggestion.

## Readability Review (advisory — P2/P3 only, one exception)
- `magic:` an unexplained literal on a decision path. Replacement: the named
  constant, per the project's constants convention.
V221REV
cat > "$TMP/espalier/agents/harness-security.md" << 'V221SEC'
If your prompt carries a `SPECULATIVE TESTS IN FLIGHT:` line, a test-writing
agent is running concurrently with you: exclude its files. Your audit
surface (the changed code's handlers, consumers, and sinks) is unchanged.

### Abuse-Test Contract (Stage 5 must satisfy, Stage 6 enforces)

Emit one block per sensitive field in scope. Stage 5 (`harness-coder` in testing
mode) writes a test for each; Stage 6 (`harness-reviewer`) blocks if any is missing.
V221SEC
cat > "$TMP/espalier/rules/production-standards.md" << 'V221PROD'
## Failure-Mode Tests (Stage 5 duty)

For each NEW external-call path the change introduces, Stage 5 writes at least
one failure-mode test. Missing failure-mode coverage on a new
external call is a **P1** at Stage 6.

## Project-Specific Production Conventions
V221PROD
cat > "$TMP/espalier/rules/security-standards.md" << 'V221SSTD'
## Abuse Tests
The `harness-security` audit emits the exact list of fields requiring such a test;
Stage 5 writes them and Stage 6 blocks if any is missing.
V221SSTD
cat > "$TMP/espalier/skills/espalier-coding/SKILL.md" << 'V221CSKL'
---
description: >-
  Used by harness-coder at
  Stage 3 (implementation), Stage 5 (testing mode), and on fix rounds.
---
## How This Skill Applies by Stage
- **Stage 3 — implementation.** The whole skill applies: everything.
- **Stage 5 — testing mode.** Layer specs still govern tests.
- **Fix rounds — Stage 4/6 re-spawns.** Scope is the findings, nothing else:
  re-read only what the fix touches.
V221CSKL
cat > "$TMP/espalier/skills/espalier-testing/SKILL.md" << 'V221TSKL'
## Security Abuse Tests
A happy-path test does NOT satisfy the contract. See
`espalier/skills/espalier-security/SKILL.md` for the recipe. Enforced at Stage 6 —
a contracted field with no abuse test is a P0.
## Failure-Mode Tests
Use the project's mock/fixture conventions above to simulate the failure.
Enforced at Stage 6 — a new external call with no failure-mode test is a P1.
V221TSKL
cat > "$TMP/espalier/hooks/pre-push-gate.sh" << 'V221GATE'
#!/bin/bash
STATE_FILE=stub
CURRENT_STAGE=$(grep "Current Stage:" "$STATE_FILE" 2>/dev/null | head -1 | grep -oE '[0-9]+' | head -1)
if [ "$CURRENT_STAGE" -lt 7 ]; then
  {
      echo "BLOCKED: Pipeline is at Stage $CURRENT_STAGE (need ≥ 7 for push)"
      echo "Complete code review and tests before pushing."
  } >&2
  exit 2
fi
# (Stage 4 code / Stage 6 test) actually saw. Reviewed-Diff is a content fingerprint
run_tests() { echo "3 passed"; }
gate_tests_section() {
  TEST_OUTPUT=$(run_tests 2>&1)
  TEST_COUNT=$(echo "$TEST_OUTPUT" | grep -oE '[0-9]+ (passed|passing|tests|examples|specs)' | grep -oE '[0-9]+' | head -1)
  :
}
gate_parallel_section() {
  TEST_OUTPUT=$(run_tests 2>&1)
  TEST_COUNT=$(echo "$TEST_OUTPUT" | grep -oE '[0-9]+ (passed|passing|tests|examples|specs)' | grep -oE '[0-9]+' | head -1)
  :
}
echo "All gates passed. Push allowed."
exit 0
V221GATE
cat > "$TMP/espalier/rules/coding-standards.md" << 'V221CSTD'
## Comments & Docstrings
- Density: sparse.

## Required Patterns
- Service returns the project's Result type.
V221CSTD
M23_OUT=$( cd "$TMP" && bash "$MIGRATE23" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
M23_RC=$?
assert "32h apply lands every v0.23 marker + backups" \
  "[ $M23_RC -eq 0 ] \
   && grep -qF 'Contract entry point (post-panel dispatch mode)' '$TMP/espalier/agents/harness-coder.md' \
   && ! grep -qF 'Speculative & Contract entry points' '$TMP/espalier/agents/harness-coder.md' \
   && grep -qF -- '- Test files:' '$TMP/espalier/agents/harness-coder.md' \
   && grep -qF '## Test Review (folded Stage 4 / serial Stage 6)' '$TMP/espalier/agents/harness-reviewer.md' \
   && ! grep -qF 'SPECULATIVE TESTS IN FLIGHT' '$TMP/espalier/agents/harness-reviewer.md' \
   && grep -qF 'fixture-data leakage' '$TMP/espalier/agents/harness-security.md' \
   && grep -qF 'a coding-stage duty' '$TMP/espalier/rules/production-standards.md' \
   && grep -qF 'contract delta' '$TMP/espalier/rules/security-standards.md' \
   && grep -qF 'folded test-writing duty' '$TMP/espalier/skills/espalier-coding/SKILL.md' \
   && grep -qF 'contract delta review' '$TMP/espalier/skills/espalier-testing/SKILL.md' \
   && grep -qF 'Write It Readable' '$TMP/espalier/agents/harness-coder.md' \
   && grep -qF 'Readable by Default' '$TMP/espalier/rules/coding-standards.md' \
   && grep -qF -- '- \`structure:\`' '$TMP/espalier/agents/harness-reviewer.md' \
   && grep -qF 'one-line declaration comment' '$TMP/espalier/agents/harness-reviewer.md' \
   && grep -qF 'untiered' '$TMP/espalier/hooks/espalier-stats.sh' \
   && [ -f '$TMP/espalier/agents/harness-coder.md.pre-v0.23.bak' ] \
   && [ -f '$TMP/espalier/hooks/pre-push-gate.sh.pre-v0.23.bak' ]"
assert "32i migrated gate parses + anchored stage read + last-match count (both copies)" \
  "bash -n '$TMP/espalier/hooks/pre-push-gate.sh' \
   && grep -qF -- '(- )?Current Stage:' '$TMP/espalier/hooks/pre-push-gate.sh' \
   && [ \"\$(grep -c 'tail -1)' '$TMP/espalier/hooks/pre-push-gate.sh')\" -ge 2 ] \
   && ! grep -qF 'Complete code review and tests before pushing.' '$TMP/espalier/hooks/pre-push-gate.sh'"
M23_RERUN=$( cd "$TMP" && bash "$MIGRATE23" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
assert "32j re-run is a no-op" "echo \"\$M23_RERUN\" | grep -qi 'nothing to do'"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# ─── Test 33: v0.23.1 class sweep — templates + migration ─────────────────
echo "Test 33: v0.23.1 class sweep (fix rounds fix the class + migration)"
MIGRATE231="$SCRIPT_DIR/migrate-v0.23.0-to-v0.23.1.sh"
TPL33="$SCRIPT_DIR/../skills/espalier-init/templates"
TMP=$(mktemp -d -t smoke33.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=claude --yes --force >/dev/null 2>&1 )

assert "33a templates carry the class-sweep text (coder section, both panel checks, FIX ROUND header in all 3 lane files)" \
  "grep -qF '## Fix Rounds: Fix the Class, Not the Instance' '$TPL33/agents/harness-coder.md' \
   && grep -qF '### Class Sweep' '$TPL33/agents/modes/fix-round.md' \
   && grep -qF -- '- Out-of-scope siblings:' '$TPL33/agents/modes/fix-round.md' \
   && grep -qF '**Class-sweep verification.**' '$TPL33/agents/modes/re-review.md' \
   && grep -qF '[class-sweep]' '$TPL33/agents/modes/re-review.md' \
   && grep -qF '**Class-sweep verification (your own findings).**' '$TPL33/agents/modes/re-review.md' \
   && grep -qF 'FIX ROUND {n}:' '$TPL33/pipeline.md' \
   && esp_all '$TPL33' | grep -qF 'FIX ROUND {n}:' \
   && grep -qF 'FIX ROUND {n}:' '$TPL33/skills/espalier-fix.md'"
assert "33b sweep is scope-bounded (touched layers; ladder + task-scope rule still bind) — no repo-wide licence" \
  "grep -qF 'the layers this change touches plus the generated surfaces they feed' '$TPL33/agents/modes/fix-round.md' \
   && grep -qF 'Never widen a feature change into a repo-wide refactor' '$TPL33/agents/modes/fix-round.md' \
   && grep -qF 'does not mean same fix' '$TPL33/agents/modes/fix-round.md'"
assert "33c installed pure copies carry the FIX ROUND header after bootstrap" \
  "grep -qF 'FIX ROUND {n}:' '$TMP/espalier/pipeline.md' \
   && grep -qF 'FIX ROUND {n}:' '$TMP/espalier/skills/espalier/SKILL.md' \
   && grep -qF 'FIX ROUND {n}:' '$TMP/espalier/skills/espalier-fix/SKILL.md'"

# Stub agent files (simulate_llm_writes) have no stock anchors: first run
# skip-with-records all three agent edits, exit 0, pure copies stay fresh.
# The v0.25 mode files are removed first: a real chain reaches #33 before #35
# copies espalier/agents/modes/, and with them present #33 rightly treats the
# class-sweep text as already delivered (handled, nothing to insert).
rm -rf "$TMP/espalier/agents/modes"
M231_SKIP=$( cd "$TMP" && bash "$MIGRATE231" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
M231_SKIP_RC=$?
assert "33d stub agent files skip-with-record (exit 0)" \
  "[ $M231_SKIP_RC -eq 0 ] \
   && grep -qF 'v0.23.1-coder-class-sweep' '$TMP/espalier/.migrations-skipped' \
   && grep -qF 'v0.23.1-reviewer-class-sweep' '$TMP/espalier/.migrations-skipped' \
   && grep -qF 'v0.23.1-security-class-sweep' '$TMP/espalier/.migrations-skipped'"
M231_SKIP2=$( cd "$TMP" && bash "$MIGRATE231" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
assert "33e re-run after skip-with-record is a no-op" \
  "echo \"\$M231_SKIP2\" | grep -qi 'nothing to do'"

# Seed stock v0.23.0-shaped agent files carrying the anchors, drop the FIX
# ROUND header from one pure copy, then migrate for real.
rm -f "$TMP/espalier/.migrations-skipped"
cat > "$TMP/espalier/agents/harness-coder.md" << 'V230CODER'
## You Must NOT

- Review your own code (that's the reviewer's job)
- Add features not in the requirements

## Editing Discipline

Modify files with the `Edit` tool (exact-string replacement); create new files
with `Write`.
V230CODER
cat > "$TMP/espalier/agents/harness-reviewer.md" << 'V230REV'
## Re-review Rounds (you may be re-spawned on a fix)

1. You will be handed the "changed since last review" set.
3. Your verdict still covers the WHOLE diff, not only the delta. Return PASS only
   when the code AS IT STANDS NOW is clean. If the fix introduced a new P0, report
   it — you will be re-spawned again after the next fix.

**Delta read scope (a floor, not a ceiling).** On a re-review round your
REQUIRED reads are the fix files.
V230REV
cat > "$TMP/espalier/agents/harness-security.md" << 'V230SEC'
## Re-review Rounds (you may be re-spawned on a fix)

1. You will get the "changed since last review" set — scrutinize it hardest.
3. Your verdict covers the WHOLE change, not just the delta. PASS only when the
   code AS IT STANDS NOW trusts no sensitive client value.

**Delta mode (when YOUR prior round was clean).** If your last sentinel on
this change was PASS.
V230SEC
grep -vF 'FIX ROUND {n}:' "$TMP/espalier/pipeline.md" > "$TMP/pipe.stripped" && mv "$TMP/pipe.stripped" "$TMP/espalier/pipeline.md"
M231_OUT=$( cd "$TMP" && bash "$MIGRATE231" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
M231_RC=$?
assert "33f apply lands every v0.23.1 marker + backups; stripped pure copy refreshed" \
  "[ $M231_RC -eq 0 ] \
   && grep -qF '## Fix Rounds: Fix the Class, Not the Instance' '$TMP/espalier/agents/harness-coder.md' \
   && grep -qF '**Class-sweep verification.**' '$TMP/espalier/agents/harness-reviewer.md' \
   && grep -qF '**Class-sweep verification (your own findings).**' '$TMP/espalier/agents/harness-security.md' \
   && grep -qF 'FIX ROUND {n}:' '$TMP/espalier/pipeline.md' \
   && [ -f '$TMP/espalier/agents/harness-coder.md.pre-v0.23.1.bak' ] \
   && [ -f '$TMP/espalier/agents/harness-reviewer.md.pre-v0.23.1.bak' ] \
   && [ -f '$TMP/espalier/agents/harness-security.md.pre-v0.23.1.bak' ] \
   && [ -f '$TMP/espalier/pipeline.md.pre-v0.23.1.bak' ] \
   && ! grep -qF 'v0.23.1-' '$TMP/espalier/.migrations-skipped' 2>/dev/null"
# Placement: coder section sits between You Must NOT and Editing Discipline;
# reviewer/security step 4 follows step 3's closing line directly.
FR_LN=$(grep -n '^## Fix Rounds' "$TMP/espalier/agents/harness-coder.md" | cut -d: -f1)
ED_LN=$(grep -n '^## Editing Discipline' "$TMP/espalier/agents/harness-coder.md" | cut -d: -f1)
YM_LN=$(grep -n '^## You Must NOT' "$TMP/espalier/agents/harness-coder.md" | cut -d: -f1)
assert "33g placement: You Must NOT < Fix Rounds < Editing Discipline; panel step 4 directly after step 3" \
  "[ \"$YM_LN\" -lt \"$FR_LN\" ] && [ \"$FR_LN\" -lt \"$ED_LN\" ] \
   && grep -A1 're-spawned again after the next fix.' '$TMP/espalier/agents/harness-reviewer.md' | grep -qF '4. **Class-sweep verification.**' \
   && grep -A1 'trusts no sensitive client value.' '$TMP/espalier/agents/harness-security.md' | grep -qF '4. **Class-sweep verification (your own findings).**'"
# Identity: the migrated sections are byte-equal to the template sections
# (the script extracts them from the templates rather than embedding a copy).
ext33() { awk -v s="$2" -v e="$3" '!i&&index($0,s){i=1} i{print} i&&index($0,e){exit}' "$1"; }
assert "33h migrated sections are byte-identical to the template sections" \
  "diff <(ext33 '$TMP/espalier/agents/harness-coder.md' '## Fix Rounds' 'the round repeats.') <(ext33 '$TPL33/agents/modes/fix-round.md' '## Fix Rounds' 'the round repeats.') >/dev/null \
   && diff <(ext33 '$TMP/espalier/agents/harness-reviewer.md' 'Class-sweep verification.' 'filed early.') <(ext33 '$TPL33/agents/modes/re-review.md' 'Class-sweep verification.' 'filed early.') >/dev/null \
   && diff <(ext33 '$TMP/espalier/agents/harness-security.md' 'Class-sweep verification (your' 'is still open.') <(ext33 '$TPL33/agents/modes/re-review.md' 'Class-sweep verification (your' 'is still open.') >/dev/null"
M231_RERUN=$( cd "$TMP" && bash "$MIGRATE231" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
assert "33i re-run is a no-op" "echo \"\$M231_RERUN\" | grep -qi 'nothing to do'"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# ─── Test 34: v0.24.0 simplify lane — wiring + templates + migration ──────
echo "Test 34: v0.24.0 simplify lane (wiring + templates + migration)"
MIGRATE240="$SCRIPT_DIR/migrate-v0.23.1-to-v0.24.0.sh"
TPL34="$SCRIPT_DIR/../skills/espalier-init/templates"

# 34a-f: fresh full install (all platforms) carries the lane end to end.
TMP=$(mktemp -d -t smoke34.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
M34_OUT=$( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=all --yes --force 2>&1 )
assert "34a simplify skill copied + name parity"    "grep -q '^name: espalier-simplify' '$TMP/espalier/skills/espalier-simplify/SKILL.md'"
assert "34b simplify skill linked (all three)"     "[ -L '$TMP/.claude/skills/espalier-simplify' ] && [ -L '$TMP/.agents/skills/espalier-simplify' ] && [ -L '$TMP/.github/skills/espalier-simplify' ]"
assert "34c check 63 passes; total $N_ALL"        "echo \"\$M34_OUT\" | grep -qF '[63/$N_ALL] OK' && echo \"\$M34_OUT\" | grep -q 'Validation: $N_ALL/$N_ALL passed'"
assert "34d instruction files carry the lane line (claude / codex / copilot)" \
  "grep -qF '/espalier-simplify' '$TMP/CLAUDE.md' && grep -qF '\$espalier-simplify' '$TMP/AGENTS.md' && grep -qF '/espalier-simplify' '$TMP/.github/copilot-instructions.md'"
assert "34e templates carry the lane markers (coder section, reviewer section, agent.md row, pipeline lanes note, espalier SKILL refactor/ adoption + Completion doc flags)" \
  "grep -qF '## Simplification Changes: Retire the Whole Obligation' '$TPL34/agents/harness-coder.md' \
   && grep -qF '### Retired Surface' '$TPL34/agents/modes/simplification.md' \
   && grep -qF -- '- Missed consumer:' '$TPL34/agents/modes/simplification.md' \
   && grep -qF '## Simplification Review' '$TPL34/agents/harness-reviewer.md' \
   && grep -qF '[simplify-consumer]' '$TPL34/agents/modes/simplification.md' \
   && grep -qF '[simplify-protected]' '$TPL34/agents/modes/simplification.md' \
   && grep -qF 'Via /espalier-simplify |' '$TPL34/agent.md' \
   && grep -qF '/espalier-simplify' '$TPL34/pipeline.md' \
   && esp_all '$TPL34' | grep -qF 'simplify_from' \
   && esp_all '$TPL34' | grep -qF 'espalier/changes/refactor/*/pipeline-state.md' \
   && esp_all '$TPL34' | grep -qF 'simplify: <name> retired in refactor/{slug}' \
   && [ \"\$(esp_all '$TPL34' | grep -cF 'SIMPLIFICATION CHANGE:')\" -eq 2 ] \
   && esp_all '$TPL34' | grep -qF 'simplify: missed consumer' \
   && grep -qF 'simplify_from' '$TPL34/skills/espalier-map.md' \
   && grep -qF 'simplify-survey' '$TPL34/skills/espalier-ask.md' \
   && grep -qF 'simplify-lane echo' '$TPL34/../hook-templates/espalier-stats.sh'"
assert "34f simplify skill contract: never spawns the coder, files simplify_from skeletons, flags docs (mark_stale), routes to prune + doctor --since" \
  "grep -qF 'never spawns' '$TPL34/skills/espalier-simplify.md' \
   && grep -qF 'simplify_from: wiki/simplify-survey.md#{n}' '$TPL34/skills/espalier-simplify.md' \
   && grep -qF 'mark_stale' '$TPL34/skills/espalier-simplify.md' \
   && grep -qF '/espalier-prune --all-stale' '$TPL34/skills/espalier-simplify.md' \
   && grep -qF '/espalier-doctor --since' '$TPL34/skills/espalier-simplify.md' \
   && grep -qF 'interactivity_mode' '$TPL34/skills/espalier-simplify.md' \
   && grep -qF 'Implementation-shape guardrail' '$TPL34/skills/espalier-simplify.md' \
   && grep -qF 'One candidate per ownership boundary' '$TPL34/skills/espalier-simplify.md'"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# 34g-n: migration v0.23.1 → v0.24.0 fixture — strip the v0.24 bits from a
# fresh claude-only install, migrate, verify, re-run is a no-op.
TMP=$(mktemp -d -t smoke34m.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=claude --yes --force >/dev/null 2>&1 )
( cd "$TMP" \
  && rm -rf espalier/skills/espalier-simplify .claude/skills/espalier-simplify \
  && grep -v 'espalier-simplify' CLAUDE.md > c.tmp && mv c.tmp CLAUDE.md \
  && grep -v 'simplify' espalier/pipeline.md > p.tmp && mv p.tmp espalier/pipeline.md \
  && grep -v 'simplify' espalier/skills/espalier/SKILL.md > e.tmp && mv e.tmp espalier/skills/espalier/SKILL.md \
  && grep -v 'simplify' espalier/skills/espalier-map/SKILL.md > m.tmp && mv m.tmp espalier/skills/espalier-map/SKILL.md \
  && grep -v 'simplify' espalier/skills/espalier-ask/SKILL.md > a.tmp && mv a.tmp espalier/skills/espalier-ask/SKILL.md \
  && grep -v 'simplify' espalier/hooks/espalier-stats.sh > s.tmp && mv s.tmp espalier/hooks/espalier-stats.sh )
M240_DRY=$( cd "$TMP" && bash "$MIGRATE240" --dry-run --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
assert "34g dry-run lists the missing lane skill and creates nothing" \
  "echo \"\$M240_DRY\" | grep -q 'espalier-simplify lane skill' && [ ! -d '$TMP/espalier/skills/espalier-simplify' ] && ! grep -qF 'simplify' '$TMP/espalier/pipeline.md'"
# Stub agent files (simulate_llm_writes) and the stub agent.md carry no stock
# anchors: the anchored edits skip-with-record, everything else lands, exit 0.
M240_SKIP=$( cd "$TMP" && bash "$MIGRATE240" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
M240_SKIP_RC=$?
assert "34h apply on stub files: skill + link + pure copies + CLAUDE.md line land; agent edits skip-with-record; exit 0" \
  "[ $M240_SKIP_RC -eq 0 ] \
   && grep -q '^name: espalier-simplify' '$TMP/espalier/skills/espalier-simplify/SKILL.md' \
   && [ -L '$TMP/.claude/skills/espalier-simplify' ] && [ -e '$TMP/.claude/skills/espalier-simplify' ] \
   && grep -qF '/espalier-simplify' '$TMP/espalier/pipeline.md' \
   && grep -qF 'simplify_from' '$TMP/espalier/skills/espalier/SKILL.md' \
   && [ -f '$TMP/espalier/pipeline.md.pre-v0.24.bak' ] \
   && grep -qF 'simplify_from' '$TMP/espalier/skills/espalier-map/SKILL.md' && [ -f '$TMP/espalier/skills/espalier-map/SKILL.md.pre-v0.24.bak' ] \
   && grep -qF 'simplify-survey' '$TMP/espalier/skills/espalier-ask/SKILL.md' && [ -f '$TMP/espalier/skills/espalier-ask/SKILL.md.pre-v0.24.bak' ] \
   && grep -qF 'simplify-lane echo' '$TMP/espalier/hooks/espalier-stats.sh' && [ -x '$TMP/espalier/hooks/espalier-stats.sh' ] && [ -f '$TMP/espalier/hooks/espalier-stats.sh.pre-v0.24.bak' ] \
   && grep -qF '/espalier-simplify' '$TMP/CLAUDE.md' \
   && grep -A2 'For a repo-wide security audit' '$TMP/CLAUDE.md' | grep -qF 'espalier-simplify' \
   && [ ! -f '$TMP/CLAUDE.md.pre-v0.24.bak' ] \
   && grep -qF 'v0.24.0-coder-simplify' '$TMP/espalier/.migrations-skipped' \
   && grep -qF 'v0.24.0-reviewer-simplify' '$TMP/espalier/.migrations-skipped' \
   && grep -qF 'v0.24.0-agent-index-row' '$TMP/espalier/.migrations-skipped'"
M240_SKIP2=$( cd "$TMP" && bash "$MIGRATE240" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
assert "34i re-run after skip-with-record is a no-op" "echo \"\$M240_SKIP2\" | grep -qi 'nothing to do'"

# Seed stock v0.23.1-shaped files carrying the anchors, then migrate for real.
rm -f "$TMP/espalier/.migrations-skipped"
cat > "$TMP/espalier/agents/harness-coder.md" << 'V231CODER'
## Fix Rounds: Fix the Class, Not the Instance

A fix round whose report carries no `### Class Sweep` block for a P0/P1 is
an instance-only fix; the reviewer files it as a P1 and the round repeats.

## Editing Discipline

Modify files with the `Edit` tool (exact-string replacement); create new files
with `Write`.
## Handoff: Finish Bounded, Hand Off Clean
## Commit Discipline: Small, Atomic, Named
- Spec applied: smoke
- HANDOFF: true
**Abuse test, now.** smoke
## Verify in One Call
### Deviations
- BLOCKED-ON-REQUIREMENT: smoke
ceiling: smoke (platform-native.md)
V231CODER
cat > "$TMP/espalier/agents/harness-reviewer.md" << 'V231REV'
## Production-Readiness Review (enforce espalier/rules/production-standards.md)

Better log context, tighter bounds, and style-level improvements are P2/P3.

## Minimalism Review (advisory — P2/P3 only, one exception)

After the checks above, scan the diff for over-building.
[spec-unread]
[deviation]
[ceiling] shrink:
V231REV
cat > "$TMP/espalier/agent.md" << 'V231AGENT'
# Project Owner Agent

| Component | Path | Purpose | Load When |
|-----------|------|---------|-----------|
| Ask      | espalier/skills/espalier-ask/ | Read-only Q&A over espalier/ docs | Via /espalier-ask |
| Audit    | espalier/skills/espalier-audit/ | Repo-wide security audit → wiki/security-audit.md | Via /espalier-audit |
| Doctor   | espalier/skills/espalier-doctor/ | Periodic drift scan of espalier/ artifacts vs the code | Via /espalier-doctor |
V231AGENT
M240_OUT=$( cd "$TMP" && bash "$MIGRATE240" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
M240_RC=$?
assert "34j apply lands every anchored edit + backups; no skip records" \
  "[ $M240_RC -eq 0 ] \
   && grep -qF '## Simplification Changes: Retire the Whole Obligation' '$TMP/espalier/agents/harness-coder.md' \
   && grep -qF '## Simplification Review' '$TMP/espalier/agents/harness-reviewer.md' \
   && grep -qF 'Via /espalier-simplify |' '$TMP/espalier/agent.md' \
   && [ -f '$TMP/espalier/agents/harness-coder.md.pre-v0.24.bak' ] \
   && [ -f '$TMP/espalier/agents/harness-reviewer.md.pre-v0.24.bak' ] \
   && [ -f '$TMP/espalier/agent.md.pre-v0.24.bak' ] \
   && ! grep -qF 'v0.24.0-' '$TMP/espalier/.migrations-skipped' 2>/dev/null"
# Placement: Fix Rounds < Simplification Changes < Editing Discipline;
# Simplification Review directly precedes Minimalism Review; the Simplify row
# follows the Audit row.
FR_LN=$(grep -n '^## Fix Rounds' "$TMP/espalier/agents/harness-coder.md" | cut -d: -f1)
SC_LN=$(grep -n '^## Simplification Changes' "$TMP/espalier/agents/harness-coder.md" | cut -d: -f1)
ED_LN=$(grep -n '^## Editing Discipline' "$TMP/espalier/agents/harness-coder.md" | cut -d: -f1)
SR_LN=$(grep -n '^## Simplification Review' "$TMP/espalier/agents/harness-reviewer.md" | cut -d: -f1)
MR_LN=$(grep -n '^## Minimalism Review' "$TMP/espalier/agents/harness-reviewer.md" | cut -d: -f1)
assert "34k placement: coder section between Fix Rounds and Editing Discipline; reviewer section before Minimalism; Simplify row after Audit row" \
  "[ \"$FR_LN\" -lt \"$SC_LN\" ] && [ \"$SC_LN\" -lt \"$ED_LN\" ] && [ \"$SR_LN\" -lt \"$MR_LN\" ] \
   && grep -A1 'Via /espalier-audit |' '$TMP/espalier/agent.md' | grep -qF 'Via /espalier-simplify |'"
# Identity: the migrated sections are byte-equal to the template sections
# (the script extracts them from the templates rather than embedding a copy).
ext34() { awk -v s="$2" -v e="$3" '!i&&index($0,s){i=1} i{print} i&&index($0,e){exit}' "$1"; }
assert "34l migrated sections are byte-identical to the template sections" \
  "diff <(ext34 '$TMP/espalier/agents/harness-coder.md' '## Simplification Changes' 'returns to the survey page.') <(ext34 '$TPL34/agents/modes/simplification.md' '## Simplification Changes' 'returns to the survey page.') >/dev/null \
   && diff <(ext34 '$TMP/espalier/agents/harness-reviewer.md' '## Simplification Review' 'is ever residue.') <(ext34 '$TPL34/agents/modes/simplification.md' '## Simplification Review' 'is ever residue.') >/dev/null \
   && diff <(grep -F 'Via /espalier-simplify |' '$TMP/espalier/agent.md') <(grep -F 'Via /espalier-simplify |' '$TPL34/agent.md') >/dev/null"
M240_RERUN=$( cd "$TMP" && bash "$MIGRATE240" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
assert "34m re-run is a no-op" "echo \"\$M240_RERUN\" | grep -qi 'nothing to do'"
assert "34n validate-only passes on the migrated install (check 63 live, claude-only total $N_CLAUDE)" \
  "( cd '$TMP' && bash '$BOOTSTRAP' --validate-only --plugin-dir='$PLUGIN_DIR' 2>&1 | grep -q 'Validation: $N_CLAUDE/$N_CLAUDE passed' )"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# ─── Test 35: v0.25.0 quality-first context — templates + install + migration ──
echo "Test 35: v0.25.0 quality-first context (templates + install + migration)"
MIGRATE250="$SCRIPT_DIR/migrate-v0.24.0-to-v0.25.0.sh"
TPL35="$SCRIPT_DIR/../skills/espalier-init/templates"
HTPL35="$SCRIPT_DIR/../skills/espalier-init/hook-templates"

# 35a-e: templates carry the markers (no hard budget anywhere: the sizing
# paragraph replaces the ≤ 5 files rule; the grill / map read budgets are gone).
assert "35a coder template: Handoff protocol + sentinel + PARALLEL DISPATCH clause + Spec applied + Prior reports + Docs clause + reword lines + contract file" \
  "grep -qF '## Handoff: Finish Bounded, Hand Off Clean' '$TPL35/agents/harness-coder.md' \
   && grep -qF -- '- HANDOFF: true' '$TPL35/agents/harness-coder.md' \
   && grep -qF 'Under PARALLEL DISPATCH' '$TPL35/agents/harness-coder.md' \
   && grep -qF -- '- Spec applied:' '$TPL35/agents/harness-coder.md' \
   && grep -qF -- '- Prior reports: coding-log/' '$TPL35/agents/harness-coder.md' \
   && grep -qF '**Docs.** When your change makes a claim' '$TPL35/agents/harness-coder.md' \
   && grep -qF '8. Read once.' '$TPL35/agents/harness-coder.md' \
   && [ \"\$(grep -c '(auto-loaded on Claude Code; read it' '$TPL35/agents/harness-coder.md')\" -eq 2 ] \
   && grep -qF 'security-contract.md' '$TPL35/agents/harness-coder.md'"
assert "35b reviewer + security templates: reword lines, read-once / Grep-only / Scoped-docs / coding-log lines, [spec-unread], one-row advisory rule, docs: tag, contract file, Read-tool evidence" \
  "grep -qF 'are auto-loaded into your' '$TPL35/agents/harness-reviewer.md' \
   && grep -qF '3. Read once:' '$TPL35/agents/harness-reviewer.md' \
   && grep -qF \"6. Earlier spawns' reports are in\" '$TPL35/agents/harness-reviewer.md' \
   && grep -qF '[spec-unread]' '$TPL35/agents/harness-reviewer.md' \
   && grep -qF 'Each advisory finding is ONE row' '$TPL35/agents/harness-reviewer.md' \
   && grep -qF -- '- \`docs:\` a doc diff' '$TPL35/agents/harness-reviewer.md' \
   && grep -qF 'security-contract.md' '$TPL35/agents/modes/stage6-abuse-coverage.md' \
   && grep -qF 'auto-loaded into your context on Claude Code' '$TPL35/agents/harness-security.md' \
   && grep -qF 'a \`git diff\` in Bash is never' '$TPL35/agents/harness-security.md' \
   && grep -qF '7. Scoped docs named in the pack' '$TPL35/agents/harness-security.md' \
   && grep -qF 'Shown, not assumed' '$TPL35/agents/harness-security.md' \
   && grep -qF 'unverified: {control}' '$TPL35/agents/harness-security.md'"
P35_GUARD="grep -q '^- HANDOFF: true' \"\$COD\""
assert "35c espalier + fix SKILLs: sentinel detector, CONTINUATION, report_archive, exit_gate, contract_extract, req_shape_check, pack lines, resume offers, RESUMED row, fix-lane regression guard, all seven spawn lines reworded" \
  "esp_all '$TPL35' | grep -qF \"grep -q '^- HANDOFF: true'\" \
   && grep -qF \"grep -q '^- HANDOFF: true'\" '$TPL35/skills/espalier-fix.md' \
   && esp_all '$TPL35' | grep -qF 'CONTINUATION:' && grep -qF 'CONTINUATION:' '$TPL35/skills/espalier-fix.md' \
   && esp_all '$TPL35' | grep -qF 'report_archive' && grep -qF 'report_archive' '$TPL35/skills/espalier-fix.md' \
   && esp_all '$TPL35' | grep -qF 'exit_gate' && grep -qF 'exit_gate' '$TPL35/skills/espalier-fix.md' \
   && esp_all '$TPL35' | grep -qF 'contract_extract' && grep -qF 'contract_extract' '$TPL35/skills/espalier-fix.md' \
   && esp_all '$TPL35' | grep -qF 'req_shape_check' && grep -qF 'req_shape_check' '$TPL35/skills/espalier-fix.md' \
   && esp_all '$TPL35' | grep -qF -- '- Scoped docs:' && grep -qF -- '- Scoped docs:' '$TPL35/skills/espalier-fix.md' \
   && esp_all '$TPL35' | grep -qF -- '- Grep-only:' && grep -qF -- '- Grep-only:' '$TPL35/skills/espalier-fix.md' \
   && esp_all '$TPL35' | grep -qF -- '- Facts established:' \
   && esp_all '$TPL35' | grep -qF 'Continue in a fresh session' && grep -qF 'Continue in a fresh session' '$TPL35/skills/espalier-fix.md' \
   && esp_all '$TPL35' | grep -qF '| RESUMED |' && grep -qF '| RESUMED |' '$TPL35/skills/espalier-fix.md' \
   && grep -qF -- \"\$P35_GUARD\" '$TPL35/skills/espalier-fix.md' \
   && [ \"\$(esp_all '$TPL35' | grep -c 'auto-loaded as')\" -eq 4 ] \
   && [ \"\$(grep -c 'auto-loaded as' '$TPL35/skills/espalier-fix.md')\" -eq 2 ] \
   && grep -qF 'auto-loaded' '$TPL35/skills/espalier-audit.md' \
   && ! esp_all '$TPL35' | grep -q 'Read espalier/agents/harness-' \
   && ! grep -q 'Read espalier/agents/harness-' '$TPL35/skills/espalier-fix.md' \
   && ! grep -q 'Read espalier/agents/harness-security.md and follow' '$TPL35/skills/espalier-audit.md'"
assert "35d no hard budget: ≤ 5 files gone from espalier-requirements (sizing paragraph + contract/notes in), ≤ 8 read budget gone from espalier-grill / espalier-map; notes readers in ask + simplify; testing SKILL contract file" \
  "! grep -qF '≤ 5 files' '$TPL35/skills/espalier-requirements.md' \
   && grep -qF 'One task is one coder'\"'\"'s bounded work' '$TPL35/skills/espalier-requirements.md' \
   && grep -qF 'Contract and notes' '$TPL35/skills/espalier-requirements.md' \
   && ! grep -qF '≤ 8' '$TPL35/skills/espalier-grill.md' \
   && grep -qF 'there is no' '$TPL35/skills/espalier-grill.md' \
   && grep -qF 'Resolved by grill' '$TPL35/skills/espalier-grill.md' \
   && ! grep -qF '≤ 8' '$TPL35/skills/espalier-map.md' \
   && grep -qF 'unlimited code reads' '$TPL35/skills/espalier-map.md' \
   && grep -qF 'requirements-notes.md' '$TPL35/skills/espalier-ask.md' \
   && grep -qF 'requirements-notes.md' '$TPL35/skills/espalier-simplify.md' \
   && grep -qF 'security-contract.md' '$TPL35/skills/espalier-testing.md' \
   && esp_all '$TPL35' | grep -qF 'one coder spawn per'"
assert "35e rules track + measurement: Writing Contract (scout-prompts + checklist mirror), not_precedent array, NOT PRECEDENT anchor, Removed rules (prune), contract drift (doctor + both pre-flights), agent.md row, pipeline.md, stats sections + resumed HUMAN marker, maprun fallback labels + literal regex, helpers defined" \
  "grep -qF '## Writing Contract' '$TPL35/scout-prompts.md' \
   && grep -qF 'not_precedent' '$TPL35/scout-prompts.md' \
   && grep -qF '## Writing Contract' '$TPL35/../references/discovery-checklist.md' \
   && grep -qF 'not_precedent' '$TPL35/../references/discovery-checklist.md' \
   && grep -qF 'ESPALIER NOT PRECEDENT v1' '$TPL35/rules/engineering-structure.md' \
   && grep -qF 'Removed rules' '$TPL35/skills/espalier-prune.md' \
   && grep -qF 'rule_bullets' '$TPL35/skills/espalier-prune.md' \
   && grep -qF 'not_precedent' '$TPL35/skills/espalier-prune.md' \
   && grep -qF 'contract drift' '$TPL35/skills/espalier-doctor.md' \
   && esp_all '$TPL35' | grep -qF 'contract_drift_lines' \
   && grep -qF 'contract_drift_lines' '$TPL35/skills/espalier-fix.md' \
   && grep -qF 'grep-only-paths' '$TPL35/agent.md' \
   && grep -qF 'exit_gate' '$TPL35/pipeline.md' && grep -qF 'HANDOFF: true' '$TPL35/pipeline.md' \
   && grep -qF 'Spawn shape (per change)' '$HTPL35/espalier-stats.sh' \
   && grep -qF 'Workspace docs (report-only)' '$HTPL35/espalier-stats.sh' \
   && grep -qF '\"resumed\")' '$HTPL35/espalier-stats.sh' \
   && grep -qF 'STAGE_LABEL_FALLBACK' '$HTPL35/maprun.py' \
   && grep -qF 'r\"^### (\\d+)\\. (.+?)\\s*\$\"' '$HTPL35/maprun.py' \
   && ( for fn in report_archive contract_extract req_shape_check grep_only_files scoped_docs rule_bullets contract_drift_lines exit_gate; do grep -q \"^\$fn()\" '$HTPL35/drift-helpers.sh' || exit 1; done )"

# 35f: fresh installs — claude-only and all-platform totals, checks 64-65 live,
# grep-only-paths written with its comment.
TMP=$(mktemp -d -t smoke35.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
M35_OUT=$( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=claude --yes --force 2>&1 )
assert "35f fresh claude-only install: checks 64-65 pass, total $N_CLAUDE, grep-only-paths key + comment written" \
  "echo \"\$M35_OUT\" | grep -qF '[64/$N_CLAUDE] OK   context-helpers' \
   && echo \"\$M35_OUT\" | grep -qF '[65/$N_CLAUDE] OK   spawn-protocols' \
   && echo \"\$M35_OUT\" | grep -q 'Validation: $N_CLAUDE/$N_CLAUDE passed' \
   && grep -q '^grep-only-paths: __generated__/ schema.graphql schema.prisma$' '$TMP/espalier/.espalier-config' \
   && grep -q '^# Grep-only files (v0.25)' '$TMP/espalier/.espalier-config' \
   && grep -q '^scoped_docs()' '$TMP/espalier/hooks/drift-helpers.sh' \
   && grep -qF 'STAGE_LABEL_FALLBACK' '$TMP/espalier/hooks/maprun.py'"
M35_RERUN=$( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=all --yes --force 2>&1 )
assert "35g re-run with all platforms: total $N_ALL, config key appended once" \
  "echo \"\$M35_RERUN\" | grep -q 'Validation: $N_ALL/$N_ALL passed' \
   && [ \"\$(grep -c '^grep-only-paths:' '$TMP/espalier/.espalier-config')\" -eq 1 ]"
# 35s-u: the migrate skill's Step 1 detection block (extracted from SKILL.md,
# run as-is) must call a current install current — the supersession floor
# keeps retired-phrase probes from re-flagging an install that carries a
# later release. A wrapper prints the flags for the not-current case.
DETECT35=$(mktemp -t detect35.XXXX); DETECT35F=$(mktemp -t detect35f.XXXX)
awk '/^### Step 1: Preflight/{s=1} s && /^### Step 2/{exit} s' "$SCRIPT_DIR/../skills/espalier-migrate/SKILL.md" \
  | awk '/^```bash/{b=1; next} /^```/{b=0; next} b' > "$DETECT35"
{ cat "$DETECT35"; echo 'echo "FLAGS:$NEEDS_V0250_PATCH/$NEEDS_V0240_PATCH/$NEEDS_V0231_PATCH/$NEEDS_V0220_PATCH/$NEEDS_V0211_PATCH/$NEEDS_V0170_PATCH/$NEEDS_V0131_PATCH"'; } > "$DETECT35F"
assert "35s migrate-skill detection on a fresh install: floor v0.32.0, 'Already fully up to date' (no retired-phrase probe fires)" \
  "[ -s '$DETECT35' ] && ( cd '$TMP' && bash '$DETECT35' 2>&1 | grep -q 'floor: NEEDS_V0320_PATCH' ) \
   && ( cd '$TMP' && bash '$DETECT35' 2>&1 | grep -q 'Already fully up to date' )"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# 35h-m: migration v0.24.0 → v0.25.0 on a REAL v0.24.0-shaped install — the
# v0.24.0 templates are taken from this repo's own history (tag v0.24.0; the
# release commit as fallback), so the anchored edits run against the byte-real
# text they were written for.
V024_REF=""
for ref in v0.24.0 ec449be; do
  if git -C "$SCRIPT_DIR/.." rev-parse -q --verify "$ref^{commit}" >/dev/null 2>&1; then V024_REF="$ref"; break; fi
done
seed_v024_install() {  # DIR — a v0.24.0-shaped install with stub LLM files
  local dir="$1" show
  show() { git -C "$SCRIPT_DIR/.." show "${V024_REF}:$1"; }
  ( cd "$dir" && bash "$BOOTSTRAP" --copy-only --lang=typescript --plugin-dir="$PLUGIN_DIR" >/dev/null 2>&1 )
  mkdir -p "$dir/espalier/rules" "$dir/espalier/agents" "$dir/espalier/wiki" \
           "$dir/espalier/skills/espalier-coding" "$dir/espalier/skills/espalier-review" \
           "$dir/espalier/skills/espalier-testing" "$dir/espalier/skills/espalier-security"
  local f s sk h
  for f in coding-standards development-process security-standards production-standards; do echo "# $f" > "$dir/espalier/rules/$f.md"; done
  for s in espalier-coding espalier-review espalier-security; do printf -- '---\nname: %s\ndescription: smoke\n---\n' "$s" > "$dir/espalier/skills/$s/SKILL.md"; done
  for f in architecture data-models critical-paths external-services; do echo "# $f" > "$dir/espalier/wiki/$f.md"; done
  printf '#!/bin/bash\nrun_build() {\n  true\n}\nrun_lint() {\n  true\n}\nrun_tests() {\n  true\n}\n' > "$dir/espalier/hooks/pre-push-gate.sh"
  printf '#!/bin/bash\nexit 0\n' > "$dir/espalier/hooks/check-layer-boundaries.sh"
  show skills/espalier-init/templates/agents/harness-coder.md    | sed 's/{project_name}/Smoke/g' > "$dir/espalier/agents/harness-coder.md"
  show skills/espalier-init/templates/agents/harness-reviewer.md | sed 's/{project_name}/Smoke/g' > "$dir/espalier/agents/harness-reviewer.md"
  show skills/espalier-init/templates/agents/harness-security.md | sed 's/{project_name}/Smoke/g' > "$dir/espalier/agents/harness-security.md"
  show skills/espalier-init/templates/skills/espalier-testing.md | sed 's/{project_name}/Smoke/g' > "$dir/espalier/skills/espalier-testing/SKILL.md"
  show skills/espalier-init/templates/agent.md | sed 's/{project_name}/Smoke/g' > "$dir/espalier/agent.md"
  show skills/espalier-init/templates/rules/engineering-structure.md > "$dir/espalier/rules/engineering-structure.md"
  show skills/espalier-init/templates/rules/development-process.md > "$dir/espalier/rules/development-process.md"
  show skills/espalier-init/templates/pipeline.md > "$dir/espalier/pipeline.md"
  show skills/espalier-init/templates/scout-prompts.md > "$dir/espalier/.scout-prompts.md"
  for sk in espalier espalier-fix espalier-requirements espalier-grill espalier-map espalier-audit espalier-ask espalier-simplify espalier-prune espalier-doctor; do
    mkdir -p "$dir/espalier/skills/$sk"; show "skills/espalier-init/templates/skills/$sk.md" > "$dir/espalier/skills/$sk/SKILL.md"
  done
  for h in drift-helpers.sh maprun.py espalier-stats.sh; do show "skills/espalier-init/hook-templates/$h" > "$dir/espalier/hooks/$h"; done
  ( cd "$dir" && bash "$BOOTSTRAP" --wire-only --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=claude --yes --force >/dev/null 2>&1 || true )
  grep -v '^grep-only-paths' "$dir/espalier/.espalier-config" > "$dir/c.tmp" && mv "$dir/c.tmp" "$dir/espalier/.espalier-config"
  grep -v 'pre-v0' "$dir/.gitignore" > "$dir/g.tmp" && mv "$dir/g.tmp" "$dir/.gitignore"
  mkdir -p "$dir/espalier/changes/feat/2026-09-09-x"
  printf -- '- Status: IN_PROGRESS\n' > "$dir/espalier/changes/feat/2026-09-09-x/pipeline-state.md"
  printf '# F\n## 1. Requirement Summary\n## Design rationale\n' > "$dir/espalier/changes/feat/2026-09-09-x/requirements.md"
  printf '# Coding Standards\n- rule one `a.ts:1`\n- fixed in commit abc1234 on 2026-01-01\n' > "$dir/espalier/rules/coding-standards.md"
  ( cd "$dir" && git add -A >/dev/null && git -c user.email=t@t -c user.name=t commit -qm v024 >/dev/null )
}
if [ -z "$V024_REF" ]; then
  skip "35h-m (no v0.24.0 ref in this clone — shallow checkout?)"
else
  TMP=$(mktemp -d -t smoke35m.XXXX)
  make_smoke_repo "$TMP"
  seed_v024_install "$TMP"
  M250_DRY=$( cd "$TMP" && bash "$MIGRATE250" --dry-run --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  assert "35h dry-run lists the missing markers and creates nothing" \
    "echo \"\$M250_DRY\" | grep -q 'coder Handoff section' && echo \"\$M250_DRY\" | grep -q 'drift-helpers.sh context helpers' \
     && ! grep -q '^scoped_docs()' '$TMP/espalier/hooks/drift-helpers.sh' && ! ls '$TMP'/espalier/*.pre-v0.25.bak >/dev/null 2>&1 \
     && ! grep -q '^grep-only-paths' '$TMP/espalier/.espalier-config'"
  assert "35t migrate-skill detection on the real v0.24.0 install BEFORE migration: floor v0.24.0, only v0.25.0 flagged (v0.23.1 / v0.22.0 / v0.21.1 / v0.17.0 / v0.13.1 stay no)" \
    "( cd '$TMP' && bash '$DETECT35F' 2>&1 | grep -q 'floor: NEEDS_V0240_PATCH' ) \
     && ( cd '$TMP' && bash '$DETECT35F' 2>&1 | grep -q 'FLAGS:yes/no/no/no/no/no/no' )"
  RULE_SHA_BEFORE=$(git -C "$TMP" hash-object espalier/rules/coding-standards.md)
  REQ_SHA_BEFORE=$(git -C "$TMP" hash-object espalier/changes/feat/2026-09-09-x/requirements.md)
  ES_BEFORE=$(cat "$TMP/espalier/rules/engineering-structure.md")
  M250_OUT=$( cd "$TMP" && bash "$MIGRATE250" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  M250_RC=$?
  # The real chain continues with #36 (v0.26.0): the byte-identity asserts
  # below compare against the CURRENT templates, which #35 alone (a v0.25
  # step extracting v0.25 blocks) cannot reach.
  M260_CHAIN=$( cd "$TMP" && bash "$SCRIPT_DIR/migrate-v0.25.1-to-v0.26.0.sh" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  M260_CHAIN_RC=$?
  assert "35i0 chain: #36 applies after #35 on the same install (exit 0; no agent-body skip records — the seed's stub skills and minimal gate skip by design)" \
    "[ $M260_CHAIN_RC -eq 0 ] && ! grep -qE 'v0.26.0-(coder-|security-contract|security-test-scope|testing-)' '$TMP/espalier/.migrations-skipped' 2>/dev/null"
  # …and #37 (v0.27.0), for the same reason.
  M270_CHAIN=$( cd "$TMP" && bash "$SCRIPT_DIR/migrate-v0.26.0-to-v0.27.0.sh" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  M270_CHAIN_RC=$?
  assert "35i1 chain: #37 applies after #36 on the same install (exit 0; no skip records)" \
    "[ $M270_CHAIN_RC -eq 0 ] && ! grep -qF 'v0.27.0-' '$TMP/espalier/.migrations-skipped' 2>/dev/null"
  # …and #38 (v0.28.0): the seed's coding-standards is a one-line stub, so
  # only its comment-rule anchor may skip-with-record.
  M280_CHAIN=$( cd "$TMP" && bash "$SCRIPT_DIR/migrate-v0.27.0-to-v0.28.0.sh" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  M280_CHAIN_RC=$?
  assert "35i2 chain: #38 applies after #37 on the same install (exit 0; no agent-body skip records)" \
    "[ $M280_CHAIN_RC -eq 0 ] && ! grep -qE 'v0.28.0-(coder|reviewer)' '$TMP/espalier/.migrations-skipped' 2>/dev/null"
  # …and #39 (v0.28.1 trim): the seed's stub files skip-with-record by design;
  # every real agent body must take the trim (byte-identity below compares
  # against the CURRENT templates, which #38 alone cannot reach).
  M281_CHAIN35=$( cd "$TMP" && bash "$SCRIPT_DIR/migrate-v0.28.0-to-v0.28.1.sh" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  M281_CHAIN35_RC=$?
  assert "35i3 chain: #39 applies after #38 on the same install (exit 0; no agent-body skip records)" \
    "[ $M281_CHAIN35_RC -eq 0 ] && ! grep -qE 'v0.28.1-trim-espalier/agents/harness-(coder|reviewer|security)' '$TMP/espalier/.migrations-skipped' 2>/dev/null"
  # …and #40 (v0.29.0 PR split): it refreshes the stage, router and fix-lane
  # files and edits the agent bodies, so the CURRENT templates are out of
  # reach without it. The seed's stub rule files may skip-with-record.
  M290_CHAIN35=$( cd "$TMP" && bash "$SCRIPT_DIR/migrate-v0.28.1-to-v0.29.0.sh" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  M290_CHAIN35_RC=$?
  assert "35i9 chain: #40 applies after #39 on the same install (exit 0; no agent-body skip records)" \
    "[ $M290_CHAIN35_RC -eq 0 ] && ! grep -qE 'v0.29.0-(coder|reviewer)' '$TMP/espalier/.migrations-skipped' 2>/dev/null"
  # …and #41 (v0.30.0 simple lane + outside install): it refreshes the routers,
  # pipeline.md, espalier-pr.sh and drift-helpers.sh and adds stages/simple.md,
  # espalier-outside.sh and the espalier-repot skill, so the CURRENT templates
  # are out of reach without it. The seed's stub coder body may skip-with-record.
  M300_CHAIN35=$( cd "$TMP" && bash "$SCRIPT_DIR/migrate-v0.29.0-to-v0.30.0.sh" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  M300_CHAIN35_RC=$?
  assert "35i10 chain: #41 applies after #40 on the same install (exit 0; the simple stage file and the outside hook land)" \
    "[ $M300_CHAIN35_RC -eq 0 ] && [ -f '$TMP/espalier/skills/espalier/stages/simple.md' ] && [ -x '$TMP/espalier/hooks/espalier-outside.sh' ] && [ -f '$TMP/espalier/skills/espalier-repot/SKILL.md' ]"
  # …and #42 (v0.31.0 local verification): it refreshes pipeline.md, the
  # router, five stage files, the fix SKILL, drift-helpers.sh and
  # .scout-prompts.md, adds run_typecheck to a real gate, and writes the two
  # opt-in stage keys — the CURRENT templates are out of reach without it.
  M310_CHAIN35=$( cd "$TMP" && bash "$SCRIPT_DIR/migrate-v0.30.0-to-v0.31.0.sh" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  M310_CHAIN35_RC=$?
  assert "35i11 chain: #42 applies after #41 on the same install (exit 0; full_gate lands, both opt-in keys written off; the seed's minimal gate — no section functions — is left alone with the gate-typecheck skip record, by design)" \
    "[ $M310_CHAIN35_RC -eq 0 ] && grep -q '^full_gate()' '$TMP/espalier/hooks/drift-helpers.sh' && grep -qx 'ci-verify: off' '$TMP/espalier/.espalier-config' && grep -qx 'deploy-verify: off' '$TMP/espalier/.espalier-config' && grep -qF 'v0.31.0-gate-typecheck' '$TMP/espalier/.migrations-skipped' && ! grep -q 'run_typecheck' '$TMP/espalier/hooks/pre-push-gate.sh'"
  # …and #43 (v0.32.0 quick lane + triage): the router, pipeline.md and
  # drift-helpers.sh it refreshes are the CURRENT templates, and
  # stages/triage.md + stages/quick.md are what validation check 74 reads.
  M320_CHAIN35=$( cd "$TMP" && bash "$SCRIPT_DIR/migrate-v0.31.0-to-v0.32.0.sh" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 ); M320_CHAIN35_RC=$?
  assert "35i11t chain: #43 applies after #42 on the same install (exit 0; stages/triage.md and stages/quick.md land, a triage key is present, no skip record)" \
    "[ $M320_CHAIN35_RC -eq 0 ] && [ -f '$TMP/espalier/skills/espalier/stages/triage.md' ] && [ -f '$TMP/espalier/skills/espalier/stages/quick.md' ] && grep -q '^triage: ' '$TMP/espalier/.espalier-config' && ! grep -qF 'v0.32.0-' '$TMP/espalier/.migrations-skipped' 2>/dev/null"
  ext35() { sed 's/{project_name}/Smoke/g' "$1"; }
  assert "35i apply on a real v0.24.0 install: exit 0, no skip records, every anchored file byte-identical to its template, pure copies refreshed with backups, config key + gitignore pattern once" \
    "[ $M250_RC -eq 0 ] \
     && ! grep -qF 'v0.25.0-' '$TMP/espalier/.migrations-skipped' 2>/dev/null \
     && diff <(ext35 '$TPL35/agents/harness-coder.md') '$TMP/espalier/agents/harness-coder.md' >/dev/null \
     && diff <(ext35 '$TPL35/agents/harness-reviewer.md') '$TMP/espalier/agents/harness-reviewer.md' >/dev/null \
     && diff <(ext35 '$TPL35/agents/harness-security.md') '$TMP/espalier/agents/harness-security.md' >/dev/null \
     && diff <(ext35 '$TPL35/skills/espalier-testing.md') '$TMP/espalier/skills/espalier-testing/SKILL.md' >/dev/null \
     && diff <(ext35 '$TPL35/agent.md') '$TMP/espalier/agent.md' >/dev/null \
     && diff '$TPL35/rules/engineering-structure.md' '$TMP/espalier/rules/engineering-structure.md' >/dev/null \
     && diff '$TPL35/rules/development-process.md' '$TMP/espalier/rules/development-process.md' >/dev/null \
     && cmp -s '$TPL35/skills/espalier.md' '$TMP/espalier/skills/espalier/SKILL.md' \
     && cmp -s '$TPL35/skills/espalier-stages/4-panel.md' '$TMP/espalier/skills/espalier/stages/4-panel.md' \
     && cmp -s '$TPL35/agents/modes/fix-round.md' '$TMP/espalier/agents/modes/fix-round.md' \
     && cmp -s '$TPL35/skills/espalier-fix.md' '$TMP/espalier/skills/espalier-fix/SKILL.md' \
     && cmp -s '$TPL35/skills/espalier-grill.md' '$TMP/espalier/skills/espalier-grill/SKILL.md' \
     && cmp -s '$HTPL35/drift-helpers.sh' '$TMP/espalier/hooks/drift-helpers.sh' \
     && cmp -s '$HTPL35/maprun.py' '$TMP/espalier/hooks/maprun.py' \
     && [ -f '$TMP/espalier/skills/espalier/SKILL.md.pre-v0.25.bak' ] \
     && [ -f '$TMP/espalier/hooks/drift-helpers.sh.pre-v0.25.bak' ] \
     && [ -f '$TMP/espalier/agents/harness-coder.md.pre-v0.25.bak' ] \
     && [ -f '$TMP/espalier/agents/modes/simplification.md' ] && [ -f '$TMP/espalier/skills/espalier/stages/7-10-delivery.md' ] \
     && grep -qF 'modes/fix-round.md' '$TMP/espalier/agents/harness-coder.md' && ! grep -qF 'Enumerate the siblings' '$TMP/espalier/agents/harness-coder.md' \
     && [ -x '$TMP/espalier/hooks/espalier-stats.sh' ] \
     && [ \"\$(grep -c '^grep-only-paths:' '$TMP/espalier/.espalier-config')\" -eq 1 ] \
     && [ \"\$(grep -c '^\\*\\.pre-v0\\.\\*\\.bak$' '$TMP/.gitignore')\" -eq 1 ]"
  assert "35j report-only lines printed; rules (other than the appended Not Precedent anchor) and requirements byte-identical" \
    "echo \"\$M250_OUT\" | grep -q 'requirement shape (espalier/changes/feat/2026-09-09-x): Design rationale → requirements-notes.md' \
     && echo \"\$M250_OUT\" | grep -q 'rules contract drift: 1 line(s) in 1 rule file(s)' \
     && [ \"\$(git -C '$TMP' hash-object espalier/rules/coding-standards.md)\" = '$RULE_SHA_BEFORE' ] \
     && [ \"\$(git -C '$TMP' hash-object espalier/changes/feat/2026-09-09-x/requirements.md)\" = '$REQ_SHA_BEFORE' ] \
     && [ \"\$(head -n \$(printf '%s\n' \"\$ES_BEFORE\" | wc -l | tr -d ' ') '$TMP/espalier/rules/engineering-structure.md')\" = \"\$ES_BEFORE\" ] \
     && grep -qF 'ESPALIER NOT PRECEDENT v1' '$TMP/espalier/rules/engineering-structure.md'"
  M250_RERUN=$( cd "$TMP" && bash "$MIGRATE250" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  assert "35k re-run is a no-op" "echo \"\$M250_RERUN\" | grep -qi 'nothing to do'"
  assert "35l validate-only passes on the migrated install (checks 64-65 live, claude-only total $N_CLAUDE)" \
    "( cd '$TMP' && bash '$BOOTSTRAP' --validate-only --plugin-dir='$PLUGIN_DIR' 2>&1 | grep -q 'Validation: $N_CLAUDE/$N_CLAUDE passed' )"
  assert "35u migrate-skill detection on the migrated (chained) install: floor v0.32.0, 'Already fully up to date'" \
    "( cd '$TMP' && bash '$DETECT35' 2>&1 | grep -q 'floor: NEEDS_V0320_PATCH' ) \
     && ( cd '$TMP' && bash '$DETECT35' 2>&1 | grep -q 'Already fully up to date' )"
  [ "$KEEP" != "yes" ] && rm -rf "$TMP"
fi
rm -f "$DETECT35" "$DETECT35F"

# 35m-n: customised agent files (the simulate_llm_writes stubs, stripped of
# their v0.25 marker lines) — anchored edits skip-with-record, everything
# else lands, exit 0, re-run no-op.
TMP=$(mktemp -d -t smoke35s.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=claude --yes --force >/dev/null 2>&1 )
( cd "$TMP" \
  && grep -v 'Handoff\|Spec applied\|HANDOFF\|Commit Discipline' espalier/agents/harness-coder.md > a.tmp && mv a.tmp espalier/agents/harness-coder.md \
  && grep -v 'spec-unread' espalier/agents/harness-reviewer.md > b.tmp && mv b.tmp espalier/agents/harness-reviewer.md \
  && grep -v 'Scoped docs named' espalier/agents/harness-security.md > s.tmp && mv s.tmp espalier/agents/harness-security.md \
  && grep -v '^grep-only-paths' espalier/.espalier-config > c.tmp && mv c.tmp espalier/.espalier-config )
M250_SKIP=$( cd "$TMP" && bash "$MIGRATE250" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
M250_SKIP_RC=$?
assert "35m apply on stub agent files: anchored edits skip-with-record (v0.25.0-* labels, mode swaps included), config key lands, pure copies untouched, exit 0" \
  "[ $M250_SKIP_RC -eq 0 ] \
   && grep -qF 'v0.25.0-coder-handoff' '$TMP/espalier/.migrations-skipped' \
   && grep -qF 'v0.25.0-coder-mode-fix-round' '$TMP/espalier/.migrations-skipped' \
   && grep -qF 'v0.25.0-security-mode-repo-audit' '$TMP/espalier/.migrations-skipped' \
   && grep -qF 'v0.25.0-reviewer-spec' '$TMP/espalier/.migrations-skipped' \
   && grep -qF 'v0.25.0-security-before' '$TMP/espalier/.migrations-skipped' \
   && grep -q '^grep-only-paths:' '$TMP/espalier/.espalier-config' \
   && ! ls '$TMP'/espalier/skills/espalier/SKILL.md.pre-v0.25.bak >/dev/null 2>&1"
M250_SKIP2=$( cd "$TMP" && bash "$MIGRATE250" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
assert "35n re-run after skip-with-record is a no-op" "echo \"\$M250_SKIP2\" | grep -qi 'nothing to do'"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# 35o-r: the router + stage files + agent mode files (v0.25.1's scope, folded
# into v0.25.0): templates, a fresh install (check 66, the skill symlink
# resolves to a directory holding stages/), and the migration's mode swaps.
T35CAT=$(mktemp -t t35cat.XXXX)   # outside the repo: a killed run must not leave a file in the tree
assert "35o router template names every stage file; each stage file holds its procedure; every mode file is named on a prompt line; the agent bodies keep heading + pointer; every historical marker phrase still resolves in the router" \
  "( for f in 1-2-requirements 3-coding 4-panel 5-6-contract 7-10-delivery; do grep -qF \"stages/\$f.md\" '$TPL35/skills/espalier.md' && [ -f '$TPL35/skills/espalier-stages/'\$f.md ] || exit 1; done ) \
   && grep -qF '### Requirements Approval Gate' '$TPL35/skills/espalier-stages/1-2-requirements.md' \
   && grep -qF '### Stage 3 Entry: Context Pack' '$TPL35/skills/espalier-stages/3-coding.md' \
   && grep -qF 'Stage 4 is a **review panel**' '$TPL35/skills/espalier-stages/4-panel.md' \
   && grep -qF '### Stage 4 Post-Review' '$TPL35/skills/espalier-stages/4-panel.md' \
   && grep -qF '### Stage 5/6 (folded): the contract phase' '$TPL35/skills/espalier-stages/5-6-contract.md' \
   && grep -qF '### Stage 8.5' '$TPL35/skills/espalier-stages/7-10-delivery.md' \
   && ! grep -qF '### Stage 8.5' '$TPL35/skills/espalier.md' \
   && grep -qF '**Sequencing (HARD RULE, both modes):**' '$TPL35/skills/espalier.md' \
   && ( for m in fix-round simplification re-review repo-audit stage6-abuse-coverage; do [ -f '$TPL35/agents/modes/'\$m.md ] || exit 1; done ) \
   && cat '$TPL35'/skills/espalier-stages/*.md '$TPL35/skills/espalier-fix.md' '$TPL35/skills/espalier-audit.md' > '$T35CAT' \
   && ( for m in fix-round simplification re-review repo-audit stage6-abuse-coverage; do grep -qF \"modes/\$m.md\" '$T35CAT' || exit 1; done ) \
   && grep -qF 'modes/fix-round.md' '$TPL35/agents/harness-coder.md' && grep -qF '## Fix Rounds: Fix the Class, Not the Instance' '$TPL35/agents/harness-coder.md' && ! grep -qF 'Enumerate the siblings' '$TPL35/agents/harness-coder.md' \
   && grep -qF 'modes/re-review.md' '$TPL35/agents/harness-reviewer.md' && ! grep -qF 'Delta read scope' '$TPL35/agents/harness-reviewer.md' \
   && grep -qF 'modes/repo-audit.md' '$TPL35/agents/harness-security.md' && grep -qF '## Repo-Audit Mode' '$TPL35/agents/harness-security.md' && ! grep -qF 'Batch verdict' '$TPL35/agents/harness-security.md' \
   && ( for ph in 'gardener rota' 'Stage 3 Entry: Context Pack' 'Advance ONLY when EVERY record' 'Stage 5/6 (folded)' 'FIX ROUND {n}:' 'HANDOFF: true' 'simplify_from' 'charted_from' 'conv_fold' 'Requirements Approval Gate'; do grep -qF -- \"\$ph\" '$TPL35/skills/espalier.md' || exit 1; done )"
rm -f "$T35CAT"
assert "35p pipeline.md is the contract: ten frozen headings + 8.5, a Procedure line per stage (11 incl. 8.5), the recipes live in espalier-prune, the maintenance note stays" \
  "[ \"\$(grep -c '^### [0-9]*\\. ' '$TPL35/pipeline.md')\" -eq 10 ] && grep -q '^### 8.5 Doc Drift Check' '$TPL35/pipeline.md' \
   && [ \"\$(grep -cF -- '- **Procedure:** espalier skill' '$TPL35/pipeline.md')\" -eq 11 ] \
   && ! grep -qF 'rebuild-commit-index.sh' '$TPL35/pipeline.md' && grep -qF 'rebuild-commit-index.sh' '$TPL35/skills/espalier-prune.md' \
   && grep -qi 'keep both lines' '$TPL35/skills/espalier-prune.md' && grep -qF '## Multi-Developer Maintenance' '$TPL35/pipeline.md' \
   && grep -qF 'stages/' '$TPL35/agent.md'"
assert "35r commit discipline: coder section + report line + no-git-under-dispatch bullet + handoff commit step; reviewer commits: tag; COMMITS prompt lines (both lanes); wave commits per part; fix-round + contract commits; Stage 7 leftovers by path, never squashed, every commit recorded; fix-lane revert range; rule bullet; stats row" \
  "grep -qF '## Commit Discipline: Small, Atomic, Named' '$TPL35/agents/harness-coder.md' \
   && grep -qF -- '- Commits: {sha — subject' '$TPL35/agents/harness-coder.md' \
   && grep -qF 'run git at all under PARALLEL DISPATCH' '$TPL35/agents/harness-coder.md' \
   && grep -qF '3. Commit the finished units (Commit Discipline)' '$TPL35/agents/harness-coder.md' \
   && grep -qF 'never \`git add -A\`' '$TPL35/agents/harness-coder.md' \
   && grep -qF -- '- \`commits:\` a commit that bundles unrelated seams' '$TPL35/agents/harness-reviewer.md' \
   && grep -qF 'COMMITS: this task is ONE commit' '$TPL35/skills/espalier-stages/3-coding.md' \
   && grep -qF 'do NOT run git' '$TPL35/skills/espalier-stages/3-coding.md' \
   && grep -qF 'commit each part'\"'\"'s files as ONE commit' '$TPL35/skills/espalier-stages/3-coding.md' \
   && grep -qF 'never amend a commit this' '$TPL35/skills/espalier-stages/4-panel.md' \
   && grep -qF 'COMMITS: {git log --oneline <Base-Ref>..HEAD}' '$TPL35/skills/espalier-stages/4-panel.md' \
   && grep -qF 'abuse tests for {fields}' '$TPL35/skills/espalier-stages/5-6-contract.md' \
   && grep -qF '**1. Commit what the coder left.**' '$TPL35/skills/espalier-stages/7-10-delivery.md' \
   && grep -qF 'git commit -- {paths}' '$TPL35/skills/espalier-stages/7-10-delivery.md' \
   && grep -qF 'rev-list --reverse' '$TPL35/skills/espalier-stages/7-10-delivery.md' \
   && grep -qF 'never squashes' '$TPL35/pipeline.md' \
   && grep -qF 'COMMITS: commit each bounded unit' '$TPL35/skills/espalier-fix.md' \
   && grep -qF 'git revert --no-edit {Base-Ref}..HEAD' '$TPL35/skills/espalier-fix.md' \
   && grep -qF 'rev-list --reverse' '$TPL35/skills/espalier-fix.md' \
   && grep -qF 'Pipeline commits are atomic' '$TPL35/rules/development-process.md' \
   && grep -qF 'commits per change (Stage 7 rows)' '$HTPL35/espalier-stats.sh'"
TMP=$(mktemp -d -t smoke35r.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
M35R_OUT=$( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=claude --yes --force 2>&1 )
assert "35q fresh install: stages/ + modes/ copied, the espalier skill symlink resolves to a directory holding stages/, check 66 passes, total $N_CLAUDE" \
  "[ -f '$TMP/espalier/skills/espalier/stages/4-panel.md' ] && [ -f '$TMP/espalier/agents/modes/re-review.md' ] \
   && [ -d '$TMP/.claude/skills/espalier/stages' ] && [ -f '$TMP/.claude/skills/espalier/stages/3-coding.md' ] \
   && echo \"\$M35R_OUT\" | grep -qF '[66/$N_CLAUDE] OK   stage-procedures' \
   && echo \"\$M35R_OUT\" | grep -q 'Validation: $N_CLAUDE/$N_CLAUDE passed'"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# ─── Test 36: v0.26.0 turn economy — templates + install + migration ──────
echo "Test 36: v0.26.0 turn economy (templates + install + migration)"
MIGRATE260="$SCRIPT_DIR/migrate-v0.25.1-to-v0.26.0.sh"
TPL36="$SCRIPT_DIR/../skills/espalier-init/templates"
HTPL36="$SCRIPT_DIR/../skills/espalier-init/hook-templates"

# 36a-c: templates carry the markers (no budget anywhere: a covered contract
# spawns nothing, a boundary is read, a verification is one call).
assert "36a coder + security + mode templates: Abuse test now, GAPS list + entry, Verify in One Call, You Must NOT pointer; covered_by lines + routing-fact paragraph + scope sentence; stage6 mode verifies covered_by; the three skills carry their sentence" \
  "grep -qF '**Abuse test, now.**' '$TPL36/agents/harness-coder.md' \
   && grep -qF 'GAPS:' '$TPL36/agents/harness-coder.md' \
   && grep -qF 'contract phase at all.)' '$TPL36/agents/harness-coder.md' \
   && grep -qF '## Verify in One Call' '$TPL36/agents/harness-coder.md' \
   && grep -qF -- '- Skip the build/lint check (see Verify in One Call)' '$TPL36/agents/harness-coder.md' \
   && [ \"\$(grep -c '  covered_by: ' '$TPL36/agents/harness-security.md')\" -eq 2 ] \
   && grep -qF 'ROUTING fact, never a verdict' '$TPL36/agents/harness-security.md' \
   && grep -qF '\`covered_by:\` line: a test that performs' '$TPL36/agents/harness-security.md' \
   && grep -qF 'covered_by' '$TPL36/agents/modes/stage6-abuse-coverage.md' \
   && grep -qF 'covered_by' '$TPL36/skills/espalier-testing.md' \
   && grep -qF 'covered_by' '$TPL36/skills/espalier-security.md' \
   && grep -qF 'Verify in One Call' '$TPL36/skills/espalier-coding.md'"
assert "36b router + stage files + pipeline + fix SKILL: contract_gaps routing, Session-Boundary read at both boundaries (no boundary AskUserQuestion remains), certificate_write / drift_index / record_commits / stage85_drift / regression_verify / backlink_all by name, Verify pack line, abuse-test TESTS clause; historical markers still resolve" \
  "grep -qF 'contract_gaps' '$TPL36/skills/espalier-stages/5-6-contract.md' && grep -qF 'contract_gaps' '$TPL36/skills/espalier-fix.md' && grep -qF 'contract_gaps' '$TPL36/pipeline.md' \
   && grep -qF 'folded: contract covered at Stage 3' '$TPL36/skills/espalier-stages/5-6-contract.md' && grep -qF 'contract covered at Stage 3' '$TPL36/skills/espalier-fix.md' \
   && grep -qF -- '- Session-Boundary:' '$TPL36/skills/espalier-stages/1-2-requirements.md' && grep -qF -- '- Session-Boundary:' '$TPL36/skills/espalier-stages/4-panel.md' \
   && grep -qF 'Session-Boundary' '$TPL36/skills/espalier.md' && grep -qF -- '- Session-Boundary:' '$TPL36/skills/espalier-fix.md' && grep -qF 'Session-Boundary' '$TPL36/pipeline.md' \
   && ! esp_all '$TPL36' | grep -qF 'Stage boundary (offered' && ! grep -qF 'Stage boundary (offered' '$TPL36/skills/espalier-fix.md' \
   && esp_all '$TPL36' | grep -qF 'Continue in a fresh session' && grep -qF 'Continue in a fresh session' '$TPL36/skills/espalier-fix.md' \
   && grep -qF 'certificate_write' '$TPL36/skills/espalier-stages/4-panel.md' && grep -qF 'certificate_write' '$TPL36/skills/espalier-stages/5-6-contract.md' && grep -qF 'certificate_write' '$TPL36/skills/espalier-fix.md' \
   && grep -qF 'drift_index' '$TPL36/skills/espalier-stages/4-panel.md' && grep -qF 'drift_index' '$TPL36/skills/espalier-fix.md' \
   && grep -qF 'record_commits' '$TPL36/skills/espalier-stages/7-10-delivery.md' && grep -qF 'record_commits' '$TPL36/skills/espalier-fix.md' \
   && grep -qF 'stage85_drift' '$TPL36/skills/espalier-stages/7-10-delivery.md' \
   && grep -qF 'regression_verify' '$TPL36/skills/espalier-fix.md' && grep -qF 'backlink_all' '$TPL36/skills/espalier-fix.md' \
   && ! grep -qF 'parse-drift-blocks.py \"\$REV\"' '$TPL36/skills/espalier-fix.md' && ! grep -qF 'git worktree add --detach' '$TPL36/skills/espalier-fix.md' \
   && grep -qF -- '- Verify: \`. espalier/hooks/drift-helpers.sh && exit_gate' '$TPL36/skills/espalier-stages/3-coding.md' && grep -qF 'exit_gate espalier/changes/fix/{slug} {test files}' '$TPL36/skills/espalier-fix.md' \
   && grep -qF 'abuse test (tamper → rejected → store unchanged) for every' '$TPL36/skills/espalier-stages/3-coding.md' && grep -qF '4. The abuse test (tamper → rejected → store unchanged) for every' '$TPL36/skills/espalier-fix.md' \
   && ( for ph in 'gardener rota' 'Stage 3 Entry: Context Pack' 'Advance ONLY when EVERY record' 'Stage 5/6 (folded)' 'FIX ROUND {n}:' 'HANDOFF: true' 'Requirements Approval Gate'; do grep -qF -- \"\$ph\" '$TPL36/skills/espalier.md' || exit 1; done )"
assert "36c hook templates: the seven helpers + _gate_scope_line defined; the push hook's build ∥ lint section (serial sections gone; 3-way section kept); stats rows" \
  "( for fn in contract_gaps certificate_write record_commits drift_index stage85_drift backlink_all regression_verify _gate_scope_line _reg_last _backlink_one; do grep -q \"^\$fn()\" '$HTPL36/drift-helpers.sh' || exit 1; done ) \
   && grep -q '^gate_build_lint_section()' '$HTPL36/pre-push-gate.sh' && ! grep -q '^gate_build_section()' '$HTPL36/pre-push-gate.sh' && ! grep -q '^gate_lint_section()' '$HTPL36/pre-push-gate.sh' && grep -q '^gate_parallel_section()' '$HTPL36/pre-push-gate.sh' \
   && grep -qF 'contract phases: covered-at-Stage-3' '$HTPL36/espalier-stats.sh' && grep -qF 'session boundaries chosen' '$HTPL36/espalier-stats.sh'"

# 36d: fresh installs — checks 67-68 live; claude-only and all-platform totals.
TMP=$(mktemp -d -t smoke36.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
M36_OUT=$( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=claude --yes --force 2>&1 )
assert "36d fresh claude-only install: checks 67-68 pass, total $N_CLAUDE" \
  "echo \"\$M36_OUT\" | grep -qF '[67/$N_CLAUDE] OK   turn-economy-helpers' \
   && echo \"\$M36_OUT\" | grep -qF '[68/$N_CLAUDE] OK   contract-coverage' \
   && echo \"\$M36_OUT\" | grep -q 'Validation: $N_CLAUDE/$N_CLAUDE passed' \
   && grep -q '^contract_gaps()' '$TMP/espalier/hooks/drift-helpers.sh'"
M36_RERUN=$( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=all --yes --force 2>&1 )
assert "36e re-run with all platforms: total $N_ALL" "echo \"\$M36_RERUN\" | grep -q 'Validation: $N_ALL/$N_ALL passed'"
DETECT36=$(mktemp -t detect36.XXXX); DETECT36F=$(mktemp -t detect36f.XXXX)
awk '/^### Step 1: Preflight/{s=1} s && /^### Step 2/{exit} s' "$SCRIPT_DIR/../skills/espalier-migrate/SKILL.md" \
  | awk '/^```bash/{b=1; next} /^```/{b=0; next} b' > "$DETECT36"
{ cat "$DETECT36"; echo 'echo "FLAGS:$NEEDS_V0260_PATCH/$NEEDS_V0250_PATCH/$NEEDS_V0240_PATCH/$NEEDS_V0231_PATCH/$NEEDS_V0220_PATCH"'; } > "$DETECT36F"
assert "36f migrate-skill detection on a fresh install: floor v0.32.0, 'Already fully up to date'" \
  "[ -s '$DETECT36' ] && ( cd '$TMP' && bash '$DETECT36' 2>&1 | grep -q 'floor: NEEDS_V0320_PATCH' ) \
   && ( cd '$TMP' && bash '$DETECT36' 2>&1 | grep -q 'Already fully up to date' )"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# 36g-m: migration v0.25.1 → v0.26.0 on a REAL v0.25.1-shaped install — the
# v0.25.1 templates come from this repo's own history (tag v0.25.1; the
# release commit as fallback), so the anchored edits run against the byte-real
# text they were written for.
V0251_REF=""
for ref in v0.25.1 3050dfe; do
  if git -C "$SCRIPT_DIR/.." rev-parse -q --verify "$ref^{commit}" >/dev/null 2>&1; then V0251_REF="$ref"; break; fi
done
seed_v0251_install() {  # DIR — a v0.25.1-shaped install with stub LLM files
  local dir="$1" show
  show() { git -C "$SCRIPT_DIR/.." show "${V0251_REF}:$1"; }
  ( cd "$dir" && bash "$BOOTSTRAP" --copy-only --lang=typescript --plugin-dir="$PLUGIN_DIR" >/dev/null 2>&1 )
  mkdir -p "$dir/espalier/rules" "$dir/espalier/agents/modes" "$dir/espalier/wiki" "$dir/espalier/skills/espalier/stages" \
           "$dir/espalier/skills/espalier-coding" "$dir/espalier/skills/espalier-review" \
           "$dir/espalier/skills/espalier-testing" "$dir/espalier/skills/espalier-security"
  local f s sk h m
  for f in coding-standards development-process security-standards production-standards; do echo "# $f" > "$dir/espalier/rules/$f.md"; done
  printf -- '---\nname: espalier-review\ndescription: smoke\n---\n' > "$dir/espalier/skills/espalier-review/SKILL.md"
  for f in architecture data-models critical-paths external-services; do echo "# $f" > "$dir/espalier/wiki/$f.md"; done
  show skills/espalier-init/hook-templates/pre-push-gate.sh \
    | sed -e 's|{build_command}|true|g' -e 's|{lint_command}|true|g' -e 's|{test_command}|echo 3 passed|g' > "$dir/espalier/hooks/pre-push-gate.sh"
  printf '#!/bin/bash\nexit 0\n' > "$dir/espalier/hooks/check-layer-boundaries.sh"
  show skills/espalier-init/templates/agents/harness-coder.md    | sed 's/{project_name}/Smoke/g' > "$dir/espalier/agents/harness-coder.md"
  show skills/espalier-init/templates/agents/harness-reviewer.md | sed 's/{project_name}/Smoke/g' > "$dir/espalier/agents/harness-reviewer.md"
  show skills/espalier-init/templates/agents/harness-security.md | sed 's/{project_name}/Smoke/g' > "$dir/espalier/agents/harness-security.md"
  for sk in espalier-testing espalier-security espalier-coding; do
    show "skills/espalier-init/templates/skills/$sk.md" | sed -e 's/{project_name}/Smoke/g' -e 's/{project}/Smoke/g' > "$dir/espalier/skills/$sk/SKILL.md"
  done
  show skills/espalier-init/templates/agent.md | sed 's/{project_name}/Smoke/g' > "$dir/espalier/agent.md"
  show skills/espalier-init/templates/rules/engineering-structure.md > "$dir/espalier/rules/engineering-structure.md"
  show skills/espalier-init/templates/pipeline.md > "$dir/espalier/pipeline.md"
  show skills/espalier-init/templates/scout-prompts.md > "$dir/espalier/.scout-prompts.md"
  for sk in espalier espalier-fix espalier-requirements espalier-grill espalier-map espalier-audit espalier-ask espalier-simplify espalier-prune espalier-doctor; do
    mkdir -p "$dir/espalier/skills/$sk"; show "skills/espalier-init/templates/skills/$sk.md" > "$dir/espalier/skills/$sk/SKILL.md"
  done
  for s in 1-2-requirements 3-coding 4-panel 5-6-contract 7-10-delivery; do show "skills/espalier-init/templates/skills/espalier-stages/$s.md" > "$dir/espalier/skills/espalier/stages/$s.md"; done
  for m in fix-round simplification re-review repo-audit stage6-abuse-coverage; do show "skills/espalier-init/templates/agents/modes/$m.md" > "$dir/espalier/agents/modes/$m.md"; done
  for h in drift-helpers.sh maprun.py espalier-stats.sh; do show "skills/espalier-init/hook-templates/$h" > "$dir/espalier/hooks/$h"; done
  ( cd "$dir" && bash "$BOOTSTRAP" --wire-only --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=claude --yes --force >/dev/null 2>&1 || true )
  ( cd "$dir" && git add -A >/dev/null && git -c user.email=t@t -c user.name=t commit -qm v0251 >/dev/null )
}
if [ -z "$V0251_REF" ]; then
  skip "36g-m (no v0.25.1 ref in this clone — shallow checkout?)"
else
  TMP=$(mktemp -d -t smoke36m.XXXX)
  make_smoke_repo "$TMP"
  seed_v0251_install "$TMP"
  M260_DRY=$( cd "$TMP" && bash "$MIGRATE260" --dry-run --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  assert "36g dry-run lists the missing markers and creates nothing" \
    "echo \"\$M260_DRY\" | grep -q 'coder Verify in One Call section' && echo \"\$M260_DRY\" | grep -q 'drift-helpers.sh turn-economy helpers' \
     && echo \"\$M260_DRY\" | grep -q 'pre-push-gate.sh — build' \
     && ! grep -q '^contract_gaps()' '$TMP/espalier/hooks/drift-helpers.sh' && ! ls '$TMP'/espalier/*.pre-v0.26.bak >/dev/null 2>&1"
  assert "36h migrate-skill detection on the real v0.25.1 install BEFORE migration: floor v0.25.0, only v0.26.0 flagged" \
    "( cd '$TMP' && bash '$DETECT36F' 2>&1 | grep -q 'floor: NEEDS_V0250_PATCH' ) \
     && ( cd '$TMP' && bash '$DETECT36F' 2>&1 | grep -q 'FLAGS:yes/no/no/no/no' )"
  M260_OUT=$( cd "$TMP" && bash "$MIGRATE260" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  M260_RC=$?
  # The real chain continues with #37 (v0.27.0): the byte-identity asserts
  # below compare against the CURRENT templates, which #36 alone cannot reach.
  M270_CHAIN36=$( cd "$TMP" && bash "$SCRIPT_DIR/migrate-v0.26.0-to-v0.27.0.sh" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  M270_CHAIN36_RC=$?
  assert "36i0 chain: #37 applies after #36 on the real v0.25.1 install (exit 0; no skip records)" \
    "[ $M270_CHAIN36_RC -eq 0 ] && ! grep -qF 'v0.27.0-' '$TMP/espalier/.migrations-skipped' 2>/dev/null"
  M280_CHAIN36=$( cd "$TMP" && bash "$SCRIPT_DIR/migrate-v0.27.0-to-v0.28.0.sh" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  M280_CHAIN36_RC=$?
  assert "36i1 chain: #38 applies after #37 on the real v0.25.1 install (exit 0; no agent-body skip records — the seed's stub coding-standards skips by design)" \
    "[ $M280_CHAIN36_RC -eq 0 ] && ! grep -qE 'v0.28.0-(coder|reviewer)' '$TMP/espalier/.migrations-skipped' 2>/dev/null"
  # …and #39 (v0.28.1 trim): the seed's stub files skip-with-record by design;
  # every real agent body must take the trim (byte-identity below compares
  # against the CURRENT templates, which #38 alone cannot reach).
  M281_CHAIN36=$( cd "$TMP" && bash "$SCRIPT_DIR/migrate-v0.28.0-to-v0.28.1.sh" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  M281_CHAIN36_RC=$?
  assert "36i2 chain: #39 applies after #38 on the same install (exit 0; no agent-body skip records)" \
    "[ $M281_CHAIN36_RC -eq 0 ] && ! grep -qE 'v0.28.1-trim-espalier/agents/harness-(coder|reviewer|security)' '$TMP/espalier/.migrations-skipped' 2>/dev/null"
  # …and #40 (v0.29.0 PR split): it refreshes the stage, router and fix-lane
  # files and edits the agent bodies, so the CURRENT templates are out of
  # reach without it. The seed's stub rule files may skip-with-record.
  M290_CHAIN36=$( cd "$TMP" && bash "$SCRIPT_DIR/migrate-v0.28.1-to-v0.29.0.sh" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  M290_CHAIN36_RC=$?
  assert "36i9 chain: #40 applies after #39 on the same install (exit 0; no agent-body skip records)" \
    "[ $M290_CHAIN36_RC -eq 0 ] && ! grep -qE 'v0.29.0-(coder|reviewer)' '$TMP/espalier/.migrations-skipped' 2>/dev/null"
  # …and #41 (v0.30.0 simple lane + outside install): it refreshes the routers,
  # pipeline.md, espalier-pr.sh and drift-helpers.sh and adds stages/simple.md,
  # espalier-outside.sh and the espalier-repot skill, so the CURRENT templates
  # are out of reach without it. The seed's stub coder body may skip-with-record.
  M300_CHAIN36=$( cd "$TMP" && bash "$SCRIPT_DIR/migrate-v0.29.0-to-v0.30.0.sh" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  M300_CHAIN36_RC=$?
  assert "36i10 chain: #41 applies after #40 on the same install (exit 0; the simple stage file and the outside hook land)" \
    "[ $M300_CHAIN36_RC -eq 0 ] && [ -f '$TMP/espalier/skills/espalier/stages/simple.md' ] && [ -x '$TMP/espalier/hooks/espalier-outside.sh' ] && [ -f '$TMP/espalier/skills/espalier-repot/SKILL.md' ]"
  # …and #42 (v0.31.0 local verification): it refreshes pipeline.md, the
  # router, five stage files, the fix SKILL, drift-helpers.sh and
  # .scout-prompts.md, adds run_typecheck to a real gate, and writes the two
  # opt-in stage keys — the CURRENT templates are out of reach without it.
  M310_CHAIN36=$( cd "$TMP" && bash "$SCRIPT_DIR/migrate-v0.30.0-to-v0.31.0.sh" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  M310_CHAIN36_RC=$?
  assert "36i11 chain: #42 applies after #41 on the same install (exit 0; full_gate lands, both opt-in keys written off, no skip record)" \
    "[ $M310_CHAIN36_RC -eq 0 ] && grep -q '^full_gate()' '$TMP/espalier/hooks/drift-helpers.sh' && grep -qx 'ci-verify: off' '$TMP/espalier/.espalier-config' && grep -qx 'deploy-verify: off' '$TMP/espalier/.espalier-config' && ! grep -qF 'v0.31.0-' '$TMP/espalier/.migrations-skipped' 2>/dev/null"
  # …and #43 (v0.32.0 quick lane + triage): the router, pipeline.md and
  # drift-helpers.sh it refreshes are the CURRENT templates, and
  # stages/triage.md + stages/quick.md are what validation check 74 reads.
  M320_CHAIN36=$( cd "$TMP" && bash "$SCRIPT_DIR/migrate-v0.31.0-to-v0.32.0.sh" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 ); M320_CHAIN36_RC=$?
  assert "36i11t chain: #43 applies after #42 on the same install (exit 0; stages/triage.md and stages/quick.md land, a triage key is present, no skip record)" \
    "[ $M320_CHAIN36_RC -eq 0 ] && [ -f '$TMP/espalier/skills/espalier/stages/triage.md' ] && [ -f '$TMP/espalier/skills/espalier/stages/quick.md' ] && grep -q '^triage: ' '$TMP/espalier/.espalier-config' && ! grep -qF 'v0.32.0-' '$TMP/espalier/.migrations-skipped' 2>/dev/null"
  ext36() { sed -e 's/{project_name}/Smoke/g' -e 's/{project}/Smoke/g' "$1"; }
  assert "36i apply on a real v0.25.1 install: exit 0, no skip records, every anchored file byte-identical to its template, pure copies refreshed with backups, the push hook concurrent and parseable with its commands intact" \
    "[ $M260_RC -eq 0 ] \
     && ! grep -qF 'v0.26.0-' '$TMP/espalier/.migrations-skipped' 2>/dev/null \
     && diff <(ext36 '$TPL36/agents/harness-coder.md') '$TMP/espalier/agents/harness-coder.md' >/dev/null \
     && diff <(ext36 '$TPL36/agents/harness-security.md') '$TMP/espalier/agents/harness-security.md' >/dev/null \
     && diff <(ext36 '$TPL36/skills/espalier-testing.md') '$TMP/espalier/skills/espalier-testing/SKILL.md' >/dev/null \
     && diff <(ext36 '$TPL36/skills/espalier-security.md') '$TMP/espalier/skills/espalier-security/SKILL.md' >/dev/null \
     && diff <(ext36 '$TPL36/skills/espalier-coding.md') '$TMP/espalier/skills/espalier-coding/SKILL.md' >/dev/null \
     && cmp -s '$TPL36/skills/espalier.md' '$TMP/espalier/skills/espalier/SKILL.md' \
     && cmp -s '$TPL36/skills/espalier-stages/5-6-contract.md' '$TMP/espalier/skills/espalier/stages/5-6-contract.md' \
     && cmp -s '$TPL36/agents/modes/stage6-abuse-coverage.md' '$TMP/espalier/agents/modes/stage6-abuse-coverage.md' \
     && cmp -s '$TPL36/skills/espalier-fix.md' '$TMP/espalier/skills/espalier-fix/SKILL.md' \
     && cmp -s '$TPL36/pipeline.md' '$TMP/espalier/pipeline.md' \
     && cmp -s '$HTPL36/drift-helpers.sh' '$TMP/espalier/hooks/drift-helpers.sh' \
     && cmp -s '$HTPL36/espalier-stats.sh' '$TMP/espalier/hooks/espalier-stats.sh' \
     && [ -f '$TMP/espalier/skills/espalier/SKILL.md.pre-v0.26.bak' ] && [ -f '$TMP/espalier/agents/harness-coder.md.pre-v0.26.bak' ] \
     && [ -f '$TMP/espalier/hooks/pre-push-gate.sh.pre-v0.26.bak' ] \
     && grep -q '^gate_build_lint_section()' '$TMP/espalier/hooks/pre-push-gate.sh' && ! grep -q '^gate_build_section()' '$TMP/espalier/hooks/pre-push-gate.sh' && ! grep -q '^gate_lint_section()' '$TMP/espalier/hooks/pre-push-gate.sh' \
     && grep -qxF '  echo 3 passed' '$TMP/espalier/hooks/pre-push-gate.sh' && bash -n '$TMP/espalier/hooks/pre-push-gate.sh' \
     && diff <(sed -e 's|{build_command}|true|g' -e 's|{lint_command}|true|g' -e 's|{typecheck_command}|true  # no typecheck command discovered — set it here (see /espalier-migrate, v0.31.0)|g' -e 's|{test_command}|echo 3 passed|g' '$HTPL36/pre-push-gate.sh') '$TMP/espalier/hooks/pre-push-gate.sh' >/dev/null"
  M260_RERUN=$( cd "$TMP" && bash "$MIGRATE260" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  assert "36j re-run is a no-op" "echo \"\$M260_RERUN\" | grep -qi 'nothing to do'"
  assert "36k validate-only passes on the migrated install (checks 67-68 live, claude-only total $N_CLAUDE)" \
    "( cd '$TMP' && bash '$BOOTSTRAP' --validate-only --plugin-dir='$PLUGIN_DIR' 2>&1 | grep -q 'Validation: $N_CLAUDE/$N_CLAUDE passed' )"
  assert "36l migrate-skill detection on the migrated (chained) install: floor v0.32.0, 'Already fully up to date'" \
    "( cd '$TMP' && bash '$DETECT36' 2>&1 | grep -q 'floor: NEEDS_V0320_PATCH' ) \
     && ( cd '$TMP' && bash '$DETECT36' 2>&1 | grep -q 'Already fully up to date' )"
  [ "$KEEP" != "yes" ] && rm -rf "$TMP"
fi
rm -f "$DETECT36" "$DETECT36F"

# 36m-n: customised agent files (the simulate_llm_writes stubs, stripped of
# their v0.26 marker lines) — anchored edits skip-with-record, everything
# else lands, exit 0, re-run no-op.
TMP=$(mktemp -d -t smoke36s.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=claude --yes --force >/dev/null 2>&1 )
( cd "$TMP" \
  && grep -v 'Abuse test, now\|Verify in One Call' espalier/agents/harness-coder.md > a.tmp && mv a.tmp espalier/agents/harness-coder.md \
  && grep -v 'covered_by' espalier/agents/harness-security.md > s.tmp && mv s.tmp espalier/agents/harness-security.md )
M260_SKIP=$( cd "$TMP" && bash "$MIGRATE260" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
M260_SKIP_RC=$?
assert "36m apply on stub agent files: anchored edits skip-with-record (v0.26.0-* labels; the Verify section lands — its Handoff anchor is in the stub), the stub push hook (no run_build) left alone, exit 0" \
  "[ $M260_SKIP_RC -eq 0 ] \
   && ! grep -qF 'v0.26.0-coder-verify-one-call' '$TMP/espalier/.migrations-skipped' && grep -qF '## Verify in One Call' '$TMP/espalier/agents/harness-coder.md' \
   && grep -qF 'v0.26.0-coder-abuse-now' '$TMP/espalier/.migrations-skipped' \
   && grep -qF 'v0.26.0-security-contract-covered-by' '$TMP/espalier/.migrations-skipped' \
   && ! grep -qF 'v0.26.0-gate-build-lint-overlap' '$TMP/espalier/.migrations-skipped' \
   && ! ls '$TMP'/espalier/skills/espalier/SKILL.md.pre-v0.26.bak >/dev/null 2>&1"
M260_SKIP2=$( cd "$TMP" && bash "$MIGRATE260" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
assert "36n re-run after skip-with-record is a no-op" "echo \"\$M260_SKIP2\" | grep -qi 'nothing to do'"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# ─── Test 37: v0.27.0 finding the unknowns — templates + install + migration ──
echo "Test 37: v0.27.0 finding the unknowns (templates + install + migration)"
MIGRATE270="$SCRIPT_DIR/migrate-v0.26.0-to-v0.27.0.sh"
TPL37="$SCRIPT_DIR/../skills/espalier-init/templates"
HTPL37="$SCRIPT_DIR/../skills/espalier-init/hook-templates"

# 37a-c: templates carry the markers (the contract stays frozen: the coder
# never edits requirements.md; every resolution is the human's).
assert "37a coder / reviewer / security templates: Territory vs Contract (Deviations block, BLOCKED sentinel, References, hygiene list, You Must NOT); Deviation Review step 9 + section + You Must NOT; auditor step 5" \
  "grep -qF '## Territory vs Contract: Deviations' '$TPL37/agents/harness-coder.md' \
   && grep -qF -- '- BLOCKED-ON-REQUIREMENT: {criterion' '$TPL37/agents/harness-coder.md' \
   && grep -qF '### Deviations' '$TPL37/agents/harness-coder.md' \
   && grep -qF '\`### Test Scope Signal\`, \`### Deviations\` — is' '$TPL37/agents/harness-coder.md' \
   && grep -qF -- '- Edit requirements.md, or build past a criterion the code contradicts' '$TPL37/agents/harness-coder.md' \
   && grep -qF '**References.** The pack' '$TPL37/agents/harness-coder.md' \
   && grep -qF '9. Run the **Deviation Review** (see section below)' '$TPL37/agents/harness-reviewer.md' \
   && grep -qF '10. Produce findings in the required format' '$TPL37/agents/harness-reviewer.md' \
   && grep -qF '## Deviation Review (every round)' '$TPL37/agents/harness-reviewer.md' \
   && [ \"\$(grep -c '\\[deviation\\]' '$TPL37/agents/harness-reviewer.md')\" -ge 3 ] \
   && grep -qF -- '- Accept a departure from an acceptance criterion that is unlogged or not' '$TPL37/agents/harness-reviewer.md' \
   && grep -qF '5. **Read \`### Deviations\` in coding-report.md.**' '$TPL37/agents/harness-security.md'"
assert "37b router + stage files + pipeline + fix / grill / requirements SKILLs: BLOCKED protocol at both exit gates, RESOLUTION line, deviations_list at both Stage 4 PASSes, delivery_brief + quiz, References pack line, gate order, familiarity + Step 1.6 + shown candidates + approach undecided, ## References; historical markers still resolve" \
  "grep -qF 'BLOCKED-ON-REQUIREMENT' '$TPL37/skills/espalier-stages/3-coding.md' && grep -qF 'BLOCKED-ON-REQUIREMENT' '$TPL37/skills/espalier-fix.md' && grep -qF 'BLOCKED-ON-REQUIREMENT' '$TPL37/pipeline.md' \
   && grep -qF 'open_question_append' '$TPL37/skills/espalier-stages/3-coding.md' && grep -qF 'open_question_append' '$TPL37/skills/espalier-fix.md' \
   && grep -qF 'RESOLUTION:' '$TPL37/skills/espalier-stages/3-coding.md' && grep -qF 'RESOLUTION:' '$TPL37/skills/espalier-fix.md' \
   && grep -qF 'deviations_list' '$TPL37/skills/espalier-stages/4-panel.md' && grep -qF 'deviations_list' '$TPL37/skills/espalier-fix.md' && grep -qF 'deviations_list' '$TPL37/pipeline.md' \
   && grep -qF 'DEVIATIONS:' '$TPL37/skills/espalier-stages/4-panel.md' \
   && grep -qF 'delivery_brief' '$TPL37/skills/espalier-stages/7-10-delivery.md' && grep -qF 'delivery_brief' '$TPL37/skills/espalier-fix.md' && grep -qF 'delivery_brief' '$TPL37/skills/espalier.md' && grep -qF 'delivery_brief' '$TPL37/pipeline.md' \
   && grep -qF 'quiz you on this change' '$TPL37/skills/espalier-stages/7-10-delivery.md' \
   && grep -qF 'Settled for next time' '$TPL37/skills/espalier.md' && grep -qF 'Settled for next time' '$TPL37/skills/espalier-fix.md' \
   && grep -qF -- '- References: {requirements.md' '$TPL37/skills/espalier-stages/3-coding.md' \
   && grep -qF 'the decisions most likely to change first' '$TPL37/skills/espalier-stages/1-2-requirements.md' \
   && grep -qF '| \`familiarity\` |' '$TPL37/skills/espalier-grill.md' && grep -qF '### Step 1.6' '$TPL37/skills/espalier-grill.md' \
   && grep -qF 'the list is NOT private' '$TPL37/skills/espalier-grill.md' && grep -qF 'approach undecided' '$TPL37/skills/espalier-grill.md' \
   && grep -qF '### References (when the requester named a model)' '$TPL37/skills/espalier-requirements.md' && grep -qF 'familiarity: low' '$TPL37/skills/espalier-requirements.md' \
   && ( for ph in 'gardener rota' 'Stage 3 Entry: Context Pack' 'Advance ONLY when EVERY record' 'Stage 5/6 (folded)' 'FIX ROUND {n}:' 'HANDOFF: true' 'Requirements Approval Gate' 'Session-Boundary'; do grep -qF -- \"\$ph\" '$TPL37/skills/espalier.md' || exit 1; done ) \
   && ( for ph in 'contract_gaps' 'certificate_write' 'regression_verify' 'backlink_all' 'contract covered at Stage 3'; do grep -qF -- \"\$ph\" '$TPL37/skills/espalier-fix.md' || exit 1; done )"
assert "37c hook templates: the three helpers + _md_section defined; req_shape_check knows References; stats deviations row" \
  "( for fn in deviations_list open_question_append delivery_brief _md_section; do grep -q \"^\$fn()\" '$HTPL37/drift-helpers.sh' || exit 1; done ) \
   && grep -qF '|references|' '$HTPL37/drift-helpers.sh' \
   && grep -qF 'changes-with-logged-deviations' '$HTPL37/espalier-stats.sh'"

# 37d-f: fresh installs — check 69 live; claude-only and all-platform totals; detection floor.
TMP=$(mktemp -d -t smoke37.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
M37_OUT=$( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=claude --yes --force 2>&1 )
assert "37d fresh claude-only install: check 69 passes, total $N_CLAUDE" \
  "echo \"\$M37_OUT\" | grep -qF '[69/$N_CLAUDE] OK   unknowns-channel' \
   && echo \"\$M37_OUT\" | grep -q 'Validation: $N_CLAUDE/$N_CLAUDE passed' \
   && grep -q '^delivery_brief()' '$TMP/espalier/hooks/drift-helpers.sh'"
M37_RERUN=$( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=all --yes --force 2>&1 )
assert "37e re-run with all platforms: total $N_ALL" "echo \"\$M37_RERUN\" | grep -q 'Validation: $N_ALL/$N_ALL passed'"
DETECT37=$(mktemp -t detect37.XXXX); DETECT37F=$(mktemp -t detect37f.XXXX)
awk '/^### Step 1: Preflight/{s=1} s && /^### Step 2/{exit} s' "$SCRIPT_DIR/../skills/espalier-migrate/SKILL.md" \
  | awk '/^```bash/{b=1; next} /^```/{b=0; next} b' > "$DETECT37"
{ cat "$DETECT37"; echo 'echo "FLAGS:$NEEDS_V0270_PATCH/$NEEDS_V0260_PATCH/$NEEDS_V0250_PATCH/$NEEDS_V0240_PATCH/$NEEDS_V0231_PATCH"'; } > "$DETECT37F"
assert "37f migrate-skill detection on a fresh install: floor v0.32.0, 'Already fully up to date'" \
  "[ -s '$DETECT37' ] && ( cd '$TMP' && bash '$DETECT37' 2>&1 | grep -q 'floor: NEEDS_V0320_PATCH' ) \
   && ( cd '$TMP' && bash '$DETECT37' 2>&1 | grep -q 'Already fully up to date' )"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# 37g-l: migration v0.26.0 → v0.27.0 on a REAL v0.26.0-shaped install — the
# v0.26.0 templates come from this repo's own history (tag v0.26.0; the
# release commit as fallback), so the anchored edits run against the byte-real
# text they were written for.
V0260_REF=""
for ref in v0.26.0 ba32141; do
  if git -C "$SCRIPT_DIR/.." rev-parse -q --verify "$ref^{commit}" >/dev/null 2>&1; then V0260_REF="$ref"; break; fi
done
seed_v0260_install() {  # DIR — a v0.26.0-shaped install with stub LLM files
  local dir="$1" show
  show() { git -C "$SCRIPT_DIR/.." show "${V0260_REF}:$1"; }
  ( cd "$dir" && bash "$BOOTSTRAP" --copy-only --lang=typescript --plugin-dir="$PLUGIN_DIR" >/dev/null 2>&1 )
  mkdir -p "$dir/espalier/rules" "$dir/espalier/agents/modes" "$dir/espalier/wiki" "$dir/espalier/skills/espalier/stages" \
           "$dir/espalier/skills/espalier-coding" "$dir/espalier/skills/espalier-review" \
           "$dir/espalier/skills/espalier-testing" "$dir/espalier/skills/espalier-security"
  local f s sk h m
  for f in coding-standards development-process security-standards production-standards; do echo "# $f" > "$dir/espalier/rules/$f.md"; done
  printf -- '---\nname: espalier-review\ndescription: smoke\n---\n' > "$dir/espalier/skills/espalier-review/SKILL.md"
  for f in architecture data-models critical-paths external-services; do echo "# $f" > "$dir/espalier/wiki/$f.md"; done
  show skills/espalier-init/hook-templates/pre-push-gate.sh \
    | sed -e 's|{build_command}|true|g' -e 's|{lint_command}|true|g' -e 's|{test_command}|echo 3 passed|g' > "$dir/espalier/hooks/pre-push-gate.sh"
  printf '#!/bin/bash\nexit 0\n' > "$dir/espalier/hooks/check-layer-boundaries.sh"
  show skills/espalier-init/templates/agents/harness-coder.md    | sed 's/{project_name}/Smoke/g' > "$dir/espalier/agents/harness-coder.md"
  show skills/espalier-init/templates/agents/harness-reviewer.md | sed 's/{project_name}/Smoke/g' > "$dir/espalier/agents/harness-reviewer.md"
  show skills/espalier-init/templates/agents/harness-security.md | sed 's/{project_name}/Smoke/g' > "$dir/espalier/agents/harness-security.md"
  for sk in espalier-testing espalier-security espalier-coding; do
    show "skills/espalier-init/templates/skills/$sk.md" | sed -e 's/{project_name}/Smoke/g' -e 's/{project}/Smoke/g' > "$dir/espalier/skills/$sk/SKILL.md"
  done
  show skills/espalier-init/templates/agent.md | sed 's/{project_name}/Smoke/g' > "$dir/espalier/agent.md"
  show skills/espalier-init/templates/rules/engineering-structure.md > "$dir/espalier/rules/engineering-structure.md"
  show skills/espalier-init/templates/pipeline.md > "$dir/espalier/pipeline.md"
  show skills/espalier-init/templates/scout-prompts.md > "$dir/espalier/.scout-prompts.md"
  for sk in espalier espalier-fix espalier-requirements espalier-grill espalier-map espalier-audit espalier-ask espalier-simplify espalier-prune espalier-doctor; do
    mkdir -p "$dir/espalier/skills/$sk"; show "skills/espalier-init/templates/skills/$sk.md" > "$dir/espalier/skills/$sk/SKILL.md"
  done
  for s in 1-2-requirements 3-coding 4-panel 5-6-contract 7-10-delivery; do show "skills/espalier-init/templates/skills/espalier-stages/$s.md" > "$dir/espalier/skills/espalier/stages/$s.md"; done
  for m in fix-round simplification re-review repo-audit stage6-abuse-coverage; do show "skills/espalier-init/templates/agents/modes/$m.md" > "$dir/espalier/agents/modes/$m.md"; done
  for h in drift-helpers.sh maprun.py espalier-stats.sh; do show "skills/espalier-init/hook-templates/$h" > "$dir/espalier/hooks/$h"; done
  ( cd "$dir" && bash "$BOOTSTRAP" --wire-only --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=claude --yes --force >/dev/null 2>&1 || true )
  ( cd "$dir" && git add -A >/dev/null && git -c user.email=t@t -c user.name=t commit -qm v0260 >/dev/null )
}
if [ -z "$V0260_REF" ]; then
  skip "37g-l (no v0.26.0 ref in this clone — shallow checkout?)"
else
  TMP=$(mktemp -d -t smoke37m.XXXX)
  make_smoke_repo "$TMP"
  seed_v0260_install "$TMP"
  M270_DRY=$( cd "$TMP" && bash "$MIGRATE270" --dry-run --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  assert "37g dry-run lists the missing markers and creates nothing" \
    "echo \"\$M270_DRY\" | grep -q 'coder Territory vs Contract section' && echo \"\$M270_DRY\" | grep -q 'drift-helpers.sh unknowns helpers' \
     && echo \"\$M270_DRY\" | grep -q 'reviewer Deviation Review section' && echo \"\$M270_DRY\" | grep -q 'espalier-grill SKILL' \
     && ! grep -q '^delivery_brief()' '$TMP/espalier/hooks/drift-helpers.sh' && ! ls '$TMP'/espalier/*.pre-v0.27.bak >/dev/null 2>&1"
  assert "37h migrate-skill detection on the real v0.26.0 install BEFORE migration: floor v0.26.0, only v0.27.0 flagged" \
    "( cd '$TMP' && bash '$DETECT37F' 2>&1 | grep -q 'floor: NEEDS_V0260_PATCH' ) \
     && ( cd '$TMP' && bash '$DETECT37F' 2>&1 | grep -q 'FLAGS:yes/no/no/no/no' )"
  M270_OUT=$( cd "$TMP" && bash "$MIGRATE270" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  M270_RC=$?
  # The real chain continues with #38 (v0.28.0) before the byte-identity
  # assert below, which compares against the CURRENT templates.
  M280_CHAIN37=$( cd "$TMP" && bash "$SCRIPT_DIR/migrate-v0.27.0-to-v0.28.0.sh" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  M280_CHAIN37_RC=$?
  assert "37i0 chain: #38 applies after #37 on the real v0.26.0 install (exit 0; no agent-body skip records)" \
    "[ $M280_CHAIN37_RC -eq 0 ] && ! grep -qE 'v0.28.0-(coder|reviewer)' '$TMP/espalier/.migrations-skipped' 2>/dev/null"
  # …and #39 (v0.28.1 trim): the seed's stub files skip-with-record by design;
  # every real agent body must take the trim (byte-identity below compares
  # against the CURRENT templates, which #38 alone cannot reach).
  M281_CHAIN37=$( cd "$TMP" && bash "$SCRIPT_DIR/migrate-v0.28.0-to-v0.28.1.sh" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  M281_CHAIN37_RC=$?
  assert "37i0b chain: #39 applies after #38 on the same install (exit 0; no agent-body skip records)" \
    "[ $M281_CHAIN37_RC -eq 0 ] && ! grep -qE 'v0.28.1-trim-espalier/agents/harness-(coder|reviewer|security)' '$TMP/espalier/.migrations-skipped' 2>/dev/null"
  # …and #40 (v0.29.0 PR split): it refreshes the stage, router and fix-lane
  # files and edits the agent bodies, so the CURRENT templates are out of
  # reach without it. The seed's stub rule files may skip-with-record.
  M290_CHAIN37=$( cd "$TMP" && bash "$SCRIPT_DIR/migrate-v0.28.1-to-v0.29.0.sh" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  M290_CHAIN37_RC=$?
  assert "37i9 chain: #40 applies after #39 on the same install (exit 0; no agent-body skip records)" \
    "[ $M290_CHAIN37_RC -eq 0 ] && ! grep -qE 'v0.29.0-(coder|reviewer)' '$TMP/espalier/.migrations-skipped' 2>/dev/null"
  # …and #41 (v0.30.0 simple lane + outside install): it refreshes the routers,
  # pipeline.md, espalier-pr.sh and drift-helpers.sh and adds stages/simple.md,
  # espalier-outside.sh and the espalier-repot skill, so the CURRENT templates
  # are out of reach without it. The seed's stub coder body may skip-with-record.
  M300_CHAIN37=$( cd "$TMP" && bash "$SCRIPT_DIR/migrate-v0.29.0-to-v0.30.0.sh" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  M300_CHAIN37_RC=$?
  assert "37i10 chain: #41 applies after #40 on the same install (exit 0; the simple stage file and the outside hook land)" \
    "[ $M300_CHAIN37_RC -eq 0 ] && [ -f '$TMP/espalier/skills/espalier/stages/simple.md' ] && [ -x '$TMP/espalier/hooks/espalier-outside.sh' ] && [ -f '$TMP/espalier/skills/espalier-repot/SKILL.md' ]"
  # …and #42 (v0.31.0 local verification): it refreshes pipeline.md, the
  # router, five stage files, the fix SKILL, drift-helpers.sh and
  # .scout-prompts.md, adds run_typecheck to a real gate, and writes the two
  # opt-in stage keys — the CURRENT templates are out of reach without it.
  M310_CHAIN37=$( cd "$TMP" && bash "$SCRIPT_DIR/migrate-v0.30.0-to-v0.31.0.sh" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  M310_CHAIN37_RC=$?
  assert "37i11 chain: #42 applies after #41 on the same install (exit 0; full_gate lands, both opt-in keys written off, no skip record)" \
    "[ $M310_CHAIN37_RC -eq 0 ] && grep -q '^full_gate()' '$TMP/espalier/hooks/drift-helpers.sh' && grep -qx 'ci-verify: off' '$TMP/espalier/.espalier-config' && grep -qx 'deploy-verify: off' '$TMP/espalier/.espalier-config' && ! grep -qF 'v0.31.0-' '$TMP/espalier/.migrations-skipped' 2>/dev/null"
  # …and #43 (v0.32.0 quick lane + triage): the router, pipeline.md and
  # drift-helpers.sh it refreshes are the CURRENT templates, and
  # stages/triage.md + stages/quick.md are what validation check 74 reads.
  M320_CHAIN37=$( cd "$TMP" && bash "$SCRIPT_DIR/migrate-v0.31.0-to-v0.32.0.sh" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 ); M320_CHAIN37_RC=$?
  assert "37i11t chain: #43 applies after #42 on the same install (exit 0; stages/triage.md and stages/quick.md land, a triage key is present, no skip record)" \
    "[ $M320_CHAIN37_RC -eq 0 ] && [ -f '$TMP/espalier/skills/espalier/stages/triage.md' ] && [ -f '$TMP/espalier/skills/espalier/stages/quick.md' ] && grep -q '^triage: ' '$TMP/espalier/.espalier-config' && ! grep -qF 'v0.32.0-' '$TMP/espalier/.migrations-skipped' 2>/dev/null"
  ext37() { sed -e 's/{project_name}/Smoke/g' -e 's/{project}/Smoke/g' "$1"; }
  assert "37i apply on a real v0.26.0 install: exit 0, no skip records, the three agent bodies byte-identical to their templates, pure copies refreshed with backups, the push hook and the LLM-written skills untouched" \
    "[ $M270_RC -eq 0 ] \
     && ! grep -qF 'v0.27.0-' '$TMP/espalier/.migrations-skipped' 2>/dev/null \
     && diff <(ext37 '$TPL37/agents/harness-coder.md') '$TMP/espalier/agents/harness-coder.md' >/dev/null \
     && diff <(ext37 '$TPL37/agents/harness-reviewer.md') '$TMP/espalier/agents/harness-reviewer.md' >/dev/null \
     && diff <(ext37 '$TPL37/agents/harness-security.md') '$TMP/espalier/agents/harness-security.md' >/dev/null \
     && cmp -s '$TPL37/skills/espalier.md' '$TMP/espalier/skills/espalier/SKILL.md' \
     && cmp -s '$TPL37/skills/espalier-stages/3-coding.md' '$TMP/espalier/skills/espalier/stages/3-coding.md' \
     && cmp -s '$TPL37/skills/espalier-stages/7-10-delivery.md' '$TMP/espalier/skills/espalier/stages/7-10-delivery.md' \
     && cmp -s '$TPL37/skills/espalier-fix.md' '$TMP/espalier/skills/espalier-fix/SKILL.md' \
     && cmp -s '$TPL37/skills/espalier-grill.md' '$TMP/espalier/skills/espalier-grill/SKILL.md' \
     && cmp -s '$TPL37/skills/espalier-requirements.md' '$TMP/espalier/skills/espalier-requirements/SKILL.md' \
     && cmp -s '$TPL37/pipeline.md' '$TMP/espalier/pipeline.md' \
     && cmp -s '$HTPL37/drift-helpers.sh' '$TMP/espalier/hooks/drift-helpers.sh' \
     && cmp -s '$HTPL37/espalier-stats.sh' '$TMP/espalier/hooks/espalier-stats.sh' \
     && [ -f '$TMP/espalier/skills/espalier/SKILL.md.pre-v0.27.bak' ] && [ -f '$TMP/espalier/agents/harness-coder.md.pre-v0.27.bak' ] \
     && [ -f '$TMP/espalier/agents/harness-reviewer.md.pre-v0.27.bak' ] && [ -f '$TMP/espalier/agents/harness-security.md.pre-v0.27.bak' ] \
     && ! ls '$TMP'/espalier/hooks/pre-push-gate.sh.pre-v0.27.bak >/dev/null 2>&1 \
     && ! ls '$TMP'/espalier/skills/espalier-testing/SKILL.md.pre-v0.27.bak >/dev/null 2>&1 \
     && diff <(ext37 '$TPL37/skills/espalier-testing.md') '$TMP/espalier/skills/espalier-testing/SKILL.md' >/dev/null"
  M270_RERUN=$( cd "$TMP" && bash "$MIGRATE270" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  assert "37j re-run is a no-op" "echo \"\$M270_RERUN\" | grep -qi 'nothing to do'"
  assert "37k validate-only passes on the migrated install (check 69 live, claude-only total $N_CLAUDE)" \
    "( cd '$TMP' && bash '$BOOTSTRAP' --validate-only --plugin-dir='$PLUGIN_DIR' 2>&1 | grep -q 'Validation: $N_CLAUDE/$N_CLAUDE passed' )"
  assert "37l migrate-skill detection on the migrated install: floor v0.32.0, 'Already fully up to date'" \
    "( cd '$TMP' && bash '$DETECT37' 2>&1 | grep -q 'floor: NEEDS_V0320_PATCH' ) \
     && ( cd '$TMP' && bash '$DETECT37' 2>&1 | grep -q 'Already fully up to date' )"
  [ "$KEEP" != "yes" ] && rm -rf "$TMP"
fi
rm -f "$DETECT37" "$DETECT37F"

# 37m-n: customised agent files (the simulate_llm_writes stubs, stripped of
# their v0.27 marker lines) — anchored edits skip-with-record where the
# anchor is gone, land where it is (the coder's Handoff heading is in the
# stub), everything else lands, exit 0, re-run no-op.
TMP=$(mktemp -d -t smoke37s.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=claude --yes --force >/dev/null 2>&1 )
( cd "$TMP" \
  && grep -v '### Deviations\|BLOCKED-ON-REQUIREMENT' espalier/agents/harness-coder.md > a.tmp && mv a.tmp espalier/agents/harness-coder.md \
  && grep -v '\[deviation\]' espalier/agents/harness-reviewer.md > r.tmp && mv r.tmp espalier/agents/harness-reviewer.md \
  && grep -v '### Deviations' espalier/agents/harness-security.md > s.tmp && mv s.tmp espalier/agents/harness-security.md )
M270_SKIP=$( cd "$TMP" && bash "$MIGRATE270" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
M270_SKIP_RC=$?
assert "37m apply on stub agent files: the coder's Territory section lands (Handoff anchor present), the hygiene / must-not / reviewer / security edits skip-with-record (v0.27.0-* labels), no router backup (already current), exit 0" \
  "[ $M270_SKIP_RC -eq 0 ] \
   && ! grep -qF 'v0.27.0-coder-territory' '$TMP/espalier/.migrations-skipped' && grep -qF '## Territory vs Contract: Deviations' '$TMP/espalier/agents/harness-coder.md' \
   && grep -qF 'v0.27.0-coder-hygiene-deviations' '$TMP/espalier/.migrations-skipped' \
   && grep -qF 'v0.27.0-coder-must-not-contract' '$TMP/espalier/.migrations-skipped' \
   && grep -qF 'v0.27.0-reviewer-deviation-review' '$TMP/espalier/.migrations-skipped' \
   && grep -qF 'v0.27.0-security-deviation-step' '$TMP/espalier/.migrations-skipped' \
   && ! ls '$TMP'/espalier/skills/espalier/SKILL.md.pre-v0.27.bak >/dev/null 2>&1"
M270_SKIP2=$( cd "$TMP" && bash "$MIGRATE270" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
assert "37n re-run after skip-with-record is a no-op" "echo \"\$M270_SKIP2\" | grep -qi 'nothing to do'"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# ─── Test 38: v0.28.0 ceiling ledger — templates + install + migration ────────
echo "Test 38: v0.28.0 ceiling ledger (templates + install + migration)"
MIGRATE280="$SCRIPT_DIR/migrate-v0.27.0-to-v0.28.0.sh"
TPL38="$SCRIPT_DIR/../skills/espalier-init/templates"
HTPL38="$SCRIPT_DIR/../skills/espalier-init/hook-templates"

# 38a-c: templates carry the markers (every new finding is advisory P3;
# no gate, sentinel, cap, or rubric changes).
assert "38a coder / reviewer / coding-standards templates: rung-4 lookup line, Mark a real corner (the ceiling: shape), calibration floor clause, fix-placement clause; shrink: tag + Ceiling markers rows (P3); the standards comment case" \
  "grep -qF 'espalier/skills/espalier-coding/references/platform-native.md' '$TPL38/agents/harness-coder.md' \
   && grep -qF 'not reading for every task.' '$TPL38/agents/harness-coder.md' \
   && grep -qF '**Mark a real corner.**' '$TPL38/agents/harness-coder.md' \
   && grep -qF '# ceiling: global lock; per-account locks when contention shows in p95' '$TPL38/agents/harness-coder.md' \
   && grep -qF 'so the reviewer confirms it instead of hunting for it.' '$TPL38/agents/harness-coder.md' \
   && grep -qF 'never trimmed to the ideal value.' '$TPL38/agents/harness-coder.md' \
   && grep -qF 'The fix lands where every caller routes' '$TPL38/agents/harness-coder.md' \
   && awk '/\*\*Mark a real corner\.\*\*/{c=NR} /The ladder is never a licence/{f=NR} /5\. \*\*Only then:\*\*/{r=NR} END{exit !(r && c && f && r<c && c<f)}' '$TPL38/agents/harness-coder.md' \
   && grep -qF -- '- \`shrink:\` the same logic in fewer lines.' '$TPL38/agents/harness-reviewer.md' \
   && grep -qF '**Ceiling markers (P3).**' '$TPL38/agents/harness-reviewer.md' \
   && grep -qF '[ceiling]' '$TPL38/agents/harness-reviewer.md' && grep -qF '[no-trigger]' '$TPL38/agents/harness-reviewer.md' \
   && grep -qF 'ceiling: <limit>; <trigger>' '$TPL38/rules/coding-standards.md'"
assert "38b grill / simplify / stats / reference templates: over-specified-mechanism signal + Step 2 rule + landing row; ceiling markers as scout leads + prompt line + Fired-ceiling lens; the stats ledger; the rung-4 lookup file with its attribution and no upstream brand marker" \
  "grep -qF '| Over-specified mechanism |' '$TPL38/skills/espalier-grill.md' && grep -qF -- '- **Over-specified mechanism.**' '$TPL38/skills/espalier-grill.md' && grep -qF '| over-specified mechanism resolved |' '$TPL38/skills/espalier-grill.md' \
   && grep -qF '**Ceiling markers are leads.**' '$TPL38/skills/espalier-simplify.md' && grep -qF 'CEILING MARKERS' '$TPL38/skills/espalier-simplify.md' && grep -qF -- '- Fired ceiling:' '$TPL38/skills/espalier-simplify.md' \
   && grep -qF 'ceilings: markers=' '$HTPL38/espalier-stats.sh' && bash -n '$HTPL38/espalier-stats.sh' \
   && [ -f '$TPL38/skills/espalier-coding-references/platform-native.md' ] \
   && grep -qF 'DietrichGebert/ponytail' '$TPL38/skills/espalier-coding-references/platform-native.md' \
   && ! grep -qF 'ponytail:' '$TPL38/skills/espalier-coding-references/platform-native.md' \
   && grep -qF 'structuredClone' '$TPL38/skills/espalier-coding-references/platform-native.md'"
assert "38c bootstrap copies the lookup (mkdir + cp) and wires check 70" \
  "grep -qF 'espalier/skills/espalier-coding/references' '$BOOTSTRAP' && grep -qF 'espalier-coding-references/platform-native.md' '$BOOTSTRAP' && grep -qF 'run_check 70 \"ceiling-ledger\"' '$BOOTSTRAP'"

# 38d-f: fresh installs — check 70 live; the lookup file lands; totals; detection floor.
TMP=$(mktemp -d -t smoke38.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
M38_OUT=$( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=claude --yes --force 2>&1 )
assert "38d fresh claude-only install: check 70 passes, total $N_CLAUDE, the lookup file is a byte copy" \
  "echo \"\$M38_OUT\" | grep -qF '[70/$N_CLAUDE] OK   ceiling-ledger' \
   && echo \"\$M38_OUT\" | grep -q 'Validation: $N_CLAUDE/$N_CLAUDE passed' \
   && cmp -s '$TPL38/skills/espalier-coding-references/platform-native.md' '$TMP/espalier/skills/espalier-coding/references/platform-native.md'"
M38_RERUN=$( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=all --yes --force 2>&1 )
assert "38e re-run with all platforms: total $N_ALL" "echo \"\$M38_RERUN\" | grep -q 'Validation: $N_ALL/$N_ALL passed'"
DETECT38=$(mktemp -t detect38.XXXX); DETECT38F=$(mktemp -t detect38f.XXXX)
awk '/^### Step 1: Preflight/{s=1} s && /^### Step 2/{exit} s' "$SCRIPT_DIR/../skills/espalier-migrate/SKILL.md" \
  | awk '/^```bash/{b=1; next} /^```/{b=0; next} b' > "$DETECT38"
{ cat "$DETECT38"; echo 'echo "FLAGS:$NEEDS_V0280_PATCH/$NEEDS_V0270_PATCH/$NEEDS_V0260_PATCH/$NEEDS_V0250_PATCH/$NEEDS_V0240_PATCH"'; } > "$DETECT38F"
assert "38f migrate-skill detection on a fresh v0.28.0 install: floor v0.32.0, 'Already fully up to date'" \
  "[ -s '$DETECT38' ] && ( cd '$TMP' && bash '$DETECT38' 2>&1 | grep -q 'floor: NEEDS_V0320_PATCH' ) \
   && ( cd '$TMP' && bash '$DETECT38' 2>&1 | grep -q 'Already fully up to date' )"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# 38g-l: migration v0.27.0 → v0.28.0 on a REAL v0.27.0-shaped install — the
# v0.27.0 templates come from this repo's own history (tag v0.27.0; the
# release commit as fallback). coding-standards is seeded from the template
# too, so its comment-rule anchor is the byte-real one.
V0270_REF=""
for ref in v0.27.0 15b6259; do
  if git -C "$SCRIPT_DIR/.." rev-parse -q --verify "$ref^{commit}" >/dev/null 2>&1; then V0270_REF="$ref"; break; fi
done
seed_v0270_install() {  # DIR — a v0.27.0-shaped install with stub LLM files
  local dir="$1" show
  show() { git -C "$SCRIPT_DIR/.." show "${V0270_REF}:$1"; }
  ( cd "$dir" && bash "$BOOTSTRAP" --copy-only --lang=typescript --plugin-dir="$PLUGIN_DIR" >/dev/null 2>&1 )
  rm -rf "$dir/espalier/skills/espalier-coding/references"   # v0.27 had no lookup dir
  mkdir -p "$dir/espalier/rules" "$dir/espalier/agents/modes" "$dir/espalier/wiki" "$dir/espalier/skills/espalier/stages" \
           "$dir/espalier/skills/espalier-coding" "$dir/espalier/skills/espalier-review" \
           "$dir/espalier/skills/espalier-testing" "$dir/espalier/skills/espalier-security"
  local f s sk h m
  for f in development-process security-standards production-standards; do echo "# $f" > "$dir/espalier/rules/$f.md"; done
  show skills/espalier-init/templates/rules/coding-standards.md > "$dir/espalier/rules/coding-standards.md"
  printf -- '---\nname: espalier-review\ndescription: smoke\n---\n' > "$dir/espalier/skills/espalier-review/SKILL.md"
  for f in architecture data-models critical-paths external-services; do echo "# $f" > "$dir/espalier/wiki/$f.md"; done
  show skills/espalier-init/hook-templates/pre-push-gate.sh \
    | sed -e 's|{build_command}|true|g' -e 's|{lint_command}|true|g' -e 's|{test_command}|echo 3 passed|g' > "$dir/espalier/hooks/pre-push-gate.sh"
  printf '#!/bin/bash\nexit 0\n' > "$dir/espalier/hooks/check-layer-boundaries.sh"
  show skills/espalier-init/templates/agents/harness-coder.md    | sed 's/{project_name}/Smoke/g' > "$dir/espalier/agents/harness-coder.md"
  show skills/espalier-init/templates/agents/harness-reviewer.md | sed 's/{project_name}/Smoke/g' > "$dir/espalier/agents/harness-reviewer.md"
  show skills/espalier-init/templates/agents/harness-security.md | sed 's/{project_name}/Smoke/g' > "$dir/espalier/agents/harness-security.md"
  for sk in espalier-testing espalier-security espalier-coding; do
    show "skills/espalier-init/templates/skills/$sk.md" | sed -e 's/{project_name}/Smoke/g' -e 's/{project}/Smoke/g' > "$dir/espalier/skills/$sk/SKILL.md"
  done
  show skills/espalier-init/templates/agent.md | sed 's/{project_name}/Smoke/g' > "$dir/espalier/agent.md"
  show skills/espalier-init/templates/rules/engineering-structure.md > "$dir/espalier/rules/engineering-structure.md"
  show skills/espalier-init/templates/pipeline.md > "$dir/espalier/pipeline.md"
  show skills/espalier-init/templates/scout-prompts.md > "$dir/espalier/.scout-prompts.md"
  for sk in espalier espalier-fix espalier-requirements espalier-grill espalier-map espalier-audit espalier-ask espalier-simplify espalier-prune espalier-doctor; do
    mkdir -p "$dir/espalier/skills/$sk"; show "skills/espalier-init/templates/skills/$sk.md" > "$dir/espalier/skills/$sk/SKILL.md"
  done
  for s in 1-2-requirements 3-coding 4-panel 5-6-contract 7-10-delivery; do show "skills/espalier-init/templates/skills/espalier-stages/$s.md" > "$dir/espalier/skills/espalier/stages/$s.md"; done
  for m in fix-round simplification re-review repo-audit stage6-abuse-coverage; do show "skills/espalier-init/templates/agents/modes/$m.md" > "$dir/espalier/agents/modes/$m.md"; done
  for h in drift-helpers.sh maprun.py espalier-stats.sh; do show "skills/espalier-init/hook-templates/$h" > "$dir/espalier/hooks/$h"; done
  ( cd "$dir" && bash "$BOOTSTRAP" --wire-only --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=claude --yes --force >/dev/null 2>&1 || true )
  ( cd "$dir" && git add -A >/dev/null && git -c user.email=t@t -c user.name=t commit -qm v0270 >/dev/null )
}
if [ -z "$V0270_REF" ]; then
  skip "38g-l (no v0.27.0 ref in this clone — shallow checkout?)"
else
  TMP=$(mktemp -d -t smoke38m.XXXX)
  make_smoke_repo "$TMP"
  seed_v0270_install "$TMP"
  M280_DRY=$( cd "$TMP" && bash "$MIGRATE280" --dry-run --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  assert "38g dry-run lists the missing markers and creates nothing" \
    "echo \"\$M280_DRY\" | grep -q \"coder 'Mark a real corner'\" && echo \"\$M280_DRY\" | grep -q 'references/platform-native.md' \
     && echo \"\$M280_DRY\" | grep -q 'reviewer Minimalism Review — shrink: tag' && echo \"\$M280_DRY\" | grep -q 'espalier-grill SKILL' \
     && echo \"\$M280_DRY\" | grep -q 'coding-standards Comments' \
     && ! [ -f '$TMP/espalier/skills/espalier-coding/references/platform-native.md' ] && ! ls '$TMP'/espalier/*.pre-v0.28.bak >/dev/null 2>&1"
  assert "38h migrate-skill detection on the real v0.27.0 install BEFORE migration: floor v0.27.0, only v0.28.0 flagged" \
    "( cd '$TMP' && bash '$DETECT38F' 2>&1 | grep -q 'floor: NEEDS_V0270_PATCH' ) \
     && ( cd '$TMP' && bash '$DETECT38F' 2>&1 | grep -q 'FLAGS:yes/no/no/no/no' )"
  M280_OUT=$( cd "$TMP" && bash "$MIGRATE280" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  M280_RC=$?
  # …and #39 (v0.28.1 trim): the seed's stub files skip-with-record by design;
  # every real agent body must take the trim (byte-identity below compares
  # against the CURRENT templates, which #38 alone cannot reach).
  M281_CHAIN38=$( cd "$TMP" && bash "$SCRIPT_DIR/migrate-v0.28.0-to-v0.28.1.sh" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  M281_CHAIN38_RC=$?
  assert "38i0 chain: #39 applies after #38 on the same install (exit 0; no agent-body skip records)" \
    "[ $M281_CHAIN38_RC -eq 0 ] && ! grep -qE 'v0.28.1-trim-espalier/agents/harness-(coder|reviewer|security)' '$TMP/espalier/.migrations-skipped' 2>/dev/null"
  # …and #40 (v0.29.0 PR split): it refreshes the stage, router and fix-lane
  # files and edits the agent bodies, so the CURRENT templates are out of
  # reach without it. The seed's stub rule files may skip-with-record.
  M290_CHAIN38=$( cd "$TMP" && bash "$SCRIPT_DIR/migrate-v0.28.1-to-v0.29.0.sh" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  M290_CHAIN38_RC=$?
  assert "38i9 chain: #40 applies after #39 on the same install (exit 0; no agent-body skip records)" \
    "[ $M290_CHAIN38_RC -eq 0 ] && ! grep -qE 'v0.29.0-(coder|reviewer)' '$TMP/espalier/.migrations-skipped' 2>/dev/null"
  # …and #41 (v0.30.0 simple lane + outside install): it refreshes the routers,
  # pipeline.md, espalier-pr.sh and drift-helpers.sh and adds stages/simple.md,
  # espalier-outside.sh and the espalier-repot skill, so the CURRENT templates
  # are out of reach without it. The seed's stub coder body may skip-with-record.
  M300_CHAIN38=$( cd "$TMP" && bash "$SCRIPT_DIR/migrate-v0.29.0-to-v0.30.0.sh" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  M300_CHAIN38_RC=$?
  assert "38i10 chain: #41 applies after #40 on the same install (exit 0; the simple stage file and the outside hook land)" \
    "[ $M300_CHAIN38_RC -eq 0 ] && [ -f '$TMP/espalier/skills/espalier/stages/simple.md' ] && [ -x '$TMP/espalier/hooks/espalier-outside.sh' ] && [ -f '$TMP/espalier/skills/espalier-repot/SKILL.md' ]"
  # …and #42 (v0.31.0 local verification): it refreshes pipeline.md, the
  # router, five stage files, the fix SKILL, drift-helpers.sh and
  # .scout-prompts.md, adds run_typecheck to a real gate, and writes the two
  # opt-in stage keys — the CURRENT templates are out of reach without it.
  M310_CHAIN38=$( cd "$TMP" && bash "$SCRIPT_DIR/migrate-v0.30.0-to-v0.31.0.sh" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  M310_CHAIN38_RC=$?
  assert "38i11 chain: #42 applies after #41 on the same install (exit 0; full_gate lands, both opt-in keys written off, no skip record)" \
    "[ $M310_CHAIN38_RC -eq 0 ] && grep -q '^full_gate()' '$TMP/espalier/hooks/drift-helpers.sh' && grep -qx 'ci-verify: off' '$TMP/espalier/.espalier-config' && grep -qx 'deploy-verify: off' '$TMP/espalier/.espalier-config' && ! grep -qF 'v0.31.0-' '$TMP/espalier/.migrations-skipped' 2>/dev/null"
  # …and #43 (v0.32.0 quick lane + triage): the router, pipeline.md and
  # drift-helpers.sh it refreshes are the CURRENT templates, and
  # stages/triage.md + stages/quick.md are what validation check 74 reads.
  M320_CHAIN38=$( cd "$TMP" && bash "$SCRIPT_DIR/migrate-v0.31.0-to-v0.32.0.sh" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 ); M320_CHAIN38_RC=$?
  assert "38i11t chain: #43 applies after #42 on the same install (exit 0; stages/triage.md and stages/quick.md land, a triage key is present, no skip record)" \
    "[ $M320_CHAIN38_RC -eq 0 ] && [ -f '$TMP/espalier/skills/espalier/stages/triage.md' ] && [ -f '$TMP/espalier/skills/espalier/stages/quick.md' ] && grep -q '^triage: ' '$TMP/espalier/.espalier-config' && ! grep -qF 'v0.32.0-' '$TMP/espalier/.migrations-skipped' 2>/dev/null"
  ext38() { sed -e 's/{project_name}/Smoke/g' -e 's/{project}/Smoke/g' "$1"; }
  assert "38i apply on a real v0.27.0 install: exit 0, no skip records, coder / reviewer / coding-standards byte-identical to their templates, pure copies refreshed with backups, the lookup file added, the push hook and the LLM-written skills untouched" \
    "[ $M280_RC -eq 0 ] \
     && ! grep -qF 'v0.28.0-' '$TMP/espalier/.migrations-skipped' 2>/dev/null \
     && diff <(ext38 '$TPL38/agents/harness-coder.md') '$TMP/espalier/agents/harness-coder.md' >/dev/null \
     && diff <(ext38 '$TPL38/agents/harness-reviewer.md') '$TMP/espalier/agents/harness-reviewer.md' >/dev/null \
     && cmp -s '$TPL38/rules/coding-standards.md' '$TMP/espalier/rules/coding-standards.md' \
     && cmp -s '$TPL38/skills/espalier-grill.md' '$TMP/espalier/skills/espalier-grill/SKILL.md' \
     && cmp -s '$TPL38/skills/espalier-simplify.md' '$TMP/espalier/skills/espalier-simplify/SKILL.md' \
     && cmp -s '$HTPL38/espalier-stats.sh' '$TMP/espalier/hooks/espalier-stats.sh' && [ -x '$TMP/espalier/hooks/espalier-stats.sh' ] \
     && cmp -s '$TPL38/skills/espalier-coding-references/platform-native.md' '$TMP/espalier/skills/espalier-coding/references/platform-native.md' \
     && [ -f '$TMP/espalier/skills/espalier-grill/SKILL.md.pre-v0.28.bak' ] && [ -f '$TMP/espalier/agents/harness-coder.md.pre-v0.28.bak' ] \
     && [ -f '$TMP/espalier/agents/harness-reviewer.md.pre-v0.28.bak' ] && [ -f '$TMP/espalier/rules/coding-standards.md.pre-v0.28.bak' ] \
     && ! ls '$TMP'/espalier/hooks/pre-push-gate.sh.pre-v0.28.bak >/dev/null 2>&1 \
     && ! ls '$TMP'/espalier/agents/harness-security.md.pre-v0.28.bak >/dev/null 2>&1 \
     && ! ls '$TMP'/espalier/skills/espalier-testing/SKILL.md.pre-v0.28.bak >/dev/null 2>&1 \
     && diff <(ext38 '$TPL38/skills/espalier-testing.md') '$TMP/espalier/skills/espalier-testing/SKILL.md' >/dev/null"
  M280_RERUN=$( cd "$TMP" && bash "$MIGRATE280" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  assert "38j re-run is a no-op" "echo \"\$M280_RERUN\" | grep -qi 'nothing to do'"
  assert "38k validate-only passes on the migrated install (check 70 live, claude-only total $N_CLAUDE)" \
    "( cd '$TMP' && bash '$BOOTSTRAP' --validate-only --plugin-dir='$PLUGIN_DIR' 2>&1 | grep -q 'Validation: $N_CLAUDE/$N_CLAUDE passed' )"
  assert "38l migrate-skill detection on the migrated install: floor v0.32.0, 'Already fully up to date'" \
    "( cd '$TMP' && bash '$DETECT38' 2>&1 | grep -q 'floor: NEEDS_V0320_PATCH' ) \
     && ( cd '$TMP' && bash '$DETECT38' 2>&1 | grep -q 'Already fully up to date' )"
  [ "$KEEP" != "yes" ] && rm -rf "$TMP"
fi
rm -f "$DETECT38" "$DETECT38F"

# 38m-n: customised agent files (the simulate_llm_writes stubs, stripped of
# their v0.28 marker lines) — every anchored edit skips-with-record (no stock
# anchor in a stub), the pure copies still land, exit 0, re-run no-op.
TMP=$(mktemp -d -t smoke38s.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=claude --yes --force >/dev/null 2>&1 )
( cd "$TMP" \
  && grep -v 'ceiling:' espalier/agents/harness-coder.md > a.tmp && mv a.tmp espalier/agents/harness-coder.md \
  && grep -v '\[ceiling\]' espalier/agents/harness-reviewer.md > r.tmp && mv r.tmp espalier/agents/harness-reviewer.md \
  && rm -f espalier/skills/espalier-coding/references/platform-native.md )
M280_SKIP=$( cd "$TMP" && bash "$MIGRATE280" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
M280_SKIP_RC=$?
assert "38m apply on stub agent files: every anchored edit skip-with-record (v0.28.0-* labels), the lookup file lands, no grill backup (already current), exit 0" \
  "[ $M280_SKIP_RC -eq 0 ] \
   && grep -qF 'v0.28.0-coder-rung4-lookup' '$TMP/espalier/.migrations-skipped' \
   && grep -qF 'v0.28.0-coder-ceiling-marker' '$TMP/espalier/.migrations-skipped' \
   && grep -qF 'v0.28.0-reviewer-shrink-tag' '$TMP/espalier/.migrations-skipped' \
   && grep -qF 'v0.28.0-reviewer-ceiling-rows' '$TMP/espalier/.migrations-skipped' \
   && grep -qF 'v0.28.0-standards-ceiling-comment' '$TMP/espalier/.migrations-skipped' \
   && [ -f '$TMP/espalier/skills/espalier-coding/references/platform-native.md' ] \
   && ! ls '$TMP'/espalier/skills/espalier-grill/SKILL.md.pre-v0.28.bak >/dev/null 2>&1"
M280_SKIP2=$( cd "$TMP" && bash "$MIGRATE280" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
assert "38n re-run after skip-with-record is a no-op" "echo \"\$M280_SKIP2\" | grep -qi 'nothing to do'"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# ─── Test 39: v0.28.1 trim — the shipped patch + install + migration ──────────
echo "Test 39: v0.28.1 trim (shipped template patch + install + migration)"
MIGRATE281="$SCRIPT_DIR/migrate-v0.28.0-to-v0.28.1.sh"
PATCH281="$SCRIPT_DIR/patches/v0.28.0-to-v0.28.1.patch"
# The v0.28.1 step lands the v0.28.1 shape, so it is checked against the
# v0.28.1 templates — not the current ones, which later releases move on.
V0281_REF=""
for ref in v0.28.1 ffc6d86; do
  if git -C "$SCRIPT_DIR/.." rev-parse -q --verify "$ref^{commit}" >/dev/null 2>&1; then V0281_REF="$ref"; break; fi
done
TPL281_ROOT=$(mktemp -d -t tpl281.XXXX)
[ -n "$V0281_REF" ] && git -C "$SCRIPT_DIR/.." archive "$V0281_REF" skills/espalier-init/templates | tar -x -C "$TPL281_ROOT"
TPL39="$TPL281_ROOT/skills/espalier-init/templates"

# 39a: the shipped patch is exactly the templates' v0.28.0 → v0.28.1 diff — it
# must reverse-apply cleanly onto the v0.28.1 templates (a patch regenerated
# from the wrong tree fails here); the script is parseable and names it. It
# is text-only: it touches templates and nothing else — no check, no hook.
assert "39a shipped patch reverse-applies onto the v0.28.1 templates, names ≥ 20 files, touches templates only, script parses and probes the patch" \
  "[ -n '$V0281_REF' ] && [ -s '$PATCH281' ] && [ \$(grep -c '^diff --git' '$PATCH281') -ge 20 ] \
   && ( cd '$TPL281_ROOT' && git apply --check -R '$PATCH281' ) \
   && ! grep -E '^diff --git' '$PATCH281' | grep -vq ' a/skills/espalier-init/templates/' \
   && bash -n '$MIGRATE281' && grep -qF 'scripts/patches/v0.28.0-to-v0.28.1.patch' '$MIGRATE281'"

# 39b-d: fresh install — at the CURRENT release, past v0.28.1; the trim
# finds only the LLM-written stubs to record, rewrites nothing (the install
# still matches the current templates), and re-runs as a no-op; detection
# reports the current floor.
TMP=$(mktemp -d -t smoke39.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
M39_OUT=$( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=claude --yes --force 2>&1 )
DETECT39=$(mktemp -t detect39.XXXX); DETECT39F=$(mktemp -t detect39f.XXXX)
awk '/^### Step 1: Preflight/{s=1} s && /^### Step 2/{exit} s' "$SCRIPT_DIR/../skills/espalier-migrate/SKILL.md" \
  | awk '/^```bash/{b=1; next} /^```/{b=0; next} b' > "$DETECT39"
{ cat "$DETECT39"; echo 'echo "FLAGS:$NEEDS_V0281_PATCH/$NEEDS_V0280_PATCH/$NEEDS_V0270_PATCH"'; } > "$DETECT39F"
assert "39b fresh claude-only install: total $N_CLAUDE, detection floor v0.32.0, 'Already fully up to date'" \
  "echo \"\$M39_OUT\" | grep -q 'Validation: $N_CLAUDE/$N_CLAUDE passed' \
   && [ -s '$DETECT39' ] && ( cd '$TMP' && bash '$DETECT39' 2>&1 | grep -q 'floor: NEEDS_V0320_PATCH' ) \
   && ( cd '$TMP' && bash '$DETECT39' 2>&1 | grep -q 'Already fully up to date' )"
M281_FRESH=$( cd "$TMP" && bash "$MIGRATE281" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
M281_FRESH_RC=$?
assert "39c migration on the fresh install: exit 0, the stub agent files skip-with-record (v0.28.1-trim-<path> labels), the pure-copied skills are already current (no record, no backup), nothing rewritten" \
  "[ $M281_FRESH_RC -eq 0 ] \
   && grep -qF 'v0.28.1-trim-espalier/agents/harness-coder.md:' '$TMP/espalier/.migrations-skipped' \
   && grep -qF 'v0.28.1-trim-espalier/rules/coding-standards.md:' '$TMP/espalier/.migrations-skipped' \
   && ! grep -qF 'v0.28.1-trim-espalier/skills/espalier-fix/SKILL.md:' '$TMP/espalier/.migrations-skipped' \
   && ! grep -qF 'v0.28.1-trim-espalier/skills/espalier/SKILL.md:' '$TMP/espalier/.migrations-skipped' \
   && ! find '$TMP/espalier' -name '*.pre-v0.28.1.bak' | grep -q . \
   && cmp -s '$SCRIPT_DIR/../skills/espalier-init/templates/skills/espalier-fix.md' '$TMP/espalier/skills/espalier-fix/SKILL.md'"
M281_FRESH2=$( cd "$TMP" && bash "$MIGRATE281" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
assert "39d re-run on the fresh install is a no-op; detection still 'Already fully up to date'" \
  "echo \"\$M281_FRESH2\" | grep -qi 'nothing to do' \
   && ( cd '$TMP' && bash '$DETECT39' 2>&1 | grep -q 'Already fully up to date' )"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# 39e-k: migration v0.28.0 → v0.28.1 on a REAL v0.28.0-shaped install — every
# file the patch names comes from this repo's own history (tag v0.28.0; the
# release commit as fallback), with the init-time {project_name} substitution.
V0280_REF=""
for ref in v0.28.0 92f677b; do
  if git -C "$SCRIPT_DIR/.." rev-parse -q --verify "$ref^{commit}" >/dev/null 2>&1; then V0280_REF="$ref"; break; fi
done
seed_v0280_install() {  # DIR — a v0.28.0-shaped install with stub LLM files
  local dir="$1" show
  show() { git -C "$SCRIPT_DIR/.." show "${V0280_REF}:$1"; }
  ( cd "$dir" && bash "$BOOTSTRAP" --copy-only --lang=typescript --plugin-dir="$PLUGIN_DIR" >/dev/null 2>&1 )
  mkdir -p "$dir/espalier/rules" "$dir/espalier/agents/modes" "$dir/espalier/wiki" "$dir/espalier/skills/espalier/stages" \
           "$dir/espalier/skills/espalier-coding/references" "$dir/espalier/skills/espalier-review" \
           "$dir/espalier/skills/espalier-testing" "$dir/espalier/skills/espalier-security"
  local f s sk h m
  for f in development-process security-standards production-standards; do echo "# $f" > "$dir/espalier/rules/$f.md"; done
  show skills/espalier-init/templates/rules/coding-standards.md > "$dir/espalier/rules/coding-standards.md"
  show skills/espalier-init/templates/rules/engineering-structure.md > "$dir/espalier/rules/engineering-structure.md"
  printf -- '---\nname: espalier-review\ndescription: smoke\n---\n' > "$dir/espalier/skills/espalier-review/SKILL.md"
  for f in architecture data-models critical-paths external-services; do echo "# $f" > "$dir/espalier/wiki/$f.md"; done
  show skills/espalier-init/hook-templates/pre-push-gate.sh \
    | sed -e 's|{build_command}|true|g' -e 's|{lint_command}|true|g' -e 's|{test_command}|echo 3 passed|g' > "$dir/espalier/hooks/pre-push-gate.sh"
  printf '#!/bin/bash\nexit 0\n' > "$dir/espalier/hooks/check-layer-boundaries.sh"
  for f in harness-coder harness-reviewer harness-security; do
    show "skills/espalier-init/templates/agents/$f.md" | sed 's/{project_name}/Smoke/g' > "$dir/espalier/agents/$f.md"
  done
  for sk in espalier-testing espalier-security espalier-coding; do
    show "skills/espalier-init/templates/skills/$sk.md" | sed -e 's/{project_name}/Smoke/g' -e 's/{project}/Smoke/g' > "$dir/espalier/skills/$sk/SKILL.md"
  done
  show skills/espalier-init/templates/agent.md | sed 's/{project_name}/Smoke/g' > "$dir/espalier/agent.md"
  show skills/espalier-init/templates/pipeline.md > "$dir/espalier/pipeline.md"
  show skills/espalier-init/templates/scout-prompts.md > "$dir/espalier/.scout-prompts.md"
  show skills/espalier-init/templates/skills/espalier-coding-references/platform-native.md > "$dir/espalier/skills/espalier-coding/references/platform-native.md"
  for sk in espalier espalier-fix espalier-requirements espalier-grill espalier-map espalier-maprun espalier-audit espalier-ask espalier-simplify espalier-prune espalier-doctor; do
    mkdir -p "$dir/espalier/skills/$sk"; show "skills/espalier-init/templates/skills/$sk.md" > "$dir/espalier/skills/$sk/SKILL.md"
  done
  for s in 1-2-requirements 3-coding 4-panel 5-6-contract 7-10-delivery; do show "skills/espalier-init/templates/skills/espalier-stages/$s.md" > "$dir/espalier/skills/espalier/stages/$s.md"; done
  for m in fix-round simplification re-review repo-audit stage6-abuse-coverage; do show "skills/espalier-init/templates/agents/modes/$m.md" > "$dir/espalier/agents/modes/$m.md"; done
  for h in drift-helpers.sh maprun.py espalier-stats.sh; do show "skills/espalier-init/hook-templates/$h" > "$dir/espalier/hooks/$h"; done
  ( cd "$dir" && bash "$BOOTSTRAP" --wire-only --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=claude --yes --force >/dev/null 2>&1 || true )
  ( cd "$dir" && git add -A >/dev/null && git -c user.email=t@t -c user.name=t commit -qm v0280 >/dev/null )
}
if [ -z "$V0280_REF" ]; then
  skip "39e-k (no v0.28.0 ref in this clone — shallow checkout?)"
else
  TMP=$(mktemp -d -t smoke39m.XXXX)
  make_smoke_repo "$TMP"
  seed_v0280_install "$TMP"
  M281_DRY=$( cd "$TMP" && bash "$MIGRATE281" --dry-run --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  assert "39e dry-run plans the trim per file (apply rows for the agent bodies and the router SKILL, skip for the stub review SKILL) and writes nothing" \
    "echo \"\$M281_DRY\" | grep -qE '^ +apply +espalier/agents/harness-coder.md' \
     && echo \"\$M281_DRY\" | grep -qE '^ +apply +espalier/skills/espalier/SKILL.md' \
     && echo \"\$M281_DRY\" | grep -qE '^ +skip +espalier/skills/espalier-review/SKILL.md' \
     && ! find '$TMP/espalier' -name '*.pre-v0.28.1.bak' | grep -q . \
     && ! grep -qF 'v0.28.1-trim-' '$TMP/espalier/.migrations-skipped' 2>/dev/null"
  assert "39f migrate-skill detection on the real v0.28.0 install BEFORE migration: floor v0.28.0, only v0.28.1 flagged" \
    "( cd '$TMP' && bash '$DETECT39F' 2>&1 | grep -q 'floor: NEEDS_V0280_PATCH' ) \
     && ( cd '$TMP' && bash '$DETECT39F' 2>&1 | grep -q 'FLAGS:yes/no/no' )"
  M281_OUT=$( cd "$TMP" && bash "$MIGRATE281" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  M281_RC=$?
  ext39() { sed -e 's/{project_name}/Smoke/g' -e 's/{project}/Smoke/g' "$1"; }
  M281_IDENT=yes
  # substituted at init (agents + the LLM-written skills)
  for pair in agents/harness-coder.md:espalier/agents/harness-coder.md \
              agents/harness-reviewer.md:espalier/agents/harness-reviewer.md \
              agents/harness-security.md:espalier/agents/harness-security.md \
              skills/espalier-testing.md:espalier/skills/espalier-testing/SKILL.md; do
    diff <(ext39 "$TPL39/${pair%%:*}") "$TMP/${pair##*:}" >/dev/null || M281_IDENT="no:${pair##*:}"
  done
  # pure copies (placeholders stay literal in the install, as bootstrap leaves them)
  for pair in agents/modes/repo-audit.md:espalier/agents/modes/repo-audit.md \
              agents/modes/stage6-abuse-coverage.md:espalier/agents/modes/stage6-abuse-coverage.md \
              rules/coding-standards.md:espalier/rules/coding-standards.md \
              scout-prompts.md:espalier/.scout-prompts.md \
              skills/espalier.md:espalier/skills/espalier/SKILL.md \
              skills/espalier-fix.md:espalier/skills/espalier-fix/SKILL.md \
              skills/espalier-grill.md:espalier/skills/espalier-grill/SKILL.md \
              skills/espalier-map.md:espalier/skills/espalier-map/SKILL.md \
              skills/espalier-maprun.md:espalier/skills/espalier-maprun/SKILL.md \
              skills/espalier-simplify.md:espalier/skills/espalier-simplify/SKILL.md \
              skills/espalier-prune.md:espalier/skills/espalier-prune/SKILL.md \
              skills/espalier-doctor.md:espalier/skills/espalier-doctor/SKILL.md \
              skills/espalier-ask.md:espalier/skills/espalier-ask/SKILL.md \
              skills/espalier-audit.md:espalier/skills/espalier-audit/SKILL.md \
              skills/espalier-stages/1-2-requirements.md:espalier/skills/espalier/stages/1-2-requirements.md \
              skills/espalier-stages/3-coding.md:espalier/skills/espalier/stages/3-coding.md \
              skills/espalier-stages/4-panel.md:espalier/skills/espalier/stages/4-panel.md \
              skills/espalier-stages/5-6-contract.md:espalier/skills/espalier/stages/5-6-contract.md \
              skills/espalier-stages/7-10-delivery.md:espalier/skills/espalier/stages/7-10-delivery.md \
              pipeline.md:espalier/pipeline.md agent.md:espalier/agent.md; do
    case "${pair%%:*}" in agent.md) cmp -s <(ext39 "$TPL39/agent.md") "$TMP/${pair##*:}" ;; *) cmp -s "$TPL39/${pair%%:*}" "$TMP/${pair##*:}" ;; esac \
      || M281_IDENT="no:${pair##*:}"
  done
  assert "39g apply on a real v0.28.0 install: exit 0, every patched file byte-identical to its v0.28.1 template (agents with their substitution), the only record is the stub review SKILL, backups only for trimmed files, untouched files have none" \
    "[ $M281_RC -eq 0 ] && [ '$M281_IDENT' = yes ] \
     && [ \$(grep -c 'v0.28.1-trim-' '$TMP/espalier/.migrations-skipped') -eq 1 ] \
     && grep -qF 'v0.28.1-trim-espalier/skills/espalier-review/SKILL.md:' '$TMP/espalier/.migrations-skipped' \
     && [ -f '$TMP/espalier/agents/harness-coder.md.pre-v0.28.1.bak' ] && [ -f '$TMP/espalier/skills/espalier-fix/SKILL.md.pre-v0.28.1.bak' ] \
     && ! [ -f '$TMP/espalier/pipeline.md.pre-v0.28.1.bak' ] && ! [ -f '$TMP/espalier/agents/modes/fix-round.md.pre-v0.28.1.bak' ] \
     && ! [ -f '$TMP/espalier/hooks/pre-push-gate.sh.pre-v0.28.1.bak' ] \
     && grep -qxF '*.pre-v0.*.bak' '$TMP/.gitignore'"
  M281_RERUN=$( cd "$TMP" && bash "$MIGRATE281" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  assert "39h re-run is a no-op" "echo \"\$M281_RERUN\" | grep -qi 'nothing to do'"
  # The current bootstrap validates the CURRENT release, so the chain continues
  # to #40 before validation and detection read the install.
  M290_CHAIN39=$( cd "$TMP" && bash "$SCRIPT_DIR/migrate-v0.28.1-to-v0.29.0.sh" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  M290_CHAIN39_RC=$?
  assert "39h2 chain: #40 applies after #39 on the same install (exit 0; no agent-body skip records)" \
    "[ $M290_CHAIN39_RC -eq 0 ] && ! grep -qE 'v0.29.0-(coder|reviewer)' '$TMP/espalier/.migrations-skipped' 2>/dev/null"
  # …and #41 (v0.30.0 simple lane + outside install): it refreshes the routers,
  # pipeline.md, espalier-pr.sh and drift-helpers.sh and adds stages/simple.md,
  # espalier-outside.sh and the espalier-repot skill, so the CURRENT templates
  # are out of reach without it. The seed's stub coder body may skip-with-record.
  M300_CHAIN39=$( cd "$TMP" && bash "$SCRIPT_DIR/migrate-v0.29.0-to-v0.30.0.sh" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  M300_CHAIN39_RC=$?
  assert "39h3 chain: #41 applies after #40 on the same install (exit 0; the simple stage file and the outside hook land)" \
    "[ $M300_CHAIN39_RC -eq 0 ] && [ -f '$TMP/espalier/skills/espalier/stages/simple.md' ] && [ -x '$TMP/espalier/hooks/espalier-outside.sh' ] && [ -f '$TMP/espalier/skills/espalier-repot/SKILL.md' ]"
  # …and #42 (v0.31.0 local verification): it refreshes pipeline.md, the
  # router, five stage files, the fix SKILL, drift-helpers.sh and
  # .scout-prompts.md, adds run_typecheck to a real gate, and writes the two
  # opt-in stage keys — the CURRENT templates are out of reach without it.
  M310_CHAIN39=$( cd "$TMP" && bash "$SCRIPT_DIR/migrate-v0.30.0-to-v0.31.0.sh" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  M310_CHAIN39_RC=$?
  assert "39h4 chain: #42 applies after #41 on the same install (exit 0; full_gate lands, both opt-in keys written off, no skip record)" \
    "[ $M310_CHAIN39_RC -eq 0 ] && grep -q '^full_gate()' '$TMP/espalier/hooks/drift-helpers.sh' && grep -qx 'ci-verify: off' '$TMP/espalier/.espalier-config' && grep -qx 'deploy-verify: off' '$TMP/espalier/.espalier-config' && ! grep -qF 'v0.31.0-' '$TMP/espalier/.migrations-skipped' 2>/dev/null"
  # …and #43 (v0.32.0 quick lane + triage): the router, pipeline.md and
  # drift-helpers.sh it refreshes are the CURRENT templates, and
  # stages/triage.md + stages/quick.md are what validation check 74 reads.
  M320_CHAIN39=$( cd "$TMP" && bash "$SCRIPT_DIR/migrate-v0.31.0-to-v0.32.0.sh" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 ); M320_CHAIN39_RC=$?
  assert "39h4t chain: #43 applies after #42 on the same install (exit 0; stages/triage.md and stages/quick.md land, a triage key is present, no skip record)" \
    "[ $M320_CHAIN39_RC -eq 0 ] && [ -f '$TMP/espalier/skills/espalier/stages/triage.md' ] && [ -f '$TMP/espalier/skills/espalier/stages/quick.md' ] && grep -q '^triage: ' '$TMP/espalier/.espalier-config' && ! grep -qF 'v0.32.0-' '$TMP/espalier/.migrations-skipped' 2>/dev/null"
  assert "39i validate-only passes on the migrated install (claude-only total $N_CLAUDE)" \
    "( cd '$TMP' && bash '$BOOTSTRAP' --validate-only --plugin-dir='$PLUGIN_DIR' 2>&1 | grep -q 'Validation: $N_CLAUDE/$N_CLAUDE passed' )"
  assert "39j migrate-skill detection on the migrated install: floor v0.32.0, 'Already fully up to date'" \
    "( cd '$TMP' && bash '$DETECT39' 2>&1 | grep -q 'floor: NEEDS_V0320_PATCH' ) \
     && ( cd '$TMP' && bash '$DETECT39' 2>&1 | grep -q 'Already fully up to date' )"
  # 39k: a customised file — one extra line inside a trimmed region — is left
  # byte-untouched and recorded; the sibling files still take the trim.
  TMP2=$(mktemp -d -t smoke39c.XXXX)
  make_smoke_repo "$TMP2"
  seed_v0280_install "$TMP2"
  ( cd "$TMP2" && printf '\n> Team note: we also require a ticket link in every PR.\n' >> espalier/skills/espalier/SKILL.md \
    && sed -i.orig '/^> Identifier kept as `harness-reviewer`/i\
> Team note: our reviewer also owns CHANGELOG.md.
' espalier/agents/harness-reviewer.md && rm -f espalier/agents/harness-reviewer.md.orig \
    && cp espalier/agents/harness-reviewer.md "$TMP2/rev.before" )
  M281_CUST=$( cd "$TMP2" && bash "$MIGRATE281" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  M281_CUST_RC=$?
  assert "39k customised install: the reviewer with an extra line in a trimmed hunk is untouched + recorded, the router SKILL with an appended line still trims (hunks apply), the coder trims; exit 0; re-run no-op" \
    "[ $M281_CUST_RC -eq 0 ] \
     && cmp -s '$TMP2/rev.before' '$TMP2/espalier/agents/harness-reviewer.md' \
     && grep -qF 'v0.28.1-trim-espalier/agents/harness-reviewer.md:' '$TMP2/espalier/.migrations-skipped' \
     && ! [ -f '$TMP2/espalier/agents/harness-reviewer.md.pre-v0.28.1.bak' ] \
     && diff <(ext39 '$TPL39/agents/harness-coder.md') '$TMP2/espalier/agents/harness-coder.md' >/dev/null \
     && grep -qF 'Team note: we also require a ticket link' '$TMP2/espalier/skills/espalier/SKILL.md' \
     && [ -f '$TMP2/espalier/skills/espalier/SKILL.md.pre-v0.28.1.bak' ] \
     && ! grep -qF 'v0.28.1-trim-espalier/skills/espalier/SKILL.md:' '$TMP2/espalier/.migrations-skipped' \
     && ( cd '$TMP2' && bash '$MIGRATE281' --yes --plugin-dir='$SCRIPT_DIR/..' 2>&1 | grep -qi 'nothing to do' )"
  [ "$KEEP" != "yes" ] && rm -rf "$TMP" "$TMP2"
fi
rm -f "$DETECT39" "$DETECT39F"
rm -rf "$TPL281_ROOT"

# ─── Test 40: v0.29.0 PR split — the forge surface, install + migration ───────
echo "Test 40: v0.29.0 PR split (espalier-pr.sh + install + migration)"
MIGRATE290="$SCRIPT_DIR/migrate-v0.28.1-to-v0.29.0.sh"
TPL40="$SCRIPT_DIR/../skills/espalier-init/templates"
HTPL40="$SCRIPT_DIR/../skills/espalier-init/hook-templates"
gitq() { git -c user.email=t@t -c user.name=t "$@"; }

# 40a-c: fresh install — the hook and the mode land, checks 71-72 are live,
# the stub agent files skip-with-record, and detection reports the floor.
TMP=$(mktemp -d -t smoke40.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
M40_OUT=$( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=claude --yes --force 2>&1 )
assert "40a fresh install: espalier-pr.sh executable + byte copy, wiki-sweep mode, checks 71-72 pass, total $N_CLAUDE" \
  "[ -x '$TMP/espalier/hooks/espalier-pr.sh' ] && cmp -s '$HTPL40/espalier-pr.sh' '$TMP/espalier/hooks/espalier-pr.sh' \
   && cmp -s '$TPL40/agents/modes/wiki-sweep.md' '$TMP/espalier/agents/modes/wiki-sweep.md' \
   && echo \"\$M40_OUT\" | grep -qF '[71/$N_CLAUDE] OK' && echo \"\$M40_OUT\" | grep -qF '[72/$N_CLAUDE] OK' \
   && echo \"\$M40_OUT\" | grep -q 'Validation: $N_CLAUDE/$N_CLAUDE passed'"
DETECT40=$(mktemp -t detect40.XXXX)
awk '/^### Step 1: Preflight/{s=1} s && /^### Step 2/{exit} s' "$SCRIPT_DIR/../skills/espalier-migrate/SKILL.md" \
  | awk '/^```bash/{b=1; next} /^```/{b=0; next} b' > "$DETECT40"
assert "40b migrate-skill detection on a fresh install: floor v0.32.0, 'Already fully up to date'" \
  "( cd '$TMP' && bash '$DETECT40' 2>&1 | grep -q 'floor: NEEDS_V0320_PATCH' ) \
   && ( cd '$TMP' && bash '$DETECT40' 2>&1 | grep -q 'Already fully up to date' )"
M290_FRESH=$( cd "$TMP" && bash "$MIGRATE290" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 ); M290_FRESH_RC=$?
M290_FRESH2=$( cd "$TMP" && bash "$MIGRATE290" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
assert "40c migration on the fresh install: the stub agent/rule files skip-with-record, no pure copy rewritten (no backup), re-run a no-op" \
  "[ $M290_FRESH_RC -eq 0 ] && grep -qF 'v0.29.0-coder-code-only' '$TMP/espalier/.migrations-skipped' \
   && ! find '$TMP/espalier' -name '*.pre-v0.29.bak' | grep -q . \
   && echo \"\$M290_FRESH2\" | grep -qi 'nothing to do'"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# 40d-j: espalier-pr.sh against a real repo and a bare remote — no forge.
TMP=$(mktemp -d -t smoke40pr.XXXX)
( cd "$TMP" && git init -q --bare remote.git && git init -q -b main repo && cd repo && git remote add origin ../remote.git \
  && mkdir -p espalier/hooks espalier/wiki espalier/rules src && cp "$HTPL40/espalier-pr.sh" espalier/hooks/ \
  && printf 'canonical-branch: main\n' > espalier/.espalier-config \
  && printf '# Arch\n- a\n- b\n' > espalier/wiki/architecture.md && printf '# Rules\n- r1\n' > espalier/rules/dev.md \
  && echo base > src/a.py && git add -A && gitq commit -qm base && git push -q origin main \
  && git checkout -qb feat/x && echo c >> src/a.py && gitq commit -qam 'feat: x' \
  && mkdir -p espalier/changes/feat/x espalier/changes/feat/other \
  && printf -- '- Base-Ref: %s\n' "$(git rev-parse main)" > espalier/changes/feat/x/pipeline-state.md \
  && echo other > espalier/changes/feat/other/pipeline-state.md )
R40="$TMP/repo"; PR40="espalier/hooks/espalier-pr.sh"
P40_OUT=$( cd "$R40" && $PR40 feat x project 2>&1 )
assert "40d project: the espalier branch is cut at Base-Ref and carries this change's records only — not another change's, never code" \
  "( cd '$R40' && [ \"\$(git merge-base feat/x-espalier main)\" = \"\$(git rev-parse main)\" ] \
     && [ \"\$(git diff --name-only main feat/x-espalier)\" = 'espalier/changes/feat/x/pipeline-state.md' ] )"
( cd "$R40" && printf '# Arch\n- a\n- b2\n- c\n' > espalier/wiki/architecture.md && echo '- unrelated local edit' >> espalier/rules/dev.md \
  && printf '### Wiki Sweep\n- wiki/old.md: PATCH — stale block\n\n### Wiki Sweep\n- wiki/architecture.md: PATCH — src/a.py:2\n- rules/dev.md: NO-IMPACT\n\n### Proposed Removals\nnone\n' \
     > espalier/changes/feat/x/doc-patches.md )
( cd "$R40" && $PR40 feat x project-sweep wiki >/dev/null 2>&1 && $PR40 feat x project-sweep rules >/dev/null 2>&1 )
assert "40e project-sweep: commits exactly the files the LATEST sweep block marked PATCH — the unrelated rules edit stays out" \
  "( cd '$R40' && git diff --name-only main feat/x-espalier | grep -qx 'espalier/wiki/architecture.md' \
     && ! git diff --name-only main feat/x-espalier | grep -q 'espalier/rules/' \
     && git log -1 --format=%s feat/x-espalier | grep -q 'wiki refresh' )"
( cd "$R40" && printf '# Arch\n' > espalier/wiki/architecture.md )
SHRINK_RC=$( cd "$R40" && $PR40 feat x project m espalier/wiki >/dev/null 2>&1; echo $? )
OUTSIDE_RC=$( cd "$R40" && $PR40 feat x project m src/a.py >/dev/null 2>&1; echo $? )
( cd "$R40" && printf '# Arch\n- a\n- b2\n- c\n' > espalier/wiki/architecture.md )
assert "40f project refuses a doc that lost lines (additive-only, enforced) and a path outside espalier/" \
  "[ '$SHRINK_RC' = 1 ] && [ '$OUTSIDE_RC' = 1 ] && ( cd '$R40' && git show feat/x-espalier:espalier/wiki/architecture.md | grep -q 'b2' )"
PUSH_RC=$( cd "$R40" && $PR40 feat x push >/dev/null 2>&1; echo $? )
assert "40g push: both branches pushed by refspec" \
  "[ '$PUSH_RC' = 0 ] && git -C '$TMP/remote.git' rev-parse -q --verify feat/x >/dev/null && git -C '$TMP/remote.git' rev-parse -q --verify feat/x-espalier >/dev/null"
( cd "$R40" && git add -A espalier/changes && gitq commit -qm leak )
LEAK_OUT=$( cd "$R40" && $PR40 feat x push 2>&1 ); LEAK_RC=$?
( cd "$R40" && git reset -q --soft HEAD~1 && git reset -q )
assert "40h push refuses a code branch carrying espalier/ paths, names them, pushes nothing" \
  "[ $LEAK_RC -eq 1 ] && echo \"\$LEAK_OUT\" | grep -q 'the split has leaked' && echo \"\$LEAK_OUT\" | grep -q 'Nothing was pushed'"
( cd "$R40" && sed -i.bak '/Base-Ref/d' espalier/changes/feat/x/pipeline-state.md && rm -f espalier/changes/feat/x/pipeline-state.md.bak \
  && git remote rename origin o2 && git branch -m main main-gone )
NOBASE_RC=$( cd "$R40" && $PR40 feat x push >/dev/null 2>&1; echo $? )
( cd "$R40" && git branch -m main-gone main && git remote rename o2 origin \
  && printf -- '- Base-Ref: %s\n' "$(git rev-parse main)" >> espalier/changes/feat/x/pipeline-state.md )
assert "40i push fails closed when the base cannot be resolved (the leak check never passes by default)" "[ '$NOBASE_RC' = 1 ]"
( cd "$R40" && git add -A espalier >/dev/null )   # what certificate_write leaves staged
CLOSE_RC=$( cd "$R40" && $PR40 feat x close >/dev/null 2>&1; echo $? )
( cd "$TMP" && git clone -q remote.git m 2>/dev/null && cd m && git checkout -q main \
  && git merge -q --squash origin/feat/x >/dev/null && gitq commit -qm code && git merge -q --squash origin/feat/x-espalier >/dev/null && gitq commit -qm esp && git push -q origin main ) >/dev/null 2>&1
PULL_RC=$( cd "$R40" && git checkout -q main 2>/dev/null && git pull -q origin main >/dev/null 2>&1; echo $? )
assert "40j close: syncs, retires the copies the pushed branch holds (another change's records kept), and the pull after both PRs merge is not blocked" \
  "[ '$CLOSE_RC' = 0 ] && [ '$PULL_RC' = 0 ] && [ -f '$R40/espalier/changes/feat/x/pipeline-state.md' ] \
   && [ -f '$R40/espalier/changes/feat/other/pipeline-state.md' ]"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# 40k-p: migration v0.28.1 → v0.29.0 on a REAL v0.28.1 install — every file
# from this repo's own history (tag v0.28.1; the release commit as fallback),
# the agent bodies with their init substitution, and the real v1 maintenance
# block in development-process.md so every anchored edit is exercised.
V0281_REF40=""
for ref in v0.28.1 ffc6d86; do
  if git -C "$SCRIPT_DIR/.." rev-parse -q --verify "$ref^{commit}" >/dev/null 2>&1; then V0281_REF40="$ref"; break; fi
done
seed_v0281_install() {  # DIR — a v0.28.1-shaped install (fresh bootstrap, then the v0.28.1 files over it)
  local dir="$1" f s sk m
  show40() { git -C "$SCRIPT_DIR/.." show "${V0281_REF40}:skills/espalier-init/$1"; }
  make_smoke_repo "$dir"; simulate_llm_writes "$dir" typescript
  ( cd "$dir" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=claude --yes --force >/dev/null 2>&1 )
  rm -f "$dir/espalier/hooks/espalier-pr.sh" "$dir/espalier/agents/modes/wiki-sweep.md"
  for f in harness-coder harness-reviewer; do show40 "templates/agents/$f.md" | sed 's/{project_name}/Smoke/g' > "$dir/espalier/agents/$f.md"; done
  show40 templates/rules/development-process.md > "$dir/espalier/rules/development-process.md"
  show40 templates/agent.md | sed 's/{project_name}/Smoke/g' > "$dir/espalier/agent.md"
  show40 templates/pipeline.md > "$dir/espalier/pipeline.md"
  for sk in espalier espalier-fix espalier-prune; do show40 "templates/skills/$sk.md" > "$dir/espalier/skills/$sk/SKILL.md"; done
  show40 templates/skills/espalier-stages/7-10-delivery.md > "$dir/espalier/skills/espalier/stages/7-10-delivery.md"
  show40 hook-templates/drift-helpers.sh > "$dir/espalier/hooks/drift-helpers.sh"
  ( cd "$dir" && git add -A >/dev/null && gitq commit -qm v0281 >/dev/null )
}
if [ -z "$V0281_REF40" ]; then
  skip "40k-p (no v0.28.1 ref in this clone — shallow checkout?)"
else
  TMP=$(mktemp -d -t smoke40m.XXXX)
  seed_v0281_install "$TMP"
  mkdir -p "$TMP/espalier/changes/feat/inflight" "$TMP/espalier/changes/fix/pf"
  printf -- '- Current Stage: 7\n- Status: IN_PROGRESS\n' > "$TMP/espalier/changes/feat/inflight/pipeline-state.md"
  printf -- '- Current Stage: 7\n- Status: PARTIAL_FIX\n' > "$TMP/espalier/changes/fix/pf/pipeline-state.md"
  assert "40k migrate-skill detection BEFORE migration flags v0.29.0 (floor v0.28.1)" \
    "( cd '$TMP' && bash '$DETECT40' 2>&1 | grep -q 'floor: NEEDS_V0281_PATCH' ) && ! ( cd '$TMP' && bash '$DETECT40' 2>&1 | grep -q 'Already fully up to date' )"
  M290_DRY=$( cd "$TMP" && bash "$MIGRATE290" --dry-run --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  M290_OUT=$( cd "$TMP" && bash "$MIGRATE290" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 ); M290_RC=$?
  rm -rf "$TMP/espalier/changes/feat/inflight" "$TMP/espalier/changes/fix/pf"
  # The byte-identity loop below reads the CURRENT templates, which #41
  # (v0.30.0) moved on — so the chain continues to #41 first; #40's own
  # effects are asserted from its exit code, backups and skip records.
  M300_CHAIN40=$( cd "$TMP" && bash "$SCRIPT_DIR/migrate-v0.29.0-to-v0.30.0.sh" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 ); M300_CHAIN40_RC=$?
  # …and #42 (v0.31.0 local verification) — the same reason: its pure copies
  # are the CURRENT templates this test compares against.
  M310_CHAIN40=$( cd "$TMP" && bash "$SCRIPT_DIR/migrate-v0.30.0-to-v0.31.0.sh" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 ); M310_CHAIN40_RC=$?
  assert "40k2 chain: #42 applies after #41 on the same install (exit 0; full_gate lands, both opt-in keys written off, no skip record)" \
    "[ $M310_CHAIN40_RC -eq 0 ] && grep -q '^full_gate()' '$TMP/espalier/hooks/drift-helpers.sh' && grep -qx 'ci-verify: off' '$TMP/espalier/.espalier-config' && grep -qx 'deploy-verify: off' '$TMP/espalier/.espalier-config' && ! grep -qF 'v0.31.0-' '$TMP/espalier/.migrations-skipped' 2>/dev/null"
  # …and #43 (v0.32.0 quick lane + triage): the router, pipeline.md and
  # drift-helpers.sh it refreshes are the CURRENT templates, and
  # stages/triage.md + stages/quick.md are what validation check 74 reads.
  # the smoke stub auditor has none of the stock shape #43 anchors on (a real
  # one has since v0.25.0): give it the v0.31.0 file, as a real install has
  git -C "$SCRIPT_DIR/.." show "$(git -C "$SCRIPT_DIR/.." rev-parse -q --verify v0.31.0 >/dev/null && echo v0.31.0 || echo HEAD):skills/espalier-init/templates/agents/harness-security.md" > "$TMP/espalier/agents/harness-security.md"
  M320_CHAIN40=$( cd "$TMP" && bash "$SCRIPT_DIR/migrate-v0.31.0-to-v0.32.0.sh" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 ); M320_CHAIN40_RC=$?
  assert "40k2t chain: #43 applies after #42 on the same install (exit 0; stages/triage.md and stages/quick.md land, a triage key is present, no skip record)" \
    "[ $M320_CHAIN40_RC -eq 0 ] && [ -f '$TMP/espalier/skills/espalier/stages/triage.md' ] && [ -f '$TMP/espalier/skills/espalier/stages/quick.md' ] && grep -q '^triage: ' '$TMP/espalier/.espalier-config' && ! grep -qF 'v0.32.0-' '$TMP/espalier/.migrations-skipped' 2>/dev/null"
  ext40() { sed 's/{project_name}/Smoke/g' "$1"; }
  M290_IDENT=yes
  for pair in hook-templates/espalier-pr.sh:espalier/hooks/espalier-pr.sh \
              templates/agents/modes/wiki-sweep.md:espalier/agents/modes/wiki-sweep.md \
              templates/pipeline.md:espalier/pipeline.md \
              templates/skills/espalier.md:espalier/skills/espalier/SKILL.md \
              templates/skills/espalier-stages/7-10-delivery.md:espalier/skills/espalier/stages/7-10-delivery.md \
              templates/skills/espalier-fix.md:espalier/skills/espalier-fix/SKILL.md \
              templates/skills/espalier-prune.md:espalier/skills/espalier-prune/SKILL.md \
              hook-templates/drift-helpers.sh:espalier/hooks/drift-helpers.sh \
              templates/rules/development-process.md:espalier/rules/development-process.md \
              templates/agents/harness-coder.md:espalier/agents/harness-coder.md \
              templates/agents/harness-reviewer.md:espalier/agents/harness-reviewer.md \
              templates/agent.md:espalier/agent.md; do
    diff <(ext40 "$SCRIPT_DIR/../skills/espalier-init/${pair%%:*}") "$TMP/${pair##*:}" >/dev/null || M290_IDENT="no:${pair##*:}"
  done
  assert "40l apply on a real v0.28.1 install: exit 0, then #41 chained, every touched file byte-identical to a fresh install, hook executable, backups for every edit, no skip records; the in-flight change reported, the PARTIAL_FIX one not" \
    "[ $M290_RC -eq 0 ] && [ $M300_CHAIN40_RC -eq 0 ] && [ '$M290_IDENT' = yes ] && [ -x '$TMP/espalier/hooks/espalier-pr.sh' ] \
     && [ -f '$TMP/espalier/agents/harness-coder.md.pre-v0.29.bak' ] && [ -f '$TMP/espalier/agents/harness-reviewer.md.pre-v0.29.bak' ] \
     && [ -f '$TMP/espalier/rules/development-process.md.pre-v0.29.bak' ] && [ -f '$TMP/espalier/skills/espalier/SKILL.md.pre-v0.29.bak' ] \
     && ! grep -qF 'v0.29.0-' '$TMP/espalier/.migrations-skipped' 2>/dev/null && ! grep -qF 'v0.30.0-' '$TMP/espalier/.migrations-skipped' 2>/dev/null \
     && echo \"\$M290_DRY\" | grep -q 'feat/inflight' && ! echo \"\$M290_DRY\" | grep -q 'fix/pf' && echo \"\$M290_OUT\" | grep -q 'feat/inflight'"
  M290_RERUN=$( cd "$TMP" && bash "$MIGRATE290" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  M300_RERUN40=$( cd "$TMP" && bash "$SCRIPT_DIR/migrate-v0.29.0-to-v0.30.0.sh" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  assert "40m re-run of #40 and #41 is a no-op" "echo \"\$M290_RERUN\" | grep -qi 'nothing to do' && echo \"\$M300_RERUN40\" | grep -qi 'nothing to do'"
  assert "40n validate-only passes on the migrated install (checks 71-72 live; the .bak holding the retired text does not trip 72)" \
    "( cd '$TMP' && bash '$BOOTSTRAP' --validate-only --plugin-dir='$PLUGIN_DIR' 2>&1 | grep -q 'Validation: $N_CLAUDE/$N_CLAUDE passed' )"
  assert "40o migrate-skill detection on the migrated install: floor v0.32.0, 'Already fully up to date'" \
    "( cd '$TMP' && bash '$DETECT40' 2>&1 | grep -q 'floor: NEEDS_V0320_PATCH' ) && ( cd '$TMP' && bash '$DETECT40' 2>&1 | grep -q 'Already fully up to date' )"
  [ "$KEEP" != "yes" ] && rm -rf "$TMP"

  # 40p: a reviewer with a project section after You Must NOT takes the bullet
  # INSIDE that section; a plugin whose template lost an anchor changes nothing.
  TMP=$(mktemp -d -t smoke40c.XXXX)
  seed_v0281_install "$TMP"
  printf '\n## Project Notes\n- keep me last\n' >> "$TMP/espalier/agents/harness-reviewer.md"
  BAD40=$(mktemp -d -t bad40.XXXX)
  cp -R "$SCRIPT_DIR/../skills" "$SCRIPT_DIR" "$BAD40/" 2>/dev/null; mv "$BAD40/$(basename "$SCRIPT_DIR")" "$BAD40/scripts" 2>/dev/null
  sed -i.orig 's/Your commits are CODE ONLY/Your commits are code-only/' "$BAD40/skills/espalier-init/templates/agents/harness-coder.md"
  SNAP40=$( cd "$TMP" && find espalier -type f -not -name '.migrations-skipped' | sort | xargs shasum | shasum )
  BAD_RC=$( cd "$TMP" && bash "$MIGRATE290" --yes --plugin-dir="$BAD40" >/dev/null 2>&1; echo $? )
  SNAP40B=$( cd "$TMP" && find espalier -type f -not -name '.migrations-skipped' | sort | xargs shasum | shasum )
  ( cd "$TMP" && bash "$MIGRATE290" --yes --plugin-dir="$SCRIPT_DIR/.." >/dev/null 2>&1 )
  assert "40p a plugin missing a template anchor fails with the install untouched; the real one puts the reviewer bullet inside You Must NOT, before the project's own section" \
    "[ '$BAD_RC' != 0 ] && [ \"\$SNAP40\" = \"\$SNAP40B\" ] \
     && awk '/^## You Must NOT/{m=1} /^## Project Notes/{p=NR} m && /Write a doc patch on a WIKI SWEEP/{b=NR} END{exit !(b && p && b < p)}' '$TMP/espalier/agents/harness-reviewer.md' \
     && tail -1 '$TMP/espalier/agents/harness-reviewer.md' | grep -q 'keep me last'"
  [ "$KEEP" != "yes" ] && rm -rf "$TMP" "$BAD40"
fi
rm -f "$DETECT40"

# ─── Test 41: v0.30.0 simple lane + outside install ──────────────────────────
echo "Test 41: v0.30.0 simple lane + outside install (install + simple_brief + outside + repot + espalier-pr outside + migration)"
MIGRATE300="$SCRIPT_DIR/migrate-v0.29.0-to-v0.30.0.sh"
TPL41="$SCRIPT_DIR/../skills/espalier-init/templates"
HTPL41="$SCRIPT_DIR/../skills/espalier-init/hook-templates"
OUTSIDE41="$HTPL41/espalier-outside.sh"
DETECT41=$(mktemp -t detect41.XXXX)
awk '/^### Step 1: Preflight/{s=1} s && /^### Step 2/{exit} s' "$SCRIPT_DIR/../skills/espalier-migrate/SKILL.md" \
  | awk '/^```bash/{b=1; next} /^```/{b=0; next} b' > "$DETECT41"

# 41a-d: fresh inside install — the three new files land, the repot link
# resolves, .simple/ is ignored, detection reports the floor, the migration
# on a fresh install changes nothing a pure copy owns, simple_brief assembles.
TMP=$(mktemp -d -t smoke41.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
M41_OUT=$( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=claude --yes --force 2>&1 )
assert "41a fresh install: stages/simple.md, espalier-outside.sh (+x) and the espalier-repot SKILL are byte copies, the repot link resolves, espalier/.simple/ is ignored, total $N_CLAUDE" \
  "cmp -s '$TPL41/skills/espalier-stages/simple.md' '$TMP/espalier/skills/espalier/stages/simple.md' \
   && [ -x '$TMP/espalier/hooks/espalier-outside.sh' ] && cmp -s '$OUTSIDE41' '$TMP/espalier/hooks/espalier-outside.sh' \
   && cmp -s '$TPL41/skills/espalier-repot.md' '$TMP/espalier/skills/espalier-repot/SKILL.md' \
   && [ -L '$TMP/.claude/skills/espalier-repot' ] && [ -e '$TMP/.claude/skills/espalier-repot' ] \
   && grep -qxF 'espalier/.simple/' '$TMP/.gitignore' \
   && echo \"\$M41_OUT\" | grep -qF '[2/$N_CLAUDE] OK' && echo \"\$M41_OUT\" | grep -q 'Validation: $N_CLAUDE/$N_CLAUDE passed'"
assert "41b migrate-skill detection on a fresh install: floor v0.32.0, 'Already fully up to date'" \
  "( cd '$TMP' && bash '$DETECT41' 2>&1 | grep -q 'floor: NEEDS_V0320_PATCH' ) \
   && ( cd '$TMP' && bash '$DETECT41' 2>&1 | grep -q 'Already fully up to date' )"
M300_FRESH=$( cd "$TMP" && bash "$MIGRATE300" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 ); M300_FRESH_RC=$?
M300_FRESH2=$( cd "$TMP" && bash "$MIGRATE300" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
assert "41c migration on the fresh install: exit 0, the stub coder/agent bodies skip-with-record (no anchor), no pure copy rewritten (no backup), re-run a no-op" \
  "[ $M300_FRESH_RC -eq 0 ] && grep -qF 'v0.30.0-coder-simple-mode' '$TMP/espalier/.migrations-skipped' \
   && grep -qF 'v0.30.0-agent-repot-row' '$TMP/espalier/.migrations-skipped' \
   && ! find '$TMP/espalier' -name '*.pre-v0.30.bak' | grep -q . \
   && echo \"\$M300_FRESH2\" | grep -qi 'nothing to do'"
# 41d: simple_brief on a seeded --simple run — the brief reads the working tree
# (espalier/ excluded), the coder's subjects, the verdict, the rounds; the
# scratch dir is invisible to git.
( cd "$TMP" && git add -A >/dev/null && gitq commit -qm install >/dev/null )   # a simple run starts from a clean tree
SD="$TMP/espalier/.simple/2026-10-20-add-x"
mkdir -p "$SD/coding-log"
printf '## Requirement Summary\n- What: add x\n\n## Acceptance Criteria\n- [ ] x works\n' > "$SD/requirements.md"
printf -- '- Files modified: README.md\n- Test files: none\n- Commit: feat(x): add x\n- Commits: none — simple mode\n' > "$SD/coding-report.md"
printf -- '- Commit: feat(x): add x\n- Commit: refactor(x): prepare x\n' > "$SD/coding-log/01-stage3.md"
printf 'VERDICT: PASS p0=0 p1=0 round=2\n' > "$SD/review-record.md"
printf -- '- Mode: simple\n| 4 | ROUND 1 FAIL | t | reviewer: FAIL p0=1 p1=0 [P0 x] |\n' > "$SD/pipeline-state.md"
echo "simple change" >> "$TMP/README.md"
SB41_OUT=$( cd "$TMP" && bash -c '. espalier/hooks/drift-helpers.sh && simple_brief espalier/.simple/2026-10-20-add-x' 2>&1 )
assert "41d simple_brief: files changed from git status (espalier/ excluded), de-duplicated suggested subjects from report + coding-log, verdict and round rows copied, count line; the scratch dir is git-ignored" \
  "echo \"\$SB41_OUT\" | grep -q 'simple brief: 1 files changed, 0 deviations, 1 rounds' \
   && grep -q '^ M README.md' '$SD/simple-brief.md' \
   && [ \"\$(grep -c '^- feat(x): add x' '$SD/simple-brief.md')\" -eq 1 ] && grep -q '^- refactor(x): prepare x' '$SD/simple-brief.md' \
   && grep -q '^- review: VERDICT: PASS p0=0 p1=0 round=2' '$SD/simple-brief.md' \
   && grep -q 'ROUND 1 FAIL' '$SD/simple-brief.md' \
   && ( cd '$TMP' && git check-ignore -q espalier/.simple/2026-10-20-add-x/requirements.md ) \
   && ! ( cd '$TMP' && git status --porcelain --untracked-files=all | grep -q 'espalier/.simple' )"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# 41e-i: a fresh --outside install, then espalier-pr.sh in outside mode.
TMP=$(mktemp -d -t smoke41o.XXXX)
P41="$TMP/proj"; ROOT41="$TMP/espalier-main/proj"
make_smoke_repo "$P41"
( cd "$P41" && bash "$OUTSIDE41" prepare "$P41" >/dev/null 2>&1 )   # init's pre-step: the symlink before any Phase-2 write
simulate_llm_writes "$P41" typescript
O41_OUT=$( cd "$P41" && bash "$BOOTSTRAP" --outside --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=claude --yes --force 2>&1 )
assert "41e fresh --outside install: relative symlink, origin names the project, a local repo with a baseline commit and no remote, CLAUDE.local.md + settings.local.json carry the wiring, outside-root key, exclude block, total $N_CLAUDE" \
  "[ -L '$P41/espalier' ] && [ \"\$(readlink '$P41/espalier')\" = '../espalier-main/proj/espalier' ] \
   && [ \"\$(head -1 '$ROOT41/.espalier-origin')\" = \"\$(cd '$P41' && pwd -P)\" ] \
   && [ -d '$ROOT41/.git' ] && git -C '$ROOT41' rev-parse -q --verify HEAD >/dev/null && [ -z \"\$(git -C '$ROOT41' remote)\" ] \
   && git -C '$ROOT41' ls-files --error-unmatch espalier/pipeline.md >/dev/null 2>&1 \
   && grep -q '## Espalier' '$P41/CLAUDE.local.md' && ! grep -q '## Espalier' '$P41/CLAUDE.md' 2>/dev/null \
   && grep -q 'espalier/hooks' '$P41/.claude/settings.local.json' && [ ! -f '$P41/.claude/settings.json' ] \
   && ( cd '$P41' && grep -qxF '/espalier' \"\$(git rev-parse --git-path info/exclude)\" ) \
   && grep -q '^outside-root:' '$P41/espalier/.espalier-config' \
   && echo \"\$O41_OUT\" | grep -q 'Validation: $N_CLAUDE/$N_CLAUDE passed'"
assert "41f the project repo sees nothing: git status --porcelain EMPTY, no .gitattributes, no espalier line in .gitignore" \
  "[ -z \"\$(git -C '$P41' status --porcelain)\" ] && [ ! -f '$P41/.gitattributes' ] && ! grep -q espalier '$P41/.gitignore' 2>/dev/null"
O41_RERUN=$( cd "$P41" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --yes 2>&1 )
assert "41g a re-run WITHOUT the flag auto-detects outside mode and validates $N_CLAUDE/$N_CLAUDE" \
  "echo \"\$O41_RERUN\" | grep -q 'Outside mode detected' && echo \"\$O41_RERUN\" | grep -q 'Validation: $N_CLAUDE/$N_CLAUDE passed'"
rm -f "$P41/espalier"
D41_OUT=$( cd "$P41" && bash "$OUTSIDE41" discover "$P41" 2>&1 )
mkdir -p "$TMP/bare" && ( cd "$TMP/bare" && git init -q )
D41_BARE_RC=$( cd "$TMP/bare" && bash "$OUTSIDE41" discover "$TMP/bare" >/dev/null 2>&1; echo $? )
assert "41h discover relinks a removed symlink (relinked <root>); a repo with no install exits 4" \
  "echo \"\$D41_OUT\" | grep -q '^relinked ' && [ -L '$P41/espalier' ] && [ -f '$P41/espalier/pipeline.md' ] && [ '$D41_BARE_RC' = 4 ]"
# 41i: espalier-pr.sh in outside mode — a bare remote and a stub gh.
( cd "$P41" && git init -q --bare "$TMP/remote.git" && git remote add origin "$TMP/remote.git" && git push -q origin main 2>/dev/null \
  && git checkout -qb feat/x && echo c >> README.md && gitq commit -qam 'feat: x' \
  && mkdir -p espalier/changes/feat/x && printf -- '- Base-Ref: %s\n' "$(git rev-parse main)" > espalier/changes/feat/x/pipeline-state.md \
  && printf '# Feat X\n' > espalier/changes/feat/x/requirements.md )
mkdir -p "$TMP/bin"
cat > "$TMP/bin/gh" << 'FAKEGH'
#!/bin/bash
echo "gh $*" >> "${GH_LOG:?}"
case "$1" in
  auth) exit 0 ;;
  api)  echo "true" ;;
  pr)
    case "$2" in
      list)   ;;
      create) echo "https://github.com/x/y/pull/7" ;;
    esac ;;
esac
exit 0
FAKEGH
chmod +x "$TMP/bin/gh"
export GH_LOG="$TMP/gh.log"; : > "$GH_LOG"
PR41_P=$( cd "$P41" && espalier/hooks/espalier-pr.sh feat x project 2>&1 )
PR41_U_RC=$( cd "$P41" && espalier/hooks/espalier-pr.sh feat x push >/dev/null 2>&1; echo $? )
PR41_O=$( cd "$P41" && PATH="$TMP/bin:$PATH" espalier/hooks/espalier-pr.sh feat x open 2>&1 ); PR41_O_RC=$?
PR41_C_RC=$( cd "$P41" && espalier/hooks/espalier-pr.sh feat x close >/dev/null 2>&1; echo $? )
assert "41i espalier-pr.sh outside mode: project commits the records into the outside repo, push pushes the code branch ONLY, open makes one PR and records the local: row, close exits 0, no espalier branch anywhere, project tree clean" \
  "echo \"\$PR41_P\" | grep -q 'recorded in' && git -C '$ROOT41' show --name-only --format= HEAD~1 2>/dev/null | grep -q 'changes/feat/x/pipeline-state.md' \
   && [ '$PR41_U_RC' = 0 ] && git -C '$TMP/remote.git' rev-parse -q --verify feat/x >/dev/null && ! git -C '$TMP/remote.git' rev-parse -q --verify feat/x-espalier >/dev/null \
   && [ $PR41_O_RC -eq 0 ] && [ \"\$(grep -c 'pr create' '$GH_LOG')\" -eq 1 ] && echo \"\$PR41_O\" | grep -q 'ci-scan: n/a' \
   && grep -q '| espalier | local | — | local: ' '$P41/espalier/changes/feat/x/pipeline-state.md' \
   && [ '$PR41_C_RC' = 0 ] && ! git -C '$P41' show-ref --quiet refs/heads/feat/x-espalier \
   && [ -z \"\$(git -C '$P41' status --porcelain)\" ]"
unset GH_LOG
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# 41j-k: repot round trip on a normal inside install.
TMP=$(mktemp -d -t smoke41r.XXXX)
Q41="$TMP/proj"; ROOTQ41="$TMP/espalier-main/proj"
make_smoke_repo "$Q41"
simulate_llm_writes "$Q41" typescript
( cd "$Q41" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=claude --yes --force >/dev/null 2>&1 \
  && git add -A >/dev/null && gitq commit -qm install )
mkdir -p "$Q41/espalier/changes/feat/live"; printf -- '- Current Stage: 3\n- Status: IN_PROGRESS\n' > "$Q41/espalier/changes/feat/live/pipeline-state.md"
RO41_LIVE_RC=$( cd "$Q41" && bash espalier/hooks/espalier-outside.sh repot-out "$Q41" >/dev/null 2>&1; echo $? )
rm -rf "$Q41/espalier/changes/feat/live"
RO41_RC=$( cd "$Q41" && bash espalier/hooks/espalier-outside.sh repot-out "$Q41" >/dev/null 2>&1; echo $? )
RO41_WIRE=$( cd "$Q41" && bash "$BOOTSTRAP" --wire-only --outside --yes --plugin-dir="$PLUGIN_DIR" 2>&1 )
assert "41j repot-out: refuses an IN_PROGRESS change (exit 6); then moves the tree, baseline-commits the outside repo, leaves ONLY staged changes of tracked paths (nothing untracked), hooks + section + ignore lines moved, wire-only --outside validates $N_CLAUDE/$N_CLAUDE" \
  "[ '$RO41_LIVE_RC' = 6 ] && [ '$RO41_RC' = 0 ] && [ -L '$Q41/espalier' ] && [ -f '$ROOTQ41/espalier/pipeline.md' ] \
   && git -C '$ROOTQ41' log --format=%s | grep -q 'repot from' \
   && [ -n \"\$(git -C '$Q41' status --porcelain)\" ] && ! git -C '$Q41' status --porcelain | grep -q '^??' \
   && git -C '$Q41' diff --cached --name-only --diff-filter=D | grep -q '^espalier/pipeline.md' \
   && grep -q 'espalier/hooks' '$Q41/.claude/settings.local.json' && ! grep -q 'espalier/hooks' '$Q41/.claude/settings.json' \
   && grep -q '## Espalier' '$Q41/CLAUDE.local.md' && ! grep -q '## Espalier' '$Q41/CLAUDE.md' \
   && ! grep -q 'espalier' '$Q41/.gitignore' && grep -q '^outside-root:' '$Q41/espalier/.espalier-config' \
   && echo \"\$RO41_WIRE\" | grep -q 'Validation: $N_CLAUDE/$N_CLAUDE passed'"
( cd "$Q41" && gitq commit -qm 'chore: repot espalier outside the repo' )
Q41_CLEAN=$( git -C "$Q41" status --porcelain | wc -l | tr -d ' ' )
RI41_RC=$( cd "$Q41" && bash espalier/hooks/espalier-outside.sh repot-in "$Q41" >/dev/null 2>&1; echo $? )
RI41_WIRE=$( cd "$Q41" && bash "$BOOTSTRAP" --wire-only --yes --plugin-dir="$PLUGIN_DIR" 2>&1 )
assert "41k after the human's commit the tree is clean; repot-in restores a real espalier/ dir, hooks + section + ignore entries back, config key and exclude block gone, re-adds staged, wire-only validates $N_CLAUDE/$N_CLAUDE" \
  "[ '$Q41_CLEAN' = 0 ] && [ '$RI41_RC' = 0 ] && [ -d '$Q41/espalier' ] && [ ! -L '$Q41/espalier' ] \
   && grep -q 'espalier/hooks' '$Q41/.claude/settings.json' && grep -q '## Espalier' '$Q41/CLAUDE.md' \
   && grep -qxF 'espalier/.simple/' '$Q41/.gitignore' && ! grep -q '^outside-root:' '$Q41/espalier/.espalier-config' \
   && ! ( cd '$Q41' && grep -q 'espalier (outside mode)' \"\$(git rev-parse --git-path info/exclude)\" ) \
   && git -C '$Q41' diff --cached --name-only | grep -q '^espalier/pipeline.md' \
   && echo \"\$RI41_WIRE\" | grep -q 'Validation: $N_CLAUDE/$N_CLAUDE passed'"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# 41k2: the project moves together with its sibling — the RELATIVE symlink
# keeps resolving; the absolute outside-root: key and .espalier-origin go stale
# and the next bootstrap run (even validate-only) repairs both through
# `discover`; espalier-pr.sh works off the symlink even with a bogus key.
TMP=$(mktemp -d -t smoke41mv.XXXX)
mkdir -p "$TMP/a"; M41="$TMP/a/proj"
make_smoke_repo "$M41"
( cd "$M41" && bash "$OUTSIDE41" prepare "$M41" >/dev/null 2>&1 )
simulate_llm_writes "$M41" typescript
( cd "$M41" && bash "$BOOTSTRAP" --outside --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=claude --yes --force >/dev/null 2>&1 )
mv "$TMP/a" "$TMP/b"; M41="$TMP/b/proj"; MROOT41="$TMP/b/espalier-main/proj"
MV41_STATUS=$( cd "$M41" && bash espalier/hooks/espalier-outside.sh status "$M41" 2>&1 )
( cd "$M41" && sed -i.bak 's|^outside-root:.*|outside-root: /nonexistent/espalier-main/x|' espalier/.espalier-config && rm -f espalier/.espalier-config.bak \
  && git checkout -qb feat/m 2>/dev/null && mkdir -p espalier/changes/feat/m && printf -- '- Base-Ref: %s\n' "$(git rev-parse main)" > espalier/changes/feat/m/pipeline-state.md )
MV41_PR=$( cd "$M41" && espalier/hooks/espalier-pr.sh feat m project 2>&1 )
MV41_VAL=$( cd "$M41" && bash "$BOOTSTRAP" --validate-only --plugin-dir="$PLUGIN_DIR" 2>&1 )
assert "41k2 moved install: status flags the stale key, espalier-pr.sh commits via the symlink despite a bogus key, validate-only self-heals origin + key and passes $N_CLAUDE/$N_CLAUDE" \
  "echo \"\$MV41_STATUS\" | grep -q 'STALE' && [ -f '$M41/espalier/pipeline.md' ] \
   && echo \"\$MV41_PR\" | grep -qF \"recorded in \$(cd '$MROOT41' && pwd -P) @\" \
   && echo \"\$MV41_VAL\" | grep -q 'Validation: $N_CLAUDE/$N_CLAUDE passed' \
   && [ \"\$(head -1 '$MROOT41/.espalier-origin')\" = \"\$(cd '$M41' && pwd -P)\" ] \
   && grep -q \"^outside-root: \$(cd '$MROOT41' && pwd -P)\$\" '$M41/espalier/.espalier-config'"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# 41k3: a NON-default root (--outside-name). A flagless wire-only re-run keeps
# the existing link (never prepares a second, empty root); flags naming a
# different root are refused; after the symlink is gone, discover relinks the
# custom root through the project's local git config; repot-out refuses a
# foreign non-empty folder with no origin; repot-in keeps the link when the
# copy fails.
TMP=$(mktemp -d -t smoke41n.XXXX)
N41="$TMP/proj"; NROOT41="$TMP/espalier-main/custom"
make_smoke_repo "$N41"
( cd "$N41" && bash "$OUTSIDE41" prepare "$N41" --name=custom >/dev/null 2>&1 )
simulate_llm_writes "$N41" typescript
( cd "$N41" && bash "$BOOTSTRAP" --outside --outside-name=custom --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=claude --yes --force >/dev/null 2>&1 )
touch "$NROOT41/espalier/MARKER41"
NW41=$( cd "$N41" && bash "$BOOTSTRAP" --wire-only --outside --yes --plugin-dir="$PLUGIN_DIR" 2>&1 )
NLINK41=$( readlink "$N41/espalier" )
NC41_RC=$( cd "$N41" && bash "$BOOTSTRAP" --wire-only --outside-name=other --yes --plugin-dir="$PLUGIN_DIR" >/dev/null 2>&1; echo $? )
NLINK41B=$( readlink "$N41/espalier" )
rm -f "$N41/espalier"
ND41=$( cd "$N41" && bash "$OUTSIDE41" discover "$N41" 2>&1 )
assert "41k3 non-default root: a flagless wire-only re-run keeps the link and validates $N_CLAUDE/$N_CLAUDE (no default root created), a conflicting --outside-name is refused with the link untouched, discover relinks the custom root via git config" \
  "[ \"\$NLINK41\" = '../espalier-main/custom/espalier' ] && [ ! -d '$TMP/espalier-main/proj' ] \
   && echo \"\$NW41\" | grep -q 'Validation: $N_CLAUDE/$N_CLAUDE passed' \
   && [ '$NC41_RC' != 0 ] && [ \"\$NLINK41B\" = '../espalier-main/custom/espalier' ] && [ ! -d '$TMP/espalier-main/other' ] \
   && echo \"\$ND41\" | grep -q '^relinked ' && [ -f '$N41/espalier/MARKER41' ] \
   && [ \"\$(git -C '$N41' config --local --get espalier.outside-root)\" = \"\$(cd '$NROOT41' && pwd -P)\" ]"
# repot-out guard + repot-in failure path, on a small inside install
I41="$TMP/inside"; make_smoke_repo "$I41"; simulate_llm_writes "$I41" typescript
( cd "$I41" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=claude --yes --force >/dev/null 2>&1 && git add -A >/dev/null && gitq commit -qm install )
mkdir -p "$TMP/espalier-main/inside" && echo foreign > "$TMP/espalier-main/inside/README.md"
FO41_RC=$( cd "$I41" && bash espalier/hooks/espalier-outside.sh repot-out "$I41" >/dev/null 2>&1; echo $? )
RO41B_RC=$( cd "$I41" && bash espalier/hooks/espalier-outside.sh repot-out "$I41" --name=inside2 >/dev/null 2>&1; echo $? )
# root reads a chmod-000 file, so the copy cannot be made to fail: that half is skipped
UID41=$(id -u); RI41B_RC=skipped
if [ "$UID41" != 0 ]; then
  chmod 000 "$TMP/espalier-main/inside2/espalier/pipeline.md"
  RI41B_RC=$( cd "$I41" && bash espalier/hooks/espalier-outside.sh repot-in "$I41" >/dev/null 2>&1; echo $? )
  chmod 644 "$TMP/espalier-main/inside2/espalier/pipeline.md"
fi
assert "41k4 repot-out refuses a foreign non-empty folder with no origin (exit 3) and the tree stays inside; with --name it moves; a failed repot-in copy leaves the symlink in place and no partial dir" \
  "[ '$FO41_RC' = 3 ] && [ -f '$TMP/espalier-main/inside/README.md' ] && [ '$RO41B_RC' = 0 ] && [ -L '$I41/espalier' ] \
   && { [ '$UID41' = 0 ] || { [ '$RI41B_RC' != 0 ] && [ -L '$I41/espalier' ] && [ ! -d '$I41/.espalier.repot-in.tmp' ]; }; }"
[ "$UID41" = 0 ] && skip "41k4 failed-copy half (running as root: chmod 000 cannot make the copy fail)"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# 41l-p: migration v0.29.0 → v0.30.0 on a REAL v0.29.0 install — every file this
# release changes taken from the v0.29.0 tag (the release commit as fallback),
# the coder and agent bodies with their init substitution, the three new files
# and the repot link removed, the .simple/ ignore line stripped.
V0290_REF41=""
for ref in v0.29.0 a03549f; do
  if git -C "$SCRIPT_DIR/.." rev-parse -q --verify "$ref^{commit}" >/dev/null 2>&1; then V0290_REF41="$ref"; break; fi
done
seed_v0290_install() {  # DIR — a v0.29.0-shaped install (fresh bootstrap, then the v0.29.0 files over it)
  local dir="$1" pair
  show41() { git -C "$SCRIPT_DIR/.." show "${V0290_REF41}:skills/espalier-init/$1"; }
  make_smoke_repo "$dir"; simulate_llm_writes "$dir" typescript
  ( cd "$dir" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=claude --yes --force >/dev/null 2>&1 )
  for pair in templates/skills/espalier.md:espalier/skills/espalier/SKILL.md \
              templates/skills/espalier-fix.md:espalier/skills/espalier-fix/SKILL.md \
              templates/pipeline.md:espalier/pipeline.md \
              templates/skills/espalier-stages/7-10-delivery.md:espalier/skills/espalier/stages/7-10-delivery.md \
              hook-templates/drift-helpers.sh:espalier/hooks/drift-helpers.sh \
              hook-templates/espalier-pr.sh:espalier/hooks/espalier-pr.sh; do
    show41 "${pair%%:*}" > "$dir/${pair##*:}"
  done
  show41 templates/agents/harness-coder.md | sed 's/{project_name}/Smoke/g' > "$dir/espalier/agents/harness-coder.md"
  show41 templates/agent.md | sed 's/{project_name}/Smoke/g' > "$dir/espalier/agent.md"
  rm -rf "$dir/espalier/skills/espalier/stages/simple.md" "$dir/espalier/hooks/espalier-outside.sh" "$dir/espalier/skills/espalier-repot" "$dir/.claude/skills/espalier-repot"
  grep -vxF 'espalier/.simple/' "$dir/.gitignore" > "$dir/.gitignore.tmp" && mv "$dir/.gitignore.tmp" "$dir/.gitignore"
  ( cd "$dir" && git add -A >/dev/null && gitq commit -qm v0290 >/dev/null )
}
if [ -z "$V0290_REF41" ]; then
  skip "41l-p (no v0.29.0 ref in this clone — shallow checkout?)"
else
  TMP=$(mktemp -d -t smoke41m.XXXX)
  seed_v0290_install "$TMP"
  mkdir -p "$TMP/espalier/changes/feat/inflight"
  printf -- '- Current Stage: 4\n- Status: IN_PROGRESS\n' > "$TMP/espalier/changes/feat/inflight/pipeline-state.md"
  assert "41l migrate-skill detection BEFORE migration flags v0.30.0 (floor v0.29.0)" \
    "( cd '$TMP' && bash '$DETECT41' 2>&1 | grep -q 'floor: NEEDS_V0290_PATCH' ) && ! ( cd '$TMP' && bash '$DETECT41' 2>&1 | grep -q 'Already fully up to date' )"
  M300_DRY=$( cd "$TMP" && bash "$MIGRATE300" --dry-run --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  M300_OUT=$( cd "$TMP" && bash "$MIGRATE300" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 ); M300_RC=$?
  rm -rf "$TMP/espalier/changes/feat/inflight"
  ext41() { sed 's/{project_name}/Smoke/g' "$1"; }
  M300_IDENT=yes
  for pair in templates/skills/espalier.md:espalier/skills/espalier/SKILL.md \
              templates/skills/espalier-fix.md:espalier/skills/espalier-fix/SKILL.md \
              templates/pipeline.md:espalier/pipeline.md \
              templates/skills/espalier-stages/7-10-delivery.md:espalier/skills/espalier/stages/7-10-delivery.md \
              templates/skills/espalier-stages/simple.md:espalier/skills/espalier/stages/simple.md \
              templates/skills/espalier-repot.md:espalier/skills/espalier-repot/SKILL.md \
              hook-templates/drift-helpers.sh:espalier/hooks/drift-helpers.sh \
              hook-templates/espalier-pr.sh:espalier/hooks/espalier-pr.sh \
              hook-templates/espalier-outside.sh:espalier/hooks/espalier-outside.sh \
              templates/agents/harness-coder.md:espalier/agents/harness-coder.md \
              templates/agent.md:espalier/agent.md; do
    diff <(ext41 "$SCRIPT_DIR/../skills/espalier-init/${pair%%:*}") "$TMP/${pair##*:}" >/dev/null || M300_IDENT="no:${pair##*:}"
  done
  assert "41m apply on a real v0.29.0 install: exit 0, every touched file byte-identical to a fresh v0.30.0 one (coder + agent anchored edits included), new hook executable, repot link, ignore entry, backups for every edit, no skip records; the in-flight change reported" \
    "[ $M300_RC -eq 0 ] && [ '$M300_IDENT' = yes ] && [ -x '$TMP/espalier/hooks/espalier-outside.sh' ] \
     && [ -L '$TMP/.claude/skills/espalier-repot' ] && [ -e '$TMP/.claude/skills/espalier-repot' ] && grep -qxF 'espalier/.simple/' '$TMP/.gitignore' \
     && [ -f '$TMP/espalier/agents/harness-coder.md.pre-v0.30.bak' ] && [ -f '$TMP/espalier/agent.md.pre-v0.30.bak' ] \
     && [ -f '$TMP/espalier/skills/espalier/SKILL.md.pre-v0.30.bak' ] && [ -f '$TMP/espalier/hooks/espalier-pr.sh.pre-v0.30.bak' ] \
     && ! grep -qF 'v0.30.0-' '$TMP/espalier/.migrations-skipped' 2>/dev/null \
     && echo \"\$M300_DRY\" | grep -q 'stages/simple.md' && echo \"\$M300_DRY\" | grep -q 'feat/inflight' && echo \"\$M300_OUT\" | grep -q 'feat/inflight'"
  M300_RERUN=$( cd "$TMP" && bash "$MIGRATE300" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  assert "41n re-run is a no-op" "echo \"\$M300_RERUN\" | grep -qi 'nothing to do'"
  assert "41o validate-only passes on the migrated install (claude-only total $N_CLAUDE)" \
    "( cd '$TMP' && bash '$BOOTSTRAP' --validate-only --plugin-dir='$PLUGIN_DIR' 2>&1 | grep -q 'Validation: $N_CLAUDE/$N_CLAUDE passed' )"
  assert "41p migrate-skill detection on the migrated install: floor v0.32.0, 'Already fully up to date'" \
    "( cd '$TMP' && bash '$DETECT41' 2>&1 | grep -q 'floor: NEEDS_V0320_PATCH' ) && ( cd '$TMP' && bash '$DETECT41' 2>&1 | grep -q 'Already fully up to date' )"
  [ "$KEEP" != "yes" ] && rm -rf "$TMP"

  # 41q: a customised coder (the Fix Rounds anchor renamed) is left untouched
  # with a record; a plugin whose template lost an anchor changes nothing.
  TMP=$(mktemp -d -t smoke41c.XXXX)
  seed_v0290_install "$TMP"
  sed -i.orig 's/^## Fix Rounds: Fix the Class, Not the Instance$/## Fix Rounds (project wording)/' "$TMP/espalier/agents/harness-coder.md" && rm -f "$TMP/espalier/agents/harness-coder.md.orig"
  CODER41_BEFORE=$( shasum "$TMP/espalier/agents/harness-coder.md" | cut -d' ' -f1 )
  BAD41=$(mktemp -d -t bad41.XXXX)
  cp -R "$SCRIPT_DIR/../skills" "$SCRIPT_DIR" "$BAD41/" 2>/dev/null; mv "$BAD41/$(basename "$SCRIPT_DIR")" "$BAD41/scripts" 2>/dev/null
  sed -i.orig 's/^## Simple Mode: Never Run Git$/## Simple Mode/' "$BAD41/skills/espalier-init/templates/agents/harness-coder.md"
  SNAP41=$( cd "$TMP" && find espalier -type f -not -name '.migrations-skipped' | sort | xargs shasum | shasum )
  BAD41_RC=$( cd "$TMP" && bash "$MIGRATE300" --yes --plugin-dir="$BAD41" >/dev/null 2>&1; echo $? )
  SNAP41B=$( cd "$TMP" && find espalier -type f -not -name '.migrations-skipped' | sort | xargs shasum | shasum )
  ( cd "$TMP" && bash "$MIGRATE300" --yes --plugin-dir="$SCRIPT_DIR/.." >/dev/null 2>&1 )
  CODER41_AFTER=$( shasum "$TMP/espalier/agents/harness-coder.md" | cut -d' ' -f1 )
  assert "41q a plugin missing the coder anchor fails with the install untouched; the real one leaves a customised coder (anchor renamed) byte-for-byte with a skip record and still refreshes the pure copies" \
    "[ '$BAD41_RC' != 0 ] && [ \"\$SNAP41\" = \"\$SNAP41B\" ] \
     && [ \"\$CODER41_BEFORE\" = \"\$CODER41_AFTER\" ] && grep -qF 'v0.30.0-coder-simple-mode' '$TMP/espalier/.migrations-skipped' \
     && cmp -s '$TPL41/skills/espalier-stages/simple.md' '$TMP/espalier/skills/espalier/stages/simple.md'"
  [ "$KEEP" != "yes" ] && rm -rf "$TMP" "$BAD41"
fi
rm -f "$DETECT41"

# ─── Test 42: v0.31.0 local verification ─────────────────────────────────────
echo "Test 42: v0.31.0 local verification (templates + install + gate + migration)"
MIGRATE310="$SCRIPT_DIR/migrate-v0.30.0-to-v0.31.0.sh"
TPL42="$SCRIPT_DIR/../skills/espalier-init/templates"
HTPL42="$SCRIPT_DIR/../skills/espalier-init/hook-templates"
NOOP42='true  # no typecheck command discovered — set it here (see /espalier-migrate, v0.31.0)'
DETECT42=$(mktemp -t detect42.XXXX)
awk '/^### Step 1: Preflight/{s=1} s && /^### Step 2/{exit} s' "$SCRIPT_DIR/../skills/espalier-migrate/SKILL.md" \
  | awk '/^```bash/{b=1; next} /^```/{b=0; next} b' > "$DETECT42"

# 42a: the templates — the gate carries four commands, the helpers the two new
# functions, the contract the opt-in read, both lanes the step-0 call, the
# scouts the fourth kind.
assert "42a templates: gate has run_typecheck + its placeholder and both sections run it; drift-helpers defines full_gate / stage_opt; pipeline.md reads both opt-in keys and keeps its eleven stage headings; both lanes and the simple Final Gate call full_gate; scout 1.5 and the checklist return ci_checks.typecheck" \
  "grep -q '^run_typecheck() {' '$HTPL42/pre-push-gate.sh' && grep -qF '{typecheck_command}' '$HTPL42/pre-push-gate.sh' \
   && [ \"\$(grep -c 'BLOCKED: Typecheck fails' '$HTPL42/pre-push-gate.sh')\" -eq 2 ] && bash -n '$HTPL42/pre-push-gate.sh' \
   && grep -q '^full_gate() {' '$HTPL42/drift-helpers.sh' && grep -q '^stage_opt() {' '$HTPL42/drift-helpers.sh' && grep -q '^exit_gate() {' '$HTPL42/drift-helpers.sh' \
   && grep -qF 'stage_opt ci-verify' '$TPL42/pipeline.md' && grep -qF 'stage_opt deploy-verify' '$TPL42/pipeline.md' \
   && [ \"\$(grep -cE '^### [0-9]+(\\.5)?\\.? ' '$TPL42/pipeline.md')\" -eq 11 ] \
   && grep -qF 'full_gate \"espalier/changes/\$TYPE/\$SLUG\"' '$TPL42/skills/espalier-stages/7-10-delivery.md' \
   && grep -qF 'full_gate \"espalier/changes/fix/' '$TPL42/skills/espalier-fix.md' && grep -qF 'full_gate \"\$DIR\"' '$TPL42/skills/espalier-stages/simple.md' \
   && grep -qF 'stage_opt deploy-verify' '$TPL42/skills/espalier-stages/1-2-requirements.md' \
   && grep -qF '\"typecheck\":' '$TPL42/scout-prompts.md' && grep -qF '\"typecheck\":' '$SCRIPT_DIR/../skills/espalier-init/references/discovery-checklist.md'"

# 42b-d: fresh install — the pure copies land, the config carries both keys
# OFF exactly once, check 73 is live, detection reports the floor, and the
# migration on a fresh install has nothing to do.
TMP=$(mktemp -d -t smoke42.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
M42_OUT=$( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=claude --yes --force 2>&1 )
assert "42b fresh install: drift-helpers / pipeline / 7-10-delivery / .scout-prompts are byte copies, ci-verify and deploy-verify are 'off' once each, check 73 OK, total $N_CLAUDE" \
  "cmp -s '$HTPL42/drift-helpers.sh' '$TMP/espalier/hooks/drift-helpers.sh' && cmp -s '$TPL42/pipeline.md' '$TMP/espalier/pipeline.md' \
   && cmp -s '$TPL42/skills/espalier-stages/7-10-delivery.md' '$TMP/espalier/skills/espalier/stages/7-10-delivery.md' \
   && cmp -s '$TPL42/scout-prompts.md' '$TMP/espalier/.scout-prompts.md' \
   && [ \"\$(grep -c '^ci-verify: off$' '$TMP/espalier/.espalier-config')\" -eq 1 ] && [ \"\$(grep -c '^deploy-verify: off$' '$TMP/espalier/.espalier-config')\" -eq 1 ] \
   && echo \"\$M42_OUT\" | grep -qF '[73/$N_CLAUDE] OK   local-verify' && echo \"\$M42_OUT\" | grep -q 'Validation: $N_CLAUDE/$N_CLAUDE passed'"
M42_ALL=$( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=claude,codex,copilot --yes --force 2>&1 )
assert "42c re-run with all platforms: total $N_ALL, the two keys still once each (a re-bootstrap appends nothing twice)" \
  "echo \"\$M42_ALL\" | grep -q 'Validation: $N_ALL/$N_ALL passed' \
   && [ \"\$(grep -c '^ci-verify:' '$TMP/espalier/.espalier-config')\" -eq 1 ] && [ \"\$(grep -c '^deploy-verify:' '$TMP/espalier/.espalier-config')\" -eq 1 ]"
M310_FRESH=$( cd "$TMP" && bash "$MIGRATE310" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 ); M310_FRESH_RC=$?
assert "42d fresh install: detection floor v0.32.0 + 'Already fully up to date'; the migration has nothing to do and writes no backup or skip record (the stub gate has no run_build — left alone)" \
  "( cd '$TMP' && bash '$DETECT42' 2>&1 | grep -q 'floor: NEEDS_V0320_PATCH' ) && ( cd '$TMP' && bash '$DETECT42' 2>&1 | grep -q 'Already fully up to date' ) \
   && [ $M310_FRESH_RC -eq 0 ] && echo \"\$M310_FRESH\" | grep -qi 'nothing to do' \
   && ! find '$TMP/espalier' -name '*.pre-v0.31.bak' | grep -q . && ! grep -qF 'v0.31.0-' '$TMP/espalier/.migrations-skipped' 2>/dev/null"
# 42e: check 73 fails closed on a real gate with the placeholder left in, and
# on one with no run_typecheck and no skip record.
sed -e 's|{build_command}|true|g' -e 's|{lint_command}|true|g' -e "s|{test_command}|echo '3 passed'|g" "$HTPL42/pre-push-gate.sh" > "$TMP/espalier/hooks/pre-push-gate.sh"
V42_PH=$( cd "$TMP" && bash "$BOOTSTRAP" --validate-only --plugin-dir="$PLUGIN_DIR" 2>&1 )
sed -e 's|{typecheck_command}|true|g' "$TMP/espalier/hooks/pre-push-gate.sh" > "$TMP/g42.tmp" && mv "$TMP/g42.tmp" "$TMP/espalier/hooks/pre-push-gate.sh" && chmod +x "$TMP/espalier/hooks/pre-push-gate.sh"
V42_OK=$( cd "$TMP" && bash "$BOOTSTRAP" --validate-only --plugin-dir="$PLUGIN_DIR" 2>&1 )
awk '/^run_typecheck\(\) \{/ { skip = 1 } skip { if ($0 == "}") skip = 0; next } { print }' "$TMP/espalier/hooks/pre-push-gate.sh" > "$TMP/g42.tmp" && mv "$TMP/g42.tmp" "$TMP/espalier/hooks/pre-push-gate.sh" && chmod +x "$TMP/espalier/hooks/pre-push-gate.sh"
V42_NOFN=$( cd "$TMP" && bash "$BOOTSTRAP" --validate-only --plugin-dir="$PLUGIN_DIR" 2>&1 )
printf 'v0.31.0-gate-typecheck\tcustomised gate\n' >> "$TMP/espalier/.migrations-skipped"
V42_SKIP=$( cd "$TMP" && bash "$BOOTSTRAP" --validate-only --plugin-dir="$PLUGIN_DIR" 2>&1 )
assert "42e check 73 on a real gate: FAIL with the {typecheck_command} placeholder left in; OK once substituted; FAIL with run_typecheck missing; OK again when the migration's skip record covers it" \
  "echo \"\$V42_PH\" | grep -qF '[73/$N_ALL] FAIL local-verify' && echo \"\$V42_OK\" | grep -qF '[73/$N_ALL] OK   local-verify' \
   && echo \"\$V42_NOFN\" | grep -qF '[73/$N_ALL] FAIL local-verify' && echo \"\$V42_SKIP\" | grep -qF '[73/$N_ALL] OK   local-verify'"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# 42f-m: migration v0.30.0 → v0.31.0 on a REAL v0.30.0 install — every file
# this release changes taken from the v0.30.0 tag (the release commit as
# fallback), the gate the v0.30.0 template with REAL commands substituted, the
# two config keys stripped.
V0300_REF42=""
for ref in v0.30.0 69759d1; do
  if git -C "$SCRIPT_DIR/.." rev-parse -q --verify "$ref^{commit}" >/dev/null 2>&1; then V0300_REF42="$ref"; break; fi
done
seed_v0300_install() {  # DIR — a v0.30.0-shaped install (fresh bootstrap, then the v0.30.0 files over it)
  local dir="$1" pair
  show42() { git -C "$SCRIPT_DIR/.." show "${V0300_REF42}:skills/espalier-init/$1"; }
  make_smoke_repo "$dir"; simulate_llm_writes "$dir" typescript
  ( cd "$dir" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=claude --yes --force >/dev/null 2>&1 )
  for pair in templates/pipeline.md:espalier/pipeline.md \
              templates/skills/espalier.md:espalier/skills/espalier/SKILL.md \
              templates/skills/espalier-stages/1-2-requirements.md:espalier/skills/espalier/stages/1-2-requirements.md \
              templates/skills/espalier-stages/3-coding.md:espalier/skills/espalier/stages/3-coding.md \
              templates/skills/espalier-stages/5-6-contract.md:espalier/skills/espalier/stages/5-6-contract.md \
              templates/skills/espalier-stages/7-10-delivery.md:espalier/skills/espalier/stages/7-10-delivery.md \
              templates/skills/espalier-stages/simple.md:espalier/skills/espalier/stages/simple.md \
              templates/skills/espalier-fix.md:espalier/skills/espalier-fix/SKILL.md \
              hook-templates/drift-helpers.sh:espalier/hooks/drift-helpers.sh \
              templates/scout-prompts.md:espalier/.scout-prompts.md \
              templates/skills/espalier-prune.md:espalier/skills/espalier-prune/SKILL.md; do
    show42 "${pair%%:*}" > "$dir/${pair##*:}"
  done
  show42 hook-templates/pre-push-gate.sh \
    | sed -e 's|{build_command}|touch .built42|g' -e 's|{lint_command}|touch .linted42|g' -e "s|{test_command}|echo '3 passed'|g" > "$dir/espalier/hooks/pre-push-gate.sh"
  chmod +x "$dir/espalier/hooks/pre-push-gate.sh"
  grep -vE '^(ci-verify|deploy-verify):|Optional delivery stages|^# Stage 7 full suite|^# change before its pull requests open|^# wait on CI \(Stage 8\)' "$dir/espalier/.espalier-config" > "$dir/cfg42.tmp" && mv "$dir/cfg42.tmp" "$dir/espalier/.espalier-config"
  ( cd "$dir" && git add -A >/dev/null && gitq commit -qm v0300 >/dev/null )
}
PURE42="templates/pipeline.md:espalier/pipeline.md
templates/skills/espalier.md:espalier/skills/espalier/SKILL.md
templates/skills/espalier-stages/1-2-requirements.md:espalier/skills/espalier/stages/1-2-requirements.md
templates/skills/espalier-stages/3-coding.md:espalier/skills/espalier/stages/3-coding.md
templates/skills/espalier-stages/5-6-contract.md:espalier/skills/espalier/stages/5-6-contract.md
templates/skills/espalier-stages/7-10-delivery.md:espalier/skills/espalier/stages/7-10-delivery.md
templates/skills/espalier-stages/simple.md:espalier/skills/espalier/stages/simple.md
templates/skills/espalier-fix.md:espalier/skills/espalier-fix/SKILL.md
hook-templates/drift-helpers.sh:espalier/hooks/drift-helpers.sh
templates/scout-prompts.md:espalier/.scout-prompts.md
templates/skills/espalier-prune.md:espalier/skills/espalier-prune/SKILL.md"
fresh_gate42() {  # the CURRENT gate template with the seed's commands and the migration's no-op — minus the v0.32 count fallback on both sides of the diff: #43 adds it, this test stops at #42, and #42's own splice from the template may already carry one
  # The gate as v0.31.0 shipped it (the tag's template): v0.32 changed the
  # gate again (#43's anchored edits), and this test stops at #42. Without
  # the tag (shallow clone) the current template stands in.
  { git -C "$SCRIPT_DIR/.." show "v0.31.0:skills/espalier-init/hook-templates/pre-push-gate.sh" 2>/dev/null || cat "$HTPL42/pre-push-gate.sh"; } \
    | grep -vE 'node --test / TAP|cargo: the LAST test binary' | sed -e 's|{build_command}|touch .built42|g' -e 's|{lint_command}|touch .linted42|g' -e "s|{typecheck_command}|$NOOP42|g" -e "s|{test_command}|echo '3 passed'|g"
}
if [ -z "$V0300_REF42" ]; then
  skip "42f-m (no v0.30.0 ref in this clone — shallow checkout?)"
else
  TMP=$(mktemp -d -t smoke42m.XXXX)
  seed_v0300_install "$TMP"
  mkdir -p "$TMP/espalier/changes/feat/inflight"
  printf -- '- Current Stage: 8\n- Status: IN_PROGRESS\n' > "$TMP/espalier/changes/feat/inflight/pipeline-state.md"
  assert "42f the seed is a real v0.30.0 install: no full_gate, no run_typecheck, neither opt-in key; detection BEFORE migration flags v0.31.0 (floor v0.30.0)" \
    "! grep -q '^full_gate()' '$TMP/espalier/hooks/drift-helpers.sh' && ! grep -q 'run_typecheck' '$TMP/espalier/hooks/pre-push-gate.sh' && grep -q '^run_build()' '$TMP/espalier/hooks/pre-push-gate.sh' \
     && ! grep -qE '^(ci-verify|deploy-verify):' '$TMP/espalier/.espalier-config' \
     && ( cd '$TMP' && bash '$DETECT42' 2>&1 | grep -q 'floor: NEEDS_V0300_PATCH' ) && ! ( cd '$TMP' && bash '$DETECT42' 2>&1 | grep -q 'Already fully up to date' )"
  SNAP42=$( cd "$TMP" && find espalier -type f | sort | xargs shasum | shasum )
  M310_DRY=$( cd "$TMP" && bash "$MIGRATE310" --dry-run --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  SNAP42B=$( cd "$TMP" && find espalier -type f | sort | xargs shasum | shasum )
  M310_OUT=$( cd "$TMP" && bash "$MIGRATE310" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 ); M310_RC=$?
  rm -rf "$TMP/espalier/changes/feat/inflight"
  M310_IDENT=yes
  for pair in $PURE42; do
    cmp -s "$SCRIPT_DIR/../skills/espalier-init/${pair%%:*}" "$TMP/${pair##*:}" || M310_IDENT="no:${pair##*:}"
  done
  assert "42g dry-run changes nothing and names the behaviour change + the in-flight change; apply exits 0 with every pure copy byte-identical to a fresh v0.31.0 one and a backup for each" \
    "[ \"\$SNAP42\" = \"\$SNAP42B\" ] && echo \"\$M310_DRY\" | grep -q 'OPT-IN' && echo \"\$M310_DRY\" | grep -q 'feat/inflight' \
     && [ $M310_RC -eq 0 ] && [ '$M310_IDENT' = yes ] && echo \"\$M310_OUT\" | grep -q 'BEHAVIOUR CHANGE' && echo \"\$M310_OUT\" | grep -q 'feat/inflight' \
     && [ -f '$TMP/espalier/pipeline.md.pre-v0.31.bak' ] && [ -f '$TMP/espalier/hooks/drift-helpers.sh.pre-v0.31.bak' ] \
     && [ -f '$TMP/espalier/skills/espalier/stages/7-10-delivery.md.pre-v0.31.bak' ] && [ -f '$TMP/espalier/.scout-prompts.md.pre-v0.31.bak' ] \
     && ! grep -qF 'v0.31.0-' '$TMP/espalier/.migrations-skipped' 2>/dev/null"
  assert "42h the gate: byte-identical to a fresh v0.31.0 gate carrying the same commands (run_typecheck a no-op, the discovered build / lint / test bodies intact), executable, parseable, backed up" \
    "diff <(fresh_gate42) <(grep -vE 'node --test / TAP|cargo: the LAST test binary' '$TMP/espalier/hooks/pre-push-gate.sh') >/dev/null && [ -x '$TMP/espalier/hooks/pre-push-gate.sh' ] && bash -n '$TMP/espalier/hooks/pre-push-gate.sh' \
     && grep -q 'touch .built42' '$TMP/espalier/hooks/pre-push-gate.sh' && grep -q \"echo '3 passed'\" '$TMP/espalier/hooks/pre-push-gate.sh' \
     && [ -f '$TMP/espalier/hooks/pre-push-gate.sh.pre-v0.31.bak' ] && ! grep -q 'run_typecheck' '$TMP/espalier/hooks/pre-push-gate.sh.pre-v0.31.bak'"
  assert "42i config: both keys appended 'off' exactly once under one comment block, every earlier key still there" \
    "[ \"\$(grep -c '^ci-verify: off$' '$TMP/espalier/.espalier-config')\" -eq 1 ] && [ \"\$(grep -c '^deploy-verify: off$' '$TMP/espalier/.espalier-config')\" -eq 1 ] \
     && [ \"\$(grep -c 'Optional delivery stages' '$TMP/espalier/.espalier-config')\" -eq 1 ] && grep -q '^max-code-rounds: 3$' '$TMP/espalier/.espalier-config' && grep -q '^canonical-branch: ' '$TMP/espalier/.espalier-config'"
  # 42j: the migrated gate WORKS — executed, not grepped. An in-flight change
  # at Stage 7 makes the hook run its jobs; then the typecheck body is set and
  # must run; then a failing one must block, in both gate modes.
  mkdir -p "$TMP/espalier/changes/feat/push42"
  printf -- '- Current Stage: 7\n- Status: IN_PROGRESS\n' > "$TMP/espalier/changes/feat/push42/pipeline-state.md"
  ( cd "$TMP" && rm -f .built42 .linted42 && bash espalier/hooks/pre-push-gate.sh >/dev/null 2>&1 ); G42_RC=$?
  G42_RAN=no; [ -f "$TMP/.built42" ] && [ -f "$TMP/.linted42" ] && G42_RAN=yes
  sed "s|^  $NOOP42\$|  touch .typed42|" "$TMP/espalier/hooks/pre-push-gate.sh" > "$TMP/g42.tmp" && mv "$TMP/g42.tmp" "$TMP/espalier/hooks/pre-push-gate.sh"
  ( cd "$TMP" && bash espalier/hooks/pre-push-gate.sh >/dev/null 2>&1 ); G42_RC2=$?
  FG42=$( cd "$TMP" && . espalier/hooks/drift-helpers.sh && full_gate espalier/changes/feat/push42; echo "rc=$?" )
  sed 's|^  touch .typed42$|  echo type-broken42; false|' "$TMP/espalier/hooks/pre-push-gate.sh" > "$TMP/g42.tmp" && mv "$TMP/g42.tmp" "$TMP/espalier/hooks/pre-push-gate.sh"
  ( cd "$TMP" && bash espalier/hooks/pre-push-gate.sh >/dev/null 2>"$TMP/err42.txt" ); G42_RC3=$?
  printf 'hook-parallel-gates: yes\n' >> "$TMP/espalier/.espalier-config"
  ( cd "$TMP" && bash espalier/hooks/pre-push-gate.sh >/dev/null 2>"$TMP/err42p.txt" ); G42_RC4=$?
  FG42B=$( cd "$TMP" && . espalier/hooks/drift-helpers.sh && full_gate espalier/changes/feat/push42; echo "rc=$?" )
  grep -v '^hook-parallel-gates:' "$TMP/espalier/.espalier-config" > "$TMP/cfg42.tmp" && mv "$TMP/cfg42.tmp" "$TMP/espalier/.espalier-config"
  sed "s|^  echo type-broken42; false\$|  $NOOP42|" "$TMP/espalier/hooks/pre-push-gate.sh" > "$TMP/g42.tmp" && mv "$TMP/g42.tmp" "$TMP/espalier/hooks/pre-push-gate.sh"
  chmod +x "$TMP/espalier/hooks/pre-push-gate.sh"
  rm -rf "$TMP/espalier/changes/feat/push42" "$TMP/.built42" "$TMP/.linted42" "$TMP/.typed42" "$TMP/err42.txt" "$TMP/err42p.txt"
  assert "42j the migrated gate executed: passes with the no-op (build + lint ran); a real typecheck body runs and full_gate writes PASS with 'typecheck: exit 0'; a failing one blocks the push with 'BLOCKED: Typecheck fails' (exit 2) in the default mode AND under hook-parallel-gates: yes, and full_gate goes red" \
    "[ $G42_RC -eq 0 ] && [ '$G42_RAN' = yes ] && [ $G42_RC2 -eq 0 ] \
     && echo \"\$FG42\" | grep -q '^typecheck: exit 0$' && echo \"\$FG42\" | grep -q '^tests: exit 0 (full suite, 3 counted)$' && echo \"\$FG42\" | grep -q 'rc=0' \
     && [ $G42_RC3 -eq 2 ] && [ $G42_RC4 -eq 2 ] \
     && echo \"\$FG42B\" | grep -q '^typecheck: exit 1 — log: ' && echo \"\$FG42B\" | grep -q 'rc=1'"
  M310_RERUN=$( cd "$TMP" && bash "$MIGRATE310" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  assert "42k re-run is a no-op" "echo \"\$M310_RERUN\" | grep -qi 'nothing to do'"
  assert "42l validate-only passes on the migrated install (check 73 live on a real gate; claude-only total $N_CLAUDE)" \
    "( cd '$TMP' && bash '$BOOTSTRAP' --validate-only --plugin-dir='$PLUGIN_DIR' 2>&1 | grep -qF '[73/$N_CLAUDE] OK   local-verify' ) \
     && ( cd '$TMP' && bash '$BOOTSTRAP' --validate-only --plugin-dir='$PLUGIN_DIR' 2>&1 | grep -q 'Validation: $N_CLAUDE/$N_CLAUDE passed' )"
  assert "42m migrate-skill detection on the migrated install: floor v0.32.0, 'Already fully up to date'" \
    "( cd '$TMP' && bash '$DETECT42' 2>&1 | grep -q 'floor: NEEDS_V0320_PATCH' ) && ( cd '$TMP' && bash '$DETECT42' 2>&1 | grep -q 'Already fully up to date' )"
  [ "$KEEP" != "yes" ] && rm -rf "$TMP"

  # 42n: a value the user already set survives — `ci-verify: on` before the
  # migration is still `on`, once, after it; only the missing key is added.
  TMP=$(mktemp -d -t smoke42k.XXXX)
  seed_v0300_install "$TMP"
  printf 'ci-verify: on\n' >> "$TMP/espalier/.espalier-config"
  ( cd "$TMP" && bash "$MIGRATE310" --yes --plugin-dir="$SCRIPT_DIR/.." >/dev/null 2>&1 )
  OPT42=$( cd "$TMP" && . espalier/hooks/drift-helpers.sh && echo "$(stage_opt ci-verify)/$(stage_opt deploy-verify)" )
  assert "42n a pre-set key survives: ci-verify stays 'on' (one line, stage_opt on), deploy-verify is added 'off'" \
    "[ \"\$(grep -c '^ci-verify:' '$TMP/espalier/.espalier-config')\" -eq 1 ] && grep -qx 'ci-verify: on' '$TMP/espalier/.espalier-config' \
     && grep -qx 'deploy-verify: off' '$TMP/espalier/.espalier-config' && [ '$OPT42' = 'on/off' ]"
  [ "$KEEP" != "yes" ] && rm -rf "$TMP"

  # 42o: a customised gate (a stock section function renamed) is left
  # byte-for-byte with a skip record; the pure copies still land, validation
  # accepts the record, exit_gate reports `typecheck: none`. A plugin whose
  # gate template lost run_typecheck changes nothing at all.
  TMP=$(mktemp -d -t smoke42c.XXXX)
  seed_v0300_install "$TMP"
  sed -i.orig 's/gate_build_lint_section/gate_my_section/g' "$TMP/espalier/hooks/pre-push-gate.sh" && rm -f "$TMP/espalier/hooks/pre-push-gate.sh.orig"
  GATE42_BEFORE=$( shasum "$TMP/espalier/hooks/pre-push-gate.sh" | cut -d' ' -f1 )
  BAD42=$(mktemp -d -t bad42.XXXX)
  cp -R "$SCRIPT_DIR/../skills" "$SCRIPT_DIR" "$BAD42/" 2>/dev/null; mv "$BAD42/$(basename "$SCRIPT_DIR")" "$BAD42/scripts" 2>/dev/null
  sed -i.orig 's/^run_typecheck() {$/run_types() {/' "$BAD42/skills/espalier-init/hook-templates/pre-push-gate.sh"
  SNAP42=$( cd "$TMP" && find espalier -type f | sort | xargs shasum | shasum )
  BAD42_RC=$( cd "$TMP" && bash "$MIGRATE310" --yes --plugin-dir="$BAD42" >/dev/null 2>&1; echo $? )
  SNAP42B=$( cd "$TMP" && find espalier -type f | sort | xargs shasum | shasum )
  M310_CUST=$( cd "$TMP" && bash "$MIGRATE310" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 ); M310_CUST_RC=$?
  GATE42_AFTER=$( shasum "$TMP/espalier/hooks/pre-push-gate.sh" | cut -d' ' -f1 )
  EG42=$( cd "$TMP" && . espalier/hooks/drift-helpers.sh && exit_gate .; echo "rc=$?" )
  M310_CUST2=$( cd "$TMP" && bash "$MIGRATE310" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  assert "42o a plugin whose gate template lost run_typecheck fails with the install untouched; the real one leaves a customised gate byte-for-byte with a skip record, still refreshes the pure copies and writes the keys; exit_gate reports 'typecheck: none' (rc 0); validation passes on the record; re-run a no-op" \
    "[ '$BAD42_RC' != 0 ] && [ \"\$SNAP42\" = \"\$SNAP42B\" ] \
     && [ $M310_CUST_RC -eq 0 ] && [ \"\$GATE42_BEFORE\" = \"\$GATE42_AFTER\" ] && grep -qF 'v0.31.0-gate-typecheck' '$TMP/espalier/.migrations-skipped' \
     && [ ! -f '$TMP/espalier/hooks/pre-push-gate.sh.pre-v0.31.bak' ] \
     && cmp -s '$HTPL42/drift-helpers.sh' '$TMP/espalier/hooks/drift-helpers.sh' && grep -qx 'ci-verify: off' '$TMP/espalier/.espalier-config' \
     && echo \"\$EG42\" | grep -q '^typecheck: none$' && echo \"\$EG42\" | grep -q 'rc=0' \
     && ( cd '$TMP' && bash '$BOOTSTRAP' --validate-only --plugin-dir='$PLUGIN_DIR' 2>&1 | grep -q 'Validation: $N_CLAUDE/$N_CLAUDE passed' ) \
     && echo \"\$M310_CUST2\" | grep -qi 'nothing to do'"
  [ "$KEEP" != "yes" ] && rm -rf "$TMP" "$BAD42"
fi
rm -f "$DETECT42"

# ─── Test 43: v0.32.0 lane triage ────────────────────────────────────────────
echo "Test 43: v0.32.0 quick lane + triage (templates + install + migration)"
MIGRATE320="$SCRIPT_DIR/migrate-v0.31.0-to-v0.32.0.sh"
TPL43="$SCRIPT_DIR/../skills/espalier-init/templates"
HTPL43="$SCRIPT_DIR/../skills/espalier-init/hook-templates"
DETECT43=$(mktemp -t detect43.XXXX)
awk '/^### Step 1: Preflight/{s=1} s && /^### Step 2/{exit} s' "$SCRIPT_DIR/../skills/espalier-migrate/SKILL.md" \
  | awk '/^```bash/{b=1; next} /^```/{b=0; next} b' > "$DETECT43"

# 43a: the templates — both stage files exist, the router and the contract
# route to them, the helpers carry no promotion function, the simple lane and
# the fix lane are untouched, the eleven headings stand.
assert "43a templates: stages/triage.md carries the four questions and picks quick | full (no dirty-tree fallback, no promotion); stages/quick.md carries '- Mode: quick', the routing line, the QUICK MODE prompt line, [quick-escalate] and the REROUTED row; the router has the triage and quick-lane steps, --full, --quick and both table rows; pipeline.md names both stage files and keeps its eleven stage headings; drift-helpers defines no triage_promote; simple.md and the fix lane do not mention triage" \
  "grep -qF 'stage_opt triage' '$TPL43/skills/espalier-stages/triage.md' && grep -qF 'Sensitive floor' '$TPL43/skills/espalier-stages/triage.md' \
   && grep -qF 'triage: quick —' '$TPL43/skills/espalier-stages/triage.md' && grep -qF 'triage: full —' '$TPL43/skills/espalier-stages/triage.md' \
   && ! grep -qF 'triage_promote' '$TPL43/skills/espalier-stages/triage.md' && ! grep -qF 'is not available' '$TPL43/skills/espalier-stages/triage.md' \
   && grep -qF -- '- Mode: quick' '$TPL43/skills/espalier-stages/quick.md' && grep -qF -- '- Routed: ' '$TPL43/skills/espalier-stages/quick.md' \
   && grep -qF 'QUICK MODE:' '$TPL43/skills/espalier-stages/quick.md' && grep -qF '[quick-escalate]' '$TPL43/skills/espalier-stages/quick.md' && grep -qF 'REROUTED' '$TPL43/skills/espalier-stages/quick.md' \
   && grep -qF 'stages/triage.md' '$TPL43/skills/espalier.md' && grep -qF 'stages/quick.md' '$TPL43/skills/espalier.md' \
   && grep -qF '| \`--full\` |' '$TPL43/skills/espalier.md' && grep -qF 'FULL_MODE=yes' '$TPL43/skills/espalier.md' \
   && grep -qF '| \`--quick\` |' '$TPL43/skills/espalier.md' && grep -qF 'QUICK_MODE=yes' '$TPL43/skills/espalier.md' \
   && grep -qF 'stages/triage.md' '$TPL43/pipeline.md' && grep -qF 'stages/quick.md' '$TPL43/pipeline.md' && [ \"\$(grep -cE '^### [0-9]+(\\.5)?\\.? ' '$TPL43/pipeline.md')\" -eq 11 ] \
   && ! grep -q 'triage_promote' '$HTPL43/drift-helpers.sh' && bash -n '$HTPL43/drift-helpers.sh' \
   && ! grep -qi 'triage' '$TPL43/skills/espalier-stages/simple.md' && ! grep -qi 'triage' '$TPL43/skills/espalier-fix.md'"

# 43a2: a re-bootstrap over a config that has no `triage:` key (an install
# that predates v0.32) appends it OFF — only a config written fresh starts on.
TMP43R=$(mktemp -d -t smoke43r.XXXX)
make_smoke_repo "$TMP43R"
simulate_llm_writes "$TMP43R" typescript
( cd "$TMP43R" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=claude --yes --force >/dev/null 2>&1 )
grep -v -e '^triage:' -e '^# Lane triage' "$TMP43R/espalier/.espalier-config" > "$TMP43R/cfg.tmp" && mv "$TMP43R/cfg.tmp" "$TMP43R/espalier/.espalier-config"
( cd "$TMP43R" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=claude --yes --force >/dev/null 2>&1 )
OPT43R=$( cd "$TMP43R" && . espalier/hooks/drift-helpers.sh && stage_opt triage )
assert "43a2 re-bootstrap over a config without the key: 'triage: off' appended exactly once, stage_opt off — an existing install is never switched on unasked" \
  "[ \"\$(grep -c '^triage:' '$TMP43R/espalier/.espalier-config')\" -eq 1 ] && grep -qx 'triage: off' '$TMP43R/espalier/.espalier-config' && [ '$OPT43R' = off ]"
rm -rf "$TMP43R"

# 43b-e: fresh install — both stage files land as byte copies, the config
# carries the key ON exactly once, check 74 is live, detection reports the
# floor, the migration has nothing to do, and check 74 fails closed without
# either stage file.
TMP=$(mktemp -d -t smoke43.XXXX)
make_smoke_repo "$TMP"
simulate_llm_writes "$TMP" typescript
M43_OUT=$( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=claude --yes --force 2>&1 )
OPT43=$( cd "$TMP" && . espalier/hooks/drift-helpers.sh && stage_opt triage )
assert "43b fresh install: stages/triage.md / quick.md / the router / pipeline.md / drift-helpers are byte copies, 'triage: on' once (stage_opt on), check 74 OK, total $N_CLAUDE" \
  "cmp -s '$TPL43/skills/espalier-stages/triage.md' '$TMP/espalier/skills/espalier/stages/triage.md' \
   && cmp -s '$TPL43/skills/espalier-stages/quick.md' '$TMP/espalier/skills/espalier/stages/quick.md' \
   && cmp -s '$TPL43/skills/espalier.md' '$TMP/espalier/skills/espalier/SKILL.md' && cmp -s '$TPL43/pipeline.md' '$TMP/espalier/pipeline.md' \
   && cmp -s '$HTPL43/drift-helpers.sh' '$TMP/espalier/hooks/drift-helpers.sh' \
   && [ \"\$(grep -c '^triage: on$' '$TMP/espalier/.espalier-config')\" -eq 1 ] && [ \"\$(grep -c '^triage:' '$TMP/espalier/.espalier-config')\" -eq 1 ] && [ '$OPT43' = on ] \
   && echo \"\$M43_OUT\" | grep -qF '[74/$N_CLAUDE] OK   triage' && echo \"\$M43_OUT\" | grep -q 'Validation: $N_CLAUDE/$N_CLAUDE passed'"
# 43a3: a skill body is argument-substituted by the harness — `$0`..`$9`
# become the words of the invocation. No skill template, and neither plugin
# SKILL, may carry a positional (awk fields read $(N), shell ${N}); the
# installed copies are byte copies, so they carry none either.
assert "43a3 no positional \$N in any skill body (templates/skills/*.md, the init and migrate SKILLs, the installed SKILL.md files)" \
  "! grep -n '\$[0-9]' '$TPL43'/skills/*.md '$SCRIPT_DIR/../skills/espalier-init/SKILL.md' '$SCRIPT_DIR/../skills/espalier-migrate/SKILL.md' \
   && ! grep -n '\$[0-9]' '$TMP'/espalier/skills/espalier/SKILL.md '$TMP'/espalier/skills/espalier-fix/SKILL.md '$TMP'/espalier/skills/espalier-prune/SKILL.md '$TMP'/espalier/skills/espalier-ask/SKILL.md \
   && grep -qF 'about the flow, not the file' '$TMP/espalier/skills/espalier/stages/triage.md'"
KX43=$( cd "$TMP" && . espalier/hooks/drift-helpers.sh && knowledge_external )
SA43=$( cd "$TMP" && . espalier/hooks/drift-helpers.sh && stage_opt section-approval )
assert "43b3 fresh install: 'section-approval: on' once (stage_opt on); the gate and the fix SKILL carry the section walk" \
  "[ \"\$(grep -c '^section-approval: on$' '$TMP/espalier/.espalier-config')\" -eq 1 ] && [ \"\$(grep -c '^section-approval:' '$TMP/espalier/.espalier-config')\" -eq 1 ] && [ '$SA43' = on ] \
   && grep -qF -- '- Section-Approval:' '$TMP/espalier/skills/espalier/stages/1-2-requirements.md' && grep -qF 'step 1a' '$TMP/espalier/skills/espalier-fix/SKILL.md'"
assert "43b2 fresh install: espalier/knowledge/README.md written, no entry (knowledge_index empty), 'knowledge-external: none' once (knowledge_external none), check 75 OK; espalier-pr.sh and the requirements SKILL are byte copies" \
  "grep -qx '# Knowledge' '$TMP/espalier/knowledge/README.md' && [ -z \"\$(cd '$TMP' && . espalier/hooks/drift-helpers.sh && knowledge_index)\" ] \
   && [ \"\$(grep -c '^knowledge-external: none$' '$TMP/espalier/.espalier-config')\" -eq 1 ] && [ '$KX43' = none ] \
   && echo \"\$M43_OUT\" | grep -qF '[75/$N_CLAUDE] OK   plan-knowledge' \
   && cmp -s '$HTPL43/espalier-pr.sh' '$TMP/espalier/hooks/espalier-pr.sh' && cmp -s '$TPL43/skills/espalier-requirements.md' '$TMP/espalier/skills/espalier-requirements/SKILL.md'"
( cd "$TMP" && . espalier/hooks/drift-helpers.sh && knowledge_add keep-me "refund" "An entry the project wrote" >/dev/null )
M43_ALL=$( cd "$TMP" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=claude,codex,copilot --yes --force 2>&1 )
assert "43c2 re-bootstrap leaves the knowledge store alone: the project's entry survives and still matches, the key still once" \
  "( cd '$TMP' && . espalier/hooks/drift-helpers.sh && echo 'issue a refund' | knowledge_match | grep -qF '→ keep-me.md' ) && [ -f '$TMP/espalier/knowledge/keep-me.md' ] && [ \"\$(grep -c '^knowledge-external:' '$TMP/espalier/.espalier-config')\" -eq 1 ] \
   && echo \"\$M43_ALL\" | grep -qF '[75/$N_ALL] OK   plan-knowledge'"
assert "43c re-run with all platforms: total $N_ALL, the key still once (a re-bootstrap appends nothing twice)" \
  "echo \"\$M43_ALL\" | grep -q 'Validation: $N_ALL/$N_ALL passed' && echo \"\$M43_ALL\" | grep -qF '[74/$N_ALL] OK   triage' \
   && [ \"\$(grep -c '^triage:' '$TMP/espalier/.espalier-config')\" -eq 1 ]"
# a real init writes the reviewer and the auditor from the current templates (the smoke stubs are not)
sed 's/{project_name}/Smoke43/g' "$TPL43/agents/harness-reviewer.md" > "$TMP/espalier/agents/harness-reviewer.md"
sed 's/{project_name}/Smoke43/g' "$TPL43/agents/harness-security.md" > "$TMP/espalier/agents/harness-security.md"
M320_FRESH=$( cd "$TMP" && bash "$MIGRATE320" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 ); M320_FRESH_RC=$?
assert "43d fresh install: detection floor v0.32.0 + 'Already fully up to date'; the migration has nothing to do, writes no backup and leaves 'triage: on' alone" \
  "( cd '$TMP' && bash '$DETECT43' 2>&1 | grep -q 'floor: NEEDS_V0320_PATCH' ) && ( cd '$TMP' && bash '$DETECT43' 2>&1 | grep -q 'Already fully up to date' ) \
   && [ $M320_FRESH_RC -eq 0 ] && echo \"\$M320_FRESH\" | grep -qi 'nothing to do' \
   && ! find '$TMP/espalier' -name '*.pre-v0.32.bak' | grep -q . && grep -qx 'triage: on' '$TMP/espalier/.espalier-config'"
# 43e: check 74 reads the files, not the key — off is a valid choice; a
# missing stage file is not, and neither is a router that does not name one.
sed 's/^triage: on$/triage: off/' "$TMP/espalier/.espalier-config" > "$TMP/cfg43.tmp" && mv "$TMP/cfg43.tmp" "$TMP/espalier/.espalier-config"
V43_OFF=$( cd "$TMP" && bash "$BOOTSTRAP" --validate-only --plugin-dir="$PLUGIN_DIR" 2>&1 )
mv "$TMP/espalier/skills/espalier/stages/triage.md" "$TMP/triage43.md"
V43_NOTRIAGE=$( cd "$TMP" && bash "$BOOTSTRAP" --validate-only --plugin-dir="$PLUGIN_DIR" 2>&1 )
mv "$TMP/triage43.md" "$TMP/espalier/skills/espalier/stages/triage.md"
mv "$TMP/espalier/skills/espalier/stages/quick.md" "$TMP/quick43.md"
V43_NOQUICK=$( cd "$TMP" && bash "$BOOTSTRAP" --validate-only --plugin-dir="$PLUGIN_DIR" 2>&1 )
mv "$TMP/quick43.md" "$TMP/espalier/skills/espalier/stages/quick.md"
sed 's|stages/quick\.md|stages/q.md|g' "$TMP/espalier/skills/espalier/SKILL.md" > "$TMP/sk43.tmp" && mv "$TMP/sk43.tmp" "$TMP/espalier/skills/espalier/SKILL.md"
V43_NOROUTE=$( cd "$TMP" && bash "$BOOTSTRAP" --validate-only --plugin-dir="$PLUGIN_DIR" 2>&1 )
assert "43e check 74: OK with the key off (user-owned, not checked); FAIL without stages/triage.md; FAIL without stages/quick.md; FAIL when the router does not name stages/quick.md" \
  "echo \"\$V43_OFF\" | grep -qF '[74/$N_ALL] OK   triage' && echo \"\$V43_NOTRIAGE\" | grep -qF '[74/$N_ALL] FAIL triage' \
   && echo \"\$V43_NOQUICK\" | grep -qF '[74/$N_ALL] FAIL triage' && echo \"\$V43_NOROUTE\" | grep -qF '[74/$N_ALL] FAIL triage'"
# 43e2: check 75 fails closed without the store, and without a helper.
mv "$TMP/espalier/knowledge" "$TMP/kn43"
V43_NOIDX=$( cd "$TMP" && bash "$BOOTSTRAP" --validate-only --plugin-dir="$PLUGIN_DIR" 2>&1 )
mv "$TMP/kn43" "$TMP/espalier/knowledge"
V43_IDX=$( cd "$TMP" && bash "$BOOTSTRAP" --validate-only --plugin-dir="$PLUGIN_DIR" 2>&1 )
sed 's/^knowledge_add()/knowledge_addx()/' "$TMP/espalier/hooks/drift-helpers.sh" > "$TMP/dh43.tmp" && mv "$TMP/dh43.tmp" "$TMP/espalier/hooks/drift-helpers.sh"
V43_NOFN=$( cd "$TMP" && bash "$BOOTSTRAP" --validate-only --plugin-dir="$PLUGIN_DIR" 2>&1 )
assert "43e2 check 75: OK on the install; FAIL without espalier/knowledge/; FAIL when drift-helpers.sh lacks knowledge_add" \
  "echo \"\$V43_IDX\" | grep -qF '[75/$N_ALL] OK   plan-knowledge' && echo \"\$V43_NOIDX\" | grep -qF '[75/$N_ALL] FAIL plan-knowledge' && echo \"\$V43_NOFN\" | grep -qF '[75/$N_ALL] FAIL plan-knowledge'"
[ "$KEEP" != "yes" ] && rm -rf "$TMP"

# 43f-l: migration v0.31.0 → v0.32.0 on a REAL v0.31.0 install — every file
# this release changes taken from the v0.31.0 tag (the release commit as
# fallback), the two new stage files removed, the triage key and its comment
# block stripped.
V0310_REF43=""
for ref in v0.31.0 3b68061; do
  if git -C "$SCRIPT_DIR/.." rev-parse -q --verify "$ref^{commit}" >/dev/null 2>&1; then V0310_REF43="$ref"; break; fi
done
PURE43="templates/pipeline.md:espalier/pipeline.md
templates/skills/espalier.md:espalier/skills/espalier/SKILL.md
hook-templates/drift-helpers.sh:espalier/hooks/drift-helpers.sh
hook-templates/espalier-pr.sh:espalier/hooks/espalier-pr.sh
templates/skills/espalier-requirements.md:espalier/skills/espalier-requirements/SKILL.md
templates/skills/espalier-stages/1-2-requirements.md:espalier/skills/espalier/stages/1-2-requirements.md
templates/skills/espalier-stages/3-coding.md:espalier/skills/espalier/stages/3-coding.md
templates/skills/espalier-stages/4-panel.md:espalier/skills/espalier/stages/4-panel.md
templates/skills/espalier-stages/simple.md:espalier/skills/espalier/stages/simple.md
templates/skills/espalier-stages/7-10-delivery.md:espalier/skills/espalier/stages/7-10-delivery.md
templates/skills/espalier-fix.md:espalier/skills/espalier-fix/SKILL.md
templates/skills/espalier-prune.md:espalier/skills/espalier-prune/SKILL.md
templates/skills/espalier-simplify.md:espalier/skills/espalier-simplify/SKILL.md
templates/skills/espalier-ask.md:espalier/skills/espalier-ask/SKILL.md
hook-templates/pre-push-gate-wrapper.sh:espalier/hooks/pre-push-gate-wrapper.sh
templates/agents/modes/wiki-sweep.md:espalier/agents/modes/wiki-sweep.md"
seed_v0310_install() {  # DIR — a v0.31.0-shaped install (fresh bootstrap, then the v0.31.0 files over it)
  local dir="$1" pair
  show43() { git -C "$SCRIPT_DIR/.." show "${V0310_REF43}:skills/espalier-init/$1"; }
  make_smoke_repo "$dir"; simulate_llm_writes "$dir" typescript
  ( cd "$dir" && bash "$BOOTSTRAP" --lang=typescript --merge-decision=ask-later --plugin-dir="$PLUGIN_DIR" --platforms=claude --yes --force >/dev/null 2>&1 )
  for pair in $PURE43; do
    show43 "${pair%%:*}" > "$dir/${pair##*:}"
  done
  # the reviewer is written at init from the template (project name filled in)
  show43 templates/agents/harness-reviewer.md | sed 's/{project_name}/Smoke43/g' > "$dir/espalier/agents/harness-reviewer.md"
  show43 templates/agents/harness-security.md | sed 's/{project_name}/Smoke43/g' > "$dir/espalier/agents/harness-security.md"
  rm -f "$dir/espalier/skills/espalier/stages/triage.md" "$dir/espalier/skills/espalier/stages/quick.md"
  rm -rf "$dir/espalier/knowledge"
  grep -v '^- Status: IN_PROGRESS$' "$dir/espalier/changes/_template/pipeline-state.md" > "$dir/st43.tmp" && mv "$dir/st43.tmp" "$dir/espalier/changes/_template/pipeline-state.md"
  grep -vE '^triage:|^section-approval:|Section approval \(v0\.32\)|^# requirement and the task plan one section|^# Off: one summary, one question|Lane triage \(v0\.32\)|^# lane or the full pipeline by reach|^# force a lane\. Off:|^knowledge-external:|^# Knowledge \(v0\.32\)|^# only on a human yes at Stage 10|^# a tool of its own, name it here|^# `mcp:<server>`' "$dir/espalier/.espalier-config" > "$dir/cfg43.tmp" && mv "$dir/cfg43.tmp" "$dir/espalier/.espalier-config"
  ( cd "$dir" && git add -A >/dev/null && gitq commit -qm v0310 >/dev/null )
}
if [ -z "$V0310_REF43" ]; then
  skip "43f-n (no v0.31.0 ref in this clone — shallow checkout?)"
else
  TMP=$(mktemp -d -t smoke43m.XXXX)
  seed_v0310_install "$TMP"
  mkdir -p "$TMP/espalier/changes/feat/inflight"
  printf -- '- Current Stage: 4\n- Status: IN_PROGRESS\n' > "$TMP/espalier/changes/feat/inflight/pipeline-state.md"
  assert "43f the seed is a real v0.31.0 install: no stages/triage.md, no stages/quick.md, no triage key, the router names neither stage file, simple.md is the tag's; validation fails check 74; detection BEFORE migration flags v0.32.0 (floor v0.31.0)" \
    "[ ! -e '$TMP/espalier/skills/espalier/stages/triage.md' ] && [ ! -e '$TMP/espalier/skills/espalier/stages/quick.md' ] \
     && ! grep -q 'triage' '$TMP/espalier/.espalier-config' && ! grep -qF 'stages/triage.md' '$TMP/espalier/skills/espalier/SKILL.md' && ! grep -qF 'stages/quick.md' '$TMP/espalier/skills/espalier/SKILL.md' \
     && git -C '$SCRIPT_DIR/..' show '${V0310_REF43}:skills/espalier-init/templates/skills/espalier-stages/simple.md' | cmp -s - '$TMP/espalier/skills/espalier/stages/simple.md' \
     && ( cd '$TMP' && bash '$BOOTSTRAP' --validate-only --plugin-dir='$PLUGIN_DIR' 2>&1 | grep -qF '[74/$N_CLAUDE] FAIL triage' ) \
     && ( cd '$TMP' && bash '$DETECT43' 2>&1 | grep -q 'floor: NEEDS_V0310_PATCH' ) && ! ( cd '$TMP' && bash '$DETECT43' 2>&1 | grep -q 'Already fully up to date' )"
  SNAP43=$( cd "$TMP" && find espalier -type f | sort | xargs shasum | shasum )
  M320_DRY=$( cd "$TMP" && bash "$MIGRATE320" --dry-run --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  SNAP43B=$( cd "$TMP" && find espalier -type f | sort | xargs shasum | shasum )
  M320_OUT=$( cd "$TMP" && bash "$MIGRATE320" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 ); M320_RC=$?
  rm -rf "$TMP/espalier/changes/feat/inflight"
  M320_IDENT=yes
  for pair in $PURE43 templates/skills/espalier-stages/triage.md:espalier/skills/espalier/stages/triage.md templates/skills/espalier-stages/quick.md:espalier/skills/espalier/stages/quick.md; do
    cmp -s "$SCRIPT_DIR/../skills/espalier-init/${pair%%:*}" "$TMP/${pair##*:}" || M320_IDENT="no:${pair##*:}"
  done
  assert "43g dry-run changes nothing and says triage stays OFF + names the in-flight change; apply exits 0 with every pure copy byte-identical to a fresh v0.32.0 one, a backup for each replaced file (simple.md among them) and none for the two new ones, no skip record" \
    "[ \"\$SNAP43\" = \"\$SNAP43B\" ] && echo \"\$M320_DRY\" | grep -q 'triage is OFF' && echo \"\$M320_DRY\" | grep -q 'feat/inflight' \
     && [ $M320_RC -eq 0 ] && [ '$M320_IDENT' = yes ] && echo \"\$M320_OUT\" | grep -q 'triage is OFF' && echo \"\$M320_OUT\" | grep -q 'feat/inflight' \
     && [ -f '$TMP/espalier/pipeline.md.pre-v0.32.bak' ] && [ -f '$TMP/espalier/hooks/drift-helpers.sh.pre-v0.32.bak' ] \
     && [ -f '$TMP/espalier/skills/espalier/SKILL.md.pre-v0.32.bak' ] && [ -f '$TMP/espalier/skills/espalier/stages/simple.md.pre-v0.32.bak' ] \
     && [ ! -e '$TMP/espalier/skills/espalier/stages/triage.md.pre-v0.32.bak' ] && [ ! -e '$TMP/espalier/skills/espalier/stages/quick.md.pre-v0.32.bak' ] \
     && ! grep -qF 'v0.32.0-' '$TMP/espalier/.migrations-skipped' 2>/dev/null"
  KX43M=$( cd "$TMP" && . espalier/hooks/drift-helpers.sh && knowledge_external )
  assert "43g2 the migrated install has the knowledge store: README.md, 'knowledge-external: none' once under one comment block (knowledge_external none), a backup for each of the five further replaced files, check 75 OK" \
    "grep -qx '# Knowledge' '$TMP/espalier/knowledge/README.md' && [ \"\$(grep -c '^knowledge-external: none$' '$TMP/espalier/.espalier-config')\" -eq 1 ] \
     && [ \"\$(grep -c 'Knowledge (v0.32)' '$TMP/espalier/.espalier-config')\" -eq 1 ] && [ '$KX43M' = none ] \
     && [ -f '$TMP/espalier/hooks/espalier-pr.sh.pre-v0.32.bak' ] && [ -f '$TMP/espalier/skills/espalier-requirements/SKILL.md.pre-v0.32.bak' ] \
     && [ -f '$TMP/espalier/skills/espalier/stages/1-2-requirements.md.pre-v0.32.bak' ] && [ -f '$TMP/espalier/skills/espalier/stages/3-coding.md.pre-v0.32.bak' ] \
     && [ -f '$TMP/espalier/skills/espalier/stages/7-10-delivery.md.pre-v0.32.bak' ] && [ -x '$TMP/espalier/hooks/espalier-pr.sh' ] \
     && ( cd '$TMP' && bash '$BOOTSTRAP' --validate-only --plugin-dir='$PLUGIN_DIR' 2>&1 | grep -qF '[75/$N_CLAUDE] OK   plan-knowledge' )"
  assert "43g3 the migrated install carries the live-run fixes: the state template has '- Status: IN_PROGRESS' once, drift-helpers.sh defines stage_row and change_branch, the router and the fix SKILL name them, and a gate that carries the count line gains the node / TAP fallback after each one (a gate without it is left alone)" \
    "[ \"\$(grep -c '^- Status: IN_PROGRESS$' '$TMP/espalier/changes/_template/pipeline-state.md')\" -eq 1 ] \
     && grep -q '^stage_row()' '$TMP/espalier/hooks/drift-helpers.sh' && grep -q '^change_branch()' '$TMP/espalier/hooks/drift-helpers.sh' \
     && grep -qF 'stage_row \"\$TYPE\" \"\$SLUG\"' '$TMP/espalier/skills/espalier/SKILL.md' && grep -qF 'change_branch fix' '$TMP/espalier/skills/espalier-fix/SKILL.md' \
     && [ \"\$(grep -c 'specs)..| grep -oE .\\[0-9\\]+. | tail -1)' '$TMP/espalier/hooks/pre-push-gate.sh')\" -eq \"\$(grep -c 'node --test / TAP' '$TMP/espalier/hooks/pre-push-gate.sh')\" ] \
     && bash -n '$TMP/espalier/hooks/pre-push-gate.sh'"
  assert "43g4 the migrated install carries the human-involvement rules: the gate offers a step-by-step approval and records Task-Pace, Stage 3 defines the per-task checkpoint (four answers, docs corrected before code) and the PLAN GAP stop, the contract and the router name them" \
    "grep -qF 'Approve, step by step' '$TMP/espalier/skills/espalier/stages/1-2-requirements.md' && grep -qF -- '- Task-Pace: step | all' '$TMP/espalier/skills/espalier/stages/1-2-requirements.md' \
     && grep -qF '### Task pace' '$TMP/espalier/skills/espalier/stages/3-coding.md' && grep -qF 'TASK-CONFIRMED' '$TMP/espalier/skills/espalier/stages/3-coding.md' \
     && grep -qF 'Stop here — nothing is lost' '$TMP/espalier/skills/espalier/stages/3-coding.md' && grep -qF 'PLAN GAP: the task block' '$TMP/espalier/skills/espalier/stages/3-coding.md' \
     && grep -qF 'BLOCKED-ON-REQUIREMENT: plan T{n}' '$TMP/espalier/skills/espalier/stages/3-coding.md' \
     && grep -qF 'Task-Pace: step | all' '$TMP/espalier/pipeline.md' && grep -qF 'Where the human decides in a full run' '$TMP/espalier/skills/espalier/SKILL.md'"
  assert "43g5 the migrated install grills in the triage step: triage.md runs the grill before the estimate and prints its record, Fit reads the grill's verdict, the grill SKILL carries the deferred write, the requirements SKILL does not grill twice, the quick brief is written from the record" \
    "grep -qF '### The grill (first' '$TMP/espalier/skills/espalier/stages/triage.md' && grep -qF 'reqs_path: pending' '$TMP/espalier/skills/espalier/stages/triage.md' \
     && grep -qF 'the grill left nothing open' '$TMP/espalier/skills/espalier/stages/triage.md' \
     && [ \"\$(awk '/^### The grill \\(first/{g=NR} /^### The estimate/{e=NR} END{print (g && e && g<e) ? 1 : 0}' '$TMP/espalier/skills/espalier/stages/triage.md')\" -eq 1 ] \
     && grep -qF 'Deferred write (\`reqs_path: pending\`)' '$TMP/espalier/skills/espalier-grill/SKILL.md' \
     && grep -qF 'do NOT invoke the grill again' '$TMP/espalier/skills/espalier-requirements/SKILL.md' \
     && grep -qF \"grill record's \\\`decided:\\\` lines\" '$TMP/espalier/skills/espalier/stages/quick.md'"
  OPT43S=$( cd "$TMP" && . espalier/hooks/drift-helpers.sh && stage_opt section-approval )
  assert "43g6 the migrated install approves section by section: the gate carries the walk (full text, four answers, the Section-Approval line), the fix lane, the simple lane, the contract and the router name it, and the key is appended 'on' exactly once under one comment block (stage_opt on)" \
    "grep -qF '1a. **Section by section (the default).**' '$TMP/espalier/skills/espalier/stages/1-2-requirements.md' && grep -qF 'Show the rest at once' '$TMP/espalier/skills/espalier/stages/1-2-requirements.md' \
     && grep -qF -- '- Section-Approval: {n} shown, {c} changed' '$TMP/espalier/skills/espalier/stages/1-2-requirements.md' \
     && grep -qF 'section-approval: on' '$TMP/espalier/skills/espalier-fix/SKILL.md' && grep -qF 'section-approval: on' '$TMP/espalier/pipeline.md' \
     && grep -qF 'section-approval: on' '$TMP/espalier/skills/espalier/SKILL.md' \
     && [ \"\$(grep -c '^section-approval: on$' '$TMP/espalier/.espalier-config')\" -eq 1 ] && [ \"\$(grep -c '^section-approval:' '$TMP/espalier/.espalier-config')\" -eq 1 ] \
     && [ \"\$(grep -c 'Section approval (v0.32)' '$TMP/espalier/.espalier-config')\" -eq 1 ] && [ '$OPT43S' = on ]"
  assert "43g7 the migrated install reviews in two steps: the panel stage carries the SPEC FIRST line, the SPEC gate read and QUALITY NOT YET RUN; the reviewer (written at init) gained step 2a and the Spec Compliance Review and is now the current template with the project's name, with a backup; the contract and the fix SKILL name the two steps" \
    "grep -qF 'SPEC FIRST: run your Spec Compliance Review' '$TMP/espalier/skills/espalier/stages/4-panel.md' && grep -qF \"grep '^SPEC:' review-record.md\" '$TMP/espalier/skills/espalier/stages/4-panel.md' \
     && grep -qF 'QUALITY NOT YET RUN:' '$TMP/espalier/skills/espalier/stages/4-panel.md' \
     && sed 's/{project_name}/Smoke43/g' '$TPL43/agents/harness-reviewer.md' | cmp -s - '$TMP/espalier/agents/harness-reviewer.md' \
     && [ \"\$(grep -c '^## Spec Compliance Review (first' '$TMP/espalier/agents/harness-reviewer.md')\" -eq 1 ] && [ \"\$(grep -c '^2a\\. Run the' '$TMP/espalier/agents/harness-reviewer.md')\" -eq 1 ] \
     && [ -f '$TMP/espalier/agents/harness-reviewer.md.pre-v0.32.bak' ] && ! grep -qF 'Spec Compliance Review' '$TMP/espalier/agents/harness-reviewer.md.pre-v0.32.bak' \
     && grep -qF 'Two steps, in order:' '$TMP/espalier/pipeline.md' && grep -qF 'SPEC FIRST:' '$TMP/espalier/skills/espalier-fix/SKILL.md' \
     && grep -qF '## Spec correction' '$TMP/espalier/skills/espalier-fix/SKILL.md' && grep -qF 'SPEC CORRECTION:' '$TMP/espalier/skills/espalier-fix/SKILL.md'"
  OPT43M=$( cd "$TMP" && . espalier/hooks/drift-helpers.sh && stage_opt triage )
  assert "43h config: the key appended 'off' exactly once under one comment block (stage_opt off), every earlier key still there" \
    "[ \"\$(grep -c '^triage: off$' '$TMP/espalier/.espalier-config')\" -eq 1 ] && [ \"\$(grep -c '^triage:' '$TMP/espalier/.espalier-config')\" -eq 1 ] \
     && [ \"\$(grep -c 'Lane triage (v0.32)' '$TMP/espalier/.espalier-config')\" -eq 1 ] && [ '$OPT43M' = off ] \
     && grep -q '^max-code-rounds: 3$' '$TMP/espalier/.espalier-config' && grep -q '^ci-verify: off$' '$TMP/espalier/.espalier-config' && grep -q '^canonical-branch: ' '$TMP/espalier/.espalier-config'"
  # 43i: the simple lane changes in TWO places — its reviewer gate reads the
  # SPEC line, as the quick lane's does, and its SIMPLE MODE prompt line tells
  # the lone reviewer to check abuse-test coverage itself (the panel prompt
  # defers that to a contract review this lane never runs); nothing else
  # differs from the v0.31.0 file, and the helpers carry no promotion function.
  assert "43i the migrated install: stages/simple.md is the current template, reads the reviewer's SPEC line, and still carries the settled simple-mode rules (nothing is ever committed, the coder runs no git, no security auditor, Approve commits nothing); drift-helpers.sh defines no triage_promote" \
    "cmp -s '$TPL43/skills/espalier-stages/simple.md' '$TMP/espalier/skills/espalier/stages/simple.md' \
     && grep -qF 'line read first' '$TMP/espalier/skills/espalier/stages/simple.md' && grep -qF 'defers abuse-test coverage does NOT apply' '$TMP/espalier/skills/espalier/stages/simple.md' \
     && grep -qF 'nothing is ever committed in this mode' '$TMP/espalier/skills/espalier/stages/simple.md' && grep -qF 'SIMPLE MODE: do NOT run git at all' '$TMP/espalier/skills/espalier/stages/simple.md' \
     && grep -qF 'SIMPLE MODE: there is no security auditor' '$TMP/espalier/skills/espalier/stages/simple.md' && grep -qF 'I commit nothing' '$TMP/espalier/skills/espalier/stages/simple.md' \
     && ! grep -q 'triage_promote' '$TMP/espalier/hooks/drift-helpers.sh'"
  # 43i2: the whole-repo review fixes reach a migrated install — the push
  # wrapper that catches every spelling of `git push` (still executable), the
  # sweep mode file's spec-correction rule, the gate's zero-count correction
  # after each count line, the reviewer's deviation review inside the spec
  # step, and the helpers Stage 3 now calls.
  assert "43i2 the migrated install carries the review fixes: the push wrapper matches by PUSH_RE and is executable; wiki-sweep.md has the spec-correction rule; the gate has the zero-count correction after each count line; the reviewer runs the Deviation Review inside step 2a; drift-helpers.sh defines report_combine; Stage 3 records Base-Ref and TASK-DONE; Stage 7 reads the push target" \
    "grep -qF 'PUSH_RE=' '$TMP/espalier/hooks/pre-push-gate-wrapper.sh' && [ -x '$TMP/espalier/hooks/pre-push-gate-wrapper.sh' ] \
     && grep -qF 'Spec corrections are required patches' '$TMP/espalier/agents/modes/wiki-sweep.md' \
     && [ \"\$(grep -c 'node --test / TAP' '$TMP/espalier/hooks/pre-push-gate.sh')\" -eq \"\$(grep -c 'cargo: the LAST test binary' '$TMP/espalier/hooks/pre-push-gate.sh')\" ] \
     && grep -qF 'is run HERE' '$TMP/espalier/agents/harness-reviewer.md' \
     && grep -q '^report_combine()' '$TMP/espalier/hooks/drift-helpers.sh' \
     && grep -qF 'print \"- Base-Ref: \" b' '$TMP/espalier/skills/espalier/stages/3-coding.md' && grep -qF '3 TASK-DONE' '$TMP/espalier/skills/espalier/stages/3-coding.md' \
     && grep -qF 'The push target is read before the' '$TMP/espalier/skills/espalier/stages/7-10-delivery.md'"
  # 43i3: every pure copy the review fixes touched (the migration's own
  # REVIEW_FIXES table: template | installed path | marker) is byte-identical
  # to its template on the migrated install, and each marker is in its template.
  RF43_BAD=""
  while IFS='|' read -r rf_tpl rf_dst rf_mark; do
    [ -n "$rf_tpl" ] || continue
    grep -qF -- "$rf_mark" "$SCRIPT_DIR/../skills/espalier-init/$rf_tpl" 2>/dev/null || RF43_BAD="$RF43_BAD marker:$rf_tpl"
    [ -f "$TMP/$rf_dst" ] || continue
    cmp -s "$SCRIPT_DIR/../skills/espalier-init/$rf_tpl" "$TMP/$rf_dst" || RF43_BAD="$RF43_BAD differs:$rf_dst"
  done <<RF43
$(awk "/^REVIEW_FIXES='/{on=1; sub(/^REVIEW_FIXES='/, \"\")} on{ if (\$0 ~ /^review_fix_rows\\(\\)/) exit; print }" "$MIGRATE320" | sed -e "s/'\\\\''/'/g" -e "s/'\$//")
RF43
  RF43_N=$(awk "/^REVIEW_FIXES='/{on=1} on && /^review_fix_rows\\(\\)/{exit} on" "$MIGRATE320" | grep -c '|')
  assert "43i3 every review-fix row of the migration ($RF43_N rows): the marker is in the template and the migrated file is byte-identical to it (bad:${RF43_BAD:- none})" \
    "[ -z '$RF43_BAD' ] && [ '$RF43_N' -ge 39 ]"
  # 43i6: the auditor (written at init) gains the transition-policy rule by
  # anchored insert: the migrated file is the current template with the
  # project's name, and its backup is the v0.31.0 file without the rule.
  assert "43i6 the migrated auditor is the current template with the project's name: the transition-by-role rule sits once, before 'Severity by exploit'; the backup lacks it" \
    "sed 's/{project_name}/Smoke43/g' '$TPL43/agents/harness-security.md' | cmp -s - '$TMP/espalier/agents/harness-security.md' \
     && [ \"\$(grep -c '^- Which actor may perform which state transition is a policy' '$TMP/espalier/agents/harness-security.md')\" -eq 1 ] \
     && awk '/^- Which actor may perform which state transition/{a=NR} /^- Severity by exploit, not by field name:/{b=NR} END{exit !(a && b && a < b)}' '$TMP/espalier/agents/harness-security.md' \
     && [ -f '$TMP/espalier/agents/harness-security.md.pre-v0.32.bak' ] && ! grep -qF 'Which actor may perform' '$TMP/espalier/agents/harness-security.md.pre-v0.32.bak'"
  # 43i5: a second run after the user edits a refreshed file keeps the FIRST
  # backup (the pre-migration file), not the post-migration copy.
  BAK43_SUM=$(cksum < "$TMP/espalier/pipeline.md.pre-v0.32.bak")
  printf '\n# a later edit by the user\n' >> "$TMP/espalier/skills/espalier/stages/quick.md"; printf '\n# edit\n' >> "$TMP/espalier/pipeline.md"
  M320_RERUN=$( cd "$TMP" && bash "$MIGRATE320" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  assert "43i5 a re-run after a user edit: still a no-op (markers present), the user's edit stands, the first backup is unchanged" \
    "echo \"\$M320_RERUN\" | grep -qi 'nothing to do' && grep -q 'a later edit by the user' '$TMP/espalier/skills/espalier/stages/quick.md' && [ \"\$(cksum < '$TMP/espalier/pipeline.md.pre-v0.32.bak')\" = '$BAK43_SUM' ]"
  assert "43j re-run is a no-op" "echo \"\$M320_RERUN\" | grep -qi 'nothing to do'"
  assert "43k validate-only passes on the migrated install (check 74 live; claude-only total $N_CLAUDE)" \
    "( cd '$TMP' && bash '$BOOTSTRAP' --validate-only --plugin-dir='$PLUGIN_DIR' 2>&1 | grep -qF '[74/$N_CLAUDE] OK   triage' ) \
     && ( cd '$TMP' && bash '$BOOTSTRAP' --validate-only --plugin-dir='$PLUGIN_DIR' 2>&1 | grep -q 'Validation: $N_CLAUDE/$N_CLAUDE passed' )"
  assert "43l migrate-skill detection on the migrated install: floor v0.32.0, 'Already fully up to date'" \
    "( cd '$TMP' && bash '$DETECT43' 2>&1 | grep -q 'floor: NEEDS_V0320_PATCH' ) && ( cd '$TMP' && bash '$DETECT43' 2>&1 | grep -q 'Already fully up to date' )"
  [ "$KEEP" != "yes" ] && rm -rf "$TMP"

  # 43i4: the gate's review fixes arrive by anchored edit. The seed above
  # carries a stub gate (no anchors — left alone by design), so this install
  # gets the gate v0.31.0 shipped, with a project's commands filled in.
  TMP=$(mktemp -d -t smoke43g.XXXX)
  seed_v0310_install "$TMP"
  sub43() { sed -e 's|{build_command}|touch .built43|g' -e 's|{lint_command}|touch .linted43|g' -e 's|{typecheck_command}|true|g' -e "s|{test_command}|echo '3 passed'|g"; }
  git -C "$SCRIPT_DIR/.." show "${V0310_REF43}:skills/espalier-init/hook-templates/pre-push-gate.sh" | sub43 > "$TMP/espalier/hooks/pre-push-gate.sh"; chmod +x "$TMP/espalier/hooks/pre-push-gate.sh"
  ( cd "$TMP" && git add -A >/dev/null && gitq commit -qm gate43 >/dev/null )
  ( cd "$TMP" && bash "$MIGRATE320" --yes --plugin-dir="$SCRIPT_DIR/.." >/dev/null 2>&1 ); G43_RC=$?
  assert "43i4 a real v0.31.0 gate, migrated: byte-identical to the current gate template carrying the same commands (the Base-Ref block, the line-naming secret scan, the stderr reminder, both count fallbacks), executable, parseable, backed up" \
    "[ $G43_RC -eq 0 ] && diff <(sub43 < '$HTPL43/pre-push-gate.sh') '$TMP/espalier/hooks/pre-push-gate.sh' >/dev/null \
     && grep -qF 'is not a commit in this repo' '$TMP/espalier/hooks/pre-push-gate.sh' && grep -qF 'SECRET_HITS=' '$TMP/espalier/hooks/pre-push-gate.sh' \
     && [ -x '$TMP/espalier/hooks/pre-push-gate.sh' ] && bash -n '$TMP/espalier/hooks/pre-push-gate.sh' && [ -f '$TMP/espalier/hooks/pre-push-gate.sh.pre-v0.32.bak' ] \
     && ! grep -qF 'SECRET_HITS=' '$TMP/espalier/hooks/pre-push-gate.sh.pre-v0.32.bak'"
  [ "$KEEP" != "yes" ] && rm -rf "$TMP"

  # 43m: a value the user already set survives — `triage: on` before the
  # migration is still `on`, once, after it, and no second comment block.
  TMP=$(mktemp -d -t smoke43k.XXXX)
  seed_v0310_install "$TMP"
  printf 'triage: on\n' >> "$TMP/espalier/.espalier-config"
  ( cd "$TMP" && bash "$MIGRATE320" --yes --plugin-dir="$SCRIPT_DIR/.." >/dev/null 2>&1 )
  OPT43K=$( cd "$TMP" && . espalier/hooks/drift-helpers.sh && stage_opt triage )
  assert "43m a pre-set key survives: triage stays 'on' (one line, stage_opt on), no comment block appended, both stage files still land" \
    "[ \"\$(grep -c '^triage:' '$TMP/espalier/.espalier-config')\" -eq 1 ] && grep -qx 'triage: on' '$TMP/espalier/.espalier-config' && [ '$OPT43K' = on ] \
     && ! grep -q 'Lane triage (v0.32)' '$TMP/espalier/.espalier-config' && [ -f '$TMP/espalier/skills/espalier/stages/triage.md' ] && [ -f '$TMP/espalier/skills/espalier/stages/quick.md' ]"
  [ "$KEEP" != "yes" ] && rm -rf "$TMP"

  # 43m2: a reviewer customised past the anchors is left byte-identical, the
  # skip is recorded once, the rest of the migration lands, and a re-run is
  # a no-op (the record counts as handled).
  TMP=$(mktemp -d -t smoke43r.XXXX)
  seed_v0310_install "$TMP"
  sed 's/^## Deviation Review (every round)$/## Departures (ours)/' "$TMP/espalier/agents/harness-reviewer.md" > "$TMP/rev43.tmp" && mv "$TMP/rev43.tmp" "$TMP/espalier/agents/harness-reviewer.md"
  REV43_SUM=$(shasum < "$TMP/espalier/agents/harness-reviewer.md")
  M320_REV=$( cd "$TMP" && bash "$MIGRATE320" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 ); M320_REV_RC=$?
  M320_REV2=$( cd "$TMP" && bash "$MIGRATE320" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 )
  assert "43m2 a customised reviewer is left untouched: same bytes, no backup, one 'v0.32.0-reviewer-spec-step' record, a WARN naming the manual step, exit 0 with the panel stage refreshed; re-run is a no-op and the record stays single" \
    "[ $M320_REV_RC -eq 0 ] && [ \"\$(shasum < '$TMP/espalier/agents/harness-reviewer.md')\" = '$REV43_SUM' ] && [ ! -e '$TMP/espalier/agents/harness-reviewer.md.pre-v0.32.bak' ] \
     && [ \"\$(grep -c '^v0.32.0-reviewer-spec-step:' '$TMP/espalier/.migrations-skipped')\" -eq 1 ] && echo \"\$M320_REV\" | grep -q 'WARN: espalier/agents/harness-reviewer.md' \
     && grep -qF 'SPEC FIRST: run your Spec Compliance Review' '$TMP/espalier/skills/espalier/stages/4-panel.md' \
     && echo \"\$M320_REV2\" | grep -qi 'nothing to do'"
  [ "$KEEP" != "yes" ] && rm -rf "$TMP"

  # 43n: a plugin that is not v0.32.0 (its templates lack stages/quick.md)
  # fails with the install untouched; a customised router is replaced with a
  # backup that keeps the customisation.
  TMP=$(mktemp -d -t smoke43c.XXXX)
  seed_v0310_install "$TMP"
  echo '<!-- local note 43 -->' >> "$TMP/espalier/skills/espalier/SKILL.md"
  BAD43=$(mktemp -d -t bad43.XXXX)
  cp -R "$SCRIPT_DIR/../skills" "$SCRIPT_DIR" "$BAD43/" 2>/dev/null; mv "$BAD43/$(basename "$SCRIPT_DIR")" "$BAD43/scripts" 2>/dev/null
  rm -f "$BAD43/skills/espalier-init/templates/skills/espalier-stages/quick.md"
  SNAP43=$( cd "$TMP" && find espalier -type f | sort | xargs shasum | shasum )
  BAD43_RC=$( cd "$TMP" && bash "$MIGRATE320" --yes --plugin-dir="$BAD43" >/dev/null 2>&1; echo $? )
  SNAP43B=$( cd "$TMP" && find espalier -type f | sort | xargs shasum | shasum )
  M320_CUST=$( cd "$TMP" && bash "$MIGRATE320" --yes --plugin-dir="$SCRIPT_DIR/.." 2>&1 ); M320_CUST_RC=$?
  assert "43n a plugin without stages/quick.md fails with the install untouched; the real one replaces a customised router, keeps the customisation in the .pre-v0.32.bak backup and names it" \
    "[ '$BAD43_RC' != 0 ] && [ \"\$SNAP43\" = \"\$SNAP43B\" ] \
     && [ $M320_CUST_RC -eq 0 ] && cmp -s '$TPL43/skills/espalier.md' '$TMP/espalier/skills/espalier/SKILL.md' \
     && grep -qF 'local note 43' '$TMP/espalier/skills/espalier/SKILL.md.pre-v0.32.bak' && echo \"\$M320_CUST\" | grep -qF 'SKILL.md.pre-v0.32.bak' \
     && ( cd '$TMP' && bash '$BOOTSTRAP' --validate-only --plugin-dir='$PLUGIN_DIR' 2>&1 | grep -q 'Validation: $N_CLAUDE/$N_CLAUDE passed' )"
  [ "$KEEP" != "yes" ] && rm -rf "$TMP" "$BAD43"
fi
rm -f "$DETECT43"

# ─── Summary ──────────────────────────────────────────────────────────────
echo ""
echo "═══════════════════════════════════════════"
echo "  Tests passed: $PASS"
echo "  Tests failed: $FAIL"
[ "$SKIP" -gt 0 ] && echo "  Tests skipped: $SKIP   (not run here — see the SKIP lines; REQUIRE_ALL=1 makes a skip a failure)"
echo "═══════════════════════════════════════════"
if [ "$SKIP" -gt 0 ]; then
  echo "Skipped:"
  for t in "${SKIPPED_TESTS[@]}"; do
    echo "  - $t"
  done
fi
if [ "$FAIL" -gt 0 ]; then
  echo "Failed tests:"
  for t in "${FAILED_TESTS[@]}"; do
    echo "  - $t"
  done
  exit 1
fi
if [ "$SKIP" -gt 0 ] && [ "${REQUIRE_ALL:-0}" = 1 ]; then
  echo "REQUIRE_ALL=1: $SKIP skipped test group(s) count as a failure."
  exit 1
fi
exit 0
