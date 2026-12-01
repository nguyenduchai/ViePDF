#!/bin/bash
# Sign the application with the developer identity and hardened runtime.
set -euo pipefail
release_app="$1"
signing_identity="${VIOPDF_SIGNING_IDENTITY:-${DEVELOPER_ID:-}}"
if [[ -z "$signing_identity" ]]; then
    signing_identity=$(security find-identity -v -p codesigning | sed -nE 's/^ *[0-9]+\) ([A-F0-9]{40}) "Apple Development:.*$/\1/p' | head -1)
fi
[[ -n "$signing_identity" && "$signing_identity" != '-' ]] || { printf 'Release cần chứng thư Apple Development hoặc Developer ID để ký với hardened runtime. Đặt VIOPDF_SIGNING_IDENTITY.\n' >&2; exit 1; }
codesign --force --preserve-metadata=entitlements --options runtime --sign "$signing_identity" "$release_app"
codesign --verify --deep --strict "$release_app"
