#!/bin/bash
set -euo pipefail
project_root=$(cd "$(dirname "$0")/.." && pwd)
cd "$project_root"
test_root=$(mktemp -d /tmp/viopdf-safety.XXXXXX)
export MOPDF_DATA_DIRECTORY="$test_root"
sources=()
while IFS= read -r source; do sources+=("$source"); done < <(rg --files ViePDF/Sources -g '*.swift' | sort | rg -v '/MoPDFApp.swift$')
swiftc -j 4 -swift-version 6 -D DEBUG -parse-as-library "${sources[@]}" tests/WorkingCopyTestSupport.swift tests/DocumentSafetyQA.swift -o "$test_root/safety-qa"
"$test_root/safety-qa"
# AppKit or an external quit may end a command-line Cocoa test with status 0.
# Require the final artifact as well, so an incomplete run cannot look green.
python3 - "$test_root/safety-fixtures/safety-results.json" <<'PY'
import json, os, pathlib, sys
path = pathlib.Path(sys.argv[1])
expected = 96 if os.environ.get('VIOPDF_SIGNED_FIXTURE') else 95
if not path.is_file():
    sys.exit('FAIL: safety test ended before writing its final results')
results = json.loads(path.read_text())
if len(results) != expected or [r['id'] for r in results] != [f'S{i:03d}' for i in range(1, expected + 1)] or not all(r['passed'] for r in results):
    sys.exit(f'FAIL: expected {expected} consecutive passing safety cases')
print(f'VERIFIED SAFETY ARTIFACT: {expected} PASS / 0 FAIL')
PY
