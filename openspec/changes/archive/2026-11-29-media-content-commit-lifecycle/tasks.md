## L1

- [x] Remote: `mCommitRequired` / `mCommitted`，onClear 按提交状态 discard
- [x] Transform: 同上

## L2

- [x] `MCMedia.commitContent` / `discardContent`
- [x] Loader 调用 `commitContent` 替代 `finalize`

## L3

- [x] Remote 未知总长尽早 `onPrepared`

## L4

- [x] 移除 `isTemp` / `finalize` / `createContent(temp)`
- [x] merge 移除 isTemp 门；更新 ARCHITECTURE