# 架构与失败处理

## 三层职责

### 1. DSH 编排层

`dsh/DAILY_TASK.md` 只负责顺序和角色：日期 → 独立采集 → 独立编辑 → 校验 → 发布 → 验证。协调者不代替采集或代写正文。

- 采集使用 `deepseek-official/deepseek-flash + low`，处理检索、来源和附件。
- 编辑使用 `kimi-coding/k3.1-pro + max`，负责筛选、去重、排序和写作。
- 如果部署环境不允许显式选择子代理模型，就不能声称采用了上述分工。

### 2. 确定性工具层

`src/archaeology_daily/` 用 Python 标准库执行可重复检查：

- `daily_check.py`：候选字段、当天原始记录、正式稿；
- `report_pipeline.py`：八段结构、条目、链接形式、附件和原子发布；
- `rebuild_arxiv_index.py`：从历史证据重建已见编号并保留 provenance；
- `consolidate_archive.py`：按 hash 复制、去重、保留版本与附件别名；
- `quarantine_invalid_papers.py`：隔离 HTML 假 PDF。

### 3. macOS 展示层

`menubar/src/` 提供 Swift 顶栏。构建脚本默认写入仓库的 `menubar/build/`，避免覆盖已安装应用。`--dump` 给发布工具使用，`--render*` 用来验证真实卡片输出。

#### 本地 PDF 契约与解析

- 主条末尾可写 `- **本地PDF**：\`文件名.pdf\``（只允许 `papers/` 下的纯文件名）。`ReportParser` 只解析 Markdown 字段，不读外部 JSON，因此 `--dump` 输出保持确定性。
- `ReportStore` 在 `reload` / `preview` 后调用 `LocalPaperResolver.enrich`：优先校验显式 `localPdf`；为空时读取 `ingest/<fileDate>_candidates.json`（按文件 mtime 缓存），用规范化 DOI、arXiv ID（剥掉 `vN`）或规范化 URL 精确匹配候选，只取 `local_files[].path` 的 basename 到 `papers/` 下核验；arXiv 未命中候选时再按 `<id>.pdf`、`<id>v1.pdf`…`<id>v5.pdf` 兜底，不做标题或 DOI 尾号模糊猜测。
- 安全校验：`standardizedFileURL.resolvingSymlinksInPath()` 必须落在 `papers/` 真实目录内，非目录、大小 > 5 字节且前 5 字节为 `%PDF-`。渲染与点击时各执行一次。
- 打开与回退：本地 PDF 渲染 `app://open-pdf/<index>`，点击经二次校验后由 `NSWorkspace.shared.open(fileURL)` 打开；缺失时回退打开网页原文并区分期刊 403/订阅、arXiv 未下载与新闻网页。卡片标题始终打开网页原文。
- 按钮文案：有本地 PDF 为「阅读原文 · 本地 PDF →」；无本地 PDF（含论文回退与新闻条目）统一为「阅读原文 · 网页原文 →」。

## 数据与配置分开

- 仓库：源代码和虚构测试。
- 资料库：日报、PDF、索引和发布日志。
- `local/`：本机路径展开后的提示词，Git 忽略。
- `ARCHAEOLOGY_HOME`：指定资料库。
- `ARCHAEOLOGY_PARSER`：指定解析器。
- `ARCHAEOLOGY_SUPPORT`：指定 Swift 配置/缓存目录，测试时用它隔离正式 HOME。

## 失败时不做什么

1. 采集失败，不调用编辑伪造完整结果。
2. 编辑或校验失败，保留 pending 和旧正式稿，不手工改名。
3. 同日替换必须先显式 `--replace` 并保留旧稿。
4. 只有正式发布成功才合并 seen，排除项和参考提及不能混入。
5. 定时投递只是收到指令；检查状态文件和最终产物才能判断是否完成。

## 测试边界

单元测试不调用真实模型或网络，也不触发每日任务。完整线上验收需另行检查采集证据、子代理路由、程序校验、发布日志、顶栏刷新和去重变化。
