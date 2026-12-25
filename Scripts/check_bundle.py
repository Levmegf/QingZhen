"""Validate actual Apple Silicon preview contents. Does not attest notarization."""
from pathlib import Path
import re
import subprocess
import sys

app = Path(sys.argv[1]).resolve()
resources = app / 'Contents/Resources'
repo = Path(__file__).resolve().parents[1]
for src in [*list((repo/'Licenses').rglob('*')), repo/'LICENSE', repo/'NOTICE', repo/'THIRD_PARTY.md',
            repo/'core/SSIMULACRA2-LICENSE', repo/'requirements-macos-arm64.lock']:
    if src.is_file() and src.read_bytes() != (resources/src.relative_to(repo)).read_bytes():
        raise SystemExit('Notice or lock mismatch: '+src.name)
forbidden = re.compile(r'libheif|pillow[-_]heif|libde265|x265|libavif|libx264',re.I)
binaries = []
for f in app.rglob('*'):
    if f.is_symlink() or forbidden.search(f.name):
        raise SystemExit('Unexpected entry: '+str(f))
    if not f.is_file():
        continue
    with f.open('rb') as stream:
        magic = stream.read(4)
    if magic not in (b'\xcf\xfa\xed\xfe',b'\xca\xfe\xba\xbe',b'\xca\xfe\xba\xbf'):
        continue
    binaries.append(f)
    if forbidden.search(subprocess.check_output(['strings','-a',f],text=True,errors='replace')):
        raise SystemExit('Unexpected codec signature: '+f.name)
    # otool -L includes the library's own install name, which is not a dependency.
    own = subprocess.check_output(['otool','-D',f],text=True).splitlines()[1:]
    for line in subprocess.check_output(['otool','-L',f],text=True).splitlines()[1:]:
        path = line.strip().split(' (compatibility')[0]
        if path.startswith(('/System/Library/','/usr/lib/')):
            continue
        if path in own:
            continue
        target = (f.parent / path.removeprefix('@loader_path/')).resolve()
        if not path.startswith('@loader_path/') or not target.is_relative_to(app) or not target.is_file():
            raise SystemExit('Unexpected dependency: '+path)
    version = re.findall(r'minos (\d+)\.',subprocess.check_output(['otool','-l',f],text=True))
    if any(int(v)>14 for v in version):
        raise SystemExit('Requires newer macOS: '+f.name)
heic = subprocess.check_output(['otool','-L',resources/'core/heic.dylib'],text=True)
if not all(s+'.framework/' in heic for s in ('ImageIO','VideoToolbox','CoreVideo')):
    raise SystemExit('Missing Apple codec frameworks')
print('Checked',len(binaries),'Mach-O files and native HEIC dependencies')
