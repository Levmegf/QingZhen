"""Private single-batch worker. No network, source files are read-only."""
from pathlib import Path
import sys,json,zlib,struct,os,threading,concurrent.futures as cf
sys.path.insert(0,str(Path(__file__).resolve().parent))
from engine import *
from PIL import ImageFile
import quality,schedule,png_gpu,formats,geometry,batch,sequences,lanes,time
ImageFile.LOAD_TRUNCATED_IMAGES=False
guard=threading.Lock()
def send(**kw):
    with guard: print(json.dumps(kw,ensure_ascii=True),flush=True)

def pngopt(b,src,cap=0):
    p=8; chunks=[]; stream=[]; ended=False
    check(src.format=='PNG' and not getattr(src,'is_animated',False),'动画或特殊 PNG 暂不处理')
    while p<len(b):
        n=int.from_bytes(b[p:p+4],'big')
        c=b[p+4:p+8]; block=b[p:p+n+12]
        check(len(block)==n+12 and zlib.crc32(block[4:-4])==int.from_bytes(block[-4:],'big'),'PNG 数据校验失败')
        check(c not in (b'acTL',b'fcTL',b'fdAT',b'caBX',b'dSIG'),'动画或带签名 PNG 暂不处理')
        if c==b'IDAT':
            check(not ended,'PNG 数据块顺序异常')
            if not stream: chunks.append(None)
            stream.append(block[8:-4])
        else:
            if stream: ended=True
            chunks.append(block)
        p+=n+12
        if c==b'IEND':break
    check(stream and p==len(b) and c==b'IEND','PNG 附加数据或损坏')
    dec=zlib.decompressobj()
    raw=dec.decompress(b''.join(stream),src.width*src.height*9+src.height*8+1024)
    check(dec.eof and not dec.unused_data,'PNG 图像数据异常')
    compact=None
    if cap and len(raw)>=500000:
        compact=png_gpu.deflate(raw,4,mem=8,strategy=0,maximum=cap)
        if compact and len(compact)+sum(len(v) for v in chunks if v)+20>cap:compact=None
    if not compact:compact=zlib.compress(raw,4 if cap else 9)
    block=b'IDAT'+compact
    chunks[chunks.index(None)]=struct.pack('>I',len(compact))+block+struct.pack('>I',zlib.crc32(block))
    result=b[:8]+b''.join(chunks)
    if len(result)>=len(b):return b
    if cap and len(result)>cap:return result  # Intermediate only. All selected lossless frames are verified.
    # solve() independently decodes and compares every selected lossless result.
    return result

