#!/bin/bash
# 把編好的引擎（Libraries.tar.gz）裝進 Whisky。原本的引擎會先備份。
#
#   bash scripts/install-engine.sh [Libraries.tar.gz 的路徑]
#   bash scripts/install-engine.sh --restore     # 換回備份的舊引擎
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=../build/versions.env
source "$ROOT/build/versions.env"
APPSUP="$HOME/Library/Application Support/$WHISKY_BUNDLE_ID"
LIB="$APPSUP/Libraries"

say() { printf '\n\033[1;36m▶ %s\033[0m\n' "$*"; }
ok()  { printf '\033[1;32m✔ %s\033[0m\n' "$*"; }
die() { printf '\n\033[1;31m✖ %s\033[0m\n' "$*" >&2; exit 1; }

if pgrep -xq Whisky; then
  die "Whisky 還開著：先按 ⌘Q 關掉 Whisky，再跑一次"
fi
if pgrep -fq 'wineserver'; then
  die "還有 Windows 程式在跑：先關掉 Steam／遊戲，再跑一次"
fi

if [ "${1:-}" = "--restore" ]; then
  last="$(ls -dt "$APPSUP"/Libraries.backup-* 2>/dev/null | head -1 || true)"
  [ -n "$last" ] || die "找不到備份"
  rm -rf "$LIB"
  mv "$last" "$LIB"
  ok "已換回 $(basename "$last")"
  exit 0
fi

TAR="${1:-$HOME/MacGameWine/out/Libraries.tar.gz}"
[ -f "$TAR" ] || die "找不到 $TAR"

say "解開引擎"
TMP="$(mktemp -d "$APPSUP.install-XXXXXX" 2>/dev/null || mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
tar -xzf "$TAR" -C "$TMP"
[ -x "$TMP/Libraries/Wine/bin/wine64" ] || die "壓縮檔裡沒有 Wine/bin/wine64"
[ -f "$TMP/Libraries/WhiskyWineVersion.plist" ] || die "壓縮檔裡沒有版本檔"
xattr -rc "$TMP/Libraries" 2>/dev/null || true

mkdir -p "$APPSUP"
if [ -d "$LIB" ]; then
  B="$APPSUP/Libraries.backup-$(date +%Y%m%d-%H%M%S)"
  mv "$LIB" "$B"
  ok "舊引擎備份在 $(basename "$B")"
  # 只留最近 2 份備份
  ls -dt "$APPSUP"/Libraries.backup-* 2>/dev/null | tail -n +3 | while read -r d; do rm -rf "$d"; done
fi
mv "$TMP/Libraries" "$LIB"

say "測試"
"$LIB/Wine/bin/wine64" --version || die "裝好了但跑不起來"
/usr/libexec/PlistBuddy -c "Print :engineName" "$LIB/WhiskyWineVersion.plist" 2>/dev/null || true
ok "裝好了。打開 Whisky 就會用這套引擎。"
