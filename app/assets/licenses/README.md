# Third-party licence notices

Notices for third-party native code that is linked into the Jouleon desktop app and whose
licence asks for the notice to ship with every copy. They are bundled as Flutter assets, so every
desktop package (tar.gz, AppImage, zip, MSI, dmg) carries them under
`data/flutter_assets/assets/licenses/` (Linux, Windows) or
`Jouleon.app/Contents/Frameworks/App.framework/Resources/flutter_assets/assets/licenses/` (macOS).
The report fonts and their licences are in `assets/fonts/`.

| Component | Used for | Licence | File | Source |
|-----------|----------|---------|------|--------|
| llama.cpp and ggml | local assistant backend (`jouleon-llm`, feature `local`), linked statically into `jouleon_ffi` on Windows, Linux and macOS | MIT | `LICENSE-llama.cpp.txt` | github.com/ggml-org/llama.cpp, as vendored by the Rust crate `llama-cpp-sys-2` 0.1.161 |
| CGHD – Circuit Graph Hand-Drawn | training of the part recognition in photos (`jouleon-sketch-parts`); the dataset itself does not ship | CC BY 4.0 | `NOTICE-CGHD.txt` | zenodo.org/records/17469897; details in `jouleon-sketch-parts/training/README.md` of jouleon-io |

Only llama.cpp's own code (`src/`, `ggml/`, `common/`) is linked; none of its `vendor/` libraries
end up in the binary (checked with `nm` on `libjouleon_ffi.so`, P6-INT-01). Android and iOS
builds do not link llama.cpp yet.

Language models are not shipped with Jouleon. The recommended models are downloaded by the user
from Hugging Face and keep their own licences (Qwen2.5 1.5B/7B Instruct: Apache-2.0; Phi-3 mini:
MIT), see `docs/assistant/README.md`.
