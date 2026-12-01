// The B+ tree of one tree of a store (src/library/modus/contract/store, docs/STORAGE.md):
// search, insert, replace, remove, and the walk in the order of the names,
// with copy on write. Pure code: no kernel operation, no allocation.
// The storage service, the open of a disk and the modus tool use it; the
// blocks come from a Source that the caller gives, and a commit writes the
// changed nodes through a Writer.
//
// A change never writes over a node that the disk has: the first change of
// a node in a commit copies it into a slot of the Pool (it becomes dirty),
// and each node above it becomes dirty too, so that its parent can name
// the copy. A parent names a dirty node with a reference to its slot: a
// Pointer with no block. A node or a root of the disk in that form is
// damage, so each reference is one that this package made. finish writes
// the dirty nodes, the children before their parent, and gives the new
// root. The blocks that the tree
// stops naming are in Pool.released: the caller frees them with its
// commit, or forgets them when it drops the commit.
//
// One Work is one tree; the trees of one commit share one Pool. A tree
// inside a tree is the Pointer in an entry: the caller finishes the inner
// tree first, and puts its new root in the entry of the outer one.
//
// The parts:
//
// - `Work`, `Pool`, `Shape`: one tree of a commit, and the slots of its
//   nodes.
// - `get`, `first_from`: the reads.
// - `put`, `remove`, `finish`: the changes and the commit.
// - `Walk`, `walk_tree`: the walk of a whole tree, for the open of a disk.
// - `Source`, `Writer`: the blocks, from the caller.
//
// ```odin
// work := storage_tree.Work{pool = &pool, source = &source, shape = storage_tree.TREE_SHAPE, root = store_block.tree}
// existed := storage_tree.put(&work, key[:], entry_bytes[:], replace = true)
// root := storage_tree.finish(&work, &writer)
// ```
//
// See [tree](term:tree) and (docs/STORAGE.md).
package storage_tree

import format "modus:contract/store"

// The names of the format of the disk that this package uses.
BLOCK_SIZE :: format.BLOCK_SIZE
HEADER_SIZE :: format.TREE_HEADER_SIZE
DEPTH_LIMIT :: format.TREE_DEPTH_LIMIT
Block :: [BLOCK_SIZE]u8 // One block of the disk: one node.
Pointer :: format.Pointer

// The size of the keys and of the values of a tree. The disk has one
// shape; the host tests use it too.
Shape :: struct {
	key_size:        int, // The bytes of a key.
	value_size:      int, // The bytes of the value of a leaf record.
	leaf_capacity:   int, // The records of a leaf.
	branch_capacity: int, // The records of a branch.
}

TREE_SHAPE :: Shape{size_of(format.Entry_Name), size_of(format.Entry), format.LEAF_CAPACITY, format.BRANCH_CAPACITY} // The shape of the trees of the disk.
KEY_SIZE_LIMIT :: size_of(format.Entry_Name) // The largest key of a shape: the walk keeps the last key in this many bytes.

// What a read of a block gave.
Read :: enum {
	Good, // The block has the check of its Pointer.
	Wrong, // The block does not have the check of its Pointer, or the Pointer names no block of the disk.
	Device, // The device reported an error.
}

// The source of the nodes: it reads one block and compares it with the
// check of its Pointer.
Source :: struct {
	read: proc "contextless" (source: ^Source, pointer: Pointer, into: ^Block) -> Read, // Reads the block of `pointer` into `into`, and checks it.
	data: rawptr, // The state of the caller, for `read`.
}

// The writer of a commit: it writes one block to a free block and gives
// its Pointer, or a Pointer with no block when it cannot.
Writer :: struct {
	write: proc "contextless" (writer: ^Writer, bytes: ^Block) -> Pointer, // Writes the block to a free block of the disk.
	data:  rawptr, // The state of the caller, for `write`.
}

// Why an operation on a tree failed. The first failure of a commit stays in
// its pool, and each later operation does nothing (`failed`).
Failure :: enum {
	None, // No failure.
	Device, // A read failed on the device.
	Wrong, // A node has a wrong check: `failed_block` names it.
	Damaged, // A node breaks a rule of the format (its kind, its level, its count, the block of each child, the order of its keys): `failed_block` names it, or is 0 when the damage is a root or a reference with no node.
	Full, // The pool has no free slot, or a tree would pass DEPTH_LIMIT levels.
	Write, // The writer gave no block.
}

