#!/bin/sh
# Builds TinyASR for each Android processor type into
# android/app/src/main/jniLibs. Needs git, Rust with its Android targets, and
# an NDK, whose path is ANDROID_NDK_HOME.
#
#   rustup target add aarch64-linux-android armv7-linux-androideabi x86_64-linux-android
#   ANDROID_NDK_HOME=<ndk> tool/tinyasr/build.sh
set -eu

commit=c2e03f26442ab2e4b9e14c3919a85eede2f86d84
here=$(cd "$(dirname "$0")" && pwd)
out=$here/../../android/app/src/main/jniLibs
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

git clone -q --filter=blob:none --no-checkout https://github.com/dkaraush/tinyasr "$work/src"
cd "$work/src"
git sparse-checkout set --no-cone /src/ /include/ /Cargo.toml /Cargo.lock
git checkout -q "$commit"
git apply "$here/character-times.patch"

bin=$(echo "$ANDROID_NDK_HOME"/toolchains/llvm/prebuilt/*/bin)

build() {
  target=$1 clang=$bin/${2}29-clang abi=$3
  RUSTFLAGS=${4:-} CARGO_TARGET_DIR=$work/target \
    cargo build -q --release --features c-api --target "$target"
  mkdir -p "$out/$abi"
  "$clang" -shared -Wl,--gc-sections -Wl,-z,max-page-size=16384 \
    -Wl,-soname,libtinyasr.so \
    -Wl,--version-script="$here/exports.map" \
    -Wl,-u,tinyasr_load_file -Wl,-u,tinyasr_free \
    -Wl,-u,tinyasr_set_threads -Wl,-u,tinyasr_file_new \
    -Wl,-u,tinyasr_file_push -Wl,-u,tinyasr_file_finish \
    -Wl,-u,tinyasr_file_next -Wl,-u,tinyasr_file_position \
    -Wl,-u,tinyasr_file_free \
    "$work/target/$target/release/libtinyasr.a" \
    -o "$out/$abi/libtinyasr.so" -lm -ldl -llog
  "$bin/llvm-strip" "$out/$abi/libtinyasr.so"
}

build aarch64-linux-android aarch64-linux-android arm64-v8a
build armv7-linux-androideabi armv7a-linux-androideabi armeabi-v7a "-C target-feature=+neon"
build x86_64-linux-android x86_64-linux-android x86_64
