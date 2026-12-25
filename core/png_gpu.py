"""Optional Metal PNG filter. The CPU encoder remains available at all times."""
import ctypes as c
from pathlib import Path
import threading,zlib

_lock=threading.Lock()
_enabled=None
_native=None
_usage=threading.local()

def _filter(im):
    raw=im.tobytes()
    out=bytearray(len(raw)+im.height)
    if _native(raw,(c.c_ubyte*len(out)).from_buffer(out),*im.size,len(im.getbands())):
        return out

def available():
    global _native,_enabled
    with _lock:
        if _enabled is None:
            _enabled=False
            try:
                _native=c.CDLL(str(Path(__file__).with_name('metal.dylib'))).filterRows
                _native.argtypes=(c.c_char_p,c.c_void_p,c.c_uint,c.c_uint,c.c_uint)
                _native.restype=c.c_int
                # Check the pipeline once against the shipped PNG encoder.
                from PIL import Image
                from io import BytesIO
                import zlib
                sample=Image.frombytes('RGB',(263,11),bytes((i*13+i//17)%256 for i in range(263*11*3)))
                raw=_filter(sample)
                if raw is None:return False
                buf=BytesIO()
                sample.save(buf,'PNG',compress_level=3)
                data=buf.getvalue()
                _enabled=raw==zlib.decompress(data[41:41+int.from_bytes(data[33:37],'big')])
            except (OSError,AttributeError,ValueError,MemoryError,zlib.error):pass
        return _enabled

def disable():
    global _enabled
    _enabled=False

def filtered(im):
    if not (400000<=im.width*im.height<=16000000 and max(im.size)<=65535):return
    if not _pack or not available():return
    raw=_filter(im)
    if raw is not None:_usage.count=getattr(_usage,'count',0)+1
    return raw

def count():return getattr(_usage,'count',0)

from PIL import Image
try:
    _zlib=bytes(next((Path(Image.__file__).parent/'.dylibs').glob('libz.*zlib-ng.dylib')))
    _pack=c.CDLL(str(Path(__file__).with_name('metal.dylib'))).packRows
    _pack.argtypes=(c.c_char_p,c.c_void_p,c.c_uint,c.c_void_p,c.c_uint,c.c_int,c.c_int,c.c_int)
    _pack.restype=c.c_int
except (StopIteration,OSError,AttributeError):
    _pack=None

def deflate(raw,level,mem=9,strategy=1,maximum=None):
    if not _pack:return
    size=len(raw)
    room=size+size//80+128
    if maximum:room=min(room,maximum)
    src=raw if isinstance(raw,bytes) else (c.c_ubyte*size).from_buffer(raw)
    dst=(c.c_ubyte*room)()
    n=_pack(_zlib,src,size,dst,room,level,mem,strategy)
    if n>0:return bytes(memoryview(dst)[:n])
    if n<0 and maximum:return b''
