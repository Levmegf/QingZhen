# SPDX-License-Identifier: MIT
"""Apple ImageIO pixels and conservative HEIF item handling. No external HEVC runtime."""
import ctypes as c
from pathlib import Path
from PIL import Image

_api = c.CDLL(str(Path(__file__).with_name('heic.dylib')))
_api.qfDecode.argtypes = [c.c_char_p, c.c_size_t, c.POINTER(c.c_int)]
_api.qfDecode.restype = _api.qfEncode.restype = c.c_void_p
_api.qfEncode.argtypes = [c.c_char_p, c.c_int, c.c_int, c.c_char_p, c.c_size_t,
                          c.c_double, c.c_bool, c.POINTER(c.c_size_t)]
_api.qfFree.argtypes = [c.c_void_p]
_api.qfFree.restype = None


def require(ok, msg='HEIC 容器结构不受支持，已保留原件'):
    if not ok:
        raise ValueError(msg)


def u(data):
    return int.from_bytes(data, 'big')


def word(n):
    return n.to_bytes(2, 'big')


def long(n):
    return n.to_bytes(4, 'big')


def box(tag, data):
    return long(len(data)+8) + tag + data


def boxes(data, start=0):
    count = 0
    while start < len(data):
        count += 1
        n = u(data[start:start+4])
        tag = data[start+4:start+8]
        header = 16 if n == 1 else 8
        if n == 1:
            n = u(data[start+8:start+16])
        require(count <= 8192 and header <= n <= len(data)-start)
        yield tag, data[start+header:start+n]
        start += n


def table(data, start=0):
    result = {}
    for tag, payload in boxes(data, start):
        require(tag not in result)
        result[tag] = payload
    return result


def locations(data):
    """Read local, single-extent iloc items. Reject external references and overflow."""
    require(len(data) >= 8 and data[0] in (0, 1))
    off, size = divmod(data[4], 16)
    base, index = divmod(data[5], 16)
    require(max(off, size, base, index) <= 8 and 0 < u(data[6:8]) <= 8192)
    pos = 8
    def read(n):
        nonlocal pos
        pos += n
        require(pos <= len(data))
        return u(data[pos-n:pos])
    items = {}
    for _ in range(u(data[6:8])):
        key = read(2)
        method = read(2) if data[0] else 0
        require(key not in items and method in (0, 1) and not read(2))
        start = read(base)
        require(read(2) == 1)
        if data[0]:
            read(index)
        items[key] = method, start+read(off), read(size)
    require(pos == len(data))
    return items


def structure(data):
    top = table(data)
    require(b'meta' in top and b'mdat' in top and b'ftyp' in top)
    require(not set(top).difference((b'ftyp', b'meta', b'mdat', b'free', b'skip')),
            'HEIC 含签名、动态数据或附加内容')
    meta = table(top[b'meta'], 4)
    require({b'iinf', b'iloc', b'pitm', b'iprp'} <= meta.keys())
    require(not set(meta).difference((b'hdlr', b'dinf', b'pitm', b'iinf', b'iref',
                                       b'iprp', b'idat', b'iloc', b'free')))
    require(len(meta[b'pitm']) == 6 and meta[b'pitm'][0] == 0)
    primary = u(meta[b'pitm'][4:])
    inf = meta[b'iinf']
    require(len(inf) >= 6 and inf[0] == 0)
    entries = {}
    for tag, e in boxes(inf, 6):
        require(tag == b'infe' and len(e) >= 13 and e[0] == 2 and not u(e[6:8]))
        key = u(e[4:6])
        require(key not in entries)
        entries[key] = e
    loc = locations(meta[b'iloc'])
    require(entries.keys() == loc.keys() and primary in entries and len(entries) == u(inf[4:6]))
    refs = meta.get(b'iref', long(0))
    require(len(refs) >= 4 and refs[0] == 0)
    props = table(meta[b'iprp'])
    require(b'ipco' in props and b'ipma' in props)
    return top, meta, primary, entries, loc, refs, props