// What a slot of the pool holds.
Slot_State :: enum u8 {
	Free, // Nothing: the slot can take a node.
	Clean, // A copy of a node of the disk, for reading.
	Dirty, // A node that the commit writes.
}

// One node in the pool.
Slot :: struct {
	bytes:    Block, // The bytes of the node.
	original: Pointer, // The node of the disk that it copies. No block: a new node.
	state:    Slot_State, // Free, clean or dirty.
}

// The slots of the nodes of one commit, for the trees of one store. A
// commit of one change needs about 2 * DEPTH_LIMIT slots; the largest step
// of the service, a part of a remove of 64 entries, about 200.
POOL_CAPACITY :: 512

// The nodes of one commit, for all the trees that it changes: about 2 MiB,
// which the caller keeps.
Pool :: struct {
	slots:          [POOL_CAPACITY]Slot, // The nodes read or changed by the commit.
	released:       [POOL_CAPACITY]Pointer, // Nodes of the disk that the trees stop naming.
	released_count: int, // The entries of `released` in use.
	written:        int, // The nodes that finish wrote.
	failure:        Failure, // The first failure of the commit.
	failed_block:   u64, // The block that the failure names, or 0.
}

// One tree of a commit: its shape and its root, a Pointer of the disk or a
// reference to a dirty slot. A root with no block and a check of 0: the
// tree is empty.
//
// The caller gives a root that it read from the disk, and a damaged disk
// can hold a Pointer with no block and any check, which has the form of a
// reference. So the form of the root does not say what it names: only
// root_is_reference does, and this package alone sets it.
Work :: struct {
	pool:              ^Pool, // The slots of the commit.
	source:            ^Source, // Where the nodes of the disk come from.
	shape:             Shape, // The sizes of the records: TREE_SHAPE for the disk.
	root:              Pointer, // The root of the tree: of the disk, or a reference to a dirty slot.
	root_is_reference: bool, // The root is a reference that this package made. False: the root is a Pointer of the disk.
}

// pool_reset frees each slot of a pool, for a new commit: the released
// blocks, the count of written nodes and the failure go back to zero. The
// dirty nodes of a commit that was dropped are forgotten.
pool_reset :: proc "contextless" (pool: ^Pool) {
	for &slot in pool.slots {
		slot.state = .Free
	}
	pool.released_count = 0
	pool.written = 0
	pool.failure = .None
	pool.failed_block = 0
}

// pool_trim frees the clean slots: no parent names one by its slot, so
// each operation can read its nodes again.
pool_trim :: proc "contextless" (pool: ^Pool) {
	for &slot in pool.slots {
		if slot.state == .Clean {
			slot.state = .Free
		}
	}
}

// failed says if an operation of the commit of a tree failed: its pool
// keeps the failure.
failed :: proc "contextless" (work: ^Work) -> bool {
	return work.pool.failure != .None
}

// fail records the first failure of a commit, and the block that it names.
// A later failure does not replace it.
fail :: proc "contextless" (work: ^Work, failure: Failure, block: u64 = 0) {
	if work.pool.failure == .None {
		work.pool.failure = failure
		work.pool.failed_block = block
	}
}

// ---------------------------------------------------------------------
// The layout of a node.

// header gives the header of a node.
header :: #force_inline proc "contextless" (bytes: ^Block) -> ^format.Tree_Header {
	return (^format.Tree_Header)(bytes)
}

// record_size gives the bytes of a record of a node: the key and the value
// for a leaf (level 0), the key and a Pointer for a branch.
record_size :: #force_inline proc "contextless" (shape: Shape, level: u32) -> int {
	return shape.key_size + (level == 0 ? shape.value_size : size_of(Pointer))
}

// capacity_of gives the records that a node of a level holds.
capacity_of :: #force_inline proc "contextless" (shape: Shape, level: u32) -> int {
	return level == 0 ? shape.leaf_capacity : shape.branch_capacity
}

// record_at gives the bytes of the record n of a node.
record_at :: #force_inline proc "contextless" (bytes: ^Block, shape: Shape, index: int) -> []u8 {
	size := record_size(shape, header(bytes).level)
	return bytes[HEADER_SIZE + index * size:][:size]
}

// key_at gives the key of the record n of a node.
key_at :: #force_inline proc "contextless" (bytes: ^Block, shape: Shape, index: int) -> []u8 {
	return record_at(bytes, shape, index)[:shape.key_size]
}

// value_at gives the value of the record n of a leaf.
value_at :: #force_inline proc "contextless" (bytes: ^Block, shape: Shape, index: int) -> []u8 {
	return record_at(bytes, shape, index)[shape.key_size:]
}

