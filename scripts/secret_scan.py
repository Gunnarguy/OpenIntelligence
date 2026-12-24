#!/usr/bin/env python3
"""Lightweight heuristic scanner for accidental secrets.

Usage:
    python3 scripts/secret_scan.py [path]      # every file git tracks or would add
    python3 scripts/secret_scan.py --staged    # what the next commit would publish (the pre-commit hook runs this)
    python3 scripts/secret_scan.py --all       # git-ignored files too

- Scans text files for the key types this project uses (see PATTERNS). Tests: scripts/test_secret_scan.py.
- Skips binary files and directories listed in IGNORE_DIRS.
- Exits with zero when no issues are found, otherwise prints where each match is, not the key, and exits 1.
"""

from __future__ import annotations

import argparse
import re
import subprocess
import sys
from pathlib import Path

# Directories we can safely skip on every run
IGNORE_DIRS = {
    ".git",
    "build",
    ".build",
    ".swiftpm",
    "DerivedData",
    "Tests.xcresult",
    "xcuserdata",
    "__pycache__",
    "node_modules",
    "Vendor",
    "vendor",
    "exclude",  # Excluded sources in vendored packages
}

# File extensions that are typically binary or generated
BINARY_EXTENSIONS = {
    ".png",
    ".jpg",
    ".jpeg",
    ".gif",
    ".pdf",
    ".xcassets",
    ".xcarchive",
    ".ipa",
    ".zip",
    ".bin",
    ".dylib",
}

# Patterns for suspicious secrets. Until 2026-12-24 there were five, and they missed OpenAI project keys, RSA and EC
# private keys, and every Google, GitHub and App Store Connect key below.
PATTERNS = {
    "openai_key": re.compile(r"(?<![A-Za-z0-9])sk-[A-Za-z0-9_\-]{20,}"),
    "aws_access": re.compile(r"AKIA[0-9A-Z]{16}"),
    "google_api": re.compile(r"AIza[0-9A-Za-z\-_]{35}"),
    "google_oauth_secret": re.compile(r"GOCSPX-[A-Za-z0-9_\-]{20,}"),
    "google_ads_token": re.compile(r"developer[_-]?token[\"']?\s*[:=]\s*[\"']?[A-Za-z0-9_\-]{20,}", re.IGNORECASE),
    "github_token": re.compile(r"(?<![A-Za-z0-9])(?:gh[pousr]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{50,})"),
    "asc_key": re.compile(r"ASC_KEY_BASE64[\"']?\s*[:=]\s*[\"']?[A-Za-z0-9+/=_\-]{40,}"),
    "generic_api": re.compile(r"api[_-]?key[\"']?\s*[:=]\s*[\"']?[A-Za-z0-9_\-]{16,}[\"']?", re.IGNORECASE),
    "private_key": re.compile(r"-----BEGIN (?:[A-Z]+ )*PRIVATE KEY-----"),
}


def is_binary(path: Path) -> bool:
    if path.suffix in BINARY_EXTENSIONS:
        return True
    try:
        with path.open("rb") as handle:
            chunk = handle.read(1024)
        return b"\0" in chunk
    except OSError:
        return True


def scan_text(text: str) -> list[tuple[str, int]]:
    """The kind and line number of every match. The key itself is never returned, so it cannot reach a log."""
    return [(name, text.count("\n", 0, match.start()) + 1)
            for name, pattern in PATTERNS.items() for match in pattern.finditer(text)]


def scan_file(path: Path) -> list[tuple[str, int]]:
    try:
        return scan_text(path.read_text(encoding="utf-8"))
    except (UnicodeDecodeError, OSError):
        return []


def git_lines(root: Path, *args: str) -> list[str] | None:
    """NUL-separated names from a git command, or None outside a repository."""
    try:
        result = subprocess.run(["git", "-C", str(root), *args], capture_output=True)
    except OSError:
        return None
    return [n for n in result.stdout.decode("utf-8", "replace").split("\0") if n] if result.returncode == 0 else None


def scan_staged(root: Path) -> int | None:
    names = git_lines(root, "diff", "--cached", "--name-only", "--diff-filter=ACMR", "-z")
    if names is None:
        return None
    count = 0
    for name in names:
        if Path(name).suffix in BINARY_EXTENSIONS:
            continue
        blob = subprocess.run(["git", "-C", str(root), "show", f":{name}"], capture_output=True).stdout
        if b"\0" in blob[:1024]:
            continue
        for kind, line in scan_text(blob.decode("utf-8", "replace")):
            count += 1
            print(f"{name}:{line}: [{kind}]")
    return count


def should_skip(path: Path) -> bool:
    parts = set(part for part in path.parts)
    return bool(parts & IGNORE_DIRS)


def main() -> int:
    parser = argparse.ArgumentParser(description="Scan repository for accidental secrets")
    parser.add_argument("root", nargs="?", default=".", help="Directory to scan")
    parser.add_argument("--staged", action="store_true", help="scan what is staged for commit")
    parser.add_argument("--all", action="store_true", help="scan git-ignored files too")
    args = parser.parse_args()

    root = Path(args.root).resolve()
    if not root.exists():
        print(f"error: path {root} does not exist", file=sys.stderr)
        return 2

    findings_count = 0
    if args.staged:
        staged = scan_staged(root)
        if staged is None:
            print(f"error: {root} is not a git repository", file=sys.stderr)
            return 2
        findings_count = staged
    else:
        # A git-ignored file cannot reach the public repository, so it is read only with --all, or outside git.
        names = None if args.all or root.is_file() else git_lines(root, "ls-files", "-co", "--exclude-standard", "-z")
        paths = [root] if root.is_file() else root.rglob("*") if names is None else (root / name for name in names)
        for path in paths:
            if not path.is_file() or should_skip(path.relative_to(root)) or is_binary(path):
                continue
            for name, line in scan_file(path):
                findings_count += 1
                print(f"{path}:{line}: [{name}]")

    if findings_count == 0:
        print("✅ secret_scan: no sensitive tokens discovered")
        return 0

    print(f"❌ secret_scan: found {findings_count} potential secret(s)", file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main())
