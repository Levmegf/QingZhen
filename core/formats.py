"""Format-specific searches, keeping the original container type."""
from engine import Image, BytesIO, check, patches, perceptual, rank
import math,struct,zlib,png_gpu
import native_heic
TYPES={'.png':'PNG','.jpg':'JPEG','.jpeg':'JPEG','.heic':'HEIF','.heif':'HEIF','.webp':'WEBP'}
KEYS=('exif','icc_profile','xmp')

def same_info(a,b,keys):
    for k in keys:
        check(a.get(k)==b.get(k),f'{k} 信息发生变化，已拦截')

def inspect(data,im):
    if im.format=='WEBP':
        i=12
        while i+8<=len(data):
            check(data[i:i+4] in (b'VP8 ',b'VP8L',b'VP8X',b'ALPH',b'ICCP',b'EXIF',b'XMP '),'WebP 含特殊数据块，无法安全重编码')
            n=int.from_bytes(data[i+4:i+8],'little')
            i+=8+n+(n%2)
        check(i==len(data),'WebP 附加数据异常')
    if im.format=='HEIF':
        info=im.info
        check(info.get('bit_depth')==8 and not any(info.get(k) for k in ('aux','depth_images','metadata')) and
              (info.get('nclx_profile') or {}).get('transfer_characteristics') not in (16,18),
              '高位深、HDR、景深或附加图层无法完整保留，已停止重编码')
        check(not any(tag in data for tag in (b'jumb',b'c2pa',b'GainMap',b'hdrgm:',b'auxC',b'moov')),'HEIC 包含增益图、签名或附加内容，已跳过')
        check(not info.get('blocked'),info.get('blocked'))
        check(not info.get('alpha'),'HEIC 含透明度，已停止重编码')
        nclx=info.get('nclx_profile')
        if nclx:
            check(nclx['color_primaries'] in (1,2) and nclx['matrix_coefficients']==6 and
                  nclx['transfer_characteristics'] in (1,2,13) and nclx['full_range_flag'],
                  'HEIC 色彩空间无法安全保留')
        check(info.get('original_orientation') in (None,1),'HEIC 含旋转标记，已停止重编码以保护方向信息')
        check(im.getexif().get(274,1)==1,'HEIC 含特殊 EXIF 方向')

def verify(im,out):
    check(im.format==out.format and im.size==out.size,'格式或分辨率发生变化')
    same_info(im.info,out.info,KEYS)
    if im.format=='HEIF':
        check(not out.info.get('blocked'),out.info.get('blocked'))
        check(out.info.get('original_orientation',1)==1 and not out.info.get('alpha'),'HEIC 方向或透明度异常')
        same_info(im.info,out.info,('bit_depth','metadata','icc_profile_type','pixel_aspect_ratio','thumbnails'))
        if im.info.get('nclx_profile'):same_info(im.info,out.info,('nclx_profile',))
    if 'A' in im.getbands() or 'A' in out.getbands() or 'transparency' in im.info:
        check(im.convert('RGBA').getchannel('A').tobytes()==out.convert('RGBA').getchannel('A').tobytes(),'透明度发生变化，已拦截')

def rgb(im):
    if 'A' in im.getbands() or 'transparency' in im.info:
        a=im.convert('RGBA')
        result=Image.new('RGB',im.size,(128,)*3)
        result.paste(a,mask=a.getchannel('A'))
        return result
    return im.convert('RGB')

def measure(im,data,name,refs):
    out=Image.open(BytesIO(data));out.load()
    verify(im,out)
    return dict(engine=name,**perceptual(refs,rgb(out))),data

def encode(im,q,method=4):
    options={k:im.info[k] for k in KEYS if im.info.get(k)}
    buf=BytesIO()
    if im.format=='HEIF':
        return native_heic.encode(im,q)
    else:
        im.save(buf,'WEBP',quality=q if q is not None else 90,lossless=q is None,method=method,exact=True,**options)
    return buf.getvalue()

def webp_lossless(im,cap):
    if cap:
        quick=encode(im,None,method=0)
        if len(quick)<=cap:return quick
        # Photo-like WebPs far outside the budget rarely benefit from more LZ work.
        if len(quick)>cap*2 and im.getcolors(256) is None:
            from engine import texture
            if texture(im)[0]<0.55:return quick
    return encode(im,None)

def predict(im,cap,points,a,b):
    # Estimate quality from net bits per pixel, then use observed log-size slope.
    overhead=sum(len(im.info.get(k) or b'') for k in KEYS)
    target=max(1,cap-overhead)
    heif=im.format=='HEIF'
    if not points:
        bpp=8*target/(im.width*im.height)
        guess=75+16*math.log(bpp) if heif else 79+15*math.log(bpp)
    else:
        q,n=points[-1]
        error=math.log(target/max(1,n-overhead))
        slope=(0.08 if q>=80 else 0.024) if heif else (0.070 if q>=78 else 0.024)
        if len(points)>1:
            q0,n0=points[-2]
            observed=math.log(max(1,n-overhead)/max(1,n0-overhead))/(q-q0)
            if 0.008<observed<0.18:slope=observed
        guess=q+error/slope
    return min(b,max(a,round(guess)))

