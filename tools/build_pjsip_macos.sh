#!/bin/bash
# Builds PJSIP (static, audio only, Darwin SSL for TLS) for the Mac this runs on and gathers everything the VOXPHONE
# macOS plugin links in build/pjsip_mac (include/ and lib/). Needs: Xcode command line tools (xcode-select --install), git.
#
#   bash tools/build_pjsip_macos.sh            # first time (about 10 minutes)
#   bash tools/build_pjsip_macos.sh --clean    # rebuild everything (after changing the settings below)
#
# PJSIP is GPLv2 or a paid commercial licence from Teluu: read it before you distribute VOXPHONE.
set -euo pipefail

TAG="${PJ_VERSION:-2.15}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/build/pjproject_mac_src"
OUT="$ROOT/build/pjsip_mac"
CLEAN=0
[ "${1:-}" = "--clean" ] && CLEAN=1

command -v git  >/dev/null || { echo "git is missing"; exit 1; }
command -v clang >/dev/null || { echo "Xcode command line tools are missing: run  xcode-select --install"; exit 1; }

if [ ! -d "$SRC/.git" ]; then
  mkdir -p "$ROOT/build"
  git clone --depth 1 --branch "$TAG" https://github.com/pjsip/pjproject.git "$SRC"
fi
if [ -n "${PJ_SHA256:-}" ]; then :; fi   # reserved: source checksum

cat > "$SRC/pjlib/include/pj/config_site.h" <<'CFG'
#define PJ_HAS_IPV6                  1
#define PJMEDIA_HAS_VIDEO            0
#define PJSUA_MAX_CALLS              8
#define PJSUA_MAX_ACC                8
#define PJMEDIA_HAS_G711_CODEC       1
#define PJMEDIA_HAS_G722_CODEC       1
#define PJMEDIA_HAS_GSM_CODEC        1
#define PJMEDIA_HAS_ILBC_CODEC       1
#define PJMEDIA_HAS_SPEEX_CODEC      1
#define PJMEDIA_HAS_L16_CODEC        1
#define PJMEDIA_HAS_SRTP             1
CFG

cd "$SRC"
if [ "$CLEAN" = "1" ]; then make distclean >/dev/null 2>&1 || true; rm -rf "$OUT"; fi
# Minimum macOS the engine supports (same as the app).
export CFLAGS="-mmacosx-version-min=11.0 -O2 -g0"
export CXXFLAGS="$CFLAGS"
export LDFLAGS="-mmacosx-version-min=11.0"
if [ ! -f build.mak ]; then
  ./configure --prefix="$OUT" --disable-video --disable-sdl --disable-ffmpeg --disable-v4l2 \
              --disable-openh264 --disable-vpx --disable-opencore-amr --disable-libyuv
fi
make dep
make -j"$(sysctl -n hw.ncpu)"
make install

# Normalise the library names (strip the "-arm64-apple-darwinNN" suffix) so that the plugin can link them by plain name.
mkdir -p "$OUT/lib"
for dir in "$OUT/lib" ; do
  for f in "$dir"/lib*.a; do
    [ -e "$f" ] || continue
    b="$(basename "$f")"
    case "$b" in libpjproject*) continue;; esac
    n="$(echo "$b" | sed -E 's/-[A-Za-z0-9_]+-apple-darwin[0-9.]*\.a$/.a/')"
    [ "$n" = "$b" ] || cp -f "$f" "$dir/$n"
  done
done
# the original suffixed copies and the combined libpjproject are not needed (and would be linked twice)
find "$OUT/lib" -name 'lib*-apple-darwin*.a' -delete
find "$OUT/lib" -name 'libpjproject*' -delete

n=$(ls "$OUT"/lib/lib*.a 2>/dev/null | wc -l | tr -d ' ')
[ "$n" -ge 10 ] || { echo "Only $n libraries were produced in $OUT/lib (expected 10 or more)."; exit 1; }
[ -f "$OUT/include/pjsua2.hpp" ] || { echo "pjsua2.hpp is missing in $OUT/include"; exit 1; }
echo "PJSIP ready: $n libraries in $OUT/lib"
