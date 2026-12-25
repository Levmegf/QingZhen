"""Run with the bundled Python. Pass a core directory and --metal to require a GPU."""
import sys,io,random,zlib
from pathlib import Path
from concurrent.futures import Future

sys.path.insert(0,str(Path(sys.argv[1] if len(sys.argv)>1 else Path(__file__).parent.parent/'core').resolve()))
import png_gpu,formats,schedule
from PIL import Image

def scheduler():
    actual=schedule.os.cpu_count
    try:
        schedule.os.cpu_count=lambda:12
        hardware=dict(memoryGB=16,activeCPUs=8,performanceCPUs=4)
        assert schedule.limits(hardware)==(6,112000000)
        assert schedule.limits(dict(hardware,thermalPressure=True))[0]==3
        assert schedule.limits(dict(hardware,memoryGB=8))[0]==3
        assert schedule.limits(dict(hardware,workers=4))[0]==4
        assert schedule.limits(dict(memoryGB=32,performanceCPUs=8))[0]==8
    finally:schedule.os.cpu_count=actual
    queue=[((75,12,'JPEG'),1),((70,12,'JPEG'),2),((8,6,'PNG'),3),((120,1,'WEBP'),4)]
    order=[]
    def start(key,item):
        order.append(item)
        f=Future();f.set_result(None);return f
    schedule.dispatch(queue,3,100,start)
    assert order==[1,3,2,4],order
    queue=[((5,3,'HEIF'),1),((5,3,'HEIF'),2),((5,3,'JPEG'),3),((1,0,'JPEG'),4)]
    order.clear()
    schedule.dispatch(queue,3,100,start)
    assert order[:2]==[1,3] and sorted(order)==[1,2,3,4]
    print('core, thermal, memory, FIFO and format scheduling OK')

def gpu():
    enabled=png_gpu.available()
    assert enabled or '--metal' not in sys.argv
    rng=random.Random(234)
    for mode in ('L','LA','RGB','RGBA'):
        for w,h in ((1,50),(31,9),(257,85),(1013,431)):
            src=Image.frombytes(mode,(w,h),rng.randbytes(w*h*len(mode)))
            buf=io.BytesIO()
            src.save(buf,'PNG',compress_level=3)
            png=buf.getvalue()
            if enabled:
                raw=png_gpu._filter(src)
                stream=b''.join(v[8:-4] for k,v in formats.blocks(png) if k==b'IDAT')
                assert zlib.decompress(stream)==raw,(mode,w,h)
                assert zlib.decompress(png_gpu.deflate(raw,3))==raw
                assert png_gpu.deflate(raw,3,maximum=1)==b''
            result=formats.repack(png,src,level=3)
            assert Image.open(io.BytesIO(result)).tobytes()==src.tobytes()
    if enabled:assert png_gpu.count()>=4
    png_gpu.disable()
    assert png_gpu.filtered(src) is None
    assert Image.open(io.BytesIO(formats.repack(png,src))).tobytes()==src.tobytes()
    print('Metal',enabled,'16 PNG cases, fallback OK')
if __name__=='__main__':
    scheduler()
    gpu()
