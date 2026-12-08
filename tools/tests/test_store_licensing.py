# SPDX-FileCopyrightText: 2026 Bristlecone Artists LLC
# SPDX-License-Identifier: GPL-3.0-or-later
# See LICENSE and LICENSING.md in the repository root.

"""The license files, the bundled notice and the game state the same terms,
and public text spells the game's name one way."""

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).parents[2]
NAME = "Sin City: Desert Dreams"


def flat(text):
    return " ".join(text.split())


def constant(name):
    source = (ROOT / "game/scripts/ui/license_window.gd").read_text()
    match = re.search(r'^const %s := "(.*)"$' % name, source, re.MULTILINE)
    assert match, name
    return match.group(1).replace("\\n", "\n")


class StoreLicensingTest(unittest.TestCase):
    def test_license_is_the_unmodified_gpl_followed_by_the_permission(self):
        gpl = (ROOT / "game/legal/COPYING.txt").read_text()
        license_text = (ROOT / "LICENSE").read_text()
        self.assertTrue(gpl.startswith("                    GNU GENERAL PUBLIC LICENSE\n                       Version 3, 29 June 2007"))
        self.assertTrue(license_text.startswith(gpl), "the GPL text in LICENSE is unchanged")
        appended = license_text[len(gpl):]
        self.assertIn(constant("PERMISSION_TITLE").upper(), appended)

    def test_permission_reads_the_same_everywhere(self):
        title = constant("PERMISSION_TITLE")
        paragraphs = constant("PERMISSION").split("\n\n")
        self.assertEqual(2, len(paragraphs))
        self.assertIn(NAME, paragraphs[0])
        self.assertIn("section 7 of GNU GPL version 3", paragraphs[0])
        for path in ["LICENSE", "LICENSING.md", "game/legal/NOTICE.txt"]:
            text = flat((ROOT / path).read_text())
            self.assertIn(title.lower(), text.lower(), path)
            for paragraph in paragraphs:
                self.assertIn(flat(paragraph), text, path)
            self.assertIn(constant("SOURCE_REPOSITORY") + "/tree/v<version>", text, path)
            self.assertNotIn("proposed", text.lower(), path)

    def test_store_distribution_is_stated_with_the_asset_license(self):
        sentence = constant("PUBLISHER_RIGHTS")
        self.assertIn("Bristlecone Artists LLC, the copyright holder", sentence)
        for path in ["LICENSING.md", "game/legal/NOTICE.txt", "README.md"]:
            self.assertIn(sentence, flat((ROOT / path).read_text()), path)

    def test_readme_matches_the_release(self):
        readme = (ROOT / "README.md").read_text()
        self.assertTrue(readme.startswith("# %s\n" % NAME))
        self.assertNotIn("(SC2D)", readme)
        self.assertNotIn("free, open-source", readme, "store builds are sold")
        self.assertNotIn("Open Anyway", readme, "the download is notarized")
        self.assertNotIn("beta 3", readme)
        self.assertIn("additional permission", readme)

    def test_public_text_spells_the_name_one_way(self):
        other = re.compile(r"Sin ?City\s*[-–—·]\s*Desert Dreams|SinCity:? Desert Dreams", re.IGNORECASE)
        files = [ROOT / "README.md", ROOT / "LICENSING.md", ROOT / "CONTRIBUTING.md", ROOT / "LICENSE"]
        for folder in ["docs/release", "docs/design", "docs/art", "docs/simulation", "game/legal"]:
            files += [path for path in (ROOT / folder).rglob("*") if path.suffix in {".md", ".txt", ".html"}]
        self.assertGreater(len(files), 40)
        for path in files:
            found = other.search(path.read_text(errors="replace"))
            self.assertIsNone(found, "%s: %s" % (path.relative_to(ROOT), found.group(0) if found else ""))


if __name__ == "__main__":
    unittest.main()
