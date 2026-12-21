#!/usr/bin/env python3
"""Audit report-to-local-PDF mappings without changing archive data.

Matching is deliberately exact: normalized URL, DOI, or arXiv ID with any vN
suffix removed. Candidate paths contribute only a basename; the file must then
pass containment and PDF-header checks below the archive's current papers/.
"""
from __future__ import annotations

import argparse
import json
from pathlib import Path
import re
import sys
from urllib.parse import unquote, urlsplit, urlunsplit

ENTRY_RE = re.compile(r"^###\s+(\d+)\.\s+(.+?)\s*$", re.M)
LINK_RE = re.compile(
    r"^\s*[-*+]\s+\*\*(?:原文链接|原文网址|相关链接|网址|链接|DOI)\*\*\s*[：:]\s*(https?://\S+)\s*$",
    re.M | re.I,
)
LOCAL_PDF_RE = re.compile(
    r"^\s*[-*+]\s+\*\*本地\s*PDF\*\*\s*[：:]\s*`?([^`\n]+?)`?\s*$",
    re.M | re.I,
)
DOI_RE = re.compile(r"(10\.\d{4,9}/[^\s\"'<>\\]+)", re.I)
ARXIV_RE = re.compile(
    r"(?i)arxiv(?:\.org/(?:abs|pdf)/|\s*:\s*)"
    r"(\d{2}(?:0[1-9]|1[0-2])\.\d{4,5})(?:v\d+)?(?!\d)"
)
BARE_ARXIV_RE = re.compile(
    r"(?i)^(\d{2}(?:0[1-9]|1[0-2])\.\d{4,5})(?:v\d+)?$"
)
TRAILING_DOI_CHARS = ".,;:!?)]}）】>、/ \t\n"
DEFAULT_DATES = ("20261217", "20261218", "20261219", "20261220")


def normalize_url(raw: str) -> str:
    text = raw.strip()
    try:
        parts = urlsplit(text)
        if not parts.scheme or not parts.netloc:
            return text.lower().rstrip("/")
        host = (parts.hostname or "").lower()
        if parts.port:
            host = f"{host}:{parts.port}"
        return urlunsplit((parts.scheme.lower(), host, parts.path, parts.query, parts.fragment)).rstrip("/")
    except ValueError:
        return text.lower().rstrip("/")


def extract_doi(raw: str) -> str | None:
    match = DOI_RE.search(raw.strip())
    if not match:
        return None
    doi = unquote(match.group(1)).strip(TRAILING_DOI_CHARS).lower()
    return doi if "/" in doi else None


def extract_arxiv(raw: str) -> str | None:
    text = raw.strip()
    match = ARXIV_RE.search(text) or BARE_ARXIV_RE.fullmatch(text)
    return match.group(1).lower() if match else None


def compact(text: object, limit: int = 140) -> str:
    value = " ".join(str(text or "").split()).replace("|", "｜")
    return value if len(value) <= limit else value[: limit - 1] + "…"


def safe_basename(name: str) -> bool:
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


def validate_pdf(papers: Path, name: str) -> tuple[Path | None, str | None]:
    if not safe_basename(name):
        return None, "不是安全纯文件名"
    try:
        root = papers.resolve(strict=True)
        candidate = (papers / name).resolve(strict=True)
        candidate.relative_to(root)
        if not candidate.is_file():
            return None, "不是普通文件"
        if candidate.stat().st_size <= 5:
            return None, "空文件或文件过小"
        with candidate.open("rb") as handle:
            if handle.read(5) != b"%PDF-":
                return None, "文件头不是 %PDF-"
    except (OSError, ValueError) as error:
        return None, compact(error, 100)
    return candidate, None


def candidate_path_names(candidate: dict) -> list[str]:
    names: list[str] = []
    files = candidate.get("local_files") or []
    if not isinstance(files, list):
        return names
    for item in files:
        raw = item if isinstance(item, str) else item.get("path") if isinstance(item, dict) else None
        if not raw:
            continue
        name = Path(str(raw)).name
        if safe_basename(name) and name not in names:
            names.append(name)
    return names


def candidate_identifiers(candidate: dict) -> tuple[set[str], str | None, str | None]:
    urls = {
        normalize_url(str(candidate.get(key)))
        for key in ("url", "doi_url")
        if candidate.get(key)
    }
    id_text = str(candidate.get("doi_or_arxiv_id") or "")
    doi = extract_doi(id_text)
    arxiv = extract_arxiv(id_text)
    for url in urls:
        doi = doi or extract_doi(url)
        arxiv = arxiv or extract_arxiv(url)
    return urls, doi, arxiv


