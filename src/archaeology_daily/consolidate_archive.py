#!/usr/bin/env python3
"""Copy reports and PDFs into a content-checked archive without changing sources."""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import tempfile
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


def priority(path: Path, preferred_root: Path | None) -> tuple[int, int]:
    preferred = preferred_root is not None and path.is_relative_to(preferred_root)
    return (0 if preferred else 1, -path.stat().st_mtime_ns)


def has_pdf_header(path: Path) -> bool:
    with path.open("rb") as handle:
        return handle.read(1024).lstrip().startswith(b"%PDF-")


def copy_verified(source: Path, destination: Path) -> str:
    if destination.exists():
        if sha256(source) == sha256(destination):
            return "already"
        raise FileExistsError(f"Refusing to overwrite different content: {destination}")
    destination.parent.mkdir(parents=True, exist_ok=True)
    fd, temporary = tempfile.mkstemp(prefix=".copying-", dir=destination.parent)
    os.close(fd)
    temp_path = Path(temporary)
    try:
        shutil.copy2(source, temp_path)
        if sha256(source) != sha256(temp_path):
            raise IOError(f"Checksum mismatch after copy: {source}")
        os.replace(temp_path, destination)
    finally:
        temp_path.unlink(missing_ok=True)
    return "copied"


def consolidate(items: list[dict], kind: str, archive: Path, execute: bool, preferred_root: Path | None) -> dict:
    destination_root = archive / kind
    groups: dict[str, list[dict]] = {}
    for item in items:
        source = Path(item["path"])
        if not source.is_file():
            raise FileNotFoundError(source)
        if sha256(source) != item["sha256"]:
            raise IOError(f"Source changed since inventory: {source}")
        groups.setdefault(source.name, []).append(item)

    records: list[dict] = []
    content_owner: dict[str, str] = {}
    planned = 0
    for basename in sorted(groups):
        candidates = sorted(groups[basename], key=lambda row: priority(Path(row["path"]), preferred_root))
        canonical_item = candidates[0]
        canonical_path = destination_root / basename
        variant_paths: dict[str, Path] = {}
        for item in candidates:
            source = Path(item["path"])
            content_hash = item["sha256"]
            is_variant = content_hash != canonical_item["sha256"]
            invalid_pdf = kind == "papers" and not has_pdf_header(source)
            if is_variant:
                target = variant_paths.setdefault(
                    content_hash,
                    destination_root / "variants" / f"{source.stem}__{content_hash[:12]}{source.suffix}",
                )
            elif kind == "papers" and content_hash in content_owner:
                target = Path(content_owner[content_hash])
            else:
                target = canonical_path
            if invalid_pdf:
                target = destination_root / "quarantine" / f"{source.stem}.html"

            record = dict(item)
            record.update({
                "canonical_path": str(target),
                "role": "invalid" if invalid_pdf else ("variant" if is_variant else "canonical"),
                "validation_status": "quarantined_not_pdf" if invalid_pdf else "valid_pdf",
                "source_preserved": True,
            })
            if execute:
                record["action"] = "already" if target.exists() and sha256(target) == content_hash else copy_verified(source, target)
                if not target.is_file() or sha256(target) != content_hash:
                    raise IOError(f"Destination validation failed: {target}")
                alias = destination_root / basename
                if kind == "papers" and not invalid_pdf and alias != target:
                    record["alias_path"] = str(alias)
                    if os.path.lexists(alias):
                        if alias.is_symlink() and alias.resolve() != target.resolve():
                            raise FileExistsError(f"Alias points elsewhere: {alias}")
                        if not alias.is_symlink() and sha256(alias) != content_hash:
                            raise FileExistsError(f"Refusing to replace different alias content: {alias}")
                    else:
                        alias.parent.mkdir(parents=True, exist_ok=True)
                        alias.symlink_to(os.path.relpath(target, alias.parent))
            else:
                record["action"] = "planned"
                planned += 1
            if kind == "papers":
                content_owner.setdefault(content_hash, str(target))
            records.append(record)

    manifest_path = archive / "index" / f"{kind}-manifest.json"
    payload = {
        "schema_version": 1, "kind": kind,
        "generated_at": time.strftime("%Y-%m-%dT%H:%M:%S%z"),
        "mode": "execute" if execute else "dry-run",
        "source_root_policy": "sources preserved; no deletes or renames",
        "records": records,
    }
    if execute:
        manifest_path.parent.mkdir(parents=True, exist_ok=True)
        temporary = manifest_path.with_suffix(".tmp")
        temporary.write_text(json.dumps(payload, ensure_ascii=False, indent=2) + "\n")
        os.replace(temporary, manifest_path)
    return {
        "kind": kind, "source_paths": len(records),
        "unique_contents": len({row["sha256"] for row in records}),
        "planned_or_written": planned if not execute else sum(row["action"] == "copied" for row in records),
        "variants": sum(row["role"] == "variant" for row in records),
        "quarantined_not_pdf": sum(row["role"] == "invalid" for row in records),
        "manifest": str(manifest_path) if execute else None,
    }


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--manifest", type=Path, required=True, help="JSON list of path, size, mtime_ns and sha256")
    parser.add_argument("--archive-root", type=Path, default=DEFAULT_ARCHIVE)
    parser.add_argument("--preferred-root", type=Path, help="Source tree that wins when basenames have different content")
    parser.add_argument("--execute", action="store_true", help="Copy files; default is a non-mutating dry-run")
    args = parser.parse_args()
    source_items = json.loads(args.manifest.read_text(encoding="utf-8"))
    preferred = args.preferred_root.resolve() if args.preferred_root else None
    results = [
        consolidate([row for row in source_items if row["path"].endswith(".md")], "reports", args.archive_root, args.execute, preferred),
        consolidate([row for row in source_items if row["path"].lower().endswith(".pdf")], "papers", args.archive_root, args.execute, preferred),
    ]
    print(json.dumps({"results": results, "sources_modified": False}, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
