import sys,sysconfig,shutil,os,zipfile
from pathlib import Path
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
for name in ['numpy','PIL','numpy-*.dist-info','pillow-*.dist-info','scipy','scipy-*.dist-info','ssimulacra2','ssimulacra2-*.dist-info','pyjpegli*','pillow_heif*','_pillow_heif*','turbojpeg*']:
    for loc in [src/'site-packages',*[Path(base) for base in sys.argv[2:]]]:
        for package in loc.glob(name):
            if package.name=='scipy':
                for p in package.iterdir():
                    if not p.is_dir() or p.name in ['.dylibs','_lib','special','ndimage']:
                        dest=sp/'scipy'/p.name;dest.parent.mkdir(exist_ok=True)
                        if p.is_dir():shutil.copytree(p,dest,ignore=ignore,dirs_exist_ok=True)
                        else:shutil.copy2(p,dest)
            elif package.is_dir():shutil.copytree(package,sp/package.name,ignore=ignore,dirs_exist_ok=True)
            else:shutil.copy2(package,sp/package.name)
shutil.copy2(src/'LICENSE.txt',root/'Python-LICENSE.txt')
