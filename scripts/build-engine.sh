#!/bin/bash
# 用 CrossOver 26.3.0 公開原始碼編出 Whisky 用的 Wine 引擎（Libraries.tar.gz）。
#
# 在 Apple Silicon Mac 上跑（你的 Mac 或 GitHub 的 macOS 雲端機器都行）。
# 中途失敗可以直接再跑一次：做完的步驟會跳過。
#
#   bash scripts/build-engine.sh            # 全部做完
#   STEP=wine bash scripts/build-engine.sh  # 從某一步重做（deps|media|source|wine|install|payload|package）
#
# 做法參考 LithMS/lith-wine（CrossOver 26.2 在 Apple Silicon 編過）與
# dappermint/winecx-gptk（Whisky 引擎的資料夾格式）。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=../build/versions.env
source "$ROOT/build/versions.env"
# shellcheck source=../build/media.env
source "$ROOT/build/media.env"

BASE="${BASE:-$HOME/MacGameWine}"
WORK="${WORK:-$BASE/work}"
OUT="${OUT:-$BASE/out}"
DL="$WORK/downloads"
DEPS="$WORK/deps-x86_64"
SRC="$WORK/src"
WINESRC="$SRC/sources/wine"
BUILD="$WORK/build-wine"
STAGE="$WORK/stage"
PKG="$WORK/pkg"
LOGS="$WORK/logs"
PREFIX="/opt/macgamewine"
JOBS="${JOBS:-$(sysctl -n hw.logicalcpu)}"
INFO="$OUT/build-info.txt"

mkdir -p "$WORK" "$OUT" "$DL" "$DEPS" "$LOGS"

say()  { printf '\n\033[1;36m▶ %s\033[0m\n' "$*"; }
ok()   { printf '\033[1;32m✔ %s\033[0m\n' "$*"; }
die()  { printf '\n\033[1;31m✖ %s\033[0m\n' "$*" >&2; exit 1; }
done_mark() { touch "$WORK/.done-$1"; }
is_done()   { [ -f "$WORK/.done-$1" ]; }

# STEP=xxx：把 xxx 以及之後的步驟都重做
ORDER="deps media source wine install payload package"
if [ -n "${STEP:-}" ]; then
  hit=0
  for s in $ORDER; do
    [ "$s" = "$STEP" ] && hit=1
    [ $hit = 1 ] && rm -f "$WORK/.done-$s"
  done
  [ $hit = 1 ] || die "STEP 只能是：$ORDER"
fi

# 跑一個指令，輸出存到 log；失敗時印出最後 40 行
run_logged() {
  local name="$1"; shift
  local log="$LOGS/$name.log"
  if ! "$@" >"$log" 2>&1; then
    tail -n 40 "$log" >&2
    die "$name 失敗，完整紀錄在 $log"
  fi
}

# 下載並檢查 sha256（沒有釘值就記下第一次的值）
fetch() {
  local url="$1" file="$2" want="${3:-}"
  local path="$DL/$file"
  if [ ! -s "$path" ]; then
    echo "  下載 $file"
    curl -fL --retry 3 --retry-delay 5 \
      -A "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36" \
      -o "$path.part" "$url" || { rm -f "$path.part"; die "下載失敗：$url"; }
    mv "$path.part" "$path"
  fi
  local got
  got="$(shasum -a 256 "$path" | cut -d' ' -f1)"
  if [ -n "$want" ] && [ "$got" != "$want" ]; then
    die "$file 的 sha256 對不上：拿到 ${got}，應該是 $want"
  fi
  echo "$file sha256=$got" >> "$INFO.sources"
}

# ---------------------------------------------------------------- 0. 檢查工具
say "檢查工具"
[ "$(uname -s)" = Darwin ] || die "這個腳本要在 Mac 上跑"
[ "$(uname -m)" = arm64 ] || echo "  （不是 Apple Silicon，照樣試試）"
xcode-select -p >/dev/null 2>&1 || die "缺 Xcode 命令列工具：先跑 xcode-select --install"
/usr/bin/arch -x86_64 /usr/bin/true 2>/dev/null || die "缺 Rosetta：先跑 softwareupdate --install-rosetta"

