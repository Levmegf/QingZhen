from pathlib import Path
import sys,subprocess,json,time,tempfile,statistics
core=Path(sys.argv[1]).resolve()
from PIL import Image
for warm in (False,True):
    times=[]
    for i in range(6):
        with tempfile.TemporaryDirectory() as temp:
            root=Path(temp)
            cmd=[sys.executable,'-IB',str(core/'jobs.py'),temp]
            if warm:
                p=subprocess.Popen(cmd+['--standby'],stdin=subprocess.PIPE,stdout=subprocess.PIPE)
                time.sleep(.26)
                if i==0:
                    assert not p.communicate(timeout=4)[0] and p.returncode==0
                    continue
            file=root/'tiny.png'
            Image.new('RGB',(600,500),(12,54,90)).save(file,compress_level=0)
            cfg=dict(mode='manual',cap=200000,jobs=[dict(path=str(file),id='one',size=file.stat().st_size)])
            (root/'jobs.json').write_text(json.dumps(cfg))
            t=time.perf_counter()
            if warm:out=p.communicate(timeout=10)[0]
            else:out=subprocess.check_output(cmd,timeout=10)
            times.append((time.perf_counter()-t)*1000)
            assert json.loads(out.splitlines()[-1])['kind']=='lossless'
            assert Image.open(file).tobytes()==Image.open(root/'one').tobytes()
    print('warm' if warm else 'cold',statistics.median(times),'ms')