def search_codec(im,cap,low,progress,fast=False,initial=None):
    check(im.mode in ('RGB','RGBA'),'特殊色彩模式仅支持原样保留')
    if im.format=='HEIF' and hasattr(im,'_heic_source'):
        picture=None
        try:
            picture=native_heic.Picture(im._heic_source,im.size)
            match=_search_codec(im,cap,low,progress,fast,initial,picture)
            if match:
                result=Image.open(BytesIO(match[1]))
                verify(im,result)
                return match
        except (ValueError,OSError):
            pass
        finally:
            if picture:picture.close()
    return _search_codec(im,cap,low,progress,fast,initial,None)

def _search_codec(im,cap,low,progress,fast,initial,picture):
    a,b,best=0,100,None
    step=0;points=[]
    raw=im.tobytes() if im.format=='HEIF' and not picture else None
    while a<=b:
        q=predict(im,cap,points,a,b) if fast and step<4 else (a+b)//2
        if initial is not None and not step:q=initial
        progress('寻找最佳画质',min(92,22+step*10))
        step+=1
        if picture:data=picture.encode(q)
        elif raw:data=native_heic.encode(im,q,raw)
        else:data=encode(im,q)
        points.append((q,len(data)))
        if len(data)<=cap:
            if len(data)>=low:best=data;quality=q
            a=q+1
        else:b=q-1
    if best:
        metrics=dict(engine='HEVC' if im.format=='HEIF' else 'WebP',q=quality)
        if im.format=='HEIF':metrics['backend']='VideoToolbox' if picture else 'ImageIO'
        return metrics,best

def blocks(data):
    i=8
    while i+12<=len(data):
        n=int.from_bytes(data[i:i+4],'big')+12
        yield data[i+4:i+8],data[i:i+n]
        i+=n

