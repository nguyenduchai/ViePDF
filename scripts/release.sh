#!/bin/zsh
# Chot build ViePDF trong mot lenh:
#   1. tang so build neu so hien tai da phat hanh tren GitHub
#   2. build Release, ky, kiem 14 cong, tao DMG trong dist/ (scripts/package.sh)
#   3. cai vao /Applications/ViePDF.app co duong lui, kiem lai va thu mo/thoat
#   4. ZIP ma nguon + SHA-256 trong dist/
#   5. commit + push main, tao GitHub Release kem DMG ky ad-hoc
#   6. dua ban cu (app, goi dist, cache build) vao Thung rac — khong tu lam trong Thung rac
# Cach dung:
#   scripts/release.sh                  chot build
#   DRY_RUN=1 scripts/release.sh        chi in ke hoach va ghi chu phat hanh, khong build
#   NOTES_FILE=ghi-chu.md scripts/release.sh   dung ghi chu rieng cho muc "Co gi moi"
#   RUN_TESTS=1 scripts/release.sh      chay scripts/test-all.sh truoc khi build
#   SKIP_LAUNCH_CHECK=1 ...             khong thu mo app sau khi cai
#   PRUNE_OLD_RELEASES=1 ...            xoa cac GitHub Release cu (mac dinh giu lai)
set -euo pipefail
setopt nullglob

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
PBX="ViePDF.xcodeproj/project.pbxproj"
REPO_URL="https://github.com/nguyenduchai/ViePDF"
INSTALLED="/Applications/ViePDF.app"
BUILD_ROOT="/tmp/ViePDF-package-build"
export AUTO_PUSH_INNER=1   # release tu push; post-commit hook khong can chay

die() { print -u2 "\n✗ $1"; exit 1; }
step() { print "\n== $1 =="; }

# --- Kiem tra truoc ---------------------------------------------------------
step "Kiem tra"
gh auth status >/dev/null 2>&1 || die "gh chua dang nhap GitHub (gh auth login)."
[[ "$(git rev-parse --abbrev-ref HEAD)" == "main" ]] || die "Phai o nhanh main."
GITDIR="$(git rev-parse --git-dir)"
for f in MERGE_HEAD CHERRY_PICK_HEAD rebase-merge rebase-apply; do
    [[ ! -e "$GITDIR/$f" ]] || die "Dang merge/rebase; xu ly xong truoc."
done
git fetch -q origin main
(( $(git rev-list --count main..origin/main) == 0 )) || die "GitHub co commit moi hon; git pull truoc."

VER=$(sed -nE 's/.*MARKETING_VERSION = ([^;]+);.*/\1/p' "$PBX" | head -1)
NN=$(sed -nE 's/.*CURRENT_PROJECT_VERSION = ([0-9]+);.*/\1/p' "$PBX" | head -1)
[[ -n "$VER" && -n "$NN" ]] || die "Khong doc duoc MARKETING_VERSION / CURRENT_PROJECT_VERSION."
released() { git ls-remote --exit-code --tags origin "refs/tags/v$VER-build$1" >/dev/null 2>&1; }
BUMPED=0
if released "$NN"; then
    NN=$(( NN + 1 )); BUMPED=1
    released "$NN" && die "Tag v$VER-build$NN da ton tai tren GitHub."
fi
TAG="v$VER-build$NN"
BASE="ViePDF-$VER-build$NN"
print "Ban se chot: ViePDF $VER ($NN)$([[ $BUMPED == 1 ]] && print ' — tang tu build da phat hanh')"

[[ ! -e "dist/$BASE.dmg" ]] || die "dist/$BASE.dmg da co (lan chay truoc dung giua chung?). Kiem tra roi dua no vao Thung rac truoc."
if pgrep -x ViePDF >/dev/null && [[ "${DRY_RUN:-0}" != 1 ]]; then
    die "ViePDF dang chay. Luu tai lieu va thoat app (⌘Q) roi chay lai — script khong buoc thoat."
fi

