#!/bin/zsh
# Tu dong dua thay doi len GitHub (chi nhanh main; khong bao gio day local-history).
#   scripts/auto-push.sh            commit moi thay doi con lai roi push
#   scripts/auto-push.sh --hook     nhu tren, dung cho Stop hook cua Claude Code (bao loi bang systemMessage)
#   scripts/auto-push.sh --push-only chi push cac commit chua day (git post-commit hook goi)
# Khong commit khi dang merge/rebase/cherry-pick, khi o nhanh khac main, hoac khi co tep > 95 MB.
setopt nullglob
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MODE="${1:-}"
cd "$ROOT" || exit 0

warn() {
    if [[ "$MODE" == "--hook" ]]; then
        printf '{"systemMessage": "auto-push: %s"}\n' "${1//\"/\\\"}"
    else
        print -u2 "auto-push: $1"
    fi
    exit 0
}

[[ "$(git rev-parse --abbrev-ref HEAD 2>/dev/null)" == "main" ]] || exit 0
GITDIR="$(git rev-parse --git-dir)"
for f in MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD rebase-merge rebase-apply; do
    [[ -e "$GITDIR/$f" ]] && exit 0
done

if [[ "$MODE" != "--push-only" && -n "$(git status --porcelain)" ]]; then
    git add -A
    for f in ${(f)"$(git diff --cached --name-only --diff-filter=AM)"}; do
        if [[ -f "$f" ]] && (( $(stat -f %z "$f") > 95 * 1024 * 1024 )); then
            git reset -q
            warn "khong commit vi $f lon hon 95 MB (GitHub tu choi > 100 MB)"
        fi
    done
    files=(${(f)"$(git diff --cached --name-only)"})
    summary="${(j:, :)files[1,3]}"
    (( ${#files} > 3 )) && summary+=" (+$(( ${#files} - 3 )) more)"
    AUTO_PUSH_INNER=1 git commit -q -m "Auto-save: $summary" || warn "commit that bai"
fi

git rev-parse -q --verify origin/main >/dev/null || git fetch -q origin main 2>/dev/null
ahead=$(git rev-list --count origin/main..main 2>/dev/null || echo 1)
(( ahead > 0 )) || exit 0
git push -q origin main 2>/dev/null || warn "push len GitHub that bai (mang? nhanh tren GitHub moi hon?). Thay doi da commit tren may, se day lai lan sau."
exit 0
