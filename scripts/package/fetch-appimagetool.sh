#!/usr/bin/env bash
# Downloads pinned releases of appimagetool and the AppImage type-2 runtime (both MIT,
# https://github.com/AppImage), checks their SHA-256 and prints the folder that holds them.
#
#   scripts/package/fetch-appimagetool.sh [dir]     dir defaults to app/build/appimage-tools
#
# Both are build tools: appimagetool packs the AppDir, the runtime is the small loader in front
# of the squashfs image. Passing the runtime explicitly (--runtime-file) keeps appimagetool from
# downloading the unpinned "continuous" runtime. To update, change version and hash together.
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
dir=${1:-"$root/app/build/appimage-tools"}

tool_url=https://github.com/AppImage/appimagetool/releases/download/1.9.0/appimagetool-x86_64.AppImage
tool_sha256=46fdd785094c7f6e545b61afcfb0f3d98d8eab243f644b4b17698c01d06083d1
runtime_url=https://github.com/AppImage/type2-runtime/releases/download/20251108/runtime-x86_64
runtime_sha256=2fca8b443c92510f1483a883f60061ad09b46b978b2631c807cd873a47ec260d

mkdir -p "$dir"
fetch() {
  local url=$1 sha=$2 file=$3
  if [[ ! -f "$file" ]] || ! echo "$sha  $file" | sha256sum -c --status; then
    curl -fsSL --retry 3 -o "$file.part" "$url"
    if ! echo "$sha  $file.part" | sha256sum -c --status; then
      echo "fetch-appimagetool.sh: checksum mismatch for $url" >&2
      rm -f "$file.part"
      exit 1
    fi
    mv "$file.part" "$file"
  fi
  chmod +x "$file"
}
fetch "$tool_url" "$tool_sha256" "$dir/appimagetool"
fetch "$runtime_url" "$runtime_sha256" "$dir/runtime-x86_64"
echo "$dir"
