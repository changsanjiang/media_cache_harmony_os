## Why

`IMCMediaContent.isTemp` 与 HTTP chunked、metadata `totalLength === MAX` 语义重叠，且不落盘；未知总长整包下载的「未提交则 abort 删文件」应集中在 Loader 与 `MCMedia.commitContent`。

## What Changes

- Remote/Transform Loader：`commitRequired` + `committed`；`onClear` 时未提交则 `discardContent`。
- `MCMedia.commitContent` 替代 `finalize`；`discardContent` 替代 `destroy(content)` 的 isTemp 门控。
- 未知总长：尽早 `onPrepared`，对外仍 chunked。
- 删除 `isTemp` / `content.finalize()` 及 Provider `temp` 参数。

## Capabilities

### New Capabilities

- `mediacache-content-commit-lifecycle`: 缓存片提交生命周期与未提交 discard 语义。

## Impact

- `MCMedia*.ets`, `*ContentLoader*.ets`, `IMCMediaContent.ets`, `docs/ARCHITECTURE.md`

## Non-goals

- 206 局部 abort 保留策略不变；写协调器（WriteSession）不在此 change。