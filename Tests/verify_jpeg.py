"""Exercise the public C interface with synthetic input only."""
import sys
from io import BytesIO
from pathlib import Path

from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'core'))
from engine import metadata, reattach
from jpeg_transform import transform

for mode in ('RGB', 'L'):
    buf = BytesIO()
    exif = Image.Exif()
    exif[270] = 'Synthetic test'
    img = Image.linear_gradient('L').resize((129, 95)).convert(mode)
    img.save(buf, 'JPEG', quality=93, exif=exif, comment=b'test', icc_profile=b'example')
    src = buf.getvalue()
    parts = metadata(src)
    for progressive in (False, True):
        dst = reattach(transform(src, progressive), parts)
        assert metadata(dst) == parts
        with Image.open(BytesIO(src)) as before, Image.open(BytesIO(dst)) as after:
            assert bool(after.info.get('progressive')) == progressive
            assert after.size == before.size and after.mode == before.mode
            assert after.tobytes() == before.tobytes()
            assert after.getexif()[270] == exif[270]
try:
    transform(b'invalid', False)
except ValueError:
    pass
else:
    raise AssertionError('Invalid JPEG accepted')
print('JPEG coefficients, pixel equality, metadata, progressive flags and invalid input OK')
