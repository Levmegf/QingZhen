"""Run using the application runtime on macOS with access to Apple media services."""
from pathlib import Path
from io import BytesIO
import sys

sys.path.insert(0, str(Path(sys.argv[1]).resolve()))
from PIL import Image
import native_heic as codec
import formats, geometry

im = Image.linear_gradient('L').resize((1301, 775)).convert('RGB')
im.format = 'HEIF'
exif = Image.Exif()
exif[270] = 'Synthetic gradient'
exif[274] = 1
im.info.update(exif=exif.tobytes(), xmp=b'<x:xmpmeta xmlns:x="adobe:ns:meta/"/>')
data = codec.encode(im, 85)
photo = Image.open(BytesIO(data))
formats.inspect(data, photo)
assert photo.info['exif'] == im.info['exif'] and photo.info['xmp'] == im.info['xmp']
assert photo.size == im.size and photo.getpixel((100,700))[0] > photo.getpixel((100,100))[0]+140
assert photo.getexif()[270] == 'Synthetic gradient'
edited = geometry.transformed(photo, [1301,775,10,20,1100,720,651,427])
assert not hasattr(edited,'_heic_source')
out = Image.open(BytesIO(codec.encode(edited, 92)))
formats.verify(edited,out)
assert out.size == (651,427)
assert out.getexif().get_ifd(34665)[40962] == 651
assert out.getexif().get_ifd(34665)[40963] == 427
assert out.getexif()[270] == 'Synthetic gradient'
assert photo.info['xmp'] == out.info['xmp']
stats, data2 = formats.search_codec(photo, len(data)+1000, 0, lambda *args:None, True)
formats.verify(photo,Image.open(BytesIO(data2)))
assert len(data2)<=len(data)+1000 and stats['backend']=='ImageIO'
for extra in [dict(bit_depth=10), dict(alpha=True), dict(original_orientation=6),
              dict(nclx_profile={'transfer_characteristics':16}), dict(blocked='Unsupported')]:
    test = photo.copy()
    test.format='HEIF'
    test.info.update(extra)
    try:
        formats.inspect(data,test)
    except ValueError:
        pass
    else:
        raise AssertionError(extra)
for malformed in [data[:10], data[:-2], data+codec.box(b'uuid',b'private')]:
    try:
        codec.info(malformed)
    except ValueError:
        pass
    else:
        raise AssertionError('Accepted invalid or unsupported HEIF')
print('HEIC ImageIO grid, odd size, pixels, EXIF, XMP, resize, bounds and safety checks OK')
