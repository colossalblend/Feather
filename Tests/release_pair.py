"""Validate built IPAs and emit local OTA metadata. Does not publish files."""
import hashlib
import json
import plistlib
import re
import sys
from pathlib import Path
from zipfile import ZipFile


def metadata(path, identifier, build):
    size = path.stat().st_size
    if not 0 < size <= 300_000_000:
        raise ValueError(f'{path}: invalid size')
    with ZipFile(path) as archive:
        plist, = [name for name in archive.namelist() if re.fullmatch(r'Payload/[^/]+\.app/Info\.plist', name)]
        info = plistlib.loads(archive.read(plist))
        version = info['CFBundleShortVersionString']
        if (info['CFBundleIdentifier'] != identifier or info['CFBundleVersion'] != build
                or not re.fullmatch(r'[0-9]+\.[0-9]+\.[0-9]+', version)):
            raise ValueError(f'{path}: unexpected bundle identifier, build or version')
        executable = info['CFBundleExecutable']
        if '/' in executable or archive.getinfo(plist[:-10] + executable).file_size == 0 or archive.testzip():
            raise ValueError(f'{path}: missing executable or corrupt archive')
    sha = hashlib.sha256()
    with path.open('rb') as file:
        for chunk in iter(lambda: file.read(1024 * 1024), b''):
            sha.update(chunk)
    return dict(build=build, version=version, size=size, sha256=sha.hexdigest(),
                downloadURL='https://cert.appbank.pw/' + path.name)


if __name__ == '__main__':
    directory = Path(sys.argv[1])
    commit = sys.argv[2]
    release = metadata(directory / 'Feather.ipa', 'thewonderofyou.Feather', commit)
    release['installer'] = metadata(directory / 'FeatherInstaller.ipa', 'pw.appbank.FeatherInstaller', commit)
    release['notes'] = 'Новый экран установки, повтор передачи при обрыве и проверка файлов обновления.'
    (directory / 'feather_release.json').write_text(json.dumps(release, ensure_ascii=False, indent=2) + '\n', encoding='utf8')
