"""Replay prior manifests against a package. Originals and prior outputs are read-only."""
import csv,sys,json,time,tempfile,subprocess
from pathlib import Path
resources=Path(sys.argv[1]).resolve()
sys.path.insert(0,str(resources/'core'))
import engine,formats
from PIL import Image
with open(sys.argv[2],'w',encoding='utf-8-sig',newline='') as file:
    writer=csv.writer(file)
    writer.writerow(['测试','文件名','宽','高','原始字节','上限字节','1.9 字节','2.0 字节','是否达标','两版解码像素一致','1.9 抽样分','2.0 抽样分','Metal 滤波轮次','处理方式'])
    for ref in sys.argv[3:]:
        old=json.loads(Path(ref).read_bytes())
        source=Path(old['root'])
        name=Path(ref).stem.split('-')[-1]
        cfg=json.loads((source/'jobs.json').read_bytes())
        with tempfile.TemporaryDirectory() as d:
            dest=Path(d)
            (dest/'jobs.json').write_text(json.dumps(cfg))
            start=time.monotonic()
            lines=subprocess.check_output([resources/'runtime/bin/python3.12','-IB',resources/'core/jobs.py',dest],timeout=420)
            elapsed=time.monotonic()-start
            rows={r['id']:r for r in map(json.loads,lines.splitlines()) if 'kind' in r}
            assert rows.keys()==old['results'].keys()
            same=equal=0
            for job in cfg['jobs']:
                i=job['id'];row=rows[i];prior=old['results'][i]
                a,b=source/i,dest/i
                assert row['kind']!='error',(i,row)
                assert b.stat().st_size==row['bytes']<=job['cap']
                raw=Path(job['path'])
                im=Image.open(raw);out=Image.open(b)
                im.load();out.load()
                assert im.format==out.format and im.size==out.size
                if im.format=='JPEG':assert engine.metadata(raw.read_bytes())==engine.metadata(b.read_bytes())
                else:formats.verify(im,out)
                if row['kind']=='copy':assert raw.read_bytes()==b.read_bytes()
                if row['kind']=='lossless':assert im.convert('RGBA').tobytes()==out.convert('RGBA').tobytes()
                binary=a.read_bytes()==b.read_bytes()
                pixels=binary or Image.open(a).convert('RGBA').tobytes()==out.convert('RGBA').tobytes()
                same+=binary;equal+=pixels
                writer.writerow([name,i,*im.size,raw.stat().st_size,row['cap'],a.stat().st_size,b.stat().st_size,'是','是' if pixels else '否',prior.get('score',''),row.get('score',''),row.get('metalPasses',0),row.get('method',row['kind'])])
            print(name,len(rows),round(elapsed,3),'s, identical bytes',same,'pixels',equal,flush=True)
            assert equal==len(rows)
