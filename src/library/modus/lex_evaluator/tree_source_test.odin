#+build !freestanding
#+build !modus
package lex_evaluator

import "base:runtime"
import "core:slice"
import "core:strings"
import "modus:contract/blake3"
import "modus:contract/declaration_eval"
import "modus:contract/tree_hash"

// A tree source for the tests of the evaluator: the nodes and the files of
// trees given as lists of files. A named tree keeps its root node under the
// key that the test gives, so a test names a tree by a word; the bundle of
// the process checks the hash of each object, and its own tests check that.

Test_Tree_File :: struct {
	path:    string,
	content: string,
}

Test_Tree_Source :: struct {
	objects: map[blake3.Hash][]u8,
	bundle:  []u8,
}

test_tree_source_make :: proc() -> ^Test_Tree_Source {
	source := new(Test_Tree_Source, context.temp_allocator)
	source.objects = make(map[blake3.Hash][]u8, context.temp_allocator)
	return source
}

// test_tree_put keeps the files of one tree, its node under key, and gives
// key. Each folder under it is a node under its own tree hash.
test_tree_put :: proc(source: ^Test_Tree_Source, key: blake3.Hash, files: []Test_Tree_File) -> blake3.Hash {
	node := test_tree_node(source, files)
	source.objects[key] = node
	return key
}

// test_tree_put_real keeps the files of one tree under the tree hash of its
// node, as a store keeps it, and gives that hash.
test_tree_put_real :: proc(source: ^Test_Tree_Source, files: []Test_Tree_File) -> blake3.Hash {
	node := test_tree_node(source, files)
	hash, _ := tree_hash.tree_hash(node)
	source.objects[hash] = node
	return hash
}

@(private = "file")
test_tree_node :: proc(source: ^Test_Tree_Source, files: []Test_Tree_File) -> []u8 {
	entries := make([dynamic]tree_hash.Tree_Entry, context.temp_allocator)
	folders := make(map[string][dynamic]Test_Tree_File, context.temp_allocator)
	for file in files {
		slash := strings.index_byte(file.path, '/')
		if slash < 0 {
			bytes := transmute([]u8)file.content
			hash := blake3.hash(bytes)
			source.objects[hash] = bytes
			entry, _ := tree_hash.tree_entry_make(.Object, file.path, hash)
			append(&entries, entry)
			continue
		}
		folder := file.path[:slash]
		if folder not_in folders {
			folders[folder] = make([dynamic]Test_Tree_File, context.temp_allocator)
		}
		append(&folders[folder], Test_Tree_File{path = file.path[slash + 1:], content = file.content})
	}
	for name, folder_files in folders {
		hash := test_tree_put_real(source, folder_files[:])
		entry, _ := tree_hash.tree_entry_make(.Tree, name, hash)
		append(&entries, entry)
	}
	slice.sort_by(entries[:], proc(a, b: tree_hash.Tree_Entry) -> bool {
		a_copy, b_copy := a, b
		return tree_hash.compare_name_bytes(a_copy.name[:a_copy.name_length], b_copy.name[:b_copy.name_length]) < 0
	})
	encoded := make([]u8, tree_hash.tree_encoded_size(entries[:]), context.temp_allocator)
	written, _ := tree_hash.tree_encode(entries[:], encoded)
	return encoded[:written]
}

// test_tree_loader reads the files of the folder of the root from bundle,
// and the objects of the trees from source.
test_tree_loader :: proc(source: ^Test_Tree_Source) -> Declaration_Loader {
	return {
		data = source,
		load_path = proc "contextless" (data: rawptr, path: string) -> (string, bool) {
			source := (^Test_Tree_Source)(data)
			return declaration_eval.bundle_lookup_path(source.bundle, path)
		},
		load_object = proc "contextless" (data: rawptr, kind: tree_hash.Tree_Entry_Kind, hash: blake3.Hash) -> ([]u8, bool) {
			context = runtime.default_context()
			source := (^Test_Tree_Source)(data)
			bytes, found := source.objects[hash]
			return bytes, found
		},
	}
}

// test_tree_bundle_entries gives the objects of source as entries of a
// bundle, under their real hashes only: a node kept under a word is no
// object of a store.
test_tree_bundle_entries :: proc(source: ^Test_Tree_Source, entries: ^[dynamic]declaration_eval.Bundle_Input_Entry) {
	for hash, bytes in source.objects {
		if node_hash, refusal := tree_hash.tree_hash(bytes); refusal == .None && node_hash == hash {
			append(entries, declaration_eval.Bundle_Input_Entry{kind = .Tree_Node, hash = hash, content = string(bytes)})
		} else if blake3.hash(bytes) == hash {
			append(entries, declaration_eval.Bundle_Input_Entry{kind = .Blob, hash = hash, content = string(bytes)})
		}
	}
}
