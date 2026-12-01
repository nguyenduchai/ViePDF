#!/bin/bash
# Export a checked Release build. Does not quit or install any application.
set -euo pipefail
project_root=$(cd "$(dirname "$0")/.." && pwd)
release_app="${1:-/tmp/ViePDF-package-build/Build/Products/Release/ViePDF.app}"
[[ -d "$release_app" ]] || { printf 'Build Release trước, hoặc truyền đường dẫn ViePDF.app.\n' >&2; exit 1; }
codesign --verify --deep --strict "$release_app"
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$release_app/Contents/Info.plist")
app_build=$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$release_app/Contents/Info.plist")
application_name=$(/usr/libexec/PlistBuddy -c 'Print CFBundleDisplayName' "$release_app/Contents/Info.plist")
artifact_base="$application_name-$version-build$app_build"
artifact_dir="$project_root/dist"
exported_dmg="$artifact_dir/$artifact_base.dmg"
[[ ! -e "$exported_dmg" ]] || { printf 'Bản xuất đã tồn tại: %s. Giữ bản cũ hoặc đổi nơi lưu trước khi xuất lại.\n' "$artifact_base" >&2; exit 1; }
mkdir -p "$artifact_dir"
staging_root=$(mktemp -d /tmp/mopdf-package.XXXXXX)
trap 'rm -rf "$staging_root"' EXIT
ditto --norsrc --noextattr "$release_app" "$staging_root/$application_name.app"
codesign --verify --deep --strict "$staging_root/$application_name.app"
ln -s /Applications "$staging_root/Applications"
hdiutil create -volname "$artifact_base" -srcfolder "$staging_root" -format UDZO "$exported_dmg"
# Keep the signed bundle inside the image. Cloud-backed folders may add
# FinderInfo to a loose .app after copying and invalidate strict verification.
hdiutil verify "$exported_dmg"
printf 'DMG: %s\n' "$exported_dmg"
shasum -a 256 "$exported_dmg"
