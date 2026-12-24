# Web demo (v2.5.0)

Files of the Flutter web build (`scripts/web/build.sh`). Entry point: `lib/main_web.dart`.

- `index.html`, `manifest.json`, `favicon.png`, `icons/`: page shell; icons from
  `app/linux/packaging/icons` (Jouleon logo).
- `coi-serviceworker.js`: [coi-serviceworker](https://github.com/gzuidhof/coi-serviceworker)
  0.1.7, MIT licence, Copyright (c) 2021 Guido Zuidhof. Unchanged copy from npm. It makes the
  page cross-origin isolated on hosts that cannot set COOP/COEP headers (GitHub Pages), which the
  threaded WebAssembly build of the Rust core needs.
- `flutter_bootstrap.js`: loader template without Flutter's own service worker (it would
  replace coi-serviceworker.js at the same scope and the page would reload in a loop).
- `webllm/`: the assistant's language model ([docs/web-demo.md](../../docs/web-demo.md#the-assistant)).
  `assistant.js` (addresses, hashes, loading, replies) and `worker.js` are ours; `web-llm.js` with
  its licence is [WebLLM](https://github.com/mlc-ai/web-llm) (Apache-2.0), fetched by
  `scripts/web/webllm.sh`, not committed.
- `pkg/`: the WebAssembly build of `jouleon-ffi` (`flutter_rust_bridge_codegen
  build-web`); generated, not committed.
