#!/bin/bash
# 把 DQ3 的存檔複製一份到「文件/DQ3存檔備份/日期時間」，只留最近 20 份。
#   bash dq3/backup-saves.sh          # 備份
#   bash dq3/backup-saves.sh --open   # 打開 Wine 裡的存檔資料夾
set -euo pipefail
source "$(dirname "$0")/common.sh"
B="$(find_bottle)" || die "找不到叫 $BOTTLE_NAME 的 bottle"
S="$(find_saves "$B")" || { echo "還沒有存檔（第一次進遊戲存檔後才會出現）"; exit 0; }
if [ "${1:-}" = "--open" ]; then open "$S"; exit 0; fi
D="$BACKUP_DIR/$(date +%Y-%m-%d_%H%M)"
mkdir -p "$D"
cp -R "$S/." "$D/"
ls -dt "$BACKUP_DIR"/*/ 2>/dev/null | tail -n +21 | while read -r old; do rm -rf "$old"; done
ok "存檔備份在 $D"
