"""Fast paths for numbered camera/export sequences. No image fingerprints per frame."""
from pathlib import Path
import math,re,unicodedata,threading
import engine,formats

def pattern(path):
    stem=unicodedata.normalize('NFKC',Path(path).stem).casefold().strip()
    # Camera counters, timestamps, export numbers and Finder's duplicate suffixes.
    stem=re.sub(r'[ _-]+[a-z]$', ' 0',stem)
    if not re.search(r'\d',stem):return None
    parts=re.findall(r'\d+|[^\W\d_]+',stem)
    return tuple('#' if part.isdecimal() else part for part in parts) or None

def split(queue,cfg):
    """Sort within a naming pattern so the entire group fits a 15% size envelope."""
    if (not cfg.get('reuse',True) or cfg.get('fullSearch') or cfg.get('min')
            or cfg.get('mode')=='lossless'):return {}
    buckets={}
    for (mem,_,fmt),j in queue:
        cap=j.get('cap',cfg.get('cap',0))
        g=tuple(j.get('geometry',()))
        if not fmt or not cap or (not g and j['size']<=cap):continue
        name=pattern(j['path'])
        if not name:continue
        key=(name,fmt,cap,j.get('pixels'),tuple(j.get('sourceSize',())),g,j.get('turns',0),j.get('angle',0))
        buckets.setdefault(key,[]).append(j)
    result={}
    for members in buckets.values():
        clusters=[]
        for j in sorted(members,key=lambda job:job['size']):
            if not clusters or j['size']*100>clusters[-1][0]['size']*115:clusters.append([])
            clusters[-1].append(j)
        for cluster in clusters:
            if len(cluster)<2:continue
            group=Sequence(sorted(cluster,key=lambda job:job['position']))
            for j in cluster:result[j['id']]=group
    return result

class Sequence:
    """Publish one plan before the first file's full-size encoding, then update q only."""
    named=True
    def plan_for(self,i,im,cap,meta,position,sample=None):
        preset=self.request(i)
        if preset is None:
            preset=choose(im,cap,meta,position,sample)
            self.publish(i,preset)
        return preset

    def __init__(self,jobs):
        self.lock=threading.Condition()
        self.pending=dict.fromkeys(j['id'] for j in jobs)
        self.plan=None
        self.latest=0

    def request(self,i):
        with self.lock:
            self.lock.wait_for(lambda:self.plan is not None or next(iter(self.pending))==i)
            return self.plan

    def publish(self,i,plan):
        with self.lock:
            if self.plan is None:
                self.plan=plan
                self.lock.notify_all()

    def finish(self,i,result):
        with self.lock:
            self.pending.pop(i,None)
            if (self.plan and result and not result.get("fallback") and result['engine']==self.plan['engine']
                    and result['index']>self.latest):
                self.latest=result['index']
                self.plan=dict(self.plan,q=result['q'])
            self.lock.notify_all()

def choose(im,cap,meta,position,sample=None):
    # Only the first frame samples native detail. All other frames receive this small recipe.
    bpp=8*max(1,cap-meta)/(im.width*im.height)
    if im.format=='JPEG':
        family=engine.shortlist(im,cap-meta)
        method=family[0]
        if family==('Turbo444','Soft444','Fine444'):method='Fine444'
        if method=='Soft444':q=100
        elif method=='Fine444':q=300
        else:q=min(100,max(1,round(80+16*math.log(bpp))))
    elif im.format=='PNG':
        flat,edges=engine.texture(im)
        indexed=im.mode=='RGB' and (flat>.6 or bpp>=4)
        method='PNG · 调色板' if indexed else 'PNG · 色阶'
        q=max(2,min(255,round(2**min(8,(bpp if indexed else bpp/3)+1.6))))
    else:
        method='HEVC' if im.format=='HEIF' else 'WebP'
        # Fit each codec separately. HEVC starts about 12 quality steps per doubling
        # of the net bit budget. Still bracket the limit with actual encodes.
        estimate=50+12*math.log2(bpp) if im.format=='HEIF' else 79+16*math.log(bpp)
        q=max(0,min(100,round(estimate)))
    return dict(index=position,engine=method,q=q,sample=sample)

def compress(im,data,parts,cap,recipe,progress):
    """Keep a fixed family but find a separate quality bound using this file's metadata."""
    name,q=recipe['engine'],recipe['q']
    if im.format=='JPEG':
        if name=='Fine444':
            result=engine.fine(im,parts,cap,0,0,initial=q)
        else:
            raw=im.tobytes() if name=='JPEGli' else None
            result=engine.search(im,raw,parts,name,cap,initial=q)
        if result:
            quality,output=result
            return dict(engine=name,q=quality),output
    elif im.format=='PNG':
        return formats.search_png(data,im,cap,0,progress,True,recipe,locked=True)
    else:
        return formats.search_codec(im,cap,0,progress,True,q)
