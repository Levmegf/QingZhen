import sys,sysconfig,shutil,os,zipfile
from pathlib import Path
if sys.version_info[:2] != (3,12):raise SystemExit('Use standalone CPython 3.12')
src=Path(sysconfig.get_path('stdlib'))
root=Path(sys.argv[1]).resolve()
lib=root/'lib'/'python3.12'
sp=lib/'site-packages'
sp.mkdir(parents=True,exist_ok=True)
(root/'bin').mkdir(exist_ok=True)
shutil.copy2(Path(sys.executable).resolve(),root/'bin/python3.12')
def ignore(folder, names):
    return set(names)&{'tests','test','__pycache__','examples','doc','docs','include','idlelib','turtledemo','venv','ensurepip','tkinter','config-3.12-darwin','site-packages','lib-dynload','distutils','_testcapi'}
with zipfile.ZipFile(root/'lib/python312.zip','w',compression=zipfile.ZIP_DEFLATED) as z:
    for folder,dirs,files in os.walk(src):
        dirs[:]=[d for d in dirs if d not in ignore(folder,dirs)]
        for f in files:
            if f.endswith(('.py','.txt')):
                path=Path(folder)/f;z.write(path,path.relative_to(src))
shutil.copytree(src/'lib-dynload',lib/'lib-dynload',ignore=shutil.ignore_patterns('_test*','_tkinter*','_sqlite*','_ssl*','_curses*','_hashlib*','_dbm*'),dirs_exist_ok=True)
shutil.copy2(src/'LICENSE.txt',root/'Python-LICENSE.txt')