def info(data):
    top, meta, primary, entries, loc, refs, props = structure(data)
    result = {}
    allowed = {primary}
    linked = set()
    for tag, p in boxes(refs, 4):
        require(len(p) >= 6 and len(p) == 4+2*u(p[2:4]))
        src = u(p[:2])
        dst = [u(p[i:i+2]) for i in range(4, len(p), 2)]
        if tag == b'dimg':
            require(src == primary and all(i in entries and entries[i][8:12] == b'hvc1' for i in dst))
            allowed.update(dst)
        elif tag == b'cdsc':
            require(dst == [primary] and src in entries and src not in linked)
            linked.add(src)
        elif tag == b'thmb':
            require(dst == [primary] and src in entries and 'thumbnails' not in result)
            result['thumbnails'] = [1]  # presence only, regenerated from edited pixels
            allowed.add(src)
        else:
            require(False, 'HEIC 含深度图或辅助图层，已停止重编码')
    for key, e in entries.items():
        kind = e[8:12]
        if kind in (b'hvc1', b'grid'):
            require(key in allowed, 'HEIC 含额外画面，已停止重编码')
            continue
        method, offset, length = loc[key]
        require(key in linked and not method and 0 < length <= len(data)-offset)
        raw = data[offset:offset+length]
        if kind == b'Exif':
            require('exif' not in result and len(raw) >= 12 and u(raw[:4]) in (0, 6))
            skip = u(raw[:4])
            require(not skip or raw[4:10] == b'Exif\0\0')
            require(raw[4+skip:8+skip] in (b'II*\0', b'MM\0*'))
            result['exif'] = b'Exif\0\0'+raw[4+skip:]
            result['exif_offset'] = skip
        elif kind == b'mime':
            require('xmp' not in result and e[12:].split(b'\0')[1:2] == [b'application/rdf+xml'])
            result['xmp'] = raw
        else:
            require(False, 'HEIC 含无法保留的附加元数据')
    for tag, p in boxes(props[b'ipco']):
        if tag == b'colr':
            require(result.get('color_box', p) == p, 'HEIC 含多个色彩配置')
            result['color_box'] = p
            if p[:4] in (b'prof', b'rICC'):
                require(len(p) >= 132 and p[20:24] == b'RGB ')
                result.update(icc_profile=p[4:], icc_profile_type=p[:4].decode())
            else:
                require(p[:4] == b'nclx' and len(p) == 11)
                result['nclx_profile'] = dict(color_primaries=u(p[4:6]), transfer_characteristics=u(p[6:8]),
                                              matrix_coefficients=u(p[8:10]), full_range_flag=p[10] >> 7)
        elif tag == b'irot':
            require(p == b'\0', 'HEIC 含特殊方向标记')
        elif tag == b'pixi':
            require(p == b'\0\0\0\0\3\10\10\10', '高位深 HEIC 或特殊通道')
        elif tag == b'hvcC':
            require(len(p) > 18 and not (p[17] & 7 or p[18] & 7), '高位深 HEIC')
        elif tag == b'pasp':
            require(len(p) == 8 and p[:4] == p[4:], 'HEIC 含非正方形像素')
        elif tag not in (b'ispe', b'clap', b'clli'):
            require(False, 'HEIC 含特殊方向或辅助图层')
    return result


def restore(encoded, original):
    # Rebuild only the fresh ImageIO container. Never copy input offsets or old coded tiles.
    top, meta, primary, entries, loc, refs, props = structure(encoded)
    require(all(e[8:12] in (b'hvc1', b'grid') for e in entries.values()))
    color = original.get('color_box')
    if color:
        properties = list(boxes(props[b'ipco']))
        require(any(k == b'colr' for k, _ in properties))
        props[b'ipco'] = b''.join(box(k, color if k == b'colr' else p) for k,p in properties)
        meta[b'iprp'] = b''.join(box(k,p) for k,p in props.items())
    extra = bytearray()
    for key, kind in [('exif', b'Exif'), ('xmp', b'mime')]:
        if key not in original:
            continue
        ident = max(entries)+1
        raw = original[key]
        if kind == b'Exif':
            skip = original.get('exif_offset', 6)
            raw = long(skip) + (raw if skip else raw[6:])
        entries[ident] = b'\2\0\0\1'+word(ident)+word(0)+kind+b'\0'
        if kind == b'mime':
            entries[ident] += b'application/rdf+xml\0'
        refs += box(b'cdsc', word(ident)+word(1)+word(primary))
        loc[ident] = (0, len(encoded)+len(extra), len(raw))
        extra.extend(raw)
    meta[b'iinf'] = long(0)+word(len(entries))+b''.join(box(b'infe',e) for e in entries.values())
    meta[b'iref'] = refs
    def header(shift):
        items = b''.join(word(i)+word(m)+word(0)+word(1)+long(o if m else o+shift)+long(n)
                         for i,(m,o,n) in loc.items())
        meta[b'iloc'] = b'\1\0\0\0\x44\0'+word(len(loc))+items
        return box(b'ftyp',top[b'ftyp'])+box(b'meta',long(0)+b''.join(box(k,v) for k,v in meta.items()))
    mdat = top[b'mdat']
    require(encoded.endswith(mdat))
    shift = len(header(0))+8-(len(encoded)-len(mdat))
    return header(shift)+box(b'mdat',mdat+extra)


