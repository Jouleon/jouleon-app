#!/usr/bin/env bash
# Packages a finished `flutter build <platform> --release` into a distributable archive.
#
#   scripts/package/package.sh linux   [out-dir]   -> jouleon-<version>-linux-x64.tar.gz
#   scripts/package/package.sh windows [out-dir]   -> jouleon-<version>-windows-x64.zip
#   scripts/package/package.sh macos   [out-dir]   -> jouleon-<version>-macos.dmg (unsigned)
#
# Run `flutter build <platform> --release` in app/ first. out-dir defaults to app/build/dist/ (git-ignored).
# The version comes from app/pubspec.yaml (scripts/package/version.sh).
# Windows: run from Git Bash (uses PowerShell's Compress-Archive). macOS: needs hdiutil.
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"

platform=${1:?usage: package.sh linux|windows|macos [out-dir]}
out=${2:-"$root/app/build/dist"}
mkdir -p "$out"
out="$(cd "$out" && pwd)"
version=$("$root/scripts/package/version.sh")
name="jouleon-$version"
build="$root/app/build"

die() { echo "package.sh: $*" >&2; exit 1; }

case "$platform" in
  linux)
    bundle="$build/linux/x64/release/bundle"
    [[ -x "$bundle/jouleon" ]] || die "missing $bundle/jouleon (run: cd app && flutter build linux --release)"
    [[ -f "$bundle/lib/libjouleon_ffi.so" ]] || die "Rust library missing from $bundle/lib"
    file="$out/$name-linux-x64.tar.gz"
    # Top-level folder jouleon-<version>/ so unpacking does not spill files.
    tar -C "$bundle/.." -czf "$file" --transform "s,^bundle,$name," bundle
    ;;
  windows)
    bundle="$build/windows/x64/runner/Release"
    [[ -f "$bundle/jouleon.exe" ]] || die "missing $bundle/jouleon.exe (run: cd app && flutter build windows --release)"
    [[ -f "$bundle/jouleon_ffi.dll" ]] || die "Rust library jouleon_ffi.dll missing from $bundle"
    file="$out/$name-windows-x64.zip"
    stage="$out/.stage-windows"
    rm -rf "$stage" "$file"
    mkdir -p "$stage"
    cp -R "$bundle" "$stage/$name"
    (cd "$stage" && powershell.exe -NoProfile -NonInteractive -Command \
      "Compress-Archive -Path '$name' -DestinationPath '$name-windows-x64.zip'")
    mv "$stage/$name-windows-x64.zip" "$file"
    rm -rf "$stage"
    ;;
  macos)
    app="$build/macos/Build/Products/Release/jouleon.app"
    [[ -d "$app" ]] || die "missing $app (run: cd app && flutter build macos --release)"
    file="$out/$name-macos.dmg"
    stage="$out/.stage-macos"
    rm -rf "$stage" "$file"
    mkdir -p "$stage"
    cp -R "$app" "$stage/"
    ln -s /Applications "$stage/Applications"
    # Unsigned, not notarised: Gatekeeper asks the user to confirm on first start.
    # hdiutil sometimes fails with "Resource busy" on CI runners; retry a few times.
    for attempt in 1 2 3; do
      hdiutil create -volname "Jouleon $version" -srcfolder "$stage" -ov -format UDZO "$file" && break
      [[ $attempt -lt 3 ]] || die "hdiutil create failed"
      sleep 5
    done
    rm -rf "$stage"
    ;;
  *)
    die "unknown platform '$platform' (linux, windows or macos)"
    ;;
esac
echo "$file"
