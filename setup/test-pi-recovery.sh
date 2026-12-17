#!/usr/bin/env bash
# Offline failure injection in a disposable home and repository. No real Pi needed.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin" "$tmp/source/setup" "$tmp/home"
cp setup/pi-profile.sh "$tmp/source/setup/install.sh"
git archive HEAD setup/pi-profile.json pi/.pi shared/.agents omp/.omp/agent/managed-skills | tar xf - -C "$tmp/source"
cd "$tmp/source"
node=$(node -p 'process.execPath')
export HOME="$tmp/home" PI_SKIP_EXTERNAL_SKILLS=1
export PATH="$tmp/bin:${node%/*}:$PATH"
export GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null
export VERSION
VERSION=$(node -p 'require("./setup/pi-profile.json").pi')
# shellcheck disable=SC2016
printf '%s\n' '#!/bin/sh' 'echo "$VERSION"' > "$tmp/bin/pi"
# shellcheck disable=SC2016
printf '%s\n' '#!/bin/sh' 'case "$3" in *"${FAIL_LINK:-never-match}") exit 1;; esac' \
    '/bin/ln "$@" || exit 1' 'case "$3" in *"${STOP_LINK:-never-match}") kill -TERM "$PPID";; esac' \
    'case "$3" in "$HOME/.local/share/pi-profile/install.lock/next") if [ "${KILL_INSTALL:-}" = yes ]; then kill -KILL "$PPID"; fi;; esac' > "$tmp/bin/ln"
chmod +x "$tmp/bin/"*
git init -q
git config user.email fixture@example.invalid
git config user.name Fixture
git add .
git commit -qm full
git rm -qr pi/.pi/workflows
git commit -qm minimal
profile="$HOME/.local/share/pi-profile"
current="$profile/current"
optional="$HOME/.pi/workflows/settings.json"
install_profile() { "$BASH" setup/install.sh "$1"; }
reject() {
    if install_profile "$1" > "$tmp/log" 2>&1; then echo "Expected rejection: $1" >&2; exit 1; fi
}
# The second required link fails. Neither the first link nor the lock should survive.
FAIL_LINK=AGENTS.md reject HEAD
[[ ! -L $HOME/.pi/agent/settings.json && ! -L $current && ! -e $profile/install.lock ]]
install_profile HEAD
first=$(readlink "$current")
settings=.pi/agent/settings.json
session="$HOME/.pi/agent/sessions/fixture/session.jsonl"
mkdir -p "${session%/*}"
printf 'session-marker\n' > "$session"
printf 'fixture-only\n' > "$HOME/.pi/agent/auth.json"
printf '{"theme":"light"}\n' > "$HOME/$settings"
cmp "pi/$settings" "$first/defaults/$settings"
[[ ! -w $first/defaults/$settings || $EUID == 0 ]]
reject --rollback
mkdir "$profile/install.lock"
reject HEAD
rmdir "$profile/install.lock"
mkdir -p "$(dirname "$optional")"
printf 'preserve' > "$optional"
reject HEAD
[[ $(<"$optional") == preserve ]]
rm "$optional"
ln -s missing "$optional"
reject HEAD
[[ $(readlink "$optional") == missing ]]
rm "$optional"
FAIL_LINK=model-tiers.json reject HEAD~1
[[ $(readlink "$current") == "$first" && ! -L $optional ]]
STOP_LINK=model-tiers.json reject HEAD~1
[[ $(readlink "$current") == "$first" && ! -L $optional && ! -L $HOME/.pi/workflows/model-tiers.json && ! -e $profile/install.lock ]]
# Simulate abrupt process loss just before rename. Only the fixture owner can
# know the writer is dead. Never automatically steal a lock on a shared volume.
KILL_INSTALL=yes reject HEAD~1
[[ $(readlink "$current") == "$first" && -L $profile/install.lock/next && ! -e $optional ]]
reject HEAD~1
grep -q 'Profile locked' "$tmp/log"
rm "$profile/install.lock/next"
rmdir "$profile/install.lock"
install_profile HEAD~1
second=$(readlink "$current")
[[ -f $optional && $first != "$second" ]]
cmp "pi/$settings" "$HOME/$settings"
[[ $(<"$session") == session-marker && $(<"$HOME/.pi/agent/auth.json") == fixture-only ]]
printf '{"defaultEffort":"off"}\n' > "$optional"
git show HEAD~1:pi/.pi/workflows/settings.json | cmp - "$second/defaults/.pi/workflows/settings.json"
# Rollback must not use Git or rebuild the previous release.
printf '%s\n' '#!/bin/sh' 'exit 1' > "$tmp/bin/git"
chmod +x "$tmp/bin/git"
unset PI_SKIP_EXTERNAL_SKILLS
VERSION=wrong reject --rollback
grep -q 'Expected Pi' "$tmp/log"
[[ $(readlink "$current") == "$second" && -f $optional ]]
install_profile --rollback
[[ $(readlink "$current") == "$first" && ! -L $optional && -f $HOME/.pi/agent/settings.json ]]
[[ $(<"$HOME/$settings") == '{"theme":"light"}' ]]
[[ $(<"$session") == session-marker && $(<"$HOME/.pi/agent/auth.json") == fixture-only ]]
cmp "pi/$settings" "$first/defaults/$settings"
echo 'Profile recovery tests passed'
