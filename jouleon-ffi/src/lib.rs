//! # jouleon-ffi
//!
//! The API that the Flutter app sees. `flutter_rust_bridge` generates the Dart bindings from
//! the public functions in [`api`]. Keep this layer thin: plain data types in, plain data types
//! out, no physics here.

pub mod api;
