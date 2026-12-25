"""Build a local runtime from a private interpreter and three installed wheels.

Never merge site-packages from the host or a previously built application.
"""
from pathlib import Path
import base64,csv,hashlib,shutil,sys,zipfile
src,dest,wheels=(Path(x).resolve() for x in sys.argv[1:4])
lib=Path('lib/python3.12')
sp=dest/lib/'site-packages'
sp.mkdir(parents=True)
(dest/'bin').mkdir()
for f in ['bin/python3.12','Python-LICENSE.txt']:
    shutil.copy2(src/f,dest/f)
shutil.copytree(src/lib/'lib-dynload',dest/lib/'lib-dynload',
                ignore=shutil.ignore_patterns('_test*','_xx*','_tkinter*','_curses*','_sqlite*','_ctypes_test*'))
archive=Path('lib/python312.zip')
skip=('idlelib/','unittest/','test/','ensurepip/','tkinter/','venv/','turtledemo/','pydoc_data/','lib2to3/','distutils/','xmlrpc/','pydoc.py','doctest.py','turtle.py','antigravity.py','site-packages/')
with zipfile.ZipFile(src/archive) as old,zipfile.ZipFile(dest/archive,'w',compression=zipfile.ZIP_DEFLATED) as new:
    for i in old.infolist():
        if not i.filename.startswith(skip) and not i.filename.endswith('.pyc'):new.writestr(i.filename,old.read(i))

packages={'pillow':('PIL/',),'pyjpegli':('pyjpegli.cpython-',),
          }
for line in (Path(__file__).resolve().parents[1]/'requirements.txt').read_text().splitlines():
    name,version=line.split('==')
    name=name.lower().replace('-','_')
    prefix=packages.pop(name)
    dist=name+'-'+version
    info=wheels/(dist+'.dist-info')
    if not (info/'RECORD').is_file():raise SystemExit(f'Install {dist} into QF_DEPS from the lock file')
    with (info/'RECORD').open(newline='') as fh:
        for rel,digest,_ in csv.reader(fh):
            path=Path(rel)
            if path.is_absolute() or '..' in path.parts:raise SystemExit('Invalid RECORD path')
            if '__pycache__' in path.parts or path.suffix in ('.pyc','.pyi'):continue
            # Keep the transitive Mach-O closure of _imaging and _webp only.
            if name=='pillow' and path.suffix=='.so' and not path.name.startswith(('_imaging.', '_webp.')):
                continue
            if name=='pillow' and path.suffix=='.dylib' and not path.name.startswith((
                    'libtiff.', 'libjpeg.', 'libopenjp2.', 'libz.', 'libxcb.', 'libXau.', 'liblzma.',
                    'libwebp.', 'libwebpmux.', 'libwebpdemux.', 'libsharpyuv.')):
                continue
            if rel.startswith(prefix):
                target=sp/path
            elif path.parts[0]==info.name and (path.parts[1] in ('licenses','sboms','METADATA','WHEEL') or
                                               path.name.upper().startswith(('COPYING','LICENSE','NOTICE'))):
                target=dest/'Licenses'/dist/Path(*path.parts[1:])
            else:continue
            original=wheels/path
            if not original.resolve().is_relative_to(wheels):raise SystemExit('External wheel link')
            sha=base64.urlsafe_b64encode(hashlib.sha256(original.read_bytes()).digest()).decode().rstrip('=')
            if digest!='sha256='+sha:raise SystemExit('Wheel integrity mismatch: '+rel)
            target.parent.mkdir(parents=True,exist_ok=True)
            shutil.copy2(original,target)
    if not (dest/'Licenses'/dist/'licenses').is_dir():raise SystemExit('Missing license: '+dist)
if packages:raise SystemExit('Missing runtime dependency')
