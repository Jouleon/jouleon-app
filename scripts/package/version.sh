#!/usr/bin/env bash
# Prints the version string used in package file names.
#
#   scripts/package/version.sh            pubspec version, e.g. 0.1.0
#   scripts/package/version.sh v0.1.0     checks that the tag matches app/pubspec.yaml and
#                                         prints 0.1.0; exits 1 on a mismatch
#
# The app version has a single source: `version:` in app/pubspec.yaml (Flutter writes it into
# the Linux, Windows and macOS builds). The workspace version of jouleon-ffi in Cargo.toml must
# be the same (the product version, multi-repo split R5), and a release tag must agree with it.
set -euo pipefail
cd "$(dirname "$0")/../.."

pubspec=$(sed -n 's/^version:[[:space:]]*\([^[:space:]#]*\).*/\1/p' app/pubspec.yaml)
# Drop a "+build" suffix for file names.
pubspec=${pubspec%%+*}
if [[ -z "$pubspec" ]]; then
  echo "version.sh: no version in app/pubspec.yaml" >&2
  exit 1
fi

cargo=$(sed -n '/^\[workspace.package\]/,/^\[/s/^version[[:space:]]*=[[:space:]]*"\([^"]*\)".*/\1/p' Cargo.toml)
if [[ "$cargo" != "$pubspec" ]]; then
  echo "version.sh: Cargo.toml workspace version $cargo does not match app/pubspec.yaml version $pubspec" >&2
  exit 1
fi

if [[ $# -gt 0 && -n "$1" ]]; then
  tag=${1#refs/tags/}
  tag=${tag#v}
  # A pre-release suffix in the tag (v0.1.0-alpha, v0.3.0-beta.1) only labels the GitHub
  # release; the packages carry the pubspec version.
  tag=${tag%%-*}
  if [[ "$tag" != "$pubspec" ]]; then
    echo "version.sh: tag v$tag does not match app/pubspec.yaml version $pubspec" >&2
    exit 1
  fi
fi
echo "$pubspec"
