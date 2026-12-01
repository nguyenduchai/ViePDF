#!/bin/bash
set -euo pipefail
project_root=$(cd "$(dirname "$0")/.." && pwd)
cd "$project_root"
test_root=$(mktemp -d /tmp/viopdf-advanced.XXXXXX)
export MOPDF_DATA_DIRECTORY="$test_root"
sources=()
while IFS= read -r source; do sources+=("$source"); done < <(rg --files ViePDF/Sources -g '*.swift' | sort | rg -v '/MoPDFApp.swift$')
swiftc -j 4 -swift-version 6 -D DEBUG -parse-as-library "${sources[@]}" tests/WorkingCopyTestSupport.swift tests/AdvancedPDFQA.swift -o "$test_root/advanced-qa"
"$test_root/advanced-qa"
printf 'Evidence: %s\n' "$test_root"