BREW="$(command -v brew || true)"
if [ -z "$BREW" ] && [ -x /opt/homebrew/bin/brew ]; then BREW=/opt/homebrew/bin/brew; fi
[ -n "$BREW" ] || die "缺 Homebrew（/opt/homebrew）"
BISON_BIN="$("$BREW" --prefix bison 2>/dev/null)/bin"
[ -x "$BISON_BIN/bison" ] || die "缺 bison：brew install bison mingw-w64 pkgconf"
export PATH="$BISON_BIN:$("$BREW" --prefix)/bin:/usr/bin:/bin:/usr/sbin:/sbin"
for t in x86_64-w64-mingw32-gcc i686-w64-mingw32-gcc pkg-config flex; do
  command -v "$t" >/dev/null || die "缺 ${t}：brew install bison mingw-w64 pkgconf"
done
bison --version | head -1
x86_64-w64-mingw32-gcc --version | head -1
export SDKROOT="$(xcrun --show-sdk-path)"
export MACOSX_DEPLOYMENT_TARGET="$MACOS_MIN"
ok "工具齊了（$JOBS 核心）"

: > "$INFO.sources"
[ -f "$INFO.sources.keep" ] && cp "$INFO.sources.keep" "$INFO.sources"

# x86_64 編譯環境：在 arm64 上直接用 clang -arch x86_64 交叉編譯，
# pkg-config 只看我們自己的依賴資料夾，不會撿到 Homebrew 的 arm64 函式庫。
x86_env() {
  export CC="/usr/bin/clang -arch x86_64"
  export CXX="/usr/bin/clang++ -arch x86_64"
  export CFLAGS="-O2"
  export CPPFLAGS="-I$DEPS/include"
  export LDFLAGS="-L$DEPS/lib -Wl,-headerpad_max_install_names"
  export PKG_CONFIG_LIBDIR="$DEPS/lib/pkgconfig"
  unset PKG_CONFIG_PATH
}
BUILD_TRIPLE="$(uname -m | sed s/arm64/aarch64/)-apple-darwin"
HOSTFLAGS="--host=x86_64-apple-darwin --build=$BUILD_TRIPLE --prefix=$DEPS --disable-static --enable-shared"

build_autotools() {   # 名稱 檔案 解開後資料夾 configure參數...
  local name="$1" file="$2" dir="$3"; shift 3
  rm -rf "$WORK/deps-src/$dir"; mkdir -p "$WORK/deps-src"
  tar -xf "$DL/$file" -C "$WORK/deps-src"
  ( cd "$WORK/deps-src/$dir"
    x86_env
    run_logged "$name-configure" ./configure $HOSTFLAGS "$@"
    run_logged "$name-make" make -j"$JOBS"
    run_logged "$name-install" make install )
  ok "$name"
}

