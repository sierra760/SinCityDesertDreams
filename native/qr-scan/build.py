#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

"""Build the unsigned QR scanning libraries into game/addons/scdd_qr/bin: a
universal macOS dylib, an x86_64 Windows DLL and an arm64 Android shared
library for standalone headsets. quirc's unmodified C sources (vendor/quirc,
pinned in source-lock.json) are compiled as C and linked with the GDExtension
wrapper and the pinned godot-cpp template_release static library.

Requires Xcode (macOS), MinGW-w64 (Windows) and the Android NDK (--android-ndk
or ANDROID_NDK_ROOT). The default builds macos and windows. -ffp-contract=off
keeps quirc's floating point identical across compilers, so every platform
reads the same image the same way.
"""
import argparse
import hashlib
import json
import os
import pathlib
import shutil
import subprocess

# Standalone headsets run Android 10 (API 29) or later.
ANDROID_API_LEVEL = 29
# The 16-bit region table copes with busy camera frames (the 8-bit default
# stops after 254 regions and misses codes in cluttered rooms).
DEFINES = ['-DQUIRC_MAX_REGIONS=65534']

parser = argparse.ArgumentParser()
parser.add_argument('--godot-cpp', type=pathlib.Path, required=True)
parser.add_argument('--platform', action='append', choices=['macos', 'windows', 'android'],
                    help='Build only these libraries (repeatable); default builds macos and windows.')
parser.add_argument('--android-ndk', type=pathlib.Path, default=os.environ.get('ANDROID_NDK_ROOT'),
                    help='Android NDK root for --platform android (default: ANDROID_NDK_ROOT).')
parser.add_argument('--scons', help='Only used to build a missing godot-cpp static library.')
parser.add_argument('--build-dir', type=pathlib.Path, help='Intermediate objects; default native/qr-scan/build')
args = parser.parse_args()
platforms = args.platform or ['macos', 'windows']

source = pathlib.Path(__file__).resolve().parent
repo = source.parents[1]
cpp = args.godot_cpp.resolve()
lock = json.loads((source / 'source-lock.json').read_text())
if subprocess.check_output(['git', '-C', str(cpp), 'rev-parse', 'HEAD'], text=True).strip() != lock['godot_cpp']['revision']:
    raise SystemExit('Use the godot-cpp revision recorded in source-lock.json.')
vendor = source / 'vendor/quirc'
expected = lock['quirc']['files']
if {p.name for p in vendor.iterdir()} != set(expected):
    raise SystemExit('Unexpected or missing quirc source file.')
for name, digest in expected.items():
    if hashlib.sha256((vendor / name).read_bytes()).hexdigest() != digest:
        raise SystemExit(f'quirc source hash mismatch: {name}')

out = repo / 'game/addons/scdd_qr/bin'
out.mkdir(parents=True, exist_ok=True)
build = (args.build_dir or source / 'build').resolve()
build.mkdir(parents=True, exist_ok=True)
profile = source / 'build_profile.json'
includes = ['-I' + str(cpp / x) for x in ['include', 'gen/include', 'gdextension']]
# Error macros embed __FILE__; keep private checkout paths out of the binaries.
prefix_maps = [f'-ffile-prefix-map={repo}=.', f'-ffile-prefix-map={cpp}=godot-cpp']
c_sources = sorted(vendor.glob('*.c'))

for platform in platforms:
    arch = {'macos': 'universal', 'android': 'arm64'}.get(platform, 'x86_64')
    library = cpp / 'bin' / f'libgodot-cpp.{platform}.template_release.{arch}.a'
    ndk = None
    if platform == 'android':
        if args.android_ndk is None:
            raise SystemExit('Pass --android-ndk (or set ANDROID_NDK_ROOT) to build for Android.')
        ndk = pathlib.Path(args.android_ndk).resolve()
    if not library.exists():
        if not args.scons:
            raise SystemExit(f'Missing {library}; pass --scons to build it with {profile}.')
        cmd = [args.scons, '-C', str(cpp), f'platform={platform}', 'target=template_release', f'arch={arch}',
               f'build_profile={profile}', '-j4']
        cmd += {'macos': ['macos_deployment_target=12.0'], 'android': [f'android_api_level={ANDROID_API_LEVEL}']}.get(platform, ['use_mingw=yes'])
        subprocess.run(cmd, check=True, env={**os.environ, 'ANDROID_NDK_ROOT': str(ndk)} if ndk else None)
    maps = list(prefix_maps)
    if platform == 'macos':
        sdk = subprocess.check_output(['xcrun', '--sdk', 'macosx', '--show-sdk-path'], text=True).strip()
        cc = ['xcrun', '--sdk', 'macosx', 'clang']
        cxx = ['xcrun', '--sdk', 'macosx', 'clang++']
        flags = ['-arch', 'arm64', '-arch', 'x86_64', '-isysroot', sdk, '-mmacosx-version-min=12.0']
        target = out / 'libSCDDQr.dylib'
        link = ['-dynamiclib', '-Wl,-install_name,@rpath/libSCDDQr.dylib']
    elif platform == 'android':
        # The C++ runtime is linked statically; the library depends only on the
        # system libc, libm and libdl. 16 KB pages for current Android releases.
        host = 'darwin-x86_64' if os.uname().sysname == 'Darwin' else 'linux-x86_64'
        toolchain = ndk / 'toolchains/llvm/prebuilt' / host / 'bin'
        cc = [str(toolchain / 'clang')]
        cxx = [str(toolchain / 'clang++')]
        flags = [f'--target=aarch64-linux-android{ANDROID_API_LEVEL}', '-march=armv8-a', '-fPIC']
        maps.append(f'-ffile-prefix-map={ndk}=ndk')
        target = out / 'libSCDDQr.android.arm64.so'
        link = ['-shared', '-static-libstdc++', '-s', '-Wl,--build-id=none', '-Wl,-z,max-page-size=16384']
    else:
        # MinGW-w64 cross build; static runtime so the DLL needs only KERNEL32
        # and the Universal CRT, no PE timestamp.
        cc = [shutil.which('x86_64-w64-mingw32-gcc') or 'x86_64-w64-mingw32-gcc']
        cxx = [shutil.which('x86_64-w64-mingw32-g++') or 'x86_64-w64-mingw32-g++']
        flags = []
        target = out / 'SCDDQr.windows.x86_64.dll'
        link = ['-shared', '-static', '-static-libgcc', '-static-libstdc++', '-s', '-Wl,--no-insert-timestamp']
    objects = []
    for c_source in c_sources:
        obj = build / f'{platform}-{c_source.stem}.o'
        subprocess.run([*cc, '-std=c99', '-O2', '-ffp-contract=off', '-fvisibility=hidden', *DEFINES, *flags, *maps,
                        '-c', str(c_source), '-o', str(obj)], check=True)
        objects.append(obj)
    wrapper = build / f'{platform}-qr_decoder.o'
    subprocess.run([*cxx, '-std=c++17', '-O2', '-ffp-contract=off', '-fno-exceptions', '-fvisibility=hidden', *DEFINES,
                    *flags, *maps, *includes, '-c', str(source / 'qr_decoder.cpp'), '-o', str(wrapper)], check=True)
    objects.append(wrapper)
    subprocess.run([*cxx, *flags, *link, *map(str, objects), str(library), '-o', str(target)], check=True)
    print(f'Built unsigned {target.name}: sha256={hashlib.sha256(target.read_bytes()).hexdigest()}')

for notice in [repo / 'game/addons/scdd_qr/QUIRC-LICENSE.txt']:
    shutil.copyfile(source / 'QUIRC-LICENSE.txt', notice)
