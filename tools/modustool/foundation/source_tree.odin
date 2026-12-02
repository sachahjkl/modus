// The tree of the source of the repository on the host, in the canonical
// tree format of modus: the tree source of an evaluation of the lexicon of
// modus on the host (src/md/features/lexicon_inputs.md, "The evaluation of
// a declaration reference"). Its root is here() of lexicon.lex.
package foundation

import "base:runtime"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import "modus:contract/blake3"
import "modus:contract/tree_hash"

// The tree of the files of a folder: each node by its tree hash, each file
// by the hash of its bytes, and the tree hash of each folder by its path
// from the root ("" for the root).
Source_Tree :: struct {
	root:    blake3.Hash,
	nodes:   map[blake3.Hash][]u8,
	files:   map[blake3.Hash]string, // The path on the host of a file of the tree.
	bytes:   map[blake3.Hash][]u8, // The files that an evaluation read.
	folders: map[string]blake3.Hash,
	folder:  string, // The folder on the host whose files the tree holds.
}

// The tree of the repository, read once in each process: its files do not
// change while a command runs.
@(private = "file")
source_tree_of_repository: ^Source_Tree

// source_tree_read gives the tree of the files that git tracks in the
// current folder. A folder that is no work tree of git (the copy of the
// sources in a build of the flake, which holds the tracked files only)
// gives each file under it, but the folder of the build outputs.
source_tree_read :: proc() -> (tree: ^Source_Tree, problem: string) {
	if source_tree_of_repository != nil {
		return source_tree_of_repository, ""
	}
	context.allocator = runtime.heap_allocator()
	paths := make([dynamic]string)
	state, standard_output, _, exec_error := os.process_exec({command = []string{"git", "ls-files", "-z"}}, context.temp_allocator)
	if exec_error == nil && state.exited && state.success {
		for path in strings.split(string(standard_output), "\x00", context.temp_allocator) {
			if path != "" {
				append(&paths, strings.clone(path))
			}
		}
	} else if walk_problem := source_tree_walk(".", "", &paths); walk_problem != "" {
		return nil, walk_problem
	}
	tree, problem = source_tree_of_paths(".", paths[:])
	if problem != "" {
		return nil, problem
	}
	source_tree_of_repository = tree
	return tree, ""
}

// source_tree_of_folder gives the tree of each file under folder, as a
// test gives a tree of its own. The tree lives as long as the process.
source_tree_of_folder :: proc(folder: string) -> (tree: ^Source_Tree, problem: string) {
	context.allocator = runtime.heap_allocator()
	paths := make([dynamic]string)
	if walk_problem := source_tree_walk(folder, "", &paths); walk_problem != "" {
		return nil, walk_problem
	}
	return source_tree_of_paths(folder, paths[:])
}

@(private = "file")
source_tree_of_paths :: proc(folder: string, paths: []string) -> (tree: ^Source_Tree, problem: string) {
	context.allocator = runtime.heap_allocator()
	slice.sort(paths)
	tree = new(Source_Tree)
	tree.nodes = make(map[blake3.Hash][]u8)
	tree.files = make(map[blake3.Hash]string)
	tree.bytes = make(map[blake3.Hash][]u8)
	tree.folders = make(map[string]blake3.Hash)
	tree.folder = strings.clone(folder)
	root, folder_problem := source_tree_folder(tree, "", paths)
	if folder_problem != "" {
		return nil, folder_problem
	}
	tree.root = root
	return tree, ""
}

@(private = "file")
source_tree_walk :: proc(host_folder, relative: string, paths: ^[dynamic]string) -> (problem: string) {
	entries, error := os.read_all_directory_by_path(host_folder, context.temp_allocator)
	if error != nil {
		return fmt.tprintf("the folder %s was not read: %v", host_folder, error)
	}
	for entry in entries {
		path := relative == "" ? strings.clone(entry.name) : strings.concatenate({relative, "/", entry.name})
		if relative == "" && (entry.name == BUILD_FOLDER || entry.name == ".git") {
			continue
		}
		switch entry.type {
		case .Directory:
			if problem = source_tree_walk(entry.fullpath, path, paths); problem != "" {
				return problem
			}
		case .Regular:
			append(paths, path)
		case .Symlink, .Named_Pipe, .Socket, .Block_Device, .Character_Device, .Undetermined:
			return fmt.tprintf("%s is neither a file nor a folder: a tree of modus keeps files and folders only", path)
		}
	}
	return ""
}

