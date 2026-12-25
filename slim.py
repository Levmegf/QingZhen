"""Create a fresh runtime, never prune the source interpreter in place."""
from pathlib import Path
import sys,shutil,zipfile
src,dest,extra=map(Path,sys.argv[1:4])
sp=Path('lib/python3.12/site-packages')
def exclude(folder,names):
    return [n for n in names if n in ('numpy','scipy','ssimulacra2','test','tests','__pycache__','examples','docs') or n.endswith(('.dist-info','.pyi','.pyc')) or n.startswith(('_test','_xx','_tkinter','_curses','_sqlite','_ctypes_test'))]
shutil.copytree(src,dest,ignore=exclude)
sources=[src/sp]
if extra.is_dir():
    shutil.copytree(extra,dest/sp,ignore=exclude,dirs_exist_ok=True)
    sources.append(extra)
notices=dest/'Licenses'
notices.mkdir(exist_ok=True)
for location in sources:
    for info in location.glob('*.dist-info'):
        if info.name.split('-')[0].lower() in ('scipy','numpy','ssimulacra2'):continue
        for f in info.rglob('*'):
            if f.is_file() and ('license' in str(f.relative_to(info)).lower() or f.name.startswith(('NOTICE','COPYING','METADATA'))):
                target=notices/info.stem/f.relative_to(info)
                target.parent.mkdir(exist_ok=True,parents=True)
                shutil.copy2(f,target)
archive=Path('lib/python312.zip')
skip=('idlelib/','unittest/','test/','ensurepip/','tkinter/','venv/','turtledemo/','pydoc_data/','lib2to3/','distutils/','xmlrpc/','pydoc.py','doctest.py','turtle.py','antigravity.py')
with zipfile.ZipFile(src/archive) as old,zipfile.ZipFile(dest/archive,'w',compression=zipfile.ZIP_DEFLATED) as new:
    for i in old.infolist():
        if not i.filename.startswith(skip) and not i.filename.endswith('.pyc'):new.writestr(i.filename,old.read(i))
