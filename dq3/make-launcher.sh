#!/bin/bash
# 在「應用程式」做一個「勇者鬥惡龍III.app」：點兩下＝先備份存檔，再開 Steam 進 DQ3。
#   bash dq3/make-launcher.sh
set -euo pipefail
source "$(dirname "$0")/common.sh"
W="$(find_whisky_cmd)" || die "找不到 Whisky.app"
APP="$HOME/Applications/勇者鬥惡龍III.app"
mkdir -p "$HOME/Applications"
rm -rf "$APP"

osacompile -o "$APP" -e '
set res to POSIX path of (path to me) & "Contents/Resources/"
do shell script "/bin/bash " & quoted form of (res & "play.sh") & " >/dev/null 2>&1 &"'

R="$APP/Contents/Resources"
mkdir -p "$R/build" "$R/dq3"
cp "$ROOT/build/versions.env" "$R/build/"
cp "$ROOT/dq3/common.sh" "$ROOT/dq3/backup-saves.sh" "$R/dq3/"
cat > "$R/play.sh" <<PLAY
#!/bin/bash
LOG="\$HOME/Library/Logs/DQ3-launcher.log"
{
  echo "=== \$(date)"
  /bin/bash "\$(dirname "\$0")/dq3/backup-saves.sh" || true
  "$W" launch $DQ3_APPID --bottle "$BOTTLE_NAME"
} >> "\$LOG" 2>&1
PLAY
chmod +x "$R/play.sh"
ok "做好了：$APP"
open -R "$APP"
