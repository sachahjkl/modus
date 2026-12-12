# Branching Undo Tree (`trame:undo` `Tree($T)`) and Canvas Widget (`ui.history_tree`)

Generalizes Wren's branching history tree and zoomable tree canvas for every toolkit program (`trame:designer`, Wren, Plume, Galerie, Atelier, Ardoise). Going back and making a new edit never discards the prior future: it creates a sibling branch that stays reachable by a single click.

## Irreducible constraints

1. **No lost futures.** `undo.Stack($T)` drops its redo array on the first edit after an undo. `undo.Tree($T)` keeps every committed snapshot in a flat arena of indexed nodes (`Node_Id :: i32`) linked by `parent`, `first_child`, `last_child`, `next_sibling`, and `active_child`.
2. **Normal Undo/Redo feels linear.** Each node stores `active_child` (the most recently visited child). Pressing Undo steps to `parent` and records the previous node as `parent.active_child`. Pressing Redo steps to `current.active_child`. Users who never look at the tree get standard linear Undo/Redo; users who open the tree see every fork and jump to any node directly.
3. **Pure, deterministic lane placement.** `undo.tree_place` walks the tree depth-first, visiting `active_child` first so the active lineage stays on lane 0 while alternate branches pack cleanly into subsequent lanes without overlap. Both Horizontal (root left, time right, branches below) and Vertical (root top, time down, branches right) layouts share the same integer `(col, row)` grid.
4. **One custom box, O(visible) draw, zero per-frame rebuilds.** `ui.history_tree` rebuilds its layout cache only when `serial` changes. Rendering draws cubic Bezier links (active path accented, alternate branches muted) and LOD-simplified node cards (Full -> Title -> Block) inside a single `ui.custom` canvas with pan, zoom-around-pointer, Fit, Current, Horizontal/Vertical toggle, and an optional minimap when the tree exceeds the viewport.
5. **Explicit ownership.** Just like `undo.Stack($T)`, `undo.Tree($T)` takes ownership of committed snapshots and invokes `free_step` only when pruning a branch, evicting an unreferenced leaf past `limit`, resetting, or destroying the tree. Jumping, undoing, or redoing returns a pointer to the stored snapshot without mutating ownership.

## Data model (`src/undo/tree.fm`)

- `Tree($T)`: flat `nodes: collections.Array(Tree_Node($T))`, `root: i32`, `current: i32`, `serial: u64`, `alive_count: int`, `allocator: Allocator`.
- `Tree_Node($T)`: `value: T`, `label: string`, `detail: string`, `parent`, `first_child`, `last_child`, `next_sibling`, `active_child: i32`, `depth: i32`, `alive: bool`.
- Operations: `tree_init`, `tree_commit`, `tree_undo`, `tree_redo`, `tree_jump`, `tree_prune`, `tree_can_undo`, `tree_can_redo`, `tree_current`, `tree_reset`, `tree_destroy`, `tree_place`.
- Capacity enforcement (`limit > 0`): when `alive_count` reaches `limit`, evicts the oldest non-ancestor leaf node (never evicts `root`, `current`, or any ancestor of `current`).

## Widget (`src/ui/history_tree.fm`)

- `History_Tree_Node`: lightweight read-only display entry (`id`, `parent_idx`, `col`, `row`, `on_path`, `current`, `label`, `detail`, `children`). Programs populate it from `undo.tree_place` (or from any domain tree such as Wren's tab session history).
- `History_Tree_View`: persistent camera (`center`, `zoom`), target camera + transition clock, `layout` (`.Horizontal` / `.Vertical`), drag state (left-drag pan past threshold, middle-drag pan, click detection), hover index, and cached `serial`.
- `History_Tree_Result`: `clicked: i32` (`-1` if none), `hovered: i32`, `pruned: i32` (right-click or Delete on a non-current leaf), `layout_changed: bool`.
- Toolbar overlay inside the canvas: layout toggle (`Horizontal`/`Vertical`, shortcut `L`), `Fit`, `Current`, and zoom readout (`− 100 % +`).

## Refused alternatives

- **Replacing `undo.Stack($T)` everywhere:** single-line text inputs (`ui.Line_Edit`) only need linear undo. Keep `undo.Stack($T)` untouched and add `undo.Tree($T)` beside it in `trame:undo`.
- **Per-node `ui.Box` tree:** thousands of boxes would make layout O(N) every frame. One `ui.custom` canvas keeps frame cost proportional to visible nodes only.
- **Coupling `ui.history_tree` to `trame:undo`:** passing plain `[]History_Tree_Node` lets both `trame:undo` (`trame:designer`, Plume, Galerie) and non-`trame:undo` trees (Wren's browser tab history) share the exact same widget with zero dependency cycles.
