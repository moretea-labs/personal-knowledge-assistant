#!/usr/bin/env python3
"""Automatic, idempotent release Git tagging for Leafspan (macOS & iOS/iPadOS).

Reads canonical bundle version metadata (or accepts explicit --version/--build),
normalizes SemVer tags (e.g., 1.2 -> v1.2.0), verifies clean working tree by
default, creates an annotated Git tag without overwriting existing tags on
divergent commits, and optionally pushes the tag to origin.
"""

from __future__ import annotations

import argparse
import json
import plistlib
import re
import subprocess
import sys
from pathlib import Path


SEMVER_RE = re.compile(r"^v?(\d+)\.(\d+)(?:\.(\d+))?(?:[-+][0-9A-Za-z.-]+)?$")


def normalize_tag_name(version: str, prefix: str = "v", platform_suffix: str | None = None) -> str:
    raw = version.strip()
    match = SEMVER_RE.match(raw)
    if not match:
        raise ValueError(f"Unsupported version string for release tag: {version!r}")
    major, minor, patch = match.group(1), match.group(2), match.group(3) or "0"
    tag = f"{prefix}{major}.{minor}.{patch}"
    if platform_suffix:
        tag = f"{tag}-{platform_suffix}"
    return tag


def read_macos_version(repo_root: Path) -> tuple[str, str]:
    plist_path = repo_root / "integrations" / "pks-notes-macos" / "Resources" / "Info.plist"
    with plist_path.open("rb") as fh:
        data = plistlib.load(fh)
    version = str(data.get("CFBundleShortVersionString", "")).strip()
    build = str(data.get("CFBundleVersion", "")).strip()
    if not version:
        raise ValueError(f"Missing CFBundleShortVersionString in {plist_path}")
    return version, build


def read_ios_version(repo_root: Path) -> tuple[str, str]:
    project_yml = repo_root / "integrations" / "pks-notes-ipad" / "project.yml"
    content = project_yml.read_text(encoding="utf-8")
    ver_match = re.search(r"MARKETING_VERSION:\s*[\"']?([0-9]+(?:\.[0-9]+){1,2})[\"']?", content)
    build_match = re.search(r"CURRENT_PROJECT_VERSION:\s*[\"']?([0-9]+)[\"']?", content)
    if not ver_match:
        raise ValueError(f"Missing MARKETING_VERSION in {project_yml}")
    return ver_match.group(1), (build_match.group(1) if build_match else "")


def run_git(repo_root: Path, *args: str, check: bool = True) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        ["git", *args],
        cwd=str(repo_root),
        text=True,
        capture_output=True,
        check=check,
    )


def resolve_commit(repo_root: Path, ref: str) -> str:
    res = run_git(repo_root, "rev-parse", f"{ref}^{{commit}}")
    return res.stdout.strip()


def existing_tag_commit(repo_root: Path, tag_name: str) -> str | None:
    res = run_git(repo_root, "rev-parse", "--verify", f"refs/tags/{tag_name}^{{commit}}", check=False)
    if res.returncode != 0:
        return None
    return res.stdout.strip()


def is_working_tree_dirty(repo_root: Path) -> bool:
    res = run_git(repo_root, "status", "--porcelain")
    return bool(res.stdout.strip())


