"""Precompile the worker's hot imports at build time. The app and runtime are signed together."""
import importlib.util, os, sys, zipfile, py_compile
from importlib._bootstrap_external import _code_to_hash_pyc
from pathlib import Path
root=Path(sys.executable).resolve().parent.parent/'lib'
archive=root/'python312.zip'
sys.path.insert(0,str(Path(__file__).resolve().parent/'core'))
import jobs
from PIL import Image, JpegImagePlugin, WebPImagePlugin, PngImagePlugin
from concurrent.futures import ThreadPoolExecutor
with ThreadPoolExecutor(1) as pool:pool.submit(lambda:None).result()
files=[Path(mod.__file__) for mod in tuple(sys.modules.values()) if getattr(mod,'__file__',None)]
hot={str(path.relative_to(archive)).removesuffix('c') for path in files if path.is_relative_to(archive)}
with zipfile.ZipFile(archive) as z,zipfile.ZipFile(archive.with_suffix('.tmp'),'w') as out:
    for info in z.infolist():
        if info.filename.endswith('.pyc'):continue
        data=z.read(info)
        out.writestr(info,data)
        if info.filename in hot and info.filename.endswith('.py'):
            code=compile(data,info.filename,'exec',dont_inherit=True)
            out.writestr(info.filename+'c',_code_to_hash_pyc(code,importlib.util.source_hash(data),checked=False),compress_type=zipfile.ZIP_DEFLATED)
os.replace(archive.with_suffix('.tmp'),archive)
for path in files:
    if path.is_relative_to(root/'python3.12/site-packages') and path.suffix=='.py':
        py_compile.compile(str(path),dfile=str(path.relative_to(root)),doraise=True,invalidation_mode=py_compile.PycInvalidationMode.UNCHECKED_HASH)
