# Web demo (v2.5.0)

The web demo runs the Jouleon app shell (conversation, commands and eight tabs) in the browser,
without installation. The Rust core (`jouleon-ffi` with `jouleon-core`, `jouleon-library`, `jouleon-io`, `jouleon-fem2d`,
`jouleon-ai`) is compiled to WebAssembly and called through the same `flutter_rust_bridge` API as
on desktop, so every number comes from the same code. User guide:
[docs/user/README.md](user/README.md#web-demo-no-installation).

## What is in it

| In the demo | Desktop and Android only |
|---|---|
| Tabs project, results, report and help: templates, examples, all simulation modes of the templates, results, sweep | 2D field page, magnetics designer |
| Schematic editor and own-circuit projects, also with a controller script | Load profile (mode 4), optimizer, measurement chain |
| Plot page with the curves of the project and of the editor, CSV and image as download; switching edges; conducted emission (EMC) | Git workspace, settings |
| Open (upload) and save (download) `.jouleon` files, schematics and SPICE netlists | Saved conversations, MCP server |
| Typed commands (`f_sw 400k`, `/new`, `/show schematic`), PDF report (download), German and English | Datasheet import, own part library |
| Assistant with a language model in the browser, after a download the visitor agrees to | Other local models, cloud assistant |

Entry point: `app/lib/main_web.dart` with the shell `app/lib/src/web/web_shell.dart` (banner and
the app shell `AssistantShell`). `webDemoViews` lists the tabs the demo has; commands and links
to other pages answer that they are in the desktop app. The browser replaces the file system
through Riverpod overrides
(`app/lib/src/web/web_services.dart`): uploads, downloads, nothing stored between visits but the assistant's language model.
With unsaved changes the browser asks before the page is reloaded or left (`unsavedWorkProvider`
in `web_shell.dart`), and its own right-click menu is off, because the schematic editor has one. The
desktop entry point `app/lib/main.dart` is unchanged.

On `wasm32` the bridge crate has no language model of its own (no llama.cpp, no HTTPS client) and
no MCP server (no sockets); those API functions return an error there
(`jouleon-ffi/src/assistant.rs`, `mcp_host.rs`). The app does not offer them in the demo.

## The assistant

Free questions are answered by **MiniCPM5 2B** (Apache-2.0), which
[WebLLM](https://github.com/mlc-ai/web-llm) (Apache-2.0) runs on the visitor's graphics card
(WebGPU). There is no server: nothing the visitor writes leaves the tab.

- **Consent first.** Until the visitor presses "Load model" or "Load and ask" nothing is requested
  from another site. The offer names the size (1.4 GB). The download shows its progress and can be
  cancelled; the browser keeps the files (Cache API), so the next visit only prepares the model
  and a cancelled download goes on where it ended.
  The bin button in the sidebar deletes them.
- **Where it can run.** `check()` in `app/web/webllm/assistant.js` asks for WebGPU, for buffers of
  the size the model needs, for free storage, and on phones for 8 GB of memory (only Chromium
  says so). Otherwise the demo says why free questions do not work; commands always do. The model
  needs about 2 GB of graphics memory, which a page cannot ask for: if that is missing, the load
  ends with the browser's message.
- **Division of work.** The model only writes the next reply. The conversation loop, the tools and
  the number guard are those of the desktop app: `assistant_create_chat` (`jouleon-ffi`) hands the
  messages and the grammar of the reply (`jouleon_llm::protocol`) to Dart
  (`app/lib/src/web/web_llm_web.dart`), and WebLLM can only write text that fits the grammar.
  Rust calls Dart through a stream and reply functions (`jouleon-ffi/src/dart_calls.rs`), because
  the callbacks of `flutter_rust_bridge` 2.13.0 do not work in a dart2wasm build. The
  model has a window of 8192 tokens; the Rust side plans with 6000, because it only estimates the
  length of a prompt, and therefore offers the small tool set (operate the app, simple losses).
- **Files.** WebLLM is part of the site; `scripts/web/webllm.sh` fetches the version pinned there
  from the npm registry and checks its hash. The model comes from `huggingface.co`, its compute
  shaders from `raw.githubusercontent.com`, both at a fixed commit. `assistant.js` holds the hashes
  of what is run or parsed (shaders, configuration, tokenizer); the weights are not hashed.
- **Another model or version:** measure it with the prompts in `tests/assistant/prompts_app.json`
  of `jouleon-ai` first. Of the models up to 2.5 GB that were tried in December 2026, MiniCPM5 2B
  was the only one that operated the app reliably (three runs of 12
  prompts: 32 of 36 right, change of the cooling never);
  Qwen3.5 0.8B and 2B and LFM2.5 1.2B failed most of them.

## Why the page needs a service worker

`flutter_rust_bridge` runs Rust calls on a pool of web workers that share the WebAssembly memory
(threaded WASM). Shared memory (`SharedArrayBuffer`) needs a *cross-origin isolated* page, i.e. the
response headers `Cross-Origin-Opener-Policy: same-origin` and
`Cross-Origin-Embedder-Policy: require-corp`. GitHub Pages cannot set headers, so the page loads
[coi-serviceworker](https://github.com/gzuidhof/coi-serviceworker) (MIT, `app/web/coi-serviceworker.js`),
which adds them; the first visit reloads the page once or twice while the worker installs.
`app/web/flutter_bootstrap.js` loads the app without Flutter's own (deprecated) service worker,
which would replace this one at the same scope and make the page reload in a loop. A server that sends the two headers itself needs
no service worker (it then does nothing).

All assets are served from the site itself: CanvasKit (`--no-web-resources-cdn`), the bundled
Noto fonts as fallback fonts (`main_web.dart`; otherwise Flutter fetches fallback fonts from
fonts.gstatic.com), icons. The browser test checks that no request leaves the origin; only the
assistant's model comes from other sites, after the visitor has agreed.

## Build

```bash
scripts/web/setup.sh               # nightly (pinned), wasm-pack, wasm-bindgen-cli, frb codegen
scripts/web/build.sh               # -> app/build/web (base path "/")
python3 scripts/web/serve.py       # http://127.0.0.1:8080 with COOP/COEP headers
```

`build.sh` runs `flutter_rust_bridge_codegen build-web` (wasm-pack with `-Z build-std`, therefore
the pinned nightly `nightly-2026-12-01`; bump it in `build.sh` and `setup.sh` together) and then
`flutter build web --wasm -t lib/main_web.dart` (dart2wasm with a JavaScript fallback for
browsers without WasmGC). `--base-href /Jouleon/` builds for a project page. There is no
`wasm-opt` pass: binaryen 108 (Ubuntu's package) breaks the module's function table.

Sizes (release, uncompressed): Rust core about 9.4 MB, Dart about 3.8 MB (wasm) or the JS
fallback, CanvasKit about 7 MB; GitHub Pages serves them compressed.

## Test

```bash
scripts/web/setup.sh --browser && export NODE_PATH=$HOME/.cache/jouleon-playwright/node_modules
JOULEON_WEB_BROWSERS="chromium firefox" scripts/web/test.sh
```

`test.sh` serves the build, then for each browser runs `scripts/web/e2e.js` (Playwright):

1. **Self test** (`?selftest` in the URL, `app/lib/src/web/self_test.dart`): the demo evaluates
   the examples `buck-inductor`, `half-bridge` and `b6-heatsink` (loss balance and a 20-point
   f_sw sweep) through the WebAssembly core and prints the numbers. The native build prints the
   same numbers (`cargo run -p jouleon-ffi --example web_reference`), and
   `scripts/web/compare.py` checks all 101 values to 4 significant digits
   (|web − native| ≤ 1e-4·|native|) and each sweep below 5 s.
2. The page is cross-origin isolated.
3. UI: open the buck example, which calculates (the high-side loss of the native reference
   appears), run the sweep, change a value and open the report with typed commands, export the PDF
   (a download starting with `%PDF-`).
4. Schematic and plot: the example "Controlled buck" opens with its schematic and is calculated,
   the plot page has the curves of that run, and the browser asks before the page is left with a
   changed project.
5. The assistant with a scripted model in place of WebLLM: the question loads it after a click,
   and its tool call opens a project. Cancelling, deleting and failing at each step is checked in
   `assistant.js` alone (not with `JOULEON_WEB_PAGES=1`).
6. No request outside the page's origin during the whole run.

`JOULEON_WEB_PAGES=1` serves without the COOP/COEP headers, like GitHub Pages, so the service
worker has to isolate the page; `JOULEON_WEB_BASE=/Jouleon/` serves a build made with that base
path below it.

Widget tests of the browser services and the demo shell (VM, native library):
`app/test/web/web_demo_test.dart`; the assistant with a scripted model:
`app/test/web/browser_model_test.dart`.

CI: job `wasm` in `.github/workflows/ci.yml` (Linux, every PR) builds the demo and runs the test
in Chromium and Firefox, and once more in Chromium without the headers (GitHub Pages case). Edge uses Chromium's engine. Safari is not tested (Apple milestone).

## Publishing

The release workflow of the umbrella repo [jouleon/jouleon](https://github.com/jouleon/jouleon)
(`release.yml`, job `web`) builds the demo from the pinned tag of this repo for `/<repository>/`, tests it and attaches
`jouleon-<version>-web.zip`. On a `v*` tag the job `pages` force-pushes the site as a single
commit to the branch `gh-pages`. One-time setup by the repository owner: *Settings › Pages ›
Build and deployment › Source: Deploy from a branch*, branch `gh-pages`, folder `/ (root)`. The
demo is then at `https://jouleon.github.io/jouleon/`. GitHub Pages for a **private** repository
needs a paid GitHub plan; for a public repository it is free.

The site also holds the page `benchmark/`, linked from the banner: on a release tag the
cross-simulator benchmark report of that release (job `xsim`, see
[benchmarks/xsim/README.md](https://github.com/jouleon/jouleon/blob/main/benchmarks/xsim/README.md)), otherwise a placeholder written by
`scripts/web/build.sh` (`scripts/web/add_benchmark.py`). It is then at
`https://jouleon.github.io/jouleon/benchmark/`.

To publish the web zip of an existing release again without a rebuild, run the workflow
*Pages* (`pages.yml` in the umbrella repo) by hand with the tag, e.g. `v2.5.0`.

To host the zip elsewhere: unpack it below `/Jouleon/` on any static web server, or change
`<base href="/Jouleon/">` in `index.html` to the path you use. HTTPS (or localhost) is required
for the service worker.