def solve(job,options,root,group=None,parallel=False):
    i=job['id']; fields={}
    gpu_start=png_gpu.count()
    publish=None
    metrics=None
    named=getattr(group,"named",False)
    plan=sample=im=None;data=None
    def getplan():
        progress('按文件名分组',16)
        return group.plan_for(i,im,cap,fields['meta'],job['position'],sample)
    last=0
    progress_lock=threading.Lock()
    def progress(text,n):
        nonlocal last
        with progress_lock:
            last=max(last,min(99,n))
            send(id=i,stage=text,percent=last)
    try:
        progress('检查图片',4)
        path=Path(job['path'])
        check(path.stat().st_size<=180_000_000,'文件超过 180 MB 处理上限')
        data=path.read_bytes()
        check(len(data)==job['size'],'原文件已改变，请移除后重新导入')
        im=Image.open(BytesIO(data))
        check(im.width*im.height<=65000000,'图片超过 6500 万像素处理上限')
        fmt=formats.TYPES.get(path.suffix.lower())
        check(fmt and im.format==fmt,'格式与扩展名不符')
        check(getattr(im,'n_frames',1)==1,'动画或多帧图片无法安全压缩')
        png=fmt=='PNG'
        fields.update(width=im.width,height=im.height)
        g=job.get('geometry')
        check(g is None or options.get('mode')!='lossless','无损优化无法同时裁剪或缩放')
        unmatched=False
        if options.get('mode')=='bands':
            hits=[r for r in options['bands'] if r['minInclusive']<=len(data)<r.get('maxExclusive',float('inf'))]
            check(len(hits)<=1,'分档区间重叠')
            matched=hits[0]['cap'] if hits else 0
            check(job['cap']==matched and (not hits or matched>0),'区间与目标上限不匹配')
            unmatched=not hits
            cap=matched or (180000000 if g else len(data))
        elif options.get('mode')=='automatic':
            cap=job['cap']
            check(cap in (1_000_000,5_000_000,10_000_000),'自动档位异常，请重新导入照片')
        else:cap=options['cap']
        fields['cap']=None if unmatched else cap
        low=options.get('min',0)
        fast=bool(cap and not options.get('fullSearch',False) and not low)
        if options.get('w'):
            dims=tuple(g[-2:]) if g else im.size
            check(dims==(options['w'],options['h']),f'输出为 {dims[0]} × {dims[1]}，尺寸不符合要求。请在裁剪与尺寸中调整。')
            check(g is not None or im.getexif().get(274,1)==1 and im.info.get('original_orientation') in (None,1),'原图含方向标记，请核实方向与尺寸')
        check(g is not None or len(data)>=low,'原文件小于指定下限，未填充无效数据')
        parts=None
        if fmt=='JPEG':
            parts=metadata(data)
            fields['meta']=len(parts)
            check(g or not cap or len(parts)<cap,f'仅元数据就占 {len(parts):,} 字节，已超过可用空间。请调高上限。')
        else: fields['meta']=sum(len(im.info.get(k) or b'') for k in formats.KEYS)
        im.load()
        guard=options.get('sampleGuard',False)
        if named and guard and not g:sample=quality.sample(im)
        if named and not g and im.mode in ('RGB','RGBA','L','LA'):
            plan=getplan()
        kind='copy'; chosen=data
        if g:
            data,im,chosen,kind,parts=geometry.apply(data,im,g,parts,cap,low,fast,fields,progress,
                                                      job.get('turns',0),job.get('angle',0))
        elif not cap or len(data)>cap:
            progress('无损优化',12)
            if png:
                if fast:
                    candidate=pngopt(data,im,cap)
                    if len(candidate)<=cap:chosen=candidate
                    else:
                        # Fast re-filtering avoids a full level-9 deflate on easy targets.
                        variant=formats.refilter(candidate,im,level=4)
                        if len(variant)<=cap:chosen=variant
                        else:
                            if len(variant)>cap*1.45 and formats.simple(data,im):
                                chosen=variant
                            else:chosen=formats.refilter(pngopt(data,im),im)
                            del candidate,variant
                else:chosen=formats.refilter(pngopt(data,im),im)
            elif fmt=='WEBP':
                formats.inspect(data,im)
                temp=formats.webp_lossless(im,cap if fast else 0)
                if len(temp)<len(data):
                    out=Image.open(BytesIO(temp));out.load()
                    formats.verify(im,out)
                    if out.mode==im.mode and out.tobytes()==im.tobytes():chosen=temp
            elif fmt=='HEIF':
                if cap:formats.inspect(data,im)
            else:
                check(im.mode in ('RGB','L'),'该色彩模式暂不支持优化')
                if im.mode=='RGB': chosen=lossless(data,im,parts,cap if fast else 0)
                else:
                    variants=[data]
                    for pg in (False,True):
                        temp=reattach(jpeg_transform.transform(data, pg),parts)
                        out=Image.open(BytesIO(temp))
                        if out.mode==im.mode and out.size==im.size and out.tobytes()==im.tobytes() and metadata(temp)==parts:
                            variants.append(temp)
                    chosen=min(variants,key=len)
            if len(chosen)<len(data):kind='lossless'
            if not cap or len(chosen)<=cap:fields['losslessSize']=len(chosen)
        if cap and (chosen is None or len(chosen)>cap or len(chosen)<low):
            if fmt in ('PNG','JPEG'):check(min(im.size)>=8,'短边不足 8 像素，请放宽上限。')
            if fmt=='JPEG':check(im.mode=='RGB','灰度图仅做无损优化，无法满足区间')
            recipe=None
            attempted=[]
            fields.update(matchMode='filename' if named else 'visual' if group else 'independent',
                          reused=False,reuseFallback=False,attempted=attempted)
            if fast and (not named or guard):
                sample=sample or quality.sample(im)
                if sample['text']:fields.update(contentType='text')
            if named:
                recipe=plan or getplan()
                fields['groupIndex']=recipe['index']
                if guard and job['position']!=recipe['index'] and (not recipe.get('sample') or
                       not quality.compatible(sample,recipe['sample'])):
                    fields.update(reuseFallback=True,fallbackReason='画面抽检差异较大，已独立匹配')
                    recipe=None
                elif not guard and quality.sample(im)['text']:
                    fields.update(contentType='text')
            elif group is not None:
                progress('比对相似照片',18)
                try:signature=batch.fingerprint(im,cap-fields['meta'])
                except Exception:signature=None  # Matching is optional, never bypass normal checks.
                recipe=group.match(i,signature,job['position'],progress)
            def tick(m):
                attempted.append(m)
                progress('匹配方案 '+str(len(attempted)) if fast else '比较方案 %d / %d'%(len(attempted),len(METHODS)),22+9*(len(attempted)-1))
            def search_frame(hint):
                if fmt=='JPEG':
                    return select(candidates(im,parts,cap,minimum=low,progress=tick if not hint else None,
                        fast=fast,parallel=parallel and not hint and im.width*im.height<=10_000_000,recipe=hint))
                if not hint:attempted.append({'PNG':'PNG','HEIF':'HEVC','WEBP':'WebP'}[fmt])
                if png:return formats.search_png(data,im,cap,low,progress,fast,hint)
                return formats.search_codec(im,cap,low,progress,fast,hint['q'] if hint else None)
            best=None
            if named and recipe:
                progress('按组压缩',26)
                attempted.append(recipe['engine'])
                start=time.monotonic_ns()
                cpu=time.thread_time_ns()
                try:best=sequences.compress(im,data,parts,cap,recipe,progress)
                except (ValueError,RuntimeError,OSError):best=None
                if options.get('trace'):
                    fields.update(encodeStart=start,encodeEnd=time.monotonic_ns(),cpuTime=time.thread_time_ns()-cpu,lane=os.getpid())
                if best:
                    fields.update(matchMode='filename',groupIndex=recipe['index'])
                    if job['position']!=recipe['index']:
                        fields.update(reused=True,referenceIndex=recipe['index'])
                else:
                    fields['reuseFallback']=True
                    progress('重新匹配方案',28)
            elif recipe:
                progress('复用相似方案',24)
                attempted.append(recipe['engine'])
                try:
                    trial=search_frame(recipe)
                    if batch.acceptable(trial,recipe,cap):
                        best=trial
                        fields.update(reused=True,referenceIndex=recipe['index'])
                except (OSError,ValueError,RuntimeError):pass
                if best is None:
                    fields['reuseFallback']=True
                    progress('重新匹配方案',28)
            if best is None:best=search_frame(None)
            if fields['reuseFallback']:fields.setdefault('fallbackReason','复用方案未通过，已独立匹配')
            check(best,'保留尺寸和元数据时未找到达标方案。请调高上限或放宽下限。')
            metrics,chosen=best
            fields['method']=metrics['engine']
            if 'backend' in metrics:fields['backend']=metrics['backend']
            if 'mean' in metrics:fields.update(score=round(metrics['mean'],1),worst=round(metrics['worst'],1))
            kind='lossy'
        progress('复核结果',96)
        check((not cap or len(chosen)<=cap) and len(chosen)>=low,'文件体积复核失败')
        if fmt=='JPEG':check(metadata(chosen)==parts,'附加信息发生变化，已拦截')
        out=im if kind=='copy' else Image.open(BytesIO(chosen))
        out.load()
        if fmt!='JPEG' and kind!='copy':formats.verify(im,out)
        if g and im.info.get('exif'):
            check(out.info.get('exif')==im.info['exif'],'EXIF 回读不一致')
            tags=out.getexif().get_ifd(34665)
            check((tags.get(40962),tags.get(40963))==out.size,'EXIF 像素尺寸复核失败')
        check(out.size==im.size and (out.mode==im.mode or (png and out.mode=='P')),'尺寸或色彩模式已改变')
        if kind in ('lossless','edited'):
            # Bound temporary memory when checking large PNGs.
            for y in range(0,im.height,512):
                box=(0,y,im.width,min(im.height,y+512))
                pixels=out.crop(box)
                if pixels.mode!=im.mode:pixels=pixels.convert(im.mode)
                check(im.crop(box).tobytes()==pixels.tobytes(),'无损校验未通过')
        dest=root/i
        with dest.open('xb') as f:f.write(chosen)
        check(dest.read_bytes()==chosen,'临时结果回读失败')
        if metrics and group is not None:
            fields['batchIndex']=job['position']
            publish=dict(metrics,fallback=fields.get('reuseFallback',False),index=job['position'],bytes=len(chosen),reused=fields.get('reused',False))
        gpu_count=png_gpu.count()-gpu_start
        if gpu_count:fields['metalPasses']=gpu_count
        send(id=i,kind=kind,bytes=len(chosen),**fields)
    except Exception as e:
        reason=str(e) if isinstance(e,ValueError) else '文件损坏、无法读取或编码异常，请检查原图与剩余空间'
        category=quality.category(reason,im,data)
        if category:
            fields['category']=category
            reason=category+' · '+reason+'。请保留原件，另用普通 8 位 SDR 副本处理。'
        publish=None
        send(id=i,kind='error',reason=reason,**fields)
    finally:
        if group is not None:group.finish(i,publish)

