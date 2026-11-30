#!/usr/bin/env bash
# Packages a finished `flutter build <platform> --release` into a distributable archive.
#
#   scripts/package/package.sh linux    [out-dir]   -> jouleon-<version>-linux-x64.tar.gz
#   scripts/package/package.sh appimage [out-dir]   -> jouleon-<version>-linux-x64.AppImage
#   scripts/package/package.sh windows  [out-dir]   -> jouleon-<version>-windows-x64.zip
#   scripts/package/package.sh msi      [out-dir]   -> jouleon-<version>-windows-x64.msi
#   scripts/package/package.sh macos    [out-dir]   -> jouleon-<version>-macos.dmg (unsigned)
#
# Run `flutter build <platform> --release` in app/ first. out-dir defaults to app/build/dist/ (git-ignored).
# The version comes from app/pubspec.yaml (scripts/package/version.sh).
# Windows: run from Git Bash (uses PowerShell's Compress-Archive). macOS: needs hdiutil.
# appimage: fetches pinned appimagetool + runtime (fetch-appimagetool.sh), needs curl and
# desktop-file-validate (package desktop-file-utils).
# msi: needs the WiX Toolset v5 CLI on PATH (`dotnet tool install --global wix --version 5.0.2`)
# and its UI extension (`wix extension add -g WixToolset.UI.wixext/5.0.2`).
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"

platform=${1:?usage: package.sh linux|appimage|windows|msi|macos [out-dir]}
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
    [[ -x "$bundle/Jouleon" ]] || die "missing $bundle/Jouleon (run: cd app && flutter build linux --release)"
    [[ -f "$bundle/lib/libjouleon_ffi.so" ]] || die "Rust library missing from $bundle/lib"
    file="$out/$name-linux-x64.tar.gz"
    # Top-level folder jouleon-<version>/ so unpacking does not spill files.
    tar -C "$bundle/.." -czf "$file" --transform "s,^bundle,$name," bundle
    ;;
  appimage)
    bundle="$build/linux/x64/release/bundle"
    [[ -x "$bundle/Jouleon" ]] || die "missing $bundle/Jouleon (run: cd app && flutter build linux --release)"
    [[ -f "$bundle/lib/libjouleon_ffi.so" ]] || die "Rust library missing from $bundle/lib"
    tools=$("$root/scripts/package/fetch-appimagetool.sh")
    file="$out/$name-linux-x64.AppImage"
    appdir="$out/.stage-appimage/Jouleon.AppDir"
    rm -rf "$out/.stage-appimage" "$file"
    mkdir -p "$appdir"
    # The Flutter bundle keeps its layout (Jouleon, lib/, data/) at the AppDir root.
    cp -R "$bundle/." "$appdir/"
    cp "$root/app/linux/packaging/jouleon.desktop" "$appdir/jouleon.desktop"
    # Icon: the Linux hicolor icon set (assets/generate_icons.py); 256 px at the AppDir root
    # (desktop entry `Icon=jouleon`, .DirIcon), every size under usr/share/icons for desktops
    # that integrate AppImages.
    icons="$root/app/linux/packaging/icons/hicolor"
    [[ -f "$icons/256x256/apps/jouleon.png" ]] || die "missing $icons/256x256/apps/jouleon.png (run: python3 assets/generate_icons.py)"
    cp "$icons/256x256/apps/jouleon.png" "$appdir/jouleon.png"
    mkdir -p "$appdir/usr/share/icons"
    cp -R "$icons" "$appdir/usr/share/icons/"
    ln -s jouleon.png "$appdir/.DirIcon"
    cat >"$appdir/AppRun" <<'APPRUN'
#!/bin/sh
here="$(dirname "$(readlink -f "$0")")"
exec "$here/Jouleon" "$@"
APPRUN
    chmod +x "$appdir/AppRun"
    # appimagetool is itself an AppImage; extract-and-run avoids needing FUSE on the build host.
    ARCH=x86_64 APPIMAGE_EXTRACT_AND_RUN=1 "$tools/appimagetool" --no-appstream \
      --runtime-file "$tools/runtime-x86_64" "$appdir" "$file" >&2
    rm -rf "$out/.stage-appimage"
    ;;
  windows)
    bundle="$build/windows/x64/runner/Release"
    [[ -f "$bundle/Jouleon.exe" ]] || die "missing $bundle/Jouleon.exe (run: cd app && flutter build windows --release)"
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
  msi)
    bundle="$build/windows/x64/runner/Release"
    [[ -f "$bundle/Jouleon.exe" ]] || die "missing $bundle/Jouleon.exe (run: cd app && flutter build windows --release)"
    [[ -f "$bundle/jouleon_ffi.dll" ]] || die "Rust library jouleon_ffi.dll missing from $bundle"
    command -v wix >/dev/null || die "wix not found (dotnet tool install --global wix --version 5.0.2)"
    file="$out/$name-windows-x64.msi"
    rm -f "$file"
    # Licence page of the setup UI: LICENSE as plain RTF (escape \ { }; the hard-wrapped lines of
    # a paragraph are joined, a blank line ends the paragraph).
    rtf="$out/.license.rtf"
    {
      printf '{\\rtf1\\ansi\\deff0{\\fonttbl{\\f0 Segoe UI;}}\\f0\\fs18\n'
      sed -e 's/\\/\\\\/g' -e 's/{/\\{/g' -e 's/}/\\}/g' "$root/LICENSE" |
        awk '/^[[:space:]]*$/ { printf "\\par\\par\n"; next } { printf "%s ", $0 }'
      printf '\\par}\n'
    } >"$rtf"
    # wix.exe is a native Windows program: hand it Windows paths.
    # WiX v5 `wix build` runs no ICE validation (that is the separate `wix msi validate`), so
    # the per-user ICE38/ICE64/ICE91 warnings need no suppression here (`-sice` is not a
    # `wix build` option and fails with WIX0118).
    wix build -arch x64 \
      -d "Version=$version" \
      -d "BundleDir=$(cygpath -w "$bundle")" \
      -d "IconFile=$(cygpath -w "$root/app/windows/runner/resources/app_icon.ico")" \
      -d "LicenseRtf=$(cygpath -w "$rtf")" \
      -ext WixToolset.UI.wixext \
      -o "$(cygpath -w "$file")" \
      "$(cygpath -w "$root/app/windows/packaging/jouleon.wxs")" >&2
    rm -f "$rtf"
    ;;
  macos)
    app="$build/macos/Build/Products/Release/Jouleon.app"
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
    die "unknown platform '$platform' (linux, appimage, windows, msi or macos)"
    ;;
esac
echo "$file"
