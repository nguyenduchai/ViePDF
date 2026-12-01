#!/usr/bin/env python3
"""Independent PDF readback for next-stages fixtures (build 56 scope).

Build 56 removed original-content editing, outline editing, form rules and
detection, Office export and certificate signing; their artifacts are gone.
Remaining: saved outlines, fields written by older builds, and the cleanup
engine that redaction uses.  Usage: verify-next-artifacts.py FIXTURE_ROOT OUT_DIR
"""
import json,pathlib,sys
from pypdf import PdfReader
root=pathlib.Path(sys.argv[1]);out=pathlib.Path(sys.argv[2]);out.mkdir(parents=True,exist_ok=True)
checks=[]
def check(ok,detail):
 checks.append(dict(id=f'IN{len(checks)+1:03}',passed=bool(ok),detail=detail));print(('PASS' if ok else 'FAIL')+' '+detail)
def pdf(name):return PdfReader(root/name,strict=True)
source=pdf('Original.pdf')
check('SOURCE ORIGINAL SECRET' in source.pages[0].extract_text(),'Original fixture is unchanged')
outline=pdf('Outline.pdf')
check(outline.outline[0]['/Title']=='Chương 1' and outline.outline[1][0]['/Title']=='Mục con','Saved nested outline keeps titles and hierarchy')
check(outline.get_destination_page_number(outline.outline[1][0])==0,'Nested outline targets the actual saved page')
legacy=pdf('Legacy-fields.pdf');fields=legacy.get_fields() or {}
check(len(fields)==5,'Five fields written by older builds survive save')
check(int(fields['A'].get('/Ff',0)) & 2,'Required flag of an older field is kept')
check(int(fields['Total'].get('/Ff',0)) & 1,'Calculated field stays read-only in other readers')
check(fields['Total'].get('/V')=='14.5','Stored calculated value is kept')
total=next(a.get_object() for p in legacy.pages for a in p.get('/Annots',[]) if a.get_object().get('/T')=='Total')
check('/VioPDFFormRule' in total,'Older form rule data stays on the field')
clean=pdf('Clean.pdf');catalog=clean.trailer['/Root']
check(clean.metadata is None,'Metadata is absent from cleaned PDF')
check('/Metadata' not in catalog and '/OpenAction' not in catalog,'XMP reference and open script are absent')
check(not catalog.get('/Names',{}).get('/EmbeddedFiles'),'Embedded attachment name tree is absent')
check('SOURCE ORIGINAL SECRET' in clean.pages[0].extract_text(),'Ordinary cleanup preserves original text')
check(len(pdf('Clean-rules.pdf').get_fields() or {})==5,'Ordinary cleanup retains fillable fields')
raster=pdf('Raster-only.pdf')
check(not raster.pages[0].extract_text().strip(),'Raster cleanup contains no stored text')
check(not raster.get_fields(),'Raster cleanup contains no interactive fields')
check(len(raster.pages[0].images)>0,'Raster cleanup is a new page image')
(out/'independent-results.json').write_text(json.dumps(checks,ensure_ascii=False,indent=2)+'\n')
print(f'RESULT: {sum(c["passed"] for c in checks)} PASS / {sum(not c["passed"] for c in checks)} FAIL')
sys.exit(0 if all(c['passed'] for c in checks) else 1)
