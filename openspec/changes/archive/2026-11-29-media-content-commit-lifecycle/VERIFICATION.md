# Verification: media-content-commit-lifecycle

## Manual

1. 未知总长 200：播放 chunked，完成后 metadata `totalLength` 为实长。
2. 未知总长中途 abort：`discardContent`，磁盘片删除。
3. 206 段下载 abort：局部 `c_*` 保留。
4. Transform 清单：下载完成 → `commitContent` → 可读；abort 写一半 → discard。

## Regression

- `prepare` 在 metadata `totalLength === MAX` 时仍清理不可信 `c_*`。
- `restructure` 在 `totalLength !== MAX` 时行为不变。