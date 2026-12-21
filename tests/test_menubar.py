#!/usr/bin/env python3
"""Isolated regression tests for the repaired ArchaeologyDaily menubar app."""
from __future__ import annotations

import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import textwrap
import time

ROOT = Path(__file__).resolve().parents[1]
BINARY = Path(os.environ.get(
    "ARCHAEOLOGY_TEST_BINARY",
    str(ROOT / "menubar" / "build" / "考古日报.app" / "Contents" / "MacOS" / "ArchaeologyDaily"),
))
RUNTIME = ROOT / ".test-runtime" / "menubar"

VALID = """# 考古学术资源日报 · 2099-12-31（周四）

**监控窗口**：2099-12-29 至 2099-12-31，补录规则另附说明
**上期日报**：archaeology_daily_report_20991230.md
**本期收录**：3 条（智能考古 2 条、考古新闻 1 条）｜增量互证 1 条｜排除 1 条｜备查 1 条

## 一、智能考古与重要论文

### 1. 【2099-12-30】论文甲（头条·智能考古）

- **来源**：作者甲，arXiv:2612.12345。
- **原文链接**：https://arxiv.org/abs/2612.12345
- **发表日期**：2099-12-30
- **研究方法**：方法甲，解释甲。
- **核心发现**：发现甲。
- **为什么值得读**：价值甲。

### 2. 【2099-12-29】论文乙（智能考古）

- **来源**：作者乙，arXiv:2612.23456。
- **原文链接**：https://arxiv.org/abs/2612.23456
- **发表日期**：2099-12-29
- **研究方法**：方法乙，解释乙。
- **核心发现**：发现乙。
- **为什么值得读**：价值乙。

## 二、考古新闻与田野发现

### 3. 【2099-12-31】新闻丙（考古新闻）

- **来源**：机构丙。
- **原文链接**：https://example.com/news-c
- **发表日期**：2099-12-31
- **内容要点**：内容丙。
- **核心发现**：发现丙。
- **为什么值得读**：价值丙。

## 三、简讯

1. 本期简讯一条，不应成为主卡。

## 四、增量互证

1. 增量互证一条。

## 五、排除登记

1. 排除一条。

## 六、备查

1. 备查一条。

## 七、PDF 附件

本期无。

## 八、执行自检

- [x] 三条主条已核对。
"""

EMPTY = """# 考古学术资源日报 · 2099-12-31（周四）

**监控窗口**：2099-12-29 至 2099-12-31，补录规则另附说明
**上期日报**：archaeology_daily_report_20991230.md
**本期收录**：0 条（智能考古 0 条、考古新闻 0 条）｜增量互证 0 条｜排除 0 条｜备查 0 条

今日无新增内容。

## 一、智能考古与重要论文

本期无。

## 二、考古新闻与田野发现

本期无。

## 三、简讯

本期无。

## 四、增量互证

本期无。

## 五、排除登记

本期无。

## 六、备查

本期无。

## 七、PDF 附件

本期无。

## 八、执行自检

- [x] 今日无新增内容。
"""


def run(home: Path, *args: str, check: bool = False, cwd: Path | None = None) -> subprocess.CompletedProcess:
    env = dict(os.environ)
    env["HOME"] = str(home)
    env["ARCHAEOLOGY_SUPPORT"] = str(home / "Library/Application Support/考古日报")
    result = subprocess.run([str(BINARY), *args], env=env, text=True, capture_output=True, timeout=20, cwd=cwd)
    if check and result.returncode != 0:
        raise AssertionError(f"command {args} failed {result.returncode}: {result.stderr}\n{result.stdout}")
    return result


def prepare(case: str, text: str, extension: str = ".md") -> tuple[Path, Path]:
    home = RUNTIME / case / "home"
    report_dir = RUNTIME / case / "reports"
    support = home / "Library/Application Support/考古日报"
    support.mkdir(parents=True, exist_ok=True)
    report_dir.mkdir(parents=True, exist_ok=True)
    config = {
        "reportDir": str(report_dir), "panelWidth": 372, "panelHeight": 620,
        "panelX": 32, "panelTopInset": 28, "popoverWidth": 440,
        "popoverHeight": 700, "pointsPerCard": 3, "pointsPerHeadlineCard": 3,
    }
    (support / "config.json").write_text(json.dumps(config))
    path = report_dir / f"archaeology_daily_report_20991231{extension}"
    path.write_text(text)
    return home, path


