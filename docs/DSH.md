# 在 DSH 中部署每日任务

## 先准备本机文件

```bash
bash scripts/test.sh
python3 scripts/configure.py --archive-root "$HOME/Documents/ArchaeologyDaily"
```

检查生成的 `local/config.json` 和 `local/dsh/`：

- 资料库是不是你想用的目录；
- 解析器是否指向本仓库刚构建的应用；
- 三个提示词文件里是否没有 `{{...}}` 占位符；
- DSH 是否已允许 `deepseek-official/deepseek-flash` 和 `kimi-coding/k3.1-pro` 子代理路由。

密钥不放在 `local/config.json`，也不要粘贴到提示词中。由 DSH 的凭据管理负责。

## 创建原生定时任务

在 DSH 对话中明确提出（把 `PROJECT` 替换为仓库的绝对路径）：

> 请创建一个原生定时任务：每天 09:00（Asia/Shanghai）执行，target 为 new。每次先读取 PROJECT/local/dsh/DAILY_TASK.md 并完整执行。只使用 DSH，不调用或修改 WorkBuddy。

DSH 创建后，检查 `schedule_list` 返回的时间、状态、`target=new` 和工作目录。每次新会话都从任务说明开始，避免前一天未完成的操作混入新一期。

如果你想手动触发验收，必须先明确告诉 DSH **只触发一次测试**，不要改变每日 09:00 设置。DSH Host 的 `schedule_create` 不保证任意时间立即执行；能否在不改变设置的情况下测试，以当前 DSH 版本的调度服务为准。

## 每次运行的产物

```text
<archive>/
├── ingest/YYYYMMDD_candidates.json
├── index/arxiv_monitor/
├── index/seen_ids.txt
├── index/dsh-runs/YYYYMMDD-status.json
├── reports/archaeology_daily_report_YYYYMMDD.pending  # 失败时保留
├── reports/archaeology_daily_report_YYYYMMDD.md       # 成功时发布
├── papers/                                            # 只有验证过的 PDF
└── backups/published/                                 # 同日替换前旧稿
```

先确认采集子代理和编辑子代理分别完成，再看程序校验，最后才看是否发布。`published=false` 的状态文件也是有效结果，不能把它改成成功来通过检查。

## 本机有旧任务时

如果其他工具也在每天生成同一份日报，只保留一个正式执行路径，避免重复写文件。不要在未确认时直接恢复旧的 WorkBuddy 定时任务，也不要直接改其数据库。

## 关机、失败与回退

- DSH 不在运行就不能按时投递，云上的 GitHub 仓库不会替本机继续执行。
- 校验失败时保留 `.pending` 和旧正式稿，修好后再验证，不要绕过发布工具。
- 同日 `--replace` 前的旧稿保存在 `backups/published/`。
- 如果新 DSH 任务与旧任务同时启用，先停用一个再检查剩余配置和最近运行记录。
