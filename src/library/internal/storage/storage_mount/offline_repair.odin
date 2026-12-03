package storage_mount

// Offline count-tree repair at mount time.
//
// When mount detects a missing, incomplete, or checksum/consistency-mismatched
// Count_Tree, the storage service runs offline_repair_build synchronously
// before accepting client calls. It walks every live block reachable from
// state.root (store table pages, store blocks, B+ tree nodes, current object
// block trees, version indexes/leaves/states, and queued release states) into
// a caller-supplied sparse leaf table, then builds a complete new Count_Tree
// via block_counts.Commit. The caller writes the staged blocks, flushes,
// writes the updated Root (generation + 1, counts_complete = 1), flushes,
// reads back, and calls block_counts.commit_install.

import "base:intrinsics"
import format "modus:contract/store"
import "internal:storage/block_counts"
import block_tree "internal:storage/storage_object"
import tree "internal:storage/storage_tree"

// Default ceiling for sparse leaves allocated in one offline repair workspace.
// 4096 leaves cover up to 2,097,152 live blocks (8 GiB of live data) in a
// single pass while staying bounded in RAM; small disks size directly to
// format.count_tree_leaves(disk_blocks).
REPAIR_LEAVES_MOST :: u64(4096)

// One sparse 512-block leaf accumulated during offline repair.
Repair_Leaf :: struct {
	first:  u64, // Block index multiple of format.COUNTS_OF_A_PAGE.
	counts: [format.COUNTS_OF_A_PAGE]u32,
	owners: [format.COUNTS_OF_A_PAGE]u16,
}

// Memory layout for a caller-supplied offline repair workspace.
Repair_Workspace_Layout :: struct {
	max_leaves:         u64,
	leaf_slots_offset:  u64,
	leaf_slot_count:    u64,
	staging_offset:     u64,
	staging_count:      u64,
	staged_slots_offset: u64,
	staged_slot_count:  u64,
	bytes:              u64,
}

// Caller-bound workspace for offline_repair_build. Freed immediately once
// offline repair finishes at mount.
Repair_Workspace :: struct {
	leaves:          []Repair_Leaf,
	leaf_count:      int,
	leaf_slots:      []i32, // 1 + leaf index, 0 for empty; power of 2 >= 2*len(leaves).
	staging:         []block_counts.Frame,
	staged_slots:    []i32,
	commit:          block_counts.Commit,
	next_free_block: u64,
	blocks_counted:  u64,
	overflow:        bool,
	// Active state pointers while commit callbacks and tree walks run.
	state:           ^State,
	walk:            Repair_Walk,
}

// Outcome of offline_repair_build.
Offline_Repair_Status :: enum u8 {
	Ok       = 0,
	Device   = 1, // A device read failed during the walk.
	No_Block = 2, // The disk has no free block for the new count tree.
	Full     = 3, // The repair workspace held fewer leaves/staging frames than live blocks needed.
}

Offline_Repair_Result :: struct {
	status:         Offline_Repair_Status,
	counts_root:    format.Pointer,
	staged_pages:   []block_counts.Frame, // Slice into ws.staging[:ws.commit.staged].
	leaves_rebuilt: u64,
	blocks_counted: u64,
}

// repair_workspace_layout computes the bytes needed for an offline repair
// workspace holding up to `max_leaves` distinct non-empty leaves.
repair_workspace_layout :: proc "contextless" (max_leaves: u64) -> (layout: Repair_Workspace_Layout, ok: bool) {
	if max_leaves == 0 || max_leaves > u64(1) << 20 {
		return {}, false
	}
	layout.max_leaves = max_leaves
	cursor := max_leaves * size_of(Repair_Leaf)
	layout.leaf_slot_count = power_of_two_at_least(2 * max_leaves)
	layout.leaf_slots_offset = cursor
	cursor += layout.leaf_slot_count * size_of(i32)
	cursor = (cursor + 7) &~ u64(7)

	// Staging must fit every non-empty leaf plus all parent directories and
	// any extra leaves touched by count tree blocks themselves.
	staging := max_leaves + max_leaves / 64 + 64
	layout.staging_count = staging
	layout.staging_offset = cursor
	cursor += staging * size_of(block_counts.Frame)
	layout.staged_slot_count = power_of_two_at_least(2 * staging)
	layout.staged_slots_offset = cursor
	cursor += layout.staged_slot_count * size_of(i32)
	layout.bytes = (cursor + 7) &~ u64(7)
	return layout, true
}