def dump(home: Path, path: Path) -> dict:
    result = run(home, "--dump", str(path))
    if result.returncode != 0:
        raise AssertionError(f"dump failed {result.returncode}: {result.stderr}")
    return json.loads(result.stdout)


def main() -> None:
    if not BINARY.is_file():
        raise SystemExit(f"Missing isolated binary: {BINARY}")
    if RUNTIME.exists():
        shutil.rmtree(RUNTIME)
    RUNTIME.mkdir(parents=True)
    results = []

    home, path = prepare("valid", VALID)
    report = dump(home, path)
    assert report["parseConfidence"] == "good", report["validationIssues"]
    assert report["validationIssues"] == []
    assert len(report["entries"]) == 3
    assert report["entries"][0]["points"][0]["label"] == "研究方法"
    assert report["entries"][0]["points"][1]["label"] == "核心发现"
    assert report["entries"][0]["points"][2]["label"] == "为什么值得读"
    results.append("valid-eight-sections")

    home, path = prepare("valid-pending", VALID, ".pending")
    report = dump(home, path)
    assert report["fileDate"] == "20991231", report["fileDate"]
    assert report["parseConfidence"] == "good"
    results.append("pending-date")

    home, path = prepare("empty", EMPTY)
    report = dump(home, path)
    assert report["parseConfidence"] == "empty", report["validationIssues"]
    assert report["validationIssues"] == []
    results.append("valid-empty")

    rendered = run(home, "--render-popover")
    assert "本期无新增收录" in rendered.stdout, rendered.stdout[-1000:]
    assert "还没有找到任何一期日报" not in rendered.stdout
    assert time.time() - path.stat().st_mtime < 60
    results.append("fresh-empty-renders-immediately")

    home, path = prepare("render", VALID)
    rendered = run(home, "--render-popover").stdout
    for label in ("研究方法", "核心发现", "内容要点", "为什么值得读"):
        assert f"<b>{label}</b>：" in rendered, label
    for value in ("价值甲", "价值乙", "价值丙"):
        assert value in rendered, value
    assert rendered.count("<article class=\"card") == 3
    # 顶部只留日期范围，底部统计行不再生成，只留「打开完整日报」
    assert '<div class="headmeta">2099-12-29 至 2099-12-31</div>' in rendered, "header should only show the date range"
    assert "收录" not in rendered.split("<article")[0], "header must not show the entry count"
    assert "补录规则" not in rendered, "header must not carry the backfill note"
    assert "1 条增量互证" not in rendered and "1 条排除" not in rendered and "1 条备查" not in rendered, "stats fold must be gone"
    assert rendered.count('<div class="fold">') == 1, "only the open-full-report fold remains"
    results.append("render-three-points-date-range-header-no-stats-fold")

    # 顶栏固定深色：渲染出的 HTML 必须声明 color-scheme: dark，浅色媒体查询不生效
    assert '<meta name="color-scheme" content="dark">' in rendered, "missing dark color-scheme meta"
    assert "color-scheme: dark" in rendered, "missing :root color-scheme dark rule"
    results.append("render-forces-dark-color-scheme")

    # 每张卡都有粉紫渐变描边和厚玻璃边（不只头条）
    assert ".card::before" in rendered and ".card::after" in rendered, "every card needs gradient rim + glass edge"
    results.append("all-cards-have-gradient-rim")

    # 生成中三态：有今日正式日报→正常；无日报但有新鲜生成中标记→「今日生成中」；无有效标记→「今日尚未生成」
    # 构造一份“昨天”的日报 + 一个生成中状态文件，看顶栏横幅是否变成生成中
    import time as _time
    home, path = prepare("generating", VALID)
    archive = path.parent.parent  # reports/ 的上一级即资料库根
    runs = archive / "index" / "dsh-runs"
    runs.mkdir(parents=True, exist_ok=True)
    today = _time.strftime("%Y%m%d")
    (runs / f"{today}-status.json").write_text(json.dumps({
        "status": "generating", "stage": "editor_running", "published": False,
        "startedAt": _time.strftime("%Y-%m-%dT%H:%M:%S"),
    }))
    # 把日报文件名改成“昨天”，制造“今天还没有正式日报”的局面
    import datetime as _dt
    yesterday = (_dt.date.today() - _dt.timedelta(days=1)).strftime("%Y%m%d")
    stale = path.with_name(f"archaeology_daily_report_{yesterday}.md")
    path.rename(stale)
    rendered = run(home, "--render-popover").stdout
    assert "今日生成中" in rendered, "fresh generating marker should show 生成中"
    assert "今日尚未生成" not in rendered, "must not say 尚未生成 while generating"
    results.append("generating-marker-shows-generating")

    # 标记过期（>6h）后回到「尚未生成」
    old = _time.time() - 7 * 3600
    os.utime(runs / f"{today}-status.json", (old, old))
    rendered = run(home, "--render-popover").stdout
    assert "今日尚未生成" in rendered, "stale marker should fall back to 尚未生成"
    results.append("stale-marker-falls-back")

    # 已发布标记不再显示生成中
    (runs / f"{today}-status.json").write_text(json.dumps({"status": "done", "published": True}))
    now = _time.time()
    os.utime(runs / f"{today}-status.json", (now, now))
    rendered = run(home, "--render-popover").stdout
    assert "今日尚未生成" in rendered and "今日生成中" not in rendered, "published marker must not show 生成中"
    results.append("published-marker-not-generating")

    invalid = {
        "bad-date": VALID.replace("2099-12-30", "2099-02-30"),
        "missing-link": VALID.replace("https://arxiv.org/abs/2612.23456", "原文链接缺失"),
        "http-link": VALID.replace("https://example.com/news-c", "http://example.com/news-c"),
        "empty-point": VALID.replace("发现乙。", ""),
        "count-mismatch": VALID.replace("**本期收录**：3 条", "**本期收录**：4 条"),
        "sequence-break": VALID.replace("### 2.", "### 4."),
        "brief-heading": VALID.replace("1. 本期简讯一条，不应成为主卡。", "### 4. 【2099-12-31】误放主卡（智能考古）"),
        "fold-mismatch": VALID.replace("增量互证 1 条", "增量互证 2 条"),
        "missing-section": VALID.replace("## 八、执行自检", "## 八、执行说明"),
        "three-headlines": VALID.replace("（智能考古）", "（头条·智能考古）").replace("（考古新闻）", "（头条·考古新闻）"),
    }
    for name, text in invalid.items():
        home, path = prepare(name, text)
        report = dump(home, path)
        assert report["parseConfidence"] == "partial", (name, report["parseConfidence"], report["validationIssues"])
        assert report["validationIssues"], name
        results.append(f"reject-{name}")

    # 作者名：并列作者只留第一位加「等」，单作者完整，不拦腰截断
    multi = VALID.replace("作者甲，arXiv:2612.12345。", "Katarzyna Kerneder-Gubała、Dorota Bienias，*Antiquity*。")
    home, path = prepare("source-multi", multi)
    rendered = run(home, "--render-popover").stdout
    assert "Katarzyna Kerneder-Gubała 等" in rendered, "first author plus 等"
    assert "Dorota Bienias" not in rendered.split("<div class=\"meta\"")[1].split("</div>")[0], "later authors dropped from the meta line"
    results.append("source-first-author-with-etc")

    single = VALID.replace("作者甲，arXiv:2612.12345。", "Marc Frincu，arXiv:2612.12345。")
    home, path = prepare("source-single", single)
    rendered = run(home, "--render-popover").stdout
    assert "Marc Frincu" in rendered and "Marc Frincu 等" not in rendered, "single author stays whole, no 等"
    results.append("source-single-author-intact")

    # 新论文精读：标了标签就必须带齐四项精读要点和方法，否则拒绝发布
    deep = VALID.replace("（智能考古）", "（新论文精读）")
    home, path = prepare("deep-missing", deep)
    report = dump(home, path)
    assert report["parseConfidence"] == "partial", "精读缺项必须判 partial"
    assert any("新论文精读" in issue for issue in report["validationIssues"]), report["validationIssues"]
    results.append("reject-deep-read-missing-fields")

    deep_lines = deep.split("\n")
    # 五项要插到第 2 条（新论文精读）的三项要点之后、「## 二、」区标题之前
    section_two = next(i for i, l in enumerate(deep_lines) if l.startswith("## 二、"))
    anchor = section_two - 1
    while deep_lines[anchor].strip() == "":
        anchor -= 1
    assert deep_lines[anchor].startswith("- **为什么值得读**"), deep_lines[anchor]
    five = [
        "- **研究问题**：要回答的问题乙。",
        "- **数据或材料**：数据乙。",
        "- **方法**：方法乙。",
        "- **关键结果**：结果乙。",
        "- **局限**：局限乙。",
    ]
    deep_full = "\n".join(deep_lines[:anchor + 1] + five + deep_lines[anchor + 1:])
    home, path = prepare("deep-full", deep_full)
    report = dump(home, path)
    assert report["parseConfidence"] == "good", report["validationIssues"]
    tagged = [e for e in report["entries"] if e["index"] == 2][0]
    assert tagged["tag"] == "新论文精读"
    labels = [p["label"] for p in tagged["points"]]
    for needed in ("研究问题", "数据或材料", "关键结果", "局限"):
        assert needed in labels, labels
    results.append("accept-deep-read-complete")

    results.extend(test_local_pdf_contract())
    print(json.dumps({"status": "PASS", "tests": results, "count": len(results)}, ensure_ascii=False, indent=2))


