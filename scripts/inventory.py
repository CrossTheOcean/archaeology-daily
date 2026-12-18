#!/usr/bin/env python3
"""Hash a user-selected historical report/PDF tree for consolidation."""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, action="append", required=True, help="General historical report/PDF tree; may be repeated")
    parser.add_argument("--old-monitor", type=Path, action="append", default=[], help="Old arXiv-monitor tree; may be repeated")
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    files: set[Path] = set()
    for root in args.root:
        files.update(root.rglob("archaeology_daily_report_*.md"))
        files.update(root.rglob("*.pdf"))
    for root in args.old_monitor:
        files.update(root.rglob("report_*.md"))
        files.update(root.rglob("*.pdf"))
    records = []
    for path in sorted(files):
        if not path.is_file() or path.is_symlink():
            continue
        stat = path.stat()
        records.append({"path": str(path), "size": stat.st_size, "mtime_ns": stat.st_mtime_ns, "sha256": sha256(path)})
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(records, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(json.dumps({"files": len(records), "output": str(args.output)}, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
