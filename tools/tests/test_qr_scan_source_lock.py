# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

"""Offline source-lock contract for the vendored quirc QR library."""
import hashlib
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
NATIVE = ROOT / 'native/qr-scan'
LOCK = NATIVE / 'source-lock.json'


def test_official_source_lock():
    lock = json.loads(LOCK.read_text())
    assert lock['quirc']['version'] == '1.2'
    assert lock['quirc']['sha256'] == '73c12ea33d337ec38fb81218c7674f57dba7ec0570bddd5c7f7a977c0deb64c5'
    assert lock['godot_cpp']['revision'] == 'e83fd0904c13356ed1d4c3d09f8bb9132bdc6b77'


def test_vendored_files_match_the_lock():
    lock = json.loads(LOCK.read_text())['quirc']
    vendor = NATIVE / 'vendor/quirc'
    assert {p.name for p in vendor.iterdir()} == set(lock['files'])
    for name, digest in lock['files'].items():
        assert hashlib.sha256((vendor / name).read_bytes()).hexdigest() == digest, name


def test_license_is_bundled_unchanged():
    lock = json.loads(LOCK.read_text())['quirc']
    for path in [NATIVE / 'QUIRC-LICENSE.txt', ROOT / 'game/addons/scdd_qr/QUIRC-LICENSE.txt']:
        assert hashlib.sha256(path.read_bytes()).hexdigest() == lock['license']['QUIRC-LICENSE.txt'], path
    assert 'ISC License' in (NATIVE / 'QUIRC-LICENSE.txt').read_text()
