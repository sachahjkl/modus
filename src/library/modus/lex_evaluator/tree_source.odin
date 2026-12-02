// The tree source of an evaluation: the objects of each tree that the
// evaluation reaches, each by its hash, and the walk of a path through the
// nodes of a tree (src/md/features/lexicon_inputs.md, "The evaluation of a
// declaration reference").
package lex_evaluator

import "modus:contract/blake3"
import "modus:contract/declaration_eval"
import "modus:contract/tree_hash"

// The result of a walk of a path in a tree: the entry at the path, or why
// there is none. absent is the hash of the object that the source does not
// hold when lookup is Tree_Absent.
Tree_Path_Entry :: struct {
	lookup: declaration_eval.Tree_File_Lookup,
	kind:   tree_hash.Tree_Entry_Kind,
	hash:   blake3.Hash,
	absent: blake3.Hash,
}

// tree_node_load gives the node hash of the source, or nothing.
@(private)
tree_node_load :: proc "contextless" (loader: Declaration_Loader, hash: blake3.Hash) -> (node: []u8, found: bool) {
	if loader.load_object == nil {
		return nil, false
	}
	node, found = loader.load_object(loader.data, .Tree, hash)
	if !found {
		return nil, false
	}
	// The source checked the hash; a node that breaks a rule is no node.
	if _, refusal := tree_hash.tree_validate(node); refusal != .None {
		return nil, false
	}
	return node, true
}

// tree_entry_find gives the entry name of the folder whose root node is
// tree, through the nodes of parts of a large folder.
@(private)
tree_entry_find :: proc "contextless" (loader: Declaration_Loader, tree: blake3.Hash, name: string) -> (result: Tree_Path_Entry) {
	current := tree
	// A folder has at most PART_LEVEL_LIMIT levels of parts above its
	// nodes of entries.
	for _ in 0 ..= tree_hash.PART_LEVEL_LIMIT {
		node, found := tree_node_load(loader, current)
		if !found {
			return {lookup = .Tree_Absent, absent = current}
		}
		if tree_hash.tree_holds_parts(node) {
			part, _, _, part_found := tree_hash.tree_part_find(node, name)
			if !part_found {
				return {lookup = .File_Absent}
			}
			current = part.hash
			continue
		}
		offset := tree_hash.HEADER_SIZE
		for _ in 0 ..< tree_hash.tree_entry_count(node) {
			entry, next, ok := tree_hash.tree_entry_next(node, offset)
			if !ok {
				return {lookup = .Tree_Absent, absent = current}
			}
			if tree_hash.tree_entry_name(&entry) == name {
				return {lookup = .Found, kind = entry.kind, hash = entry.hash}
			}
			offset = next
		}
		return {lookup = .File_Absent}
	}
	return {lookup = .File_Absent}
}

// tree_path_find walks path, names separated by "/", from the node of tree.
tree_path_find :: proc "contextless" (loader: Declaration_Loader, tree: blake3.Hash, path: string) -> (result: Tree_Path_Entry) {
	if len(path) == 0 {
		return {lookup = .File_Absent}
	}
	current := tree
	start := 0
	for index in 0 ..= len(path) {
		if index < len(path) && path[index] != '/' {
			continue
		}
		name := path[start:index]
		if len(name) == 0 || name == "." || name == ".." {
			return {lookup = .File_Absent}
		}
		result = tree_entry_find(loader, current, name)
		if result.lookup != .Found {
			return result
		}
		if index == len(path) {
			return result
		}
		if result.kind != .Tree {
			return {lookup = .File_Absent}
		}
		current = result.hash
		start = index + 1
	}
	return result
}

// tree_file_read gives the text of the file at path of tree.
tree_file_read :: proc "contextless" (loader: Declaration_Loader, tree: blake3.Hash, path: string) -> (source: string, result: Tree_Path_Entry) {
	result = tree_path_find(loader, tree, path)
	if result.lookup != .Found {
		return "", result
	}
	if result.kind != .Object {
		return "", {lookup = .File_Absent}
	}
	bytes, found := loader.load_object(loader.data, .Object, result.hash)
	if !found {
		return "", {lookup = .Tree_Absent, absent = result.hash}
	}
	return string(bytes), result
}

// tree_names_visit calls visit with the name of each entry of the folder
// whose root node is tree, in the order of the names, through its parts.
// absent is the hash of a node that the source does not hold.
tree_names_visit :: proc "contextless" (loader: Declaration_Loader, tree: blake3.Hash, data: rawptr, visit: proc "contextless" (data: rawptr, name: string) -> bool, depth := 0) -> (lookup: declaration_eval.Tree_File_Lookup, absent: blake3.Hash) {
	if depth > tree_hash.PART_LEVEL_LIMIT {
		return .File_Absent, {}
	}
	node, found := tree_node_load(loader, tree)
	if !found {
		return .Tree_Absent, tree
	}
	parts := tree_hash.tree_holds_parts(node)
	offset := tree_hash.HEADER_SIZE
	for _ in 0 ..< tree_hash.tree_entry_count(node) {
		entry, next, ok := tree_hash.tree_entry_next(node, offset)
		if !ok {
			return .Tree_Absent, tree
		}
		if parts {
			lookup, absent = tree_names_visit(loader, entry.hash, data, visit, depth + 1)
			if lookup != .Found {
				return lookup, absent
			}
		} else if !visit(data, tree_hash.tree_entry_name(&entry)) {
			return .File_Absent, {}
		}
		offset = next
	}
	return .Found, {}
}