// repair_workspace_bind binds a Repair_Workspace to caller-provided memory.
repair_workspace_bind :: proc "contextless" (ws: ^Repair_Workspace, memory: []u8, max_leaves: u64) -> bool {
	layout, ok := repair_workspace_layout(max_leaves)
	if !ok || u64(len(memory)) < layout.bytes || uintptr(raw_data(memory)) & 7 != 0 {
		return false
	}
	base := raw_data(memory)
	ws^ = {
		leaves          = ([^]Repair_Leaf)(base)[:layout.max_leaves],
		leaf_slots      = ([^]i32)(&base[layout.leaf_slots_offset])[:layout.leaf_slot_count],
		staging         = ([^]block_counts.Frame)(&base[layout.staging_offset])[:layout.staging_count],
		staged_slots    = ([^]i32)(&base[layout.staged_slots_offset])[:layout.staged_slot_count],
		next_free_block = 2,
	}
	intrinsics.mem_zero(raw_data(ws.leaf_slots), len(ws.leaf_slots) * size_of(i32))
	return true
}

@(private = "file")
repair_leaf_slot :: proc "contextless" (slots: []i32, first: u64) -> int {
	key := (first / format.COUNTS_OF_A_PAGE) * 0x9E37_79B9_7F4A_7C15
	key ~= key >> 31
	return int(key & u64(len(slots) - 1))
}

@(private = "file")
repair_leaf_find :: proc "contextless" (ws: ^Repair_Workspace, first: u64) -> ^Repair_Leaf {
	mask := len(ws.leaf_slots) - 1
	at := repair_leaf_slot(ws.leaf_slots, first)
	for _ in 0 ..< len(ws.leaf_slots) {
		held := ws.leaf_slots[at]
		if held == 0 {
			return nil
		}
		leaf := &ws.leaves[held - 1]
		if leaf.first == first {
			return leaf
		}
		at = (at + 1) & mask
	}
	return nil
}

@(private = "file")
repair_leaf_get_or_add :: proc "contextless" (ws: ^Repair_Workspace, first: u64) -> ^Repair_Leaf {
	mask := len(ws.leaf_slots) - 1
	at := repair_leaf_slot(ws.leaf_slots, first)
	for _ in 0 ..< len(ws.leaf_slots) {
		held := ws.leaf_slots[at]
		if held == 0 {
			if ws.leaf_count >= len(ws.leaves) {
				ws.overflow = true
				return nil
			}
			idx := ws.leaf_count
			ws.leaf_count += 1
			leaf := &ws.leaves[idx]
			intrinsics.mem_zero(leaf, size_of(Repair_Leaf))
			leaf.first = first
			ws.leaf_slots[at] = i32(idx + 1)
			return leaf
		}
		leaf := &ws.leaves[held - 1]
		if leaf.first == first {
			return leaf
		}
		at = (at + 1) & mask
	}
	ws.overflow = true
	return nil
}

@(private = "file")
repair_block_count :: proc "contextless" (ws: ^Repair_Workspace, number: u64) -> (count: u32, owner: u16) {
	first := block_counts.page_first(0, number)
	leaf := repair_leaf_find(ws, first)
	if leaf == nil {
		return 0, 0
	}
	place := number - first
	return leaf.counts[place], leaf.owners[place]
}

