"""Build 58: tab restore after ⌘Q, closed window, Dock reopen and forced quit (review build, fixtures only).
Usage: python3 run-restore-scenarios.py <folder with review.app and viopdf-settings-ax>"""
import json,subprocess,sys,time,unicodedata
from pathlib import Path
N=Path(sys.argv[1]);B='com.local.mopdf.build44.review';APP=N/'review.app'
F=Path.home()/'Library/VQA41/fixtures/tabs'
SESSION=Path.home()/'Library/Containers'/B/'Data/Library/Application Support/VioPDF-QA/reading-session.json'
def ax(*a):
    s=subprocess.run([str(N/'viopdf-settings-ax'),B,*a],capture_output=True,text=True).stdout;time.sleep(.6);return json.loads(s) if s.strip() else None
def flat(n):
    if isinstance(n,dict):
        yield n
        for c in n.get('children',[]): yield from flat(c)
    elif isinstance(n,list):
        for c in n: yield from flat(c)
norm=lambda s:unicodedata.normalize('NFC',s or '')
def state():
    ns=list(flat(ax('dump')))
    tabs=[norm(n.get('AXDescription'))[:6] for n in ns if n['role']=='AXButton' and n.get('AXIdentifier')!='xmark' and norm(n.get('AXDescription')).endswith('.pdf')]
    wins=[norm(n.get('AXTitle'))[:6] for n in ns if n['role']=='AXWindow']
    return {'tabs':tabs,'windows':wins}
def running(): return subprocess.run(['pgrep','-f',str(APP)+'/Contents/MacOS'],capture_output=True).returncode==0
def quit():
    subprocess.run(['osascript','-e',f'tell application id "{B}" to quit']);
    for _ in range(20):
        if not running(): return
        time.sleep(.5)
def launch(*files): subprocess.run(['open','-a',str(APP),*map(str,files)]);time.sleep(5)
def sess():
    if not SESSION.exists(): return 'none'
    return [len(w['documents']) for w in json.loads(SESSION.read_text())]
A,Bf,C=F/'01 Hồ sơ A.pdf',F/'02 Hồ sơ B.pdf',F/'03 Biên bản làm việc.pdf'
quit()
def reset(): quit(); SESSION.unlink(missing_ok=True)
print('S1 ⌘Q rồi mở lại'); reset(); launch(A,Bf); print(' trước',state()); quit(); print(' phiên',sess()); launch(); print(' sau',state())
print('S2 đóng cửa sổ (nút đỏ) rồi thoát, mở lại'); reset(); launch(A,Bf); w=[n for n in flat(ax('dump')) if n['role']=='AXWindow'][0]
ax('close-window',w.get('AXIdentifier') or w.get('AXTitle')); time.sleep(1); print(' sau đóng: chạy=',running(),state()); quit(); print(' phiên',sess()); launch(); print(' sau',state())
print('S3 đóng cửa sổ rồi bấm Dock'); reset(); launch(A,Bf); w=[n for n in flat(ax('dump')) if n['role']=='AXWindow'][0]
ax('close-window',w.get('AXIdentifier') or w.get('AXTitle')); time.sleep(1); launch(); print(' sau mở lại',state())
print('S4 tắt đột ngột'); reset(); launch(A); quit(); launch(); launch(Bf,C); print(' trước',state()); subprocess.run(['pkill','-9','-f',str(APP)+'/Contents/MacOS']); time.sleep(2); print(' phiên',sess()); launch(); print(' sau',state())
quit()
