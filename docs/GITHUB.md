# 从 AI 辅助开发到推送 GitHub：人话版流程

在 DSH、其他 AI 工具或本机编辑器里做出一个项目，**不等于它已经可以公开**。可发布的仓库要让其他人知道怎么装、怎么跑、哪些文件不能公开，并能在干净目录复现。

下面按“从有想法到安全推送”的顺序做。

## 1. 先把能运行和能公开分开

准备两个位置：

- **资料目录**：真实日报、PDF、候选数据、索引、备份、日志，继续留在本机。
- **代码仓库**：程序、提示词模板、测试、示例、README、LICENSE、构建与配置文件。

本项目就是这样：`Documents/ArchaeologyDaily` 是资料，`github/archaeology-daily` 是准备公开的源码仓库。**不要直接 Git 初始化整个 Documents 或桌面。**

## 2. 把本机路径改成配置

把用户名、个人目录和私有服务地址从源码中去掉：

- 用命令行参数、环境变量或本机生成配置指定资料目录。
- 将提示词中的本机绝对路径改成占位符，安装时再展开。
- 真实 API key 放在 DSH 凭据库或系统密钥管理中，不能写进代码、提示词、配置样例或提交历史。

本项目用 `ARCHAEOLOGY_HOME`、`ARCHAEOLOGY_PARSER` 和 `scripts/configure.py` 处理，不依赖作者的用户名。

## 3. 写好仓库的“说明书”

至少准备：

| 文件 | 作用 |
|---|---|
| `README.md` | 项目做什么、怎么装、怎么运行、有什么限制 |
| `LICENSE` | 别人能否使用、修改和再分发代码，发布前自己确认 |
| `.gitignore` | 不提交密钥、数据、缓存、构建物和本机配置 |
| `pyproject.toml` 等 | 语言版本、依赖、可选安装命令 |
| `docs/` | 部署、迁移、安全和故障处理 |
| `CONTRIBUTING.md` | 别人怎么改、跑什么测试 |
| `CHANGELOG.md` | 重要变更记录 |

不要只写“AI 自动生成”。说明模型路由、程序负责哪些硬检查、哪些事实仍需人工或采集过程验证。

## 4. 用虚构样例和自动测试证明可用

至少准备：正常输入、空输入、异常格式、极大或冲突输入。测试应做到：

- 不读取真实数据库、密钥或正式资料；
- 不要求联网才能通过核心测试；
- 不用作者电脑上的固定路径；
- 在干净目录运行，结果可重复。

本项目执行 `bash scripts/test.sh`。它同时做 Swift 编译、解析/渲染测试、发布回退测试和敏感信息扫描。

## 5. 第一次提交前做安全审查

```bash
# 看哪些文件会进 Git，而不是只看磁盘上有什么
git status --short
git diff --check

# 用工具或人工查密钥、token、Cookie、私有路径、数据库和真实运行日志
python3 scripts/verify_repo.py
```

如果密钥曾经提交过，**只删文件不够**：先吊销/更换密钥，再按 GitHub 的敏感数据清除指南处理历史，必要时重写历史。

## 6. 初始化仓库并提交

在整理好的源码目录中：

```bash
git init -b main
git add .
git status --short
git diff --cached --check
git commit -m "Initial portable archaeology daily workflow"
```

提交前再看 `git diff --cached --stat` 和关键文件，确认没有误加整批 PDF 或私人资料。

## 7. 先建私有 GitHub 仓库

安装并登录 GitHub CLI 后，在仓库目录执行（把 `REPO_NAME` 换成实际名称）：

```bash
gh auth status
gh repo create REPO_NAME --private --source=. --remote=origin
git push -u origin main
```

也可以先在 GitHub 网页建空仓库，再执行：

```bash
git remote add origin git@github.com:YOUR_NAME/REPO_NAME.git
git push -u origin main
```

不要重复添加 README、LICENSE 或 .gitignore 到远端后再硬推；如果要合并远端内容，先 pull 并检查差异。

## 8. 验证“别人拿到也能用”

推送后换一个新目录：

```bash
git clone git@github.com:YOUR_NAME/REPO_NAME.git
cd REPO_NAME
bash scripts/test.sh
```

同时检查 GitHub 的 Actions 是否通过。**本地通过和 CI 通过都看，不要只凭代码已经推上去就算完成。**

## 9. 再决定是否公开

先私有运行一段时间，确认：

- 提交历史、Issue、Actions 日志和 release 附件没有秘密；
- 第三方源码、论文 PDF、图片和字体具有再分发许可；
- README 没有夸大自动化已验收的程度；
- 普通人可以按说明构建与测试。

之后再公开仓库。后续改动走分支和 Pull Request，让 CI 检查后再合并。

## 一句话记住

**代码给 GitHub，数据留本机；密钥进凭据库，路径做成配置；先测试和私有验收，再公开。**