// repair_add_ref increments the reference count of `number` with `owner`.
// Returns first = true on the 0 -> 1 transition (caller walks children only once).
@(private = "file")
repair_add_ref :: proc "contextless" (ws: ^Repair_Workspace, number: u64, owner: u16, store_index: int, named: ^u64, result: ^Mount) -> (first: bool) {
	if number < 2 || number >= ws.state.disk_size {
		return false
	}
	first_block := block_counts.page_first(0, number)
	leaf := repair_leaf_get_or_add(ws, first_block)
	if leaf == nil {
		return false
	}
	place := number - first_block
	if leaf.counts[place] == 0 {
		leaf.counts[place] = 1
		leaf.owners[place] = owner
		ws.blocks_counted += 1
		if named != nil {
			named^ += 1
		}
		return true
	}
	if store_index >= 0 && leaf.owners[place] != owner {
		result.named_by_two_stores += 1
		ws.state.store_faulty[store_index] = true
	}
	if u64(leaf.counts[place]) >= REFERENCE_LIMIT {
		result.reference_overflow += 1
		if store_index >= 0 {
			ws.state.store_faulty[store_index] = true
		}
		return false
	}
	leaf.counts[place] += 1
	if leaf.counts[place] == 2 && store_index >= 0 {
		ws.state.store_shared[store_index] += 1
		result.shared += 1
	}
	return false
}

@(private)
Repair_Walk :: struct {
	ws:          ^Repair_Workspace,
	state:       ^State,
	reader:      ^Block_Reader,
	source:      Reader_Source,
	result:      ^Mount,
	store_index: int,
	named:       u64,
	encrypted:   bool,
	in_removals: bool,
	nesting:     int,
	device:      bool,
	broken:      bool,
}

@(private = "file")
repair_walk_object_state :: proc "contextless" (rw: ^Repair_Walk, root: format.Pointer, size: u64) -> Read {
	if root.block == 0 {
		return .Good
	}
	if size > format.OBJECT_SIZE_LIMIT {
		rw.result.wrong += 1
		wrong_block_set(rw.state, root.block)
		damaged_under_set(rw.state, root.block)
		return .Wrong
	}
	return repair_walk_object_child(rw, {block = root.block, check = root.check}, format.object_levels(size), 0, size, false)
}

@(private = "file")
repair_walk_release :: proc "contextless" (rw: ^Repair_Walk, root: format.Pointer, size: u64, cursor: u64) -> Read {
	levels := format.object_levels(min(size, format.OBJECT_SIZE_LIMIT))
	if cursor == 0 || levels == 0 || size > format.OBJECT_SIZE_LIMIT || root.block == 0 {
		return repair_walk_object_state(rw, root, size)
	}
	return repair_walk_release_part(rw, {block = root.block, check = root.check}, levels, 0, size, cursor)
}

@(private = "file")
repair_walk_release_part :: proc "contextless" (rw: ^Repair_Walk, child: format.Object_Child, level: int, base: u64, size: u64, cursor: u64) -> Read {
	if child.block < 2 || child.block >= rw.state.disk_size {
		rw.result.wrong += 1
		return .Wrong
	}
	owner := u16(rw.store_index + 1)
	if !repair_add_ref(rw.ws, child.block, owner, rw.store_index, &rw.named, rw.result) {
		return wrong_block(rw.state, child.block) || damaged_under(rw.state, child.block) ? .Wrong : .Good
	}
	numbers := [1]u64{child.block}
	node := &rw.state.object_nodes[level - 1]
	if !rw.reader.read(rw.reader, numbers[:], ([^]u8)(node)[:BLOCK_SIZE]) {
		return .Device
	}
	if check_of_block(rw.reader, child.block, ([^]u8)(node)[:BLOCK_SIZE]) != child.check || !block_tree.node_valid(node, level, base, size, rw.encrypted) {
		rw.result.wrong += 1
		wrong_block_set(rw.state, child.block)
		damaged_under_set(rw.state, child.block)
		return .Wrong
	}
	span := format.object_span(level - 1)
	outcome := Read.Good
	for place in 0 ..< format.OBJECT_FANOUT {
		item := node.children[place]
		child_base := base + u64(place) * span
		if item.block == 0 || child_base + span <= cursor {
			continue
		}
		one: Read
		if child_base >= cursor || level == 1 {
			one = repair_walk_object_child(rw, item, level - 1, child_base, size, true)
		} else {
			one = repair_walk_release_part(rw, item, level - 1, child_base, size, cursor)
		}
		if one == .Device {
			return .Device
		}
		if one == .Wrong {
			damaged_under_set(rw.state, child.block)
			outcome = .Wrong
		}
	}
	return outcome
}