def make_entry(index: int, title: str, link: str, date: str = "2099-12-30", tag: str = "智能考古", extra: str = "") -> str:
    return f"""### {index}. 【{date}】{title}（{tag}）

- **来源**：作者{index}，测试来源。
- **原文链接**：{link}
- **发表日期**：{date}
- **研究方法**：方法{index}。
- **核心发现**：发现{index}。
- **为什么值得读**：价值{index}。{extra}
"""


def build_local_pdf_report() -> str:
    entries = [
        make_entry(1, "期刊本地PDF甲", "https://doi.org/10.1038/S40494-026-03269-X/", tag="头条·智能考古"),
        make_entry(2, "arXiv候选乙", "https://arxiv.org/abs/2612.12345v2"),
        make_entry(3, "arXiv旧命名兜底丙", "https://arxiv.org/abs/2612.99999v3"),
        make_entry(4, "期刊403丁", "https://doi.org/10.1145/3859241"),
        make_entry(5, "arXiv未下载戊", "https://arxiv.org/abs/2612.55555"),
        make_entry(6, "新闻己", "https://example.com/news-c", date="2099-12-31", tag="考古新闻"),
        make_entry(7, "显式声明庚", "https://doi.org/10.1000/explicit", extra="\n- **本地PDF**：`显式 声明 论文.pdf`"),
        make_entry(8, "假PDF辛", "https://doi.org/10.1000/fake"),
        make_entry(9, "软链接逃逸壬", "https://doi.org/10.1000/symlink"),
        make_entry(10, "空文件癸", "https://doi.org/10.1000/empty"),
        make_entry(11, "真实下划线命名", "https://doi.org/10.1038/s40494-026-03269-x",
                   extra="\n- **本地PDF**：`npjHeritSci_2026_OracleBone_SourceExposure_03269.pdf`"),
    ]
    body = "\n".join(entries)
    attachments = "\n".join(
        f"{i}. `{name}`，100字节，1页。"
        for i, name in enumerate([
            "中文 期刊 03269.pdf", "arXiv_2026_Test_2612.12345.pdf",
            "显式 声明 论文.pdf", "npjHeritSci_2026_OracleBone_SourceExposure_03269.pdf",
        ], 1)
    )
    return f"""# 考古学术资源日报 · 2099-12-31（周四）

**监控窗口**：2099-12-29 至 2099-12-31
**上期日报**：archaeology_daily_report_20991230.md
**本期收录**：11 条（智能考古 10 条、考古新闻 1 条）｜增量互证 1 条｜排除 1 条｜备查 1 条

## 一、智能考古与重要论文

{body}
## 二、考古新闻与田野发现

（新闻己见上，按序号混排测试）

## 三、简讯

1. 简讯一条。

## 四、增量互证

1. 增量一条。

## 五、排除登记

1. 排除一条。

## 六、备查

1. 备查一条。

## 七、PDF 附件

PDF 共 **4 份**：
{attachments}

## 八、执行自检

- [x] 十一条主条已核对。
"""


