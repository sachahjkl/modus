# Unversioned mutable workspace storage

## Purpose

Daily-driver applications — a code editor, a file manager, a download manager, and an incremental build tool — edit files in place inside hierarchical directories many times per second. The existing versioned object store keeps a version history on every commit and addresses one directory step at a time through open `place` handles. The immutable content-addressed BLAKE3 tree store (`MODTREEC`) is ideal for reproducible builds, recipes, and sharing, but wrong for keystroke-level edits.

This feature adds named **mutable unversioned workspaces** inside the storage service, paired with an explicit `workspace_snapshot` and `workspace_restore` bridge to the immutable content-addressed BLAKE3 store.

## Constraints

- **Freestanding and bounded.** The storage service runs `"contextless"` with no dynamic allocator. Every workspace table, directory/file node pool, file data block pool, and snapshot scratch buffer has fixed compile-time capacity and fits inside `STORAGE_MODULE_PAGES_BOUND`.
- **Zero version history on in-place edits.** Overwriting a file inside a workspace must reuse or reclaim its data blocks immediately without creating version records or mutating the immutable BLAKE3 store.
- **Process isolation.** Each workspace belongs to the store owner of the caller that created it. Two processes can create workspaces with the same name without colliding or observing each other's trees. Read-only connections can read, list, and stat workspaces, but cannot mutate or snapshot-write them.
- **Strict relative paths.** Every workspace path is validated at one contract border using `store.object_path_validate`: no leading `/`, no trailing `/`, no empty segments (`//`), no `.` or `..`, no NUL or control bytes, valid UTF-8, at most 255 bytes per segment, at most 32 segments deep, and at most 4096 bytes total. An empty path `""` names the workspace root only for operations that accept a directory (`list_dir`, `stat`).
- **Coexistence with immutable content-addressed storage.** Existing versioned store exports (`write`, `read`, `add`, `remove`, `rename`, `list`, `open`, `close`), `Store_Flag.Unversioned`, and immutable tree exports (`freeze_tree`, `tree_read`, `tree_entry`, `collect_garbage`) stay intact.
- **Deterministic canonical snapshots.** `workspace_snapshot` emits the exact `modus:contract/tree_hash` canonical `MODTREEC` binary format with domain-separated BLAKE3 tree hashes (`TREE_HASH_DOMAIN = "modus tree v2"`) and plain `blake3.hash` leaf object hashes. Two workspaces with identical directory trees and file bytes produce the exact same root hash regardless of edit history.
- **Fail-closed atomic restore.** `workspace_restore` verifies every tree node encoding, every domain-separated tree hash, every leaf blob hash, and total workspace capacity before modifying the target workspace. A refused restore leaves the target workspace unchanged.

## Chosen form

### Contract package (`modus:contract/storage_workspace`)

A freestanding contract package in `src/library/modus/contract/storage_workspace/` defines:

- Closed explicit-value enums with `*_of_word` borders: `Entry_Kind` (`None = 0`, `File = 1`, `Directory = 2`, matching `store.Entry_Kind`) and `Workspace_Status`.
- Fixed-layout, zero-padding ABI records: `Entry_Stat`, `Dir_Entry`, and `Snapshot_Result`.
- Pure path and name validation helpers (`workspace_name_valid`, `workspace_path_validate`, `workspace_path_split`) that delegate directly to `tree_hash.tree_name_validate` and `store.object_path_validate` so path rules have a single source of truth.

### Mutable workspace engine (`src/modules/system/storage/workspace.fm`)

