"""Inspect exactly what git archive exports. Does not read untracked files."""
import hashlib
from io import BytesIO
import plistlib
import re
import subprocess
import sys
import tarfile
from pathlib import PurePosixPath

# Reviewed upstream notices. Update explicitly after checking the new sources.
notices = {
    'LICENSE': '8354e1fc254b7dd90cb3a579a682d6d6d94935c33ef3cff1062402ff771e858e',
    'Licenses/GPL-2.0-only.txt': 'aaf135472f81c5b4a0dca9367e5bb5e9750032b5bebe5442b36e4c0a47430df3',
    'Licenses/LGPL-3.0-only.txt': '996af0513df21f7496288951c41428a03c174e9e4a9d63665c57d670f845ccb1',
    'Licenses/libjpeg-turbo/ARM-NEON-NOTICE.txt': '580f3b5501c5a823ccb31a95dae4ce251a74187b902949793770c6489684a12f',
    'Licenses/libjpeg-turbo/LICENSE.md': 'e548c96c0c09397c94b5c5531836c02ff2c403f1f2b130cad8e3ec9439b5a7cc',
    'Licenses/libjpeg-turbo/README.ijg': 'f4a85f8677ca4e41b185c0a9f7c31a30ddb9ce43c561483ee92ef12db37c2a10',
    'Licenses/libjxl/LICENSE': '8405932022a556380c2d8c272eff154a923feb197233f348ce5f7334fb0a5ede',
    'Licenses/libjxl/PATENTS': '91915f8ae056a68a3c5bdf05d9f6f78bb6903e27a8ca3a8434c9e4ac87300575',
    'core/SSIMULACRA2-LICENSE': 'a56fce8b8fa022f27151edd903ef41e9b7628d80efd307e74719cf67d3871f97',
}
root_files = set(('LICENSE NOTICE README.md THIRD_PARTY.md CONTRIBUTING.md .gitignore '
                  'requirements.txt requirements-dev.txt requirements-macos-arm64.lock build.sh').split())
sources = {'App': {'.swift'}, 'CoreNative': {'.cpp', '.h', '.mm', '.sh'},
           'Scripts': {'.py', '.sh'}, 'Tests': {'.py', '.swift'}, 'core': {'.py'}}
required = root_files | set(notices) | {
    'App/Info.plist', 'App/ui/logo.svg', 'App/ui/presets.json',
    'CoreNative/scorer.cpp', 'CoreNative/weights.h', 'core/jpeg_transform.py',
    'Scripts/check_release.sh', 'Scripts/check_source.py', 'Tests/verify_jpeg.py',
}
sensitive = re.compile(
    r'/(?:Users|home)/[^/\s]+/|/private/var/' r'folders/|-----BEGIN [A-Z ]*PRIVATE KEY-----|'
    r'gh[pousr]_[A-Za-z0-9]{30,}|github_pat_\w{30,}|AKIA[A-Z0-9]{16}|'
    r'https?://[^/\s:@]+:[^/\s@]+@|data:image/[^;]+;base64,'
)


def require(condition, message):
    if not condition:
        raise SystemExit(message)


ref = sys.argv[1] if len(sys.argv) > 1 else 'HEAD'
tree = subprocess.check_output(['git', 'rev-parse', '--verify', '--end-of-options',
                                ref + '^{tree}'], text=True).strip()
data = subprocess.check_output(['git', 'archive', '--format=tar', tree])
files = {}
with tarfile.open(fileobj=BytesIO(data), mode='r:') as archive:
    for entry in archive:
        if entry.isdir():
            continue
        name = entry.name
        path = PurePosixPath(name)
        require(entry.isfile() and (name in required or (
            len(path.parts) == 2 and path.suffix in sources.get(path.parts[0], set()))),
            'Unexpected source entry: ' + name)
        raw = archive.extractfile(entry).read()
        require(0 < len(raw) < 1024 * 1024 and b'\0' not in raw, 'Unexpected content: ' + name)
        if name in notices:
            require(hashlib.sha256(raw).hexdigest() == notices[name], 'Review notice: ' + name)
        files[name] = raw.decode('utf-8')
        require(not sensitive.search(files[name]), 'Review potentially sensitive data in ' + name)

require(required <= files.keys(), 'Missing: ' + str(sorted(required - files.keys())))
for name in ('CoreNative/scorer.cpp', 'CoreNative/weights.h'):
    require('SPDX-License-Identifier: BSD-3-Clause' in files[name], 'Check attribution: ' + name)
pins = files['requirements-macos-arm64.lock'].splitlines()
require(all(re.fullmatch(r'[\w-]+==[\d.]+ --hash=sha256:[a-f0-9]{64}', p)
            for p in pins), 'Missing or invalid wheel hash')
require(sorted(p.split()[0] for p in pins) == sorted(files['requirements.txt'].lower().splitlines()),
        'Runtime requirements differ from lock')
version = plistlib.loads(files['App/Info.plist'].encode())['CFBundleShortVersionString']
require(version in files['README.md'].splitlines()[0], 'README version mismatch')
print(f'QingZhen {version} | tree {tree} | {len(files)} UTF-8 files | {len(notices)} notices OK')