def build_candidates() -> dict:
    return {
        "run_date": "2099-12-31",
        "candidates": [
            {
                "url": "https://www.nature.com/articles/s40494-026-03269-x",
                "doi_or_arxiv_id": "10.1038/s40494-026-03269-x",
                "local_files": [{"path": "/elsewhere/中文 期刊 03269.pdf"}],
            },
            {
                "url": "https://arxiv.org/abs/2612.12345",
                "doi_or_arxiv_id": "2612.12345",
                "local_files": ["/elsewhere/arXiv_2026_Test_2612.12345.pdf"],
            },
            {
                "url": "https://doi.org/10.1145/3859241",
                "doi_or_arxiv_id": "10.1145/3859241",
                "pdf_status": "ACM直链403；OpenAlex内容仓储PDF入口401，未取得，不保存假文件。",
                "local_files": [],
            },
            {
                "url": "https://arxiv.org/abs/2612.55555",
                "doi_or_arxiv_id": "2612.55555",
                "download_status": "arXiv PDF 下载超时，未保存文件。",
                "local_files": [],
            },
            {
                "url": "https://example.com/news-c",
                "doi_or_arxiv_id": "",
                "type": "news",
                "pdf_status": "不适用：新闻网页，无对应开放论文PDF。",
                "local_files": [],
            },
            {
                "url": "https://doi.org/10.1000/explicit",
                "doi_or_arxiv_id": "10.1000/explicit",
                "local_files": [{"path": "/elsewhere/显式 声明 论文.pdf"}],
            },
            {
                "url": "https://doi.org/10.1000/fake",
                "doi_or_arxiv_id": "10.1000/fake",
                "pdf_status": "开放获取PDF。",
                "local_files": [{"path": "/elsewhere/fake.pdf"}],
            },
            {
                "url": "https://doi.org/10.1000/symlink",
                "doi_or_arxiv_id": "10.1000/symlink",
                "local_files": [{"path": "/elsewhere/escape.pdf"}],
            },
            {
                "url": "https://doi.org/10.1000/empty",
                "doi_or_arxiv_id": "10.1000/empty",
                "local_files": [{"path": "/elsewhere/empty.pdf"}],
            },
        ],
    }