@(private = "file")
repair_walk_object_child :: proc "contextless" (rw: ^Repair_Walk, child: format.Object_Child, level: int, base: u64, size: u64, value_known: bool) -> Read {
	if child.block < 2 || child.block >= rw.state.disk_size {
		rw.result.wrong += 1
		return .Wrong
	}
	owner := u16(rw.store_index + 1)
	if !repair_add_ref(rw.ws, child.block, owner, rw.store_index, &rw.named, rw.result) {
		return wrong_block(rw.state, child.block) || damaged_under(rw.state, child.block) ? .Wrong : .Good
	}
	if level == 0 {
		// Data block: counted on first reference; checksum is verified on read.
		return .Good
	}
	numbers := [1]u64{child.block}
	node := &rw.state.object_nodes[level - 1]
	if !rw.reader.read(rw.reader, numbers[:], ([^]u8)(node)[:BLOCK_SIZE]) {
		return .Device
	}
	if check_of_block(rw.reader, child.block, ([^]u8)(node)[:BLOCK_SIZE]) != child.check || !block_tree.node_valid(node, level, base, size, rw.encrypted) {
		rw.result.wrong += 1
		wrong_block_set(rw.state, child.block)
		damaged_under_set(rw.state, child.block)
		return .Wrong
	}
	span := format.object_span(level - 1)
	damaged := false
	if level == 1 {
		for &item in node.children {
			if item.block == 0 {
				continue
			}
			if item.block < 2 || item.block >= rw.state.disk_size {
				rw.result.wrong += 1
				damaged = true
				continue
			}
			_ = repair_add_ref(rw.ws, item.block, owner, rw.store_index, &rw.named, rw.result)
			if rw.ws.overflow {
				return .Good
			}
		}
	} else {
		for place in 0 ..< format.OBJECT_FANOUT {
			item := node.children[place]
			if item.block == 0 {
				continue
			}
			one := repair_walk_object_child(rw, item, level - 1, base + u64(place) * span, size, true)
			if one == .Device {
				return .Device
			}
			if one == .Wrong {
				damaged = true
			}
			if rw.ws.overflow {
				return .Good
			}
		}
	}
	if damaged {
		damaged_under_set(rw.state, child.block)
		return .Wrong
	}
	return .Good
}

@(private = "file")
repair_walk_tree :: proc "contextless" (rw: ^Repair_Walk, root: format.Pointer, nesting: int) {
	if nesting > format.NESTING_LIMIT || root.block == 0 {
		return
	}
	one := &rw.state.walks[nesting]
	one.source = &rw.source.source
	one.shape = tree.TREE_SHAPE
	one.visit_node = repair_visit_node
	one.visit_record = repair_visit_entry
	one.data = rw
	one.encrypted = rw.encrypted
	one.nodes, one.records = 0, 0
	before := rw.nesting
	rw.nesting = nesting
	failure := tree.walk_tree(one, root)
	one.source = nil
	one.data = nil
	one.visit_node = nil
	one.visit_record = nil
	rw.nesting = before
	switch failure {
	case .Device:
		rw.device = true
	case .Wrong, .Damaged, .Full, .Write:
		rw.broken = true
	case .None:
	}
}

@(private = "file")
repair_visit_node :: proc "contextless" (one: ^tree.Walk, pointer: format.Pointer) -> bool {
	rw := (^Repair_Walk)(one.data)
	if pointer.block < 2 || pointer.block >= rw.state.disk_size {
		return true
	}
	owner := u16(rw.store_index + 1)
	if !repair_add_ref(rw.ws, pointer.block, owner, rw.store_index, &rw.named, rw.result) {
		return false
	}
	return !rw.ws.overflow
}

