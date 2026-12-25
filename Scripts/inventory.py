"""Archive package notices and enumerate actually shipped shared libraries."""
from pathlib import Path
import sys,hashlib
root=Path(sys.argv[1])
with (root/'ThirdPartyInventory.tsv').open('w',encoding='utf-8') as f:
    print('path','bytes','sha256',sep='\t',file=f)
    for p in sorted(root.rglob('*')):
        if p.is_file() and (p.suffix in ('.so','.dylib') or 'Licenses' in p.parts or 'LICENSE' in p.name or p.name=='python3.12'):
            print(p.relative_to(root),p.stat().st_size,hashlib.sha256(p.read_bytes()).hexdigest(),sep='\t',file=f)
