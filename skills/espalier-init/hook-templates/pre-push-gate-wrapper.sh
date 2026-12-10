#!/bin/bash
# Reads PreToolUse hook input from stdin. If the Bash command being run is a
# `git push`, dispatch to pre-push-gate.sh. Otherwise exit 0 (don't block).
#
# Without this wrapper, pre-push-gate.sh would fire for EVERY Bash command —
# blocking everything. The PreToolUse matcher in settings.json catches all
# Bash invocations; this wrapper narrows the scope to push operations only.
#
# Exit-code contract: blocking paths exit with code 2 and the reason on stderr
# (PreToolUse semantics shared by Claude Code AND Codex — exit code 1 would
# NOT block on either platform).

INPUT=$(cat)

# Documented escape hatch.
[ -n "${ESPALIER_SKIP_GATE:-}" ] && exit 0

# Fast path: if the raw hook JSON doesn't even contain "git" and "push",
# this is not a push — allow without needing python at all.
if ! printf '%s' "$INPUT" | grep -q 'git' || ! printf '%s' "$INPUT" | grep -q 'push'; then
  exit 0
fi

PYBIN=""
command -v python3 >/dev/null 2>&1 && PYBIN=python3
[ -z "$PYBIN" ] && command -v python >/dev/null 2>&1 && PYBIN=python
if [ -z "$PYBIN" ]; then
  # Cannot parse the command reliably and it plausibly contains a push: fail CLOSED.
  echo "BLOCKED: espalier push gate cannot run — python3 not found (needed to parse the hook input). Install python3, or bypass once with ESPALIER_SKIP_GATE=1." >&2
  exit 2
fi
# Codex's shell tool may send command as an argv ARRAY (["bash","-lc","git push"]);
# Claude Code sends a string. Join arrays so the push-pattern grep below sees
# plain words — printing the raw Python list would quote each element and the
# quote-span stripper would then delete them (gate would fail OPEN).
COMMAND=$(printf '%s' "$INPUT" | "$PYBIN" -c "
import sys, json
c = json.load(sys.stdin).get('tool_input', {}).get('command', '')
print(' '.join(str(x) for x in c) if isinstance(c, list) else c)
") || { echo "BLOCKED: espalier push gate could not parse hook input JSON." >&2; exit 2; }

# Match a real `git push` invocation anywhere in the (possibly multi-line,
# possibly `git -C dir push`) command. Strip quoted SPANS first (not whole lines)
# so `echo "git push"` doesn't trigger but `git commit -m "git push docs" && git push`
# still does.
#
# The shapes that must dispatch (each one skipped the gate before v0.32):
#   git push; echo done      git push&&echo ok      (git push)      `git push`
#   git -c k=v push          git --git-dir X push   /usr/bin/git push
#   bash -c "git push"       eval "git push"
# `git stash push` and a quoted mention stay undispatched.
PUSH_RE='(^|[];&|(){}`/[:space:]])git([[:space:]]+(-[Cc][[:space:]]*[^[:space:]]+|--(git-dir|work-tree|namespace|exec-path|config-env|super-prefix)[[:space:]]+[^[:space:]]+|--?[[:alnum:]][^[:space:]]*))*[[:space:]]+push([];&|(){}`[:space:]]|$)'
STRIPPED=$(printf '%s\n' "$COMMAND" | sed -E "s/\"[^\"]*\"//g; s/'[^']*'//g")
IS_PUSH=no
printf '%s\n' "$STRIPPED" | grep -qE "$PUSH_RE" && IS_PUSH=yes
# A command handed to a shell as a string (`bash -c "…"`, `sh -lc '…'`,
# `eval "…"`) hides its push inside the quotes the strip above removes. For
# those, drop the quote CHARACTERS and look again.
if [ "$IS_PUSH" = no ] && printf '%s\n' "$COMMAND" | grep -qE '(^|[];&|(){}`/[:space:]])((ba|z|da|k)?sh[[:space:]]+(-[[:alnum:]-]+[[:space:]]+)*-[[:alnum:]]*c|eval)[[:space:]]'; then
  printf '%s\n' "$COMMAND" | tr -d "\"'" | grep -qE "$PUSH_RE" && IS_PUSH=yes
fi
if [ "$IS_PUSH" = yes ]; then
  # Run the gate from the repo root so its relative espalier/ paths resolve
  # regardless of the cwd the push was invoked from. Prefer the git toplevel;
  # fall back to CLAUDE_PROJECT_DIR (Claude Code only — Codex doesn't set it,
  # but under Codex the git fallback always resolves). A push from a subdir
  # must NEVER silently skip the gate (that would fail OPEN — the exact hole
  # this closes).
  ROOT=$(git rev-parse --show-toplevel 2>/dev/null || echo "${CLAUDE_PROJECT_DIR:-}")
  cd "$ROOT" || { echo "BLOCKED: cannot cd to repo root ($ROOT) to run the push gate." >&2; exit 2; }
  exec bash "$ROOT/espalier/hooks/pre-push-gate.sh"
fi

exit 0
