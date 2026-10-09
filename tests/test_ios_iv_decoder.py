from __future__ import annotations

import json
import platform
from pathlib import Path
import subprocess
import tempfile
import unittest

from PIL import Image, ImageDraw

from tests.test_appraisal_cv import synthetic_appraisal


ROOT = Path(__file__).resolve().parents[1]


@unittest.skipUnless(platform.system() == "Darwin", "Objective-C host test requires macOS")
class IOSIVDecoderTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.temp = tempfile.TemporaryDirectory(prefix="pogo-ios-iv-")
        cls.binary = Path(cls.temp.name) / "iv-host"
        subprocess.run(
            [
                "xcrun", "clang", "-fobjc-arc", "-O2", "-Werror", "-Wall", "-Wextra",
                "-framework", "Foundation", "-framework", "CoreGraphics",
                "-framework", "ImageIO", str(ROOT / "ios/tests/iv_host.m"),
                str(ROOT / "ios/daemon/PGOIVDecoder.m"), "-o", str(cls.binary),
            ],
            check=True,
            capture_output=True,
            text=True,
        )

    @classmethod
    def tearDownClass(cls) -> None:
        cls.temp.cleanup()

    def decode(self, values: tuple[int, int, int], *, rogue: bool = False,
               half_size: bool = False) -> dict | None:
        image = synthetic_appraisal(values)
        if rogue:
            draw = ImageDraw.Draw(image)
            x = round(105 + 9.5 * (366 - 105 + 1) / 15)
            for y in (1046, 1113, 1182):
                draw.line((x, y - 3, x, y + 3), fill=(230, 169, 89))
        path = Path(self.temp.name) / ("appraisal-small.jpg" if half_size else "appraisal.png")
        if half_size:
            image = image.resize((512, 683), Image.Resampling.LANCZOS)
            image.save(path, quality=97)
        else:
            image.save(path)
        result = subprocess.run([str(self.binary), str(path)], capture_output=True, text=True)
        return json.loads(result.stdout) if result.returncode == 0 else None

    def test_all_sixteen_values_and_mixed_tracks(self) -> None:
        for values in [*((v, v, v) for v in range(16)), (15, 14, 12), (9, 12, 0), (10, 13, 14)]:
            with self.subTest(values=values):
                result = self.decode(values)
                self.assertIsNotNone(result)
                self.assertEqual(
                    (result["attack"], result["defense"], result["stamina"]), values
                )
                self.assertGreaterEqual(result["confidence"], 0.80)

    def test_isolated_colour_does_not_authorize_wrong_iv(self) -> None:
        self.assertIsNone(self.decode((5, 5, 5), rogue=True))

    def test_low_memory_half_size_jpeg_tracks(self) -> None:
        for values in ((15, 14, 12), (9, 12, 0), (0, 0, 0), (15, 15, 15)):
            with self.subTest(values=values):
                result = self.decode(values, half_size=True)
                self.assertIsNotNone(result)
                self.assertEqual(
                    (result["attack"], result["defense"], result["stamina"]), values
                )

    def test_half_size_track_with_one_pixel_divider(self) -> None:
        image = synthetic_appraisal((10, 4, 2)).resize(
            (512, 683), Image.Resampling.LANCZOS
        )
        draw = ImageDraw.Draw(image)
        divider = round((105 + (366 - 105 + 1) * 2 / 3) / 2)
        for row in (523, 557, 591):
            draw.rectangle(
                (divider - 2, row - 3, divider + 2, row + 3),
                fill=(228, 228, 228),
            )
            draw.line((divider, row - 3, divider, row + 3), fill="white")
        path = Path(self.temp.name) / "appraisal-one-pixel-divider.jpg"
        image.save(path, quality=97)
        result = subprocess.run([str(self.binary), str(path)], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        decoded = json.loads(result.stdout)
        self.assertEqual(
            (decoded["attack"], decoded["defense"], decoded["stamina"]),
            (10, 4, 2),
        )

    def test_compact_stage_manager_appraisal_card(self) -> None:
        # Live 512x683 previews can move the three rows to roughly
        # 64%/69%/74% height. Lower panel lines must not be mistaken for a
        # more evenly spaced appraisal trio.
        values = (11, 14, 13)
        image = Image.new("RGB", (512, 683), (250, 245, 240))
        draw = ImageDraw.Draw(image)
        left, right = 73, 188
        span = right - left + 1
        for row, value in zip((440, 472, 500), values):
            draw.rounded_rectangle(
                (left, row - 4, right, row + 4), radius=4, fill=(228, 228, 228)
            )
            if value:
                endpoint = left + round(value * span / 15) - 1
                draw.rounded_rectangle(
                    (left, row - 4, endpoint, row + 4), radius=4, fill=(230, 169, 89)
                )
            for divider in (left + round(span / 3), left + round(2 * span / 3)):
                draw.rectangle((divider - 1, row - 4, divider, row + 4), fill="white")
        # These stronger lower lines reproduce the false trio seen in the
        # real frame and exercise the dual-layout position prior.
        for row in (529, 552, 564, 588):
            draw.line((73, row, 188, row), fill=(228, 228, 228), width=5)
        path = Path(self.temp.name) / "appraisal-compact-stage.jpg"
        image.save(path, quality=95)
        result = subprocess.run([str(self.binary), str(path)], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        decoded = json.loads(result.stdout)
        self.assertEqual(
            (decoded["attack"], decoded["defense"], decoded["stamina"]), values
        )

    def test_stage_manager_fixed_space_vertical_tracks(self) -> None:
        # landscape-left game window represented inside MCP's fixed portrait
        # coordinate space: stamina/defense/attack appear left-to-right.
        values = (7, 0, 13)
        image = Image.new("RGB", (1024, 1366), (40, 40, 48))
        draw = ImageDraw.Draw(image)
        top, bottom = 422, 586
        span = bottom - top + 1
        for x, value in zip((274, 318, 362), reversed(values)):
            draw.rounded_rectangle(
                (x - 4, top, x + 4, bottom), radius=4, fill=(228, 228, 228)
            )
            if value:
                endpoint = top + round(value * span / 15) - 1
                draw.rounded_rectangle(
                    (x - 4, top, x + 4, endpoint), radius=4, fill=(230, 169, 89)
                )
            for divider in (top + round(span / 3), top + round(2 * span / 3)):
                draw.rectangle((x - 4, divider - 1, x + 4, divider), fill="white")
        path = Path(self.temp.name) / "appraisal-stage-manager.png"
        image.save(path)
        result = subprocess.run([str(self.binary), str(path)], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        decoded = json.loads(result.stdout)
        self.assertEqual(
            (decoded["attack"], decoded["defense"], decoded["stamina"]), values
        )
        self.assertGreaterEqual(decoded["confidence"], 0.90)


if __name__ == "__main__":
    unittest.main()
