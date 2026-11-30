// The tree hash of a folder of the host, in the canonical tree format of
// modus: the hash that the native fetcher checks for the same tree
// (src/md/infrastructure/host_pins.md, "The resolve on the host"). The cut
// of a large folder is the one of the format, tree_hash.cut_entry_add.
package pins

import "core:os"
import "core:slice"
import "modus:contract/blake3"
import "modus:contract/tree_hash"

// folder_tree_hash hashes a folder of the host: each regular file an
// object by the BLAKE3 hash of its bytes, each folder a tree. A link or
// any other kind of entry is refused: the format has no such entry.
folder_tree_hash :: proc(subject, folder: string, shape := tree_hash.FOLDER_SHAPE) -> (hash: blake3.Hash, problem: Pins_Problem) {
	entries, list_error := os.read_all_directory_by_path(folder, context.temp_allocator)
	if list_error != nil {
		return {}, {refusal = .Folder_Not_Read, subject = subject, detail = folder}
	}
	tree_entries := make([]tree_hash.Tree_Entry, len(entries), context.temp_allocator)
	for entry, index in entries {
		path := os.join_path({folder, entry.name}, context.temp_allocator) or_else ""
		entry_hash: blake3.Hash
		kind: tree_hash.Tree_Entry_Kind
		switch entry.type {
		case .Regular:
			bytes, read_error := os.read_entire_file(path, context.temp_allocator)
			if read_error != nil {
				return {}, {refusal = .Folder_Not_Read, subject = subject, detail = path}
			}
			entry_hash, kind = blake3.hash(bytes), .Object
		case .Directory:
			entry_hash, problem = folder_tree_hash(subject, path, shape)
			if problem.refusal != .None {
				return {}, problem
			}
			kind = .Tree
		case .Symlink, .Named_Pipe, .Socket, .Block_Device, .Character_Device, .Undetermined:
			// A modus tree keeps files and folders only.
			return {}, {refusal = .Folder_Entry_Not_Kept, subject = subject, detail = path}
		}
		made, refusal := tree_hash.tree_entry_make(kind, entry.name, entry_hash)
		if refusal != .None {
			return {}, {refusal = .Folder_Name_Not_Kept, subject = subject, detail = path}
		}
		tree_entries[index] = made
	}
	hash_of_entries, ok := entries_tree_hash(tree_entries, shape)
	if !ok {
		return {}, {refusal = .Folder_Too_Large, subject = subject, detail = folder}
	}
	return hash_of_entries, {}
}

// entries_tree_hash sorts the entries of one folder and gives its tree
// hash through the cut of the format.
entries_tree_hash :: proc(entries: []tree_hash.Tree_Entry, shape := tree_hash.FOLDER_SHAPE) -> (hash: blake3.Hash, ok: bool) {
	if !tree_hash.folder_shape_valid(shape) {
		return {}, false
	}
	slice.sort_by(entries, proc(left, right: tree_hash.Tree_Entry) -> bool {
		left_copy, right_copy := left, right
		return tree_hash.compare_name_bytes(left_copy.name[:left_copy.name_length], right_copy.name[:right_copy.name_length]) < 0
	})
	// Computed: one folder at a time holds one node of entries, and at
	// most a node of parts on each level.
	pools := tree_hash.Cut_Pools {
		entries = make([]tree_hash.Tree_Entry, shape.node_entries, context.temp_allocator),
		parts   = make([]tree_hash.Tree_Entry, tree_hash.PART_LEVEL_LIMIT * shape.part_fanout, context.temp_allocator),
	}
	encode_buffer := make([]u8, tree_hash.MAX_ENCODED_TREE_BYTES, context.temp_allocator)
	writer := tree_hash.Node_Writer{data = &encode_buffer, write = node_hash}
	folder := tree_hash.cut_folder_start(&pools)
	for entry in entries {
		if tree_hash.cut_entry_add(&pools, &folder, shape, writer, entry) != .None {
			return {}, false
		}
	}
	root, refusal := tree_hash.cut_folder_finish(&pools, &folder, shape, writer)
	return root, refusal == .None
}

// node_hash is the writer of the tool: it keeps no node, it hashes it in
// the buffer that data names.
@(private = "file")
node_hash :: proc "contextless" (data: rawptr, entries: []tree_hash.Tree_Entry) -> (hash: blake3.Hash, ok: bool) {
	encoded := (^[]u8)(data)^
	written, refusal := tree_hash.tree_encode(entries, encoded)
	if refusal != .None {
		return {}, false
	}
	node, hash_refusal := tree_hash.tree_hash(encoded[:written])
	return node, hash_refusal == .None
}
