#!/usr/bin/env python3
"""Extra portable unit tests; no network, private data or production paths."""
from __future__ import annotations

import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

PROJECT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(PROJECT / "src"))
from archaeology_daily import report_pipeline
from archaeology_daily import consolidate_archive, daily_check, rebuild_arxiv_index, quarantine_invalid_papers


def main() -> None:
    temporary = Path(tempfile.mkdtemp(prefix="archaeology-daily-tools-"))
    try:
        text = "arXiv:2612.12345 and DOI 10.15184/aqy.2026.10478\n" \
               "https://arxiv.org/abs/2612.23456\n" \
               "https://doi.org/10.36615/safa.21.5003.2026\n"
        assert report_pipeline.included_arxiv_ids(text) == {"2612.12345", "2612.23456"}

        source = temporary / "source"
        source.mkdir()
        (source / "archaeology_daily_report_20991231.md").write_text("first")
        nested = source / "nested"
        nested.mkdir()
        (nested / "archaeology_daily_report_20991231.md").write_text("second")
        (source / "one.pdf").write_bytes(b"%PDF-one")
        (source / "two.pdf").write_bytes(b"%PDF-one")
        (source / "fake.pdf").write_text("not a pdf")
        items = []
        for path in source.rglob("*"):
            if path.is_file():
                items.append({"path": str(path), "sha256": hashlib.sha256(path.read_bytes()).hexdigest()})
        archive = temporary / "archive"
        summary = consolidate_archive.consolidate([row for row in items if row["path"].endswith(".pdf")], "papers", archive, True, source)
        assert summary["unique_contents"] == 2
        report_result = consolidate_archive.consolidate([row for row in items if row["path"].endswith(".md")], "reports", archive, True, source)
        assert report_result["variants"] == 1
        assert (archive / "papers/one.pdf").is_file()
        assert (archive / "papers/two.pdf").is_symlink()
        assert (archive / "papers/quarantine/fake.html").is_file()

        reports = source / "reports"
        reports.mkdir()
        positive = reports / "archaeology_daily_report_20991231.md"
        positive.write_text("## 一、收录\n### 1. arXiv:2612.12345\n## 五、排除\narXiv:2612.99999\n")
        extracted = rebuild_arxiv_index.extract(positive)
        assert {row["id"] for row in extracted} == {"2612.12345"}
        old = temporary / "arxiv-archaeology-monitor"
        old.mkdir()
        (old / "report_2099-12-31.md").write_text("## 新增论文\n- arXiv:2612.12345\n## 排除\narXiv:2612.99999\n## 补漏提示（不计入今日新增）\narXiv:2612.88888\n## 窗口边缘提示（仅供关注）\narXiv:2612.77777\n")
        assert {row["id"] for row in rebuild_arxiv_index.extract(old / "report_2099-12-31.md")} == {"2612.12345"}

        (archive / "ingest").mkdir(exist_ok=True)
        (archive / "index/arxiv_monitor").mkdir(parents=True)
        candidate = {
            "type": "journal", "title": "Example", "authors": "Example Author", "source": "Example Journal",
            "url": "https://example.com/paper", "doi_or_arxiv_id": "", "published_date": "2099-12-31",
            "date_evidence": "synthetic fixture", "abstract_or_summary": "synthetic fixture",
            "local_files": [], "query": "synthetic fixture",
        }
        (archive / "ingest/20991231_candidates.json").write_text(json.dumps({"run_date": "2099-12-31", "candidates": [candidate]}))
        (archive / "index/arxiv_monitor/20991231_example.xml").write_text("<feed />")
        old_root = daily_check.ROOT
        daily_check.ROOT = archive
        assert daily_check.collector("20991231")["ok"]
        daily_check.ROOT = old_root

        parser = PROJECT / "menubar/build/考古日报.app/Contents/MacOS/ArchaeologyDaily"
        assert parser.is_file(), "Build the menubar before running tests"
        result = subprocess.run([
            sys.executable, str(PROJECT / "scripts/configure.py"),
            "--archive-root", str(temporary / "configured"), "--parser", str(parser),
        ], text=True, capture_output=True, timeout=30)
        assert result.returncode == 0, result.stderr
        rendered = (PROJECT / "local/dsh/DAILY_TASK.md").read_text()
        assert str(temporary / "configured") in rendered
        assert "{{" not in rendered
        print(json.dumps({"status": "PASS", "tests": ["arxiv-id-context", "consolidate-and-quarantine", "evidence-roles", "collector-gate", "configure"], "count": 5}, ensure_ascii=False, indent=2))
    finally:
        shutil.rmtree(temporary, ignore_errors=True)


if __name__ == "__main__":
    main()
