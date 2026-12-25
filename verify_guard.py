import json,random,sys,tempfile,subprocess
from pathlib import Path
core=Path(sys.argv[1]).resolve()
sys.path.insert(0,str(core))
import quality,schedule
from PIL import Image,ImageOps,ImageDraw
from concurrent.futures import Future
chart=Image.new('RGB',(800,600),'white')
pen=ImageDraw.Draw(chart)
for y in range(0,580,20):pen.text((8,y),'Inline document 123456 ' * 9,fill='black')
assert quality.sample(chart)['text']
with tempfile.TemporaryDirectory() as d:
 root=Path(d)
 data=Image.frombytes('L',(960,640),random.Random(7).randbytes(960*640)).point(lambda n:n//2)
 jobs=[]
 for i,im in enumerate([data,ImageOps.invert(data),data]):
    f=root/f'Project_{i}.jpg'
    im.convert('RGB').save(f,quality=95)
    jobs.append(dict(id=str(i),path=str(f),size=f.stat().st_size,pixels=960*640))
 cfg=dict(mode='manual',cap=145000,sampleGuard=True,jobs=jobs)
 (root/'jobs.json').write_text(json.dumps(cfg))
 lines=subprocess.check_output([sys.executable,'-IB',str(core/'jobs.py'),d],timeout=80)
 rows={r['id']:r for r in map(json.loads,lines.splitlines()) if 'kind' in r}
 assert all(r.get('bytes',1e6)<=145000 for r in rows.values()),rows
 bad=rows['1']
 assert bad['matchMode']=='filename' and bad['reuseFallback'] and not bad['reused'] and len(bad['attempted'])>=2,bad
 assert rows['2']['reused'] and not rows['2']['reuseFallback']
 print('text, mismatch, recovery and matching follower OK')
pending=[]
def submit(key,job):
 assert all(f.done() for f in pending)
 f=Future();pending.append(f);f.set_result(None);return f
schedule.dispatch([((60,1,'JPEG'),x) for x in range(8)],6,1000,submit,lambda:True)
assert len(pending)==8