def repack(original,img,indexed=False,level=9,fast_cap=0,cutoff=130):
    # Filtering is independent of the DEFLATE level. Reuse the same scanlines
    # when the first size estimate is close to the target.
    if (not indexed and standard(original,img) and original[16:24]==struct.pack('>II',*img.size)
            and original[25]=={'L':0,'LA':4,'RGB':2,'RGBA':6}[img.mode]):
        raw=png_gpu.filtered(img)
        if raw is not None:
            overhead=len(original)-sum(len(v) for k,v in blocks(original) if k==b'IDAT')+12
            bound=max(1,fast_cap*cutoff//100-overhead) if fast_cap else None
            compressed=png_gpu.deflate(raw,level,maximum=bound)
            if compressed==b'':return None
            if fast_cap and compressed and len(compressed)+overhead>fast_cap:
                compressed=png_gpu.deflate(raw,9,maximum=max(1,fast_cap-overhead))
                if compressed==b'':return None
            if compressed:
                block=b'IDAT'+compressed
                payload=struct.pack('>I',len(compressed))+block+struct.pack('>I',zlib.crc32(block))
                return replace_pixels(original,original[8:33],payload)
    buf=BytesIO()
    img.save(buf,'PNG',compress_level=level)
    header=buf.getvalue()[8:33]
    if not indexed and original[8:33]!=header:return None
    keys=(b'PLTE',b'tRNS',b'IDAT') if indexed else (b'IDAT',)
    payload=b''.join(v for k,v in blocks(buf.getvalue()) if k in keys)
    result=replace_pixels(original,header,payload)
    if fast_cap and fast_cap<len(result)<=fast_cap*cutoff//100:
        return repack(original,img,indexed,9)
    return result

def replace_pixels(original,header,payload):
    result=[original[:8]]
    for k,v in blocks(original):
        if k==b'IDAT':
            if payload:result.append(payload);payload=None
        elif k==b'IHDR':result.append(header)
        else:result.append(v)
    return b''.join(result)

def standard(data,im):
    return data[24]==8 and data[28]==0 and im.mode in ('L','LA','RGB','RGBA')

def simple(data,im):
    allowed=b'IHDR IDAT IEND iCCP eXIf tEXt iTXt zTXt pHYs cHRM gAMA sRGB tIME'.split()
    return standard(data,im) and all(k in allowed for k,_ in blocks(data))

def exact_palette(data,im):
    # Map complete RGB(A) tuples to indices, including the colors of transparent pixels.
    if im.mode not in ('RGB','RGBA') or not simple(data,im):return None
    colors=im.getcolors(256)
    if not colors:return None
    import ctypes as c
    from pathlib import Path
    colors=sorted(v for _,v in colors)
    palette=b''.join(map(bytes,colors))
    convert=c.CDLL(str(Path(__file__).with_name('score.dylib'))).paletteIndices
    convert.argtypes=(c.c_char_p,c.c_uint,c.c_int,c.c_char_p,c.c_uint,c.c_void_p)
    idx=Image.new('P',im.size)
    for y in range(0,im.height,128):
        tile=im.crop((0,y,im.width,min(y+128,im.height)))
        n=tile.width*tile.height
        buf=(c.c_ubyte*n)()
        if not convert(tile.tobytes(),n,len(im.getbands()),palette,len(colors),buf):return
        idx.paste(Image.frombytes('P',tile.size,bytes(buf)),(0,y))
    idx.putpalette(bytes(v for color in colors for v in color[:3]))
    if im.mode=='RGBA':idx.info['transparency']=bytes(color[3] for color in colors)
    result=repack(data,idx,True)
    if len(result)<len(data) and Image.open(BytesIO(result)).convert(im.mode).tobytes()==im.tobytes():
        return result

def refilter(data,im,level=9):
    if standard(data,im):
        result=repack(data,im,level=level)
        if result and len(result)<len(data) and Image.open(BytesIO(result)).tobytes()==im.tobytes():data=result
        return exact_palette(data,im) or data
    return data

def search_png(data,im,cap,low,progress,fast=False,recipe=None,locked=False):
    check(simple(data,im),
          '该 PNG 含特殊数据、调色板或高位深，仅做无损优化。请放宽上限。')
    refs=None if locked else list(patches(rgb(im)))
    results=[]
    def keep(result,name,n):
        if locked:
            results[:]=[(dict(engine=name,q=n),result)]
            return
        try:
            metrics,encoded=measure(im,result,name,refs)
            metrics['q']=n
            results.append((metrics,encoded))
        except ValueError:pass
    # Keep every alpha sample and quantize only the color channels.
    def find_best(start,end,fn,name,offset):
        # Probe the full image, including original metadata. File size need not be monotonic.
        if recipe and recipe['engine']!=name:return
        min_n,max_n=start,end
        step=0
        while start<=end:
            progress('调整颜色数量' if locked else '比较 '+name,offset+step*4)
            n=(start+end)//2
            if fast and not step:
                bpp=8*cap/(im.width*im.height)
                estimate=round(2**min(8,bpp/3+1.6)) if offset==22 else round(2**min(8,bpp+1.6))
                n=max(start,min(end,estimate))
            if recipe and not step:n=recipe['q']
            if recipe and step==1:n=start if results else end
            if locked and step>=2:
                # Probe around the shared level count, then bisect a bounded interval.
                jump=1<<(step-1)
                if start==recipe['q']+jump//2+1 and end==max_n:
                    n=min(end,recipe['q']+jump)
                elif end==recipe['q']-jump//2-1 and start==min_n:
                    n=max(start,recipe['q']-jump)
            result=fn(n)
            step+=1
            if not result or len(result)>cap:
                end=n-1
                continue
            if len(result)>=low:
                keep(result,name,n)
            start=n+1
    def truecolor(levels):
        lut=[round(round(v*(levels-1)/255)*255/(levels-1)) for v in range(256)]
        reduced=im.point(sum([list(range(256)) if k=='A' else lut for k in im.getbands()],[]))
        if fast:
            return repack(data,reduced,level=3,fast_cap=cap)
        return repack(data,reduced)
    def palettes():
        if im.mode not in ('RGB','RGBA') or recipe and recipe['engine']=='PNG · 色阶':return
        alpha=im.getchannel('A').getextrema() if im.mode=='RGBA' else (255,255)
        flat=alpha[0]==alpha[1]
        base=im.convert('RGB') if flat else im
        if flat:
            sample=base.copy()
            sample.thumbnail((768,768),Image.Resampling.BOX)
        def indexed_file(idx):
            if fast:
                return repack(data,idx,True,level=3,fast_cap=cap,cutoff=135)
            return repack(data,idx,True)
        def indexed(n):
            if flat:
                pal=sample.quantize(colors=n,method=Image.Quantize.MEDIANCUT,dither=Image.Dither.NONE)
                idx=base.quantize(palette=pal,dither=Image.Dither.NONE)
                if im.mode=='RGBA':idx.info['transparency']=bytes([alpha[0]])*n
            else:
                idx=base.quantize(colors=n,method=Image.Quantize.FASTOCTREE,dither=Image.Dither.NONE)
            return indexed_file(idx)
        find_best(2,256,indexed,'PNG · 调色板',58)
        if flat and cap<im.width*im.height and (not recipe or recipe['engine']=='PNG · 八叉树'):
            # Compare an octree palette with median cut on very tight budgets.
            for n in (32,16,8,4,2):
                idx=base.quantize(colors=n,method=Image.Quantize.FASTOCTREE,dither=Image.Dither.NONE)
                if im.mode=='RGBA':idx.info['transparency']=bytes([alpha[0]])*n
                result=indexed_file(idx)
                if low<=len(result)<=cap:
                    keep(result,'PNG · 八叉树',n)
                    break
    if fast and not recipe and im.width*im.height<=6_000_000:
        from concurrent.futures import ThreadPoolExecutor
        with ThreadPoolExecutor(1) as pool:
            task=pool.submit(palettes)
            find_best(2,255,truecolor,'PNG · 色阶',22)
            task.result()
    else:
        find_best(2,255,truecolor,'PNG · 色阶',22)
        palettes()
    if fast and not results and not recipe:return search_png(data,im,cap,low,progress,False)
    if locked:return results[0] if results else None
    return max(results,key=lambda v:rank(v[0]),default=None)