def ensure_release_tag(
    repo_root: Path,
    *,
    platform: str = "all",
    version: str | None = None,
    build: str | None = None,
    target: str = "HEAD",
    prefix: str = "v",
    platform_tag: bool = False,
    message: str | None = None,
    push: bool = False,
    remote: str = "origin",
    dry_run: bool = False,
    allow_dirty: bool = False,
) -> dict[str, object]:
    if not version:
        if platform == "ios":
            version, detected_build = read_ios_version(repo_root)
            build = build or detected_build
        elif platform == "macos":
            version, detected_build = read_macos_version(repo_root)
            build = build or detected_build
        else:
            mac_ver, mac_build = read_macos_version(repo_root)
            ios_ver, ios_build = read_ios_version(repo_root)
            if mac_ver != ios_ver:
                raise ValueError(
                    f"Version mismatch between macOS ({mac_ver}) and iOS/iPadOS ({ios_ver}); pass --version explicitly."
                )
            version = mac_ver
            if not build:
                build = f"macOS {mac_build}, iOS {ios_build}"

    platform_suffix = None
    if platform_tag:
        if platform not in ("macos", "ios"):
            raise ValueError("--platform-tag requires --platform macos or --platform ios")
        platform_suffix = f"{platform}-b{build}" if build else platform

    tag_name = normalize_tag_name(version, prefix=prefix, platform_suffix=platform_suffix)
    target_sha = resolve_commit(repo_root, target)

    if target == "HEAD" and not allow_dirty and is_working_tree_dirty(repo_root):
        raise RuntimeError(
            "Working tree has uncommitted changes; commit changes first or pass --allow-dirty."
        )

    existing_sha = existing_tag_commit(repo_root, tag_name)
    if existing_sha is not None:
        if existing_sha != target_sha:
            raise RuntimeError(
                f"Release tag {tag_name} already exists at {existing_sha[:12]}, "
                f"which differs from target {target_sha[:12]}. Refusing to overwrite."
            )
        pushed = False
        if push and not dry_run:
            run_git(repo_root, "push", remote, f"refs/tags/{tag_name}")
            pushed = True
        return {
            "ok": True,
            "status": "already_tagged",
            "tag": tag_name,
            "commit": target_sha,
            "pushed": pushed,
            "dry_run": dry_run,
        }

    if not message:
        if build:
            message = f"Release Leafspan {tag_name} ({platform}: {version}, build {build})"
        else:
            message = f"Release Leafspan {tag_name} ({platform}: {version})"

    if dry_run:
        return {
            "ok": True,
            "status": "dry_run",
            "tag": tag_name,
            "commit": target_sha,
            "message": message,
            "pushed": False,
            "dry_run": True,
        }

    run_git(repo_root, "tag", "-a", tag_name, "-m", message, target_sha)
    pushed = False
    if push:
        run_git(repo_root, "push", remote, f"refs/tags/{tag_name}")
        pushed = True

    return {
        "ok": True,
        "status": "created",
        "tag": tag_name,
        "commit": target_sha,
        "message": message,
        "pushed": pushed,
        "dry_run": False,
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Create an idempotent annotated Git release tag for Leafspan.")
    parser.add_argument("--repo-root", type=Path, default=Path(__file__).resolve().parent.parent)
    parser.add_argument("--platform", choices=["all", "macos", "ios"], default="all")
    parser.add_argument("--version", default=None)
    parser.add_argument("--build", default=None)
    parser.add_argument("--target", default="HEAD")
    parser.add_argument("--prefix", default="v")
    parser.add_argument("--platform-tag", action="store_true")
    parser.add_argument("--message", default=None)
    parser.add_argument("--push", action="store_true")
    parser.add_argument("--remote", default="origin")
    parser.add_argument("--dry-run", action="store_true")
    parser.add_argument("--allow-dirty", action="store_true")
    parser.add_argument("--json", action="store_true", dest="as_json")
    args = parser.parse_args(argv)

    try:
        result = ensure_release_tag(
            args.repo_root,
            platform=args.platform,
            version=args.version,
            build=args.build,
            target=args.target,
            prefix=args.prefix,
            platform_tag=args.platform_tag,
            message=args.message,
            push=args.push,
            remote=args.remote,
            dry_run=args.dry_run,
            allow_dirty=args.allow_dirty,
        )
    except Exception as exc:
        if args.as_json:
            print(json.dumps({"ok": False, "error": str(exc)}, ensure_ascii=False))
        else:
            print(f"[auto-release-tag] ERROR: {exc}", file=sys.stderr)
        return 1

    if args.as_json:
        print(json.dumps(result, ensure_ascii=False))
    else:
        print(
            f"[auto-release-tag] {result['status']}: {result['tag']} -> {str(result['commit'])[:12]}"
            + (" (pushed)" if result.get("pushed") else "")
        )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
