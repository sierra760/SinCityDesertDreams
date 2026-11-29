#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

"""Build the unsigned geometry-kernel libraries into game/addons/scdd_geometry/bin:
a universal macOS dylib, an arm64 iOS framework and an x86_64 Windows DLL.
An explicit --platform web builds the single-threaded WebAssembly side module
with Emscripten on PATH, and --platform android the arm64 shared library for
Android and standalone headsets with the Android NDK (--android-ndk or
ANDROID_NDK_ROOT); the default desktop/Apple build remains unchanged.
Requires macOS with Xcode, MinGW-w64 (`brew install mingw-w64`) and the pinned
godot-cpp checkout with its template_release static libraries (built with
native/apple-share/build_profile.json; Windows with use_mingw=yes).
-ffp-contract=off keeps float32 vector arithmetic identical to the engine's own
uncontracted expressions, so native and GDScript results match bit for bit; the
Windows build also targets baseline x86_64 (no FMA instructions exist to contract).
"""
import argparse
import os
import pathlib
import plistlib
import re
import shutil
import subprocess

# godot-4.5-stable is the newest tagged bindings release; extensions built against
# its API (compatibility_minimum 4.5) load unchanged in Godot 4.8.
GODOT_CPP_REVISION = 'e83fd0904c13356ed1d4c3d09f8bb9132bdc6b77'  # godot-4.5-stable
WEB_EMSCRIPTEN_VERSION = '6.0.12'  # Official Godot 4.8 Web templates.
# Standalone headsets run Android 10 (API 29) or later.
ANDROID_API_LEVEL = 29

parser = argparse.ArgumentParser()
parser.add_argument('--godot-cpp', type=pathlib.Path, required=True)
parser.add_argument('--scons',
                    help='Only used to build a missing godot-cpp static library with the shared build profile.')
parser.add_argument('--android-ndk', type=pathlib.Path, default=os.environ.get('ANDROID_NDK_ROOT'),
                    help='Android NDK root for --platform android (default: ANDROID_NDK_ROOT).')
parser.add_argument('--platform', action='append', choices=['macos', 'ios', 'windows', 'web', 'android'],
                    help='Build only these libraries (repeatable); default builds macos, ios and windows.')
args = parser.parse_args()
platforms = args.platform or ['macos', 'ios', 'windows']

source = pathlib.Path(__file__).resolve().parent
cpp = args.godot_cpp.resolve()
revision = subprocess.check_output(['git', '-C', str(cpp), 'rev-parse', 'HEAD'], text=True).strip()
if revision != GODOT_CPP_REVISION:
    raise SystemExit('Use the documented official godot-4.5-stable bindings revision.')

out = source.parents[1] / 'game/addons/scdd_geometry/bin'
out.mkdir(parents=True, exist_ok=True)
profile = source.parent / 'apple-share' / 'build_profile.json'
# Error macros embed __FILE__; keep private checkout paths out of the binaries.
prefix_maps = [f'-ffile-prefix-map={source.parents[1]}=.', f'-ffile-prefix-map={cpp}=godot-cpp']

for platform, arch, sdk in [('macos', 'universal', 'macosx'), ('ios', 'arm64', 'iphoneos')]:
    if platform not in platforms:
        continue
    library = cpp / 'bin' / f'libgodot-cpp.{platform}.template_release.{arch}.a'
    if not library.exists():
        if not args.scons:
            raise SystemExit(f'Missing {library}; pass --scons to build it with {profile}.')
        cmd = [args.scons, '-C', str(cpp), f'platform={platform}', 'target=template_release',
               f'arch={arch}', f'build_profile={profile}', '-j4']
        cmd.append('ios_min_version=16.0' if platform == 'ios' else 'macos_deployment_target=12.0')
        subprocess.run(cmd, check=True)

    sdk_path = subprocess.check_output(['xcrun', '--sdk', sdk, '--show-sdk-path'], text=True).strip()
    includes = ['-I' + str(cpp / x) for x in ['include', 'gen/include', 'gdextension']]
    if platform == 'macos':
        target = out / 'libSCDDGeometry.dylib'
        architectures = ['-arch', 'arm64', '-arch', 'x86_64']
    else:
        target = out / 'SCDDGeometry.framework/SCDDGeometry'
        architectures = ['-arch', 'arm64']
    target.parent.mkdir(parents=True, exist_ok=True)

    cmd = ['xcrun', '--sdk', sdk, 'clang++', '-std=c++17', '-O2', '-ffp-contract=off',
           '-fvisibility=hidden', *prefix_maps, '-dynamiclib', *architectures, '-isysroot', sdk_path, *includes,
           str(source / 'geometry_kernel.cpp'), str(library), '-o', str(target)]
    if platform == 'macos':
        cmd += ['-mmacosx-version-min=12.0', '-Wl,-install_name,@rpath/libSCDDGeometry.dylib']
    else:
        cmd += ['-miphoneos-version-min=16.0', '-Wl,-install_name,@rpath/SCDDGeometry.framework/SCDDGeometry']
    subprocess.run(cmd, check=True)

    if platform == 'ios':
        info = {
            'CFBundleExecutable': 'SCDDGeometry',
            'CFBundleIdentifier': 'com.sierraburkhart.sincitydesertdreams.geometry',
            'CFBundleName': 'SCDDGeometry',
            'CFBundlePackageType': 'FMWK',
            'CFBundleShortVersionString': '1.0',
            'CFBundleVersion': '1',
            'MinimumOSVersion': '16.0',
            'CFBundleSupportedPlatforms': ['iPhoneOS'],
        }
        with (target.parent / 'Info.plist').open('wb') as f:
            plistlib.dump(info, f)

