# 历史日报和论文迁移

**先备份，再清点，再复制验证，最后才考虑兼容入口。仓库默认不移动、不删除任何历史文件。**

## 1. 生成清单

只对明确选择的目录执行，不要扫描整个 home 或桌面：

```bash
python3 scripts/inventory.py \
  --root /path/to/old/workspace \
  --old-monitor /path/to/old/arxiv-archaeology-monitor \
  --output /path/to/backup/source-files-manifest.json
```

清单记录每个文件的原始路径、大小、mtime 和 SHA-256。它不是凭据，不能包含 API key 或私人会话数据库。

## 2. 先 dry-run

```bash
PYTHONPATH=src python3 src/archaeology_daily/consolidate_archive.py \
  --manifest /path/to/backup/source-files-manifest.json \
  --archive-root "$HOME/Documents/ArchaeologyDaily" \
  --preferred-root /path/to/old/workspace
```

`--preferred-root` 指定同名不同内容时的首选来源；未指定时按修改时间选择。其他版本放到 `reports/variants/`，不会覆盖。

## 3. 确认后复制

加上 `--execute` 才会复制，并生成 `index/reports-manifest.json` 和 `index/papers-manifest.json`：

```bash
PYTHONPATH=src python3 src/archaeology_daily/consolidate_archive.py \
  --manifest /path/to/backup/source-files-manifest.json \
  --archive-root "$HOME/Documents/ArchaeologyDaily" \
  --preferred-root /path/to/old/workspace \
  --execute
```

- 相同内容只存一份，其他来源路径写入清单；
- 同名不同内容保留版本；
- 同一 PDF 的不同文件名通过别名保留；
- 扩展名是 `.pdf` 但不是 PDF 的内容放到 `papers/quarantine/`，不删原文件；
- 脚本重复执行是幂等的，目标 hash 不同会停止而不是覆盖。

## 4. 隔离旧假 PDF

```bash
PYTHONPATH=src python3 src/archaeology_daily/quarantine_invalid_papers.py \
  --archive-root "$HOME/Documents/ArchaeologyDaily"
```

它会保留原字节，但把假 PDF 改为 `.html` 隔离，并更新验证清单。

## 5. 重建 arXiv 已见索引

```bash
PYTHONPATH=src python3 src/archaeology_daily/rebuild_arxiv_index.py \
  --archive-root "$HOME/Documents/ArchaeologyDaily" \
  --manifest /path/to/backup/source-files-manifest.json \
  --old-monitor /path/to/old/arxiv-archaeology-monitor \
  --legacy-seen /path/to/backup/seen_ids.before.txt \
  --execute
```

只有条目主体、简讯和明确成功下载的附件才计为已见；排除、互证、备查和自检中的提及不混入。

如果你有一份人工逐项复核过的预期集合，可以通过 `--golden-file` 指定 JSON：

```json
{
  "general_ids": ["2612.04993"],
  "old_monitor_ids": ["2608.30616"],
  "accepted_old_monitor_reports": ["report_2026-09-06.md"],
  "required_regressions": ["2612.04993"]
}
```

这是一份**你的历史验收配置**，不是所有使用者的固定答案。缺少 golden 文件时按通用证据规则提取；提供时集合不完全一致就失败，不会静默发布错误索引。

## 6. 要不要改旧路径或留软链？

先列出真实引用：任务配置、JSON 中的绝对路径、日报附件名、旧脚本。不要只改一个目录名就以为迁移完成。软链必须指向已经 hash 验证的目标，且不能在仍写入旧路径的任务运行时强行替换。

本仓库不包含针对某台电脑的自动软链迁移脚本。此类操作需要按实际路径制定回退方案后执行。
