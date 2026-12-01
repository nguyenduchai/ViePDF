#!/usr/bin/env python3
"""Independent AcroForm and OCR validation of test-pro fixtures (build 56: comparison and
numbering were removed, so their report and renders are no longer checked).
Run with a Python environment providing pypdf: verify-pro-pdfs.py FIXTURE_ROOT OUTPUT.json
"""
import json
import pathlib
import sys
import re
import subprocess
import tempfile
from pypdf import PdfReader

fixtures = pathlib.Path(sys.argv[1])
results = []
for name in ['Forms.pdf', 'Encrypted-forms.pdf']:
    reader = PdfReader(fixtures / name)
    if reader.is_encrypted:
        assert reader.decrypt('secret')
    fields = reader.get_fields() or {}
    assert set(fields) == {'FullName', 'checkboxField', 'radioField', 'dropdownField'}
    assert fields['FullName']['/V'] == 'Nguyễn Đức Hải'
    assert fields['dropdownField']['/V'] == 'Mục 2'
    assert fields['checkboxField']['/V'] == '/Yes'
    assert fields['radioField']['/V'] == '/B'
    kids = fields['radioField']['/Kids']
    assert len(kids) == 2
    states = [kid.get_object()['/AS'] for kid in kids]
    assert states.count('/B') == 1 and states.count('/Off') == 1
    widgets = [a.get_object() for page in reader.pages for a in page.get('/Annots', [])
               if a.get_object().get('/Subtype') == '/Widget']
    assert len(widgets) == 5
    for kid in kids:
        widget = kid.get_object()
        assert widget['/Parent']['/T'] == 'radioField'
        assert widget['/AS'] in widget['/AP']['/N']
        assert widget['/AP']['/N'][widget['/AS']].get_data()
    assert all(a.get('/AP', {}).get('/N') for a in widgets)
    assert reader.pages[0]['/Tabs'] == '/A'
    results.append({'file': name, 'status': 'PASS', 'canonicalFieldCount': len(fields),
                    'widgetCount': len(widgets), 'radioStates': [str(x) for x in states],
                    'values': {k: str(v.get('/V')) for k, v in fields.items()},
                    'parentKidsAndAppearance': 'PASS', 'tabOrder': 'A'})
scan = PdfReader(fixtures / 'Scan.pdf')
ocr = PdfReader(fixtures / 'Searchable.pdf')
assert not (scan.pages[0].extract_text() or '').strip()
assert 'ENGLISH OCR SAMPLE' in ocr.pages[0].extract_text()
assert scan.pages[0].mediabox == ocr.pages[0].mediabox
results.append({'file': 'Searchable.pdf', 'status': 'PASS', 'storedSearchableText': 'ENGLISH OCR SAMPLE',
                'originalScanHasNoStoredText': True, 'mediaBoxPreserved': True})
with tempfile.TemporaryDirectory(prefix='viopdf-independent-') as directory:
    for name in ['Forms.pdf', 'Encrypted-forms.pdf', 'Editable-image.pdf']:
        command = ['pdftoppm', '-f', '1', '-singlefile', '-scale-to', '500', '-png']
        if name == 'Encrypted-forms.pdf':
            command += ['-upw', 'secret']
        command += [str(fixtures / name), str(pathlib.Path(directory) / name)]
        render = subprocess.run(command, check=True, capture_output=True, text=True)
        assert not re.search(r'Syntax (?:Error|Warning)', render.stderr), f'{name}: {render.stderr}'
        results.append({'file': name, 'status': 'PASS', 'renderer': 'Poppler', 'syntaxDiagnostics': 0})
output = pathlib.Path(sys.argv[2])
output.write_text(json.dumps({'readers': ['pypdf', 'Poppler'], 'passed': len(results), 'failed': 0, 'results': results},
                             ensure_ascii=False, indent=2) + '\n')
print(f'Independent PDF validation: {len(results)} PASS / 0 FAIL')