# Web: the bindings and side module must agree with the non-threaded export
# template. The existing three native artifacts are never rebuilt by this path.
if 'web' in platforms:
    compiler = shutil.which('em++')
    if not compiler:
        raise SystemExit('Missing em++; activate the documented Emscripten SDK before building WebAssembly.')
    version = subprocess.check_output([compiler, '--version'], text=True)
    found = re.search(r'\b(\d+\.\d+\.\d+)\b', version)
    if found is None or found.group(1) != WEB_EMSCRIPTEN_VERSION:
        raise SystemExit(f'WebAssembly requires Emscripten {WEB_EMSCRIPTEN_VERSION} to match the Godot 4.8 templates.')
    library = cpp / 'bin' / 'libgodot-cpp.web.template_release.wasm32.nothreads.a'
    if not library.exists():
        if not args.scons:
            raise SystemExit(f'Missing {library}; pass --scons to build the single-threaded Web bindings.')
        subprocess.run([args.scons, '-C', str(cpp), 'platform=web', 'target=template_release',
                        'arch=wasm32', 'threads=no', f'build_profile={profile}', '-j4'], check=True)
    includes = ['-I' + str(cpp / x) for x in ['include', 'gen/include', 'gdextension']]
    target = out / 'SCDDGeometry.web.nothreads.wasm'
    temporary = target.with_name(target.stem + '.tmp.wasm')
    try:
        subprocess.run([compiler, '-std=c++17', '-O3', '-ffp-contract=off', '-fno-exceptions',
                        '-fvisibility=hidden', '-sSIDE_MODULE=1', '-sSUPPORT_LONGJMP=wasm', *prefix_maps, *includes,
                        str(source / 'geometry_kernel.cpp'), str(library), '-o', str(temporary)], check=True)
        with temporary.open('rb') as artifact:
            if artifact.read(8) != b'\0asm\x01\0\0\0':
                raise SystemExit('Compiler output is not a WebAssembly version 1 module.')
        temporary.replace(target)
    finally:
        temporary.unlink(missing_ok=True)

# Windows: MinGW-w64 cross build, C++ runtime linked statically so the DLL needs
# only KERNEL32 and the Universal CRT that ships with Windows 10 and later.
if 'windows' in platforms:
    library = cpp / 'bin' / 'libgodot-cpp.windows.template_release.x86_64.a'
    if not library.exists():
        if not args.scons:
            raise SystemExit(f'Missing {library}; pass --scons to build it with {profile}.')
        subprocess.run([args.scons, '-C', str(cpp), 'platform=windows', 'target=template_release', 'arch=x86_64',
                        'use_mingw=yes', f'build_profile={profile}', '-j4'], check=True)
    mingw = shutil.which('x86_64-w64-mingw32-g++')
    if not mingw:
        raise SystemExit('Missing x86_64-w64-mingw32-g++; install MinGW-w64 (brew install mingw-w64).')
    includes = ['-I' + str(cpp / x) for x in ['include', 'gen/include', 'gdextension']]
    subprocess.run([mingw, '-std=c++17', '-O2', '-ffp-contract=off', '-fvisibility=hidden', *prefix_maps, '-shared', *includes,
                    str(source / 'geometry_kernel.cpp'), str(library), '-static', '-static-libgcc', '-static-libstdc++',
                    '-s', '-Wl,--no-insert-timestamp', '-o', str(out / 'SCDDGeometry.windows.x86_64.dll')], check=True)

# Android arm64 (standalone headsets): NDK clang, C++ runtime linked statically
# so the library depends only on the system libc, libm and libdl. The engine's
# Android build also uses -ffp-contract=off, so results match the GDScript path.
if 'android' in platforms:
    if args.android_ndk is None:
        raise SystemExit('Pass --android-ndk (or set ANDROID_NDK_ROOT) to build for Android.')
    ndk = pathlib.Path(args.android_ndk).resolve()
    library = cpp / 'bin' / 'libgodot-cpp.android.template_release.arm64.a'
    if not library.exists():
        if not args.scons:
            raise SystemExit(f'Missing {library}; pass --scons to build it with {profile}.')
        subprocess.run([args.scons, '-C', str(cpp), 'platform=android', 'target=template_release', 'arch=arm64',
                        f'android_api_level={ANDROID_API_LEVEL}', f'build_profile={profile}', '-j4'], check=True,
                       env={**os.environ, 'ANDROID_NDK_ROOT': str(ndk)})
    host = 'darwin-x86_64' if os.uname().sysname == 'Darwin' else 'linux-x86_64'
    toolchain = ndk / 'toolchains/llvm/prebuilt' / host / 'bin'
    includes = ['-I' + str(cpp / x) for x in ['include', 'gen/include', 'gdextension']]
    subprocess.run([str(toolchain / 'clang++'), f'--target=aarch64-linux-android{ANDROID_API_LEVEL}', '-march=armv8-a',
                    '-std=c++17', '-O2', '-ffp-contract=off', '-fno-exceptions', '-fvisibility=hidden', '-fPIC',
                    *prefix_maps, f'-ffile-prefix-map={ndk}=ndk', '-shared', *includes,
                    str(source / 'geometry_kernel.cpp'), str(library), '-static-libstdc++', '-s',
                    '-Wl,--build-id=none', '-Wl,-z,max-page-size=16384',
                    '-o', str(out / 'libSCDDGeometry.android.arm64.so')], check=True)

for notice in [source / 'GODOT-CPP-LICENSE.md', source.parents[1] / 'game/addons/scdd_geometry/GODOT-CPP-LICENSE.md']:
    shutil.copyfile(cpp / 'LICENSE.md', notice)
print('Built unsigned geometry-kernel libraries: ' + ', '.join(platforms) + '.')
