import plistlib
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest import TestCase, main
from zipfile import ZipFile

from release_pair import metadata


class ReleasePairTests(TestCase):
    def test_artifact_identity(self):
        with TemporaryDirectory() as tmp:
            path = Path(tmp, 'Feather.ipa')
            info = dict(CFBundleIdentifier='thewonderofyou.Feather', CFBundleShortVersionString='2.10.0',
                        CFBundleVersion='abc1234', CFBundleExecutable='Feather')
            with ZipFile(path, 'w') as archive:
                archive.writestr('Payload/Feather.app/Info.plist', plistlib.dumps(info))
                archive.writestr('Payload/Feather.app/Feather', b'example')
            data = metadata(path, 'thewonderofyou.Feather', 'abc1234')
            self.assertEqual(data['size'], path.stat().st_size)
            self.assertEqual(data['version'], '2.10.0')
            self.assertEqual(len(data['sha256']), 64)
            self.assertEqual(data['downloadURL'], 'https://cert.appbank.pw/Feather.ipa')
            with self.assertRaises(ValueError):
                metadata(path, 'pw.appbank.FeatherInstaller', 'abc1234')
            with self.assertRaises(ValueError):
                metadata(path, 'thewonderofyou.Feather', 'another')


if __name__ == '__main__':
    main()
