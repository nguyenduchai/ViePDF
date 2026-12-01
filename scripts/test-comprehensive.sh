#!/bin/bash
set -euo pipefail
project_root=$(cd "$(dirname "$0")/.." && pwd)
cd "$project_root"
test_root=$(mktemp -d /tmp/mopdf-tester.XXXXXX)
export MOPDF_DATA_DIRECTORY="$test_root"
sources=()
while IFS= read -r source; do sources+=("$source"); done < <(rg --files ViePDF/Sources -g '*.swift' | sort | rg -v '/MoPDFApp.swift$')
swiftc -j 4 -swift-version 6 -D DEBUG -parse-as-library "${sources[@]}" tests/WorkingCopyTestSupport.swift tests/ComprehensiveQA.swift -o "$test_root/comprehensive-qa"
"$test_root/comprehensive-qa"
