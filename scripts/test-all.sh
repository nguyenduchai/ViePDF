#!/bin/bash
set -euo pipefail
project_root=$(cd "$(dirname "$0")/.." && pwd)
cd "$project_root"
./scripts/test-workspace.sh
./scripts/test-comprehensive.sh
./scripts/test-pages.sh
./scripts/test-pro.sh
./scripts/test-advanced.sh
./scripts/test-next-stages.sh

./scripts/test-safety.sh
./scripts/test-settings.sh
