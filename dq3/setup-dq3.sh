#!/bin/bash
# 建一個專門玩 DQ3 的 bottle：DXVK、降溫用的幀數上限、裝好 Steam。
#   bash dq3/setup-dq3.sh
set -euo pipefail
source "$(dirname "$0")/common.sh"

W="$(find_whisky_cmd)" || die "找不到 Whisky.app：先把 Whisky 裝進「應用程式」"
PL="$HOME/Library/Application Support/$WHISKY_BUNDLE_ID/Libraries/WhiskyWineVersion.plist"
eng="$(/usr/libexec/PlistBuddy -c 'Print :engineName' "$PL" 2>/dev/null || true)"
case "$eng" in
  MacGameWine*) ok "引擎：$eng" ;;
  *) echo "⚠️  Whisky 現在用的不是我們編的引擎（先跑 scripts/install-engine.sh），照樣繼續" ;;
esac
pgrep -xq Whisky && die "Whisky 還開著：先按 ⌘Q 關掉，再跑一次"

say "1/4 建 bottle「${BOTTLE_NAME}」"
if B="$(find_bottle)"; then
  ok "已經有了：$B"
else
  "$W" create "$BOTTLE_NAME"
  B="$(find_bottle)" || die "建好了卻找不到 bottle"
  ok "$B"
fi

say "2/4 圖形用 DXVK"
M="$B/Metadata.plist"
cp "$M" "$M.before-dq3"
if plutil -extract graphicsConfig xml1 -o /dev/null "$M" 2>/dev/null; then
  plutil -replace graphicsConfig.backend -string dxvk "$M"
else
  plutil -insert graphicsConfig -dictionary "$M"
  plutil -insert graphicsConfig.backend -string dxvk "$M"
fi
[ "$(plutil -extract graphicsConfig.backend raw -o - "$M")" = dxvk ] && ok "DXVK" \
  || echo "⚠️  沒設成功：打開 Whisky → $BOTTLE_NAME → 設定 → 圖形，手動選 DXVK"

say "3/4 降溫設定（dxvk.conf）"
cp "$ROOT/dq3/dxvk.conf" "$B/dxvk.conf"
ok "幀數上限 30、垂直同步開、編譯著色器最多用 4 核心"

say "4/4 裝 Steam"
if [ -f "$B/drive_c/Program Files (x86)/Steam/steam.exe" ]; then
  ok "Steam 已經裝過了"
else
  SETUP="$HOME/Downloads/SteamSetup.exe"
  [ -s "$SETUP" ] || curl -fL -o "$SETUP" https://cdn.akamai.steamstatic.com/client/installer/SteamSetup.exe
  echo "  Steam 安裝視窗會跳出來：一路按「下一步」，最後按「完成」。"
  "$W" run "$BOTTLE_NAME" "$SETUP" || true
fi
ok "好了。下一步：bash dq3/make-launcher.sh 做一個點兩下就開遊戲的 app"
