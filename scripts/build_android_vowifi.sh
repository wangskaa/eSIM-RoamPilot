#!/bin/bash
# Source-only Android build for the embedded mobilecore VoWiFi engine (.aar).
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_DIR"

TARGETS="${VOWIFI_ANDROID_TARGETS:-android/arm64}"
ANDROID_API="${VOWIFI_ANDROID_API:-24}"
OUT_AAR="local_packages/proletarius_vowifi/android/libs/mobilecore.aar"

command -v go >/dev/null
command -v gomobile >/dev/null
command -v gobind >/dev/null

mkdir -p mobilecore/build local_packages/proletarius_vowifi/android/libs

# Cross-compile static libopencore-amrnb.a (pure C99, zero libc++ dependency) for android-arm64 if missing
AMR_ROOT="$PROJECT_DIR/mobilecore/third_party/opencore-amr"
AMR_PREBUILT="$AMR_ROOT/prebuilt/android-arm64"
AMR_LIB="$AMR_PREBUILT/lib/libopencore-amrnb.a"
AMR_INC="$AMR_PREBUILT/include/opencore-amrnb"

if [ ! -f "$AMR_LIB" ]; then
  NDK_DIR="${ANDROID_NDK_HOME:-${ANDROID_NDK_ROOT:-}}"
  if { [ -z "$NDK_DIR" ] || [ ! -d "$NDK_DIR" ]; } && [ -n "${ANDROID_HOME:-}" ] && [ -d "$ANDROID_HOME/ndk" ]; then
    NDK_DIR="$(ls -1d "$ANDROID_HOME/ndk"/* 2>/dev/null | sort -V | tail -n 1)"
  fi
  if { [ -z "$NDK_DIR" ] || [ ! -d "$NDK_DIR" ]; } && [ -n "${ANDROID_SDK_ROOT:-}" ] && [ -d "$ANDROID_SDK_ROOT/ndk" ]; then
    NDK_DIR="$(ls -1d "$ANDROID_SDK_ROOT/ndk"/* 2>/dev/null | sort -V | tail -n 1)"
  fi
  if [ -z "$NDK_DIR" ] || [ ! -d "$NDK_DIR" ]; then
    echo "ANDROID_NDK_HOME is required to cross-compile opencore-amrnb (got '${NDK_DIR}')" >&2
    exit 1
  fi
  export ANDROID_NDK_HOME="$NDK_DIR"
  HOST_TAG="$(ls -1 "$NDK_DIR/toolchains/llvm/prebuilt" | head -n 1)"
  LLVM_BIN="$NDK_DIR/toolchains/llvm/prebuilt/$HOST_TAG/bin"
  CLANG="$LLVM_BIN/aarch64-linux-android${ANDROID_API}-clang"
  AR="$LLVM_BIN/llvm-ar"

  OBJ_DIR="$PROJECT_DIR/mobilecore/build/opencore-amrnb-obj"
  rm -rf "$OBJ_DIR"
  mkdir -p "$OBJ_DIR" "$(dirname "$AMR_LIB")" "$AMR_INC"
  cp "$AMR_ROOT/amrnb/interf_enc.h" "$AMR_INC/interf_enc.h"
  cp "$AMR_ROOT/amrnb/interf_dec.h" "$AMR_INC/interf_dec.h"

  AMR_BASE="$AMR_ROOT/opencore/codecs_v2/audio/gsm_amr"
  DEC_DIR="$AMR_BASE/amr_nb/dec"
  ENC_DIR="$AMR_BASE/amr_nb/enc"
  COMMON_DIR="$AMR_BASE/amr_nb/common"
  OSCL_DIR="$AMR_ROOT/oscl"

  INC_ARGS=(
    "-I$OSCL_DIR"
    "-I$DEC_DIR/src"
    "-I$COMMON_DIR/include"
    "-I$DEC_DIR/include"
    "-I$AMR_BASE/common/dec/include"
    "-I$ENC_DIR/src"
    "-I$AMR_ROOT/amrnb"
  )

  IDX=0
  compile_c99() {
    local src="$1"
    IDX=$((IDX + 1))
    local base
    base="$(basename "${src%.cpp}")"
    "$CLANG" -x c -std=c99 -O2 -fPIC -Wno-everything "${INC_ARGS[@]}" -c "$src" -o "$OBJ_DIR/$(printf '%03d' "$IDX")_${base}.o"
  }

  compile_c99 "$AMR_ROOT/amrnb/wrapper.cpp"
  for f in "$DEC_DIR"/src/*.cpp; do
    case "$(basename "$f")" in
      decoder_gsm_amr.cpp|pvgsmamrdecoder.cpp) continue ;;
    esac
    compile_c99 "$f"
  done
  for f in "$ENC_DIR"/src/*.cpp; do
    case "$(basename "$f")" in
      gsmamr_encoder_wrapper.cpp) continue ;;
    esac
    compile_c99 "$f"
  done
  for f in "$COMMON_DIR"/src/*.cpp; do
    case "$(basename "$f")" in
      bits2prm.cpp|copy.cpp|div_32.cpp|l_abs.cpp|r_fft.cpp|vad1.cpp|vad2.cpp) continue ;;
    esac
    compile_c99 "$f"
  done

  "$AR" rcs "$AMR_LIB" "$OBJ_DIR"/*.o
  echo "Built $AMR_LIB ($IDX objects)"
fi

(
  cd mobilecore
  gomobile bind -v \
    -trimpath \
    -ldflags="-s -w" \
    -target="$TARGETS" \
    -androidapi="$ANDROID_API" \
    -javapkg=io.github.wangskaa.esimroampilot.vowifi \
    -o build/mobilecore.aar .
)
cp mobilecore/build/mobilecore.aar "$OUT_AAR"
echo "Android VoWiFi mobilecore.aar built -> $OUT_AAR"
