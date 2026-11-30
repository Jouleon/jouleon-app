#!/usr/bin/env bash
# Checks an Android package (V11-INT-01): every expected ABI carries libjouleon_ffi.so, and the
# library needs only libraries that Android ships (llama.cpp links libc++ statically, so a
# missing libc++_shared.so cannot crash the app at start).
#
#   scripts/package/check-android.sh <app.apk|app.aab> [abi ...]
#
# Default ABIs: arm64-v8a armeabi-v7a x86_64. Needs unzip and llvm-readelf (from the NDK:
# $ANDROID_NDK_HOME or the newest NDK under $ANDROID_HOME/ndk).
set -euo pipefail

pkg=${1:?usage: check-android.sh <app.apk|app.aab> [abi ...]}
shift
abis=("$@")
((${#abis[@]})) || abis=(arm64-v8a armeabi-v7a x86_64)

readelf=$(command -v llvm-readelf || true)
if [[ -z "$readelf" ]]; then
  ndk=${ANDROID_NDK_HOME:-}
  if [[ -z "$ndk" && -n "${ANDROID_HOME:-}" ]]; then
    ndk=$(ls -d "$ANDROID_HOME"/ndk/* 2>/dev/null | sort -V | tail -1)
  fi
  readelf="$ndk/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-readelf"
fi
[[ -x "$readelf" ]] || { echo "check-android.sh: llvm-readelf not found" >&2; exit 1; }

# Libraries in the Android NDK's stable system set that libjouleon_ffi.so may need.
allowed=" libc.so libm.so libdl.so liblog.so libandroid.so "

prefix=lib
[[ "$pkg" == *.aab ]] && prefix=base/lib
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
unzip -q "$pkg" "$prefix/*" -d "$tmp"

status=0
for abi in "${abis[@]}"; do
  so="$tmp/$prefix/$abi/libjouleon_ffi.so"
  if [[ ! -f "$so" ]]; then
    echo "missing: $prefix/$abi/libjouleon_ffi.so" >&2
    status=1
    continue
  fi
  needed=$("$readelf" -d "$so" | sed -n 's/.*Shared library: \[\(.*\)\]/\1/p')
  for lib in $needed; do
    if [[ "$allowed" != *" $lib "* ]]; then
      echo "$abi: libjouleon_ffi.so needs $lib, which Android does not ship" >&2
      status=1
    fi
  done
  echo "$abi: libjouleon_ffi.so ok ($(du -h "$so" | cut -f1); needs: $(echo $needed))"
done
exit $status
