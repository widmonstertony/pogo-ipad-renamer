from __future__ import annotations

import csv
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
import unicodedata

from pogo_iphone_renamer.nickname import generate_iv_nickname


ROOT = Path(__file__).resolve().parents[1]


@unittest.skipUnless(sys.platform == "darwin", "Objective-C Foundation host test requires macOS")
class IOSNicknameParityTests(unittest.TestCase):
    def test_native_and_python_names_match_all_iv_combinations(self) -> None:
        with tempfile.TemporaryDirectory(prefix="pogo-native-parity-") as directory:
            output = Path(directory)
            species = output / "species-zh-Hant.txt"
            with (ROOT / "data/pokemon_species_names.csv").open(encoding="utf-8", newline="") as handle:
                names = {
                    unicodedata.normalize("NFC", row["name"]).strip()
                    for row in csv.DictReader(handle)
                    if row["local_language_id"] == "4" and row["name"].strip()
                }
            self.assertGreaterEqual(len(names), 1000)
            species.write_text("\n".join(sorted(names)) + "\n", encoding="utf-8")

            executable = output / "nickname_host"
            subprocess.run(
                [
                    "clang", "-fobjc-arc", "-framework", "Foundation",
                    str(ROOT / "ios/tests/nickname_host.m"),
                    str(ROOT / "ios/daemon/PGONickname.m"),
                    "-o", str(executable),
                ],
                check=True,
                capture_output=True,
                text=True,
            )
            result = subprocess.run([str(executable), str(species)], check=True, capture_output=True, text=True)
            lines = result.stdout.splitlines()

        self.assertEqual(lines[:3], ["可達鴨", "NONE", "NONE"])
        expected = [
            generate_iv_nickname(name, attack, defense, stamina)
            for name in ("偷兒狐", "火恐龍", "瑪瑙水母", "妙蛙種子", "帕底亞烏波", "伽勒爾火紅不倒翁")
            for attack in range(16)
            for defense in range(16)
            for stamina in range(16)
        ]
        self.assertEqual(lines[3:-1], expected)
        self.assertEqual(lines[-1], generate_iv_nickname("火恐龍", 15, 13, 9, legacy_move=True))


if __name__ == "__main__":
    unittest.main()
