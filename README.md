# 考古与智能考古每日简报

一个由 **DeepSeek Harness（DSH）** 协调的日报项目：独立采集考古新闻与智能考古论文，独立研究编辑整理，程序校验后原子发布，并可用 macOS 顶栏阅读。

**仓库里只有源代码、提示词、测试和虚构示例。** 不包含任何 API key、个人数据库、真实运行日志、备份或历史论文 PDF。

## 工作流程

```text
DSH 定时任务（每天 09:00，独立新会话）
  └─ 协调者
      ├─ 独立采集：deepseek-official/deepseek-flash + low
      ├─ 独立编辑：kimi-coding/k3.1-pro + max
      └─ Python 程序检查 → 同日备份 → 原子发布 → 更新去重表 → 顶栏刷新
```

协调者不代替采集者搜索，也不代替研究编辑写正文。日期、八段结构、连续编号、链接形式、要点、附件文件头和 arXiv 去重更新由确定性程序检查，而不是靠一句“已完成”。

## 目录

| 路径 | 内容 |
|---|---|
| `src/archaeology_daily/` | 发布、历史资料整理、arXiv 去重、PDF 隔离及候选检查工具 |
| `dsh/` | 可版本管理的协调者、采集者、编辑者提示词模板 |
| `menubar/src/` | macOS 顶栏 Swift 源码与隔离构建脚本 |
| `tests/` | 不访问生产数据的解析、渲染、发布及工具测试 |
| `examples/` | 虚构的示例和最小 PDF |
| `scripts/` | 本机配置、历史文件清点、测试和发布前检查 |
| `docs/` | DSH 部署、历史迁移、安全、架构和 GitHub 操作指南 |

## 环境要求

- Apple Silicon Mac，macOS 13 或更新版本；Xcode Command Line Tools（提供 `swiftc`）。
- Python **3.11+**。核心工具只使用 Python 标准库，没有第三方 pip 依赖。
- 如果要每日自动执行：支持 `schedule_create` 和显式子代理路由的 DSH，以及已经配置好的 `deepseek-official`、`kimi-coding` 路由。
- `pdfinfo` 是可选的附加检查工具；核心发布校验也会检查 PDF 文件头。

本项目不兼容“只执行提示词但不支持子代理选模型”的 DSH 配置。

## 第一次运行

```bash
# 编译独立的测试应用、运行全部测试和敏感信息扫描
bash scripts/test.sh

# 生成你本机的 DSH 提示词；不会上传数据或改动 WorkBuddy
python3 scripts/configure.py --archive-root "$HOME/Documents/ArchaeologyDaily"
```

`configure.py` 会：

- 创建资料库目录（如果尚未存在）；
- 检查独立构建的顶栏解析器是否存在；
- 把 `dsh/` 中的模板展开到 **`local/dsh/`**；
- 写入 `local/config.json`。`local/` 已被 Git 忽略，不会进入提交。

已经有资料库时，直接指向原目录即可，**不会清空或移动旧日报和附件**。新用户则指向一个新建的空目录。

## 让 DSH 每日执行

在确认模型路由后，把 `local/dsh/DAILY_TASK.md` 的完整路径交给 DSH，请它创建一个每天 09:00（`Asia/Shanghai`）、每次新会话执行的原生定时任务。详细步骤见 [docs/DSH.md](docs/DSH.md)。

**只有本机 DSH 正在运行时才会到点投递。** 仓库本身不是云端守护进程，不会在你关机时运行。

## 常用命令

```bash
# 验证待发布稿
python3 src/archaeology_daily/report_pipeline.py validate \
  "$HOME/Documents/ArchaeologyDaily/reports/archaeology_daily_report_YYYYMMDD.pending" \
  --date YYYY-MM-DD

# 同日先备份再发布（必须显式选择 --replace）
python3 src/archaeology_daily/report_pipeline.py publish \
  "$HOME/Documents/ArchaeologyDaily/reports/archaeology_daily_report_YYYYMMDD.pending" \
  --date YYYY-MM-DD --replace

# 检查采集候选或正式日报
PYTHONPATH=src python3 src/archaeology_daily/daily_check.py collector --date YYYYMMDD
PYTHONPATH=src python3 src/archaeology_daily/daily_check.py final --date YYYYMMDD
```

校验失败时，待发布稿和旧正式日报会保留；不能通过手工改名绕过。只有发布成功才更新 `index/seen_ids.txt`。

也可以可选地安装为命令：

```bash
python3 -m venv .venv
source .venv/bin/activate
python -m pip install -e .
archaeology-daily --help
```

## 历史资料如何迁移

历史日报和论文属于**本机数据**，不随 Git 仓库公开。`scripts/inventory.py` 先计算 SHA-256，`consolidate_archive.py` 再复制、去重、保留同名不同内容的版本，并隔离假 PDF。原文件默认不移动、不删除。详见 [docs/DATA_MIGRATION.md](docs/DATA_MIGRATION.md)。

## 发布到 GitHub

第一次公开前请阅读 [docs/GITHUB.md](docs/GITHUB.md)：建议先建**私有仓库**，检查提交和 CI，确认没有敏感内容后再公开。本仓库原创代码与文档采用 [MITNC-1.0（MIT + NO CLAUDE）](LICENSE)；历史论文、第三方材料及其许可证不受影响。已发布版本此前授予的许可继续依其原条款有效。

## 测试边界

`bash scripts/test.sh` 会测试八段结构、空日报、普通卡三项要点、错误日期、缺链接、空要点、数量不符、序号断裂、误放主卡、发布回退、PDF 真伪、历史整理和路径展开。

测试只用临时目录和虚构数据，不发起真实采集、不触发定时任务、不替换现有应用，也不会验证线上文章的事实真伪。线上日期与来源仍需采集阶段交叉核验。
