# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
"""The Apple build number: one whole number shared by the three Apple presets."""
from __future__ import annotations
import re
import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import set_apple_build_number as tool  # noqa: E402

PRESETS = """[preset.0]

name="macOS"
platform="macOS"

[preset.0.options]

application/short_version=""
application/version="4"
application/min_macos_version_arm64="13.0"

[preset.1]

name="Windows x64"
platform="Windows Desktop"

[preset.1.options]

application/file_version=""
application/product_version=""

[preset.2]

name="iOS"
platform="iOS"

[preset.2.options]

application/short_version=""
application/version="4"

[preset.3]

name="macOS App Store"
platform="macOS"

[preset.3.options]

application/version="4"
"""


def write(tmp_path: Path, text: str = PRESETS) -> Path:
    path = tmp_path / "export_presets.cfg"
    path.write_text(text, encoding="utf-8")
    return path


def test_show_lists_the_three_apple_presets(tmp_path, capsys):
    path = write(tmp_path)
    assert tool.main(["--presets", str(path)]) == 0
    out = capsys.readouterr().out
    assert out.splitlines() == ["macOS: build 4", "iOS: build 4", "macOS App Store: build 4"]
    assert path.read_text(encoding="utf-8") == PRESETS


def test_set_changes_only_the_apple_build_numbers(tmp_path):
    path = write(tmp_path)
    assert tool.main(["--presets", str(path), "9"]) == 0
    updated = path.read_text(encoding="utf-8")
    assert updated == PRESETS.replace('application/version="4"', 'application/version="9"')
    assert updated.count('application/version="9"') == 3
    assert 'application/product_version=""' in updated and 'application/short_version=""' in updated


def test_set_keeps_windows_line_endings(tmp_path):
    path = tmp_path / "export_presets.cfg"
    path.write_bytes(PRESETS.replace("\n", "\r\n").encode("utf-8"))
    assert tool.main(["--presets", str(path), "9"]) == 0
    expected = PRESETS.replace('application/version="4"', 'application/version="9"')
    assert path.read_bytes() == expected.replace("\n", "\r\n").encode("utf-8")


def test_a_file_that_cannot_be_written_is_reported(tmp_path, capsys):
    path = write(tmp_path)
    path.chmod(0o444)
    try:
        assert tool.main(["--presets", str(path), "9"]) == 1
    finally:
        path.chmod(0o644)
    assert str(path) in capsys.readouterr().err
    assert path.read_text(encoding="utf-8") == PRESETS


def test_next_adds_one_to_the_highest(tmp_path):
    path = write(tmp_path, PRESETS.replace('application/version="4"', 'application/version="6"', 1))
    assert tool.main(["--presets", str(path), "--next"]) == 0
    assert tool.current(path.read_text(encoding="utf-8")) == {"macOS": "7", "iOS": "7", "macOS App Store": "7"}


@pytest.mark.parametrize("value", ["4", "3", "0", "1.2", "0.9.0", "-1", "seven"])
def test_a_build_number_that_does_not_go_up_is_refused(tmp_path, capsys, value):
    path = write(tmp_path)
    assert tool.main(["--presets", str(path), value]) != 0
    assert path.read_text(encoding="utf-8") == PRESETS
    assert capsys.readouterr().out == ""


def test_show_fails_on_blank_or_different_numbers(tmp_path, capsys):
    blank = write(tmp_path, PRESETS.replace('application/version="4"', 'application/version=""'))
    assert tool.main(["--presets", str(blank)]) == 1
    assert "blank" in capsys.readouterr().out
    mixed = write(tmp_path, PRESETS.replace('application/version="4"', 'application/version="5"', 1))
    assert tool.main(["--presets", str(mixed)]) == 1


def test_a_missing_option_is_an_error_not_a_silent_skip(tmp_path, capsys):
    path = write(tmp_path, re.sub(r'(?s)(\[preset\.2\.options\].*?)application/version="4"\n', r"\1", PRESETS))
    assert tool.main(["--presets", str(path), "9"]) == 1
    assert "iOS: expected one application/version option" in capsys.readouterr().err


def test_the_project_presets_share_a_build_number():
    values = tool.current(tool.DEFAULT.read_text(encoding="utf-8"))
    assert set(values) == {"macOS", "iOS", "macOS App Store"}
    assert len(set(values.values())) == 1 and tool.highest(values) >= 1
