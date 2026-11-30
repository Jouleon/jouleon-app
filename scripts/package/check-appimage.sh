#!/usr/bin/env bash
# Checks the desktop integration of a built AppImage (V1-INT-01, #157): extracts it and checks
# that
#   - the root holds exactly one desktop entry, valid for desktop-file-validate, that starts
#     `Jouleon` with `Icon=jouleon` and whose StartupWMClass equals the GTK application id in
#     app/linux/CMakeLists.txt (so docks and task bars map the window to the entry's icon);
#   - the root icon jouleon.png and .DirIcon are 256x256 PNGs (what AppImage launchers show);
#   - every hicolor size under usr/share/icons is present and a PNG of its nominal size;
#   - AppRun is executable and starts the bundled Jouleon binary.
#
#   scripts/package/check-appimage.sh dist/jouleon-<version>-linux-x64.AppImage
#
# Needs desktop-file-validate (package desktop-file-utils). No FUSE needed (--appimage-extract).
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
appimage=${1:?usage: check-appimage.sh file.AppImage}
[[ -f "$appimage" ]] || { echo "check-appimage.sh: missing $appimage" >&2; exit 1; }
appimage="$(cd "$(dirname "$appimage")" && pwd)/$(basename "$appimage")"

fail=0
bad() { echo "check-appimage.sh: $*" >&2; fail=1; }

# PNG width and height from the IHDR chunk (bytes 16..23, big endian).
png_size() {
  local hex
  hex=$(od -An -tx1 -j16 -N8 "$1" | tr -d ' \n')
  printf '%dx%d' "$((16#${hex:0:8}))" "$((16#${hex:8:8}))"
}
is_png() { [[ "$(od -An -tx1 -N8 "$1" | tr -d ' \n')" == "89504e470d0a1a0a" ]]; }

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
chmod +x "$appimage"
(cd "$work" && "$appimage" --appimage-extract >/dev/null)
dir="$work/squashfs-root"
[[ -d "$dir" ]] || { echo "check-appimage.sh: extraction failed" >&2; exit 1; }

# Desktop entry.
mapfile -t entries < <(find "$dir" -maxdepth 1 -name '*.desktop')
if [[ ${#entries[@]} -ne 1 ]]; then
  bad "expected one desktop entry at the AppDir root, found ${#entries[@]}"
else
  desktop=${entries[0]}
  desktop-file-validate "$desktop" || bad "desktop-file-validate failed for $(basename "$desktop")"
  key() { sed -n "s/^$1=//p" "$desktop" | head -n1; }
  app_id=$(sed -n 's/^set(APPLICATION_ID "\(.*\)")/\1/p' "$root/app/linux/CMakeLists.txt")
  [[ -n "$app_id" ]] || bad "no APPLICATION_ID in app/linux/CMakeLists.txt"
  [[ "$(key Icon)" == "jouleon" ]] || bad "Icon=$(key Icon), expected jouleon"
  [[ "$(key Exec)" == Jouleon* ]] || bad "Exec=$(key Exec) does not start Jouleon"
  [[ "$(key StartupWMClass)" == "$app_id" ]] ||
    bad "StartupWMClass=$(key StartupWMClass), expected the GTK application id $app_id"
  [[ "$(key Type)" == "Application" ]] || bad "Type=$(key Type)"
fi

# Root icon and .DirIcon.
for f in "$dir/jouleon.png" "$dir/.DirIcon"; do
  if [[ ! -e "$f" ]]; then
    bad "missing $(basename "$f")"
  elif ! is_png "$f"; then
    bad "$(basename "$f") is not a PNG"
  elif [[ "$(png_size "$f")" != "256x256" ]]; then
    bad "$(basename "$f") is $(png_size "$f"), expected 256x256"
  fi
done

# hicolor icon theme sizes.
for size in 16 32 48 64 128 256 512; do
  f="$dir/usr/share/icons/hicolor/${size}x${size}/apps/jouleon.png"
  if [[ ! -f "$f" ]]; then
    bad "missing usr/share/icons/hicolor/${size}x${size}/apps/jouleon.png"
  elif ! is_png "$f" || [[ "$(png_size "$f")" != "${size}x${size}" ]]; then
    bad "hicolor ${size}x${size} icon is not a ${size}x${size} PNG"
  fi
done

# Launcher.
[[ -x "$dir/AppRun" ]] || bad "AppRun missing or not executable"
grep -q '/Jouleon"' "$dir/AppRun" || bad "AppRun does not start Jouleon"
[[ -x "$dir/Jouleon" ]] || bad "Jouleon binary missing at the AppDir root"
[[ -f "$dir/lib/libjouleon_ffi.so" ]] || bad "lib/libjouleon_ffi.so missing"

if [[ $fail -ne 0 ]]; then
  exit 1
fi
echo "check-appimage.sh: desktop entry, icons and launcher of $(basename "$appimage") - OK"
