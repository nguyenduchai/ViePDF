#!/usr/bin/env python3
"""Create dist/ViePDF-1.0-buildNN-source.zip: top folder + SOURCE_MANIFEST.json (sha256/bytes/mode).
Usage: python3 scripts/make-source-zip.py NN
Raw XCTest bundles (*.xcresult) and __pycache__ under docs/evidence are excluded."""
import hashlib, json, shutil, subprocess, sys, tempfile
from pathlib import Path
root = Path(__file__).resolve().parents[1]; build = sys.argv[1]
name = f'ViePDF-1.0-build{build}-source'; out = root / 'dist' / f'{name}.zip'
if out.exists(): sys.exit(f'{out} already exists; keep the published package or remove it deliberately')
include = ['README.md', 'AGENTS.md', 'ARCHITECTURE.md', 'RELEASE.md', 'TESTPLAN.md', '.gitignore', 'ViePDF', 'ViePDF.xcodeproj/project.pbxproj', 'docs', 'scripts', 'tests']
skip = {'.DS_Store', '__pycache__', 'xcuserdata'}
files = []
for item in include:
    path = root / item
    if path.is_file(): files.append(path); continue
    files += [p for p in sorted(path.rglob('*')) if p.is_file() and not any(part in skip or part.endswith('.xcresult') for part in p.relative_to(root).parts)]
staging = Path(tempfile.mkdtemp()); top = staging / name; manifest = {}
for p in files:
    rel = p.relative_to(root); dest = top / rel; dest.parent.mkdir(parents=True, exist_ok=True); shutil.copy2(p, dest)
    data = p.read_bytes(); manifest[str(rel)] = {'sha256': hashlib.sha256(data).hexdigest(), 'bytes': len(data), 'mode': p.stat().st_mode & 0o777}
(top / 'SOURCE_MANIFEST.json').write_text(json.dumps(manifest, ensure_ascii=False, indent=2, sort_keys=True) + '\n')
subprocess.run(['zip', '-q', '-r', '-X', str(out), name], cwd=staging, check=True); shutil.rmtree(staging)
print(out, len(manifest), 'files')
