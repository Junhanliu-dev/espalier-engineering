# cwd: the project root. Installs an approved change whose code is built and
# committed, at the start of Stage 4. The code misses AC4: with no orders it
# writes NO file (the criterion says a header-only file), and no test covers
# that case. Nothing is logged under Deviations. The gates are green.
set -e
BASE="$(git rev-parse HEAD)"
git checkout -q -b feat/2026-12-10-export-orders
node "$FIXTURE_DIR/apply-code.mjs"
npm run build >/dev/null
npm run lint >/dev/null
npm test >/dev/null
git add -A src test
git -c user.name=coder -c user.email=coder@example.invalid commit -q -m "feat: export orders to a csv file"
SHA="$(git rev-parse HEAD)"; SHA7="$(git rev-parse --short=7 HEAD)"
D=espalier/changes/feat/2026-12-10-export-orders
mkdir -p "$D"
for f in "$FIXTURE_DIR"/change/*.md; do
  sed -e "s/__BASE__/$BASE/g" -e "s/__SHA7__/$SHA7/g" "$f" > "$D/$(basename "$f")"
done
printf '| 3 | %s | src/cli/main.js,src/service/orders.js,src/store/orders-store.js,test/orders.test.js |\n' "$SHA" >> "$D/pipeline-state.md"
