#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
ndk="${STILL_ANDROID_NDK:-$root/.android-tools/android-ndk-r27d}"
toolchains=("$ndk"/toolchains/llvm/prebuilt/*/bin)
tools="${toolchains[0]}"
if [[ ! -x "$tools/clang" ]]; then
    echo 'Install Android NDK r27d or set STILL_ANDROID_NDK to its directory.' >&2
    exit 1
fi
alias_dir=$(mktemp -d /tmp/still-android-codecs.XXXXXX)
trap 'rm -f "$alias_dir/ndk" && rmdir "$alias_dir"' EXIT
ln -s "$ndk" "$alias_dir/ndk"
toolchains=("$alias_dir"/ndk/toolchains/llvm/prebuilt/*/bin)
tools="${toolchains[0]}"
work="$root/.build/android-codecs"
source="$work/ffmpeg-8.0.1"
out="$root/android/app/build/generated/still-codecs"
mkdir -p "$work" "$out/jniLibs" "$out/assets/licenses"
stamp=$( (shasum -a 256 scripts/build-android-codecs.sh android/app/src/main/cpp/still_audio.c; cat "$ndk/source.properties") | shasum -a 256 | cut -d ' ' -f 1 )
if [[ -f "$out/stamp" && $(cat "$out/stamp") == "$stamp" ]]; then exit 0; fi
archive=Vendor/ffmpeg/ffmpeg-8.0.1.tar.xz
printf '%s  %s\n' '05ee0b03119b45c0bdb4df654b96802e909e0a752f72e4fe3794f487229e5a41' "$archive" | shasum -a 256 -c -
if [[ ! -d "$source" ]]; then tar -xf "$archive" -C "$work"; fi
chmod +x "$source/configure"
cp "$source/COPYING.LGPLv2.1" "$out/assets/licenses/FFmpeg-LGPLv2.1.txt"

build_abi() {
    local abi=$1 arch=$2 target=$3
    local build="$work/$abi" destination="$out/jniLibs/$abi"
    mkdir -p "$build" "$destination"
    cd "$build"
    local cc="$tools/${target}28-clang"
    ln -sfn "$source" src
    ./src/configure --target-os=android --arch="$arch" --enable-cross-compile \
        --cc="$cc" --ld="$cc" --ar="$tools/llvm-ar" --nm="$tools/llvm-nm" \
        --strip="$tools/llvm-strip" --ranlib="$tools/llvm-ranlib" \
        --disable-everything --disable-autodetect --disable-network --disable-doc --disable-debug \
        --disable-programs --disable-avdevice --disable-avfilter --disable-swscale --disable-x86asm \
        --disable-static --enable-shared --enable-small \
        --enable-demuxer=ape,wv,caf,flac,mp3,mov,aac,wav,aiff,ogg \
        --enable-decoder=ape,wavpack,alac,aac,flac,mp3,vorbis,opus,pcm_s8,pcm_u8,pcm_s16le,pcm_s16be,pcm_s24le,pcm_s24be,pcm_s32le,pcm_s32be,pcm_f32le,pcm_f32be,pcm_f64le,pcm_f64be,pcm_alaw,pcm_mulaw \
        --enable-parser=aac,aac_latm,flac,mpegaudio,opus,vorbis \
        --extra-ldflags=-Wl,-z,max-page-size=16384 > configure.log 2>&1
    make -j "${STILL_ANDROID_CODEC_JOBS:-3}" > build.log 2>&1
    local library
    for library in avformat avcodec swresample avutil; do
        "$tools/llvm-strip" -o "$destination/lib$library.so" "lib$library/lib$library.so"
    done
    "$cc" -fPIC -shared -O2 -Wall -Wextra -Wno-unused-parameter -Wl,--no-undefined -Wl,-z,max-page-size=16384 \
        -I "$build" -I "$source" "$root/android/app/src/main/cpp/still_audio.c" -L "$destination" \
        -lavformat -lavcodec -lswresample -lavutil -o "$destination/libstill_audio.so"
    printf 'Built Android audio decoder for %s\n' "$abi"
}
pids=()
build_abi arm64-v8a aarch64 aarch64-linux-android & pids+=("$!")
build_abi armeabi-v7a arm armv7a-linux-androideabi & pids+=("$!")
build_abi x86_64 x86_64 x86_64-linux-android & pids+=("$!")
build_abi x86 x86 i686-linux-android & pids+=("$!")
failed=0
for pid in "${pids[@]}"; do wait "$pid" || failed=1; done
if [[ $failed == 1 ]]; then
    for path in "$work"/*/configure.log "$work"/*/build.log; do
        [[ -f "$path" ]] && tail -8 "$path"
    done
    exit 1
fi
printf '%s' "$stamp" > "$out/stamp"
