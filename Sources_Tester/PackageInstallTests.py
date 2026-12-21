"""Exercise the installer in a sandbox directory with process control disabled."""
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[1] / 'Packaging/Scripts/postinstall'
APP = Path(sys.argv.pop(1)).resolve() if len(sys.argv) == 2 else None


@unittest.skipUnless(APP and (APP / 'Contents/Info.plist').exists(), 'pass a signed DKST.app path')
class InstallTests(unittest.TestCase):
    def test_install(self):
        for scenario in ('upgrade', 'rollback', 'downgrade', 'busy', 'new', 'invalid'):
            with self.subTest(scenario=scenario), tempfile.TemporaryDirectory() as temp:
                root = Path(temp)
                stage, dest = root / 'stage', root / 'input/DKST.app'
                src = stage / 'DKST.app'
                shutil.copytree(APP, src, symlinks=True)
                if scenario != 'new':
                    shutil.copytree(src, dest, symlinks=True)
                    (dest / 'old').write_text('old')
                    if scenario == 'downgrade':
                        subprocess.check_call(['plutil', '-replace', 'CFBundleVersion', '-string',
                                               '99.0.0', str(dest / 'Contents/Info.plist')])
                if scenario == 'invalid':
                    (src / 'Contents/MacOS/DKST').write_text('bad')
                script = SCRIPT.read_text().replace('/private/var/db/com.dinkisstyle.inputmethod.DKST', str(stage))
                script = script.replace('/Library/Input Methods', str(root / 'input'))
                script = script.replace('/usr/bin/pkill', '/usr/bin/false')
                script = script.replace('/usr/bin/pgrep', '/usr/bin/true' if scenario == 'busy' else '/usr/bin/false')
                script = script.replace('/bin/sleep', '/usr/bin/true')
                if scenario == 'rollback':
                    script = script.replace('! verify "$dest"', '! /usr/bin/false')
                self.assertNotIn('/Library/Input Methods', script)
                self.assertNotIn('pkill', script)
                result = subprocess.run(['bash', '-c', script, 'test', 'pkg', 'stage', '/'],
                                        capture_output=True, text=True)
                self.assertEqual(result.returncode == 0, scenario in ('upgrade', 'new'), result.stderr)
                self.assertEqual((dest / 'old').exists(), scenario not in ('upgrade', 'new'))
                if scenario == 'upgrade':
                    self.assertTrue((stage / 'rollback/DKST.app/old').exists())
                if scenario == 'rollback':
                    self.assertTrue(list(stage.glob('previous.*/rejected.app')))


if __name__ == '__main__':
    unittest.main()
