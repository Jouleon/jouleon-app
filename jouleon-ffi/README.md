# jouleon-ffi

Thin API layer between the Jouleon Flutter app and the Rust crates, generated with `flutter_rust_bridge`.

It translates and presents only; all physics lives in `jouleon-core` and `jouleon-fem2d`.

## Licence

AGPL-3.0-or-later, with a commercial licence available; see
[LICENSING.md](https://github.com/lki1354/Jouleon/blob/main/LICENSING.md).

Part of [Jouleon](https://github.com/lki1354/Jouleon), electro-thermal loss simulation for power
electronics. Units are SI throughout (V, A, W, Ω, H, F, J, s, Hz, K/W); temperatures are in °C at
the API, temperature differences in K.
