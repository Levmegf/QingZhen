"""Update TIFF geometry in place. Never rebase opaque camera data such as MakerNotes."""
from engine import check, Image, BytesIO

PREFIX=b'Exif\0\0'
BAD='EXIF 结构异常，无法安全更新尺寸或缩略图'
IFD_EXIF,IFD_GPS,IFD_INTEROP=0x8769,0x8825,0xa005
TYPES=(0,1,1,2,4,8,1,1,2,4,8,4,8,4)

def update(raw,image,orient):
    if not raw:return raw
    prefix=PREFIX if raw.startswith(PREFIX) else b''
    data=bytearray(raw[len(prefix):])
    end=len(data)
    order={b'II':'little',b'MM':'big'}.get(bytes(data[:2]))
    check(order and end>=8,BAD)
    def read(pos,n=4):
        check(0<=pos<=end-n,BAD)
        return int.from_bytes(data[pos:pos+n],order)
    def pack(x,n=4):
        check(0<=x<(1<<(8*n)),BAD)
        return x.to_bytes(n,order)
    def write(pos,x,n=4):
        data[pos:pos+n]=pack(x,n)
    def append(block):
        if len(data)%2:data.append(0)
        p=len(data)
        data.extend(block)
        return p
    check(read(2,2)==42,BAD)
    protected=[(0,8)]
    def directory(p):
        if not p:return {},0
        count=read(p,2)
        finish=p+2+12*count
        check(p>=8 and finish<=end-4,BAD)
        protected.append((p,finish+4))
        entries={}
        for pos in range(p+2,finish,12):
            tag=read(pos,2)
            typ=read(pos+2,2)
            check(0<typ<len(TYPES) and tag not in entries,BAD)
            length=TYPES[typ]*read(pos+4)
            if length>4:
                start=read(pos+8)
                check(8<=start<=end-length,BAD)
                protected.append((start,start+length))
            entries[tag]=pos
        return entries,read(finish)
    def number(entries,key,value=None,default=0):
        if key not in entries:return default
        p=entries[key]
        typ=read(p+2,2)
        check(typ in (3,4,13) and read(p+4)==1,BAD)
        n=2 if typ==3 else 4
        if value is not None:write(p+8,value,n)
        return read(p+8,n)
    def extended(entries,tail,extras):
        # Copy only entry descriptors, keeping every pointed-to payload at its original offset.
        blocks={tag:data[p:p+12] for tag,p in entries.items()}
        for tag,n in extras.items():blocks[tag]=pack(tag,2)+pack(4,2)+pack(1)+pack(n)
        return append(pack(len(blocks),2)+b''.join(blocks[t] for t in sorted(blocks))+pack(tail))

    root,thumbPos=directory(read(4))
    check(read(4)>=8,BAD)
    exif,exifTail=directory(number(root,IFD_EXIF))
    thumb,thumbTail=directory(thumbPos)
    directory(number(root,IFD_GPS))
    directory(number(exif,IFD_INTEROP))
    check(not thumbTail and not exifTail,'多重 EXIF 预览无法安全同步')
    ranges=sorted(protected)
    for (a,b),(c,d) in zip(ranges,ranges[1:]):
        check(b<=c or (a,b)==(c,d),BAD)

    if thumb:
        check(273 not in thumb and 279 not in thumb and number(thumb,259,default=6)==6,
              '此 EXIF 缩略图未采用 JPEG 编码，无法安全替换')
        if 513 in thumb or 514 in thumb:
            pos=number(thumb,513)
            length=number(thumb,514)
            check(8<=pos<=end-length and length>=4 and data[pos:pos+2]==b'\xff\xd8',BAD)
            check(all(pos+length<=a or pos>=b for a,b in protected),BAD)
            with Image.open(BytesIO(data[pos:pos+length])) as old:
                edge=min(320,max(old.size))
            small=image.copy()
            small.thumbnail((edge,edge),Image.Resampling.LANCZOS)
            main_o=number(root,274,default=1)
            thumb_o=number(thumb,274,default=1)
            check(main_o in range(1,9) and thumb_o in range(1,9),BAD)
            if main_o!=thumb_o:
                if main_o!=1:small=small.transpose(orient[main_o])
                if thumb_o!=1:small=small.transpose(orient[{6:8,8:6}.get(thumb_o,thumb_o)])
            small=small.convert('RGB')
            for quality in (90,83,75,65):
                buf=BytesIO()
                small.save(buf,'JPEG',quality=quality,optimize=True)
                payload=buf.getvalue()
                if len(payload)<=length:break
            data[pos:pos+length]=bytes(length)
            if len(payload)<=length:data[pos:pos+len(payload)]=payload
            else:
                pos=append(payload)
                number(thumb,513,pos)
            number(thumb,514,len(payload))
            number(thumb,256,small.width)
            number(thumb,257,small.height)
            with Image.open(BytesIO(data[pos:pos+len(payload)])) as verify:
                verify.load()
                check(verify.size==small.size,BAD)
    for tag,dim in ((256,image.width),(257,image.height)):
        number(root,tag,dim)
    missing={}
    for tag,dim in ((40962,image.width),(40963,image.height)):
        if tag in exif:number(exif,tag,dim)
        else:missing[tag]=dim
    if missing:
        offset=extended(exif,exifTail,missing)
        if IFD_EXIF in root:number(root,IFD_EXIF,offset)
        else:write(4,extended(root,thumbPos,{IFD_EXIF:offset}))
    return prefix+bytes(data)

def jpeg_parts(parts,raw):
    if not raw:return parts
    check(len(raw)<=65533,'更新后的 EXIF 超出 JPEG 段大小限制')
    result=[]
    hits=0
    i=0
    while i<len(parts):
        n=int.from_bytes(parts[i+2:i+4],'big')
        check(n>=2 and i+n+2<=len(parts),BAD)
        part=parts[i:i+n+2]
        if part.startswith(b'\xff\xe1') and part[4:].startswith(PREFIX):
            hits+=1
            part=part[:2]+(len(raw)+2).to_bytes(2,'big')+raw
        result.append(part)
        i+=n+2
    check(hits==1,'EXIF 数据段缺失或重复，无法安全更新')
    return b''.join(result)