def parse_entries(text: str) -> list[dict]:
    main = text.split("## 三、", 1)[0]
    headings = list(ENTRY_RE.finditer(main))
    entries = []
    for position, heading in enumerate(headings):
        end = headings[position + 1].start() if position + 1 < len(headings) else len(main)
        block = main[heading.end():end]
        link = LINK_RE.search(block)
        title = re.sub(r"^【[^】]+】", "", heading.group(2)).strip()
        explicit = LOCAL_PDF_RE.search(block)
        entries.append({
            "index": int(heading.group(1)),
            "title": title,
            "link": link.group(1).rstrip("。，；") if link else "",
            "explicit": explicit.group(1).strip() if explicit else None,
        })
    return entries


def attachment_names(text: str) -> set[str]:
    if "## 七、PDF 附件" not in text:
        return set()
    section = text.split("## 七、PDF 附件", 1)[1].split("## 八、", 1)[0]
    return set(re.findall(r"`([^`\n]+?\.pdf)`", section, re.I))


def resolve_entry(entry: dict, candidates: list[dict], papers: Path) -> dict:
    link = entry["link"]
    url = normalize_url(link) if link else ""
    doi = extract_doi(link)
    arxiv = extract_arxiv(link)
    matched: list[tuple[int, dict, str, str | None]] = []
    for number, candidate in enumerate(candidates, 1):
        urls, candidate_doi, candidate_arxiv = candidate_identifiers(candidate)
        if doi and candidate_doi == doi:
            matched.append((number, candidate, "DOI", candidate_doi))
        elif arxiv and candidate_arxiv == arxiv:
            matched.append((number, candidate, "arXiv ID", candidate_arxiv))
        elif url and url in urls:
            matched.append((number, candidate, "URL", None))

    expected: list[str] = []
    if entry["explicit"] and safe_basename(entry["explicit"]):
        expected.append(entry["explicit"])
    for _, candidate, _, _ in matched:
        for name in candidate_path_names(candidate):
            if name not in expected:
                expected.append(name)

    invalid: list[str] = []
    resolved = None
    filename = None
    resolution_kind = "候选精确映射"
    for name in expected:
        resolved, problem = validate_pdf(papers, name)
        if resolved:
            filename = name
            break
        invalid.append(f"{name}（{problem}）")

    arxiv_ids = [arxiv] if arxiv else []
    arxiv_ids.extend(
        candidate_identifiers(candidate)[2]
        for _, candidate, _, _ in matched
        if candidate_identifiers(candidate)[2]
    )
    if not resolved:
        for identifier in dict.fromkeys(arxiv_ids):
            for name in [f"{identifier}.pdf"] + [f"{identifier}v{version}.pdf" for version in range(1, 6)]:
                if name in expected:
                    continue
                resolved, _ = validate_pdf(papers, name)
                if resolved:
                    filename = name
                    resolution_kind = "旧 arXiv 文件名兜底"
                    break
            if resolved:
                break

    match_text = "；".join(
        f"候选#{number} {kind}" + (f" `{identifier}`" if identifier else "")
        for number, _, kind, identifier in matched
    ) or "未匹配"
    status = next(
        (
            compact(candidate.get("pdf_status") or candidate.get("download_status"))
            for _, candidate, _, _ in matched
            if candidate.get("pdf_status") or candidate.get("download_status")
        ),
        "",
    )
    is_news = "考古新闻" in entry["title"] or (
        not doi and not arxiv and any(
            str(candidate.get("type") or "").lower().startswith("news")
            for _, candidate, _, _ in matched
        )
    )
    if filename:
        reason = f"真实 PDF；{resolution_kind}"
    elif invalid:
        reason = "候选登记文件未通过校验：" + "；".join(invalid)
    elif not matched:
        reason = "当天候选未精确匹配；未作标题或 DOI 尾段猜测"
    elif status:
        reason = status
    elif is_news:
        reason = "新闻/网页条目，无对应论文 PDF"
    elif arxiv_ids:
        reason = "arXiv PDF 未下载，且旧命名兜底未命中"
    else:
        reason = "候选 local_files 为空，未获得本地 PDF"
    return {
        **entry,
        "matched": bool(matched),
        "match": match_text,
        "filename": filename,
        "reason": reason,
        "invalid_candidate_files": invalid,
    }