def prepare_archive(case: str, text: str) -> tuple[Path, Path, Path]:
    home = RUNTIME / case / "home"
    archive = RUNTIME / case / "archive"
    report_dir = archive / "reports"
    papers = archive / "papers"
    ingest = archive / "ingest"
    support = home / "Library/Application Support/考古日报"
    for d in (report_dir, papers, ingest, support):
        d.mkdir(parents=True, exist_ok=True)
    config = {
        "reportDir": str(report_dir), "panelWidth": 372, "panelHeight": 620,
        "panelX": 32, "panelTopInset": 28, "popoverWidth": 440,
        "popoverHeight": 700, "pointsPerCard": 3, "pointsPerHeadlineCard": 3,
    }
    (support / "config.json").write_text(json.dumps(config))
    path = report_dir / "archaeology_daily_report_20991231.md"
    path.write_text(text)
    (ingest / "20991231_candidates.json").write_text(json.dumps(build_candidates(), ensure_ascii=False))
    (archive / "outside.pdf").write_bytes(b"%PDF-1.4\noutside archive papers\n%%EOF\n")
    for name in ("中文 期刊 03269.pdf", "arXiv_2026_Test_2612.12345.pdf", "2612.99999v1.pdf",
                 "显式 声明 论文.pdf", "npjHeritSci_2026_OracleBone_SourceExposure_03269.pdf"):
        (papers / name).write_bytes(b"%PDF-1.4\n1 0 obj\n<<>>\nendobj\ntrailer\n<<>>\n%%EOF\n")
    (papers / "fake.pdf").write_text("<html>403 Forbidden</html>")
    (papers / "empty.pdf").write_bytes(b"")
    link = papers / "escape.pdf"
    if link.exists() or link.is_symlink():
        link.unlink()
    link.symlink_to(archive / "outside.pdf")
    return home, path, papers