@(private = "file")
repair_visit_entry :: proc "contextless" (one: ^tree.Walk, _: []u8, value: []u8) {
	rw := (^Repair_Walk)(one.data)
	if rw.ws.overflow {
		return
	}
	state := rw.state
	owner := u16(rw.store_index + 1)
	entry := (^format.Entry)(raw_data(value))^
	queued := rw.in_removals && rw.nesting == 0
	if queued && entry.kind == u64(format.Entry_Kind.Release) {
		list_ptr := entry.pointer
		for lists := u64(0); list_ptr.block != 0 && lists < state.disk_size; lists += 1 {
			if list_ptr.block < 2 || list_ptr.block >= state.disk_size {
				return
			}
			_ = repair_add_ref(rw.ws, list_ptr.block, owner, rw.store_index, &rw.named, rw.result)
			if single(state, rw.reader, list_ptr, rw.result) != .Good {
				return
			}
			list := (^format.Release_List)(raw_data(scratch_block(state, 0)))^
			if !format.release_list_valid(&list) {
				return
			}
			for rel in list.states[:list.count] {
				if repair_walk_release(rw, rel.root, rel.size, rel.cursor) == .Device {
					rw.device = true
					one.failure = .Device
					return
				}
			}
			list_ptr = list.next
		}
		return
	}
	kind, kind_ok := format.entry_kind_of_word(entry.kind)
	if !kind_ok {
		return
	}
	switch kind {
	case .Object:
		if repair_walk_object_state(rw, entry.pointer, entry.size) == .Device {
			rw.device = true
			one.failure = .Device
			return
		}
		if entry.versions.block != 0 {
			_ = repair_add_ref(rw.ws, entry.versions.block, owner, rw.store_index, &rw.named, rw.result)
			if single(state, rw.reader, entry.versions, rw.result) == .Good {
				vi := (^format.Version_Index)(raw_data(scratch_block(state, 0)))^
				if vi.leaf_count <= format.VERSION_INDEX_CAPACITY {
					for leaf_ptr in vi.leaves[:vi.leaf_count] {
						_ = repair_add_ref(rw.ws, leaf_ptr.block, owner, rw.store_index, &rw.named, rw.result)
						if single(state, rw.reader, leaf_ptr, rw.result) == .Good {
							vl := (^format.Version_Leaf)(raw_data(scratch_block(state, 0)))^
							if vl.count > 0 && vl.count <= format.VERSION_LEAF_CAPACITY {
								for &ve in vl.entries[:vl.count] {
									if repair_walk_object_state(rw, ve.root, ve.size) == .Device {
										rw.device = true
										one.failure = .Device
										return
									}
								}
							}
						}
					}
				}
			}
		}
	case .Tree:
		if entry.pointer.block != 0 {
			repair_walk_tree(rw, entry.pointer, rw.nesting + 1)
			if rw.device {
				one.failure = .Device
			}
		}
	case .None, .Release:
	}
}

@(private = "file")
repair_commit_after :: proc "contextless" (commit: ^block_counts.Commit, number: u64) -> (count: u32, owner: u16) {
	ws := (^Repair_Workspace)(commit.data)
	return repair_block_count(ws, number)
}

@(private = "file")
repair_commit_take :: proc "contextless" (commit: ^block_counts.Commit) -> u64 {
	ws := (^Repair_Workspace)(commit.data)
	disk_size := ws.state.disk_size
	start := clamp(ws.next_free_block, 2, max(disk_size, 2))
	for pass in 0 ..< 2 {
		number := pass == 0 ? start : 2
		end := pass == 0 ? disk_size : start
		for ; number < end; number += 1 {
			// Avoid overwriting the previous top count directory block before
			// the new root is flushed so a mid-repair power loss leaves the
			// pre-repair state intact.
			if number == ws.state.root.counts.block {
				continue
			}
			count, _ := repair_block_count(ws, number)
			if count == 0 {
				dummy: Mount
				_ = repair_add_ref(ws, number, COUNT_TREE_OWNER, -1, nil, &dummy)
				if ws.overflow {
					return 0
				}
				block_counts.commit_leaf_add(commit, number)
				ws.next_free_block = number + 1
				return number
			}
		}
	}
	return 0
}

