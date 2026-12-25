"""Per-run photo matching. Only compact, verified recipes are shared between jobs."""
import threading
import zlib
from collections import deque,OrderedDict
from dataclasses import dataclass
from PIL import Image,ImageChops,ImageStat
from engine import texture,shortlist,rank

def fingerprint(im,available):
    ex=im.getexif()
    photo=ex.get_ifd(34665) if 34665 in ex else {}
    def text(value):
        return str(value or '').strip().casefold()[:128]
    camera=tuple(text(ex.get(tag)) for tag in (271,272))+(text(photo.get(42036)),)
    exposure=tuple(text(photo.get(tag)) for tag in (34855,37386,33437))
    profile=im.info.get('icc_profile') or b''
    structural=(im.format,im.mode,im.size,ex.get(274,1),im.info.get('bit_depth'),
                zlib.crc32(profile),str(im.info.get('nclx_profile')),camera,exposure)
    # BOX prevents aliasing. Check color, local changes and native-frequency texture separately.
    small=im.resize((32,32),Image.Resampling.BOX)
    if 'A' not in im.getbands():small=small.convert('RGB')
    flat,edges=texture(im)
    if im.format=='JPEG':
        structural+=(shortlist(im,available,(flat,edges)),)
    return structural,available,small,flat,edges,any(camera)

def similar(a,b):
    key,budget,small,flat,edges,known=a
    if key!=b[0] or abs(budget-b[1])>0.04*min(budget,b[1]):return False
    if abs(flat-b[3])>.065 or abs(edges-b[4])>.014:return False
    diff=ImageChops.difference(small,b[2])
    stats=ImageStat.Stat(diff)
    # Stricter visual gate for files with no camera information.
    if max(stats.mean)>(12 if known else 8) or max(stats.rms)>(23 if known else 15):return False
    if 'A' in small.getbands() and diff.getchannel('A').getbbox():return False
    return True

@dataclass
class Series:
    anchor:tuple
    recipe:dict
    latest:tuple=None

    def hint(self,signature,position):
        # An accepted frame may refine the starting quality, but never relax the original
        # similarity or perceptual-quality gates. Avoid gradual drift across a sequence.
        if self.recipe['index']>=position or not similar(signature,self.anchor):return None
        if self.latest:
            last,index,q=self.latest
            if index<position and similar(signature,last):
                return dict(self.recipe,q=q,index=index)
        return self.recipe

class Group:
    """Announce signatures in submission order. Only similar jobs wait for the first search."""
    def __init__(self):
        self.condition=threading.Condition()
        self.pending=OrderedDict()
        self.searching={}
        self.followers={}
        self.ready=deque(maxlen=16)

    def match(self,i,signature,position,progress):
        with self.condition:
            self.condition.wait_for(lambda:next(iter(self.pending))==i)
            del self.pending[i]
            self.condition.notify_all()
            if signature is None:return None
            notified=False
            while True:
                for series in reversed(self.ready):
                    hint=series.hint(signature,position)
                    if hint:
                        self.followers[i]=series,signature
                        return hint
                if not any(similar(signature,other) for other in self.searching.values()):
                    self.searching[i]=signature
                    return None
                # WebP has one codec. A ready hint helps, but stalling its first wave costs more
                # than the one quality probe saved. Later frames take the published quality.
                if signature[0][0]=='WEBP':return None
                if not notified:progress('等待相似方案',20)
                notified=True
                self.condition.wait()

    def finish(self,i,recipe):
        with self.condition:
            self.pending.pop(i,None)
            anchor=self.searching.pop(i,None)
            match=self.followers.pop(i,None)
            if match and recipe:
                series,signature=match
                if recipe.get('reused'):
                    if series.latest is None or series.latest[1]<recipe['index']:
                        series.latest=signature,recipe['index'],recipe['q']
                else:anchor=signature
            if anchor is not None and recipe is not None:
                self.ready.append(Series(anchor,recipe))
            self.condition.notify_all()

def groups(queue,cfg):
    if (not cfg.get('reuse',True) or cfg.get('fullSearch') or cfg.get('min')
            or cfg.get('mode')=='lossless'):return {}
    buckets={}
    for (_,_,fmt),job in queue:
        cap=job.get('cap',cfg.get('cap',0))
        g=tuple(job.get('geometry',()))
        if not cap or not g and job['size']<=cap:continue
        key=fmt,cap,g,job.get('turns',0),job.get('angle',0),job.get('pixels')
        if key not in buckets:buckets[key]=Group()
        buckets[key].pending[job['id']]=None
    return {i:g for g in buckets.values() if len(g.pending)>1 for i in g.pending}

def acceptable(trial,recipe,cap):
    if not trial:return False
    metrics,data=trial
    if len(data)>cap or len(data)<recipe['bytes']*.88:return False
    if metrics['engine']!=recipe['engine']:return False
    if 'mean' in metrics:
        if rank(metrics)<rank(recipe)-2.5 or metrics['worst']<recipe['worst']-5:return False
        if metrics['engine'] in ('Turbo444','Turbo420','JPEGli') and abs(metrics['q']-recipe['q'])>4:return False
    return True
