"""Run on over-budget RGB JPEGs. Prints CSV, writes no image files."""
import sys, csv
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parent.parent/'core'))
from engine import BASE, BytesIO, candidates, metadata, rank, read, select
from ssimulacra2 import compute_ssimulacra2

def score(im,out):
    def crop(img,x,y):
        buf=BytesIO()
        img.crop((x,y,x+256,y+256)).save(buf,'PNG',compress_level=0)
        return buf
    scores=[]
    for u,v in [(0,0),(.5,0),(1,0),(0,1),(.5,1),(1,1)]:
        x=round((im.width-256)*u);y=round((im.height-256)*v)
        scores.append(compute_ssimulacra2(crop(im,x,y),crop(out,x,y)))
    return round(float(sum(scores)/len(scores)),2)

def compare(path,strict):
    data=path.read_bytes();im=read(data);parts=metadata(data)
    if min(im.size)<256:return
    for cap in (1000000,500000,200000):
        if len(data)<=cap:continue
        options=list(candidates(im,parts,cap))
        old=max((o for o in options if o[0]['engine'] in BASE),key=lambda o:rank(o[0]),default=None)
        if not old:continue
        limit=len(old[1]) if strict else cap
        if strict:options=list(candidates(im,parts,limit))
        new=select(options)
        if not new:continue
        for candidate,budget in ((old,cap),(new,limit)):
            assert len(candidate[1])<=budget and metadata(candidate[1])==parts and read(candidate[1]).size==im.size
        before=score(im,read(old[1]));after=score(im,read(new[1]))
        yield [path.name,cap,limit,old[0]['engine'],len(old[1]),before,new[0]['engine'],len(new[1]),after,round(after-before,2)]

if __name__=='__main__':
    output=csv.writer(sys.stdout)
    output.writerow(['图像','共同目标字节','新版实际限制','旧版方案','旧版字节','旧版复核均分','新版方案','新版字节','新版复核均分','复核变化'])
    for arg in sys.argv[1:]:
        if arg!='--strict':
            for row in compare(Path(arg),'--strict' in sys.argv):
                output.writerow(row);sys.stdout.flush()
