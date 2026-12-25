"""Experimental JPEG encoder selection. Input and output stay in memory."""
from io import BytesIO
from PIL import Image
import pyjpegli
import turbojpeg
import math,ctypes,re
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor

try:
    _score=ctypes.CDLL(str(Path(__file__).with_name('score.dylib'))).scoreRGB
    _score.argtypes=(ctypes.c_char_p,ctypes.c_char_p,ctypes.c_int)
    _score.restype=ctypes.c_double
except OSError:
    _score=None

def check(condition, message):
    if not condition:
        raise ValueError(message)

_marker=re.compile(b'\xff[^\x00\xd0-\xd7]')

def metadata(data):
    """Collect APPn/COM exactly, reject multi-picture files and trailing payloads."""
    check(data[:2] == b'\xff\xd8', '需要 JPEG 格式')
    p, parts, scans = 2, [], 0
    while p < len(data):
        check(data[p] == 255, 'JPEG 标记异常')
        while data[p] == 255:
            p += 1
        tag = data[p]
        p += 1
        if tag == 217:
            check(p == len(data) and scans, '存在附加数据或不完整')
            return b''.join(parts)
        n = int.from_bytes(data[p:p+2], 'big')
        check(n >= 2 and p+n <= len(data), 'JPEG 段截断')
        if 224 <= tag <= 239 or tag == 254:
            part = data[p+2:p+n]
            check(not scans and tag in (224,225,226,237,238,254), '特殊标记，需人工检查')
            if tag==224: check(part.startswith(b'JFIF\0'), '不支持的 APP0')
            if tag==225: check(part.startswith((b'Exif\0\0',b'http://ns.adobe.com/x')), '不支持的 APP1')
            if tag==226: check(part.startswith(b'ICC_PROFILE\0'), '复合图片或特殊元数据，无法安全重编码')
            if tag==238: check(part.startswith(b'Adobe') and part[-1]==1, '特殊色彩空间')
            check(not any(x in part for x in (b'MotionPhoto', b'MicroVideo', b'hdrgm:', b'GainMap')), '含 HDR 增益图或动态数据，已跳过以保护原始内容')
            parts.append(bytes([255,tag])+data[p:p+n])
        p += n
        if tag==218:
            scans += 1
            marker=_marker.search(data,p)
            check(marker is not None,'JPEG 图像截断')
            p=marker.start()
    raise ValueError('缺少 JPEG 结束标记')

def read(data):
    img=Image.open(BytesIO(data))
    check(img.format=='JPEG' and img.mode=='RGB' and img.width*img.height<=65000000, '仅支持 6500 万像素以内的普通 RGB JPEG')
    img.load()
    return img

def reattach(data, parts):
    # Both encoders used here emit either a single leading JFIF marker or none.
    start=2
    if data[2:4]==b'\xff\xe0':
        start=4+int.from_bytes(data[4:6],'big')
    return data[:2]+parts+data[start:]

def lossless(data,src,parts,cap=0):
    results=[data]
    for progressive in (False,True):
        b=turbojpeg.transform(data, optimize=True, progressive=progressive, copynone=True)
        b=reattach(b,parts)
        if len(b)<len(results[-1]) and (not cap or len(b)<=cap) and metadata(b)==parts:
            out=read(b)
            if out.size==src.size and out.tobytes()==src.tobytes():
                results.append(b)
    return min(results,key=len)

def encode(src,raw,parts,method,q):
    if method=='JPEGli':
        b=pyjpegli.encode(raw,*src.size,q)
    else:
        out=BytesIO()
        src.save(out,'JPEG',quality=q,subsampling=0 if method=='Turbo444' else 2,
                 progressive=False,optimize=True)
        b=out.getvalue()
    return reattach(b,parts)

BASE=('Turbo420','Turbo444','JPEGli','Soft444','Flat444')
METHODS=BASE+('Fine420','Fine444','Refine')

def quantizer(left,right,cap,measure,initial=None):
    """Fit the local power curve of size against table scale, keep a strict bracket."""
    points=[]
    guess=initial or min(right,max(left,100 if right==1500 else 1000))
    while left<=right:
        k=min(right,max(left,guess))
        size=measure(k)
        if size<=cap:right=k-1
        else:left=k+1
        if left>right:break
        points.append((k,size))
        guess=(left+right)//2
        if len(points)>6 or right-left<3:continue
        slope=-.85
        if len(points)>1:
            t,n=points[-2]
            value=math.log(size/n)/math.log(k/t)
            if not -5<value<-.15:continue
            slope=value
        guess=round(k*math.exp(max(-3,min(3,math.log(cap/size)/slope))))

