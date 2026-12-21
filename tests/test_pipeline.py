#!/usr/bin/env python3
"""End-to-end tests for validate → atomic publish → seen update."""
from __future__ import annotations

import json
import os
from pathlib import Path
import shutil
import subprocess

TOOLS = Path(__file__).resolve().parents[1]
PIPELINE = TOOLS / "src" / "archaeology_daily" / "report_pipeline.py"
PARSER = Path(os.environ.get("ARCHAEOLOGY_TEST_BINARY", str(TOOLS / "menubar" / "build" / "考古日报.app" / "Contents" / "MacOS" / "ArchaeologyDaily")))
ROOT = TOOLS / ".test-runtime" / "pipeline"
from test_menubar import VALID, EMPTY


def call(command: str, pending: Path, date: str = "2099-12-31", replace: bool = False) -> tuple[subprocess.CompletedProcess, dict]:
    args = ["python3", str(PIPELINE), command, str(pending), "--parser", str(PARSER), "--archive-root", str(ROOT), "--date", date]
    if replace:
        args.append("--replace")
    result = subprocess.run(args, text=True, capture_output=True, timeout=30)
    payload = json.loads(result.stdout) if result.stdout.strip() else json.loads(result.stderr)
    return result, payload


def put_pending(name: str, text: str, date: str = "20991231") -> Path:
    reports = ROOT / "reports"
    reports.mkdir(parents=True, exist_ok=True)
    path = reports / f"{name}_archaeology_daily_report_{date}.pending"
    # The parser requires the standard basename; keep independent case directories.
    case_dir = ROOT / "cases" / name
    case_dir.mkdir(parents=True, exist_ok=True)
    path = case_dir / f"archaeology_daily_report_{date}.pending"
    path.write_text(text)
    return path