// child_at gives the Pointer of the child n of a branch. A record has a
// size that is a multiple of 8, and starts after a header of 32 bytes: the
// Pointer is aligned.
child_at :: #force_inline proc "contextless" (bytes: ^Block, shape: Shape, index: int) -> ^Pointer {
	return (^Pointer)(raw_data(record_at(bytes, shape, index)[shape.key_size:]))
}

// compare orders two keys byte by byte: -1, 0 or 1.
compare :: proc "contextless" (a, b: []u8) -> int {
	for index in 0 ..< min(len(a), len(b)) {
		if a[index] != b[index] {
			return a[index] < b[index] ? -1 : 1
		}
	}
	return len(a) < len(b) ? -1 : len(a) > len(b) ? 1 : 0
}

// copy_bytes copies bytes, the shorter of the two lengths.
copy_bytes :: #force_inline proc "contextless" (to, from: []u8) {
	copy(to, from)
}

// node_valid checks the rules of the format for a node: its kind, its
// level, its count, the block of each child, and the order of its keys.
// When `encrypted` is true (keyless walk of an encrypted store), key bytes
// are ciphertext so key-order checking is skipped.
node_valid :: proc "contextless" (bytes: ^Block, shape: Shape, encrypted := false) -> bool {
	head := header(bytes)
	if head.kind != u32(format.Block_Kind.Tree_Node) || head.level >= DEPTH_LIMIT || head.count == 0 || int(head.count) > capacity_of(shape, head.level) {
		return false
	}
	// A node of the disk names its children by their blocks. A child with
	// no block has the form of a reference to a slot of the pool: the
	// commit would take its check for the number of a slot, and read or
	// write a node that this tree does not own.
	if head.level > 0 {
		for index in 0 ..< int(head.count) {
			if child_at(bytes, shape, index).block == 0 {
				return false
			}
		}
	}
	if encrypted {
		return true
	}
	// In a branch, the key of the record 0 is a bound that the search never
	// reads, and it can be stale: a smaller key that went into the child 0
	// splits it, and the new separator at the record 1 is then smaller than
	// the key of the record 0. So the order of a branch starts at the
	// record 1; the order of a leaf at the record 0.
	first := head.level == 0 ? 1 : 2
	for index in first ..< int(head.count) {
		if compare(key_at(bytes, shape, index - 1), key_at(bytes, shape, index)) >= 0 {
			return false
		}
	}
	return true
}

// ---------------------------------------------------------------------
// Slots.

// reference gives the Pointer that names a dirty slot: no block, and the
// number of the slot plus 1 in the check.
reference :: #force_inline proc "contextless" (slot: int) -> Pointer {
	return {block = 0, check = u64(slot) + 1}
}

// is_reference says if a Pointer names a slot of the pool, not a block.
is_reference :: #force_inline proc "contextless" (pointer: Pointer) -> bool {
	return pointer.block == 0 && pointer.check != 0
}

// is_empty says if a Pointer names no node: an empty tree.
is_empty :: #force_inline proc "contextless" (pointer: Pointer) -> bool {
	return pointer.block == 0 && pointer.check == 0
}

// slot_of_reference gives the slot that a reference names, or -1 with the
// failure Damaged when it names no dirty slot of the pool. node_valid and
// root_is_reference keep the Pointers of the disk out, so each reference
// here is one that this package made; the check is the one place where a
// reference becomes an index, so that a broken rule gives a refusal and
// not a bounds fault. The check is compared as a u64 before it becomes an
// index, as a value above 2^63 would give a negative index.
slot_of_reference :: proc "contextless" (work: ^Work, pointer: Pointer) -> int {
	if !is_reference(pointer) || pointer.check > POOL_CAPACITY {
		fail(work, .Damaged)
		return -1
	}
	index := int(pointer.check - 1)
	if work.pool.slots[index].state != .Dirty {
		fail(work, .Damaged)
		return -1
	}
	return index
}

// slot_take gives a free slot of the pool, or -1 with the failure Full.
slot_take :: proc "contextless" (work: ^Work) -> int {
	for &slot, index in work.pool.slots {
		if slot.state == .Free {
			return index
		}
	}
	fail(work, .Full)
	return -1
}

