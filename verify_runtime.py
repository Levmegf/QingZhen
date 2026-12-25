import io,sys
from pathlib import Path
sys.path.insert(0,str(Path(sys.argv[1] if len(sys.argv)>1 else 'core').resolve()))
import engine,formats
from PIL import Image
assert engine._score
for mode in ('RGB','RGBA'):
    im=Image.new(mode,(521,333))
    colors=[(5,7,9,0),(0,7,9,0),(5,7,9,127),(255,0,0,255)]
    im.putdata([c[:len(mode)] for c in colors]*(im.width*im.height//4)+[colors[0][:len(mode)]]*(im.width*im.height%4))
    buf=io.BytesIO();im.save(buf,'PNG',compress_level=0)
    data=formats.exact_palette(buf.getvalue(),im)
    assert data and Image.open(io.BytesIO(data)).convert(mode).tobytes()==im.tobytes()
assert 'numpy' not in sys.modules
print('RGB and transparent RGBA exact palette OK without numpy')
