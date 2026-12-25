"""Batch-local scheduling. Never move a follower in front of its group's leader."""
from collections import deque
from concurrent.futures import FIRST_COMPLETED, wait
import os

def limits(cfg):
    ram=max(1,cfg.get('memoryGB',8))
    cores=max(1,min(os.cpu_count() or 2,cfg.get('activeCPUs') or 128))
    perf=min(cores,cfg.get('performanceCPUs') or (cores+1)//2)
    # Leave some capacity for the UI and for codecs with their own native threads.
    auto=max(3,min(8,perf+(cores-perf)//2,3 if ram<12 else 6 if ram<24 else 8))
    if cfg.get('thermalPressure'):auto=3
    slots=min(max(3,cores),max(1,min(6,cfg['workers'])) if cfg.get('workers') else auto)
    return slots,min(210,max(72,ram*7))*1_000_000

def weight(fmt,pixels,limit):
    # Some PNGs need a full palette search. Model both bits per pixel and the
    # fixed cost of measuring candidate quality, even on smaller images.
    if fmt=='PNG' and limit and 8*limit<12*pixels:
        return 8*pixels+13_000_000
    return pixels*{'JPEG':6,'HEIF':10,'WEBP':8,'PNG':1}.get(fmt,1)

def dispatch(queue,slots,capacity,submit,pressure=lambda:False):
    # FIFO within each format. Both matching mechanisms are format-local.
    lines={}
    for (mem,cost,fmt),job in queue:
        key=fmt if cost else 'copy'
        lines.setdefault(key,deque()).append((mem,cost,job))
    running={}
    live=heif=0
    while lines or running:
        while lines and len(running)<slots:
            stressed=pressure()
            if stressed and running:break
            # Keep a heavy HEVC encoder busy alongside single-threaded work.
            # Fill all lanes when there is only HEIC left.
            eligible=[k for k,q in lines.items() if not running or live+q[0][0]<=capacity]
            if not eligible:break
            if 'HEIF' in eligible and not heif:key='HEIF'
            else:
                if 'HEIF' in eligible and heif>=max(1,slots//3) and any(k not in ('HEIF','copy') for k in eligible):
                    eligible.remove('HEIF')
                if ('PNG' in eligible and sum(k=='PNG' for _,k in running.values())>=max(1,slots//2)
                        and any(k not in ('PNG','copy') for k in eligible)):
                    eligible.remove('PNG')
                key=max(eligible,key=lambda k:lines[k][0][1])
            mem,cost,job=lines[key].popleft()
            if not lines[key]:del lines[key]
            future=submit(key,job)
            running[future]=(mem,key)
            live+=mem
            heif+=key=='HEIF'
        done,_=wait(running,return_when=FIRST_COMPLETED)
        for f in done:
            f.result()
            mem,key=running.pop(f)
            live-=mem
            heif-=key=='HEIF'
