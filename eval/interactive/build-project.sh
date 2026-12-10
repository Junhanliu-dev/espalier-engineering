#!/usr/bin/env bash
# build-project.sh DEST — build the eval's fixture project at DEST/shop with a
# local bare remote at DEST/remote.git.
#
# eval/interactive/project/ holds only what /espalier-init's LLM writes for
# this project (source, rules, wiki, agent.md, the four substituted SKILLs,
# the layer specs, the boundary check). Everything else is installed here by
# the real scripts/bootstrap-espalier.sh from the CURRENT templates, so the
# eval always runs the procedures as they are in this checkout.
#
# Dev/QA infra — NOT shipped. Bash 3.2 compatible (macOS).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
TPL="$ROOT/skills/espalier-init/templates"
HTPL="$ROOT/skills/espalier-init/hook-templates"
DEST="${1:?usage: build-project.sh DEST}"
NAME=shop-orders

mkdir -p "$DEST"
[ ! -e "$DEST/shop" ] || { echo "ERROR: $DEST/shop already exists"; exit 2; }
cp -R "$HERE/project" "$DEST/shop"
cd "$DEST/shop"

# Sub-agents and the push gate are templates with placeholders: fill them the
# way init does, from the current templates.
mkdir -p espalier/agents espalier/hooks
for a in harness-coder harness-reviewer harness-security; do
  sed -e "s/{project_name}/$NAME/g" -e "s/{project}/$NAME/g" "$TPL/agents/$a.md" > "espalier/agents/$a.md"
done
sed -e 's|^  {build_command}$|  npm run build|' -e 's|^  {lint_command}$|  npm run lint|' \
    -e 's|^  {typecheck_command}$|  true  # no typecheck command discovered at init|' \
    -e 's|^  {test_command}$|  npm test|' "$HTPL/pre-push-gate.sh" > espalier/hooks/pre-push-gate.sh
! grep -n '{[a-z_]*_command}' espalier/hooks/pre-push-gate.sh || { echo "ERROR: unfilled placeholder in pre-push-gate.sh"; exit 2; }

git init -q -b main
git -c user.email=eval@example.invalid -c user.name=eval add -A
git -c user.email=eval@example.invalid -c user.name=eval commit -qm "baseline: project and init's written files"
git config user.email eval@example.invalid
git config user.name eval

bash "$ROOT/scripts/bootstrap-espalier.sh" --merge-decision=not-needed --lang=unsupported \
  --plugin-dir="$ROOT/skills/espalier-init" --project-dir="$PWD" > "$DEST/bootstrap.log" 2>&1 \
  || { echo "ERROR: bootstrap failed — see $DEST/bootstrap.log"; tail -20 "$DEST/bootstrap.log"; exit 2; }

git add -A
git commit -qm "chore(espalier): install"
git init -q --bare "$DEST/remote.git"
git remote add origin "$DEST/remote.git"
git push -q origin main
npm test >/dev/null 2>&1 || { echo "ERROR: the fixture project's own tests fail"; exit 2; }
echo "$DEST/shop"