def test_legacy_cache_decoding() -> str:
    """Decode a pre-local-PDF cache with the real Codable models."""
    home, path, _ = prepare_archive("legacy-cache-decode", build_local_pdf_report())
    legacy = dump(home, path)
    for entry in legacy["entries"]:
        entry.pop("localPdf", None)
        entry.pop("localPdfMissingNote", None)
    support = home / "Library/Application Support/考古日报"
    cache = support / "cache/latest.json"
    cache.parent.mkdir(parents=True, exist_ok=True)
    cache.write_text(json.dumps(legacy, ensure_ascii=False), encoding="utf-8")

    case_dir = RUNTIME / "legacy-cache-decode"
    probe = case_dir / "main.swift"
    probe.write_text(textwrap.dedent("""
        import Foundation

        do {
            let cacheURL = URL(fileURLWithPath: CommandLine.arguments[1])
            let configURL = URL(fileURLWithPath: CommandLine.arguments[2])
            let report = try JSONDecoder().decode(Report.self, from: Data(contentsOf: cacheURL))
            let config = try JSONDecoder().decode(Config.self, from: Data(contentsOf: configURL))
            let newKeysNil = report.entries.allSatisfy {
                $0.localPdf == nil && $0.localPdfMissingNote == nil
            }
            print("entries=\\(report.entries.count)")
            print("newKeysNil=\\(newKeysNil)")
            print("reportDir=\\(config.reportDir)")
        } catch {
            fatalError("legacy cache decode failed: \\(error)")
        }
    """).lstrip(), encoding="utf-8")
    models = ROOT / "menubar/src/Models.swift"
    if not models.is_file():
        models = ROOT / "menubar-src/Models.swift"
    assert models.is_file(), models
    compiler = shutil.which("swiftc")
    assert compiler, "swiftc is required to verify Codable compatibility"
    executable = case_dir / "decode-legacy-cache"
    compiled = subprocess.run(
        [compiler, "-swift-version", "5", str(models), str(probe), "-o", str(executable)],
        text=True, capture_output=True, timeout=90,
    )
    assert compiled.returncode == 0, compiled.stderr
    decoded = subprocess.run(
        [str(executable), str(cache), str(support / "config.json")],
        text=True, capture_output=True, timeout=20,
    )
    assert decoded.returncode == 0, decoded.stderr
    values = dict(line.split("=", 1) for line in decoded.stdout.splitlines() if "=" in line)
    assert values.get("entries") == str(len(legacy["entries"])), values
    assert values.get("newKeysNil") == "true", values
    assert values.get("reportDir") == str(path.parent), values
    return "decode-legacy-cache-without-local-pdf-keys-preserves-config"