// load gives the slot of a node that a parent or a root names, or -1. A
// node read from the disk is checked against the format: `level` is the
// level that its parent expects (-1 for a root).
load :: proc "contextless" (work: ^Work, pointer: Pointer, level: int) -> int {
	if failed(work) {
		return -1
	}
	if is_reference(pointer) {
		return slot_of_reference(work, pointer)
	}
	index := slot_take(work)
	if index < 0 {
		return -1
	}
	slot := &work.pool.slots[index]
	switch work.source.read(work.source, pointer, &slot.bytes) {
	case .Device:
		fail(work, .Device, pointer.block)
		return -1
	case .Wrong:
		fail(work, .Wrong, pointer.block)
		return -1
	case .Good:
	}
	if !node_valid(&slot.bytes, work.shape) || level >= 0 && int(header(&slot.bytes).level) != level {
		fail(work, .Damaged, pointer.block)
		return -1
	}
	slot.original = pointer
	slot.state = .Clean
	return index
}

// dirty makes a slot a node that the commit writes: the node of the disk
// that it copies is released.
dirty :: proc "contextless" (work: ^Work, index: int) {
	slot := &work.pool.slots[index]
	if slot.state == .Dirty {
		return
	}
	if slot.original.block != 0 {
		// A merge frees a dirty slot for a later node, so the released
		// blocks of one commit can pass the slots of the pool.
		if work.pool.released_count >= len(work.pool.released) {
			fail(work, .Full)
			return
		}
		work.pool.released[work.pool.released_count] = slot.original
		work.pool.released_count += 1
	}
	slot.original = {}
	slot.state = .Dirty
}

// slot_new gives a new dirty node of a level, with no record.
slot_new :: proc "contextless" (work: ^Work, level: u32) -> int {
	index := slot_take(work)
	if index < 0 {
		return -1
	}
	slot := &work.pool.slots[index]
	slot.bytes = {}
	slot.original = {}
	slot.state = .Dirty
	head := header(&slot.bytes)
	head.level = level
	head.kind = u32(format.Block_Kind.Tree_Node)
	return index
}

// slot_free drops a dirty node that a merge emptied: its node of the disk
// was released when it became dirty.
slot_free :: proc "contextless" (work: ^Work, index: int) {
	work.pool.slots[index].state = .Free
}

// bytes_of gives the bytes of the node in a slot.
bytes_of :: #force_inline proc "contextless" (work: ^Work, index: int) -> ^Block {
	return &work.pool.slots[index].bytes
}

// ---------------------------------------------------------------------
// The path from the root to a leaf.

Path :: struct {
	slots:     [DEPTH_LIMIT]int, // slots[0]: the root.
	positions: [DEPTH_LIMIT]int, // In a branch: the child taken. In the leaf: the place of the key.
	depth:     int, // The count of nodes; the leaf is slots[depth - 1].
	found:     bool, // The leaf has the key at its place.
}

// branch_position gives the child of a branch to take for a key: the last
// record whose key is at most the key, and the record 0 when none is.
branch_position :: proc "contextless" (bytes: ^Block, shape: Shape, key: []u8) -> int {
	low, high := 1, int(header(bytes).count) // The answer is in [low - 1, high - 1].
	for low < high {
		middle := (low + high) / 2
		if compare(key_at(bytes, shape, middle), key) <= 0 {
			low = middle + 1
		} else {
			high = middle
		}
	}
	return low - 1
}

// leaf_position gives the place of the first record whose key is at least
// the key, and if that key is the key.
leaf_position :: proc "contextless" (bytes: ^Block, shape: Shape, key: []u8) -> (position: int, found: bool) {
	low, high := 0, int(header(bytes).count)
	for low < high {
		middle := (low + high) / 2
		if compare(key_at(bytes, shape, middle), key) < 0 {
			low = middle + 1
		} else {
			high = middle
		}
	}
	return low, low < int(header(bytes).count) && compare(key_at(bytes, shape, low), key) == 0
}

// root_of_disk_valid refuses, with the failure Damaged, a root of the disk
// that has no block and a check: it has the form of a reference, and
// names no node of the disk.
root_of_disk_valid :: proc "contextless" (work: ^Work) -> bool {
	if !work.root_is_reference && is_reference(work.root) {
		fail(work, .Damaged)
		return false
	}
	return true
}

