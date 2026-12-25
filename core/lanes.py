"""Reusable interpreter per lane for codecs that hold the Python interpreter lock."""
import json,sys,subprocess,threading,os
from pathlib import Path
from PIL import Image
import sequences

def wire(signature):
    if signature is None:return None
    key,budget,img,flat,edges,known=signature
    return [key,budget,img.mode,img.tobytes().hex(),flat,edges,known]

def unpack(payload):
    if payload is None:return None
    key,budget,mode,pixels,flat,edges,known=payload
    return key,budget,Image.frombytes(mode,(32,32),bytes.fromhex(pixels)),flat,edges,known

def write(stream,value):
    print(json.dumps(value,ensure_ascii=True),file=stream,flush=True)

class Link:
    def __init__(self,named):
        self.named=named
    def plan_for(self,i,im,cap,meta,position,sample=None):
        write(sys.stdout,dict(op='plan'))
        recipe=json.loads(sys.stdin.readline())
        if recipe is None:
            recipe=sequences.choose(im,cap,meta,position,sample)
            write(sys.stdout,dict(op='publish',recipe=recipe))
        return recipe
    def match(self,i,signature,position,progress):
        write(sys.stdout,dict(op='match',signature=wire(signature)))
        return json.loads(sys.stdin.readline())
    def finish(self,i,result):
        write(sys.stdout,dict(op='done',result=result))

def serve(root,solve):
    for line in sys.stdin:
        j,opts,kind,parallel=json.loads(line)
        solve(j,opts,root,Link(kind=='series') if kind else None,parallel)
        if not kind:write(sys.stdout,dict(op='done',result=None))

class Pool:
    def __init__(self,root,send):
        self.root=root
        self.send=send
        self.local=threading.local()
        self.children=[]

    def worker(self):
        p=getattr(self.local,'process',None)
        if p is None or p.poll() is not None:
            p=subprocess.Popen([sys.executable,'-IB',str(Path(__file__).with_name('jobs.py')),str(self.root),'--lane'],
                               stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True,encoding='utf-8')
            self.local.process=p
            self.children.append(p)
        return p

    def run(self,j,opts,group,parallel):
        i=j['id']
        kind='series' if isinstance(group,sequences.Sequence) else 'visual' if group else ''
        result=None
        final=None
        p=None
        try:
            p=self.worker()
            write(p.stdin,[j,opts,kind,parallel])
            for line in p.stdout:
                event=json.loads(line)
                op=event.get('op')
                if op=='done':
                    result=event['result']
                    break
                if op=='plan':
                    write(p.stdin,group.request(i))
                elif op=='publish':
                    group.publish(i,event['recipe'])
                elif op=='match':
                    def progress(stage,percent):self.send(id=i,stage=stage,percent=percent)
                    hint=group.match(i,unpack(event['signature']),j['position'],progress)
                    write(p.stdin,hint)
                elif 'kind' in event:final=event
                else:self.send(**event)
        except Exception:
            if p and p.poll() is None:p.terminate();p.wait()
        finally:
            if group:group.finish(i,result)
        if final:self.send(**final)
        else:self.send(id=i,kind='error',reason='此照片的编码进程中断，请单独重试')

    def close(self):
        for p in self.children:
            try:p.stdin.close()
            except OSError:pass
        for p in self.children:
            p.wait()
            p.stdout.close()
