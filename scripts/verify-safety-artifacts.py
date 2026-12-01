#!/usr/bin/env python3
"""Independent pypdf/Poppler validation of synthetic build-34 safety outputs."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
from pypdf import PdfReader
from PIL import Image, ImageChops


def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("fixtures", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--gui", type=Path)
    parser.add_argument("--gui-record", type=Path, help="Archived record for archived native UI files; does not imply a new UI run")
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    results = []

    def check(ok, label):
        results.append({"id": f"SAFE-PDF-{len(results)+1:02d}", "passed": bool(ok), "description": label})
        print(f"{'PASS' if ok else 'FAIL'} {label}")

    original = PdfReader(args.fixtures / "Share-source.pdf")
    shared = PdfReader(args.fixtures / "Share-redacted.pdf")
    check(len(original.pages) == len(shared.pages) == 2, "Sharing copy preserves both source pages")
    check("SECRET-123" in "".join(p.extract_text() or "" for p in original.pages), "Independent reader confirms hidden text exists in the synthetic source")
    check(any(f.get('/V') == 'SECRET-FORM' for f in (original.get_fields() or {}).values()), "Independent reader confirms source form value")
    check(all(not (p.extract_text() or "").strip() for p in shared.pages), "Sharing copy has no extractable stored text on any page")
    check(not shared.get_fields() and '/AcroForm' not in shared.trailer['/Root'], "Sharing copy has no canonical form tree")
    check(all(not p.get('/Annots') for p in shared.pages), "Sharing copy has no widgets or removable cover annotations")
    root = shared.trailer['/Root']
    check('/Outlines' not in root, "Sharing copy has no outline tree")
    check('/Names' not in root, "Sharing copy has no attachment/name tree")
    check('/OpenAction' not in root and '/AA' not in root, "Sharing copy has no document actions")
    check('/Metadata' not in root and not any('SECRET' in str(v) for v in (shared.metadata or {}).values()), "Sharing copy does not retain source metadata or XMP")
    check(all(p.images for p in shared.pages), "Every sharing page contains a rendered image")
    check(all(tuple(a.mediabox) == tuple(b.mediabox) for a, b in zip(original.pages, shared.pages)), "Sharing page dimensions match the source")
    check(all(b'SECRET' not in p.get_contents().get_data() for p in shared.pages), "Decoded sharing page streams contain no source secret strings")

    records = []
    for path in (args.fixtures.parent / 'DocumentWorkflows').glob('*.json'):
        try:
            record = json.loads(path.read_text())
            if Path(record.get('sourcePath', '')).name == 'Share-source.pdf':
                records.append(record)
        except (ValueError, OSError):
            pass  # Tests deliberately leave a corrupt-record fixture.
    check(bool(records) and all(r['sourceSHA256'] == sha(args.fixtures / 'Share-source.pdf') for r in records), "Persisted source checksum independently matches original bytes")
    # Build 56 stopped recording processing history; records keep only checksums.
    check(bool(records) and all(not r.get('events') for r in records), "Working records add no processing history")

    for name in ('Share-source', 'Share-redacted'):
        rendered = subprocess.run(['pdftoppm', '-r', '96', '-png', str(args.fixtures / (name + '.pdf')), str(args.output / name)], capture_output=True, text=True)
        check(rendered.returncode == 0 and not rendered.stderr.strip(), f"Poppler renders {name} without syntax diagnostics")
        check(len(list(args.output.glob(name + '-*.png'))) == 2, f"Poppler renders every page of {name}")
        shutil.copy2(args.fixtures / (name + '.pdf'), args.output / (name + '.pdf'))

    if args.gui:
        source = args.gui / 'Nguon-QA.pdf'
        working = args.gui / 'Nguon-QA-lam-viec.pdf'
        baseline = (args.output.parent / 'gui/source-before.sha256').read_text().split()[0]
        check(sha(source) == baseline, "Native UI edit/undo/redo/save leaves original checksum unchanged")
        gui_doc = PdfReader(working)
        annotations = [ref.get_object() for p in gui_doc.pages for ref in p.get('/Annots', [])]
        check(any(a.get('/Subtype') == '/FreeText' and a.get('/Contents') == 'Chú thích realtime đã sửa · 34' for a in annotations), "Independent reader finds editable Unicode realtime annotation saved by native UI")
        check(any(f.get('/V') == 'SECRET-FORM' for f in (gui_doc.get_fields() or {}).values()), "Native UI source-protection and edit cycle preserve canonical form value")
        check(len(gui_doc.pages) == 2, "Native UI edit cycle preserves all source pages")
        review_store = Path.home() / 'Library/Containers/com.local.mopdf.scope34.review/Data/Library/Application Support/MoPDF/DocumentWorkflows'
        matching = []
        if args.gui_record:
            record = json.loads(args.gui_record.read_text())
            if Path(record.get('workingPath', '')).name == working.name and record.get('sourceSHA256') == baseline:
                matching.append(record)
        else:
            for path in review_store.glob('*.json'):
                record = json.loads(path.read_text())
                stored_path = Path(record.get('workingPath', ''))
                if stored_path.is_file() and stored_path.samefile(working):
                    matching.append(record)
        check(bool(matching) and matching[0]['workingSHA256'] == sha(working), "Native UI processing record matches saved working bytes")
        if matching:
            (args.output / 'native-processing-record.json').write_text(json.dumps(matching[0], ensure_ascii=False, indent=2))
        shutil.copy2(source, args.output / source.name)
        shutil.copy2(working, args.output / working.name)

    ocr_source_path = args.fixtures / 'OCR-source.pdf'
    ocr_work_path = args.fixtures / 'OCR-working.pdf'
    if ocr_source_path.is_file() and ocr_work_path.is_file():
        ocr_source, ocr_work = PdfReader(ocr_source_path), PdfReader(ocr_work_path)
        check(all(not (p.extract_text() or '').strip() for p in ocr_source.pages), "Original scan used in the intake OCR workflow has no stored text")
        check(any('123' in (p.extract_text() or '') for p in ocr_work.pages), "Independent reader extracts recognized text from the saved OCR working copy")
        check(len(ocr_source.pages) == len(ocr_work.pages) == 2 and all(tuple(a.mediabox) == tuple(b.mediabox) for a, b in zip(ocr_source.pages, ocr_work.pages)), "Intake OCR workflow preserves page count and dimensions")
        render_ok = True
        for name in ('OCR-source', 'OCR-working'):
            rendered = subprocess.run(['pdftoppm', '-r', '96', '-png', str(args.fixtures / (name + '.pdf')), str(args.output / name)], capture_output=True, text=True)
            render_ok = render_ok and rendered.returncode == 0 and not rendered.stderr.strip()
            shutil.copy2(args.fixtures / (name + '.pdf'), args.output / (name + '.pdf'))
        identical = render_ok and all(ImageChops.difference(Image.open(args.output / f'OCR-source-{i}.png').convert('RGB'), Image.open(args.output / f'OCR-working-{i}.png').convert('RGB')).getbbox() is None for i in (1, 2))
        check(identical, "Both saved OCR pages render exactly like the source in Poppler")

    passed = sum(r['passed'] for r in results)
    report = {"pass": passed, "fail": len(results)-passed, "cases": results}
    (args.output / 'results.json').write_text(json.dumps(report, ensure_ascii=False, indent=2))
    print(f"RESULT: {passed} PASS / {len(results)-passed} FAIL")
    raise SystemExit(bool(len(results)-passed))


if __name__ == '__main__':
    main()
