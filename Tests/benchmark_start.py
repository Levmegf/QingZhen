import sys,json,os,subprocess,time,tempfile,statistics
from pathlib import Path
label=sys.argv[1];base=Path(sys.argv[2]).resolve();res=base/'Contents/Resources'
def size(d):return sum(f.stat().st_size for f in d.rglob('*') if f.is_file())
with tempfile.TemporaryDirectory() as td:
 root=Path(td);zipfile=root/'app.zip'
 subprocess.check_call(['ditto','-c','-k','--keepParent','--norsrc',base,zipfile])
 stats=dict(runtime=size(res/'runtime'),app=size(base),zip=zipfile.stat().st_size)
 files=['春日花园.jpg','Frame-0.jpg','Frame-15.png']
 jobs=[dict(id=str(i),path=str((Path(sys.argv[3])/n).resolve()),size=Path(sys.argv[3],n).stat().st_size,cap=1000000) for i,n in enumerate(files)]
 times=[]
 for idx in range(9):
    d=root/str(idx);d.mkdir()
    (d/'jobs.json').write_text(json.dumps(dict(mode='automatic',jobs=jobs,memoryGB=16)))
    t=time.perf_counter()
    result=subprocess.check_output([res/'runtime/bin/python3.12','-IB',res/'core/jobs.py',d])
    times.append(1000*(time.perf_counter()-t))
    for j in jobs:assert (d/j['id']).read_bytes()==Path(j['path']).read_bytes()
 stats['worker_ms']=round(statistics.median(times),2)
 print(label,stats)
 Path(label+'-metrics.json').write_text(json.dumps(stats))
