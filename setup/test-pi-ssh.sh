#!/usr/bin/env bash
# Disposable SSH pilot. Requires local pi-profile-test:local (see test-pi-linux.sh).
# Network only for installing OpenSSH and provisioning reviewed Pi extensions.
# No host keys, client keys, repositories or ports shared with the host.
set -euo pipefail
cd "$(dirname "$0")/.."
id=$(docker run -d --pull=never --network bridge --user root pi-profile-test:local sleep 360)
trap 'docker rm -f "$id" >/dev/null' EXIT
docker exec "$id" sh -ec 'apk add --no-cache openssh >/dev/null; mkdir -p /run/sshd'
git archive HEAD setup/pi-profile.{json,sh} setup/pi-provision.mjs pi/.pi shared/.agents omp/.omp/agent/managed-skills |
    docker exec -i -u node -e HOME=/home/node "$id" bash -ec '
        mkdir "$HOME/source"; cd "$HOME/source"; tar xf -
        git init -q; git add .; git -c user.name=fixture -c user.email=fixture@example.invalid commit -qm fixture
        PI_SKIP_EXTERNAL_SKILLS=1 bash setup/pi-profile.sh HEAD
        node setup/pi-provision.mjs "$(git rev-parse HEAD)"
    '
docker network disconnect bridge "$id"
[[ $(docker inspect --format '{{len .NetworkSettings.Networks}}' "$id") == 0 ]]
# Loopback only, explicit host-key trust from the generated public key. Keep
# both private keys in the throwaway container and never use an SSH agent.
docker exec -i "$id" bash -es <<'SSH'
cd /tmp
ssh-keygen -q -t ed25519 -N '' -f host
ssh-keygen -q -t ed25519 -N '' -f client
printf '127.0.0.1 %s\n' "$(<host.pub)" > known_hosts
mkdir -p /home/node/.ssh
cp client.pub /home/node/.ssh/authorized_keys
chown -R node:node /home/node/.ssh
# Alpine's node account starts locked. A disabled hash is enough for keys.
usermod -p '*' node 2>/dev/null || sed -i 's/^node:[^:]*:/node:*:/' /etc/shadow
/usr/sbin/sshd -f /dev/null -h /tmp/host -o ListenAddress=127.0.0.1 -o PermitRootLogin=no \
    -o AuthenticationMethods=publickey -o PasswordAuthentication=no -o DisableForwarding=yes
client=(ssh -F /dev/null -i /tmp/client -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=5 \
    -o UserKnownHostsFile=/tmp/known_hosts -o StrictHostKeyChecking=yes)
"${client[@]}" -n -tt node@127.0.0.1 'test -t 0 && test -f ~/.pi/agent/settings.json && pi --version'
printf '%s\n' '{"type":"get_commands"}' | "${client[@]}" -T node@127.0.0.1 'timeout 30 pi --offline --no-approve --mode rpc --no-session' | node -e '
  const rows = require("node:fs").readFileSync(0, "utf8").trim().split("\n").map(JSON.parse);
  const commands = rows.find(r => r.command === "get_commands" && r.success)?.data.commands;
  if (!["workflows", "i-have-adhd"].every(name => commands?.some(c => c.name === name && c.source === "extension"))) throw Error("Missing extension commands");
'
echo 'SSH PTY and non-interactive Pi RPC passed'
SSH