// descend finds the leaf of a key. ok is false for an empty tree or a
// failure.
descend :: proc "contextless" (work: ^Work, key: []u8) -> (path: Path, ok: bool) {
	if is_empty(work.root) {
		return path, false
	}
	if !root_of_disk_valid(work) {
		return path, false
	}
	index := load(work, work.root, -1)
	for index >= 0 {
		if path.depth >= DEPTH_LIMIT {
			fail(work, .Damaged)
			return path, false
		}
		path.slots[path.depth] = index
		bytes := bytes_of(work, index)
		level := header(bytes).level
		if level == 0 {
			path.positions[path.depth], path.found = leaf_position(bytes, work.shape, key)
			path.depth += 1
			return path, true
		}
		position := branch_position(bytes, work.shape, key)
		path.positions[path.depth] = position
		path.depth += 1
		index = load(work, child_at(bytes, work.shape, position)^, int(level) - 1)
	}
	return path, false
}

// path_dirty makes each node of a path dirty, the root first, and makes
// each parent name its child by its slot.
path_dirty :: proc "contextless" (work: ^Work, path: ^Path) {
	for depth in 0 ..< path.depth {
		dirty(work, path.slots[depth])
		// A reference names a dirty slot only: after a failed dirty, the
		// slot stays clean and no parent may name it.
		if failed(work) {
			return
		}
		if depth == 0 {
			work.root = reference(path.slots[0])
			work.root_is_reference = true
		} else {
			parent := bytes_of(work, path.slots[depth - 1])
			child_at(parent, work.shape, path.positions[depth - 1])^ = reference(path.slots[depth])
		}
	}
}

// ---------------------------------------------------------------------
// Reads.

// get copies the value of a key into `value`. found is false when the tree
// does not have the key, or on a failure (see failed).
get :: proc "contextless" (work: ^Work, key: []u8, value: []u8) -> (found: bool) {
	pool_trim(work.pool)
	path, ok := descend(work, key)
	if !ok || !path.found {
		return false
	}
	leaf := bytes_of(work, path.slots[path.depth - 1])
	copy_bytes(value, value_at(leaf, work.shape, path.positions[path.depth - 1]))
	return true
}

// first_from copies the first record whose key is at least `key` (after
// `key` when `after`) into key_out and value_out. found is false at the
// end of the tree, or on a failure.
first_from :: proc "contextless" (work: ^Work, key: []u8, after: bool, key_out: []u8, value_out: []u8) -> (found: bool) {
	pool_trim(work.pool)
	path, ok := descend(work, key)
	if !ok {
		return false
	}
	leaf := bytes_of(work, path.slots[path.depth - 1])
	position := path.positions[path.depth - 1]
	if after && path.found {
		position += 1
	}
	if position < int(header(leaf).count) {
		copy_bytes(key_out, key_at(leaf, work.shape, position))
		copy_bytes(value_out, value_at(leaf, work.shape, position))
		return true
	}
	// The next leaf: up to the first branch with a child after the one
	// taken, then down its leftmost children.
	for depth := path.depth - 2; depth >= 0; depth -= 1 {
		branch := bytes_of(work, path.slots[depth])
		next := path.positions[depth] + 1
		if next >= int(header(branch).count) {
			continue
		}
		level := int(header(branch).level)
		index := load(work, child_at(branch, work.shape, next)^, level - 1)
		for index >= 0 && header(bytes_of(work, index)).level != 0 {
			node := bytes_of(work, index)
			index = load(work, child_at(node, work.shape, 0)^, int(header(node).level) - 1)
		}
		if index < 0 {
			return false
		}
		node := bytes_of(work, index)
		copy_bytes(key_out, key_at(node, work.shape, 0))
		copy_bytes(value_out, value_at(node, work.shape, 0))
		return true
	}
	return false
}

// ---------------------------------------------------------------------
// Changes.

// record_insert puts a record at a place of a node that has room.
record_insert :: proc "contextless" (bytes: ^Block, shape: Shape, position: int, key: []u8, payload: []u8) {
	head := header(bytes)
	size := record_size(shape, head.level)
	count := int(head.count)
	start := HEADER_SIZE + position * size
	copy(bytes[start + size:HEADER_SIZE + (count + 1) * size], bytes[start:HEADER_SIZE + count * size])
	copy(bytes[start:][:shape.key_size], key)
	copy(bytes[start + shape.key_size:][:size - shape.key_size], payload)
	head.count += 1
}

// record_remove removes the record at a place, and clears the last place.
record_remove :: proc "contextless" (bytes: ^Block, shape: Shape, position: int) {
	head := header(bytes)
	size := record_size(shape, head.level)
	count := int(head.count)
	start := HEADER_SIZE + position * size
	copy(bytes[start:HEADER_SIZE + (count - 1) * size], bytes[start + size:HEADER_SIZE + count * size])
	for &byte in bytes[HEADER_SIZE + (count - 1) * size:][:size] {
		byte = 0
	}
	head.count -= 1
}

