#!/usr/bin/env python3
"""Validate and atomically publish an archaeology daily report.

Validation uses the repaired app parser plus deterministic file checks. Publishing
never edits report content, preserves a pending file on failure, backs up a
same-day predecessor, and updates the arXiv seen index only after publication.
"""
from __future__ import annotations

import argparse
import datetime as dt
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import time

try:
    from .paths import DEFAULT_ARCHIVE, default_parser
except ImportError:
    from paths import DEFAULT_ARCHIVE, default_parser

ID_RE = re.compile(r"(?<![\w.])(\d{2}(?:0[1-9]|1[0-2])\.\d{5})(?:v\d+)?(?!\d)", re.I)
PDF_FIELD_RE = re.compile(r"^\s*[-*+]\s+(?:\*\*(本地\s*PDF|本地附件)\*\*|(本地\s*PDF|本地附件))\s*[：:]?\s*(.*?)\s*$", re.M | re.I)


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def atomic_text(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_suffix(path.suffix + ".tmp")
    temporary.write_text(text, encoding="utf-8")
    os.replace(temporary, path)


def parser_dump(parser: Path, pending: Path) -> dict:
    env = dict(os.environ)
    if os.environ.get("ARCHAEOLOGY_SUPPORT") is None and os.environ.get("ARCHAEOLOGY_TEST_SUPPORT"):
        env["ARCHAEOLOGY_SUPPORT"] = os.environ["ARCHAEOLOGY_TEST_SUPPORT"]
    result = subprocess.run([str(parser), "--dump", str(pending)], env=env, text=True, capture_output=True, timeout=30)
    if result.returncode != 0:
        raise ValueError(f"解析程序退出码 {result.returncode}: {result.stderr.strip()}")
    try:
        return json.loads(result.stdout)
    except json.JSONDecodeError as error:
        raise ValueError(f"解析程序没有返回有效 JSON: {error}") from error


def attachment_section(text: str) -> str:
    match = re.search(r"^## 七、PDF 附件\s*$", text, re.M)
    if not match:
        return ""
    rest = text[match.end():]
    next_section = re.search(r"^## ", rest, re.M)
    return rest[:next_section.start()] if next_section else rest


def validate_attachments(text: str, archive: Path) -> dict:
    section = attachment_section(text)
    names = sorted(set(re.findall(r"`([^`\n]+?\.pdf)`", section, re.I)))
    files = []
    errors = []
    for name in names:
        path = archive / "papers" / Path(name).name
        record = {"name": Path(name).name, "path": str(path)}
        try:
            if not path.is_file():
                raise ValueError("文件不存在")
            with path.open("rb") as handle:
                if handle.read(5) != b"%PDF-":
                    raise ValueError("不是有效 PDF 文件头")
            record["size"] = path.stat().st_size
            record["sha256"] = sha256(path)
        except (OSError, ValueError) as error:
            record["error"] = str(error)
            errors.append(f"附件 {Path(name).name}: {error}")
        files.append(record)
    declared = re.search(r"PDF\s*共\s*(?:\*\*)?(\d+)\s*份", section, re.I)
    if declared and int(declared.group(1)) != len(names):
        errors.append(f"PDF 声明 {declared.group(1)} 份，实际列出 {len(names)} 个唯一文件名")
    return {"files": files, "count": len(names), "errors": errors}


def is_safe_pdf_basename(name: str) -> bool:
    return (
        bool(name)
        and len(name) <= 255
        and name not in {".", ".."}
        and not name.startswith("~")
        and "/" not in name
        and "\\" not in name
        and "\x00" not in name
        and Path(name).suffix.lower() == ".pdf"
    )


def check_real_pdf(path: Path, papers_root: Path | None = None) -> str | None:
    try:
        if not path.is_file():
            return "文件不存在"
        if papers_root is not None:
            root = papers_root.resolve(strict=True)
            resolved = path.resolve(strict=True)
            if root not in resolved.parents:
                return "软链接逃逸出 papers/ 目录"
        if path.stat().st_size <= 5:
            return "文件为空或过小"
        with path.open("rb") as handle:
            if handle.read(5) != b"%PDF-":
                return "不是有效 PDF 文件头"
    except OSError as error:
        return str(error)
    return None


def validate_declared_local_pdfs(text: str, archive: Path) -> list[str]:
    errors = []
    main_text = text.split("## 三、", 1)[0]
    listed = set(re.findall(r"`([^`\n]+?\.pdf)`", attachment_section(text), re.I))
    for match in PDF_FIELD_RE.finditer(main_text):
        raw_value = match.group(3) or ""
        name = re.sub(r"[`*]", "", raw_value).strip()
        if not is_safe_pdf_basename(name):
            errors.append(f"主条 本地PDF 不是安全的 papers/ 纯文件名：{raw_value!r}")
            continue
        if name not in listed:
            errors.append(f"主条 本地PDF `{name}` 未在第七区 PDF 附件清单中列出")
        problem = check_real_pdf(archive / "papers" / name, archive / "papers")
        if problem:
            errors.append(f"主条 本地PDF `{name}`: {problem}")
    return errors


def validate(pending: Path, parser: Path, archive: Path, expected_date: str | None) -> dict:
    errors = []
    if not pending.is_file():
        raise FileNotFoundError(pending)
    text = pending.read_text(encoding="utf-8")
    section_names = [name.replace(" ", "") for name in re.findall(r"^##\s+(.+?)\s*$", text, re.M)]
    expected_sections = [
        "一、智能考古与重要论文", "二、考古新闻与田野发现", "三、简讯",
        "四、增量互证", "五、排除登记", "六、备查", "七、PDF附件", "八、执行自检",
    ]
    if section_names != expected_sections:
        errors.append("八个固定分节必须完整、只出现一次且顺序正确")
    report = parser_dump(parser, pending)
    file_date = report.get("fileDate", "")
    if not re.fullmatch(r"\d{8}", file_date):
        errors.append(f"无法从文件名取得 YYYYMMDD：{pending.name} → {file_date!r}")
    if expected_date and file_date != expected_date.replace("-", ""):
        errors.append(f"文件日期 {file_date} 与执行日期 {expected_date} 不符")
    iso_date = f"{file_date[:4]}-{file_date[4:6]}-{file_date[6:]}" if len(file_date) == 8 else ""
    if iso_date and iso_date not in text.splitlines()[0]:
        errors.append(f"首行标题日期不是 {iso_date}")
    if report.get("validationIssues"):
        errors.extend(report["validationIssues"])
    confidence = report.get("parseConfidence")
    if confidence not in ("good", "empty"):
        errors.append(f"parseConfidence={confidence}，不允许发布")
    entries = [entry for entry in report.get("entries", []) if entry.get("sectionKind") in ("primary", "supplement")]
    if confidence == "good" and not entries:
        errors.append("good 报告没有主条")
    if confidence == "empty" and entries:
        errors.append("empty 报告仍含主条")
    attachments = validate_attachments(text, archive)
    errors.extend(attachments["errors"])
    errors.extend(validate_declared_local_pdfs(text, archive))
    return {
        "ok": not errors,
        "pending": str(pending),
        "file_date": file_date,
        "parse_confidence": confidence,
        "entry_count": len(entries),
        "headline_count": sum(bool(entry.get("isHeadline")) for entry in entries),
        "attachments": attachments,
        "errors": errors,
        "report_sha256": sha256(pending),
        "parser": str(parser),
    }


def included_arxiv_ids(text: str) -> set[str]:
    # Only main entries and short-news count as newly published. Cross-check,
    # excluded, watch-list, attachments and self-check sections never add IDs.
    accepted = text.split("## 四、增量互证", 1)[0]
    # An ID alone is not enough: DOI suffixes can have the same shape. Require
    # an explicit arXiv marker on the same source line as the identifier.
    return {
        match.group(1).lower()
        for line in accepted.splitlines()
        if "arxiv" in line.lower()
        for match in ID_RE.finditer(line)
    }


def publish(pending: Path, parser: Path, archive: Path, expected_date: str | None, replace: bool) -> dict:
    result = validate(pending, parser, archive, expected_date)
    if not result["ok"]:
        result["published"] = False
        result["pending_preserved"] = True
        return result
    date = result["file_date"]
    final = archive / "reports" / f"archaeology_daily_report_{date}.md"
    if final.exists() and not replace:
        result.update({"ok": False, "published": False, "pending_preserved": True})
        result["errors"] = [f"正式日报已存在；如需同日替换必须显式使用 --replace：{final}"]
        return result

    text = pending.read_text(encoding="utf-8")
    seen_path = archive / "index" / "seen_ids.txt"
    old_seen = seen_path.read_text() if seen_path.exists() else ""
    previous_final = archive / "backups" / "published" / f"{date}-{int(time.time())}.md"
    had_final = final.exists()
    try:
        final.parent.mkdir(parents=True, exist_ok=True)
        if had_final:
            previous_final.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(final, previous_final)
        temporary = final.with_suffix(".publishing")
        temporary.write_text(text, encoding="utf-8")
        if sha256(temporary) != result["report_sha256"]:
            raise IOError("发布临时文件校验失败")
        os.replace(temporary, final)

        ids = included_arxiv_ids(text)
        merged = sorted(set(old_seen.split()) | ids)
        atomic_text(seen_path, "".join(f"{arxiv_id}\n" for arxiv_id in merged))
        pending.unlink()
    except Exception:
        # Roll back the formal report and seen file; pending remains for inspection.
        if had_final and previous_final.exists():
            shutil.copy2(previous_final, final)
        elif final.exists():
            final.unlink()
        atomic_text(seen_path, old_seen)
        raise

    added = sorted(set(merged) - set(old_seen.split()))
    event = {
        "timestamp": dt.datetime.now().astimezone().isoformat(),
        "final": str(final), "previous_final": str(previous_final) if had_final else None,
        "report_sha256": result["report_sha256"], "entry_count": result["entry_count"],
        "added_arxiv_ids": added, "seen_count": len(merged),
    }
    log = archive / "index" / "publish-log.jsonl"
    log.parent.mkdir(parents=True, exist_ok=True)
    with log.open("a", encoding="utf-8") as handle:
        handle.write(json.dumps(event, ensure_ascii=False) + "\n")
    result.update({"published": True, "final": str(final), "previous_final": str(previous_final) if had_final else None, "added_arxiv_ids": added, "seen_count": len(merged), "pending_preserved": False})
    return result


def main() -> None:
    parser = argparse.ArgumentParser()
    sub = parser.add_subparsers(dest="command", required=True)
    for name in ("validate", "publish"):
        command = sub.add_parser(name)
        command.add_argument("pending", type=Path)
        command.add_argument("--parser", type=Path, default=default_parser())
        command.add_argument("--archive-root", type=Path, default=DEFAULT_ARCHIVE)
        command.add_argument("--date", help="Expected execution date, YYYY-MM-DD or YYYYMMDD")
        if name == "publish":
            command.add_argument("--replace", action="store_true", help="Back up and replace a same-day report")
    args = parser.parse_args()
    if args.command == "validate":
        result = validate(args.pending, args.parser, args.archive_root, args.date)
    else:
        result = publish(args.pending, args.parser, args.archive_root, args.date, args.replace)
    print(json.dumps(result, ensure_ascii=False, indent=2))
    raise SystemExit(0 if result["ok"] else 1)


if __name__ == "__main__":
    try:
        main()
    except Exception as error:
        print(json.dumps({"ok": False, "error": str(error)}, ensure_ascii=False), file=sys.stderr)
        raise SystemExit(2)
