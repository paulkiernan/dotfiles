#!/usr/bin/env bash
# User-level CLI only: no desktop app, provider login, daemon or public listener.
set -euo pipefail
umask 077
version=0.9.29
prefix="$HOME/.local/share/codeburn-$version"
link="$HOME/.local/bin/codeburn"
if [[ -e $link || -L $link ]]; then
    [[ $(readlink "$link" || :) == "$prefix/bin/codeburn" ]] || { echo 'Unmanaged codeburn executable; inspect it first.' >&2; exit 1; }
fi
mkdir -p "$HOME/.local/bin" "$HOME/.local/share"
if [[ ! -e $prefix ]]; then
    mkdir "$prefix"
    trap 'rm -rf "$prefix"' EXIT
    npm install -g --prefix "$prefix" --no-audit --no-fund --ignore-scripts "codeburn@$version"
    [[ $(node -p 'require(process.argv[1]).version' "$prefix/lib/node_modules/codeburn/package.json") == "$version" ]]
    "$prefix/bin/codeburn" --version
    trap - EXIT
fi
[[ -x $prefix/bin/codeburn ]]
if [[ ! -L $link ]]; then ln -s "$prefix/bin/codeburn" "$link"; fi
"$link" --version

# Install the workstation-only tunnel helper when invoked from a checkout.
# Running the reviewed installer on stdin in T3 installs only CodeBurn.
if [[ -n ${BASH_SOURCE[0]:-} ]]; then
    helper=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/scripts/scripts/codeburn-t3.mjs
    target="$HOME/.local/bin/codeburn-t3"
    if [[ -f $helper ]]; then
        if [[ -e $target || -L $target ]]; then
            [[ $(readlink "$target" || :) == "$prefix/codeburn-t3.mjs" ]] || { echo 'Unmanaged codeburn-t3 executable' >&2; exit 1; }
        fi
        install -m 700 "$helper" "$prefix/codeburn-t3.mjs"
        if [[ ! -L $target ]]; then ln -s "$prefix/codeburn-t3.mjs" "$target"; fi
    fi
fi
