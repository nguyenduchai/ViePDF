#!/usr/bin/env python3
"""Read-only synthetic PDFs on installed43, after settings checks, before QA state restoration."""
from pathlib import Path
import subprocess,json,time,hashlib,unicodedata
root=Path(__file__).resolve().parents[2];e=root/'docs/evidence/native';bundle='com.local.mopdf';app=Path('/Applications/ViePDF.app');folder=Path.home()/'Library/VQA41/fixtures/tabs';inputs={str(p):hashlib.sha256(p.read_bytes()).hexdigest() for p in folder.glob('*.pdf')};results=[];e.mkdir(parents=True,exist_ok=True)
def ax(*a):
 s=subprocess.check_output(['/tmp/viopdf-settings-ax',bundle,*a],text=True);time.sleep(.6);return json.loads(s) if s.strip() else None
def flat(n):
 yield n
 for c in n.get('children',[]):yield from flat(c)
def state():return ax('dump')
def check(name,c):
 results.append({'case':name,'passed':bool(c)});print(('PASS ' if c else 'FAIL ')+name,flush=True)
 if not c:raise AssertionError(name)
def tabs(j):return [unicodedata.normalize('NFC',n.get('AXDescription','')) for n in flat(j) if n['role']=='AXButton' and not n.get('AXIdentifier')=='xmark' and n.get('AXDescription','').endswith('.pdf')]
def openfiles(*names):subprocess.run(['open','-a',str(app),*[str(folder/n) for n in names]],check=True);time.sleep(2)
try:
 openfiles('01 Hồ sơ A.pdf','02 Hồ sơ B.pdf');j=state();check('installed43 cold-open two PDFs as separate tabs in one window',len([n for n in flat(j) if n['role']=='AXWindow' and n.get('AXIdentifier','').startswith('workspace-')])==1 and set(tabs(j))=={'01 Hồ sơ A.pdf','02 Hồ sơ B.pdf'})
 (e/'ax-installed-two-pdfs.json').write_text(json.dumps(j,ensure_ascii=False,indent=2)+'\n')
 check('PDF reading and sidebar controls are available',any(n.get('AXIdentifier')=='sidebar.left' and n.get('AXEnabled')=='1' for n in flat(j)) and any(n['role']=='AXTextField' for n in flat(j)))
 openfiles('01 Hồ sơ A.pdf');check('reopening an existing PDF keeps two tabs',set(tabs(state()))=={'01 Hồ sơ A.pdf','02 Hồ sơ B.pdf'})
 openfiles('03 Biên bản làm việc.pdf');check('opening another PDF adds a third editable-order tab',set(tabs(state()))=={'01 Hồ sơ A.pdf','02 Hồ sơ B.pdf','03 Biên bản làm việc.pdf'})
 ax('quit')
 for _ in range(30):
  if not any(p.startswith(str(app/'Contents/MacOS/ViePDF')) for p in subprocess.check_output(['ps','-axo','command='],text=True).splitlines()):break
  time.sleep(.2)
 else:raise RuntimeError('Normal Quit did not finish')
finally:
 changed=[p for p,h in inputs.items() if hashlib.sha256(Path(p).read_bytes()).hexdigest()!=h]
 (e/'native-ax-installed-pdfs.json').write_text(json.dumps({'method':'public AX and Launch Services; not XCTest','results':results,'pass':sum(x['passed'] for x in results),'fail':sum(not x['passed'] for x in results),'complete':len(results)==4 and not changed,'fixtureFiles':len(inputs),'changedInputs':changed},ensure_ascii=False,indent=2)+'\n')