def custom_search(src,parts,method,cap,minimum,initial=None):
    # Use a flatter frequency curve for sharp lines. Chroma steps double luma.
    buf=BytesIO()
    Image.new('RGB',(16,16)).save(buf,'JPEG',quality=50)
    base=Image.open(buf).quantization
    power=0.5 if method=='Soft444' else 0
    best=None
    def probe(k):
        nonlocal best
        tables=[[max(1,min(255,round(k/100*(v/30)**power*30*factor))) for v in base[idx]]
                for idx,factor in enumerate((1,2))]
        out=BytesIO()
        src.save(out,'JPEG',qtables=tables,subsampling=0,optimize=True)
        b=reattach(out.getvalue(),parts)
        if minimum<=len(b)<=cap:best=(k,b)
        return len(b)
    quantizer(1,1500,cap,probe,initial)
    return best

def search(src, raw, parts, method, budget, floor=1, minimum=0,initial=None):
    if method in ('Soft444','Flat444'):
        return custom_search(src,parts,method,budget,minimum,initial) if floor==1 else None
    # Search each quality scale independently. Only a complete file can win.
    a,z,best= floor,100,None
    tried=set()
    def test(q):
        nonlocal best
        tried.add(q)
        b=encode(src,raw,parts,method,q)
        if minimum<=len(b)<=budget and (best is None or q>best[0]):
            best=(q,b)
        return len(b)
    if initial is not None:
        # Probe the previous quality, then bracket this frame's own byte limit.
        q=max(a,min(z,initial))
        direction=1 if test(q)<=budget else -1
        step=1
        while True:
            if direction==1:a=q+1
            else:z=q-1
            if a>z:break
            q=max(a,min(z,q+step*direction))
            fits=test(q)<=budget
            if fits!=(direction==1):
                if fits:a=q+1
                else:z=q-1
                break
            step*=2
    while a<=z:
        q=(a+z)//2
        if test(q)<=budget: a=q+1
        else: z=q-1
    if initial is not None and best:return best
    for q in range(max(floor,z-2),min(100,z+3)+1):
        if q not in tried and (best is None or q>best[0]): test(q)
    return best

def patches(img,holdout=False):
    # Fixed 1:1 crops. Use direct RGB buffers with the native scorer.
    w,h=img.size
    side=min(256,w,h)
    check(side>=8, '小图不适合局部评分')
    coords=[(.2,.8),(.8,.2),(.4,.7),(.7,.4)] if holdout else [(.2,.2),(.5,.5),(.8,.8)]
    if not holdout: coords += [(.8,.2),(.2,.8)]
    seen=set()
    for x,y in coords:
        l=round((w-side)*x); t=round((h-side)*y)
        if (l,t) in seen: continue
        seen.add((l,t))
        patch=img.crop((l,t,l+side,t+side))
        if _score:
            yield patch.convert('RGB').tobytes()
        else:
            buf=BytesIO()
            patch.save(buf,format='PNG',compress_level=0)
            yield buf

