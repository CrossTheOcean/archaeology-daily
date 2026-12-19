# DSH 考古日报每日任务包

本任务由 DeepSeek Harness（DSH）原生定时任务启动。**不使用 WorkBuddy，不修改 WorkBuddy 的任务或数据库。**

资料库：`{{ARCHIVE_ROOT}}`

执行当天日期必须由 `date +%Y%m%d` 和 `date +%Y-%m-%d` 取得，不得沿用文件或示例中的日期。旧日报与旧附件供查重，不得用旧资料冒充新增。

## 一、协调者职责

当前 DSH 主会话只做协调、运行确定性程序和记录结果，**不要亲自搜索采集或代写日报正文**。

1. 先用 bash 读取系统日期并创建当天需要的目录：
   - 成品目录：`reports/`
   - 候选：`ingest/YYYYMMDD_candidates.json`
   -  arXiv 原始检索：`index/arxiv_monitor/`
   - 开放 PDF：`papers/`
   - 统一去重表：`index/seen_ids.txt`
   - 运行状态：`index/dsh-runs/YYYYMMDD-status.json`

   **任务一开始就先写状态文件**，让顶栏能显示「今日生成中」：
   - 立即写入 `index/dsh-runs/YYYYMMDD-status.json`，至少含 `"status": "generating"`、`"startedAt"`（ISO 时间）、`"stage": "collector_running"`、`"published": false`。
   - 进入编辑阶段时把 `stage` 改为 `editor_running` 并更新文件（保持 `status` 为 `generating`）。
   - 顶栏据 `status=generating` + 文件在 6 小时内更新判定「生成中」；超过 6 小时未更新视为过期，回到「尚未生成」。
2. 读取并保留截至当天的最近 7 份正式日报清单。当天已有旧正式稿时允许后续 `--replace`，工具会先备份。
3. 启动独立采集子代理，必须明确指定路由：
   - `provider: deepseek-official`
   - `model: deepseek-flash`
   - `reasoning_effort: low`
   - 子代理任务：先读取 `{{DSH_PROMPT_DIR}}/COLLECTOR.md`，然后完整执行。
   - 等采集子代理结束后，再检查它交付的候选 JSON 和附件；没有完成就报失败，不得把主会话自行搜索的结果冒充采集子代理。
4. 采集通过后，启动独立研究编辑子代理，必须明确指定路由：
   - `provider: kimi-coding`
   - `model: k3.1-pro`
   - `reasoning_effort: max`
   - 子代理任务：先读取 `{{DSH_PROMPT_DIR}}/EDITOR.md`，然后完整执行。
   - 等编辑子代理结束后，检查它写的待发布稿。不得由主会话代写或补写正文。
5. 调用程序验证待发布稿：
   - `python3 {{PIPELINE_PATH}} validate {{ARCHIVE_ROOT}}/reports/archaeology_daily_report_YYYYMMDD.pending --date YYYY-MM-DD`
   - 必须退出码为 0 且 JSON `ok` 为 true。校验器默认指向独立的修复版程序，不依赖旧 WorkBuddy 顶栏的宽松解析。
   - 如果失败，把程序输出的 `errors` 原样发给研究编辑子代理修订，再次等待和校验；最多修订 3 次。仍失败就保留 `.pending` 和旧正式日报，记录失败，不能发布。
6. 只有验证成功才运行发布：
   - `python3 {{PIPELINE_PATH}} publish {{ARCHIVE_ROOT}}/reports/archaeology_daily_report_YYYYMMDD.pending --date YYYY-MM-DD --replace`
   - 该程序会再次校验、备份同日旧稿、原子替换，并仅在成功后更新 `index/seen_ids.txt` 与 `index/publish-log.jsonl`。
   - 不得手工 `mv`，不得绕过工具自行改 seen。
7. 发布后检查：
   - 正式文件存在且程序再次校验 `ok=true`。
   - `index/publish-log.jsonl` 最新事件指向当天正式文件，哈希与正式文件一致。
   - `index/seen_ids.txt` 保留旧编号，只新增正文主条或简讯中实际收录的 arXiv ID。
   - `{{SUPPORT_DIR}}/cache/latest.json` 的 `sourcePath` 指向当天正式日报、`parseConfidence` 为 good 或 empty。顶栏监听目录后通常数秒内刷新；可等待最多 90 秒。
8. 结束时用 bash 写 `index/dsh-runs/YYYYMMDD-status.json`，至少记录：date、runBy=`dsh`、collectorProvider/model/effort、editorProvider/model/effort、collectorFinished、editorFinished、validationOk、published、finalPath、reportSha256、entryCount、pdfCount、seenCount、failures。
   - 成功发布：`"status": "done"`、`"published": true`、写 `finishedAt`。
   - 失败：`"status": "failed"`、`"published": false`、写 `finishedAt` 与失败原因。
   - 结束状态（done/failed）或 `published=true` 后，顶栏不再显示「生成中」。失败也要写，且 `published=false`。
9. 最终回复给触发会话：时间、采集与编辑是否完成、验证结果、是否正式发布、日报和附件数量、seen 变化、失败来源；不得把未完成写成成功。

## 二、边界

- 只使用 DSH 的会话、子代理、bash/文件工具和本资料库工具。
- 不得启动、调用或修改 WorkBuddy 自动化和模型。
- 不打印任何 API key、凭据、Cookie、数据库内部隐私或子代理隐藏推理。
- 正文、日期、链接与结论只能来自采集子代理保存的可核实资料；本地校验器验证形式与本地文件，不能证明每条线上事实为真。
- 对话中如需发送进度，只发简短状态；最终状态文件才是运行凭据。