// records_move moves `count` records of `from`, from its place `first`, to
// the place `at` of `to`, which has room; the records of `to` from `at`
// move after them. Both nodes have one level.
records_move :: proc "contextless" (to: ^Block, at: int, from: ^Block, first: int, count: int, shape: Shape) {
	if count == 0 {
		return
	}
	size := record_size(shape, header(to).level)
	to_count := int(header(to).count)
	from_count := int(header(from).count)
	copy(to[HEADER_SIZE + (at + count) * size:HEADER_SIZE + (to_count + count) * size], to[HEADER_SIZE + at * size:HEADER_SIZE + to_count * size])
	copy(to[HEADER_SIZE + at * size:][:count * size], from[HEADER_SIZE + first * size:][:count * size])
	header(to).count += u32(count)
	copy(from[HEADER_SIZE + first * size:HEADER_SIZE + (from_count - count) * size], from[HEADER_SIZE + (first + count) * size:HEADER_SIZE + from_count * size])
	for &byte in from[HEADER_SIZE + (from_count - count) * size:][:count * size] {
		byte = 0
	}
	header(from).count -= u32(count)
}

// node_insert puts a record at a place of the node at `depth` of a dirty
// path; a full node splits, and its new right half goes into its parent.
node_insert :: proc "contextless" (work: ^Work, path: ^Path, depth: int, position: int, key: []u8, payload: []u8) {
	shape := work.shape
	index := path.slots[depth]
	bytes := bytes_of(work, index)
	level := header(bytes).level
	if int(header(bytes).count) < capacity_of(shape, level) {
		record_insert(bytes, shape, position, key, payload)
		return
	}
	if depth == 0 && int(level) + 1 >= DEPTH_LIMIT {
		fail(work, .Full)
		return
	}
	right := slot_new(work, level)
	if right < 0 {
		return
	}
	right_bytes := bytes_of(work, right)
	count := int(header(bytes).count)
	half := count / 2
	records_move(right_bytes, 0, bytes, half, count - half, shape)
	if position <= half {
		record_insert(bytes, shape, position, key, payload)
	} else {
		record_insert(right_bytes, shape, position - half, key, payload)
	}
	separator: [KEY_SIZE_LIMIT]u8
	copy(separator[:], key_at(right_bytes, shape, 0))
	pointer := reference(right)
	pointer_bytes := ([^]u8)(&pointer)[:size_of(Pointer)]
	if depth == 0 {
		// A new root above the two halves.
		root := slot_new(work, level + 1)
		if root < 0 {
			return
		}
		root_bytes := bytes_of(work, root)
		left := reference(index)
		record_insert(root_bytes, shape, 0, key_at(bytes, shape, 0), ([^]u8)(&left)[:size_of(Pointer)])
		record_insert(root_bytes, shape, 1, separator[:shape.key_size], pointer_bytes)
		work.root = reference(root)
		work.root_is_reference = true
		return
	}
	node_insert(work, path, depth - 1, path.positions[depth - 1] + 1, separator[:shape.key_size], pointer_bytes)
}

// put writes a record: a new key, or a new value for a key that the tree
// has (only when `replace`). existed says if the tree had the key; a key
// that exists with no `replace` changes nothing.
put :: proc "contextless" (work: ^Work, key: []u8, value: []u8, replace: bool) -> (existed: bool) {
	pool_trim(work.pool)
	if failed(work) {
		return false
	}
	if is_empty(work.root) {
		leaf := slot_new(work, 0)
		if leaf < 0 {
			return false
		}
		record_insert(bytes_of(work, leaf), work.shape, 0, key, value)
		work.root = reference(leaf)
		work.root_is_reference = true
		return false
	}
	path, ok := descend(work, key)
	if !ok {
		return false
	}
	if path.found && !replace {
		return true
	}
	path_dirty(work, &path)
	if failed(work) {
		return false
	}
	leaf := bytes_of(work, path.slots[path.depth - 1])
	position := path.positions[path.depth - 1]
	if path.found {
		copy_bytes(value_at(leaf, work.shape, position), value)
		return true
	}
	node_insert(work, &path, path.depth - 1, position, key, value)
	return false
}

