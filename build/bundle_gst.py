#!/usr/bin/env python3
"""把 Wine 會用到的 GStreamer / FFmpeg 函式庫從 GStreamer.framework 複製進引擎，
只留 x86_64，路徑全改成相對的（@loader_path），整包搬到哪都能用。

用法：bundle_gst.py <Libraries/Wine> <GStreamer.framework/Versions/1.0> <外掛名單（空白分隔）>
"""
import os, re, shutil, subprocess, sys

W, GSTV, PLUGINS = sys.argv[1], os.path.realpath(sys.argv[2]), sys.argv[3].split()
LIB = os.path.join(W, "lib")
PLUG = os.path.join(LIB, "gstreamer-1.0")
UNIX = os.path.join(LIB, "wine", "x86_64-unix")
os.makedirs(PLUG, exist_ok=True)


def sh(*a):
    return subprocess.run(a, capture_output=True, text=True)


def own_id(f):
    lines = sh("otool", "-D", f).stdout.splitlines()[1:]
    return lines[0].strip() if lines else None


def deps(f):
    """這個檔案載入的函式庫（不含它自己的名字）"""
    me = own_id(f)
    lines = sh("otool", "-L", f).stdout.splitlines()[1:]
    out = []
    for l in lines:
        l = l.strip()
        if l:
            ref = l.split(" (")[0]
            if ref != me:
                out.append(ref)
    return out


def rpaths(f):
    txt = sh("otool", "-l", f).stdout
    return re.findall(r"cmd LC_RPATH\n\s+cmdsize \d+\n\s+path (\S+)", txt)


def in_fw(p):
    return p and os.path.exists(p) and os.path.realpath(p).startswith(GSTV)


def resolve(ref, origin):
    """回傳 framework 裡的實際檔案；不是 framework 的（系統函式庫）回傳 None"""
    if ref.startswith("/Library/Frameworks/GStreamer.framework"):
        return os.path.realpath(ref) if os.path.exists(ref) else None
    cands = []
    if ref.startswith("@rpath/"):
        rest = ref[len("@rpath/"):]
        cands += [os.path.join(GSTV, rest), os.path.join(GSTV, "lib", os.path.basename(rest))]
        if origin:
            for rp in rpaths(origin):
                rp = rp.replace("@loader_path", os.path.dirname(origin))
                cands.append(os.path.join(rp, rest))
    elif ref.startswith("@loader_path/") and origin:
        cands.append(os.path.join(os.path.dirname(origin), ref[len("@loader_path/"):]))
    for c in cands:
        if in_fw(c):
            return os.path.realpath(c)
    return None


def thin_copy(src, dst):
    shutil.copy2(src, dst)
    os.chmod(dst, 0o755)
    archs = sh("lipo", "-archs", dst).stdout.split()
    if "x86_64" not in archs:
        sys.exit(f"✖ {src} 沒有 x86_64")
    if len(archs) > 1:
        sh("lipo", "-thin", "x86_64", dst, "-output", dst)


copied = {}      # basename -> 目的地
queue = []       # (目的地檔案, framework 裡的原檔, 到 Wine/lib 的相對前綴)

for so in ("winegstreamer.so", "winedmo.so"):
    p = os.path.join(UNIX, so)
    if os.path.exists(p):
        queue.append((p, None, "../../"))

missing = []
for name in PLUGINS:
    src = os.path.join(GSTV, "lib", "gstreamer-1.0", f"libgst{name}.dylib")
    if not os.path.exists(src):
        missing.append(name)
        continue
    dst = os.path.join(PLUG, os.path.basename(src))
    thin_copy(src, dst)
    queue.append((dst, src, "../"))

touched = set()
while queue:
    dst, origin, rel = queue.pop()
    for ref in deps(dst):
        real = resolve(ref, origin)
        if not real:
            continue
        b = os.path.basename(real)
        if os.path.realpath(dst) == os.path.realpath(os.path.join(LIB, b)):
            continue
        if b not in copied:
            target = os.path.join(LIB, b)
            thin_copy(real, target)
            copied[b] = target
            queue.append((target, real, ""))
        sh("install_name_tool", "-change", ref, f"@loader_path/{rel}{b}", dst)
    touched.add(dst)

for b, f in copied.items():
    sh("install_name_tool", "-id", f"@loader_path/{b}", f)
for f in os.listdir(PLUG):
    sh("install_name_tool", "-id", f"@loader_path/{f}", os.path.join(PLUG, f))
for f in touched | set(copied.values()):
    sh("codesign", "-f", "-s", "-", f)

# 檢查：不能再指向 GStreamer.framework 或沒解開的 @rpath
bad = []
for f in touched | set(copied.values()):
    for ref in deps(f):
        if ref.startswith("/Library/Frameworks/GStreamer"):
            bad.append(f"{os.path.basename(f)} -> {ref}")
        elif ref.startswith("@rpath/"):
            # Wine 自己的（例如 ntdll.so）在 x86_64-unix 裡，用 @rpath 找是正常的
            b = os.path.basename(ref)
            if not any(os.path.exists(os.path.join(d, b)) for d in (UNIX, LIB)):
                bad.append(f"{os.path.basename(f)} -> {ref}")
if bad:
    print("\n".join(bad[:20]))
    sys.exit("✖ GStreamer 還有沒改好的路徑")
print(f"✔ GStreamer：{len(os.listdir(PLUG))} 個外掛、{len(copied)} 個函式庫"
      + (f"（沒找到：{' '.join(missing)}）" if missing else ""))
