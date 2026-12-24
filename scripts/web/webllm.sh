#!/usr/bin/env bash
# Puts WebLLM (npm package @mlc-ai/web-llm, Apache-2.0) into app/web/webllm/: the library that
# runs the assistant's language model in the web demo. Called by scripts/web/build.sh. The files
# are generated, not committed; the hash is the one npm publishes for this version. A new version
# may need other compute shaders: see `variants` in app/web/webllm/assistant.js.
set -euo pipefail
cd "$(dirname "$0")/../.."

version="0.2.89"
sha512="DfWwDED9Lrdh3IspBvDiJypGqQ4KVrjz1FYNQc9fqNOyetpk8QvWj75mld8aEaGGWfU1/83yNZw5vFI6599Fxg=="
out="app/web/webllm"

if [[ -f "$out/web-llm.js" && "$(cat "$out/web-llm.version" 2>/dev/null)" == "$version" ]]; then
  exit 0
fi
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
curl -sSfL --retry 4 -o "$tmp/web-llm.tgz" \
  "https://registry.npmjs.org/@mlc-ai/web-llm/-/web-llm-$version.tgz"
got=$(openssl dgst -sha512 -binary "$tmp/web-llm.tgz" | base64 -w0)
[[ "$got" == "$sha512" ]] || {
  echo "web-llm-$version.tgz: unexpected hash $got" >&2
  exit 1
}
tar -xzf "$tmp/web-llm.tgz" -C "$tmp" package/lib/index.js package/LICENSE
# Without the reference to the source map, which is not part of the site.
sed '/^\/\/# sourceMappingURL=/d' "$tmp/package/lib/index.js" >"$out/web-llm.js"
cp "$tmp/package/LICENSE" "$out/web-llm.LICENSE"
echo "$version" >"$out/web-llm.version"
echo "WebLLM $version in $out"