- **Fixed-capacity pools.** `Workspace_Engine` holds a fixed table of named workspaces, a pooled arena of file/directory nodes with an intrusive free list, and a pooled arena of fixed-size mutable data blocks with an intrusive free list. Lazy initialization on first call makes a zero-initialized `Workspace_Engine` immediately usable with no startup wiring change.
- **Sorted sibling lists.** Every directory keeps its direct children in strict UTF-8 byte order (`tree_hash.compare_name_bytes`). `list_dir` returns canonical sorted entries in one linear pass, and `workspace_snapshot` encodes each directory without a separate sort pass.
- **In-place block overwrite.** `write_file` checks available free blocks plus the file's existing blocks before mutating anything. When the new content fits in the existing block chain, it overwrites blocks in place and returns excess blocks to the free list. When the new content grows, it overwrites existing blocks in place and appends newly allocated blocks. Failed writes never partially overwrite a file or leak blocks.
- **Cycle-safe rename.** `rename` refuses existing targets (`Already_Exists`) and walks ancestor pointers from the destination parent to the root to refuse moving a directory into itself or any descendant (`Rename_Cycle`).
- **Pluggable `Snapshot_Backend`.** `workspace_snapshot` and `workspace_restore` accept a callback struct (`has_object`, `read_object`, `write_object`, `data`). The live storage service exports wire those callbacks to the caller's target or source `place` in the immutable store (reusing `immutable_has_object`, `immutable_read_object`, and `immutable_write_object`). Host tests wire them to an in-memory BLAKE3 store to test determinism, deduplication, and corruption injection directly.
- **Two-phase restore.** `workspace_restore` runs an iterative validation pass first: it reads and cryptographically verifies every tree node (including `Part` nodes for large folders) and every leaf blob, and tallies exact node and block requirements. Only after Phase 1 succeeds does Phase 2 clear the target workspace and materialize the validated tree.

### Storage service exports

`src/modules/system/storage/workspace.fm` exposes eleven described C-ABI exports on the storage service:

- `workspace_create`, `workspace_delete`
- `workspace_mkdir`, `workspace_write_file`, `workspace_read_file`, `workspace_rename`, `workspace_remove`, `workspace_list_dir`, `workspace_stat`
- `workspace_snapshot`, `workspace_restore`

## Refused forms

- **Versioning every keystroke in the B+ tree store.** Even with `Store_Flag.Unversioned`, every edit forces a full copy-on-write disk commit and requires opening a `place` handle per path segment.
- **Automatic background snapshotting.** Hidden snapshots blur the boundary between mutable scratch state and immutable build inputs, waste storage on intermediate edits, and violate explicitness.
- **Allowing `..`, `.`, or leading `/` with path normalization.** Silently normalizing traversal segments hides bugs and weakens capability confinement. Strict rejection at the contract border matches `object_path.fm`.
- **Single-phase destructive restore.** Clearing a workspace before verifying all referenced BLAKE3 objects would destroy working data when a snapshot is incomplete or corrupted.
- **A separate tree serialization format for workspaces.** Reusing `modus:contract/tree_hash` guarantees that workspace snapshots are first-class immutable trees usable by `tree_read`, `tree_entry`, recipes, and builds with zero conversion.

## Subtle points and hazards

- **Snapshot scratch memory.** `Workspace_Snapshot_Work` holds the `MODTREEC` encode/decode scratch buffer and iterative traversal stack outside `Workspace_Engine` so callers and tests control stack vs static placement and never put multi-megabyte buffers on the stack.
- **Rename onto self.** Renaming an existing path to the exact same path is validated (the source must exist) and succeeds as a no-op without spuriously reporting `Already_Exists`.
- **Empty files and empty directories.** An empty file holds zero data blocks and hashes to `blake3.hash(nil)`. An empty directory holds zero children and hashes to the canonical empty `MODTREEC` node. Both round-trip identically across `workspace_snapshot` and `workspace_restore`.

## State

Built: contract package `modus:contract/storage_workspace` with unit tests, mutable workspace engine and eleven storage service exports in `src/modules/system/storage/workspace.fm`, and host test suite in `src/modules/system/storage/workspace_test.fm`. Persistent disk backing for mutable workspaces across reboots is left for a later step once the mutable workspace surface is exercised by editor and file-manager applications.
