#!/usr/bin/env python3
"""Run external-app native QA with precreated, disposable export folders."""
from pathlib import Path
import datetime,json,plistlib,re,shutil,subprocess,sys,hashlib
root=Path(__file__).resolve().parents[2]
dd=Path.home()/'Library/Developer/VioPDFBuilds/NativeQA41'
work=Path.home()/'Library/VQA41'
stamp=datetime.datetime.now().strftime('%Y%m%d-%H%M%S')
run=work/('run-'+stamp)
methods=re.findall(r'func (test\w+)\(', (Path(__file__).parent/'VioPDFNativeUITests.swift').read_text())
for name in methods:
 folder=run/name[:6];folder.mkdir(parents=True)
 for image in ['PNG','JPEG']: (folder/image).mkdir()
 if name=='test60BatchAllFourJobs':
  for i in range(4):
   dest=folder/f'job-{i}';dest.mkdir()
   for n in [1,2]:shutil.copy2(work/'fixtures/Scan.pdf',dest/f'Scan-{n}.pdf')
inputs={str(p.relative_to(work)):hashlib.sha256(p.read_bytes()).hexdigest() for p in work.rglob('*.pdf') if p.is_relative_to(run) or p.is_relative_to(work/'fixtures')}
(run/'input-hashes.json').write_text(json.dumps(inputs,ensure_ascii=False,indent=2)+'\n')
original=next((dd/'Build/Products').glob('VioPDFNativeQA_macosx*.xctestrun'))
spec=plistlib.loads(original.read_bytes()); config=spec['VioPDFNativeQA']
config['EnvironmentVariables']['VIOPDF_NATIVE_EXPORT_ROOT']=str(run)
if '--installed' in sys.argv:config['EnvironmentVariables']['VIOPDF_NATIVE_APP']='/Applications/ViePDF.app'
if '--review42' in sys.argv:config['EnvironmentVariables']['VIOPDF_NATIVE_APP']='/Users/admin/Library/Developer/VioPDFBuilds/tabs42-review.app'
if '--review43' in sys.argv:config['EnvironmentVariables']['VIOPDF_NATIVE_APP']='/Users/admin/Library/Developer/VioPDFBuilds/settings43-review.app'
if '--review43' in sys.argv or '--build43' in sys.argv:config['EnvironmentVariables']['VIOPDF_NATIVE_BUILD']='43'
if '--review42' in sys.argv or '--build42' in sys.argv:config['EnvironmentVariables']['VIOPDF_NATIVE_BUILD']='42'
runner=original.with_name('native-run-'+stamp+'.xctestrun');runner.write_bytes(plistlib.dumps(spec))
args=[a for a in sys.argv[1:] if a not in ['--installed','--review42','--build42','--review43','--build43']]
print('NATIVE RUN WORKSPACE:',run,flush=True)
print('NATIVE RUN SPEC:',runner,flush=True)
helper=work/'input-source'
subprocess.run(['xcrun','swiftc',str(Path(__file__).parent/'input-source.swift'),'-o',str(helper)],check=True)
field_helper=work/'set-field'
subprocess.run(['xcrun','swiftc',str(Path(__file__).parent/'set-field.swift'),'-o',str(field_helper)],check=True)
telex_helper=work/'telex-keys'
subprocess.run(['xcrun','swiftc',str(Path(__file__).parent/'telex-keys.swift'),'-o',str(telex_helper)],check=True)
focus_helper=work/'focus-qa'
subprocess.run(['xcrun','swiftc',str(Path(__file__).parent/'focus-qa.swift'),'-o',str(focus_helper)],check=True)
prepare_helper=work/'prepare-drag'
subprocess.run(['xcrun','swiftc',str(Path(__file__).parent/'prepare-drag.swift'),'-o',str(prepare_helper)],check=True)
layout_helper=work/'window-layout'
subprocess.run(['xcrun','swiftc',str(Path(__file__).parent/'window-layout.swift'),'-o',str(layout_helper)],check=True)
page_helper=work/'prepare-page'
subprocess.run(['xcrun','swiftc',str(Path(__file__).parent/'prepare-page.swift'),'-o',str(page_helper)],check=True)
target=config['EnvironmentVariables'].get('VIOPDF_NATIVE_APP','/Users/admin/Library/Developer/VioPDFBuilds/tabs41-review.app')
bundle=plistlib.loads((Path(target)/'Contents/Info.plist').read_bytes())['CFBundleIdentifier']
original_source=None
command=['xcodebuild','test-without-building','-xctestrun',str(runner),'-destination','platform=macOS,arch=arm64']+args
process=subprocess.Popen(command,cwd=root,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True,bufsize=1)
try:
 for line in process.stdout:
  print(line,end='',flush=True)
  if line.startswith('NATIVE PAGE SETUP: '):
   request=json.loads(line.split(': ',1)[1]);flag=Path(request['flag'])
   assert flag.is_relative_to(run) and flag.name.startswith('page-') and request['prefix'] in ['01 ','02 ']
   result=subprocess.run([str(page_helper),bundle,request['prefix']],capture_output=True,text=True)
   print('NATIVE PAGE PROOF: '+result.stdout.strip(),flush=True)
   flag.write_text(result.stdout)
  elif line.startswith('NATIVE WINDOW LAYOUT: '):
   request=json.loads(line.split(': ',1)[1]);flag=Path(request['flag'])
   assert flag.is_relative_to(run) and flag.name.startswith('layout-')
   result=subprocess.run([str(layout_helper),bundle,request['action']]+[str(v) for v in request.get('size',[])],capture_output=True,text=True)
   flag.write_text(result.stdout)
  elif line.startswith('NATIVE EXTERNAL OPEN: '):
   request=json.loads(line.split(': ',1)[1]);flag=Path(request['flag']);paths=[Path(p) for p in request['paths']]
   assert flag.is_relative_to(run) and flag.name.startswith('external-')
   assert paths and all(p.is_relative_to(work/'fixtures') and p.suffix=='.pdf' and p.is_file() for p in paths)
   subprocess.run(['open','-a',target]+[str(p) for p in paths],check=True)
   flag.write_text(json.dumps({'passed':True}))
  elif line.startswith('NATIVE FIXTURE OPEN: '):
   request=json.loads(line.split(': ',1)[1]);flag=Path(request['flag'])
   paths=[Path(p) for p in request['paths']]
   assert flag.is_relative_to(run) and flag.name.startswith('fixture-')
   assert paths and all(p.is_relative_to(work/'fixtures') and p.suffix=='.pdf' and p.is_file() for p in paths)
   subprocess.run(['open','-a',target]+[str(p) for p in paths],check=True)
   result=subprocess.run([str(focus_helper),bundle],capture_output=True,text=True,check=True)
   prepared=subprocess.run([str(prepare_helper),bundle],capture_output=True,text=True)
   print('NATIVE DRAG SETUP: '+prepared.stdout.strip(),flush=True)
   flag.write_text(prepared.stdout)
  elif line.startswith('NATIVE FIELD VALUE: '):
   request=json.loads(line.split(': ',1)[1]);flag=Path(request['flag'])
   assert flag.is_relative_to(run) and flag.name.startswith('field-')
   result=subprocess.run([str(field_helper),request['identifier'],request['text']],capture_output=True,text=True)
   try:payload=json.loads(result.stdout)
   except ValueError:payload={'passed':False,'status':result.returncode,'error':result.stdout+result.stderr}
   flag.write_text(json.dumps(payload))
  elif line.startswith('NATIVE IME READY: '):
   target=Path(line.split(': ',1)[1].strip());assert target==run/'test85'
   original_source=subprocess.check_output([str(helper)],text=True).strip()
   subprocess.run([str(helper),'com.apple.inputmethod.VietnameseIM.VietnameseTelex'],check=True)
   subprocess.run([str(telex_helper)],check=True)
   (target/'ime-selected').write_text('Native Telex selected; raw virtual keys typed; original='+original_source)
  elif line.startswith('NATIVE IME RESTORE: '):
   target=Path(line.split(': ',1)[1].strip());assert target==run/'test85'
   assert original_source
   subprocess.run([str(helper),original_source],check=True)
   (target/'ime-restored').write_text(original_source);original_source=None
 code=process.wait()
except BaseException:
 process.terminate();process.wait(timeout=30);raise
finally:
 if original_source:subprocess.run([str(helper),original_source],check=True)

changed=[name for name,sha in inputs.items() if hashlib.sha256((work/name).read_bytes()).hexdigest()!=sha]
(run/'input-integrity-final.json').write_text(json.dumps({'inputs':len(inputs),'changed':changed},indent=2)+'\n')
assert not changed,changed
sys.exit(code)
