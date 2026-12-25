"""Apply the preview's exact integer crop in upright coordinates, then restore storage orientation."""
from engine import Image, BytesIO, check, encode
import formats
import zlib,math,exif_edit,ctypes as ffi
from pathlib import Path
_source_crop=ffi.CDLL(str(Path(__file__).with_name('score.dylib'))).sourceCrop
_source_crop.argtypes=[ffi.c_int]*8+[ffi.POINTER(ffi.c_int)]
_source_crop.restype=ffi.c_int

T=Image.Transpose
ORIENT={2:T.FLIP_LEFT_RIGHT,3:T.ROTATE_180,4:T.FLIP_TOP_BOTTOM,5:T.TRANSPOSE,
        6:T.ROTATE_270,7:T.TRANSVERSE,8:T.ROTATE_90}

def transformed(im,g,turns=0,angle=0):
    check(len(g)==8 and all(type(n)==int for n in g),'裁剪参数不完整')
    sw,sh,x,y,w,h,ow,oh=g
    check(type(turns)==int and 0<=turns<4 and -45<=angle<=45,'旋转角度无效')
    check(min(ow,oh)>0 and max(ow,oh)<=65535 and ow*oh<=65_000_000,'输出尺寸超限')
    orientation=im.getexif().get(274,1) or 1
    check(orientation in range(1,9),'无法读取照片方向')
    check((sw,sh)==(im.size[::-1] if orientation>=5 else im.size),'预览与解码的尺寸或方向不一致，已阻止错误裁剪')
    source=im
    if im.format=='PNG' and (im.mode=='P' or 'transparency' in im.info):
        source=im.convert('RGBA' if 'transparency' in im.info else 'RGB')
    if not angle:
        box=(ffi.c_int*4)()
        check(all(0<=i<=65_000_000 for i in (x,y,w,h)) and
              _source_crop(*source.size,orientation,turns,x,y,w,h,box),'裁剪区域无效')
        source=source.crop(tuple(box))
    if orientation!=1:source=source.transpose(ORIENT[orientation])
    if turns:source=source.transpose((None,T.ROTATE_270,T.ROTATE_180,T.ROTATE_90)[turns])
    W,H=source.size
    c=math.cos(math.radians(angle));s=math.sin(math.radians(angle))
    factor=min(W/(W*c+H*abs(s)),H/(H*c+W*abs(s)))
    safeW,safeH=int(W*factor+1e-7),int(H*factor+1e-7)
    check(not angle or (0<=x<x+w<=safeW and 0<=y<y+h<=safeH),'裁剪范围超出旋转后的可用区域')
    if angle:
        # Inverse of the preview rotation. Sample only the requested rectangle.
        u=x-safeW/2;v=y-safeH/2
        matrix=(c,s,W/2+c*u+s*v,-s,c,H/2-s*u+c*v)
        result=source.transform((w,h),Image.Transform.AFFINE,matrix,Image.Resampling.BICUBIC)
    else:result=source
    if result.size!=(ow,oh):result=result.resize((ow,oh),Image.Resampling.LANCZOS)
    if orientation!=1:result=result.transpose(ORIENT[{6:8,8:6}.get(orientation,orientation)])
    result.format=im.format
    result.info=im.info.copy()
    if result.info.get('exif'):
        result.info['exif']=exif_edit.update(result.info['exif'],result,ORIENT)
    if im.format=='HEIF' and result.info.get('thumbnails'):
        edge=max(result.size)
        check(edge>4,'输出过小，无法同步 HEIC 缩略图')
        result.info['thumbnails']=[min(n,max(4,edge//2)) if n>=edge else n for n in result.info['thumbnails']]
    if im.format=='PNG':result.info.pop('transparency',None)
    return result

def png_source(data,out):
    # Keep supported ancillary chunks verbatim; replace geometry and pixel structures.
    allowed=b'IHDR IDAT IEND PLTE tRNS iCCP eXIf tEXt iTXt zTXt pHYs cHRM gAMA sRGB tIME'.split()
    check(data[24]<=8 and out.mode in ('L','LA','RGBA','RGB'),'高位深或特殊 PNG 无法安全调整')
    keep=[]
    for tag,block in formats.blocks(data):
        check(tag in allowed and int.from_bytes(block[-4:],'big')==zlib.crc32(block[4:-4]),'PNG 含特殊数据或校验失败，无法安全调整')
        if tag==b'eXIf':
            check(out.info.get('exif'),'PNG 中的 EXIF 无法解析')
            payload=out.info['exif'].removeprefix(exif_edit.PREFIX)
            block=len(payload).to_bytes(4,'big')+tag+payload+zlib.crc32(tag+payload).to_bytes(4,'big')
        if tag not in (b'IHDR',b'PLTE',b'tRNS',b'IDAT',b'IEND'):keep.append(block)
    check(data.endswith(b'\0\0\0\0IEND\xaeB\x60\x82'),'PNG 附加数据异常')
    buf=BytesIO();out.save(buf,'PNG',compress_level=4)
    raw=buf.getvalue()
    return raw[:33]+b''.join(keep)+b''.join(v for k,v in formats.blocks(raw) if k in (b'IDAT',b'IEND'))

def apply(data,im,g,parts,cap,low,fast,fields,progress,turns=0,angle=0):
    fmt=im.format
    if fmt in ('WEBP','HEIF'):formats.inspect(data,im)
    if fmt=='JPEG':check(im.mode=='RGB','仅普通 RGB JPEG 可裁剪或缩放')
    progress('调整构图与尺寸',14)
    out=transformed(im,g,turns,angle)
    if fmt=='JPEG':
        parts=exif_edit.jpeg_parts(parts,out.info.get('exif'))
        fields['meta']=len(parts)
        check(len(parts)<cap,'更新后的元数据已超过文件上限')
    else:fields['meta']=sum(len(out.info.get(k) or b'') for k in formats.KEYS)
    fields.update(turns=turns,angle=angle)
    fields.update(geometry=g,width=g[6],height=g[7])
    # Always encode the transformed pixels, including images already under the byte limit.
    if fmt=='PNG':
        data=png_source(data,out)
        trial=data
        if len(trial)>cap:trial=formats.refilter(data,out)
    elif fmt=='WEBP':
        trial=formats.webp_lossless(out,cap if fast else 0)
    elif fmt=='HEIF':trial=formats.encode(out,100)
    else:trial=encode(out,None,parts,'Turbo444',100)
    if not low<=len(trial)<=cap:return data,out,None,None,parts
    if fmt in ('PNG','WEBP'):return data,out,trial,'edited',parts
    fields['method']='HEVC' if fmt=='HEIF' else 'Turbo444'
    if fmt=='HEIF':fields['backend']='ImageIO'
    return data,out,trial,'lossy',parts
