#!/usr/bin/env bash
# Prints the Android versionCode for the app version in app/pubspec.yaml (V11-INT-01):
#
#   major * 1000000 + minor * 10000 + patch * 100      1.1.0 -> 1010000, 1.2.3 -> 1020300
#
# Google Play needs a strictly increasing versionCode per upload; the last two digits stay free
# for a re-upload of the same version (pass it as $1: android-version-code.sh 1 -> 1010001).
set -euo pipefail
cd "$(dirname "$0")/../.."

version=$(scripts/package/version.sh)
IFS=. read -r major minor patch <<<"$version"
extra=${1:-0}
if ! [[ "$major$minor$patch$extra" =~ ^[0-9]+$ ]] || ((minor > 99 || patch > 99 || extra > 99)); then
  echo "android-version-code.sh: cannot map version $version (+$extra) to a versionCode" >&2
  exit 1
fi
echo $((major * 1000000 + minor * 10000 + patch * 100 + extra))
