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

# Only trust reviewed pins, never a checksum fetched during bootstrap.
case "$(uname -s)-$(uname -m)" in
    Darwin-arm64) platform=darwin-arm64 ;;
    Darwin-x86_64) platform=darwin-amd64 ;;
    Linux-arm64|Linux-aarch64) platform=linux-arm64 ;;
    Linux-x86_64) platform=linux-amd64 ;;
    *) echo 'No pinned asdf binary for this platform. Install asdf first.' >&2; exit 1 ;;
esac
lock="$(dirname "$0")/asdf.lock"
IFS= read -r version < "$lock"
digest=$(awk -v platform="$platform" '$1 == platform {print $2}' "$lock")
if [[ ! $version =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ || ! $digest =~ ^[0-9a-f]{64}$ ]]; then
    echo "Invalid asdf release pin for $platform" >&2
    exit 1
fi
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