def main() -> None:
    if ROOT.exists():
        shutil.rmtree(ROOT)
    (ROOT / "papers").mkdir(parents=True)
    (ROOT / "index").mkdir(parents=True)
    tests = []

    pending = put_pending("valid", VALID)
    result, payload = call("validate", pending)
    assert result.returncode == 0 and payload["ok"], payload
    tests.append("validate-valid")

    result, payload = call("publish", pending)
    assert result.returncode == 0 and payload["published"], payload
    final = ROOT / "reports/archaeology_daily_report_20991231.md"
    assert final.exists() and not pending.exists()
    seen = (ROOT / "index/seen_ids.txt").read_text().split()
    assert "2612.12345" in seen and "2612.23456" in seen
    tests.append("publish-valid-and-update-seen")

    pending = put_pending("replace-requires-flag", VALID)
    result, payload = call("publish", pending)
    assert result.returncode == 1 and not payload["ok"] and pending.exists()
    assert final.exists()
    tests.append("replace-requires-explicit-flag")

    result, payload = call("publish", pending, replace=True)
    assert result.returncode == 0 and payload["published"]
    backups = list((ROOT / "backups/published").glob("20991231-*.md"))
    assert backups
    tests.append("same-day-replace-backs-up-predecessor")

    bad = put_pending("bad", VALID.replace("**本期收录**：3 条", "**本期收录**：4 条"), "20991230")
    before = (ROOT / "index/seen_ids.txt").read_text()
    result, payload = call("publish", bad, "2099-12-30")
    assert result.returncode == 1 and not payload["published"] and bad.exists()
    assert not (ROOT / "reports/archaeology_daily_report_20991230.md").exists()
    assert (ROOT / "index/seen_ids.txt").read_text() == before
    tests.append("failed-validation-preserves-pending-old-report-and-seen")

    empty = put_pending("empty", EMPTY.replace("2099-12-31", "2099-12-29").replace("archaeology_daily_report_20991230.md", "archaeology_daily_report_20991228.md"), "20991229")
    result, payload = call("publish", empty, "2099-12-29")
    assert result.returncode == 0 and payload["published"]
    assert (ROOT / "index/seen_ids.txt").read_text() == before
    tests.append("publish-valid-empty")

    with_pdf = VALID.replace("本期无。\n\n## 八、执行自检", "PDF 共 **1 份**：`test.pdf`。\n\n## 八、执行自检").replace("2099-12-31", "2099-12-28")
    fake = put_pending("fake-pdf", with_pdf, "20991228")
    (ROOT / "papers/test.pdf").write_text("not a pdf")
    result, payload = call("publish", fake, "2099-12-28")
    assert result.returncode == 1 and fake.exists()
    tests.append("reject-html-or-text-fake-pdf")

    source = TOOLS / "examples" / "fixtures" / "minimal.pdf"
    assert source.is_file()
    shutil.copy2(source, ROOT / "papers/test.pdf")
    result, payload = call("publish", fake, "2099-12-28")
    assert result.returncode == 0 and payload["published"], payload
    tests.append("accept-real-pdf-and-publish")

    declared_ok = VALID.replace(
        "- **为什么值得读**：价值甲。",
        "- **为什么值得读**：价值甲。\n- **本地PDF**：`test.pdf`",
    ).replace(
        "本期无。\n\n## 八、执行自检",
        "PDF 共 **1 份**：`test.pdf`。\n\n## 八、执行自检",
    ).replace("2099-12-31", "2099-12-27")
    ok_pending = put_pending("declared-local-pdf-ok", declared_ok, "20991227")
    result, payload = call("validate", ok_pending, "2099-12-27")
    assert result.returncode == 0 and payload["ok"], payload
    tests.append("validate-declared-local-pdf-listed-and-real")

    not_in_sec7 = put_pending(
        "declared-local-pdf-not-in-sec7",
        declared_ok.replace("PDF 共 **1 份**：`test.pdf`。", "本期无。"),
        "20991227",
    )
    result, payload = call("validate", not_in_sec7, "2099-12-27")
    assert result.returncode == 1 and not payload["ok"], payload
    assert any("第七区" in err or "附件清单" in err for err in payload["errors"]), payload
    tests.append("reject-declared-local-pdf-missing-from-section-seven")

    missing_file = put_pending(
        "declared-local-pdf-missing-file",
        declared_ok.replace("`test.pdf`", "`missing.pdf`"),
        "20991227",
    )
    result, payload = call("validate", missing_file, "2099-12-27")
    assert result.returncode == 1 and not payload["ok"], payload
    assert any("本地PDF" in err for err in payload["errors"]), payload
    tests.append("reject-declared-local-pdf-missing-on-disk")

    unsafe = put_pending(
        "declared-local-pdf-unsafe",
        declared_ok.replace("`test.pdf`", "`../papers/test.pdf`"),
        "20991227",
    )
    result, payload = call("validate", unsafe, "2099-12-27")
    assert result.returncode == 1 and not payload["ok"], payload
    assert any("本地PDF" in err for err in payload["errors"]), payload
    tests.append("reject-declared-local-pdf-unsafe-basename")

    (ROOT / "papers/fake-declared.pdf").write_text("<html>not a pdf</html>")
    fake_declared = put_pending(
        "declared-local-pdf-fake",
        declared_ok.replace("`test.pdf`", "`fake-declared.pdf`"),
        "20991227",
    )
    result, payload = call("validate", fake_declared, "2099-12-27")
    assert result.returncode == 1 and not payload["ok"], payload
    tests.append("reject-declared-local-pdf-fake-header")

    (ROOT / "outside-declared.pdf").write_bytes(b"%PDF-1.4\noutside papers\n%%EOF\n")
    escape_link = ROOT / "papers/escape-declared.pdf"
    if escape_link.exists() or escape_link.is_symlink():
        escape_link.unlink()
    escape_link.symlink_to(ROOT / "outside-declared.pdf")
    escape_declared = put_pending(
        "declared-local-pdf-symlink-escape",
        declared_ok.replace("`test.pdf`", "`escape-declared.pdf`"),
        "20991227",
    )
    result, payload = call("validate", escape_declared, "2099-12-27")
    assert result.returncode == 1 and not payload["ok"], payload
    assert any("逃逸" in err for err in payload["errors"]), payload
    tests.append("reject-declared-local-pdf-symlink-escape")

    print(json.dumps({"status": "PASS", "count": len(tests), "tests": tests}, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
