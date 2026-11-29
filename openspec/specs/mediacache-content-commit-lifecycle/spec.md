## Requirements

### Requirement: Uncommitted discard on abort

When a download requires commit (`contentRange.length === Number.MAX_SAFE_INTEGER` or Transform whole-body write), the Remote or Transform Loader SHALL set `commitRequired` and SHALL call `MCMedia.discardContent` on clear if `committed` is false.

#### Scenario: Unknown-length download aborted mid-stream

- **WHEN** the loader aborts before `commitContent` succeeds
- **THEN** the partial content file is deleted and removed from the node list

#### Scenario: Range download aborted

- **WHEN** a Range-known loader aborts with `commitRequired` false
- **THEN** the partial segment file remains on disk

### Requirement: Commit metadata

The system SHALL persist media metadata with the final `totalLength` via `MCMedia.commitContent` after a successful whole-file download requiring commit.

#### Scenario: Complete unknown-length 200

- **WHEN** download completes with status 200
- **THEN** metadata `totalLength` equals the content file length and is not `MAX_SAFE_INTEGER`