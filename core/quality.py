"""Small native-scale samples for hints. They never relax byte or metadata checks."""
from PIL import Image,ImageChops
import math

def sample(im):
    pixels=[]
    hard=flat=total=0
    side=min(80,*im.size)
    for u in (.1,.5,.9):
        for v in (.1,.5,.9):
            x,y=round((im.width-side)*u),round((im.height-side)*v)
            tile=im.crop((x,y,x+side,y+side)).convert('RGB')
            pixels.extend(tile.resize((3,3),Image.Resampling.BOX).tobytes())
            grey=tile.convert('L')
            for dx,dy in ((1,0),(0,1)):
                hist=ImageChops.difference(grey,ImageChops.offset(grey,dx,dy)).histogram()
                flat+=sum(hist[:4]);hard+=sum(hist[65:]);total+=side*side
    return dict(flat=flat/total,hard=hard/total,pixels=pixels,text=flat>.57*total and hard>.012*total)

def compatible(a,b):
    if a['text']!=b['text'] or abs(a['hard']-b['hard'])>.04 or abs(a['flat']-b['flat'])>.25:return False
    return math.dist(a['pixels'],b['pixels'])<=42*math.sqrt(len(a['pixels']))

def category(reason,im,data):
    if not im or data is None:return None
    if im.format=='PNG' and len(data)>24 and data[24]>8:return '高位深 PNG'
    if im.format=='HEIF':
        info=im.info
        if '高位深' in str(info.get('blocked','')):return '高位深 HEIC'
        if b'auxC' in data and not any(x in data for x in (b'GainMap',b'hdrgm:',b'hdrgainmap')):return '深度图或辅助图层'
        if info.get('depth_images'):return '深度图'
        if (info.get('nclx_profile') or {}).get('transfer_characteristics') in (16,18) or any(x in data for x in (b'GainMap',b'hdrgm:')):return 'HDR / 增益图'
        if info.get('bit_depth',8)>8:return '高位深 HEIC'
        if info.get('aux'):return '辅助图层'
    if '方向' in reason or '旋转标记' in reason:return '特殊方向'
    if 'HDR' in reason:return 'HDR / 动态数据'