// remove removes a key. existed says if the tree had it.
remove :: proc "contextless" (work: ^Work, key: []u8) -> (existed: bool) {
	pool_trim(work.pool)
	path, ok := descend(work, key)
	if !ok || !path.found {
		return false
	}
	path_dirty(work, &path)
	if failed(work) {
		return false
	}
	leaf := bytes_of(work, path.slots[path.depth - 1])
	record_remove(leaf, work.shape, path.positions[path.depth - 1])
	rebalance(work, &path, path.depth - 1)
	return true
}

// The least count of a node that does not take records from a sibling. A
// third of the capacity: a merge of two nodes at this count leaves room
// for a third of a node of inserts before the next split.
minimum_count :: proc "contextless" (shape: Shape, level: u32) -> int {
	return max(capacity_of(shape, level) / 3, 1)
}

// rebalance repairs the node at `depth` of a dirty path after a remove: a
// root branch of one child gives its place to the child; an empty root
// leaf empties the tree; a node under its minimum takes records from a
// sibling, or merges with it.
rebalance :: proc "contextless" (work: ^Work, path: ^Path, depth: int) {
	if failed(work) {
		return
	}
	shape := work.shape
	index := path.slots[depth]
	bytes := bytes_of(work, index)
	level := header(bytes).level
	count := int(header(bytes).count)
	if depth == 0 {
		if count == 0 {
			slot_free(work, index)
			work.root = {}
			work.root_is_reference = false
		} else if level > 0 && count == 1 {
			// The child is a block that node_valid checked when the root came
			// from the disk, or a reference that a change of this commit made.
			work.root = child_at(bytes, shape, 0)^
			work.root_is_reference = is_reference(work.root)
			slot_free(work, index)
		}
		return
	}
	if count >= minimum_count(shape, level) {
		return
	}
	parent_index := path.slots[depth - 1]
	parent := bytes_of(work, parent_index)
	position := path.positions[depth - 1]
	// The pair: the node and its right sibling, or its left sibling and the
	// node when it is the last child.
	left_position := position
	if position + 1 >= int(header(parent).count) {
		left_position = position - 1
	}
	if left_position < 0 {
		// A branch with one child that is not the root: the format does not
		// make one (a merge leaves at least one record in a branch that is
		// not the root, and a root of one child gives its place).
		if count == 0 {
			fail(work, .Damaged)
		}
		return
	}
	left := load(work, child_at(parent, shape, left_position)^, int(level))
	right := load(work, child_at(parent, shape, left_position + 1)^, int(level))
	if left < 0 || right < 0 {
		return
	}
	dirty(work, left)
	dirty(work, right)
	child_at(parent, shape, left_position)^ = reference(left)
	child_at(parent, shape, left_position + 1)^ = reference(right)
	left_bytes := bytes_of(work, left)
	right_bytes := bytes_of(work, right)
	// In a branch, the key of the record 0 of the right node becomes the
	// key of the parent for it: the exact bound, before records move past it.
	if level > 0 {
		copy(key_at(right_bytes, shape, 0), key_at(parent, shape, left_position + 1))
	}
	left_count := int(header(left_bytes).count)
	right_count := int(header(right_bytes).count)
	if left_count + right_count <= capacity_of(shape, level) {
		records_move(left_bytes, left_count, right_bytes, 0, right_count, shape)
		slot_free(work, right)
		record_remove(parent, shape, left_position + 1)
		rebalance(work, path, depth - 1)
		return
	}
	// Records move from the larger node to the smaller one, until each has
	// half of them.
	total := left_count + right_count
	if left_count < right_count {
		records_move(left_bytes, left_count, right_bytes, 0, total / 2 - left_count, shape)
	} else {
		records_move(right_bytes, 0, left_bytes, total - total / 2, left_count - (total - total / 2), shape)
	}
	copy(key_at(parent, shape, left_position + 1), key_at(right_bytes, shape, 0))
}

// ---------------------------------------------------------------------
// The commit.