# ---------------------------------------------------------------- 1. 依賴
if ! is_done deps; then
  say "1/6 編 x86_64 依賴（gmp、nettle、gnutls、freetype、MoltenVK）"
  rm -rf "$DEPS"; mkdir -p "$DEPS/lib" "$DEPS/include"
  fetch "$GMP_URL"      "gmp-$GMP_VERSION.tar.xz"           "$GMP_SHA256"
  fetch "$NETTLE_URL"   "nettle-$NETTLE_VERSION.tar.gz"     "$NETTLE_SHA256"
  fetch "$GNUTLS_URL"   "gnutls-$GNUTLS_VERSION.tar.xz"     "$GNUTLS_SHA256"
  fetch "$FREETYPE_URL" "freetype-$FREETYPE_VERSION.tar.xz" "$FREETYPE_SHA256"
  fetch "$MOLTENVK_URL" "MoltenVK-$MOLTENVK_VERSION.tar"    "$MOLTENVK_SHA256"

  build_autotools gmp "gmp-$GMP_VERSION.tar.xz" "gmp-$GMP_VERSION" --disable-assembly
  build_autotools nettle "nettle-$NETTLE_VERSION.tar.gz" "nettle-$NETTLE_VERSION" \
    --disable-documentation --disable-openssl --disable-assembler
  build_autotools gnutls "gnutls-$GNUTLS_VERSION.tar.xz" "gnutls-$GNUTLS_VERSION" \
    --with-included-libtasn1 --with-included-unistring --without-p11-kit --without-idn \
    --without-zstd --without-brotli --without-tpm --without-tpm2 --without-leancrypto \
    --disable-doc --disable-tools --disable-tests --disable-cxx --disable-nls \
    --disable-guile --disable-libdane --disable-manpages --disable-hardware-acceleration
  build_autotools freetype "freetype-$FREETYPE_VERSION.tar.xz" "freetype-$FREETYPE_VERSION" \
    --without-harfbuzz --without-png --without-brotli --without-bzip2 --without-zlib

  # MoltenVK：官方是 universal，切出 x86_64 那一半
  rm -rf "$WORK/mvk"; mkdir -p "$WORK/mvk"
  tar -xf "$DL/MoltenVK-$MOLTENVK_VERSION.tar" -C "$WORK/mvk" \
    MoltenVK/MoltenVK/dynamic/dylib/macOS/libMoltenVK.dylib
  lipo -thin x86_64 "$WORK/mvk/MoltenVK/MoltenVK/dynamic/dylib/macOS/libMoltenVK.dylib" \
    -output "$DEPS/lib/libMoltenVK.dylib"
  install_name_tool -id "@rpath/libMoltenVK.dylib" "$DEPS/lib/libMoltenVK.dylib"
  ok "MoltenVK $MOLTENVK_VERSION"

  for f in libgnutls.30.dylib libfreetype.6.dylib libnettle.8.dylib libhogweed.6.dylib libgmp.10.dylib libMoltenVK.dylib; do
    [ -e "$DEPS/lib/$f" ] || die "依賴少了 $f"
    lipo -archs "$DEPS/lib/$f" | grep -q x86_64 || die "$f 不是 x86_64"
  done
  cp "$INFO.sources" "$INFO.sources.keep"
  done_mark deps
fi

# ---------------------------------------------------------------- 1b. 影片與手把
have_gst() { [ -f "$GST_FW/lib/pkgconfig/gstreamer-1.0.pc" ] && [ -f "$GST_FW/lib/pkgconfig/libavcodec.pc" ]; }
have_sdl() { [ -e "$DEPS/lib/libSDL2-2.0.0.dylib" ]; }
if ! is_done media; then
  say "1b 影片（GStreamer、FFmpeg）與手把（SDL2）"
  # 換了影片／手把設定，Wine 要重新設定、重新編
  rm -f "$WORK/.done-wine" "$WORK/.done-install"
  if command -v cmake >/dev/null; then
    fetch "$SDL2_URL" "SDL2-$SDL2_VERSION.tar.gz" "$SDL2_SHA256"
    rm -rf "$WORK/deps-src/SDL2-$SDL2_VERSION" "$WORK/deps-src/sdl-build"; mkdir -p "$WORK/deps-src"
    tar -xzf "$DL/SDL2-$SDL2_VERSION.tar.gz" -C "$WORK/deps-src"
    run_logged sdl2-configure cmake -S "$WORK/deps-src/SDL2-$SDL2_VERSION" -B "$WORK/deps-src/sdl-build" \
      -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_ARCHITECTURES=x86_64 \
      -DCMAKE_OSX_DEPLOYMENT_TARGET="$MACOS_MIN" -DCMAKE_INSTALL_PREFIX="$DEPS" \
      -DSDL_SHARED=ON -DSDL_STATIC=OFF -DSDL_TEST=OFF -DSDL_TESTS=OFF
    run_logged sdl2-make cmake --build "$WORK/deps-src/sdl-build" -j "$JOBS"
    run_logged sdl2-install cmake --install "$WORK/deps-src/sdl-build"
    have_sdl && ok "SDL2 ${SDL2_VERSION}（手把）" || die "SDL2 裝好了卻找不到 libSDL2-2.0.0.dylib"
  else
    echo "  ⚠️  沒有 cmake，略過手把支援（brew install cmake 可補上）"
  fi
  if have_gst; then
    ok "GStreamer $(sed -n 's/^Version: //p' "$GST_FW/lib/pkgconfig/gstreamer-1.0.pc")（影片）"
  else
    echo "  ⚠️  沒有 GStreamer.framework（含開發檔），略過影片支援"
  fi
  cp "$INFO.sources" "$INFO.sources.keep"
  done_mark media