# --- Ghi chu phat hanh --------------------------------------------------------
WORK="$(mktemp -d /tmp/viepdf-release.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT
make_notes() {   # $1 = SHA-256 cua DMG GitHub
    local whatsnew
    if [[ -n "${NOTES_FILE:-}" ]]; then
        whatsnew="$(<"$NOTES_FILE")"
    elif [[ -f "docs/THAY_DOI_BUILD_$NN.md" ]]; then
        # bo dong tieu de, doi lien ket tuong doi thanh lien ket GitHub
        whatsnew="$(tail -n +2 "docs/THAY_DOI_BUILD_$NN.md" | sed -E "s#\]\(([A-Za-z0-9_./-]+\.md)\)#](${REPO_URL}/blob/main/docs/\1)#g")"
    else
        local prev; prev=$(git describe --tags --abbrev=0 --match 'v*-build*' 2>/dev/null || true)
        whatsnew="$(git log --no-merges --format='- %s' ${prev:+$prev..}HEAD | grep -v '^- Auto-save:' || true)"
        [[ -n "$whatsnew" ]] || whatsnew="- Cap nhat va sua loi."
    fi
    cat <<EOF
## ViePDF $VER ($NN)

Ứng dụng PDF native cho macOS: đọc nhiều tài liệu theo tab, chú thích, chữ ký vẽ, che thông tin, xoay/gộp/tách/trích trang, OCR tạo PDF tìm kiếm được, điền biểu mẫu, xuất và in. Chạy hoàn toàn trên máy, không cần mạng hay tài khoản.

### Có gì mới
$whatsnew

### Cài đặt
1. Tải **$BASE.dmg** bên dưới, mở ra và kéo **ViePDF** vào **Applications**.
2. **Lần mở đầu tiên:** ứng dụng chưa được Apple notarize nên macOS sẽ chặn. Bấm **Xong**, vào **Cài đặt hệ thống › Quyền riêng tư & Bảo mật**, bấm **Vẫn mở** cạnh dòng nhắc ViePDF rồi xác nhận. Từ lần sau mở bình thường.

**Yêu cầu:** Mac Apple Silicon (M1 trở lên), macOS 14 trở lên.

### Kiểm tra
- SHA-256 của DMG: \`$1\`
- 14/14 cổng phát hành (chữ ký, sandbox, hardened runtime, arm64…).
- Ký ad-hoc, sandbox bật.
EOF
}

if [[ "${DRY_RUN:-0}" == 1 ]]; then
    step "DRY_RUN — ghi chu se dang"
    make_notes "<sha256>"
    print "\nKhong build, khong cai, khong day gi. Tag se tao: $TAG"
    exit 0
fi

# --- Build -------------------------------------------------------------------
if [[ $BUMPED == 1 ]]; then
    sed -i '' -E "s/CURRENT_PROJECT_VERSION = [0-9]+;/CURRENT_PROJECT_VERSION = $NN;/" "$PBX"
fi
if [[ "${RUN_TESTS:-0}" == 1 ]]; then
    step "Kiem thu"; ./scripts/test-all.sh
fi
step "Build, ky, DMG"
VIOPDF_BUILD_DIRECTORY="$BUILD_ROOT" ./scripts/package.sh
[[ -f "dist/$BASE.dmg" ]] || die "package.sh khong tao ra dist/$BASE.dmg."

# --- Cai vao /Applications ---------------------------------------------------
step "Cai vao /Applications"
pgrep -x ViePDF >/dev/null && die "ViePDF vua duoc mo trong luc build. Thoat app roi chay lai; goi dist/$BASE.dmg da san."
TRASH="$HOME/.Trash/ViePDF-don-dep-build$NN-$(date +%H%M%S)"
mkdir -p "$TRASH"; [[ -d "$TRASH" ]] || die "Khong tao duoc thu muc trong Thung rac: $TRASH"
MNT="$WORK/mnt"; mkdir -p "$MNT"
hdiutil attach -quiet -nobrowse -readonly -mountpoint "$MNT" "dist/$BASE.dmg"
STAGE="/Applications/.ViePDF-install-$NN"
rm -rf "$STAGE"; mkdir -p "$STAGE"
ditto "$MNT/ViePDF.app" "$STAGE/ViePDF.app"
hdiutil detach -quiet "$MNT"
python3 scripts/verify-release.py "$STAGE/ViePDF.app" "$NN" >/dev/null || die "Ban cai thu khong qua 14 cong; giu nguyen ban dang dung."

OLD_BUILD="khong co"
if [[ -d "$INSTALLED" ]]; then
    OLD_BUILD=$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$INSTALLED/Contents/Info.plist" 2>/dev/null || print '?')
    mkdir -p "$TRASH/Applications-cu"
    mv "$INSTALLED" "$TRASH/Applications-cu/ViePDF.app"
fi
mv "$STAGE/ViePDF.app" "$INSTALLED"; rmdir "$STAGE"
rollback() {
    print -u2 "↩ Khoi phuc ban cu ($OLD_BUILD)"
    mkdir -p "$TRASH/ban-loi"; mv "$INSTALLED" "$TRASH/ban-loi/ViePDF.app"
    [[ -d "$TRASH/Applications-cu/ViePDF.app" ]] && mv "$TRASH/Applications-cu/ViePDF.app" "$INSTALLED"
    die "$1"
}
python3 scripts/verify-release.py "$INSTALLED" "$NN" || rollback "Ban da cai khong qua 14 cong."
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$INSTALLED" || true
if [[ "${SKIP_LAUNCH_CHECK:-0}" != 1 ]]; then
    open -g -a "$INSTALLED"
    for i in {1..20}; do pgrep -x ViePDF >/dev/null && break; sleep 0.5; done
    pgrep -x ViePDF >/dev/null || rollback "Ban moi khong mo duoc."
    sleep 2
    osascript -e 'tell application id "com.local.mopdf" to quit' >/dev/null 2>&1 || true
    for i in {1..20}; do pgrep -x ViePDF >/dev/null || break; sleep 0.5; done
    pgrep -x ViePDF >/dev/null && print "! ViePDF chua thoat sau khi thu mo; hay tu thoat (khong buoc thoat)."
    print "Thu mo/thoat: dat"
fi
for legacy in /Applications/VioPDF.app /Applications/MoPDF.app; do
    [[ -d "$legacy" ]] && { mkdir -p "$TRASH/Applications-cu"; mv "$legacy" "$TRASH/Applications-cu/"; }
done

# --- Goi ban giao -------------------------------------------------------------
step "ZIP ma nguon + SHA-256"
python3 scripts/make-source-zip.py "$NN"
( cd dist && shasum -a 256 "$BASE.dmg" "$BASE-source.zip" > "$BASE.sha256" )

# --- DMG cho GitHub (ky ad-hoc, khong gan danh tinh Apple) -------------------
step "DMG GitHub (ad-hoc)"
GH="$WORK/gh"; mkdir -p "$GH/stage"
ditto --norsrc --noextattr "$INSTALLED" "$GH/stage/ViePDF.app"
codesign --force --deep --preserve-metadata=entitlements --options runtime --sign - "$GH/stage/ViePDF.app"
python3 scripts/verify-release.py "$GH/stage/ViePDF.app" "$NN" >/dev/null || die "DMG GitHub khong qua 14 cong."
ln -s /Applications "$GH/stage/Applications"
hdiutil create -quiet -volname "$BASE" -srcfolder "$GH/stage" -format UDZO "$GH/$BASE.dmg"
hdiutil verify -quiet "$GH/$BASE.dmg"
GH_SHA=$(shasum -a 256 "$GH/$BASE.dmg" | cut -d' ' -f1)
make_notes "$GH_SHA" > "$GH/NOTES.md"

# --- Git + GitHub Release ------------------------------------------------------
step "Day len GitHub"
sed -i '' -E "s/^Bản hiện tại: \*\*ViePDF [^*]+\*\*, cài ngày [0-9/]+/Bản hiện tại: **ViePDF $VER ($NN)**, cài ngày $(date +%d\/%m\/%Y)/" RELEASE.md
git add -A
git diff --cached --quiet || git commit -q -m "ViePDF $VER ($NN)"
git push -q origin main
gh release create "$TAG" "$GH/$BASE.dmg" --target main --latest \
    --title "ViePDF $VER ($NN)" --notes-file "$GH/NOTES.md"
if [[ "${PRUNE_OLD_RELEASES:-0}" == 1 ]]; then
    for old in ${(f)"$(gh release list --limit 100 --json tagName -q '.[].tagName')"}; do
        [[ "$old" == "$TAG" ]] || gh release delete "$old" --cleanup-tag --yes
    done
fi

# --- Don ban cu vao Thung rac ---------------------------------------------------
step "Don ban cu (vao $TRASH)"
mkdir -p "$TRASH/dist-cu" "$TRASH/cache"
for f in dist/*; do
    [[ "${f:t}" == "$BASE"* ]] || mv "$f" "$TRASH/dist-cu/"
done
for d in "$BUILD_ROOT" /tmp/mopdf-* /tmp/viopdf-* /tmp/ViePDF-release \
         "$HOME"/Library/Developer/Xcode/DerivedData/{ViePDF,MoPDF,VioPDF}*; do
    [[ -e "$d" ]] && mv "$d" "$TRASH/cache/${d:t}-$RANDOM"
done

# --- Xac minh ban giu -------------------------------------------------------------
step "Xac minh"
print "Ban cai: $(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$INSTALLED/Contents/Info.plist") ($(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$INSTALLED/Contents/Info.plist")) — ban cu: $OLD_BUILD"
codesign --verify --deep --strict "$INSTALLED" && print "Chu ky: hop le"
python3 scripts/verify-release.py "$INSTALLED" "$NN" | tail -1
( cd dist && shasum -a 256 -c "$BASE.sha256" )
print "Ban .app con lai:"
find /Applications /tmp "$HOME/Library/Developer/Xcode/DerivedData" "$ROOT/dist" -maxdepth 4 \
    \( -name 'ViePDF*.app' -o -name 'VioPDF*.app' -o -name 'MoPDF*.app' \) -prune -print 2>/dev/null
print "dist/: $(ls dist | tr '\n' ' ')"
print "GitHub: $REPO_URL/releases/tag/$TAG"
print "Ban cu nam trong Thung rac ($TRASH) — chua lam trong Thung rac, chua giai phong dung luong dia."
