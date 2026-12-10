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

LAYER=""
case "$REL" in
  */views/*|*/routes/*|*/api/*)   LAYER="view" ;;
  */services/*)                    LAYER="service" ;;
  */models/*)                      LAYER="model" ;;
  */repositories/*|*/db/*)         LAYER="repository" ;;
  *)                               exit 0 ;;
esac

case "$LAYER" in
  view)
    # Module-boundary match: `from repositories.x`, `from app.db import y` hit;
    # `from db_config import x` does not.
    if grep -qE "^from[[:space:]]+([[:alnum:]_.]*\.)?(repositories|db)(\.|[[:space:]])" "$FILE" 2>/dev/null; then
      {
        echo "LAYER VIOLATION: View/route cannot import from repository"
        echo "File: $FILE"
      } >&2
      exit 2
    fi
    ;;
esac

exit 0
