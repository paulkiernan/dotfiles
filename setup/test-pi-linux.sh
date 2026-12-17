#!/usr/bin/env bash
# From a reviewed checkout: bash setup/test-pi-linux.sh [--extensions]
# Requires a local Linux image with a non-root user, writable HOME, Node, Pi,
# Bash, Git, tar, timeout and Stow. Never mount the workstation's agent home.
# --extensions permits network access only in a separate provisioning fixture.
# Build fixture once (network required) from the root of the checkout:
# docker build -t pi-profile-test:local - <<EOF
# FROM node:24-alpine
# RUN apk add --no-cache bash git stow && npm i -g --ignore-scripts @earendil-works/pi-coding-agent@$(node -p 'require("./setup/pi-profile.json").pi')
# USER node
# WORKDIR /home/node
# EOF
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $# == 0 || ( $# == 1 && $1 == --extensions ) ]] || exit 2
image=${PI_TEST_IMAGE:-pi-profile-test:local}
doctor=${PI_DOCTOR_DIR:-../pi-doctor}
doctor=$(cd "$doctor" && pwd)
[[ -f $doctor/bin/pi-doctor.mjs ]]
flags=(--pull=never --cap-drop ALL --security-opt no-new-privileges)
# Use a synthetic repository so neither host Git credentials nor worktree
# pointers enter the container. All installer inputs come from committed HEAD.
git archive HEAD .gitignore bootstrap.sh pi shared/.agents omp/.omp/agent/managed-skills \
    setup/pi-profile.{json,sh} setup/test-pi-{profile,recovery}.sh |
    docker run -i --rm "${flags[@]}" --network none -v "$doctor:/doctor:ro" "$image" bash -ec '
        test "$EUID" != 0
        mkdir "$HOME/source"; cd "$HOME/source"
        tar xf -
        git init -q; git add .
        git -c user.name=fixture -c user.email=fixture@example.invalid commit -qm fixture
        bash setup/test-pi-recovery.sh
        bash setup/test-pi-profile.sh HEAD /doctor/bin/pi-doctor.mjs
    '
[[ ${1:-} == --extensions ]] || exit 0

# Seed the two reviewed package pins, not the whole repo. `pi update` alone
# may leave pinned npm packages absent on a fresh home. No provider login.
id=$(docker run -d "${flags[@]}" --network bridge "$image" sleep 300)
trap 'docker rm -f "$id" >/dev/null' EXIT
git show HEAD:pi/.pi/agent/settings.json | docker exec -i "$id" node -e '
    const fs = require("node:fs");
    const {execFileSync} = require("node:child_process");
    if (!process.getuid()) throw Error("Expected a non-root fixture");
    process.chdir(process.env.HOME);
    const settings = JSON.parse(fs.readFileSync(0, "utf8"));
    fs.mkdirSync(".pi/agent", {recursive: true});
    fs.writeFileSync(".pi/agent/settings.json", JSON.stringify(settings));
    for (const pin of settings.packages) {
      if (!/^(git:github\.com\/[\w.-]+\/[\w.-]+@[0-9a-f]{40}|npm:@[\w.-]+\/[\w.-]+@\d+\.\d+\.\d+)$/.test(pin)) throw Error("Expected an exact package pin");
      execFileSync("pi", ["install", pin], {stdio: "inherit", timeout: 90000});
    }
'
docker network disconnect bridge "$id"
[[ $(docker inspect --format '{{len .NetworkSettings.Networks}}' "$id") == 0 ]]
for attempt in 1 2; do
    docker exec "$id" bash -ec 'cd "$HOME"; timeout 30 pi --mode rpc --offline --no-approve --no-session <<< "{\"type\":\"get_commands\"}"' |
        node -e '
          const replies = require("node:fs").readFileSync(0, "utf8").trim().split("\n").map(JSON.parse);
          const commands = replies.find(r => r.command === "get_commands" && r.success)?.data.commands;
          for (const name of ["workflows", "i-have-adhd"]) {
            if (!commands?.some(c => c.source === "extension" && c.name === name)) throw Error("Missing " + name);
          }
        '
    echo "Offline RPC startup $attempt: both extension commands registered"
done
