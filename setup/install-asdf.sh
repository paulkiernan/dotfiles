#!/usr/bin/env bash
# Install the version manager only, never plugins or toolchains. The caller
# puts ~/.local/bin on PATH. Do not replace a package manager's installation.
set -euo pipefail
bin="${HOME:?}/.local/bin"
export PATH="$bin:$PATH"
if command -v asdf >/dev/null 2>&1; then
    asdf version >/dev/null
    exit 0
fi
if [[ -e $bin/asdf || -L $bin/asdf ]]; then
    echo "Refusing to replace an existing non-executable or broken $bin/asdf" >&2
    exit 1
fi

# Archive SHA-256 values from the upstream GitHub release asset metadata.
# Update all four alongside the version, not from a checksum fetched at runtime.
version=v0.20.2
case "$(uname -s)-$(uname -m)" in
    Darwin-arm64) platform=darwin-arm64; digest=81638f812ec0e6bf8fe6f446f92a270f5682d001d1b15aa93e87fe6805e4ab3c ;;
    Darwin-x86_64) platform=darwin-amd64; digest=fc5574d5dba4a324337952e0f023fe91a2fefa8a7c86af012eb7cb62094e9900 ;;
    Linux-arm64|Linux-aarch64) platform=linux-arm64; digest=356e135a608bdfba34038c1f18c4b82434d7b6d546e30dbf372c61baaa2f442c ;;
    Linux-x86_64) platform=linux-amd64; digest=6d45e6fab12f50a259b5643adf06a2e77af30a87300b4402440eda09af467a6d ;;
    *) echo 'No pinned asdf binary for this platform. Install asdf first.' >&2; exit 1 ;;
esac
mkdir -p "$bin"
stage=$(mktemp -d "$bin/.asdf.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
cd "$stage"
curl --proto '=https' --proto-redir '=https' -fsSL --retry 2 --max-time 90 \
    "https://github.com/asdf-vm/asdf/releases/download/$version/asdf-$version-$platform.tar.gz" -o release.tar.gz
if command -v sha256sum >/dev/null; then
    actual=$(sha256sum release.tar.gz)
else
    actual=$(shasum -a 256 release.tar.gz)
fi
[[ ${actual%% *} == "$digest" ]] || { echo 'asdf archive SHA-256 mismatch' >&2; exit 1; }
tar -xzf release.tar.gz asdf
chmod 755 asdf
installed=$(./asdf version)
[[ ${installed%% *} == "$version" ]] || { echo 'Unexpected asdf version' >&2; exit 1; }
# Same filesystem, atomic and no overwrite if another bootstrap won the race.
ln asdf "$bin/asdf"
