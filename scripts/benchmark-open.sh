#!/bin/bash
set -euo pipefail
project_root=$(cd "$(dirname "$0")/.." && pwd)
cd "$project_root"
benchmark_root="${VIOPDF_BENCHMARK_DIRECTORY:-/tmp/viopdf-open-benchmark}"
mkdir -p "$benchmark_root"
export MOPDF_DATA_DIRECTORY="$benchmark_root/data"
sources=()
while IFS= read -r source; do sources+=("$source"); done < <(rg --files ViePDF/Sources -g '*.swift' | sort | rg -v '/MoPDFApp.swift$')
swiftc -j 4 -O -swift-version 6 -D DEBUG -parse-as-library "${sources[@]}" tests/OpenPerformanceBenchmark.swift -o "$benchmark_root/benchmark-${1:-current}"
if [[ ! -f "$benchmark_root/fixtures/Text-1500.pdf" ]]; then
    "$benchmark_root/benchmark-${1:-current}" "$benchmark_root/fixtures" fixtures
fi
"$benchmark_root/benchmark-${1:-current}" "$benchmark_root/fixtures" "${1:-current}" "${2:-$benchmark_root/${1:-current}.json}"
