# 参与开发

1. 先阅读 `README.md` 和 `docs/ARCHITECTURE.md`。
2. 小步修改：程序逻辑、提示词和文档分别提交，避免混入运行产物。
3. 提交前运行 `bash scripts/test.sh`。它会在本仓库构建测试应用，不替换你已安装的顶栏。
4. 不提交真实 API key、Cookie、个人数据库、历史 PDF、真实运行日志或 `.pending`。
5. 示例请使用虚构的标题、日期、作者和链接，不能把私密资料改名后当作可公开数据。
6. 修改 DSH 提示词后运行 `python3 scripts/configure.py --archive-root <临时目录>`，检查 `local/dsh/` 中没有残留占位符。
