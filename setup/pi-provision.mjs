// Explicit online step for a reviewed, dedicated profile. Stop Pi first.
// node setup/pi-provision.mjs <full-reviewed-revision>
// Packages run as this user. Do not provision from a project-local config.
import { execFileSync } from 'node:child_process';
import { readFileSync, realpathSync } from 'node:fs';
import { homedir } from 'node:os';
import { join } from 'node:path';
import assert from 'node:assert/strict';

const home = homedir();
const current = join(home, '.local/share/pi-profile/current');
const agent = join(home, '.pi/agent');
const revision = process.argv[2];
if (process.argv.length !== 3 || !/^[a-f0-9]{40}$/.test(revision)) {
  throw Error('Pass the full reviewed profile commit SHA');
}
const git = (...args) => execFileSync('git', args, { cwd: import.meta.dirname, encoding: 'utf8' }).trim();
const read = path => readFileSync(path, 'utf8').trim();
assert.equal(read(join(current, 'REVISION')), revision, 'Active profile is not the reviewed revision');
assert.equal(realpathSync(join(agent, 'settings.json')), realpathSync(join(current, '.pi/agent/settings.json')), 'Unmanaged settings');
const { packages } = JSON.parse(git('show', `${revision}:pi/.pi/agent/settings.json`));
assert.deepEqual(JSON.parse(read(join(agent, 'settings.json'))).packages, packages, 'Package declarations differ from reviewed settings');
const expected = JSON.parse(git('show', `${revision}:setup/pi-profile.json`)).pi;
const pi = args => execFileSync('pi', args, { cwd: home, encoding: 'utf8', timeout: 120000, stdio: ['ignore', 'pipe', 'inherit'] });
assert.equal(pi(['--version']).trim(), expected, 'Unexpected Pi version');
const plans = packages.map(pin => {
  const npm = /^npm:(@quintinshaw\/pi-dynamic-workflows)@(\d+\.\d+\.\d+)$/.exec(pin);
  const repo = /^git:github.com\/(ayghri\/i-have-adhd)@([0-9a-f]{40})$/.exec(pin);
  if (npm) return { pin, verify: () => {
    const pkg = JSON.parse(read(join(agent, 'npm/node_modules', npm[1], 'package.json')));
    return pkg.name === npm[1] && pkg.version === npm[2];
  } };
  if (repo) return { pin, verify: () => read(join(agent, 'git/github.com', repo[1], '.git/HEAD')) === repo[2] };
  throw Error('Unexpected package or non-exact pin; review before provisioning');
});
for (const { pin, verify } of plans) {
  pi(['--agent-dir', agent, 'install', pin]);
  assert(verify(), 'Installed metadata does not match pin');
  console.log(`Verified ${pin}`);
}
