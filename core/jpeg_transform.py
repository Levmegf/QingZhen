# SPDX-License-Identifier: MIT
"""Lossless coefficient transforms via the public libjpeg-turbo 3 C API."""
import ctypes as c
import os
from pathlib import Path


class _Transform(c.Structure):
    # tjtransform ABI. No cropping, geometric operation or callbacks.
    _fields_ = [('region', c.c_int * 4), ('op', c.c_int), ('options', c.c_int),
                ('data', c.c_void_p), ('filter', c.c_void_p)]


def _load():
    bundled = Path(__file__).resolve().with_name('libturbojpeg.dylib')
    library = bundled if bundled.is_file() else Path(
        os.environ.get('QF_TURBOJPEG', '/opt/libjpeg-turbo/lib/libturbojpeg.dylib'))
    if not library.is_absolute() or not library.is_file():
        raise RuntimeError('Set QF_TURBOJPEG to the absolute path of libturbojpeg 3.x')
    api = c.CDLL(str(library))
    def bind(name, result, *args):
        fn = getattr(api, name)
        fn.argtypes = args
        fn.restype = result
    ptr, size = c.c_void_p, c.c_size_t
    bind('tj3Init', ptr, c.c_int)
    bind('tj3Transform', c.c_int, ptr, c.c_char_p, size, c.c_int,
         c.POINTER(ptr), c.POINTER(size), c.POINTER(_Transform))
    bind('tj3Free', None, ptr)
    bind('tj3Destroy', None, ptr)
    return api


_api = _load()
_TRANSFORM, _PROGRESSIVE, _COPYNONE, _OPTIMIZE = 2, 1 << 5, 1 << 6, 1 << 8


def transform(data, progressive):
    """Never share handles across concurrent calls. The caller restores APPn/COM."""
    handle = _api.tj3Init(_TRANSFORM)
    if not handle:
        raise RuntimeError('TurboJPEG initialization failed')
    dst, length = c.c_void_p(), c.c_size_t()
    try:
        spec = _Transform(options=_COPYNONE | _OPTIMIZE | (_PROGRESSIVE if progressive else 0))
        status = _api.tj3Transform(handle, data, len(data), 1,
                                   c.byref(dst), c.byref(length), c.byref(spec))
        if status or not dst.value or not length.value:
            raise ValueError('JPEG 无损变换失败，请检查原图')
        return c.string_at(dst, length.value)
    finally:
        if dst.value:
            _api.tj3Free(dst)
        _api.tj3Destroy(handle)