def decode(fp, filename):
    data = fp.read()
    args = (c.c_int*5)()
    ptr = _api.qfDecode(data, len(data), args)
    require(ptr, 'ImageIO 无法安全解码，可能为多帧、超大或损坏的 HEIC')
    w,h,orientation,bits,alpha = args
    try:
        im = Image.frombytes('RGB',(w,h),c.string_at(ptr,w*h*4),'raw','RGBX')
    finally:
        _api.qfFree(ptr)
    im.format = 'HEIF'
    im._heic_source = data
    im.info.update(bit_depth=bits, original_orientation=orientation or 1, alpha=alpha)
    # Unsupported containers may still be copied byte for byte.
    try:
        im.info.update(info(data))
    except ValueError as exc:
        im.info['blocked'] = str(exc)
    return im


def encode(im, q, rgb=None):
    icc = im.info.get('icc_profile', b'')
    n = c.c_size_t()
    ptr = _api.qfEncode(rgb or im.tobytes(), im.width, im.height, icc, len(icc),
                        q/100, bool(im.info.get('thumbnails')), c.byref(n))
    require(ptr, '系统 HEIC 编码器不可用或尺寸不受支持，请保留原件')
    try:
        return restore(c.string_at(ptr,n.value), im.info)
    finally:
        _api.qfFree(ptr)


Image.register_open('HEIF', decode, lambda p: p[4:8] == b'ftyp' and p[8:12] in (b'heic', b'mif1', b'heix'))

_api.vtImage.argtypes = [c.c_char_p, c.c_size_t]*2 + [c.c_int, c.c_int]
_api.vtImage.restype = _api.vtEncode.restype = c.c_void_p
_api.vtEncode.argtypes = [c.c_void_p, c.c_double, c.POINTER(c.c_size_t), c.POINTER(c.c_size_t)]
_api.vtClose.argtypes = [c.c_void_p]
_api.vtClose.restype = None


class Picture:
    """Keep an unedited single-item image in YUV. Never retain source data across edits."""
    def __init__(self, data, size):
        top, meta, key, items, loc, refs, props = structure(data)
        require(items[key][8:12] == b'hvc1' and len(top) == 3 and data.endswith(top[b'mdat']))
        require(all(e[8:12] in (b'Exif', b'mime') for i,e in items.items() if i != key))
        ipco = table(props[b'ipco'])
        require(b'hvcC' in ipco and b'ispe' in ipco and len(ipco[b'ispe']) == 12)
        w,h = u(ipco[b'ispe'][4:8]),u(ipco[b'ispe'][8:])
        require(w*h <= 20_000_000 and max(w,h) <= 8192 and
                w in (size[0],size[0]+1) and h in (size[1],size[1]+1))
        hvcc = ipco[b'hvcC']
        method, offset, length = loc[key]
        require(not method and offset == len(data)-len(top[b'mdat']) and 0 < length <= len(data)-offset)
        # Repackage only fresh compressed pixels and explicitly supported metadata.
        # Samples with padding, interleaved metadata, or a nonlocal extent use ImageIO.
        end = offset+length
        for i,(m,start,n) in sorted(loc.items(),key=lambda x:x[1][1]):
            if i != key:
                require(not m and start == end)
                end += n
        require(end == len(data))
        self.tail = data[offset+length:]
        self.ftyp = top[b'ftyp']
        self.key, self.meta, self.props, self.ipco, self.loc = key,meta,props,ipco,loc
        self.px = _api.vtImage(hvcc,len(hvcc),data[offset:offset+length],length,w,h)
        require(self.px, 'VideoToolbox 无法读取此 HEIC')

    def close(self):
        if self.px:
            _api.vtClose(self.px)
            self.px = None

    def encode(self, q):
        h,n = c.c_size_t(),c.c_size_t()
        ptr = _api.vtEncode(self.px,q/100,c.byref(h),c.byref(n))
        require(ptr, 'VideoToolbox 无法编码此 HEIC')
        try:
            raw = c.string_at(ptr,h.value+n.value)
        finally:
            _api.qfFree(ptr)
        self.ipco[b'hvcC'] = raw[:h.value]
        self.props[b'ipco'] = b''.join(box(k,v) for k,v in self.ipco.items())
        self.meta[b'iprp'] = b''.join(box(k,v) for k,v in self.props.items())
        def header(offset):
            entries = bytearray()
            old, length = self.loc[self.key][1:]
            for i,(_,start,sz) in self.loc.items():
                pos = offset if i == self.key else offset+n.value+start-old-length
                entries.extend(word(i)+word(0)+word(0)+word(1)+long(pos)+long(n.value if i==self.key else sz))
            self.meta[b'iloc'] = b'\1\0\0\0\x44\0'+word(len(self.loc))+entries
            return box(b'ftyp',self.ftyp)+box(b'meta',long(0)+b''.join(box(k,v) for k,v in self.meta.items()))
        return header(len(header(0))+8)+box(b'mdat',raw[h.value:]+self.tail)