fi

# 雲端編譯一定要有影片和手把（REQUIRE_MEDIA=1），少了就停，不要默默做出沒影片的引擎
if [ "${REQUIRE_MEDIA:-0}" = 1 ]; then
  have_gst || die "要求影片支援，但沒有 GStreamer.framework"
  have_sdl || die "要求手把支援，但沒有 SDL2"
fi

# ---------------------------------------------------------------- 2. 原始碼
if ! is_done source; then
  say "2/6 下載並解開 CrossOver $CX_VERSION 原始碼"
  fetch "$CX_URL" "crossover-sources-$CX_VERSION.tar.gz" "$CX_SHA256"
  rm -rf "$SRC"; mkdir -p "$SRC"
  tar -xzf "$DL/crossover-sources-$CX_VERSION.tar.gz" -C "$SRC"
  [ -x "$WINESRC/configure" ] || die "原始碼裡找不到 sources/wine/configure，壓縮檔格式變了？"
  ls "$SRC/sources" | tr '\n' ' '; echo

  # LGPL 原始碼裡沒有 CodeWeavers 產生的 distversion.h，用替代檔
  if [ ! -f "$WINESRC/programs/winedbg/distversion.h" ]; then
    cp "$ROOT/build/distversion.h" "$WINESRC/programs/winedbg/distversion.h"
  fi

  # 我們自己的修正（patches/*.patch，依檔名順序）
  for p in "$ROOT"/patches/*.patch; do
    [ -e "$p" ] || break
    echo "  套用 $(basename "$p")"
    patch -d "$WINESRC" -p1 --forward < "$p" || die "修正檔 $(basename "$p") 套不上"
  done
  head -1 "$WINESRC/VERSION" 2>/dev/null || true
  cp "$INFO.sources" "$INFO.sources.keep"
  done_mark source
fi

# ---------------------------------------------------------------- 3. 編 Wine
if ! is_done wine; then
  say "3/6 編 Wine（最久的一步：大約 30–90 分鐘）"
  rm -rf "$BUILD"; mkdir -p "$BUILD"
  # GStreamer 外掛跟著引擎走：讓 winegstreamer 從自己的位置找 ../../gstreamer-1.0
  if have_gst; then
    bash "$ROOT/build/patch-gst-path.sh" "$WINESRC/dlls/winegstreamer/unixlib.c"
  fi
  MEDIA_FLAGS="--without-gstreamer --without-ffmpeg"
  have_gst && MEDIA_FLAGS="--with-gstreamer --with-ffmpeg"
  SDL_FLAGS="--without-sdl"
  have_sdl && SDL_FLAGS="--with-sdl"
  (
    cd "$BUILD"
    x86_env
    # 用 -arch x86_64 編 unix 那半邊；測試程式交給 Rosetta 跑
    export CFLAGS="-O2 -Wno-deprecated-declarations -Wno-format -Wno-error=implicit-function-declaration -Wno-error=incompatible-function-pointer-types"
    export CROSSCFLAGS="-O2 -Wno-incompatible-pointer-types"
    export LDFLAGS="-L$DEPS/lib -Wl,-headerpad_max_install_names -Wl,-rpath,@loader_path/../../"
    export i386_CC="i686-w64-mingw32-gcc"
    export x86_64_CC="x86_64-w64-mingw32-gcc"
    # 這三個是用 dlopen 依檔名載入的，直接告訴 configure 名字
    export ac_cv_lib_soname_MoltenVK="libMoltenVK.dylib"
    export ac_cv_lib_soname_vulkan=""
    export ac_cv_lib_soname_freetype="libfreetype.6.dylib"
    export ac_cv_lib_soname_gnutls="libgnutls.30.dylib"
    export FREETYPE_CFLAGS="-I$DEPS/include/freetype2"
    export FREETYPE_LIBS="-L$DEPS/lib -lfreetype"
    export GNUTLS_CFLAGS="-I$DEPS/include"
    export GNUTLS_LIBS="-L$DEPS/lib -lgnutls"
    if have_gst; then
      export PKG_CONFIG_LIBDIR="$DEPS/lib/pkgconfig:$GST_FW/lib/pkgconfig"
    fi
    if have_sdl; then
      export SDL2_CFLAGS="-I$DEPS/include/SDL2"
      export SDL2_LIBS="-L$DEPS/lib -lSDL2"
      export ac_cv_lib_soname_SDL2="libSDL2-2.0.0.dylib"
    fi
    run_logged wine-configure "$WINESRC/configure" \
      --build=x86_64-apple-darwin \
      --prefix="$PREFIX" \
      --disable-tests \
      --enable-archs=i386,x86_64 \
      --with-mingw \
      --with-coreaudio --with-freetype --with-gnutls --with-vulkan --without-opengl \
      --without-x --without-wayland --without-alsa --without-pulse --without-oss \
      --without-sane --without-usb --without-v4l2 --without-pcap --without-capi \
      --without-opencl --without-cups --without-dbus --without-gphoto --without-gssapi \
      --without-krb5 --without-netapi --without-udev --without-inotify \
      $MEDIA_FLAGS $SDL_FLAGS --without-fontconfig
  ) || exit 1

  # configure 找不到東西只會警告，這裡把關
  H="$BUILD/include/config.h"
  grep -q '^#define SONAME_LIBFREETYPE' "$H" || die "configure 沒找到 freetype（字型會壞）"
  grep -q '^#define HAVE_FT2BUILD_H 1' "$H"   || die "configure 沒找到 freetype 標頭檔（字型會壞）"
  grep -q '^#define SONAME_LIBGNUTLS'   "$H" || die "configure 沒找到 gnutls（連線加密會壞）"
  grep -q '^#define SONAME_LIBMOLTENVK' "$H" || die "configure 沒找到 MoltenVK（DXVK 會壞）"
  grep -Eq '^i386_CC *= *.+' "$BUILD/Makefile" || die "沒有 32 位元那半邊（Steam 會壞）"
  if have_gst; then
    grep -q '^#define HAVE_FFMPEG 1' "$H" || die "configure 沒找到 FFmpeg（影片會壞）"
    grep -Eq '^GSTREAMER_LIBS *= *.+' "$BUILD/Makefile" || die "configure 沒找到 GStreamer（影片會壞）"
  fi
  if have_sdl; then
    grep -q '^#define SONAME_LIBSDL2' "$H" || die "configure 沒找到 SDL2（手把會壞）"
  fi
  ok "configure 檢查通過"

  run_logged wine-make make -C "$BUILD" -j"$JOBS"
  ok "Wine 編好了"
  done_mark wine
fi

# ---------------------------------------------------------------- 4. 安裝到暫存區
if ! is_done install; then
  say "4/6 安裝到暫存區"
  rm -rf "$STAGE"
  run_logged wine-install make -C "$BUILD" -j"$JOBS" install-lib DESTDIR="$STAGE"
  [ -x "$STAGE$PREFIX/lib/wine/x86_64-unix/wine" ] || die "找不到 lib/wine/x86_64-unix/wine"
  [ -d "$STAGE$PREFIX/lib/wine/i386-windows" ] || die "找不到 i386-windows"
  done_mark install
fi

# ---------------------------------------------------------------- 5. 圖形與附加元件
if ! is_done payload; then
  say "5/6 下載 DXVK、DXMT、wine-mono、wine-gecko"
  fetch "$DXVK_MAC_URL" "$DXVK_MAC_DIR.tar.gz"         "$DXVK_MAC_SHA256"
  fetch "$DXVK_UP_URL"  "dxvk-$DXVK_VERSION.tar.gz"    "$DXVK_UP_SHA256"
  fetch "$DXMT_URL"     "dxmt-v$DXMT_VERSION.tar.gz"   "$DXMT_SHA256"
  rm -rf "$WORK/payload"; mkdir -p "$WORK/payload"
  tar -xzf "$DL/$DXVK_MAC_DIR.tar.gz"       -C "$WORK/payload"
  tar -xzf "$DL/dxvk-$DXVK_VERSION.tar.gz"  -C "$WORK/payload"
  tar -xzf "$DL/dxmt-v$DXMT_VERSION.tar.gz" -C "$WORK/payload"

  ADD="$WINESRC/dlls/appwiz.cpl/addons.c"
  MONO_VER=$(sed -n 's/^#define MONO_VERSION "\(.*\)"/\1/p' "$ADD")
  GECKO_VER=$(sed -n 's/^#define GECKO_VERSION "\(.*\)"/\1/p' "$ADD")
  echo "  mono ${MONO_VER}、gecko $GECKO_VER"
  case "$MONO_VER" in
    10.4.1) MONO_SHA=a16606ef0724202e6a6848ece6e0cbba64d11e2f11aefe744af1d93c6d9f99bb ;;
    11.2.0) MONO_SHA=c9fb2e2823acf30b000b8806177db0f40751786136dd3f8fb2be7897b1643d06 ;;
    11.3.0) MONO_SHA=54a1b0111c3fe4b785eae688af94d27e64995707ad648b6fee8000381b80d298 ;;
    *) MONO_SHA="" ;;
  esac
  case "$GECKO_VER" in
    2.47.4) G86=2cfc8d5c948602e21eff8a78613e1826f2d033df9672cace87fed56e8310afb6
            G64=fd88fc7e537d058d7a8abf0c1ebc90c574892a466de86706a26d254710a82814 ;;
    *) G86=""; G64="" ;;
  esac
  fetch "https://dl.winehq.org/wine/wine-mono/$MONO_VER/wine-mono-$MONO_VER-x86.tar.xz" \
        "wine-mono-$MONO_VER-x86.tar.xz" "$MONO_SHA"
  fetch "https://dl.winehq.org/wine/wine-gecko/$GECKO_VER/wine-gecko-$GECKO_VER-x86.tar.xz" \
        "wine-gecko-$GECKO_VER-x86.tar.xz" "$G86"
  fetch "https://dl.winehq.org/wine/wine-gecko/$GECKO_VER/wine-gecko-$GECKO_VER-x86_64.tar.xz" \
        "wine-gecko-$GECKO_VER-x86_64.tar.xz" "$G64"
  echo "MONO_VER=$MONO_VER GECKO_VER=$GECKO_VER" > "$WORK/payload/addons.env"
  cp "$INFO.sources" "$INFO.sources.keep"
  done_mark payload
fi

# ---------------------------------------------------------------- 6. 組成 Whisky 引擎
say "6/6 組成 Whisky 引擎資料夾（Libraries）"
# shellcheck disable=SC1091
source "$WORK/payload/addons.env"
rm -rf "$PKG"; mkdir -p "$PKG/Libraries/Wine"
L="$PKG/Libraries"
W="$L/Wine"
cp -R "$STAGE$PREFIX/bin"   "$W/bin"
cp -R "$STAGE$PREFIX/lib"   "$W/lib"
cp -R "$STAGE$PREFIX/share" "$W/share"

# wine-mono / wine-gecko：解開放進 share/wine，每個 bottle 就不用各裝一份
mkdir -p "$W/share/wine/mono" "$W/share/wine/gecko"
tar -xJf "$DL/wine-mono-$MONO_VER-x86.tar.xz"         -C "$W/share/wine/mono"
tar -xJf "$DL/wine-gecko-$GECKO_VER-x86.tar.xz"       -C "$W/share/wine/gecko"
tar -xJf "$DL/wine-gecko-$GECKO_VER-x86_64.tar.xz"    -C "$W/share/wine/gecko"

# Wine 11 的啟動程式在 lib/wine/x86_64-unix/wine；Whisky 呼叫 bin/wine64，用捷徑接過去
for n in wine wine64 wineloader; do
  ln -sf ../lib/wine/x86_64-unix/wine "$W/bin/$n"
done

# DXMT：winemetal 放進 Wine 內建區；d3d11/dxgi/d3d10core 放 Libraries/DXMT，
# 讓 Whisky 依每個 bottle 的選擇複製進去
DXMT="$WORK/payload/v$DXMT_VERSION"
[ -d "$DXMT/x86_64-windows" ] || die "DXMT 壓縮檔格式變了"
cp -R "$DXMT/x86_64-unix/." "$W/lib/wine/x86_64-unix/"
cp "$DXMT/x86_64-windows/winemetal.dll" "$W/lib/wine/x86_64-windows/"
[ -f "$DXMT/i386-windows/winemetal.dll" ] && cp "$DXMT/i386-windows/winemetal.dll" "$W/lib/wine/i386-windows/"
mkdir -p "$L/DXVK" "$L/DXMT"
cp -R "$WORK/payload/$DXVK_MAC_DIR/." "$L/DXVK/"
cp "$WORK/payload/dxvk-$DXVK_VERSION/x32/dxgi.dll" "$L/DXVK/x32/dxgi.dll"
cp -R "$DXMT/x86_64-windows" "$L/DXMT/x64"
cp -R "$DXMT/i386-windows"   "$L/DXMT/x32"
# 拿掉 DXMT 三個 dll 的「Wine 內建」記號，Whisky 才會當成原生 dll 用
for a in x64 x32; do
  for d in d3d11.dll d3d10core.dll dxgi.dll; do
    f="$L/DXMT/$a/$d"; [ -f "$f" ] || continue
    printf '\016\037\272\016\000\264\011\315\041\270\001\114\315\041\220\220' \
      | dd of="$f" bs=1 seek=64 conv=notrunc status=none
    if dd if="$f" bs=1 skip=64 count=16 status=none | grep -q 'Wine builtin'; then
      die "$f 的內建記號沒拿掉"
    fi
  done
done
[ -f "$DXMT/LICENSE" ] && cp "$DXMT/LICENSE" "$L/DXMT/LICENSE"

# 拿掉 Windows 那半邊的除錯資訊（省下幾百 MB）
find "$W/lib/wine" -path '*-windows/*.a' -delete
find "$W/lib/wine" -path '*-windows/*' -type f -print0 \
  | xargs -0 -n 64 x86_64-w64-mingw32-strip --strip-debug 2>/dev/null || true

# 把依賴的 dylib 放進 Wine/lib，路徑改成相對的，整包搬到哪都能用
WL="$W/lib"
for f in "$DEPS"/lib/*.dylib; do
  cp -a "$f" "$WL/"
done
fix_refs() {   # 檔案 相對路徑前綴
  local f="$1" pre="$2" ref
  chmod u+w "$f" 2>/dev/null || true
  for ref in $(otool -L "$f" 2>/dev/null | awk 'NR>1{print $1}' | grep "^$DEPS/lib/" || true); do
    install_name_tool -change "$ref" "$pre/$(basename "$ref")" "$f" 2>/dev/null || true
  done
}
for f in "$WL"/*.dylib; do
  [ -L "$f" ] && continue
  chmod u+w "$f"
  install_name_tool -id "@loader_path/$(basename "$f")" "$f" 2>/dev/null || true
  fix_refs "$f" "@loader_path"
done
for f in "$W"/lib/wine/x86_64-unix/*.so "$W/lib/wine/x86_64-unix/wine" "$W/bin/wineserver"; do
  [ -f "$f" ] || continue
  fix_refs "$f" "@loader_path/../.."
  install_name_tool -add_rpath "@loader_path/../../" "$f" 2>/dev/null || true
done
# GStreamer／FFmpeg：外掛與函式庫帶進 Wine/lib，路徑改成相對的
VIDEO=false
if have_gst && [ -f "$W/lib/wine/x86_64-unix/winegstreamer.so" ]; then
  python3 "$ROOT/build/bundle_gst.py" "$W" "$GST_FW" "$GST_PLUGINS" || die "GStreamer 打包失敗"
  VIDEO=true
fi
CONTROLLER=false
[ -e "$WL/libSDL2-2.0.0.dylib" ] && CONTROLLER=true

# 改過的 Mach-O 都要重新簽名（臨時簽名），不然 macOS 不給載入
find "$W" -type f \( -name '*.dylib' -o -name '*.so' -o -path '*/bin/*' -o -name wine \) -print0 \
  | while IFS= read -r -d '' f; do
      file "$f" | grep -q Mach-O && codesign -f -s - "$f" 2>/dev/null || true
    done

# 檢查：不能再有指向編譯機器的絕對路徑
bad=$(find "$W" -type f \( -name '*.dylib' -o -name '*.so' \) -print0 \
  | xargs -0 otool -L 2>/dev/null | grep -E "^[[:space:]]+($WORK|/opt/homebrew|/usr/local/|/Library/Frameworks/GStreamer)" || true)
[ -z "$bad" ] || { echo "$bad" | head; die "還有指向這台機器的路徑，整包搬走會壞"; }

# msync（比較省 CPU 的同步方式）：原始碼有支援才打開
MSYNC=false
grep -rqs "WINEMSYNC" "$WINESRC/dlls/ntdll/unix/" && MSYNC=true

WINE_VER="$("$W/bin/wine64" --version 2>/dev/null || true)"
[ -n "$WINE_VER" ] || die "bin/wine64 --version 跑不起來"
ok "$WINE_VER"

V="$ENGINE_MAJOR.$ENGINE_MINOR.$ENGINE_REV"
cat > "$L/WhiskyWineVersion.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>version</key>
  <dict>
    <key>major</key><integer>$ENGINE_MAJOR</integer>
    <key>minor</key><integer>$ENGINE_MINOR</integer>
    <key>patch</key><integer>$ENGINE_REV</integer>
  </dict>
  <key>dxvkVersion</key><string>$DXVK_VERSION</string>
  <key>dxmtVersion</key><string>$DXMT_VERSION</string>
  <key>msyncCapable</key><$MSYNC/>
  <key>gptkCapable</key><false/>
  <key>videoPlayback</key><$VIDEO/>
  <key>controllerSupport</key><$CONTROLLER/>
  <key>builtFrom</key><string>crossover-sources-$CX_VERSION</string>
  <key>engineName</key><string>MacGameWine $V</string>
</dict>
</plist>
PLIST
plutil -lint "$L/WhiskyWineVersion.plist" >/dev/null || die "版本檔格式錯"

# 授權文件：Wine 是 LGPL，DXVK 是 zlib，DXMT 是 MIT
mkdir -p "$L/licenses"
cp "$WINESRC/COPYING.LIB" "$L/licenses/wine-COPYING.LIB" 2>/dev/null || true
cp "$WINESRC/LICENSE"     "$L/licenses/wine-LICENSE"     2>/dev/null || true
cp "$WORK/payload/$DXVK_MAC_DIR/LICENSE" "$L/licenses/dxvk-LICENSE" 2>/dev/null || true

TAR="$OUT/Libraries.tar.gz"
rm -f "$TAR"
( cd "$PKG" && COPYFILE_DISABLE=1 tar --no-xattrs -czf "$TAR" Libraries )
SHA="$(shasum -a 256 "$TAR" | cut -d' ' -f1)"
{
  echo "MacGameWine 引擎 $V"
  echo "built: $(date -u '+%Y-%m-%d %H:%M UTC')"
  echo "wine: $WINE_VER"
  echo "from: crossover-sources-$CX_VERSION"
  echo "dxvk-macOS $DXVK_VERSION, dxmt $DXMT_VERSION, MoltenVK $MOLTENVK_VERSION"
  echo "msync: $MSYNC"
  echo "影片（GStreamer ${GST_VERSION}）: $VIDEO"
  echo "手把（SDL2 ${SDL2_VERSION}）: $CONTROLLER"
  echo "Libraries.tar.gz sha256=$SHA"
  echo "size: $(du -h "$TAR" | cut -f1)"
  echo
  echo "下載來源："
  sort -u "$INFO.sources"
} > "$INFO"
cat "$INFO"
ok "完成：$TAR"
