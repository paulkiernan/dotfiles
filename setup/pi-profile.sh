#!/usr/bin/env bash
# For a dedicated T3 home (local workstations use bootstrap.sh + Stow).
# From a reviewed dotfiles checkout: bash setup/pi-profile.sh <commit>
# Re-run with the previous commit to roll back. Restart Pi after switching.
set -euo pipefail
cd "$(dirname "$0")/.."
rev=$(git rev-parse --verify "${1:?pass a reviewed dotfiles revision}^{commit}")
profile="$HOME/.local/share/pi-profile"
agent="$HOME/.pi/agent"
# Never replace a real file or someone else's link, including a Stow link.
links=(.pi/agent/settings.json .pi/agent/AGENTS.md .agents/skills .omp/agent/managed-skills)
exports=(setup/pi-profile.json pi/.pi/agent/settings.json shared/.agents/{AGENTS.md,skills} omp/.omp/agent/managed-skills)
optional=(.pi/agent/extensions/jev-router.ts .pi/workflows/{settings.json,model-tiers.json})
for path in "${optional[@]}"; do
    if git cat-file -e "$rev:pi/$path" 2>/dev/null; then
        links+=("$path")
        exports+=("pi/$path")
    fi
done
for path in "${links[@]}"; do
    dest="$HOME/$path"
    if [[ -L "$dest" ]]; then
        [[ $(readlink "$dest") == "$profile/current/$path" ]] || { echo "Unmanaged link: $dest" >&2; exit 1; }
    elif [[ -e "$dest" ]]; then
        echo "Move existing $dest aside before installing" >&2
        exit 1
    fi
done
mkdir -p "$profile" "$agent/extensions" "$HOME/.agents" "$HOME/.omp/agent"
stage=$(mktemp -d "$profile/release.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
# Export only reviewed, committed resources. Never mirror ~/.pi or ~/.omp.
git archive "$rev" "${exports[@]}" | tar -x -C "$stage"
cd "$stage"
mv pi/.pi shared/.agents omp/.omp .
cp .agents/AGENTS.md .pi/agent/AGENTS.md
version=$(node -p 'require("./setup/pi-profile.json").pi')
[[ $(pi --version) == "$version" ]] || { echo "Expected Pi $version; review image pin first" >&2; exit 1; }
# Match the optional third-party skill in bootstrap.sh without trusting a moving branch.
external=$(node -p 'require("./setup/pi-profile.json").avoidAiWriting')
if [[ ${PI_SKIP_EXTERNAL_SKILLS:-0} != 1 ]]; then
    git init -q vendor
    git -C vendor fetch -q --depth=1 https://github.com/conorbronsdon/avoid-ai-writing "$external"
    mkdir .agents/skills/avoid-ai-writing
    git -C vendor archive "$external" | tar -x -C .agents/skills/avoid-ai-writing
    rm -rf vendor
fi
printf '%s\n' "$rev" > REVISION
# Atomic switch on both Darwin and Linux. Pi may modify its own settings copy.
ln -s "$stage" next
node -e 'require("node:fs").renameSync("next", "../current")'
trap - EXIT
for path in "${links[@]}"; do
    mkdir -p "$(dirname "$HOME/$path")"
    [[ -L "$HOME/$path" ]] || ln -s "$profile/current/$path" "$HOME/$path"
done
# Remove only our own stale links when a revision omits an optional file.
for path in "${optional[@]}"; do
    if [[ ! -e "$stage/$path" && -L "$HOME/$path" && $(readlink "$HOME/$path") == "$profile/current/$path" ]]; then
        rm "$HOME/$path"
    fi
done
echo "Pi profile $rev installed. Restart Pi, /login locally for each provider, then check the selected model and effort in the footer."
