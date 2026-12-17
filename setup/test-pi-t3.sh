#!/usr/bin/env bash
# Disposable Docker pilot only. Pass the reviewed local T3 image by digest.
# Network is available for explicit provisioning, never during server startup.
# No host volumes, provider credentials, published ports or cluster access.
set -euo pipefail
cd "$(dirname "$0")/.."
image=${1:?supply a local T3 image reference pinned by digest}
[[ $image =~ ^ghcr.io/paulkiernan/t3code@sha256:[a-f0-9]{64}$ ]] || exit 2
volume=$(docker volume create)
id=''
cleanup() {
    if [[ -n $id ]]; then docker rm -f "$id" >/dev/null || true; fi
    docker volume rm "$volume" >/dev/null
}
trap cleanup EXIT
flags=(--pull=never --platform linux/amd64 --cap-drop ALL --security-opt no-new-privileges
       --read-only --tmpfs /tmp:mode=1777 --tmpfs /var/tmp:mode=1777 -v "$volume:/home/agent")
# Only committed profile inputs enter the synthetic repo. Never send host .git.
git archive HEAD setup/pi-profile.{json,sh} setup/pi-provision.mjs pi/.pi shared/.agents omp/.omp/agent/managed-skills |
    docker run --rm -i "${flags[@]}" --entrypoint bash "$image" -elc '
        test "$EUID" = 1000
        mkdir "$HOME/source"; cd "$HOME/source"; tar xf -
        git init -q; git add .; git -c user.name=fixture -c user.email=fixture@example.invalid commit -qm fixture
        PI_SKIP_EXTERNAL_SKILLS=1 bash setup/pi-profile.sh HEAD
        if node setup/pi-provision.mjs 0000000000000000000000000000000000000000 2>/dev/null; then exit 1; fi
        node setup/pi-provision.mjs "$(git rev-parse HEAD)"
        test -L "$HOME/.pi/agent/settings.json"
        mkdir -p "$HOME/.pi/agent/sessions"
        printf "%s\n" "{\"type\":\"session\",\"version\":3,\"id\":\"pilot-session\",\"timestamp\":\"2026-01-01T00:00:00Z\",\"cwd\":\"/home/agent\"}" > "$HOME/.pi/agent/sessions/pilot.jsonl"
    '
for attempt in 1 2; do
    id=$(docker run -d --network none "${flags[@]}" "$image")
    docker exec "$id" bash -ec 'curl --retry 30 --retry-delay 1 --retry-connrefused --max-time 3 -fs http://127.0.0.1:3773/.well-known/t3/environment >/dev/null' || {
        echo 'T3 environment probe failed' >&2; exit 1;
    }
    printf '%s\n' '{"type":"get_commands"}' '{"type":"get_state"}' '{"type":"abort"}' |
        docker exec -i "$id" bash -elc 'cd "$HOME"; timeout 45 pi --mode rpc --offline --no-approve --session "$HOME/.pi/agent/sessions/pilot.jsonl"' |
        node -e '
          const results = require("node:fs").readFileSync(0,"utf8").trim().split("\n").map(JSON.parse);
          const reply = command => results.find(r => r.type === "response" && r.command === command && r.success);
          for (const name of ["workflows", "i-have-adhd"]) {
            if (!reply("get_commands")?.data.commands.some(c => c.source === "extension" && c.name === name)) throw Error("Missing extension " + name);
          }
          if (reply("get_state")?.data.sessionId !== "pilot-session" || !reply("abort")) throw Error("Session or idle abort failed");
        '
    docker stop -t 10 "$id" >/dev/null
    docker rm "$id" >/dev/null
    id=''
    echo "T3 container $attempt: environment, Pi commands, session ID and idle abort verified"
done
