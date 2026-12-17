#!/usr/bin/env node
// Usage: codeburn-t3 [--pair] [--json] [today|week|30days|month|all|lifetime]
// One report per tunnel. Requires the workstation's kubectl and CodeBurn CLI.
import { execFileSync, spawn } from 'node:child_process';
import { once } from 'node:events';
import { homedir } from 'node:os';
import { join } from 'node:path';

const args = new Set(process.argv.slice(2));
const pair = args.delete('--pair');
const json = args.delete('--json');
const [period = 'month'] = args;
if (args.size > 1 || !['today','week','30days','month','all','lifetime'].includes(period)) {
  console.error('Usage: codeburn-t3 [--pair] [--json] [today|week|30days|month|all|lifetime]');
  process.exit(2);
}
process.umask(0o077);
const cli = join(homedir(), '.local/bin/codeburn');
const kube = ['--context', 'admin@paulynomial', '-n', 'agents'];
const port = '17777';
const endpoint = `127.0.0.1:${port}`;
const env = { ...process.env, CODEBURN_CURSOR_SYNC: '0' };
function run(args) {
  try {
    return execFileSync(cli, ['devices', ...args], { env, encoding: 'utf8', timeout: 90000, stdio: ['ignore','pipe','pipe'] });
  } catch {
    // Never propagate command arguments (the one-time PIN) or raw usage logs.
    throw Error('CodeBurn request failed. Check the tunnel or retry pairing with --pair.');
  }
}
function ready(child, pattern, label) {
  return new Promise((resolve, reject) => {
    let text = '';
    const timer = setTimeout(() => reject(Error(`${label} timed out`)), 20000);
    const fail = () => { clearTimeout(timer); reject(Error(`${label} failed`)); };
    child.once('exit', fail);
    child.once('error', fail);
    child.stdout.on('data', chunk => {
      text = (text + chunk).slice(-4096);
      const match = pattern.exec(text);
      if (match) { clearTimeout(timer); resolve(match); }
    });
  });
}
const remote = `
set -eu
umask 077
export CODEBURN_CURSOR_SYNC=0
# Keep pairing material out of backup snapshots, including on older images.
sharing="$HOME/.config/codeburn/sharing"
if [[ ! -e $sharing && ! -L $sharing ]]; then
  mkdir -p "$HOME/.config/codeburn" "$HOME/.cache/codeburn-pairing"
  ln -s "$HOME/.cache/codeburn-pairing" "$sharing"
fi
[[ $(readlink "$sharing") == "$HOME/.cache/codeburn-pairing" ]]
mkdir -p "$HOME/.cache/codeburn-pairing"
"$HOME/.local/bin/codeburn" share --host 127.0.0.1 --port ${port} ${pair ? '--pair' : ''} </dev/null &
server=$!
trap 'kill "$server" 2>/dev/null || true; wait "$server" || true' EXIT
read -r -t 180 _ || true
`;
let forward, share;
const stop = () => { share?.stdin.end('stop\n'); forward?.kill(); };
for (const signal of ['SIGINT','SIGTERM']) process.once(signal, stop);
try {
  const pods = execFileSync('kubectl', [...kube, 'get', 'pods', '-l', 'app=t3code', '--field-selector=status.phase=Running', '-o', 'name'], { encoding: 'utf8', timeout: 10000 }).trim();
  if (!/^pod\/t3code-[a-z0-9-]+$/.test(pods)) throw Error('Expected exactly one running T3 pod');
  forward = spawn('kubectl', [...kube, 'port-forward', '--address=127.0.0.1', pods, `${port}:${port}`], { stdio: ['ignore','pipe','inherit'] });
  await ready(forward, /Forwarding from 127\.0\.0\.1:17777 /, 'Loopback tunnel');
  share = spawn('kubectl', [...kube, 'exec', '-i', pods, '--', 'bash', '-c', remote], { stdio: ['pipe','pipe','inherit'] });
  share.stdin.on('error', () => {});
  const match = await ready(share, pair ? /--pin (\d{6})/ : /paired device\(s\)/, 'Remote share');
  if (pair) run(['add', endpoint, '--pin', match[1]]);
  const report = JSON.parse(run(['--format','json','--period',period]));
  if (report.combined.reachableCount < 2 || report.combined.reachableCount !== report.combined.deviceCount) {
    throw Error('Incomplete report: ensure T3 is paired with codeburn-t3 --pair and all devices are reachable.');
  }
  if (json) console.log(JSON.stringify(report));
  else {
    const row = d => ({ calls: d.calls, tokens: d.totalTokens, cacheReads: d.cacheReadTokens, cost: d.cost.toFixed(2) });
    console.log(`CodeBurn: ${period}`);
    console.table([...report.perDevice.map(d => ({ device: d.local ? 'Local' : d.name, ...row(d) })), { device: 'Combined', ...row(report.combined) }]);
  }
} catch (error) {
  console.error(error.message);
  process.exitCode = 1;
} finally {
  stop();
  if (share && share.exitCode === null) {
    const timer = setTimeout(() => share.kill(), 4000);
    await once(share, 'close').catch(() => {});
    clearTimeout(timer);
  }
}