def test_card_webview_commands() -> str:
    case_dir = RUNTIME / "card-webview-command"
    case_dir.mkdir(parents=True, exist_ok=True)
    probe = case_dir / "main.swift"
    probe.write_text(textwrap.dedent("""
        import Foundation

        let cases: [(String, String?)] = [
            ("app://open-pdf/3", "open-pdf/3"),
            ("app://open-pdf/12?from=popover", "open-pdf/12"),
            ("app://open-report", "open-report"),
            ("app://menu", "menu"),
            ("app:collapse", "collapse"),
            ("app:///expand", "expand"),
            ("https://doi.org/10.1038/s40494-026-03269-x", nil),
        ]
        for (raw, expected) in cases {
            let actual = URL(string: raw).flatMap { CardWebView.command(from: $0) }
            if actual != expected {
                fatalError("command(\\(raw)) = \\(String(describing: actual)), expected \\(String(describing: expected))")
            }
        }
        print("ok")
    """).lstrip(), encoding="utf-8")
    src = ROOT / "menubar/src"
    if not (src / "CardWebView.swift").is_file():
        src = ROOT / "menubar-src"
    compiler = shutil.which("swiftc")
    assert compiler, "swiftc is required to verify CardWebView.command"
    executable = case_dir / "check-commands"
    compiled = subprocess.run(
        [compiler, "-swift-version", "5", "-framework", "WebKit",
         str(src / "Models.swift"), str(src / "Log.swift"), str(src / "CardWebView.swift"),
         str(probe), "-o", str(executable)],
        text=True, capture_output=True, timeout=90,
    )
    assert compiled.returncode == 0, compiled.stderr
    env = dict(os.environ, ARCHAEOLOGY_SUPPORT=str(case_dir / "support"))
    checked = subprocess.run([str(executable)], env=env, text=True, capture_output=True, timeout=20)
    assert checked.returncode == 0 and checked.stdout.strip() == "ok", checked.stderr
    return "card-webview-app-command-parsing"


