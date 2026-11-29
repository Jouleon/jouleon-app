#!/usr/bin/env bash
# Smoke test for the Linux release bundle: starts the app under a virtual X server and checks
# that it is still running after a few seconds (catches missing libraries, a Rust library that
# does not load in RustLib.init(), and crashes during the first frame).
#
#   scripts/package/smoke-linux.sh [bundle-dir | file.AppImage] [seconds]
#
# Needs xvfb-run (Debian/Ubuntu package `xvfb`). bundle-dir defaults to
# app/build/linux/x64/release/bundle, seconds to 8. An AppImage is started with
# --appimage-extract-and-run, so the host needs no FUSE.
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
target=${1:-"$root/app/build/linux/x64/release/bundle"}
seconds=${2:-8}
if [[ -f "$target" && "$target" == *.AppImage ]]; then
  bin=$target
  args=(--appimage-extract-and-run)
else
  bin="$target/Jouleon"
  args=()
fi
[[ -x "$bin" ]] || { echo "smoke-linux.sh: missing or not executable: $bin" >&2; exit 1; }

log=$(mktemp)
trap 'rm -f "$log"' EXIT
# setsid: own process group, so the app and Xvfb can be stopped together.
setsid xvfb-run -a -s "-screen 0 1280x800x24" "$bin" "${args[@]}" >"$log" 2>&1 &
pid=$!
sleep "$seconds"
if kill -0 "$pid" 2>/dev/null; then
  echo "smoke-linux.sh: jouleon still running after ${seconds}s - OK"
  kill -TERM -- "-$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  exit 0
fi
wait "$pid" && status=0 || status=$?
echo "smoke-linux.sh: jouleon exited within ${seconds}s (status $status). Output:" >&2
cat "$log" >&2
exit 1
