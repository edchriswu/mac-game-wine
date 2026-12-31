#!/bin/bash
# 讓 winegstreamer 從自己所在位置找 GStreamer 外掛（引擎裡的 lib/gstreamer-1.0），
# 不然 GStreamer 會去找編譯機器上的路徑，結果一個解碼器都沒有、影片全黑。
# 做法同 dappermint/winecx 的 set_bundled_plugin_path。重複執行不會重複加。
set -euo pipefail
F="$1"
[ -f "$F" ] || { echo "✖ 找不到 $F"; exit 1; }
grep -q set_bundled_plugin_path "$F" && { echo "  （winegstreamer 已經改過）"; exit 0; }
grep -q '^NTSTATUS wg_init_gstreamer(void \*arg)' "$F" || { echo "✖ unixlib.c 格式變了：找不到 wg_init_gstreamer"; exit 1; }
grep -q 'setenv("GST_DEBUG_NO_COLOR", "1", FALSE);' "$F" || { echo "✖ unixlib.c 格式變了：找不到 GST_DEBUG_NO_COLOR"; exit 1; }
perl -0pi -e '
  s{#include <stdio.h>\n}{#include <stdio.h>\n#include <stdlib.h>\n#include <string.h>\n#include <limits.h>\n#include <dlfcn.h>\n};
  s{(NTSTATUS wg_init_gstreamer\(void \*arg\))}{/* MacGameWine: plugins ship at ../../gstreamer-1.0 relative to lib/wine/<arch>-unix */
static void set_bundled_plugin_path(void)
{
    static const char rel[] = "/../../gstreamer-1.0";
    char path[PATH_MAX];
    Dl_info info;
    char *slash;

    if (!dladdr((void *)set_bundled_plugin_path, &info) || !info.dli_fname) return;
    if (strlen(info.dli_fname) >= sizeof(path)) return;
    strcpy(path, info.dli_fname);
    if (!(slash = strrchr(path, \x27/\x27))) return;
    *slash = 0;
    if (strlen(path) + sizeof(rel) > sizeof(path)) return;
    strcat(path, rel);
    setenv("GST_PLUGIN_SYSTEM_PATH_1_0", path, 0);
    setenv("GST_PLUGIN_SYSTEM_PATH", path, 0);
}

$1};
  s{(setenv\("GST_DEBUG_NO_COLOR", "1", FALSE\);\n)}{$1    set_bundled_plugin_path();\n};
' "$F"
grep -q 'set_bundled_plugin_path();' "$F" || { echo "✖ 修改失敗"; exit 1; }
echo "  ✔ winegstreamer 會從引擎裡找外掛"
