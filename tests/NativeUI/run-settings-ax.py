#!/usr/bin/env python3
"""Authorized public macOS AX/CGEvent smoke checks, separate from XCTest results.
Run against the disposable review app or an installed app with backed-up QA prefs.
No document editing, system preference writes, printing or external messaging.
"""
from pathlib import Path
import json,subprocess,sys,time,hashlib,re
ROOT=Path(__file__).resolve().parents[2];E=ROOT/'docs/evidence/native';E.mkdir(parents=True,exist_ok=True)
installed='--installed' in sys.argv
bundle='com.local.mopdf' if installed else 'com.local.mopdf.settings43.review'
app=Path('/Applications/ViePDF.app') if installed else Path.home()/'Library/Developer/VioPDFBuilds/settings43-review.app'
tag='installed' if installed else 'review'
results=[]
def run(*args):return subprocess.check_output([str(x) for x in args],text=True)
def ax(*args):
 r=run('/tmp/viopdf-settings-ax',bundle,*args);time.sleep(.7);return json.loads(r) if r.strip() else None
def tree(name=None):
 j=ax('dump')
 if name:(E/f'ax-{tag}-{name}.json').write_text(json.dumps(j,ensure_ascii=False,indent=2)+'\n')
 return j
def flat(j):
 yield j
 for c in j.get('children',[]):yield from flat(c)
def nodes():return list(flat(tree()))
def find(identifier):return next((n for n in nodes() if n.get('AXIdentifier')==identifier),None)
def check(name,condition):
 results.append({'case':name,'passed':bool(condition)})
 print(('PASS ' if condition else 'FAIL ')+name,flush=True)
 if not condition:raise AssertionError(name)
def choose(identifier,value):ax('choose',identifier,value);check(f'{identifier} = {value}',find(identifier).get('AXValue')==value)
def category(name):ax('select-row','settings.category.'+name)
def capture(name):
 rows=json.loads(run('/tmp/viopdf-settings-windows',bundle));w=next(r for r in rows if r.get('kCGWindowName') in ['Cài đặt','Settings'])
 subprocess.run(['/usr/sbin/screencapture','-x','-l'+str(w['kCGWindowNumber']),str(E/f'{tag}-settings-{name}.png')],check=True)
def settings():
 ax('focus');deadline=time.monotonic()+8;menu=None
 while time.monotonic()<deadline:
  menu=next((n for n in nodes() if n['role']=='AXMenuItem' and n.get('AXTitle') in ['Cài đặt…','Settings…']),None)
  if menu:break
  time.sleep(.2)
 if menu is None:raise RuntimeError('Settings menu unavailable after startup settled')
 ax('press',menu['AXTitle'])
def wait_exit():
 for _ in range(50):
  lines=run('ps','-axo','command=').splitlines()
  if not any(x.startswith(str(app/'Contents/MacOS/ViePDF')) for x in lines):return
  time.sleep(.2)
 raise RuntimeError('Normal quit did not finish')
try:
 settings();category('general');choose('settings.language','English')
 check('six English categories',all(find('settings.category.'+k).get('AXValue')==v for k,v in {'general':'General','reading':'Reading & tabs','annotations':'Annotations','ocr':'OCR & export','files':'Files & data','about':'About'}.items()))
 capture('general-en');tree('general-en')
 ax('press','Dark');check('dark appearance selected',any(n.get('AXDescription')=='Dark' and n.get('AXValue')=='1' for n in nodes()))
 capture('dark-en');ax('press','Light');check('light appearance selected',any(n.get('AXDescription')=='Light' and n.get('AXValue')=='1' for n in nodes()))
 category('general');choose('settings.finder-mode','New window');choose('settings.finder-mode','New tab')
 old=find('settings.restore-tabs')['AXValue'];ax('press','settings.restore-tabs');check('restore tabs switch changes',find('settings.restore-tabs')['AXValue']!=old);ax('press','settings.restore-tabs')
 category('reading');choose('settings.zoom','Fit width');choose('settings.page-layout','Two pages');choose('settings.sidebar-mode','Always hide');capture('reading-en');tree('reading-en')
 category('annotations');choose('settings.ink-width','5 pt');choose('settings.text-size','18 pt');check('ink color picker remains available',find('settings.ink-color') is not None);capture('annotations-en');tree('annotations-en')
 category('ocr');tree('ocr-before');choose('settings.ocr-language','English');choose('settings.image-format','JPEG');choose('settings.export-directory','Last used folder');capture('ocr-en')
 category('files');check('backup and maintenance preserved',all(find(i) is not None for i in ['settings.backup-export','settings.backup-import','settings.reset','settings.reindex','settings.autosave']))
 old=find('settings.autosave')['AXValue'];ax('press','settings.autosave');check('autosave switch changes',find('settings.autosave')['AXValue']!=old);ax('press','settings.autosave')
 ax('press','settings.reset');check('reset confirmation appears',any(n.get('AXValue')=='Reset all settings?' or n.get('AXTitle')=='Reset all settings?' for n in nodes()))
 ax('press','Cancel');capture('files-en');tree('files-en')
 category('about');check('About reports build 43',any(n.get('AXValue')=='1.0 (43)' for n in nodes()));capture('about-en')
 category('general');choose('settings.language','Tiếng Việt');check('six Vietnamese categories',all(find('settings.category.'+k).get('AXValue')==v for k,v in {'general':'Chung','reading':'Đọc & tab','annotations':'Chú thích','ocr':'OCR & xuất','files':'Tệp & dữ liệu','about':'Giới thiệu'}.items()))
 capture('general-vi');category('ocr');check('OCR language independent of interface',find('settings.ocr-language')['AXValue'] in ['English','Tiếng Anh']);category('annotations');check('ink width retained across language change',find('settings.ink-width')['AXValue']=='5 pt')
 category('reading');check('reading settings retained across language change',find('settings.zoom')['AXValue']=='Vừa chiều rộng' and find('settings.sidebar-mode')['AXValue']=='Luôn ẩn')
 category('general');choose('settings.language','English');ax('quit');wait_exit()
 subprocess.run(['open','-a',str(app),'--args','-NSQuitAlwaysKeepsWindows','NO'],check=True);time.sleep(1.5);settings();category('general');check('English retained after normal quit and relaunch',find('settings.language')['AXValue']=='English');category('annotations');check('ink and text defaults retained after relaunch',find('settings.ink-width')['AXValue']=='5 pt' and find('settings.text-size')['AXValue']=='18 pt')
 category('general');choose('settings.language','Tiếng Việt');ax('press','Hệ thống');check('appearance restored to System',any(n.get('AXDescription')=='Hệ thống' and n.get('AXValue')=='1' for n in nodes()));ax('quit');wait_exit()
finally:
 (E/f'native-ax-{tag}.json').write_text(json.dumps({'method':'public AX/CGEvent; not XCTest','results':results,'pass':sum(x['passed'] for x in results),'fail':sum(not x['passed'] for x in results),'complete':bool(results and results[-1]['case']=='appearance restored to System')},ensure_ascii=False,indent=2)+'\n')
