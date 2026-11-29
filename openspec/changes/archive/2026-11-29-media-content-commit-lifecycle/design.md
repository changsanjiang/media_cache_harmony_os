## D1: Loader 提交状态

`commitRequired = (contentRange.length === MAX_SAFE_INTEGER)`（Remote）或 Transform 创建 content 时置 true。

`committed = true` 仅在 `commitContent` 成功后。

`onClear`: `commitRequired && !committed` → `discardContent`。

## D2: Media API

- `commitContent`: 写 metadata `totalLength = content.length`，`byteRangeAccessSupported: true`。
- `discardContent`: `content.destroy()` + 从 NodeList 移除。

## D3: 未知总长播放

首包建立 writer 后即 `onPrepared`；`onComplete` 仅 `commitContent`。

## D4: restructure

已有 `metadata.totalLength !== MAX` 门禁；移除 `writerContent.isTemp` 检查。

## D5: Remote Range 解析

`parseRemoteDownloadRange` 置于 `MCMediaRemoteContentLoader`；`IMCMedia` 增加 `byteRangeAccessSupported`。