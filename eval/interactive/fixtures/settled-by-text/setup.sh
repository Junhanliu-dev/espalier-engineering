# cwd: the project root. Installs the hand-written approved change.
set -e
git checkout -q -b feat/2026-12-10-export-orders
mkdir -p espalier/changes/feat/2026-12-10-export-orders
cp "$FIXTURE_DIR"/change/*.md espalier/changes/feat/2026-12-10-export-orders/