def perceptual(refs,out):
    if _score:
        scores=[]
        for a,b in zip(refs,patches(out)):
            n=math.isqrt(len(a)//3)
            check(len(a)==len(b)==3*n*n,'评分图块尺寸不匹配')
            scores.append(_score(a,b,n))
    else:
        from ssimulacra2 import compute_ssimulacra2
        scores=[float(compute_ssimulacra2(a,b)) for a,b in zip(refs,patches(out))]
    check(all(map(math.isfinite,scores)), '无法评分')
    return dict(mean=sum(scores)/len(scores),worst=min(scores),scores=scores)

def fine(src,parts,cap,minimum,ss,base=None,initial=None):
    # Fractional steps allow the final quantizer to use the remaining byte budget.
    if base is None:
        f=BytesIO()
        Image.new('RGB',(8,8)).save(f,'JPEG',quality=50)
        source=Image.open(f).quantization
        base=[[30*(v/30)**(.70 if ss else .40)*weight
               for v in source[j]] for j,weight in enumerate((1,0.85 if ss else 1.6))]
        start,end=1,18000
    else:
        start,end=660,999
    best=None
    seen={}
    def probe(k):
        nonlocal best
        tables=tuple(tuple(min(255,max(1,round(v*k/1000))) for v in table) for table in base)
        if tables not in seen:
            buf=BytesIO()
            src.save(buf,'JPEG',qtables=list(tables),subsampling=ss,progressive=True,optimize=True)
            b=reattach(buf.getvalue(),parts)
            seen[tables]=len(b)
            if minimum<=len(b)<=cap:best=(k,b)
        return seen[tables]
    quantizer(start,end,cap,probe,initial)
    return best

def texture(img):
    # Measure flat fields and hard edges on native pixels, never downscale the source.
    from PIL import ImageChops
    w,h=img.size
    side=min(128,w,h)
    flat=edges=0
    for fx in (0.1,0.5,0.9):
        for fy in (0.1,0.5,0.9):
            x,y=round((w-side)*fx),round((h-side)*fy)
            tile=img.crop((x,y,x+side,y+side)).convert('L')
            hist=ImageChops.difference(tile,ImageChops.offset(tile,1,0)).histogram()
            flat+=sum(hist[:2]);edges+=sum(hist[42:])
    n=9*side*side
    return flat/n,edges/n

def shortlist(src,available,features=None):
    flat,edges=features or texture(src)
    bpp=8*available/(src.width*src.height)
    if flat>0.58 and edges>0.018:
        return ('Soft444','Flat444','Fine444','Refine')
    if bpp>=2.5:
        return ('Turbo444','Soft444','Fine444')
    if flat>0.5 and bpp>=0.65:
        return ('Turbo444','JPEGli','Turbo420','Fine420')
    if bpp<0.70:
        return ('JPEGli','Turbo420','Fine420')
    return ('JPEGli','Turbo420','Turbo444')

def candidates(src,parts,cap,floor=1,minimum=0,progress=None,fast=False,parallel=False,recipe=None):
    refs=list(patches(src))
    best=-math.inf; seed=None; prev=set()
    from PIL.JpegImagePlugin import get_sampling
    primary=shortlist(src,cap-len(parts)) if fast else METHODS
    initial=None
    if recipe:
        primary=(recipe['engine'],)
        initial=recipe['q']
        seed=recipe.get('base')
    def evaluate(method):
        try:
            # Pillow encoders set encoderinfo. Each parallel task owns a separate image.
            img=src.copy() if parallel and method not in ('JPEGli','Refine') else src
            if method=='Refine':
                if seed is None:return
                result=fine(img,parts,cap,minimum,*seed,initial=initial)
            elif method.startswith('Fine'):
                result=fine(img,parts,cap,minimum,2 if method=='Fine420' else 0,initial=initial)
            else:
                raw=img.tobytes() if method=='JPEGli' else None
                result=search(img,raw,parts,method,cap,floor,minimum,initial)
            if result is None:return
            q,data=result
            check(metadata(data)==parts,'元数据段发生变化')
            out=read(data)
            check(src.size==out.size,'尺寸不一致')
            item=dict(engine=method,q=q,bytes=len(data),**perceptual(refs,out))
            if method=='Refine':item['base']=seed
            tables=(get_sampling(out),[out.quantization[j] for j in (0,1)]) if len(out.quantization)==2 else None
            return item,data,tables
        except (OSError,ValueError,RuntimeError):
            if method in BASE:raise

    # Keep the original decision order. Refine depends on the winner of the previous trials.
    def trials(group):
        independent=[m for m in group if m!='Refine']
        if parallel:
            with ThreadPoolExecutor(max_workers=3) as pool:
                pending=[(m,pool.submit(evaluate,m)) for m in independent]
                for name,f in pending:
                    if progress:progress(name)
                    yield f.result()
        else:
            for name in independent:
                if progress:progress(name)
                yield evaluate(name)
        if 'Refine' in group:
            if progress:progress('Refine')
            yield evaluate('Refine')
    groups=(primary,) if recipe else (primary,tuple(m for m in METHODS if m not in primary))
    for group in groups:
        if best>=55 and not minimum:break
        for result in trials(group):
            if result is None:continue
            item,data,tables=result
            if len(data) in prev and item['engine']=='Refine':continue
            prev.add(len(data))
            if rank(item)>best and tables:
                seed=tables
                best=rank(item)
            yield item,data

def rank(candidate):
    return 0.7*candidate['mean']+0.3*candidate['worst']

def select(options):
    # Prefer the established encoders for uncertain changes or severely damaged details.
    old=new=None
    for item in options:
        if new is None or rank(item[0])>rank(new[0]):new=item
        if item[0]['engine'] in BASE and (old is None or rank(item[0])>rank(old[0])):old=item
    if old and (rank(new[0])-rank(old[0])<0.35 or new[0]['worst']<25 or
                new[0]['worst']<old[0]['worst']-0.5):return old
    return new
