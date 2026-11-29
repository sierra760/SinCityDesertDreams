# QR code reader

The `SCDDQrDecoder` GDExtension reads QR codes for the VR headset, which scans
the join code shown on the Build device. It wraps the unmodified quirc 1.2
library (ISC license, `QUIRC-LICENSE.txt`). `source-lock.json` pins the
upstream archive and every vendored file in `vendor/quirc/`; only the library
sources (`lib/*.c`, `lib/*.h`) and the license are vendored, not the demos,
tests or build files.

Libraries: a universal macOS dylib, an x86_64 Windows DLL and an arm64
Android shared library for standalone headsets (API 29, static C++ runtime,
16 KB pages). iOS is not built. quirc is compiled as C99 with
`QUIRC_MAX_REGIONS=65534`, so busy camera frames keep enough regions for the
finder patterns, and with `-ffp-contract=off` so every platform reads an
image identically. Private source paths are mapped out of the binaries.

## Build

Use the godot-cpp revision recorded in `source-lock.json` and its
template_release static libraries for each platform. The archives the Lua
runtime and geometry kernel use serve here too; the wrapper needs only
RefCounted. Build any missing archive first (or pass `--scons`):

```sh
scons -C "$SCDD_GODOT_CPP" platform=macos target=template_release arch=universal macos_deployment_target=12.0 build_profile="$PWD/native/qr-scan/build_profile.json" -j4
scons -C "$SCDD_GODOT_CPP" platform=windows target=template_release arch=x86_64 use_mingw=yes build_profile="$PWD/native/qr-scan/build_profile.json" -j4
scons -C "$SCDD_GODOT_CPP" platform=android target=template_release arch=arm64 android_api_level=29 ANDROID_HOME="$HOME/Library/Android/sdk" ndk_version=26.1.10909125 build_profile="$PWD/native/qr-scan/build_profile.json" -j4
python3 native/qr-scan/build.py --godot-cpp "$SCDD_GODOT_CPP" --platform macos --platform windows --platform android --android-ndk "$HOME/Library/Android/sdk/ndk/26.1.10909125" --build-dir /tmp/scdd-qr-build
```

`--platform` is repeatable; the default is macOS and Windows. Objects go to
`--build-dir` (default `native/qr-scan/build`, not a release input). The
script checks the godot-cpp revision and every vendored file hash before
compiling, writes the libraries to `game/addons/scdd_qr/bin` and copies the
license beside them.

## Use

`QrCodeReader` (`game/scripts/link/qr_code_reader.gd`) loads the library on
the main thread and converts any `Image` to 8-bit luma before calling
`decode_luma(width, height, luma) -> PackedStringArray`. Each decoder object
owns its own quirc state, so the reader creates one per call and decoding is
safe on worker threads. Mirrored codes are retried flipped. Payloads that are
valid UTF-8 are read as UTF-8, others as Latin-1 (the QR default). Images
larger than 8192 pixels on a side or 16 megapixels are refused.

The addon's export plugin ships the library as a shared object (beside the
executable on Windows, in the app bundle on macOS, in `lib/arm64-v8a` on
Android) and quirc's license in every export.

## Verification

`game/tests/test_qr_code_reader.gd` decodes fixed QR images at several
scales, rotations, contrasts and noise levels, mirrored, in several image
formats and inside a busy 1280x960 frame, and prints the decode time.
`tools/tests/test_qr_scan_source_lock.py` checks the source lock. The Windows
DLL is a cross-build; it has not been run on Windows.
