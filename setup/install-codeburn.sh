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
