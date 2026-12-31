#!/bin/bash
# 一次裝好：引擎 → DQ3 bottle → 勇者鬥惡龍III.app
#
#   bash install.sh [Libraries.tar.gz 的路徑]
#
# 沒給路徑時，會找「下載項目」裡的 Libraries.tar.gz。
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"

say() { printf '\n\033[1;36m%s\033[0m\n' "$*"; }
die() { printf '\n\033[1;31m✖ %s\033[0m\n' "$*" >&2; exit 1; }

say "🥃 1/4 檢查 Whisky"
# shellcheck source=dq3/common.sh
source "$HERE/dq3/common.sh"
if ! WAPP="$(find_whisky_app)"; then
  for a in /Applications/*.app; do
    case "$(defaults read "$a/Contents/Info" CFBundleIdentifier 2>/dev/null)" in
      com.isaacmarovitz.Whisky) die "你裝的是 2025 年停更的舊版 Whisky（${a}）：要換成 frankea 社群版，下載頁：https://github.com/frankea/Whisky/releases/latest" ;;
    esac
  done
  if ls /Applications/*.dmg >/dev/null 2>&1; then
    die "「應用程式」裡放的是 .dmg 安裝檔：先點兩下打開它，再把裡面的 Whisky 圖示拖進「應用程式」"
  fi
  if ls /Volumes/*/Whisky.app >/dev/null 2>&1; then
    die "Whisky 還在安裝映像檔裡（/Volumes）：把它拖進「應用程式」後再跑一次"
  fi
  open "https://github.com/frankea/Whisky/releases/latest"
  die "還沒裝 Whisky：剛幫你打開下載頁，下載 Whisky-x.y.z.dmg，把 Whisky 拖進「應用程式」後再跑一次"
fi
if pgrep -xq Whisky; then
  osascript -e 'tell application "Whisky" to quit' 2>/dev/null || true
  sleep 3
  pgrep -xq Whisky && die "Whisky 還開著：按 ⌘Q 關掉後再跑一次"
fi
echo "  ✔ 有 Whisky：$WAPP"

say "📦 2/4 裝引擎"
TAR="${1:-}"
if [ -z "$TAR" ]; then
  TAR="$(ls -t "$HOME/Downloads"/Libraries*.tar* 2>/dev/null | head -1 || true)"
fi
if [ -z "$TAR" ] || [ ! -f "$TAR" ]; then
  open "https://github.com/edchriswu/mac-game-wine/releases"
  die "找不到引擎：剛幫你打開下載頁，下載 Libraries.tar.gz 到「下載項目」後再跑一次"
fi
echo "  使用 $TAR"
bash "$HERE/scripts/install-engine.sh" "$TAR"

say "🍾 3/4 建 DQ3 bottle、裝 Steam"
bash "$HERE/dq3/setup-dq3.sh"

say "🚀 4/4 做「勇者鬥惡龍III.app」"
bash "$HERE/dq3/make-launcher.sh"

say "🎮 好了"
echo "  1. Steam 視窗出來後登入，搜尋並安裝 DRAGON QUEST III HD-2D Remake"
echo "  2. 之後點「應用程式 → 勇者鬥惡龍III」就會直接開遊戲"
