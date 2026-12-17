#!/usr/bin/env bash
# Disposable HOME, no toolchain installs. Optional first argument: a directory
# of cached release assets with their upstream filenames, for offline testing.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/tools" "$tmp/home/.local/bin"
unset ASDF_DATA_DIR ASDF_CONFIG_FILE ASDF_DIR
export HOME="$tmp/home" PATH="$tmp/tools:/usr/bin:/bin"
if command -v asdf >/dev/null; then echo 'Use a fixture without system asdf' >&2; exit 1; fi
install_asdf() { "$BASH" setup/install-asdf.sh; }
reject() {
    if install_asdf > "$tmp/log" 2>&1; then echo 'Unexpected install success' >&2; exit 1; fi
    grep -q "$1" "$tmp/log" || { cat "$tmp/log" >&2; exit 1; }
}
bin="$HOME/.local/bin/asdf"
ln -s missing "$bin"
reject 'Refusing to replace'
[[ $(readlink "$bin") == missing ]]
rm "$bin"
printf '%s\n' '#!/bin/sh' 'echo unsupported' > "$tmp/tools/uname"
chmod +x "$tmp/tools/uname"
reject 'No pinned asdf binary'
rm "$tmp/tools/uname"
printf '%s\n' '#!/bin/sh' 'echo invalid > release.tar.gz' > "$tmp/tools/curl"
chmod +x "$tmp/tools/curl"
reject 'SHA-256 mismatch'
[[ ! -e $bin && -z $(ls -A "$HOME/.local/bin") ]]
rm "$tmp/tools/curl"
if [[ $# == 1 ]]; then
    cache=$(cd "$1" && pwd)
    export cache
    cat > "$tmp/tools/curl" <<'MOCK'
#!/bin/sh
set -eu
for arg do
    case "$arg" in https://github.com/asdf-vm/asdf/releases/download/*) cp "$cache/${arg##*/}" release.tar.gz; exit 0 ;; esac
done
exit 1
MOCK
    chmod +x "$tmp/tools/curl"
fi
install_asdf
"$bin" version
"$bin" set -u nodejs 24.19.0
grep -qx 'nodejs 24.19.0' "$HOME/.tool-versions"
if command -v zsh >/dev/null; then
    mkdir -p "$HOME/custom data/shims"
    ln -s /bin/sh "$HOME/custom data/shims/fixture-shim"
    ASDF_DATA_DIR="$HOME/custom data" ZDOTDIR="$PWD/zsh" zsh -c '
        [[ $(command -v asdf) == "$HOME/.local/bin/asdf" &&
           $(command -v fixture-shim) == "$ASDF_DATA_DIR/shims/fixture-shim" ]]
    '
fi
# Rerunning with the network unavailable must keep the installed binary.
printf '%s\n' '#!/bin/sh' 'exit 1' > "$tmp/tools/curl"
chmod +x "$tmp/tools/curl"
install_asdf
mv "$bin" "$tmp/tools/asdf"
install_asdf
[[ ! -e $bin ]]
echo "$(uname -sm): fresh install, checksum refusal, rerun and existing asdf passed"
