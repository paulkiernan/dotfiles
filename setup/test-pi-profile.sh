#!/usr/bin/env bash
# Offline smoke test of a committed profile, not the working tree.
# Usage: bash setup/test-pi-profile.sh [revision] [path/to/pi-doctor.mjs]
set -euo pipefail
cd "$(dirname "$0")/.."
rev=$(git rev-parse --verify "${1:-HEAD}^{commit}")
doctor=${2:-../pi-doctor/bin/pi-doctor.mjs}
[[ -f $doctor ]] || { echo 'Pass the pi-doctor CLI path as argument 2' >&2; exit 1; }
doctor=$(cd "$(dirname "$doctor")" && pwd)/$(basename "$doctor")
node=$(command -v node)
pi=$(command -v pi)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
git clone -q --no-checkout --local . "$tmp/source"
cd "$tmp/source"
git checkout -q --detach "$rev"
for state in agent/auth.json agent/sessions/example workflows/projects/example/run.json; do
  git check-ignore -q "pi/.pi/$state" || { echo "Unprotected Pi state: $state" >&2; exit 1; }
done
bash -n bootstrap.sh
bash -n setup/pi-profile.sh
"$node" <<'NODE'
const assert = require('node:assert/strict');
const manifest = require('./setup/pi-profile.json');
assert.match(manifest.pi, /^\d+\.\d+\.\d+$/);
assert.match(manifest.avoidAiWriting, /^[a-f0-9]{40}$/);
const settings = require('./pi/.pi/agent/settings.json');
const {tiers} = require('./pi/.pi/workflows/model-tiers.json');
const enabled = new Set(settings.enabledModels);
assert(enabled.has(`${settings.defaultProvider}/${settings.defaultModel}`));
for (const name of ['small', 'medium', 'big']) assert.ok(tiers[name], `Missing ${name}`);
for (const [name, spec] of Object.entries(tiers)) {
  assert(enabled.has(spec.split(':')[0]), `Tier ${name} is outside this profile's model cycle`);
}
NODE
"$node" "$doctor" --home "$PWD/pi"
# Resolve asdf shims before changing HOME. Only the pinned binary's version is queried.
if [[ $node == */shims/node ]]; then node=$(asdf which node); fi
PATH="$(dirname "$node"):$(dirname "$pi"):$PATH"
export PATH
check_home() {
  for dir in .pi/agent .pi/workflows; do
    [[ -d $HOME/$dir && ! -L $HOME/$dir ]] || { echo "Folded or missing $dir" >&2; exit 1; }
  done
  for path in .pi/agent/{settings.json,AGENTS.md} .pi/workflows/{settings.json,model-tiers.json}; do
    cmp "pi/$path" "$HOME/$path"
  done
  for path in shared/.agents/skills/*/SKILL.md; do
    cmp "$path" "$HOME/${path#shared/}"
  done
  "$node" "$doctor" --home "$HOME"
}
export HOME="$tmp/workstation"
mkdir -p "$HOME/.pi/agent/extensions" "$HOME/.pi/workflows" "$HOME/.agents/skills"
mkdir -p pi/.pi/agent/sessions pi/.pi/workflows/projects
touch pi/.pi/agent/auth.json
stow -t "$HOME" pi shared
for state in agent/auth.json agent/sessions workflows/projects; do
  [[ ! -e $HOME/.pi/$state ]] || { echo "Stow linked runtime state: $state" >&2; exit 1; }
done
check_home
export HOME="$tmp/remote"
mkdir -p "$HOME"
PI_SKIP_EXTERNAL_SKILLS=1 bash setup/pi-profile.sh "$rev"
check_home
[[ $(<"$HOME/.local/share/pi-profile/current/REVISION") == "$rev" ]]
echo "Profile smoke test passed: $rev"
