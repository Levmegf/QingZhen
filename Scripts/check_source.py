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
    'Licenses/libjpeg-turbo/ARM-NEON-NOTICE.txt': '580f3b5501c5a823ccb31a95dae4ce251a74187b902949793770c6489684a12f',
    'Licenses/libjpeg-turbo/LICENSE.md': 'e548c96c0c09397c94b5c5531836c02ff2c403f1f2b130cad8e3ec9439b5a7cc',
    'Licenses/libjpeg-turbo/README.ijg': 'f4a85f8677ca4e41b185c0a9f7c31a30ddb9ce43c561483ee92ef12db37c2a10',
    'Licenses/libjxl/LICENSE': '8405932022a556380c2d8c272eff154a923feb197233f348ce5f7334fb0a5ede',
    'Licenses/libjxl/PATENTS': '91915f8ae056a68a3c5bdf05d9f6f78bb6903e27a8ca3a8434c9e4ac87300575',
    'Licenses/pillow/LICENSE.md': 'ba6bceebcba0fdd35488477c2cca8c4632ce82c74dbfbc87d886ce6fc4433579',
    'Licenses/pillow/README.ijg': '75815e3bf6484201a3c3d17a1bbf10f2e8e3237f84df10a2357ea896db2a81d6',
    'Licenses/pillow/zlib-ng.txt': '6c9f0d975b41afaa34d22f55bb8986ce69e5cb7ad327cb2b28820cd425edf5ee',
    'Licenses/python-standalone/LICENSE.bzip2.txt': '1f38bbc7caacafd65169276d759c0d88c991b753b643ce35d0e45ea1971dd441',
    'Licenses/python-standalone/LICENSE.cpython.txt': '86e61415828a8b5b06ec8d024e6f086ce155a8b85fd0c419c0ba4dc004e74fdd',
    'Licenses/python-standalone/LICENSE.expat.txt': '122f2c27000472a201d337b9b31f7eb2b52d091b02857061a8880371612d9534',
    'Licenses/python-standalone/LICENSE.libffi.txt': 'deaf3a42effb551a5b140fa9afefed183a27f1341c6d1bf430d106a5e6931fc0',
    'Licenses/python-standalone/LICENSE.liblzma.txt': '9a4062de0a2c388a98cf35a35d348b62fa97c838a71c3c28ee1a2d7d0a565b02',
    'Licenses/python-standalone/LICENSE.libuuid.txt': '122ee1f7e258f2c3c0e538a75c037684f420454bf3850ddc74ce750bbf5fe86b',
    'Licenses/python-standalone/LICENSE.mpdecimal.txt': '669512af7219f58be03a398766d7c9da11a3b3df9d3f05cb74c5ceca25c8da3b',
    'Licenses/python-standalone/LICENSE.openssl-3.txt': '7d5450cb2d142651b8afa315b5f238efc805dad827d91ba367d8516bc9d49e7a',
    'Licenses/python-standalone/LICENSE.sqlite.txt': '38bef3d28b24f145ea293bd3b6eb4b20396982abc8303128fb493986ea5bc719',
    'core/SSIMULACRA2-LICENSE': 'a56fce8b8fa022f27151edd903ef41e9b7628d80efd307e74719cf67d3871f97',
}
root_files = set(('LICENSE NOTICE README.md THIRD_PARTY.md CONTRIBUTING.md .gitignore '
                  'requirements.txt requirements-dev.txt requirements-macos-arm64.lock build.sh').split())
sources = {'App': {'.swift'}, 'CoreNative': {'.cpp', '.h', '.mm', '.sh'},
           'Scripts': {'.py', '.sh'}, 'Tests': {'.py', '.swift'}, 'core': {'.py'}}
required = root_files | set(notices) | {
    'App/Info.plist', 'App/ui/logo.svg', 'App/ui/presets.json',
    'CoreNative/scorer.cpp', 'CoreNative/weights.h', 'core/jpeg_transform.py',
    'CoreNative/heic.mm','CoreNative/hevc.mm','core/native_heic.py','Scripts/check_bundle.py','Scripts/check_release.sh', 'Scripts/check_source.py', 'Tests/verify_jpeg.py',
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
