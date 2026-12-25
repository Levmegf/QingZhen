"""Regression tests for native patch scoring, orientation, EXIF and thumbnail replacement."""
from pathlib import Path
import sys,io,struct,random,math
sys.path.insert(0,str(Path(__file__).resolve().parent.parent/'core'))
import engine,formats,geometry,exif_edit
from PIL import Image,ImageOps,ImageChops,ExifTags

def as_bytes(im,fmt='JPEG',**args):
    buf=io.BytesIO()
    im.save(buf,fmt,**args)
    return buf.getvalue()

def mae(a,b):
    assert a.size==b.size
    h=ImageChops.difference(a.convert('RGB'),b.convert('RGB')).histogram()
    return sum(i%256*n for i,n in enumerate(h))/(3*a.width*a.height)

def thumbnail(im):
    entries=im.getexif().get_ifd(ExifTags.IFD.IFD1)
    if not entries.get(513):return None
    p=entries[513]
    return im.info['exif'].removeprefix(exif_edit.PREFIX)[p:p+entries[514]]

def normalized(v):
    # Identical undefined rationals (0/0) compare unequal as floating NaNs.
    if hasattr(v,'numerator') and hasattr(v,'denominator'):return v.numerator,v.denominator
    if isinstance(v,tuple):return tuple(map(normalized,v))
    if isinstance(v,dict):return {k:normalized(t) for k,t in v.items()}
    return v

def check_metadata(a,b):
    for k in ('icc_profile','xmp'):assert a.info.get(k)==b.info.get(k),k
    if not a.info.get('exif'):
        assert not b.info.get('exif')
        return
    x=a.getexif();y=b.getexif()
    for key in x.keys()-{256,257,34665}:assert normalized(x[key])==normalized(y[key]),key
    for key,v in ((256,b.width),(257,b.height)):
        if key in x:assert y[key]==v
    assert normalized(x.get_ifd(34853))==normalized(y.get_ifd(34853))
    u=x.get_ifd(34665);v=y.get_ifd(34665)
    for key in u.keys()-{40962,40963}:assert normalized(u[key])==normalized(v[key]),key
    assert (v[40962],v[40963])==b.size
    old=thumbnail(a);new=thumbnail(b)
    if old:
        assert new and old!=new and old not in b.info['exif']
        preview=Image.open(io.BytesIO(new))
        expected=ImageOps.exif_transpose(b)
        expected=expected.resize(preview.size,Image.Resampling.LANCZOS)
        assert mae(expected,preview)<17
    else:assert new is None

def fixture(big,orientation):
    endian='>' if big else '<'
    def pack(fmt,*args):return struct.pack(endian+fmt,*args)
    def field(k,v):return pack('HHII',k,4,1,v)
    # IFD0, Exif SubIFD, IFD1, then MakerNote and the old preview.
    old=as_bytes(Image.new('RGB',(96,64),'red'))
    result=exif_edit.PREFIX+(b'MM' if big else b'II')+pack('HIH',42,8,4)
    result+=field(256,420)+field(257,280)+pack('HHIHH',274,3,1,orientation,0)+field(34665,62)+pack('I',104)
    result+=pack('H',3)+pack('HHII',37500,7,12,146)+field(40962,420)+field(40963,280)+pack('I',0)
    result+=pack('H',3)+pack('HHIHH',259,3,1,6,0)+field(513,158)+field(514,len(old))+pack('I',0)
    return result+b'private:abcd'+old

def transforms():
    import numpy as np
    y,x=np.mgrid[:280,:420]
    im=Image.fromarray(np.stack((x*.5+20,y*.75+20,(x+y)*.3+20),axis=2).astype('uint8'))
    for i in range(1,9):
        a=Image.open(io.BytesIO(as_bytes(im,'JPEG',quality=98,exif=fixture(i%2,i))))
        a.load()
        upright=ImageOps.exif_transpose(a)
        g=[*upright.size,20,35,200,180,100,90]
        turns=i%4
        out=geometry.transformed(a,g,turns,0)
        b=Image.open(io.BytesIO(as_bytes(out,quality=98,exif=out.info['exif'])))
        check_metadata(a,b)
        expected=upright.rotate(-90*turns,expand=True).crop((20,35,220,215)).resize((100,90),Image.Resampling.LANCZOS)
        assert mae(expected,ImageOps.exif_transpose(b))<3
    for angle in (-45,-11.1,0.1,17.6,45):
        w,h=im.size
        c,s=math.cos(math.radians(angle)),math.sin(math.radians(angle))
        f=min(w/(w*c+h*abs(s)),h/(h*c+w*abs(s)))
        W,H=int(w*f),int(h*f)
        adjusted=geometry.transformed(im,[w,h,0,0,W,H,W,H],0,angle)
        assert min(v[0] for v in adjusted.getextrema())>=16
        for x,y in ((1,1),(W-2,1),(1,H-2),(W-2,H-2)):
            u,v=x+.5-W/2,y+.5-H/2
            p=adjusted.getpixel((x,y))
            assert abs(p[0]-(20+.5*(w/2+u*c+v*s)))<3
            assert abs(p[1]-(20+.75*(h/2-u*s+v*c)))<3
    print('8 orientations, 2 TIFF byte orders, IFD1, MakerNote and 5 tilt angles passed')

def scores():
    from ssimulacra2 import compute_ssimulacra2
    assert engine._score
    errors=[]
    for n in (64,75,128,193,255,256):
        im=Image.frombytes('RGB',(n,n),random.Random(n).randbytes(n*n*3))
        out=Image.open(io.BytesIO(as_bytes(im,quality=76)))
        ref=compute_ssimulacra2(io.BytesIO(as_bytes(im,'PNG')),io.BytesIO(as_bytes(out,'PNG')))
        fast=engine.perceptual(list(engine.patches(im)),out)['mean']
        errors.append(abs(fast-ref))
    print('scorer max absolute error',max(errors))
    assert max(errors)<1e-6

if __name__=='__main__':
    transforms()
    scores()