def render_audit(archive: Path, dates: tuple[str, ...]) -> tuple[str, int, dict]:
    lines = [
        "# 存量日报主条 → 本地 PDF 映射核对表",
        "",
        f"- 范围：{dates[0][:4]}-{dates[0][4:6]}-{dates[0][6:]}—"
        f"{dates[-1][:4]}-{dates[-1][4:6]}-{dates[-1][6:]}，仅第一、二区主条。",
        "- 方法：候选 `url` / `doi_or_arxiv_id` 精确匹配；DOI 统一小写，arXiv 去 `vN`；禁止标题或 DOI 尾段模糊猜测。",
        "- 文件核验：按候选路径的 basename 在当前 `papers/` 重查，拒绝路径穿越和逃逸软链接，要求普通文件、大小 >5 字节且头 5 字节为 `%PDF-`。",
        "- 按钮口径：命中为「阅读原文 · 本地 PDF →」；其余统一回退「阅读原文 · 网页原文 →」。",
        "- 只读边界：不修改日报、候选 JSON、PDF、缓存或配置。",
        "",
    ]
    summaries = []
    all_rows: dict[str, list[dict]] = {}
    issue_count = 0
    for date in dates:
        report_path = archive / "reports" / f"archaeology_daily_report_{date}.md"
        candidates_path = archive / "ingest" / f"{date}_candidates.json"
        text = report_path.read_text(encoding="utf-8")
        payload = json.loads(candidates_path.read_text(encoding="utf-8"))
        candidates = payload["candidates"] if isinstance(payload, dict) else payload
        listed = attachment_names(text)
        rows = []
        for entry in parse_entries(text):
            row = resolve_entry(entry, candidates, archive / "papers")
            row["listed"] = bool(row["filename"] and row["filename"] in listed)
            if row["filename"]:
                row["reason"] += "；第七区已列" if row["listed"] else "；第七区缺列"
            if not row["matched"] or row["invalid_candidate_files"] or (row["filename"] and not row["listed"]):
                issue_count += 1
            rows.append(row)
        all_rows[date] = rows
        summaries.append({
            "date": date,
            "entries": len(rows),
            "matched": sum(row["matched"] for row in rows),
            "local": sum(bool(row["filename"]) for row in rows),
            "web": sum(not row["filename"] for row in rows),
        })

    lines.extend([
        "## 汇总",
        "",
        "| 日报 | 主条 | 候选精确匹配 | 本地 PDF | 网页回退 |",
        "|---|---:|---:|---:|---:|",
    ])
    for summary in summaries:
        date = summary["date"]
        iso = f"{date[:4]}-{date[4:6]}-{date[6:]}"
        lines.append(
            f"| {iso} | {summary['entries']} | {summary['matched']} | "
            f"{summary['local']} | {summary['web']} |"
        )
    lines.extend([
        f"| **合计** | **{sum(s['entries'] for s in summaries)}** | "
        f"**{sum(s['matched'] for s in summaries)}** | "
        f"**{sum(s['local'] for s in summaries)}** | **{sum(s['web'] for s in summaries)}** |",
        "",
    ])

    for date, rows in all_rows.items():
        iso = f"{date[:4]}-{date[4:6]}-{date[6:]}"
        lines.extend([
            f"## {iso}",
            "",
            "| 序号 | 主条 | 匹配依据 | 结果 | 本地 PDF 纯文件名 | 回退原因 / 核验说明 |",
            "|---:|---|---|---|---|---|",
        ])
        for row in rows:
            result = "本地 PDF" if row["filename"] else "网页原文"
            filename = f"`{row['filename']}`" if row["filename"] else "—"
            lines.append(
                f"| {row['index']} | {compact(row['title'], 90)} | {row['match']} | "
                f"{result} | {filename} | {compact(row['reason'])} |"
            )
        lines.append("")
    lines.extend([
        "## 核对结论",
        "",
        f"- 需人工复核的结构/文件异常：**{issue_count}** 项（候选未匹配、候选登记文件失效或本地文件未列入第七区）。",
        "- 未命中本地 PDF 的条目均保留网页 URL；本脚本不触发下载，也不把网页或错误页当作 PDF。",
        "",
    ])
    return "\n".join(lines), issue_count, {"summaries": summaries, "issues": issue_count}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive-root", type=Path, required=True)
    parser.add_argument("--dates", nargs="+", default=list(DEFAULT_DATES))
    parser.add_argument("--output", type=Path, help="Optional Markdown destination; source archive files stay read-only")
    parser.add_argument("--json-summary", action="store_true", help="Print a machine-readable summary to stderr")
    args = parser.parse_args()
    dates = tuple(args.dates)
    if not dates or any(not re.fullmatch(r"\d{8}", date) for date in dates):
        raise SystemExit("--dates must contain YYYYMMDD values")
    archive = args.archive_root.resolve()
    markdown, issues, summary = render_audit(archive, dates)
    if args.output:
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(markdown, encoding="utf-8")
    else:
        sys.stdout.write(markdown)
    if args.json_summary:
        print(json.dumps(summary, ensure_ascii=False), file=sys.stderr)
    raise SystemExit(1 if issues else 0)


if __name__ == "__main__":
    main()
