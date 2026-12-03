"""Offline checks for release triggers and race-safe GitHub CLI publishing."""
import json
import os
import re
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
VERSION = re.search(
    r'^version:\s*(\S+)',
    (ROOT / 'pubspec.yaml').read_text(encoding='utf-8'),
    re.MULTILINE,
).group(1)
TAG = f"v{VERSION.split('+', 1)[0]}"

FAKE_GH = r'''#!/usr/bin/env python3
import json, os, pathlib, sys
p = pathlib.Path(os.environ['FAKE_GH_STATE'])
s = json.loads(p.read_text())
a = sys.argv[1:]
s['calls'].append(a)
code = 0
if a[:2] == ['release', 'view']:
    if not s['exists']:
        code = 1
    elif '--json' in a:
        print('\n'.join(s['assets']))
elif a[:2] == ['release', 'create']:
    s['notes'] = pathlib.Path(a[a.index('--notes-file') + 1]).read_text()
    s['exists'] = True
    if os.environ.get('FAKE_CREATE_RACE') == '1':
        code = 1
elif a[:2] == ['release', 'upload']:
    name = pathlib.Path(a[3]).name
    if os.environ.get('FAKE_UPLOAD_FAIL') == '1':
        code = 1
    elif os.environ.get('FAKE_UPLOAD_RACE') == '1':
        s['assets'].append(name)
        code = 1
    else:
        s['assets'].append(name)
else:
    code = 99
p.write_text(json.dumps(s))
sys.exit(code)
'''


class ReleaseScriptsTest(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.directory = Path(self.temp.name)
        self.state = self.directory / 'state.json'
        self.state.write_text(json.dumps({'exists': False, 'assets': [], 'calls': []}))
        fake = self.directory / 'gh'
        fake.write_text(FAKE_GH)
        fake.chmod(0o755)
        self.asset = self.directory / 'test package.zip'
        self.asset.write_bytes(b'fixture artifact')
        self.environment = dict(os.environ, PATH=f'{self.directory}{os.pathsep}{os.environ["PATH"]}',
                                FAKE_GH_STATE=str(self.state), GITHUB_EVENT_NAME='push',
                                GITHUB_REF=f'refs/tags/{TAG}')

    def run_publish(self, *assets, **environment):
        return subprocess.run(['bash', str(ROOT / 'scripts/publish_release_assets.sh'),
                               *map(str, assets)], cwd=ROOT,
                              env=dict(self.environment, **environment), capture_output=True, text=True)

    def read_state(self):
        return json.loads(self.state.read_text())

    def test_creates_release_and_uploads(self):
        result = self.run_publish(self.asset)
        self.assertEqual(result.returncode, 0, result.stderr)
        state = self.read_state()
        create = next(c for c in state['calls'] if c[1] == 'create')
        self.assertIn('--verify-tag', create)
        self.assertEqual(state['assets'], [self.asset.name])
        notes = ROOT / f'docs/releases/{TAG}.md'
        if notes.is_file():
            self.assertEqual(state['notes'], notes.read_text())

    def test_tag_verifier_reads_pubspec_as_utf8(self):
        environment = dict(os.environ, LC_ALL='C', LANG='C')
        environment.pop('PYTHONUTF8', None)
        result = subprocess.run(
            [
                sys.executable,
                '-X',
                'utf8=0',
                str(ROOT / 'scripts/verify_release_tag.py'),
                TAG,
            ],
            cwd=ROOT,
            env=environment,
            capture_output=True,
            text=True,
        )
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_prerelease_tag_creates_a_prerelease(self):
        import shutil
        scripts = self.directory / 'scripts'
        scripts.mkdir()
        for name in ['verify_release_tag.py', 'publish_release_assets.sh']:
            shutil.copyfile(ROOT / 'scripts' / name, scripts / name)
        (self.directory / 'pubspec.yaml').write_text('version: 2.1.4-beta.1+2082\n')
        result = subprocess.run(
            ['bash', str(scripts / 'publish_release_assets.sh'), str(self.asset)],
            cwd=ROOT, env=dict(self.environment, GITHUB_REF='refs/tags/v2.1.4-beta.1'),
            capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        create = next(c for c in self.read_state()['calls'] if c[1] == 'create')
        self.assertIn('--prerelease', create)

    def test_existing_release_notes_and_asset_are_untouched(self):
        self.state.write_text(json.dumps({'exists': True, 'assets': [self.asset.name], 'calls': []}))
        self.assertEqual(self.run_publish(self.asset).returncode, 0)
        self.assertTrue(all(c[1] == 'view' for c in self.read_state()['calls']))

    def test_concurrent_creation_is_safe(self):
        result = self.run_publish(self.asset, FAKE_CREATE_RACE='1')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.read_state()['assets'], [self.asset.name])

    def test_concurrent_upload_is_safe(self):
        result = self.run_publish(self.asset, FAKE_UPLOAD_RACE='1')
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_real_upload_failure_fails_job(self):
        self.assertNotEqual(self.run_publish(self.asset, FAKE_UPLOAD_FAIL='1').returncode, 0)

    def test_manual_run_and_wrong_tag_do_not_publish(self):
        for env in [{'GITHUB_EVENT_NAME': 'workflow_dispatch'},
                    {'GITHUB_REF': 'refs/heads/main'},
                    {'GITHUB_REF': 'refs/tags/v0.0.0'},
                    {'GITHUB_REF': f'refs/tags/v{VERSION}'}]:
            self.assertNotEqual(self.run_publish(self.asset, **env).returncode, 0)
        self.assertEqual(self.read_state()['calls'], [])

    def test_missing_empty_or_no_assets_fail_before_release_creation(self):
        empty = self.directory / 'empty.deb'
        empty.touch()
        for assets in [(), (empty,), (self.directory / 'missing.exe',)]:
            self.assertNotEqual(self.run_publish(*assets).returncode, 0)
        self.assertEqual(self.read_state()['calls'], [])

    def test_platforms_share_tag_validation_and_upload_helper(self):
        for platform in ['android', 'linux', 'windows', 'ios']:
            workflow = (ROOT / f'.github/workflows/build_{platform}.yml').read_text()
            self.assertIn("- 'v*'", workflow)
            self.assertNotIn('branches:', workflow)
            self.assertIn('contents: write', workflow)
            self.assertIn('scripts/verify_release_tag.py', workflow)
            self.assertIn('scripts/publish_release_assets.sh', workflow)
            self.assertNotIn('gh release edit', workflow)
            self.assertIn("github.event_name == 'push'", workflow)


if __name__ == '__main__':
    unittest.main()
