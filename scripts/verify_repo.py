#!/usr/bin/env python3
"""Fail on common credential patterns, private paths and malformed JSON before publishing."""
from __future__ import annotations

import json
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
SKIPPED = {".git", ".test-runtime", "local", "menubar/build", "__pycache__", ".venv", "dist", "build"}
TEXT_SUFFIXES = {".py", ".md", ".swift", ".sh", ".json", ".toml", ".yml", ".yaml", ".txt", ".css", ".plist", ".gitignore", ".gitattributes", ""}
SECRET_PATTERNS = {
    "private home path": re.compile(r"/Users/crosstheocean(?:/|\\)"),
    "API token": re.compile(r"\bsk-[A-Za-z0-9_-]{16,}"),
    "JWT": re.compile(r"\beyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\."),
    "bearer credential": re.compile(r"\bBearer\s+[A-Za-z0-9._-]{16,}"),
    "inline API key assignment": re.compile(r"(?i)(?:api[_-]?key|access[_-]?token)\s*[:=]\s*['\"][^'\"]{8,}"),
}


def main() -> None:
    problems: list[str] = []
    files = []
    for path in ROOT.rglob("*"):
        relative = path.relative_to(ROOT)
        if not path.is_file() or any(part in SKIPPED for part in relative.parts) or relative.as_posix().startswith("menubar/build/"):
            continue
        files.append(path)
        if path.suffix.lower() in {".db", ".sqlite", ".sqlite3", ".pem", ".key"}:
            problems.append(f"private or binary runtime file: {relative}")
        if path.suffix.lower() not in TEXT_SUFFIXES and path.name not in {"Makefile", "LICENSE"}:
            continue
        text = path.read_text(encoding="utf-8", errors="replace")
        for label, pattern in SECRET_PATTERNS.items():
            if pattern.search(text):
                problems.append(f"{label}: {relative}")
        if path.suffix == ".json":
            try:
                json.loads(text)
            except json.JSONDecodeError as error:
                problems.append(f"invalid JSON {relative}: {error}")
    for required in ("README.md", "LICENSE", ".gitignore", "pyproject.toml", "dsh/DAILY_TASK.md", "menubar/src/build.sh"):
        if not (ROOT / required).is_file():
            problems.append(f"missing required file: {required}")
    if problems:
        print("\n".join(f"FAIL {problem}" for problem in problems), file=sys.stderr)
        raise SystemExit(1)
    print(json.dumps({"status": "PASS", "checked_files": len(files), "secret_scan": "no known private paths or credential patterns"}, indent=2))


if __name__ == "__main__":
    main()