// offline_repair_build walks all live blocks reachable from state.root and
// stages a complete new Count_Tree in ws.commit. Caller writes
// result.staged_pages, flushes, writes the new Root (generation + 1,
// counts = result.counts_root, counts_complete = 1), flushes, reads back,
// and installs via block_counts.commit_install(&ws.commit, result.counts_root).
offline_repair_build :: proc "contextless" (state: ^State, reader: ^Block_Reader, ws: ^Repair_Workspace, mount_result: ^Mount) -> (res: Offline_Repair_Result) {
	ws.leaf_count = 0
	ws.next_free_block = 2
	ws.blocks_counted = 0
	ws.overflow = false
	ws.state = state
	intrinsics.mem_zero(raw_data(ws.leaf_slots), len(ws.leaf_slots) * size_of(i32))
	state.store_shared = {}

	pages := int(min(state.root.store_page_count, format.STORE_PAGE_CAPACITY))
	for page in 0 ..< pages {
		if state.store_page_damaged[page] {
			continue
		}
		_ = repair_add_ref(ws, state.root.store_pages[page].block, STORE_TABLE_OWNER, -1, nil, mount_result)
		if ws.overflow {
			return {status = .Full}
		}
	}

	for page in 0 ..< pages {
		if state.store_page_damaged[page] {
			continue
		}
		for &store, cell in state.store_pages[page].cells {
			if store.name[0] == 0 {
				continue
			}
			index := page * format.STORES_OF_A_PAGE + cell
			if state.store_damaged[index] {
				continue
			}
			rw := &ws.walk
			rw^ = Repair_Walk{
				ws          = ws,
				state       = state,
				reader      = reader,
				source      = reader_source(reader, state.disk_size),
				result      = mount_result,
				store_index = index,
				encrypted   = format.cell_uses_encrypted_layout(store.name),
			}
			_ = repair_add_ref(ws, store.store.block, u16(index + 1), index, &rw.named, mount_result)
			head := &state.store_heads[index]
			roots := [2]format.Pointer{head.tree, head.removals}
			for root_ptr, which in roots {
				rw.in_removals = which == 1
				repair_walk_tree(rw, root_ptr, 0)
				if rw.device {
					ws.walk = {}
					return {status = .Device}
				}
				if ws.overflow {
					ws.walk = {}
					return {status = .Full}
				}
			}
			state.store_recount[index] = rw.named
			if !rw.broken && rw.named != store.used {
				mount_result.stores_recounted += 1
				if state.store_damaged_objects[index] == 0 {
					mount_result.stores_with_wrong_count += 1
				}
			}
			ws.walk = {}
		}
	}

	// Build a fresh complete count tree from the counted leaves.
	old_root := state.counts.root
	state.counts.root = {}
	block_counts.counts_failure_clear(&state.counts)
	if !block_counts.commit_begin(&ws.commit, &state.counts, ws.staging, ws.staged_slots) {
		state.counts.root = old_root
		return {status = .Full}
	}
	ws.commit.after = repair_commit_after
	ws.commit.take = repair_commit_take
	ws.commit.release = nil
	ws.commit.data = ws

	for i in 0 ..< ws.leaf_count {
		block_counts.commit_leaf_add(&ws.commit, ws.leaves[i].first)
	}
	new_root, ok := block_counts.commit_finish(&ws.commit)
	if !ok {
		state.counts.root = old_root
		status := Offline_Repair_Status.Full
		if ws.commit.failure == .No_Block {
			status = .No_Block
		} else if ws.commit.failure == .Device {
			status = .Device
		}
		block_counts.commit_drop(&ws.commit)
		return {status = status}
	}
	return {
		status         = .Ok,
		counts_root    = new_root,
		staged_pages   = ws.commit.staging[:ws.commit.staged],
		leaves_rebuilt = u64(ws.leaf_count),
		blocks_counted = ws.blocks_counted,
	}
}
