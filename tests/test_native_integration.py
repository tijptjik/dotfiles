"""Apply native system policy to synthetic roots; never touch /etc."""
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

from managed_files_support import UNCHANGED_REPORT
ROOT=Path(__file__).resolve().parents[1]
class NativeIntegrationTests(unittest.TestCase):
    def test_system_manifests_apply_idempotently_in_isolation(self):
        import shutil
        binary=os.environ.get('TJIKUP_BINARY',str(Path.home()/'code/tjikos/apps/tjikup/target/debug/tjikup'))
        for host in ['fi','li','si']:
            with self.subTest(host=host), tempfile.TemporaryDirectory() as directory:
                root=Path(directory);policy=root/'policy'
                shutil.copytree(ROOT/f'system/native/{host}',policy)
                spec=json.loads((policy/'manifest.json').read_text());spec.pop('host')
                for entry in spec['entries']:
                    if 'uid' in entry:entry['uid']=os.getuid();entry['gid']=os.getgid()
                for name in json.loads((policy/'encrypted.json').read_text()) if (policy/'encrypted.json').exists() else []:
                    source=policy/name;source.parent.mkdir(parents=True,exist_ok=True)
                    source.write_text('SYNTHETIC-ENCRYPTED-CONTENT')
                (policy/'manifest.json').write_text(json.dumps(spec))
                destination=root/'destination';destination.mkdir()
                command=[binary,'files','apply','--workflow-output', '--manifest',str(policy/'manifest.json'),
                         '--state-dir',str(root/'state'),'--root',str(destination)]
                for attempt in range(2):
                    result=subprocess.run(command,capture_output=True,text=True)
                    self.assertEqual(result.returncode,0,result.stderr)
                    if attempt:
                        self.assertRegex(result.stdout, UNCHANGED_REPORT)
                self.assertFalse((destination/'etc/fstab').exists() and host=='si')
                repo = destination/'etc/yum.repos.d/plenty.repo'
                key = destination/'etc/pki/rpm-gpg/RPM-GPG-KEY-plenty'
                self.assertEqual(repo.exists(), host != 'si')
                self.assertEqual(key.exists(), host != 'si')
                if host != 'si':
                    self.assertIn({
                        'kind': 'absent',
                        'path': '/etc/yum.repos.d/_copr:copr.fedorainfracloud.org:paolino:zapfast.repo',
                    }, spec['entries'])
                    import configparser
                    import hashlib
                    config = configparser.ConfigParser()
                    config.read(repo)
                    plenty = config['plenty']
                    self.assertEqual(plenty['baseurl'], 'https://pkgs.plenty.is/rpm')
                    self.assertTrue(plenty.getboolean('enabled'))
                    self.assertTrue(plenty.getboolean('repo_gpgcheck'))
                    self.assertEqual(plenty['includepkgs'], 'zapfast')
                    self.assertEqual(plenty['gpgkey'], 'file:///etc/pki/rpm-gpg/RPM-GPG-KEY-plenty')
                    # https://zapfast.rocks/install pins B0B95BF2B3E883399AD408210F7B5D50F63E25E8.
                    self.assertEqual(hashlib.sha256(key.read_bytes()).hexdigest(),
                                     '79b5bfa052496c29aaed83b931d67de3460cb039a555c988ed7d592e195b6203')
