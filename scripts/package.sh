#!/bin/zsh
# Dong goi ViePDF: build Release -> ky -> DMG (-> notarize neu co thong tin).
# Chi dong goi; cai de rieng sau khi kiem tra tai lieu chua luu va sao luu app cu.
# LUU Y: khong dung -derivedDataPath trong thu muc dong bo (fileprovider gan
# xattr fpfs lam codesign loi "detritus not allowed") — dung DerivedData mac dinh.
# Cach dung:
#   ./scripts/package.sh
#   DEVELOPER_ID="Developer ID Application: Ten Ban (TEAMID)" ./scripts/package.sh
#   NOTARIZE=1 APPLE_ID="ban@vidu.com" TEAM_ID="TEAMID" APP_PASSWORD="xxxx-xxxx-xxxx-xxxx" ./scripts/package.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIST="$ROOT/dist"
BUILD_ROOT="${VIOPDF_BUILD_DIRECTORY:-/tmp/ViePDF-package-build}"

mkdir -p "$DIST"
echo "== Build Release =="
xcodebuild -project "$ROOT/ViePDF.xcodeproj" -scheme ViePDF -configuration Release -destination 'platform=macOS,arch=arm64' -derivedDataPath "$BUILD_ROOT" CODE_SIGN_IDENTITY=- build | tail -n 3

APP="$BUILD_ROOT/Build/Products/Release/ViePDF.app"
[[ -d "$APP" ]] || { echo "Khong tim thay ViePDF.app trong DerivedData"; exit 1; }
VERSION=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")
APP_BUILD=$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$APP/Contents/Info.plist")
DMG="$DIST/ViePDF-$VERSION-build$APP_BUILD.dmg"
echo "APP=$APP"

echo "== Ky =="
"$ROOT/scripts/sign-release.sh" "$APP"
python3 "$ROOT/scripts/verify-release.py" "$APP" "$APP_BUILD"

echo "== DMG =="
"$ROOT/scripts/export-workspace.sh" "$APP"

if [[ "${NOTARIZE:-0}" == "1" ]]; then
    : "${APPLE_ID:?can APPLE_ID}" "${TEAM_ID:?can TEAM_ID}" "${APP_PASSWORD:?can APP_PASSWORD (app-specific)}"
    echo "== Notarize =="
    xcrun notarytool submit "$DMG" --apple-id "$APPLE_ID" --team-id "$TEAM_ID" \
        --password "$APP_PASSWORD" --wait
    xcrun stapler staple "$DMG"
    xcrun stapler validate "$DMG"
fi

echo "== Kiem tra Gatekeeper =="
spctl -a -vvv -t install "$APP" || true

echo "Xong: $DMG"
