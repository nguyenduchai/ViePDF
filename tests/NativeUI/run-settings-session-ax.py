#!/usr/bin/env python3
"""Native fixture-only Finder routing and session restore for settings43 review."""
from pathlib import Path
import subprocess,json,time,hashlib,unicodedata
root=Path(__file__).resolve().parents[2];evidence=root/'docs/evidence/native';bundle='com.local.mopdf.settings43.review';app=Path.home()/'Library/Developer/VioPDFBuilds/settings43-review.app';fixtures=Path.home()/'Library/VQA41/fixtures/tabs';inputs={str(p):hashlib.sha256(p.read_bytes()).hexdigest() for p in fixtures.glob('*.pdf')};results=[];evidence.mkdir(parents=True,exist_ok=True)
def run(*a):return subprocess.check_output([str(x) for x in a],text=True)
def ax(*a):
 s=run('/tmp/viopdf-settings-ax',bundle,*a);time.sleep(.7);return json.loads(s) if s.strip() else None
def flatten(n):
 yield n
 for c in n.get('children',[]):yield from flatten(c)
def nodes():return list(flatten(ax('dump')))
def find(i):return next(n for n in nodes() if n.get('AXIdentifier')==i)
def check(name,condition):
 results.append({'case':name,'passed':bool(condition)});print(('PASS ' if condition else 'FAIL ')+name,flush=True)
 if not condition:raise AssertionError(name)
def norm(s):return unicodedata.normalize('NFC',s)
def workspaces():return [n for n in nodes() if n['role']=='AXWindow' and n.get('AXIdentifier','').startswith('workspace-')]
def save(name):j=ax('dump');(evidence/f'ax-session-{name}.json').write_text(json.dumps(j,ensure_ascii=False,indent=2)+'\n')
def stop():
 ax('quit')
 for _ in range(40):
  if not any(s.startswith(str(app/'Contents/MacOS/VioPDF')) for s in run('ps','-axo','command=').splitlines()):return
  time.sleep(.2)
 raise RuntimeError('Normal quit failed')
def launch(*files):subprocess.run(['open','-a',str(app),*[str(x) for x in files]],check=True);time.sleep(2)
def wait_windows(count):
 deadline=time.monotonic()+10
 while time.monotonic()<deadline:
  if len(workspaces())==count:return True
  time.sleep(.3)
 return False
try:
 # Previous tabs now come back even on a Finder launch: start from no saved session.
 (Path.home()/'Library/Containers'/bundle/'Data/Library/Application Support/VioPDF-QA/reading-session.json').unlink(missing_ok=True)
 subprocess.run(['/usr/bin/defaults','write',str(Path.home()/'Library/Containers'/bundle/'Data/Library/Preferences'/bundle),'defaultZoom','-int','-1'],check=True)
 launch(fixtures/'01 Hồ sơ A.pdf');check('cold external open creates one document workspace',wait_windows(1))
 ns=nodes();label=next(n['AXTitle'] for n in ns if n['role']=='AXMenuItem' and n.get('AXTitle') in ['Settings…','Cài đặt…'])
 check('the New Window command is gone (one window, build 56)',not any(n['role']=='AXMenuItem' and n.get('AXTitle') in ['Cửa sổ mới','New Window'] for n in ns))
 ax('press',label);ax('select-row','settings.category.general');ax('choose','settings.language','Tiếng Việt')
 if find('settings.restore-tabs')['AXValue']=='0':ax('press','settings.restore-tabs')
 check('Settings no longer offers opening PDFs in a new window',not any(n.get('AXIdentifier')=='settings.finder-mode' for n in nodes()))
 ax('select-row','settings.category.reading');ax('choose','settings.page-layout','Một trang');ax('close-window','com_apple_SwiftUI_Settings_window')
 proof=json.loads(run('/tmp/viopdf-settings-page',bundle,'01 '));check('page navigation commits page 4 via 4→5→4',proof['passed']);(evidence/'native-page-proof.json').write_text(json.dumps(proof,ensure_ascii=False,indent=2)+'\n')
 def tabs():return [norm(n.get('AXDescription','')) for n in nodes() if n['role']=='AXButton' and n.get('AXIdentifier')!='xmark' and norm(n.get('AXDescription','')).endswith('.pdf')]
 launch(fixtures/'02 Hồ sơ B.pdf');time.sleep(1);check('a Finder PDF opens as a tab of the same window',wait_windows(1) and len(set(tabs()))==2);save('two-tabs')
 launch(fixtures/'02 Hồ sơ B.pdf');check('reopening an existing PDF reuses its tab',len(workspaces())==1 and len(set(tabs()))==2)
 ax('press','Cài đặt…');ax('select-row','settings.category.general');ax('choose','settings.language','English')
 check('English switch preserves both open documents',len(workspaces())==1 and all(any(t.startswith(name) for t in tabs()) for name in ['01 Hồ sơ A.pdf','02 Hồ sơ B.pdf']))
 ax('choose','settings.language','Tiếng Việt');check('Vietnamese switch keeps the single window',len(workspaces())==1);ax('close-window','com_apple_SwiftUI_Settings_window')
 launch(fixtures/'01 Hồ sơ A.pdf');time.sleep(1)
 save('before-quit');stop()
 session=Path.home()/'Library/Containers'/bundle/'Data/Library/Application Support/VioPDF-QA/reading-session.json'
 j=json.loads(session.read_text());check('normal Quit saves one window with both tabs',len(j)==1 and len(j[0]['documents'])==2)
 check('saved reading positions include page 4',3 in [d['page'] for w in j for d in w['documents']])
 launch();check('relaunch restores one window',wait_windows(1));time.sleep(1);save('restored');values=[n.get('AXValue') for n in nodes() if n['role']=='AXTextField'];check('restored page is shown as 4', '4' in values)
 names=tabs()+[norm(n.get('AXTitle','')) for n in nodes() if n['role']=='AXWindow'];check('restored tabs retain both Unicode filenames',any(s.startswith('01 Hồ sơ A.pdf') for s in names) and any(s.startswith('02 Hồ sơ B.pdf') for s in names))
 stop();launch(fixtures/'03 Biên bản làm việc.pdf');time.sleep(2)
 check('opening a PDF from Finder at launch also restores the previous tabs and selects the new one',wait_windows(1) and all(any(t.startswith(n) for t in tabs()) for n in ['01 Hồ sơ A.pdf','02 Hồ sơ B.pdf','03 Biên bản làm việc.pdf']) and any(norm(n.get('AXTitle','')).startswith('03 ') for n in nodes() if n['role']=='AXWindow'))
 ax('press','Cài đặt…');ax('select-row','settings.category.general');ax('press','settings.restore-tabs');check('disabling restore clears reading session',not session.exists());ax('close-window','com_apple_SwiftUI_Settings_window')
 launch(fixtures/'03 Biên bản làm việc.pdf');time.sleep(1);check('a third PDF becomes a third tab in the same window',len(workspaces())==1 and len(set(tabs()))>=3);save('new-tab');stop()
finally:
 changed=[p for p,h in inputs.items() if hashlib.sha256(Path(p).read_bytes()).hexdigest()!=h]
 (evidence/'native-ax-session.json').write_text(json.dumps({'method':'public AX and Launch Services; not XCTest','results':results,'pass':sum(r['passed'] for r in results),'fail':sum(not r['passed'] for r in results),'complete':len(results)==16 and not changed,'fixtureFiles':len(inputs),'changedInputs':changed},ensure_ascii=False,indent=2)+'\n')
