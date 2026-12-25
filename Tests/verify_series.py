"""Exercise the numbered-sequence shortcut and its fallback under real worker processes."""
from pathlib import Path
import json,sys,subprocess,tempfile,random
core=Path(sys.argv[1] if len(sys.argv)>1 else Path(__file__).parent.parent/'core').resolve()
sys.path.insert(0,str(core))
from PIL import Image,ImageOps,ImageChops
import engine,sequences

def grouped(items,**overrides):
    cfg={'mode':'manual','cap':500000,**overrides}
    queue=[]
    for index,(path,size,extra) in enumerate(items,1):
        job=dict(id=str(index),path=path,size=size,position=index,**extra)
        queue.append(((3,4,'JPEG'),job))
    return sequences.split(queue,cfg)

def rules():
    items=[('IMG_0001.JPG',1000000,{}),('img-0002.jpg',1150000,{}),('IMG_0003.jpg',1150001,{})]
    assert set(grouped(items))=={'1','2'}
    assert sequences.pattern('街拍 001.jpg')==sequences.pattern('街拍（003）.jpg')
    assert sequences.pattern('海边_A.jpg')==sequences.pattern('海边-B.jpg')
    assert sequences.pattern('IMG_001.jpg')!=sequences.pattern('DSC_001.jpg')
    for settings in [dict(fullSearch=True),dict(min=100),dict(reuse=False),dict(mode='lossless')]:
        assert not grouped(items,**settings)
    for change in [dict(cap=550000),dict(angle=2),dict(turns=1),dict(pixels=23333),
                   dict(sourceSize=[512,768]),dict(geometry=[768,512,0,0,400,400,300,300])]:
        assert not grouped([items[0],('IMG_0002.jpg',1000000,change)])

def test(root):
    base=Image.frombytes('RGB',(1024,768),random.Random(134).randbytes(1024*768*3))
    src=ImageChops.blend(base,Image.linear_gradient('L').resize(base.size).convert('RGB'),.64)
    jobs=[]
    for k in range(6):
        img=src if k%2==0 else ImageOps.invert(src)
        tags=Image.Exif();tags[272]='Body '+str(k)
        tags[34665]={36867:f'2026:07:01 17:00:0{k}',34855:(k+1)*100}
        path=root/f'IMG_{k:04}.jpg'
        img.save(path,quality=98,subsampling=0,exif=tags)
        jobs.append(dict(id=str(k),size=path.stat().st_size,path=str(path),pixels=1024*768))
    def process(name,items):
        d=root/name;d.mkdir()
        cfg=dict(mode='manual',cap=160000,workers=3,jobs=items,trace=True)
        (d/'jobs.json').write_text(json.dumps(cfg))
        stream=subprocess.check_output([sys.executable,'-IB',str(core/'jobs.py'),str(d)],timeout=100)
        events=list(map(json.loads,stream.splitlines()))
        assert not any(e.get('stage') in ('比对相似照片','等待相似方案') for e in events)
        rows=[e for e in events if 'kind' in e and e['id']!='bad']
        assert len(rows)==len(jobs) and len(set(r['lane'] for r in rows))==3
        assert len(set(r['method'] for r in rows))==1
        assert sum(r.get('reused',False) for r in rows)==5
        for r in rows:
            assert r['matchMode']=='filename' and len(r['attempted'])==1
            f=Path(jobs[int(r['id'])]['path'])
            data=(d/r['id']).read_bytes()
            assert len(data)<=160000 and engine.metadata(data)==engine.metadata(f.read_bytes())
        print(name,'verified',len(rows),'independent outputs, one method, three encoder processes')
    process('numbered',jobs)
    process('recovery',[dict(jobs[0],id='bad',size=jobs[0]['size']+1),*jobs])

if __name__=='__main__':
    rules()
    with tempfile.TemporaryDirectory() as d:test(Path(d))
