#!/bin/sh
# Builds the text finder for each Android processor type into
# android/app/src/main/jniLibs, with the NDK's libomp.so. Needs git,
# CMake with Ninja, and an NDK, whose path is ANDROID_NDK_HOME.
#
#   ANDROID_NDK_HOME=<ndk> tool/text_finder/build.sh
set -eu

commit=7e36d25cb153092ba87a60530455c7376fedf452
here=$(cd "$(dirname "$0")" && pwd)
out=$here/../../android/app/src/main/jniLibs
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

git init -q "$work/ncnn"
cd "$work/ncnn"
git fetch -q --depth 1 https://github.com/Tencent/ncnn "$commit"
git checkout -q FETCH_HEAD

for abi in arm64-v8a armeabi-v7a x86_64; do
  cmake -G Ninja -S "$here" -B "$work/$abi" -DNCNN_DIR="$work/ncnn" \
    -DCMAKE_BUILD_TYPE=Release -DANDROID_ABI="$abi" \
    -DANDROID_PLATFORM=android-29 \
    -DCMAKE_TOOLCHAIN_FILE="$ANDROID_NDK_HOME/build/cmake/android.toolchain.cmake" \
    > "$work/$abi.log"
  cmake --build "$work/$abi" --target textfinder >> "$work/$abi.log"
  mkdir -p "$out/$abi"
  cp "$work/$abi/libtextfinder.so" "$out/$abi/"
  case $abi in
    arm64-v8a) arch=aarch64 ;;
    armeabi-v7a) arch=arm ;;
    *) arch=$abi ;;
  esac
  cp "$ANDROID_NDK_HOME"/toolchains/llvm/prebuilt/*/lib/clang/*/lib/linux/$arch/libomp.so \
    "$out/$abi/"
done
