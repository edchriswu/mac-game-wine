#!/bin/bash
# 在你的 Mac 上準備編譯工具（只要做一次）。會先列出要裝什麼，問你要不要繼續。
set -euo pipefail
need=()
xcode-select -p >/dev/null 2>&1 || need+=("Xcode 命令列工具（Apple）")
/usr/bin/arch -x86_64 /usr/bin/true 2>/dev/null || need+=("Rosetta 2（Apple）")
B="$(command -v brew || echo /opt/homebrew/bin/brew)"
[ -x "$B" ] || need+=("Homebrew")
for p in bison mingw-w64 pkgconf cmake; do
  [ -x "$B" ] && "$B" list --versions "$p" >/dev/null 2>&1 && continue
  need+=("Homebrew 套件 $p")
done
df -g "$HOME" | awk 'NR==2{ if ($4 < 15) print "⚠️  可用空間只剩 " $4 " GB，編譯需要大約 15 GB" }'
if [ ${#need[@]} -eq 0 ]; then echo "✔ 工具都齊了"; exit 0; fi
echo "會安裝："; printf '  • %s\n' "${need[@]}"
read -r -p "要繼續嗎？(y/n) " a; [ "$a" = y ] || exit 1
xcode-select -p >/dev/null 2>&1 || { xcode-select --install; echo "裝完 Xcode 命令列工具後再跑一次"; exit 0; }
/usr/bin/arch -x86_64 /usr/bin/true 2>/dev/null || softwareupdate --install-rosetta
[ -x "$B" ] || /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
B="$(command -v brew || echo /opt/homebrew/bin/brew)"
"$B" install bison mingw-w64 pkgconf cmake
echo "✔ 好了"
