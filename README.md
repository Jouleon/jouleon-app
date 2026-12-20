<p align="center"><img src="assets/logo.svg" width="128" alt="Jouleon logo"></p>

# jouleon-app

The Jouleon app: the Flutter user interface (`app/`, Windows, Linux, Android and the web demo)
and its thin Rust bridge `jouleon-ffi` (`jouleon-ffi/`, generated with `flutter_rust_bridge`).
The app contains no physics: every number comes from the Rust building blocks
[`jouleon-core`](https://github.com/jouleon/jouleon-core),
[`jouleon-fem2d`](https://github.com/jouleon/jouleon-fem2d),
[`jouleon-library`](https://github.com/jouleon/jouleon-library),
[`jouleon-io`](https://github.com/jouleon/jouleon-io),
[`jouleon-ai`](https://github.com/jouleon/jouleon-ai) and
[`jouleon-mcp`](https://github.com/jouleon/jouleon-mcp), pinned in `Cargo.toml` to their Git tags.

Part of [Jouleon](https://github.com/jouleon/jouleon), electro-thermal loss simulation for power
electronics. Downloads, release notes, the roadmap and the [web demo](https://jouleon.github.io/jouleon/)
live in the umbrella repo [jouleon/jouleon](https://github.com/jouleon/jouleon); its release
workflow builds the packages from the tag of this repo that it pins.

| Folder | Content |
|---|---|
| `app/` | Flutter app ([app/README.md](app/README.md): requirements, run, check, bridge codegen) |
| `jouleon-ffi/` | Rust bridge; `src/api.rs` is the contract for the generated Dart code in `app/lib/src/rust/` |
| `docs/user/` | [User guide](docs/user/README.md) (opened from the app's help page) |
| `docs/store/`, `docs/privacy.md` | Store texts (Android) and the privacy policy |
| `docs/web-demo.md` | [Web demo](docs/web-demo.md): build, test, publishing |
| `scripts/` | `check.sh` (verification gate), `package/` (release packaging), `web/` (web demo) |
| `assets/` | Logo and the icon generator (`assets/generate_icons.py`) |

## Build and check

```bash
scripts/check.sh               # fmt, German-text check, clippy, Rust tests, flutter analyze + test
cd app && flutter run -d linux # or windows / an Android device
```

Requirements and details: [app/README.md](app/README.md). Work across several Jouleon repos (for
example a new core feature shown in the app): `scripts/workspace.sh` in the umbrella repo clones
the repos side by side and patches them in.

## Versions

The version of this repo is the product version: `version:` in `app/pubspec.yaml`, equal to the
workspace version in `Cargo.toml` (`scripts/package/version.sh` checks both). A new version on
`main` is tagged `vX.Y.Z` by `.github/workflows/tag.yml`; the umbrella repo pins that tag.

## Licence

AGPL-3.0-or-later, with a commercial licence available; see [LICENSING.md](LICENSING.md).
