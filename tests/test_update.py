import hashlib
import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
import zipfile

BIN = Path(__file__).resolve().parents[1]/'bin'
sys.path.insert(0, str(BIN))
import vpn_update as kit


class UpdateTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name).resolve()
        self.dest = self.home/'.local/bin'
        self.dest.mkdir(parents=True)
        archive = io.BytesIO()
        with zipfile.ZipFile(archive, 'w') as z:
            for name in kit.FILES:
                shutil.copy2(BIN/name, self.dest/name)
                data = (BIN/name).read_bytes()
                if name == 'vpn_update.py':
                    data = data.replace(kit.VERSION.encode(), b'v99.0.0')
                z.writestr('bin/'+name, data)
        self.data = archive.getvalue()
        digest = 'sha256:'+hashlib.sha256(self.data).hexdigest()
        self.release = json.dumps(dict(tag_name='v99.0.0', draft=False, prerelease=False,
            assets=[dict(name='vpn-kit-v99.0.0.zip', digest=digest)])).encode()
        for ctx in [patch.dict(os.environ, HOME=str(self.home)),
                    patch.object(kit, 'BIN', self.dest), patch.object(kit, 'STATE', self.home/'state'),
                    patch.object(kit, 'fetch', side_effect=lambda url: self.data if url.endswith('.zip') else self.release)]:
            ctx.start()
            self.addCleanup(ctx.stop)
        self.conf = self.home/'.config/vpn/config.yaml'
        self.conf.parent.mkdir(parents=True)
        self.conf.write_text('original')

    def check_original(self):
        for name in kit.FILES:
            self.assertEqual((self.dest/name).read_bytes(), (BIN/name).read_bytes())
        self.assertEqual(self.conf.read_text(), 'original')

    def test_rollback(self):
        kit.update('upgrade')
        self.assertEqual(subprocess.check_output([self.dest/'vpn','_kit-version'], text=True).strip(), 'v99.0.0')
        with patch.object(kit, 'VERSION', 'v99.0.0'):
            kit.update('rollback')
        self.check_original()

    def test_interrupted_replace(self):
        replace = os.replace
        def fail(src, dst):
            if src.name == 'vpnping':
                raise OSError('simulated failure')
            replace(src, dst)
        with patch.object(os, 'replace', fail), self.assertRaises(OSError):
            kit.update('upgrade')
        self.check_original()

    def test_bad_checksum(self):
        self.data += b'corrupt'
        with self.assertRaisesRegex(ValueError, 'SHA-256'):
            kit.update('upgrade')
        self.check_original()
