# The Flutter tooling requires that developers have CMake 3.10 or later
# installed. You should not increase this version, as doing so will cause
# the plugin to fail to compile for some customers of the plugin.
cmake_minimum_required(VERSION 3.10)
cmake_policy(SET CMP0079 NEW)

# Project-level configuration.
set(PROJECT_NAME "rust_lib_jouleon")
project(${PROJECT_NAME} LANGUAGES CXX)

include("../cargokit/cmake/cargokit.cmake")
# The path of the Rust crate jouleon-ffi below the repository root is kept in one place for all
# platforms: app/rust_builder/ffi_crate_path. The prefix leads from this folder to the
# repository root.
file(READ "${CMAKE_CURRENT_SOURCE_DIR}/../ffi_crate_path" JOULEON_FFI_CRATE)
string(STRIP "${JOULEON_FFI_CRATE}" JOULEON_FFI_CRATE)
apply_cargokit(${PROJECT_NAME} ../../../${JOULEON_FFI_CRATE} jouleon_ffi "")
target_link_libraries(${BINARY_NAME} PRIVATE "${${PROJECT_NAME}_cargokit_lib}")

# List of absolute paths to libraries that should be bundled with the plugin.
# This list could contain prebuilt libraries, or libraries created by an
# external build triggered from this build file.
set(rust_lib_jouleon_bundled_libraries
  "${${PROJECT_NAME}_cargokit_lib}"
  PARENT_SCOPE
)
