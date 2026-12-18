# DSH 提示词模板

- `DAILY_TASK.md`：协调者，限定执行顺序与验收记录。
- `COLLECTOR.md`：独立采集，使用 DeepSeek Flash 低推理档。
- `EDITOR.md`：独立研究编辑，使用 Kimi K3.1 Pro 最高推理档。

不要直接把模板中的 `{{...}}` 当成本机路径。先运行 `python3 scripts/configure.py`，它会在被忽略的 `local/dsh/` 生成实际路径版本。角色选择需要 DSH 的显式子代理模型路由支持，不是只修改文字就能改变模型。
