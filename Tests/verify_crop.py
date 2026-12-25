import ctypes as c,random,sys
from pathlib import Path
sys.path.insert(0,str(Path(sys.argv[1] if len(sys.argv)>1 else 'core').resolve()))
import geometry as g
from PIL import Image
im=Image.frombytes('RGB',(154,203),random.Random(23).randbytes(154*203*3))
for orientation in range(1,9):
 for turns in range(4):
    def orient(x):
        if orientation>1:x=x.transpose(g.ORIENT[orientation])
        if turns:x=x.transpose([None,g.T.ROTATE_270,g.T.ROTATE_180,g.T.ROTATE_90][turns])
        return x
    target=orient(im)
    for x,y,w,h in [(7,31,119,90),(0,0,*target.size),(target.width-3,target.height-2,3,2)]:
        box=(c.c_int*4)()
        assert g._source_crop(*im.size,orientation,turns,x,y,w,h,box)
        assert orient(im.crop(tuple(box))).tobytes()==target.crop((x,y,x+w,y+h)).tobytes()
    assert not g._source_crop(*im.size,orientation,turns,1,0,*target.size,box)
print('96 native crop/orientation results matched')
