#!/usr/bin/env bash
# Build the same Swift code as Pulse for each ABI selected by Gradle.
set -euo pipefail
cd "$(dirname "$0")/.."
configuration="$1"
shift
: "${ANDROID_NDK_HOME:?Set ANDROID_NDK_HOME to the Android NDK matching the Swift SDK}"
sdk="swift-$(swift --version | awk 'NR == 1 { print $3 }')-RELEASE_android"
options=()
if [[ -n "${SWIFT_SDKS_PATH:-}" ]]; then options+=(--swift-sdks-path "$SWIFT_SDKS_PATH"); fi
sysroot="$(find "$ANDROID_NDK_HOME/toolchains/llvm/prebuilt" -mindepth 1 -maxdepth 1 -type d -print -quit)/sysroot"
# A SwiftPM debug library embeds absolute build and module paths in its ELF
# metadata. Ship an optimized native core in both APKs. Only the experimental
# Android variant can opt into the offline test panels.
if [[ "$configuration" == debug ]]; then options+=(-Xswiftc -DDEBUG); fi
for abi; do
    case "$abi" in
        arm64-v8a) cpu=aarch64 ;;
        x86_64) cpu=x86_64 ;;
        *) echo "Unsupported ABI $abi" >&2; exit 1 ;;
    esac
    cache="Android/build/swift/$configuration/$abi"
    dest="Android/build/native/$configuration/$abi"
    args=("${options[@]}" --swift-sdk "$sdk" --triple "$cpu-unknown-linux-android28" --scratch-path "$cache"
        -c release --product PulseAndroid --static-swift-stdlib
        -Xlinker -lssl -Xlinker -lcrypto -Xlinker -lz -Xlinker --no-undefined
        -Xlinker -z -Xlinker max-page-size=16384)
    swift build "${args[@]}"
    library="$(swift build "${args[@]}" --show-bin-path)/libPulseAndroid.so"
    mkdir -p "$dest"
    cp "$library" "$sysroot/usr/lib/$cpu-linux-android/libc++_shared.so" "$dest/"
    "$sysroot/../bin/llvm-strip" --strip-unneeded "$dest"/{libPulseAndroid,libc++_shared}.so
done
