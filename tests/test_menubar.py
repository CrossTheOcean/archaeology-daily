#!/usr/bin/env python3
"""Isolated regression tests for the repaired ArchaeologyDaily menubar app."""
from __future__ import annotations

import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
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


def run(home: Path, *args: str) -> subprocess.CompletedProcess:
    env = dict(os.environ)
    env["HOME"] = str(home)
    env["ARCHAEOLOGY_SUPPORT"] = str(home / "Library/Application Support/考古日报")
    return subprocess.run([str(BINARY), *args], env=env, text=True, capture_output=True, timeout=20)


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

    print(json.dumps({"status": "PASS", "tests": results, "count": len(results)}, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    try:
        main()
    except Exception as error:
        print(f"TEST FAILURE: {error}", file=sys.stderr)
        raise
