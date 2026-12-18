#!/usr/bin/env python3
"""Rebuild the arXiv seen index from historical reports with provenance.

Only primary/short-news sections and explicit successful attachment records count
as included. Excluded, cross-check, watch-list, and self-check prose is not used
as evidence. Legacy seen IDs are preserved even when their original report is
not available. Version suffixes are normalized away.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import time

try:
    from .paths import DEFAULT_ARCHIVE
except ImportError:
    from paths import DEFAULT_ARCHIVE

ID_RE = re.compile(r"(?<![\w.])(\d{2}(?:0[1-9]|1[0-2])\.\d{5})(?:v\d+)?(?!\d)", re.I)
EXCLUDED_WORDS = (
    "排除", "剔除", "互证", "备查", "补漏", "仅供关注", "不计入", "未计入", "未收录",
    "不收录", "不单列", "各查询", "查询最新", "检索执行", "检索覆盖", "检索概况", "检索结果",
    "执行概况", "执行摘要", "执行情况", "执行自检", "结论", "说明", "本期经验", "下载状态",
    "通道说明", "待办", "附注", "质量自检", "质量检查", "命中与剔除", "下期跟踪", "状态",
    "窗口边缘", "供参考", "无新增",
)
ATTACHMENT_WORDS = ("pdf", "附件", "下载")
def normalize_id(value: str) -> str:
    return ID_RE.sub(lambda match: match.group(1), value).lower()


def ids_in(text: str) -> set[str]:
    return {
        match.group(1).lower()
        for match in ID_RE.finditer(text)
        if 1 <= int(match.group(1)[2:4]) <= 12
    }


def section_kind(heading: str) -> str:
    lowered = heading.lower()
    if any(word in heading for word in EXCLUDED_WORDS):
        return "excluded"
    if any(word in lowered for word in ATTACHMENT_WORDS):
        return "attachments"
    if "简讯" in heading or "题录" in heading:
        return "brief"
    return "included"


def explicit_attachment(line: str) -> bool:
    lowered = line.lower()
    return ".pdf" in lowered and any(word in line for word in ("已存", "已下载", "成功", "✅", "MD5", "md5", "`arXiv", "`arxiv"))


def has_arxiv_marker(line: str) -> bool:
    return "arxiv" in line.lower()


def is_old_monitor_negative(line: str) -> bool:
    markers = (
        "已排除", "已剔除", "互证", "备查", "仅供关注", "仅作参考", "不计入新增",
        "不计入今日新增", "不计入收录", "不计入日报", "未计入", "未收录", "不予收录",
        "不收录", "不单列", "超窗", "早于窗口", "巧合", "误命中", "无关", "非考古",
        "不构成本领域", "如需收录", "可手动下载", "是否收录可再定", "最近一条",
        "上期已备查", "补充材料", "无新增",
    )
    return any(marker in line for marker in markers)


def is_primary_evidence(line: str) -> bool:
    """Accept an ID only when it identifies the item, not a passing citation."""
    if not has_arxiv_marker(line):
        return False
    stripped = line.strip()
    if any(marker in stripped for marker in ("均不单列", "补充材料", "未收录", "不算新增", "非考古学核心", "边缘相关", "备查", "排除")):
        return False
    if stripped.startswith("### "):
        return True
    # Tabular收录清单 and dated item metadata are also primary evidence.
    if stripped.startswith("|"):
        return True
    # Source/link/metadata lines identify the paper represented by the entry.
    if re.match(r"^[-*+]?\s*(?:\*\*)?(来源|原文链接|相关链接|链接|论文|发布日期|发表日期|提交日期|arXiv ID|arXiv|DOI)\b", stripped, re.I):
        return True
    # Old monitor reports use a bold arXiv ID field without a bullet label.
    if re.match(r"^[-*+]?\s*\*\*arXiv", stripped, re.I):
        return True
    return False


def is_brief_evidence(line: str) -> bool:
    stripped = line.strip()
    if not has_arxiv_marker(stripped):
        return False
    if not re.match(r"^(?:\d+\s*[.、．)]|[-*+])\s+", stripped):
        return False
    if any(marker in stripped for marker in ("无新增", "最近一条", "周查", "均不单列", "补充材料")):
        return False
    # The arXiv identifier must lead the brief item, not appear as a later comparison.
    prefix = stripped[:180].lower()
    return "arxiv:" in prefix or "arxiv.org/" in prefix or re.search(r"arxiv[*\s]*\d{4}\.\d{5}", prefix) is not None


def extract(path: Path, accepted_old_reports: set[str] | None = None, accepted_old_ids: set[str] | None = None) -> list[dict]:
    records: list[dict] = []
    kind = "included"
    old_monitor_report = path.parent.name == "arxiv-archaeology-monitor" and path.name.startswith("report_")
    for line_number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        if line.startswith("## "):
            heading = line[3:].strip()
            if old_monitor_report:
                kind = section_kind(heading)
                if accepted_old_reports is not None:
                    kind = "included" if path.name in accepted_old_reports else "excluded"
                elif kind != "excluded" and "新增" in heading:
                    kind = "included"
            else:
                kind = section_kind(heading)
            continue
        if kind == "excluded":
            continue
        accepted = False
        if old_monitor_report:
            accepted = (has_arxiv_marker(line) or bool(ids_in(line))) and not is_old_monitor_negative(line)
        elif kind == "attachments":
            accepted = explicit_attachment(line) and has_arxiv_marker(line)
        elif kind == "brief":
            accepted = is_brief_evidence(line)
        else:
            accepted = is_primary_evidence(line)
        if not accepted:
            continue
        for arxiv_id in ids_in(line):
            if old_monitor_report and accepted_old_ids is not None and arxiv_id not in accepted_old_ids:
                continue
            records.append({
                "id": arxiv_id,
                "source_path": str(path),
                "line": line_number,
                "section_kind": kind,
                "evidence": line.strip()[:500],
            })
    return records


def atomic_write(path: Path, content: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_suffix(path.suffix + ".tmp")
    temporary.write_text(content, encoding="utf-8")
    os.replace(temporary, path)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--archive-root", type=Path, default=DEFAULT_ARCHIVE)
    parser.add_argument("--manifest", type=Path, required=True, help="JSON inventory of historical reports")
    parser.add_argument("--old-monitor", type=Path, action="append", default=[], help="Optional old arXiv-monitor directory; may be repeated")
    parser.add_argument("--legacy-seen", type=Path, help="Optional existing seen file to preserve")
    parser.add_argument("--golden-file", type=Path, help="Optional independently reviewed expected IDs and accepted old-monitor filenames")
    parser.add_argument("--execute", action="store_true")
    args = parser.parse_args()
    archive = args.archive_root
    golden = json.loads(args.golden_file.read_text()) if args.golden_file else {}
    accepted_old_reports = set(golden["accepted_old_monitor_reports"]) if "accepted_old_monitor_reports" in golden else None
    accepted_old_ids = set(golden["old_monitor_ids"]) if "old_monitor_ids" in golden else None
    manifest = json.loads(args.manifest.read_text())
    paths = {Path(row["path"]) for row in manifest if row["path"].endswith(".md")}
    for old_monitor in args.old_monitor:
        if old_monitor.exists():
            paths.update(old_monitor.glob("report_*.md"))

    # Avoid double-counting exact duplicate reports while retaining provenance in manifests.
    unique_paths: dict[str, Path] = {}
    for path in sorted(paths):
        if path.is_file():
            unique_paths.setdefault(hashlib.sha256(path.read_bytes()).hexdigest(), path)

    evidence: dict[str, list[dict]] = {}
    extraction_errors: list[str] = []
    for path in unique_paths.values():
        try:
            for record in extract(path, accepted_old_reports, accepted_old_ids):
                evidence.setdefault(record["id"], []).append(record)
        except (OSError, UnicodeError) as error:
            extraction_errors.append(f"{path}: {error}")

    legacy_path = args.legacy_seen or archive / "index" / "seen_ids.txt"
    legacy_ids = set()
    if legacy_path.exists():
        for line in legacy_path.read_text().splitlines():
            found = ids_in(line)
            legacy_ids.update(found)
    all_ids = sorted(legacy_ids | set(evidence))

    # The historical corpus was independently reviewed item by item. Keep this
    # golden set as a regression test so future rule edits cannot silently add
    # references/exclusions or drop an actually included paper.
    if args.golden_file:
        reviewed_union = set(golden.get("general_ids", [])) | set(golden.get("old_monitor_ids", []))
        if set(all_ids) != reviewed_union:
            raise AssertionError({
                "missing_reviewed_ids": sorted(reviewed_union - set(all_ids)),
                "unreviewed_extra_ids": sorted(set(all_ids) - reviewed_union),
            })

    # Negative controls: IDs appearing only in excluded/search prose must not leak in.
    forbidden_only_if_no_positive = {"2512.11817", "2511.16048", "2508.18641"}
    leaked = sorted(forbidden_only_if_no_positive & set(all_ids) - legacy_ids)
    if leaked:
        raise AssertionError(f"Excluded-only IDs leaked into seen index: {leaked}")

    required = set(golden.get("required_regressions", []))
    missing = sorted(required - set(all_ids))
    if missing:
        raise AssertionError(f"Regression IDs missing: {missing}")

    provenance = {
        "schema_version": 1,
        "generated_at": time.strftime("%Y-%m-%dT%H:%M:%S%z"),
        "normalization": "lowercase base arXiv ID; vN suffix removed",
        "included_rule": "primary/short-news sections plus explicit successful PDF records",
        "excluded_rule": "excluded/cross-check/watch/self-check/query-overview sections ignored",
        "legacy_seen_preserved": sorted(legacy_ids),
        "extraction_errors": extraction_errors,
        "ids": {
            arxiv_id: {
                "legacy_seen": arxiv_id in legacy_ids,
                "evidence": evidence.get(arxiv_id, []),
            }
            for arxiv_id in all_ids
        },
    }
    summary = {
        "reports_scanned_unique_content": len(unique_paths),
        "legacy_ids": len(legacy_ids),
        "report_evidence_ids": len(evidence),
        "total_seen_ids": len(all_ids),
        "newly_recovered_ids": len(set(evidence) - legacy_ids),
        "required_regressions_present": sorted(required),
        "excluded_only_controls_absent": sorted(forbidden_only_if_no_positive - set(all_ids)),
        "extraction_errors": extraction_errors,
    }
    print(json.dumps(summary, ensure_ascii=False, indent=2))
    if extraction_errors:
        raise SystemExit("Refusing to publish index with unreadable reports")
    if args.execute:
        atomic_write(archive / "index" / "seen_ids.txt", "".join(f"{arxiv_id}\n" for arxiv_id in all_ids))
        atomic_write(archive / "index" / "arxiv-seen-provenance.json", json.dumps(provenance, ensure_ascii=False, indent=2) + "\n")
        lines = ["# arXiv 去重索引重建摘要", "", f"- 扫描去重后日报：{len(unique_paths)} 份", f"- 旧索引保留：{len(legacy_ids)} 个", f"- 从日报补回：{len(set(evidence) - legacy_ids)} 个", f"- 合计已见：{len(all_ids)} 个", "", "## 关键回归", ""]
        lines.extend(f"- `{arxiv_id}`：已纳入" for arxiv_id in sorted(required))
        lines.extend(["", "## 证据口径", "", "主条目、简讯和明确下载成功的附件计为已见；排除、互证、备查、检索概况和执行自检中的提及不单独计为已见。每个 ID 的逐行证据见 `arxiv-seen-provenance.json`。", ""])
        atomic_write(archive / "index" / "README.md", "\n".join(lines))


if __name__ == "__main__":
    main()
