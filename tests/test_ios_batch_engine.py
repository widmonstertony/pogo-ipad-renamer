from __future__ import annotations

from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]


@unittest.skipUnless(sys.platform == "darwin", "Objective-C Foundation host test requires macOS")
class IOSBatchEngineTests(unittest.TestCase):
    def test_whole_screen_overlay_cannot_be_hidden_by_detail_crop(self) -> None:
        with tempfile.TemporaryDirectory(prefix="pogo-screen-") as directory:
            executable = Path(directory) / "screen_host"
            subprocess.run(["clang", "-fobjc-arc", "-framework", "Foundation",
                            str(ROOT / "ios/tests/screen_policy_host.m"),
                            str(ROOT / "ios/daemon/PGOScreenPolicy.m"), "-o", str(executable)],
                           check=True, capture_output=True, text=True)
            result = subprocess.run([str(executable)], check=True, capture_output=True, text=True)
        self.assertIn("whole-screen overlays outrank detail crops", result.stdout)

    def test_memory_budget_rejects_other_processes_and_verifies_kernel_limits(self) -> None:
        with tempfile.TemporaryDirectory(prefix="pogo-memory-") as directory:
            executable = Path(directory) / "memory_host"
            subprocess.run(["clang", "-Wall", "-Wextra", "-Werror",
                            str(ROOT / "ios/tests/memory_budget_host.c"), "-o", str(executable)],
                           check=True, capture_output=True, text=True)
            result = subprocess.run([str(executable)], check=True, capture_output=True, text=True)
        self.assertIn("bounded parent-only memory budget verified", result.stdout)

    def test_low_confidence_title_never_authorizes_default_rename(self) -> None:
        with tempfile.TemporaryDirectory(prefix="pogo-detail-") as directory:
            executable = Path(directory) / "detail_host"
            subprocess.run(
                [
                    "clang", "-fobjc-arc", "-framework", "Foundation",
                    str(ROOT / "ios/tests/detail_identity_synthetic_host.m"),
                    str(ROOT / "ios/daemon/PGODetailIdentity.m"),
                    "-o", str(executable),
                ],
                check=True,
                capture_output=True,
                text=True,
            )
            result = subprocess.run([str(executable)], check=True, capture_output=True, text=True)
        self.assertIn("requires batch consensus", result.stdout)

    def test_complete_rename_readback_and_next_pokemon_transition(self) -> None:
        with tempfile.TemporaryDirectory(prefix="pogo-batch-") as directory:
            executable = Path(directory) / "batch_host"
            subprocess.run(
                [
                    "clang", "-fobjc-arc", "-framework", "Foundation",
                    str(ROOT / "ios/tests/batch_host.m"),
                    str(ROOT / "ios/daemon/PGOBatchEngine.m"),
                    str(ROOT / "ios/daemon/PGOFieldVerifier.m"),
                    str(ROOT / "ios/daemon/PGONickname.m"),
                    "-o", str(executable),
                ],
                check=True,
                capture_output=True,
                text=True,
            )
            result = subprocess.run([str(executable)], check=True, capture_output=True, text=True)
            self.assertIn("full on-device batch transition passed", result.stdout)


if __name__ == "__main__":
    unittest.main()
