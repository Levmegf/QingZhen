"""Run with the bundled Python. Only temporary, synthetic photos are used."""
from pathlib import Path
from tempfile import TemporaryDirectory
import json,subprocess,sys,random
core=Path(sys.argv[1] if len(sys.argv)>1 else Path(__file__).parent.parent/'core').resolve()
sys.path.insert(0,str(core))
from PIL import Image,ImageChops,ImageOps
import engine,batch

def main(tmp):
    w,h=768,512
    rng=random.Random(79)
    img=Image.frombytes('RGB',(w,h),rng.randbytes(w*h*3))
    img=ImageChops.blend(img,Image.linear_gradient('L').resize((w,h)).convert('RGB'),.62)
    jobs=[]
    def add(name,image,camera='Model A',iso=200,orient=1,exif=True):
        dest=tmp/(name+'.jpg')
        tags=Image.Exif()
        tags[271]='QA';tags[272]=camera;tags[274]=orient
        tags[34665]={36867:'2026:06:20 12:45:%02d'%len(jobs),34855:iso,37386:50,33437:4}
        image.save(dest,'JPEG',quality=99,subsampling=0,exif=tags if exif else b'')
        jobs.append(dict(id=name,path=str(dest),size=dest.stat().st_size,pixels=w*h))
    add('first',img)
    add('near',ImageChops.offset(img,1,0))
    add('otherScene',ImageOps.invert(img))
    add('otherCamera',img,'Model B')
    add('otherISO',img,iso=1600)
    add('otherOrientation',img,orient=3)
    add('last',img)
    add('noExif',img,exif=False)
    add('alsoNoExif',img,exif=False)
    add('small',Image.new('RGB',(160,140)))
    def run(name,items,**options):
        out=tmp/name;out.mkdir()
        config=dict(mode='manual',cap=165000,workers=4,jobs=items)
        config.update(options)
        (out/'jobs.json').write_text(json.dumps(config))
        raw=subprocess.check_output([sys.executable,'-IB',str(core/'jobs.py'),str(out)],timeout=120)
        events=[json.loads(x) for x in raw.splitlines()]
        result={x['id']:x for x in events if 'kind' in x}
        assert len(result)==len(items)
        for j in items:
            key=j['id'];row=result[key]
            if key=='bad':
                assert row['kind']=='error'
                continue
            assert 'bytes' in row,row
            target=out/key
            assert target.stat().st_size==row['bytes']
            if row['cap']:assert row['bytes']<=row['cap']
            original=Path(j['path'])
            assert engine.metadata(original.read_bytes())==engine.metadata(target.read_bytes())
            with Image.open(original) as a,Image.open(target) as b:assert a.size==b.size
        return {k for k,v in result.items() if v.get('reused')}
    hits=run('burst',jobs)
    assert hits=={'near','last','alsoNoExif'},hits
    assert run('serial',jobs,workers=1)==hits
    assert not run('off',jobs[:2],reuse=False)
    assert not run('full',jobs[:2],fullSearch=True)
    assert not run('lower',jobs[:2],min=10000)
    assert not run('lossless',jobs[:2],mode='lossless',cap=0)
    assert not run('copy',jobs[:2],cap=3000000)
    bad=dict(jobs[0],id='bad',size=jobs[0]['size']+1)
    assert run('bad-leader',[bad,*jobs[:2]])=={'near'}
    # Failure after announcing a signature must release the group, too.
    fail=tmp/'late-failure';fail.mkdir()
    (fail/'first').write_bytes(b'blocked')
    (fail/'jobs.json').write_text(json.dumps(dict(mode='manual',cap=165000,workers=4,jobs=jobs[:2])))
    events=subprocess.check_output([sys.executable,'-IB',str(core/'jobs.py'),str(fail)],timeout=60)
    finished={r['id']:r for r in map(json.loads,events.splitlines()) if 'kind' in r}
    assert finished['first']['kind']=='error' and 'bytes' in finished['near'] and not finished['near'].get('reused')
    assert (fail/'first').read_bytes()==b'blocked'
    # Different limits, editing operations and disabled modes cannot share a recipe.
    for changes in [dict(cap=140000),dict(angle=1.1),dict(turns=2),dict(geometry=[w,h,0,0,640,480,640,480])]:
        q=[((100,100,'JPEG'),dict(jobs[0],cap=165000)),((100,100,'JPEG'),dict(dict(jobs[1],cap=165000),**changes))]
        assert not batch.groups(q,dict(mode='automatic'))
    # Quality and size guards must reject a poor match.
    ref=dict(engine='JPEGli',bytes=100,q=80,mean=90,worst=86)
    for delta in [dict(mean=80),dict(worst=75),dict(q=60)]:
        assert not batch.acceptable((dict(ref,**delta),b'x'*98),ref,100)
    for n in (70,101):assert not batch.acceptable((ref,b'x'*n),ref,100)
    print('batch matching, independent metadata, gates, guards and worker recovery passed')

if __name__=='__main__':
    with TemporaryDirectory() as d:main(Path(d))