if __name__=='__main__':
    root=Path(sys.argv[1])
    if '--standby' in sys.argv:
        sys.stdin.buffer.read(1)
        if not (root/'jobs.json').is_file():sys.exit(0)
    if '--lane' in sys.argv:
        lanes.serve(root,solve)
        sys.exit(0)
    cfg=json.loads((root/'jobs.json').read_bytes())
    if cfg.pop('ownProcessGroup',False) and os.getpgrp()!=os.getpid():
        os.setpgid(0,0)
    jobs=cfg.pop('jobs')
    if not cfg.get('metal',True):png_gpu.disable()
    # Reserve whole-worker memory for large frames, schedule expensive tasks first.
    def cost(job):
        try:
            pixels=job.get('pixels')
            fmt=formats.TYPES.get(Path(job['path']).suffix.lower())
            if not pixels:
                with Image.open(job['path']) as im:
                    pixels=im.width*im.height
                    job['pixels']=pixels
                    job['sourceSize']=list(im.size)
            g=job.get('geometry')
            if g:pixels=max(pixels,g[-1]*g[-2])
            limit=job.get('cap',cfg.get('cap',0))
            weight=0 if not g and limit and job['size']<=limit else schedule.weight(fmt,pixels,limit)
            # Account for source + transformed buffers and compressed input, in pixel equivalents.
            memory=max(pixels,job['size']//6)
            if g:memory+=min(pixels,g[-1]*g[-2])
            return (memory,weight,fmt)
        except Exception:return (65000000,0,None)
    if len(jobs)==1:solve(jobs[0],cfg,root,parallel=True)
    else:
        for pos,j in enumerate(jobs,1):j.setdefault('position',pos)
        queue=sorted([(cost(j),j) for j in jobs],key=lambda pair:-pair[0][1])
        named=sequences.split(queue,cfg)
        groups=batch.groups([pair for pair in queue if pair[1]['id'] not in named],cfg)
        groups.update(named)
        workers,capacity=schedule.limits(cfg)
        service=lanes.Pool(root,send)
        try:
            with cf.ThreadPoolExecutor(workers) as pool:
                def submit(key,job):
                    group=groups.pop(job['id'],None)
                    if key in ('JPEG','WEBP'):
                        return pool.submit(service.run,job,cfg,group,False)
                    return pool.submit(solve,job,cfg,root,group)
                schedule.dispatch(queue,workers,capacity,submit,lambda:(root/'pressure').exists())
        finally:
            service.close()
