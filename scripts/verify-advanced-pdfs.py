#!/usr/bin/env python3
"""Independent readback/render checks for the OCR fixtures (build 56: batch OCR and
comparison were removed, so encrypted batch output and the visual report are gone)."""
import argparse
import json
import os
import shutil
import subprocess
from pathlib import Path

from PIL import Image, ImageChops
from pypdf import PdfReader

parser = argparse.ArgumentParser()
parser.add_argument('fixtures', type=Path)
parser.add_argument('output', type=Path)
args = parser.parse_args()
args.output.mkdir(parents=True, exist_ok=True)
checks = []

def check(passed, detail):
    item = {'id': f'PDF32-{len(checks)+1:02}', 'passed': bool(passed), 'detail': detail}
    checks.append(item)
    print(f"{'PASS' if passed else 'FAIL'} [{item['id']}] {detail}")

ocr = PdfReader(args.fixtures / 'Searchable-mixed.pdf')
check(len(ocr.pages) == 3, 'OCR preserves all source pages')
check('SEARCHABLE' in ocr.pages[0].extract_text(), 'OCR text is stored and independently extractable')
check((ocr.get_fields() or {}).get('BatchField', {}).get('/V') == 'Nguyễn Đức Hải', 'Canonical AcroForm preserves the Unicode value')
check(len(ocr.trailer['/Root']['/AcroForm']['/Fields']) == 1, 'OCR does not retain duplicate orphan fields from replaced pages')
widgets = [a.get_object() for a in ocr.pages[0].get('/Annots', []) if a.get_object().get('/Subtype') == '/Widget']
actual_ids = {a.idnum for a in ocr.pages[0].get('/Annots', []) if a.get_object().get('/Subtype') == '/Widget'}
check({a.idnum for a in ocr.trailer['/Root']['/AcroForm']['/Fields']} == actual_ids, 'Canonical field refers to the actual page widget')
check(len(widgets) == 1 and widgets[0].get('/V') == 'Nguyễn Đức Hải' and '/AP' in widgets[0], 'Widget value agrees with the canonical field and retains an appearance')
check(ocr.get_destination_page_number(ocr.outline[0]) == 0, 'Outline points to the OCR replacement page')
check(ocr.metadata.title == 'OCR metadata' and ocr.metadata.author == 'VioPDF QA', 'Document metadata survives OCR')
radio = PdfReader(args.fixtures / 'Radio-ocr.pdf')
radio_fields = radio.trailer['/Root']['/AcroForm']['/Fields']
check(len(radio_fields) == 1 and len(radio_fields[0].get_object().get('/Kids', [])) == 2 and radio_fields[0].get_object().get('/V') == '/A', 'OCR preserves a single radio parent and both attached children')
vi = PdfReader(args.fixtures / 'Vietnamese-ocr.pdf')
check('2026' in vi.pages[0].extract_text(), 'Controlled Vietnamese sample has persisted OCR text')

renderer = shutil.which('pdftoppm')
if not renderer:
    raise RuntimeError('pdftoppm is required for independent rendering')

def render(source, name, page=1, password=None):
    prefix = args.output / name
    command = [renderer, '-f', str(page), '-l', str(page), '-singlefile', '-scale-to', '1000', '-png']
    if password:
        command += ['-upw', password]
    env = os.environ.copy()
    config = Path('/opt/homebrew/etc/fonts/fonts.conf')
    if config.exists():
        env['FONTCONFIG_FILE'] = str(config)
        env['FONTCONFIG_PATH'] = str(config.parent)
    run = subprocess.run(command + [str(source), str(prefix)], capture_output=True, text=True, env=env)
    (args.output / (name + '-render.log')).write_text(run.stderr)
    check(run.returncode == 0 and 'Syntax Error' not in run.stderr and 'Syntax Warning' not in run.stderr,
          f'Poppler renders {name} without syntax diagnostics')
    return Image.open(prefix.with_suffix('.png')).convert('RGB')

source_image = render(args.fixtures / 'Mixed.pdf', 'source')
ocr_image = render(args.fixtures / 'Searchable-mixed.pdf', 'ocr')
check(source_image.size == ocr_image.size and ImageChops.difference(source_image, ocr_image).getbbox() is None,
      'Independent source/OCR pixels match exactly, including annotations')
(args.output / 'independent-pdf-validation.json').write_text(json.dumps({'checks': checks}, ensure_ascii=False, indent=2))
print(f"RESULT: {sum(c['passed'] for c in checks)} PASS / {sum(not c['passed'] for c in checks)} FAIL")
if not all(c['passed'] for c in checks):
    raise SystemExit(1)
