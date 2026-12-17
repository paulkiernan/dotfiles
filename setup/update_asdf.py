"""gh api repos/asdf-vm/asdf/releases/latest | python3 setup/update_asdf.py"""

import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys

LOCK = Path(__file__).with_name('asdf.lock')
PLATFORMS = ('darwin-amd64', 'darwin-arm64', 'linux-amd64', 'linux-arm64')


def version(tag):
    if not re.fullmatch(r'v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)', tag):
        raise ValueError('Expected a stable vMAJOR.MINOR.PATCH tag')
    return tuple(map(int, tag[1:].split('.')))


def download(url):
    # Hash bytes without extracting or running upstream code.
    return subprocess.check_output([
        'curl', '--proto', '=https', '--proto-redir', '=https', '-fsSL',
        '--max-filesize', '67108864', '--max-time', '90', '--retry', '2', url,
    ])


def update(release, lock=LOCK, fetch=download):
    current = lock.read_text()
    old = version(current.splitlines()[0])
    tag = release['tag_name']
    new = version(tag)
    if release['draft'] is not False or release['prerelease'] is not False:
        raise ValueError('Refusing an unpublished or prerelease build')
    if new < old:
        raise ValueError('Refusing an asdf downgrade')

    rows = [tag]
    for platform in PLATFORMS:
        name = f'asdf-{tag}-{platform}.tar.gz'
        matches = [item for item in release['assets'] if item['name'] == name]
        if len(matches) != 1:
            raise ValueError(f'Expected exactly one {name}')
        asset = matches[0]
        url = f'https://github.com/asdf-vm/asdf/releases/download/{tag}/{name}'
        if asset['browser_download_url'] != url or asset['state'] != 'uploaded':
            raise ValueError(f'Unexpected asset source or state: {name}')
        digest = hashlib.sha256(fetch(url)).hexdigest()
        if asset.get('digest') != f'sha256:{digest}':
            raise ValueError(f'Missing or mismatched GitHub digest: {name}')
        rows.append(f'{platform} {digest}')

    candidate = '\n'.join(rows) + '\n'
    if new == old:
        if current != candidate:
            raise ValueError('Existing asdf release changed; investigate manually')
        return False
    lock.write_text(candidate)
    return True


if __name__ == '__main__':
    print('Updated asdf.lock' if update(json.load(sys.stdin)) else 'All four asdf pins verified')
