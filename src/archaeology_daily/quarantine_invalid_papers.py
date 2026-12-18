#!/usr/bin/env python3
"""Quarantine archived .pdf files whose bytes are not PDFs, without deleting them."""
from __future__ import annotations

import hashlib
import json
import os
from pathlib import Path
import time

try:
    from .paths import DEFAULT_ARCHIVE
except ImportError:
    from paths import DEFAULT_ARCHIVE


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def main() -> None:
    import argparse
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive-root", type=Path, default=DEFAULT_ARCHIVE)
    args = parser.parse_args()
    ROOT = args.archive_root
    PAPERS = ROOT / "papers"
    QUARANTINE = PAPERS / "quarantine"
    QUARANTINE.mkdir(parents=True, exist_ok=True)
    records = []
    for path in sorted(PAPERS.glob("*.pdf")):
        if path.is_symlink() or not path.is_file():
            continue
        with path.open("rb") as handle:
            header = handle.read(1024).lstrip()
        valid = header.startswith(b"%PDF-")
        record = {"path": str(path), "sha256": sha256(path), "valid_pdf": valid}
        if not valid:
            target = QUARANTINE / f"{path.stem}.html"
            if target.exists():
                if sha256(target) != record["sha256"]:
                    raise FileExistsError(f"Different quarantine content exists: {target}")
            else:
                os.replace(path, target)
            record["quarantine_path"] = str(target)
            record["reason"] = "file extension is .pdf but content is not PDF"
        records.append(record)
    # Keep the operation idempotent: previously quarantined HTML files must stay
    # visible in the report instead of being mislabeled as valid on a later run.
    known = {record["path"] for record in records}
    for target in sorted(QUARANTINE.glob("*.html")):
        if str(target) not in known:
            records.append({
                "path": str(target), "sha256": sha256(target), "valid_pdf": False,
                "quarantine_path": str(target), "reason": "previously quarantined non-PDF content",
            })
    manifest_path = ROOT / "index" / "papers-manifest.json"
    manifest = json.loads(manifest_path.read_text()) if manifest_path.exists() else {"records": []}
    by_hash = {record["sha256"]: record for record in records if not record["valid_pdf"]}
    for row in manifest["records"]:
        invalid = by_hash.get(row["sha256"])
        row["validation_status"] = "quarantined_not_pdf" if invalid else "valid_pdf"
        if invalid:
            row["quarantine_path"] = invalid["quarantine_path"]
    temporary = manifest_path.with_suffix(".tmp")
    temporary.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n")
    os.replace(temporary, manifest_path)
    output = {
        "generated_at": time.strftime("%Y-%m-%dT%H:%M:%S%z"),
        "valid_pdf_files": sum(row["valid_pdf"] for row in records),
        "quarantined_files": sum(not row["valid_pdf"] for row in records),
        "records": records,
    }
    output_path = ROOT / "index" / "papers-validation.json"
    output_path.write_text(json.dumps(output, ensure_ascii=False, indent=2) + "\n")
    print(json.dumps({key: value for key, value in output.items() if key != "records"}, ensure_ascii=False, indent=2))
    print("quarantined:", [Path(row["quarantine_path"]).name for row in records if not row["valid_pdf"]])


if __name__ == "__main__":
    main()