// finish writes the dirty nodes of a tree, each child before its parent,
// and gives the Pointer of the root on the disk. The root is unchanged
// when no node of the tree is dirty. On a failure, the blocks that it
// wrote before stay in the writer: only the caller, which drops the
// commit, makes sure that the disk keeps none of them.
finish :: proc "contextless" (work: ^Work, writer: ^Writer) -> Pointer {
	if failed(work) {
		return work.root
	}
	if !work.root_is_reference {
		// No node of the tree is dirty; a root of the disk in the form of a
		// reference is still damage, which the commit must not write back.
		_ = root_of_disk_valid(work)
		return work.root
	}
	write_node :: proc "contextless" (work: ^Work, writer: ^Writer, index: int, depth: int) -> Pointer {
		if depth >= DEPTH_LIMIT {
			fail(work, .Damaged)
			return {}
		}
		bytes := bytes_of(work, index)
		if header(bytes).level > 0 {
			for child in 0 ..< int(header(bytes).count) {
				pointer := child_at(bytes, work.shape, child)
				if is_reference(pointer^) {
					child_index := slot_of_reference(work, pointer^)
					if child_index < 0 {
						return {}
					}
					pointer^ = write_node(work, writer, child_index, depth + 1)
					if failed(work) {
						return {}
					}
				}
			}
		}
		written := writer.write(writer, bytes)
		if written.block == 0 {
			fail(work, .Write)
			return {}
		}
		work.pool.written += 1
		return written
	}
	root_index := slot_of_reference(work, work.root)
	if root_index < 0 {
		return work.root
	}
	root := write_node(work, writer, root_index, 0)
	if !failed(work) {
		work.root = root
		work.root_is_reference = false
	}
	return work.root
}

// ---------------------------------------------------------------------
// The walk of a whole tree, for the open of a disk: each node one time,
// in the order of the keys. visit_node is called for each node with its
// Pointer before its records are read; visit_record for each record of
// each leaf. A node that visit_node refuses is not read.

Walk :: struct {
	source:       ^Source, // Where the nodes come from.
	shape:        Shape, // The sizes of the records.
	stack:        [DEPTH_LIMIT]Block, // One node of each level of the path.
	visit_node:   proc "contextless" (walk: ^Walk, pointer: Pointer) -> bool,
	visit_record: proc "contextless" (walk: ^Walk, key: []u8, value: []u8),
	data:         rawptr, // The state of the caller, for the two visits.
	failure:      Failure, // Why the walk stopped. None: it saw the whole tree.
	failed_block: u64, // The block that the failure names.
	nodes:        u64, // The nodes that the walk read.
	records:      u64, // The records of the leaves that it saw.
	// The last key that the walk saw: the keys of the whole tree are in
	// order, each one once, else the tree is damaged.
	last_key:     [KEY_SIZE_LIMIT]u8,
	has_last:     bool,
	encrypted:    bool, // True for keyless walk of an encrypted store: keys are ciphertext.
}

// walk_tree walks the tree of a root: each node once, in the order of the
// keys, with the two visits of the walk. An empty tree is no failure.
walk_tree :: proc "contextless" (walk: ^Walk, root: Pointer) -> Failure {
	walk.failure = .None
	walk.has_last = false
	if is_reference(root) {
		// A root with no block and a check names no node: the commits refuse
		// it (root_of_disk_valid), so the walk of the open refuses it too.
		walk.failure, walk.failed_block = .Damaged, 0
		return walk.failure
	}
	if root.block == 0 {
		return .None
	}
	walk_node(walk, root, 0, -1)
	return walk.failure
}

@(private)
walk_node :: proc "contextless" (walk: ^Walk, pointer: Pointer, depth: int, level: int) {
	if walk.failure != .None {
		return
	}
	if depth >= DEPTH_LIMIT {
		walk.failure, walk.failed_block = .Damaged, pointer.block
		return
	}
	if walk.visit_node != nil && !walk.visit_node(walk, pointer) {
		return
	}
	bytes := &walk.stack[depth]
	switch walk.source.read(walk.source, pointer, bytes) {
	case .Device:
		walk.failure, walk.failed_block = .Device, pointer.block
		return
	case .Wrong:
		walk.failure, walk.failed_block = .Wrong, pointer.block
		return
	case .Good:
	}
	if !node_valid(bytes, walk.shape, walk.encrypted) || level >= 0 && int(header(bytes).level) != level {
		walk.failure, walk.failed_block = .Damaged, pointer.block
		return
	}
	walk.nodes += 1
	head := header(bytes)
	for index in 0 ..< int(head.count) {
		if head.level == 0 {
			key := key_at(bytes, walk.shape, index)
			if !walk.encrypted {
				if walk.has_last && compare(walk.last_key[:walk.shape.key_size], key) >= 0 {
					walk.failure, walk.failed_block = .Damaged, pointer.block
					return
				}
				copy(walk.last_key[:], key)
				walk.has_last = true
			}
			walk.records += 1
			if walk.visit_record != nil {
				walk.visit_record(walk, key, value_at(bytes, walk.shape, index))
			}
		} else {
			walk_node(walk, child_at(bytes, walk.shape, index)^, depth + 1, int(head.level) - 1)
		}
		if walk.failure != .None {
			return
		}
	}
}