// source_tree_folder gives the tree hash of the folder prefix, whose files
// are paths, sorted, relative to the root.
@(private = "file")
source_tree_folder :: proc(tree: ^Source_Tree, prefix: string, paths: []string) -> (hash: blake3.Hash, problem: string) {
	entries := make([dynamic]tree_hash.Tree_Entry, context.temp_allocator)
	start := len(prefix) == 0 ? 0 : len(prefix) + 1
	index := 0
	for index < len(paths) {
		rest := paths[index][start:]
		slash := strings.index_byte(rest, '/')
		if slash < 0 {
			host_path, _ := filepath.join({tree.folder, paths[index]}, runtime.heap_allocator())
			bytes, error := os.read_entire_file(host_path, context.temp_allocator)
			if error != nil {
				return {}, fmt.tprintf("the file %s was not read: %v", host_path, error)
			}
			file_hash := blake3.hash(bytes)
			tree.files[file_hash] = host_path
			entry, refusal := tree_hash.tree_entry_make(.Object, rest, file_hash)
			if refusal != .None {
				return {}, fmt.tprintf("the name of %s is no name of a tree (%v)", paths[index], refusal)
			}
			append(&entries, entry)
			index += 1
			continue
		}
		name := rest[:slash]
		end := index
		for end < len(paths) && strings.has_prefix(paths[end][start:], name) && len(paths[end]) > start + len(name) && paths[end][start + len(name)] == '/' {
			end += 1
		}
		sub_prefix := paths[index][:start + len(name)]
		sub_hash, sub_problem := source_tree_folder(tree, sub_prefix, paths[index:end])
		if sub_problem != "" {
			return {}, sub_problem
		}
		entry, refusal := tree_hash.tree_entry_make(.Tree, name, sub_hash)
		if refusal != .None {
			return {}, fmt.tprintf("the name of the folder %s is no name of a tree (%v)", sub_prefix, refusal)
		}
		append(&entries, entry)
		index = end
	}
	slice.sort_by(entries[:], proc(left, right: tree_hash.Tree_Entry) -> bool {
		left_copy, right_copy := left, right
		return tree_hash.compare_name_bytes(left_copy.name[:left_copy.name_length], right_copy.name[:right_copy.name_length]) < 0
	})
	// Computed: one folder at a time holds one node of entries, and at most
	// a node of parts on each level.
	shape := tree_hash.FOLDER_SHAPE
	pools := tree_hash.Cut_Pools {
		entries = make([]tree_hash.Tree_Entry, shape.node_entries, context.temp_allocator),
		parts   = make([]tree_hash.Tree_Entry, tree_hash.PART_LEVEL_LIMIT * shape.part_fanout, context.temp_allocator),
	}
	writer := tree_hash.Node_Writer{data = tree, write = source_tree_node_keep}
	folder := tree_hash.cut_folder_start(&pools)
	for entry in entries {
		if tree_hash.cut_entry_add(&pools, &folder, shape, writer, entry) != .None {
			return {}, fmt.tprintf("the folder %q was not cut into nodes", prefix)
		}
	}
	root, refusal := tree_hash.cut_folder_finish(&pools, &folder, shape, writer)
	if refusal != .None {
		return {}, fmt.tprintf("the folder %q was not cut into nodes (%v)", prefix, refusal)
	}
	tree.folders[strings.clone(prefix, runtime.heap_allocator())] = root
	return root, ""
}

// source_tree_node_keep keeps a node of the tree by its tree hash.
@(private = "file")
source_tree_node_keep :: proc "contextless" (data: rawptr, entries: []tree_hash.Tree_Entry) -> (hash: blake3.Hash, ok: bool) {
	context = runtime.default_context()
	tree := (^Source_Tree)(data)
	encoded := make([]u8, tree_hash.tree_encoded_size(entries), runtime.heap_allocator())
	written, refusal := tree_hash.tree_encode(entries, encoded)
	if refusal != .None {
		return {}, false
	}
	node, hash_refusal := tree_hash.tree_hash(encoded[:written])
	if hash_refusal != .None {
		return {}, false
	}
	tree.nodes[node] = encoded[:written]
	return node, true
}

// source_tree_object gives an object of the tree by its hash: a node, or the
// bytes of a file, read from the host at its first use.
source_tree_object :: proc(tree: ^Source_Tree, kind: tree_hash.Tree_Entry_Kind, hash: blake3.Hash) -> (bytes: []u8, found: bool) {
	switch kind {
	case .Tree, .Part:
		bytes, found = tree.nodes[hash]
		return
	case .Object:
		if kept, held := tree.bytes[hash]; held {
			return kept, true
		}
		path, known := tree.files[hash]
		if !known {
			return nil, false
		}
		read, error := os.read_entire_file(path, runtime.heap_allocator())
		if error != nil || blake3.hash(read) != hash {
			// A file that changed since the tree was read is no file of it.
			return nil, false
		}
		tree.bytes[hash] = read
		return read, true
	}
	return nil, false
}

// source_tree_folder_hash gives the tree hash of the folder of the host
// path folder, when the tree holds it.
source_tree_folder_hash :: proc(tree: ^Source_Tree, folder: string) -> (hash: blake3.Hash, found: bool) {
	relative, relative_error := filepath.rel(tree.folder, folder, context.temp_allocator)
	if relative_error != .None {
		return {}, false
	}
	if relative == "." {
		relative = ""
	}
	return tree.folders[relative]
}
