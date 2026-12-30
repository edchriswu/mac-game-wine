# DQ3 腳本共用設定
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../build/versions.env
source "$ROOT/build/versions.env"
BOTTLE_NAME="${BOTTLE_NAME:-DQ3}"
DQ3_APPID=2701660
DQ3_GAME_DIR="DRAGON QUEST III HD-2D Remake"
BOTTLES_DIR="$HOME/Library/Containers/$WHISKY_BUNDLE_ID/Bottles"
BACKUP_DIR="$HOME/Documents/DQ3存檔備份"

say() { printf '\n\033[1;36m▶ %s\033[0m\n' "$*"; }
ok()  { printf '\033[1;32m✔ %s\033[0m\n' "$*"; }
die() { printf '\n\033[1;31m✖ %s\033[0m\n' "$*" >&2; exit 1; }

find_whisky_cmd() {
  local app
  for app in /Applications/Whisky.app "$HOME/Applications/Whisky.app"; do
    if [ -x "$app/Contents/Resources/WhiskyCmd" ]; then
      echo "$app/Contents/Resources/WhiskyCmd"; return 0
    fi
  done
  return 1
}

# 找名字叫 $BOTTLE_NAME 的 bottle 資料夾
find_bottle() {
  local m n
  for m in "$BOTTLES_DIR"/*/Metadata.plist; do
    [ -f "$m" ] || continue
    n="$(plutil -extract info.name raw -o - "$m" 2>/dev/null || true)"
    if [ "$n" = "$BOTTLE_NAME" ]; then dirname "$m"; return 0; fi
  done
  return 1
}

# 遊戲存檔資料夾（Wine 裡的「文件/My Games」）
find_saves() {
  local b="$1" d
  for d in "$b"/drive_c/users/*/Documents/"My Games/$DQ3_GAME_DIR"; do
    [ -d "$d" ] && { echo "$d"; return 0; }
  done
  return 1
}
