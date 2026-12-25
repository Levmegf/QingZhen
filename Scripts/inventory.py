"""Inventory every resource by relative path. Recheck independently after signing."""
from pathlib import Path
import argparse,hashlib
parser=argparse.ArgumentParser()
parser.add_argument('root',type=Path)
parser.add_argument('--check',action='store_true')
args=parser.parse_args()
root=args.root
inventory=root/'ThirdPartyInventory.tsv'
rows=['path\tbytes\tsha256\n']
for p in sorted(root.rglob('*')):
    if p==inventory:continue
    if p.is_symlink():raise SystemExit('Unexpected symlink: '+str(p))
    if not p.is_file():continue
    rel=p.relative_to(root)
    if any(x.startswith(('turbojpeg.cpython','turbojpeg.dylibs','turbojpeg-0.0.','numpy','scipy','pillow_heif','_pillow_heif','libheif','libde265','libx265','libavif')) for x in rel.parts):
        raise SystemExit('Unexpected dependency: '+str(rel))
    rows.append(f'{rel}\t{p.stat().st_size}\t{hashlib.sha256(p.read_bytes()).hexdigest()}\n')
data=''.join(rows)
if args.check:
    if inventory.read_text()!=data:raise SystemExit('Resource inventory mismatch')
else:inventory.write_text(data)
