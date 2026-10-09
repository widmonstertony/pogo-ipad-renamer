from __future__ import annotations

from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]


@unittest.skipUnless(sys.platform == "darwin", "Objective-C Foundation host test requires macOS")
class IOSFieldVerifierTests(unittest.TestCase):
    def test_exact_keyboard_field_is_not_inferred_from_ocr_or_ambiguous_ax(self) -> None:
        with tempfile.TemporaryDirectory(prefix="pogo-field-") as directory:
            executable = Path(directory) / "field_host"
            subprocess.run(
                [
                    "clang", "-fobjc-arc", "-framework", "Foundation",
                    str(ROOT / "ios/tests/field_host.m"),
                    str(ROOT / "ios/daemon/PGOFieldVerifier.m"),
                    "-o", str(executable),
                ],
                check=True,
                capture_output=True,
                text=True,
            )
            result = subprocess.run([str(executable)], check=True, capture_output=True, text=True)
            self.assertEqual(result.stdout.strip(), "泥泥鰍⓯❿⓬⁸²")


if __name__ == "__main__":
    unittest.main()
