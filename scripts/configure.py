#!/usr/bin/env python3
"""Create ignored, machine-specific DSH prompts from the versioned templates."""
from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import sys

PROJECT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(PROJECT / "src"))
from archaeology_daily.paths import DEFAULT_ARCHIVE, default_parser


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive-root", type=Path, default=DEFAULT_ARCHIVE, help="Existing or new data archive")
    parser.add_argument("--parser", type=Path, default=default_parser(), help="Built ArchaeologyDaily executable")
    parser.add_argument("--support-dir", type=Path, default=Path.home() / "Library/Application Support/考古日报")
    args = parser.parse_args()
    archive = args.archive_root.expanduser().resolve()
    parser_path = args.parser.expanduser().resolve()
    support = args.support_dir.expanduser().resolve()
    if not parser_path.is_file():
        raise SystemExit(f"Parser not found. Run 'bash menubar/src/build.sh' first: {parser_path}")
    for name in ("reports", "papers", "ingest", "index/arxiv_monitor", "index/dsh-runs", "backups/published"):
        (archive / name).mkdir(parents=True, exist_ok=True)
    seen = archive / "index/seen_ids.txt"
    seen.touch(exist_ok=True)
    prompt_dir = PROJECT / "local" / "dsh"
    prompt_dir.mkdir(parents=True, exist_ok=True)
    replacements = {
        "{{ARCHIVE_ROOT}}": str(archive),
        "{{PIPELINE_PATH}}": str(PROJECT / "src/archaeology_daily/report_pipeline.py"),
        "{{DSH_PROMPT_DIR}}": str(prompt_dir),
        "{{SUPPORT_DIR}}": str(support),
        "{{MENUBAR_SOURCE_DIR}}": str(PROJECT / "menubar/src"),
    }
    for name in ("DAILY_TASK.md", "COLLECTOR.md", "EDITOR.md"):
        text = (PROJECT / "dsh" / name).read_text(encoding="utf-8")
        for key, value in replacements.items():
            text = text.replace(key, value)
        if "{{" in text or "}}" in text:
            raise SystemExit(f"Unreplaced placeholder in dsh/{name}")
        (prompt_dir / name).write_text(text, encoding="utf-8")
    config = {
        "archiveRoot": str(archive), "parser": str(parser_path), "supportDir": str(support),
        "coordinatorPrompt": str(prompt_dir / "DAILY_TASK.md"),
        "schedule": "Every day at 09:00 Asia/Shanghai; target=new",
        "note": "Generated locally. No credentials are stored in this file.",
    }
    (PROJECT / "local" / "config.json").write_text(json.dumps(config, ensure_ascii=False, indent=2) + "\n")
    print(json.dumps(config, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
