#!/usr/bin/env python3
"""Unit tests for scripts/auto_release_tag.py."""

from __future__ import annotations

import subprocess
import tempfile
import unittest
from pathlib import Path

from auto_release_tag import ensure_release_tag, normalize_tag_name


class AutoReleaseTagTests(unittest.TestCase):
    def _init_temp_repo(self) -> Path:
        tmp = Path(tempfile.mkdtemp(prefix="leafspan-auto-tag-test-"))
        subprocess.run(["git", "init"], cwd=str(tmp), check=True, capture_output=True)
        subprocess.run(["git", "config", "user.email", "test@example.com"], cwd=str(tmp), check=True)
        subprocess.run(["git", "config", "user.name", "Test User"], cwd=str(tmp), check=True)
        (tmp / "README.md").write_text("# Test\n", encoding="utf-8")
        subprocess.run(["git", "add", "README.md"], cwd=str(tmp), check=True)
        subprocess.run(["git", "commit", "-m", "initial"], cwd=str(tmp), check=True, capture_output=True)
        return tmp

    def test_normalize_tag_name(self) -> None:
        self.assertEqual(normalize_tag_name("1.2"), "v1.2.0")
        self.assertEqual(normalize_tag_name("v1.2.3"), "v1.2.3")
        self.assertEqual(normalize_tag_name("1.3", platform_suffix="macos-b6"), "v1.3.0-macos-b6")
        with self.assertRaises(ValueError):
            normalize_tag_name("invalid-version")

    def test_dry_run_create_idempotent_and_conflict(self) -> None:
        repo = self._init_temp_repo()
        dry = ensure_release_tag(repo, platform="macos", version="1.2", build="5", dry_run=True)
        self.assertEqual(dry["status"], "dry_run")
        self.assertEqual(dry["tag"], "v1.2.0")

        created = ensure_release_tag(repo, platform="macos", version="1.2", build="5")
        self.assertEqual(created["status"], "created")
        self.assertEqual(created["tag"], "v1.2.0")

        again = ensure_release_tag(repo, platform="macos", version="1.2", build="5")
        self.assertEqual(again["status"], "already_tagged")
        self.assertEqual(again["commit"], created["commit"])

        # New commit with same tag must fail closed rather than overwriting release tag
        (repo / "README.md").write_text("# Test 2\n", encoding="utf-8")
        subprocess.run(["git", "add", "README.md"], cwd=str(repo), check=True)
        subprocess.run(["git", "commit", "-m", "second"], cwd=str(repo), check=True, capture_output=True)
        with self.assertRaises(RuntimeError):
            ensure_release_tag(repo, platform="macos", version="1.2", build="5")

    def test_dirty_tree_blocked_unless_allowed(self) -> None:
        repo = self._init_temp_repo()
        (repo / "README.md").write_text("# Dirty\n", encoding="utf-8")
        with self.assertRaises(RuntimeError):
            ensure_release_tag(repo, platform="ios", version="1.3", build="1")

        allowed = ensure_release_tag(repo, platform="ios", version="1.3", build="1", allow_dirty=True)
        self.assertEqual(allowed["status"], "created")
        self.assertEqual(allowed["tag"], "v1.3.0")


if __name__ == "__main__":
    unittest.main()
