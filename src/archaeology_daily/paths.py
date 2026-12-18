"""Resolve user data locations without embedding a developer's home directory."""
from __future__ import annotations

import os
from pathlib import Path

PROJECT_ROOT = Path(__file__).resolve().parents[2]
DEFAULT_ARCHIVE = Path(
    os.environ.get("ARCHAEOLOGY_HOME", str(Path.home() / "Documents" / "ArchaeologyDaily"))
).expanduser()


def default_parser() -> Path:
    """Prefer the repository's build, then a normal per-user application install."""
    configured = os.environ.get("ARCHAEOLOGY_PARSER")
    if configured:
        return Path(configured).expanduser()
    executable = "Contents/MacOS/ArchaeologyDaily"
    local = PROJECT_ROOT / "menubar" / "build" / "考古日报.app" / executable
    if local.is_file():
        return local
    return Path.home() / "Applications" / "考古日报.app" / executable
