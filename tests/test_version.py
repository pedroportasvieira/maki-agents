"""Tests for the release version contract; no network or Git mutation."""

import importlib.util
from pathlib import Path
import unittest


SPEC = importlib.util.spec_from_file_location(
    "release_version", Path(__file__).resolve().parents[1] / "scripts" / "version.py"
)
version = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(version)


class VersionTests(unittest.TestCase):
    def test_valid(self):
        for text, expected in [("0.1.0\n", (0, 1, 0)), ("10.0.12", (10, 0, 12))]:
            self.assertEqual(version.parse_version(text), expected)

    def test_invalid(self):
        for text in ("v1.0.0", "01.0.0", "1.0", "1.0.0-rc.1", "1.0.0+build",
                     "1.0.0\n\n", " 1.0.0", "1.0.0 ", "1.0.-1", ""):
            with self.subTest(text=text), self.assertRaises(ValueError):
                version.parse_version(text)

    def test_bootstrap(self):
        version.validate_bump(None, (0, 1, 0))
        with self.assertRaises(ValueError):
            version.validate_bump(None, (0, 0, 1))

    def test_patch_minor_major(self):
        for target in ((0, 1, 3), (0, 2, 0), (1, 0, 0)):
            version.validate_bump((0, 1, 2), target)

    def test_reject_same_downgrade_and_invalid_reset(self):
        for target in ((0, 1, 2), (0, 1, 1), (0, 1, 4), (0, 2, 1), (1, 1, 0)):
            with self.subTest(target=target), self.assertRaises(ValueError):
                version.validate_bump((0, 1, 2), target)


if __name__ == "__main__":
    unittest.main()
