#!/usr/bin/env bash
# Dedicated T3 home only (workstations use bootstrap.sh + Stow). Stop Pi first.
# bash setup/pi-profile.sh <reviewed-commit> | --rollback
# Rollback reuses the preceding release's writable settings, not its pristine defaults.
# To reset settings, reinstall the reviewed commit. Auth and sessions stay in HOME.
# Restore a matching image first if its Pi version differs. No binary is replaced.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $# == 1 && ${HOME:-} == /* && $HOME != / ]] || { echo 'Expected a dedicated home and one revision or --rollback' >&2; exit 2; }
umask 077
profile="$HOME/.local/share/pi-profile"
current="$profile/current"
required=(.pi/agent/settings.json .pi/agent/AGENTS.md .agents/skills .omp/agent/managed-skills)
optional=(.pi/agent/extensions/jev-router.ts .pi/workflows/{settings.json,model-tiers.json})
for dir in .local .local/share .local/share/pi-profile .pi .pi/agent .pi/agent/extensions .pi/workflows .agents .omp .omp/agent; do
    [[ ! -L $HOME/$dir ]] || { echo "Refusing linked parent: $dir" >&2; exit 1; }
done
mkdir -p "$profile"
lock="$profile/install.lock"
mkdir "$lock" || { echo 'Profile locked. Check for a running installer before clearing a stale lock.' >&2; exit 1; }
stage=''
created=()
cleanup() {
    # A signal may arrive just after rename. Never remove the active release.
    if [[ -z $stage || $(readlink "$current" || :) != "$stage" ]]; then
        for path in ${created[@]+"${created[@]}"}; do
            if [[ $(readlink "$HOME/$path" || :) == "$current/$path" ]]; then rm -f "$HOME/$path"; fi
        done
        if [[ -n $stage && $1 != --rollback ]]; then rm -rf "$stage"; fi
    fi
    rm -f "$lock/next"
    rmdir "$lock"
}
trap 'cleanup "$1"' EXIT
trap 'exit 1' INT TERM HUP

check_release() {
    [[ $1 == "$profile/"* && ${1##*/} =~ ^release\.[a-zA-Z0-9]+$ && ${1%/*} == "$profile" && -d $1 && ! -L $1 ]] || {
        echo 'Invalid or missing retained release' >&2; exit 1;
    }
}
previous=''
if [[ -L $current || -e $current ]]; then
    previous=$(readlink "$current") || { echo 'Unmanaged current path' >&2; exit 1; }
    check_release "$previous"
fi
# An unmanaged optional file would stay active even if omitted by this revision.
for path in "${required[@]}" "${optional[@]}"; do
    dest="$HOME/$path"
    if [[ -L $dest || -e $dest ]]; then
        [[ $(readlink "$dest" || :) == "$current/$path" ]] || { echo "Unmanaged path: $dest" >&2; exit 1; }
    fi
done

if [[ $1 == --rollback ]]; then
    [[ -n $previous && -f $previous/PREVIOUS ]] || { echo 'No retained predecessor' >&2; exit 1; }
    stage=$(<"$previous/PREVIOUS")
    check_release "$stage"
    rev=$(<"$stage/REVISION")
else
    rev=$(git rev-parse --verify --end-of-options "$1^{commit}")
    exports=(setup/pi-profile.json pi/.pi/agent/settings.json shared/.agents/{AGENTS.md,skills} omp/.omp/agent/managed-skills)
    for path in "${optional[@]}"; do
        if git cat-file -e "$rev:pi/$path" 2>/dev/null; then exports+=("pi/$path"); fi
    done
    stage=$(mktemp -d "$profile/release.XXXXXXXX")
    git archive "$rev" "${exports[@]}" | tar -x -C "$stage"
    cd "$stage"
    mv pi/.pi shared/.agents omp/.omp .
    cp .agents/AGENTS.md .pi/agent/AGENTS.md
    # Preserve reviewed inputs separately from Pi's writable view. Per-release
    # copies switch with current; a rollback restores that release's preferences.
    for path in .pi/agent/settings.json .pi/workflows/{settings.json,model-tiers.json}; do
        if [[ -e $path || -L $path ]]; then
            [[ -f $path && ! -L $path ]] || { echo "Invalid settings source: $path" >&2; exit 1; }
            mkdir -p "defaults/${path%/*}"
            mv "$path" "defaults/$path"
            cp "defaults/$path" "$path"
            chmod 400 "defaults/$path"
            chmod 600 "$path"
        fi
    done
    printf '%s\n' "$rev" > REVISION
    if [[ -n $previous ]]; then printf '%s\n' "$previous" > PREVIOUS; fi
fi
cd "$stage"
version=$(node -p 'require("./setup/pi-profile.json").pi')
[[ $(pi --version) == "$version" ]] || { echo "Expected Pi $version; restore the matching image first" >&2; exit 1; }
if [[ $1 != --rollback && ${PI_SKIP_EXTERNAL_SKILLS:-0} != 1 ]]; then
    external=$(node -p 'require("./setup/pi-profile.json").avoidAiWriting')
    git init -q vendor
    git -C vendor fetch -q --depth=1 https://github.com/conorbronsdon/avoid-ai-writing "$external"
    mkdir .agents/skills/avoid-ai-writing
    git -C vendor archive "$external" | tar -x -C .agents/skills/avoid-ai-writing
    rm -rf vendor
fi
for path in "${required[@]}"; do
    [[ -e $path ]] || { echo "Missing required resource: $path" >&2; exit 1; }
done
for path in .pi/agent/settings.json .pi/workflows/{settings.json,model-tiers.json}; do
    if [[ -e $path ]]; then node -e 'JSON.parse(require("node:fs").readFileSync(process.argv[1], "utf8"))' "$path"; fi
done
# Prepare links before committing. New optional links resolve only after rename.
for path in "${required[@]}" "${optional[@]}"; do
    if [[ -e $path && ! -L $HOME/$path ]]; then
        mkdir -p "$(dirname "$HOME/$path")"
        created+=("$path")
        ln -s "$current/$path" "$HOME/$path"
    fi
done
ln -s "$stage" "$lock/next"
node -e 'require("node:fs").renameSync(process.argv[1], process.argv[2])' "$lock/next" "$current"
# Any stale links are now dangling. Never remove unrelated files.
for path in "${optional[@]}"; do
    if [[ ! -e $path && $(readlink "$HOME/$path" || :) == "$current/$path" ]]; then
        rm "$HOME/$path" || echo "Profile active; remove stale link: $path" >&2
    fi
done
echo "Pi profile $rev active. Restart Pi and verify model, workflow budget and login."
