#!/bin/bash
# PostToolUse contract: violations exit 2 with the message on stderr; exit 0 otherwise.
FILE="$1"

# Match the layer on the REPO-RELATIVE path. The hook hands over an absolute
# path, and a checkout that itself sits under a directory named like a layer
# (Docker's /app, ~/services/…) would put every file in that layer.
# `--show-prefix` is the file's directory relative to the repo root; outside
# a git repo the path is used as given.
REL="$FILE"
if _PFX=$(git -C "$(dirname "$FILE")" rev-parse --show-prefix 2>/dev/null); then
  REL="/$_PFX$(basename "$FILE")"
fi

# cmd/ is NOT the handler layer: cmd/<app>/main.go is the composition root,
# the one place that must import the repository to wire it in.
LAYER=""
case "$REL" in
  */handler/*)               LAYER="handler" ;;
  */service/*)               LAYER="service" ;;
  */repository/*|*/store/*)  LAYER="repository" ;;
  */client/*)                LAYER="client" ;;
  *)                         exit 0 ;;
esac

case "$LAYER" in
  handler)
    # Import lines only (`import "x"` and the lines of an `import ( … )`
    # block), and the package as a whole path segment: a string literal such
    # as "failed to restore" is not an import, and
    # "myapp/internal/repository/postgres" is one.
    if awk '
      { line = $0; sub(/\/\/.*$/, "", line) }
      !blk && line ~ /^[ \t]*import[ \t]*\(/ { blk = 1 }
      blk || line ~ /^[ \t]*import[ \t]/ {
        if (line ~ /"([^"]*\/)?(repository|store)(\/[^"]*)?"/) { found = 1; exit }
      }
      blk && line ~ /\)/ { blk = 0 }
      END { exit !found }
    ' "$FILE" 2>/dev/null; then
      {
        echo "LAYER VIOLATION: Handler cannot import repository directly"
        echo "File: $FILE"
      } >&2
      exit 2
    fi
    ;;
esac

exit 0
