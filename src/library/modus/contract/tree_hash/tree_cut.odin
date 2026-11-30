// The cut of one folder into the nodes of its tree, for a writer that
// gives the entries in their order: the one implementation of the rule
// "a tree of several nodes" (tree_hash.odin), which the storage service
// and the tool of the host both call, so a folder has one form and one
// hash whoever hashes it.
//
// The cut streams: a node of entries is written when one more entry comes,
// and the parts of the levels above wait on a pool. So a folder of any
// size needs one node of entries and one node of parts for each level.
package tree_hash

import "modus:contract/blake3"

// The size of the nodes of a folder. A folder has one form for one shape:
// the format gives FOLDER_SHAPE; a host test takes small nodes so that a
// folder of a few dozen entries reaches each path of the cut.
Folder_Shape :: struct {
	node_entries: int, // 2 ..= MAX_TREE_ENTRIES.
	part_fanout:  int, // 2 ..= PART_FANOUT.
}

FOLDER_SHAPE :: Folder_Shape{node_entries = MAX_TREE_ENTRIES, part_fanout = PART_FANOUT}

// folder_shape_valid says if a shape fits the bounds of the format.
folder_shape_valid :: proc "contextless" (shape: Folder_Shape) -> bool {
	return shape.node_entries >= 2 && shape.node_entries <= MAX_TREE_ENTRIES && shape.part_fanout >= 2 && shape.part_fanout <= PART_FANOUT
}

// The writer of one node: it encodes the entries (or the parts) of a node,
// keeps or hashes it, and gives its tree hash. A writer that fails keeps
// its own cause and answers false.
Node_Writer :: struct {
	data:  rawptr,
	write: proc "contextless" (data: rawptr, entries: []Tree_Entry) -> (hash: blake3.Hash, ok: bool),
}

// Why a cut stops.
Cut_Refusal :: enum u8 {
	None            = 0,
	Writer_Failed   = 1, // The writer of a node answered false: its cause is in the writer.
	Too_Many_Levels = 2, // More levels of parts than PART_LEVEL_LIMIT: more entries than the format holds.
	Pool_Full       = 3, // A pool of the caller has no room for one more entry or part.
}

// The pools that the folders of a walk share: the entries of the node in
// progress of each open folder, and the parts that wait on each level. A
// child folder takes its room above its parent and gives it back at its
// finish, so the pools grow with the depth, not with the size of a folder.
Cut_Pools :: struct {
	entries:   []Tree_Entry,
	entry_top: int,
	parts:     []Tree_Entry,
	part_top:  int,
}

// The cut of one open folder.
Cut_Folder :: struct {
	entry_start:  int,
	entry_count:  int,
	level_counts: [PART_LEVEL_LIMIT + 1]int, // The parts of this folder on each level, from 1, on the pool: the higher level deeper.
}

// cut_folder_start opens a folder at the top of the pools.
cut_folder_start :: proc "contextless" (pools: ^Cut_Pools) -> Cut_Folder {
	return {entry_start = pools.entry_top}
}

// part_of gives the part of a node: the first name under it, and its hash.
part_of :: proc "contextless" (first: ^Tree_Entry, hash: blake3.Hash) -> Tree_Entry {
	part := first^
	part.kind = .Part
	part.hash = hash
	return part
}

@(private = "file")
node_write :: proc "contextless" (writer: Node_Writer, entries: []Tree_Entry) -> (hash: blake3.Hash, refusal: Cut_Refusal) {
	written, ok := writer.write(writer.data, entries)
	if !ok {
		return {}, .Writer_Failed
	}
	return written, .None
}

// part_add adds a part to a level of a folder. A level that holds a whole
// node of parts already becomes that node first, whose part goes one level
// up: a node is whole only when one more comes, so a level of a whole node
// of parts at the end stays the last node of its level. The run of the
// level is on top of the pool: each level below it has just ended.
@(private = "file")
part_add :: proc "contextless" (pools: ^Cut_Pools, folder: ^Cut_Folder, shape: Folder_Shape, writer: Node_Writer, level: int, part: Tree_Entry) -> Cut_Refusal {
	if level > PART_LEVEL_LIMIT {
		return .Too_Many_Levels
	}
	if folder.level_counts[level] == shape.part_fanout {
		run := pools.parts[pools.part_top - shape.part_fanout:pools.part_top]
		hash, refusal := node_write(writer, run)
		if refusal != .None {
			return refusal
		}
		upper := part_of(&run[0], hash)
		pools.part_top -= shape.part_fanout
		folder.level_counts[level] = 0
		if upper_refusal := part_add(pools, folder, shape, writer, level + 1, upper); upper_refusal != .None {
			return upper_refusal
		}
	}
	if pools.part_top >= len(pools.parts) {
		return .Pool_Full
	}
	pools.parts[pools.part_top] = part
	pools.part_top += 1
	folder.level_counts[level] += 1
	return .None
}

// cut_entry_add adds the next entry of a folder, in the order of the
// names. A folder that holds a whole node of entries already writes that
// node first, as a part of level 1.
cut_entry_add :: proc "contextless" (pools: ^Cut_Pools, folder: ^Cut_Folder, shape: Folder_Shape, writer: Node_Writer, entry: Tree_Entry) -> Cut_Refusal {
	if folder.entry_count == shape.node_entries {
		node := pools.entries[folder.entry_start:][:folder.entry_count]
		hash, refusal := node_write(writer, node)
		if refusal != .None {
			return refusal
		}
		if part_refusal := part_add(pools, folder, shape, writer, 1, part_of(&node[0], hash)); part_refusal != .None {
			return part_refusal
		}
		folder.entry_count = 0
		pools.entry_top = folder.entry_start
	}
	if pools.entry_top >= len(pools.entries) {
		return .Pool_Full
	}
	pools.entries[pools.entry_top] = entry
	pools.entry_top += 1
	folder.entry_count += 1
	return .None
}

// cut_folder_finish writes the last nodes of a folder whose entries are
// all added, gives its tree hash, and gives its room on the pools back:
// one node when it never held more than a node, else the last node of
// each level, up to the root of parts.
cut_folder_finish :: proc "contextless" (pools: ^Cut_Pools, folder: ^Cut_Folder, shape: Folder_Shape, writer: Node_Writer) -> (hash: blake3.Hash, refusal: Cut_Refusal) {
	node := pools.entries[folder.entry_start:][:folder.entry_count]
	hash = node_write(writer, node) or_return
	pools.entry_top = folder.entry_start
	if folder.level_counts[1] == 0 {
		return hash, .None
	}
	// A folder of several nodes: its last node of entries holds at least
	// one entry, since a node is written only when one more entry comes.
	part_add(pools, folder, shape, writer, 1, part_of(&node[0], hash)) or_return
	for level in 1 ..= PART_LEVEL_LIMIT {
		count := folder.level_counts[level]
		higher := false
		for above in level + 1 ..= PART_LEVEL_LIMIT {
			higher ||= folder.level_counts[above] != 0
		}
		run := pools.parts[pools.part_top - count:pools.part_top]
		hash = node_write(writer, run) or_return
		upper := part_of(&run[0], hash)
		pools.part_top -= count
		folder.level_counts[level] = 0
		if !higher {
			// The root of parts: it holds at least two, the whole node
			// before and the last one.
			return hash, .None
		}
		part_add(pools, folder, shape, writer, level + 1, upper) or_return
	}
	return {}, .Too_Many_Levels
}