def test_local_pdf_contract() -> list[str]:
    results: list[str] = []
    home, path, papers = prepare_archive("local-pdf", build_local_pdf_report())

    report = dump(home, path)
    assert report["parseConfidence"] == "good", report["validationIssues"]
    assert report["validationIssues"] == []
    explicit = report["entries"][6]
    assert explicit.get("localPdf") == "显式 声明 论文.pdf", explicit
    assert all(p["label"] not in ("本地PDF", "本地 PDF") for p in explicit["points"])
    assert [p["label"] for p in explicit["points"][:3]] == ["研究方法", "核心发现", "为什么值得读"]
    results.append("parse-explicit-local-pdf-tail-field")

    plain = build_local_pdf_report().replace("- **本地PDF**：`显式 声明 论文.pdf`", "- **本地PDF**：无反引号.pdf")
    _, plain_path, _ = prepare_archive("local-pdf-plain", plain)
    plain_entry = dump(home, plain_path)["entries"][6]
    assert plain_entry.get("localPdf") == "无反引号.pdf", plain_entry
    results.append("parse-explicit-local-pdf-without-backticks")
    results.append(test_legacy_cache_decoding())

    for bad in ("../escape.pdf", "/tmp/abs.pdf", "sub/dir.pdf", "bad.txt", ""):
        bad_text = build_local_pdf_report().replace("- **本地PDF**：`显式 声明 论文.pdf`", f"- **本地PDF**：`{bad}`")
        _, bad_path, _ = prepare_archive("local-pdf-bad-" + str(abs(hash(bad))), bad_text)
        bad_entry = dump(home, bad_path)["entries"][6]
        assert bad_entry.get("localPdf") is None, (bad, bad_entry)
        assert all(p["label"] != "本地PDF" for p in bad_entry["points"])
    results.append("reject-unsafe-explicit-local-pdf-basenames")

    results.append(test_card_webview_commands())

    rendered = run(home, "--render-popover", str(path), check=True).stdout
    articles = rendered.split('<article class="card')[1:]
    assert len(articles) == 11, len(articles)

    def card(n: int) -> str:
        return articles[n - 1].split("</article>")[0]

    local_cases = (
        (1, "中文 期刊 03269.pdf"),
        (2, "arXiv_2026_Test_2612.12345.pdf"),
        (3, "2612.99999v1.pdf"),
        (7, "显式 声明 论文.pdf"),
        (11, "npjHeritSci_2026_OracleBone_SourceExposure_03269.pdf"),
    )
    for n, filename in local_cases:
        c = card(n)
        assert f'href="app://open-pdf/{n}"' in c, (n, c[-400:])
        assert "阅读原文 · 本地 PDF →" in c, (n, c[-400:])
        assert 'data-pdf-state="local"' in c, (n, c[-400:])
        assert filename in c and "/elsewhere/" not in c and str(papers) not in c, (n, c[-400:])
    assert "中文 期刊 03269.pdf" not in card(11), card(11)[-400:]
    results.append("render-candidate-doi-arxiv-and-legacy-fallback")
    results.append("explicit-local-pdf-with-underscores-overrides-candidate")

    rel_rendered = run(home, "--render-popover", os.path.relpath(path, ROOT), cwd=ROOT, check=True).stdout
    rel_articles = rel_rendered.split('<article class="card')[1:]
    assert 'href="app://open-pdf/1"' in rel_articles[0], rel_articles[0][-400:]
    assert 'href="app://open-pdf/11"' in rel_articles[10], rel_articles[10][-400:]
    results.append("render-popover-relative-report-path-resolves-archive-root")

    c1 = card(1)
    title_link = c1.split("<h2>")[1].split("</h2>")[0]
    assert 'href="https://doi.org/10.1038/S40494-026-03269-X/"' in title_link, title_link
    results.append("card-title-still-opens-web-original")

    c4 = card(4)
    assert 'href="https://doi.org/10.1145/3859241"' in c4
    assert "阅读原文 · 网页原文 →" in c4 and 'data-pdf-state="web-fallback"' in c4
    assert "ACM直链403" in c4, c4[-400:]
    results.append("render-journal-403-web-fallback-with-reason")

    c5 = card(5)
    assert 'href="https://arxiv.org/abs/2612.55555"' in c5
    assert "阅读原文 · 网页原文 →" in c5 and 'data-pdf-state="web-fallback"' in c5
    assert 'data-pdf-kind="arxiv"' in c5 and "arXiv" in c5, c5[-400:]
    results.append("render-arxiv-missing-web-fallback")

    c6 = card(6)
    assert 'href="https://example.com/news-c"' in c6
    assert 'data-pdf-state="web-only"' in c6
    assert ">阅读原文 · 网页原文 →</a>" in c6 and "本地 PDF" not in c6, c6[-400:]
    results.append("render-news-shows-web-original-suffix")

    for n in (8, 9, 10):
        c = card(n)
        assert 'data-pdf-state="web-fallback"' in c and "阅读原文 · 网页原文 →" in c, (n, c[-400:])
        assert f'href="app://open-pdf/{n}"' not in c
    results.append("reject-fake-pdf-symlink-escape-and-empty-file")

    no_link_text = build_local_pdf_report().replace("https://example.com/news-c", "链接暂缺")
    _, no_link_path, _ = prepare_archive("local-pdf-nolink", no_link_text)
    no_link_html = run(home, "--render-popover", str(no_link_path), check=True).stdout
    news_card = no_link_html.split('<article class="card')[6].split("</article>")[0]
    assert 'data-pdf-state="none"' in news_card and "暂无本地 PDF 或网页链接" in news_card, news_card[-400:]
    results.append("render-disabled-when-neither-pdf-nor-web")

    for n, suffix in local_cases:
        payload = json.loads(run(home, "--pdf-action", str(n), str(path), check=True).stdout)
        assert payload["action"] == "local" and payload["path"].endswith("papers/" + suffix), payload
    results.append("click-action-resolves-local-pdf-url")

    target = papers / "中文 期刊 03269.pdf"
    moved = papers / "中文 期刊 03269.pdf.bak"
    target.rename(moved)
    try:
        raced = json.loads(run(home, "--pdf-action", "1", str(path), check=True).stdout)
        assert raced["action"] == "web" and raced["url"] == "https://doi.org/10.1038/S40494-026-03269-X/", raced
        assert raced.get("reason"), raced
    finally:
        moved.rename(target)
    results.append("click-race-missing-file-falls-back-to-web")

    for n, url in ((4, "https://doi.org/10.1145/3859241"), (5, "https://arxiv.org/abs/2612.55555"), (6, "https://example.com/news-c")):
        payload = json.loads(run(home, "--pdf-action", str(n), str(path), check=True).stdout)
        assert payload["action"] == "web" and payload["url"] == url, payload
    missing = json.loads(run(home, "--pdf-action", "99", str(path), check=True).stdout)
    assert missing["action"] == "none", missing
    results.append("click-action-web-fallback-news-and-out-of-range")

    return results


if __name__ == "__main__":
    try:
        main()
    except Exception as error:
        print(f"TEST FAILURE: {error}", file=sys.stderr)
        raise
