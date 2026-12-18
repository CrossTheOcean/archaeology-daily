# 清单格式

`scripts/inventory.py` 生成一个 JSON 数组。每项包含：

```json
{
  "path": "/path/to/local-report.pdf",
  "size": 12345,
  "mtime_ns": 1234567890000000000,
  "sha256": "64 个十六进制字符"
}
```

`path` 是本地历史文件的位置。`size`、`mtime_ns` 和 `sha256` 用于来源变更校验。此示例不是实际清单，不能直接用于迁移。
