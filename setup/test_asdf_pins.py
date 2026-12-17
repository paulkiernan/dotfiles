import hashlib
from pathlib import Path
import tempfile
import unittest

from update_asdf import PLATFORMS, update


def release(tag='v0.10.0', content=b'fixture'):
    assets = []
    for platform in PLATFORMS:
        name = f'asdf-{tag}-{platform}.tar.gz'
        assets.append({
            'name': name, 'state': 'uploaded',
            'browser_download_url': f'https://github.com/asdf-vm/asdf/releases/download/{tag}/{name}',
            'digest': 'sha256:' + hashlib.sha256(content).hexdigest(),
        })
    return {'tag_name': tag, 'assets': assets, 'draft': False, 'prerelease': False}


class PinTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.lock = Path(temp.name) / 'asdf.lock'
        self.lock.write_text('v0.9.9\n')

    def apply(self, data, content=b'fixture'):
        return update(data, self.lock, lambda _: content)

    def reject(self, data, content=b'fixture'):
        before = self.lock.read_bytes()
        with self.assertRaises(ValueError):
            self.apply(data, content)
        self.assertEqual(self.lock.read_bytes(), before)

    def test_numeric_upgrade_and_repeat(self):
        self.assertTrue(self.apply(release()))
        lines = self.lock.read_text().splitlines()
        self.assertEqual(lines[0], 'v0.10.0')
        self.assertEqual([row.split()[0] for row in lines[1:]], list(PLATFORMS))
        self.assertFalse(self.apply(release()))

    def test_same_version_replacement(self):
        self.apply(release())
        self.reject(release(content=b'replaced'), b'replaced')

    def test_unstable_or_older(self):
        for tag in ('v0.9.8', 'v0.10.0-rc.1', 'latest', 'v1.0.0/other'):
            self.reject(release(tag))
        for flag in ('draft', 'prerelease'):
            self.reject({**release(), flag: True})

    def test_incomplete_or_duplicate(self):
        data = release()
        data['assets'].pop()
        self.reject(data)
        data = release()
        data['assets'].append(data['assets'][-1])
        self.reject(data)

    def test_unverifiable_asset(self):
        for field, value in [('browser_download_url', 'https://example.org/archive'),
                             ('state', 'new'), ('digest', None), ('digest', 'sha256:bad')]:
            data = release()
            data['assets'][-1][field] = value
            self.reject(data)
        self.reject(release(), b'corrupt download')
