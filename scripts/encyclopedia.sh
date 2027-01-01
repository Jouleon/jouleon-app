#!/usr/bin/env bash
# Copy of the encyclopedia in the app: jouleon/jouleon-encyclopedia, bundle/encyclopedia.json.
#
#   scripts/encyclopedia.sh [path]          copy the bundle of a checkout into the app
#   scripts/encyclopedia.sh --check [path]  fail if the copy differs from the checkout
#
# path: the checkout, by default ../jouleon-encyclopedia next to this repository. Texts are changed
# there, never in the copy.
set -euo pipefail
cd "$(dirname "$0")/.."

check=0
if [[ "${1:-}" == "--check" ]]; then
  check=1
  shift
fi
source="${1:-../jouleon-encyclopedia}/bundle/encyclopedia.json"
copy=app/assets/encyclopedia/encyclopedia.json

if [[ ! -f "$source" ]]; then
  echo "encyclopedia: $source not found; clone jouleon/jouleon-encyclopedia next to this repository or name its path" >&2
  exit 1
fi
if [[ $check -eq 1 ]]; then
  if ! cmp -s "$source" "$copy"; then
    echo "encyclopedia: $copy differs from $source; run scripts/encyclopedia.sh" >&2
    exit 1
  fi
  echo "encyclopedia: the copy is up to date"
else
  cp "$source" "$copy"
  echo "encyclopedia: copied to $copy"
fi
