// Console wiring for recipes tree ingestion, lexicon evaluation/building,
// provenance queries, and module delivery into module_files
// (src/md/features/recipes.md and src/md/features/application_lexicons.md).
//
// Exposes dotted service commands (recipes.ingest_tree, recipes.build_lexicon,
// recipes.provenance, recipes.deliver_module, recipes.collect_garbage, and the
// one-step lexicons.install).
package console

import "base:intrinsics"
import "modus:contract/blake3"
import "modus:contract/declaration_eval"
import module "modus:contract/module"
import "modus:contract/modus_source"
import "modus:contract/object_cache"
import pr "modus:contract/plans_recipes"
import "modus:contract/tree_hash"
import "modus:disk_process"
import "modus:storage"
import "modus:system"

// Inline capacity / format bounds for console lexicon ingestion and bundling.
// Format property: tree_hash allows at most 4096 entries per directory node.
RECIPES_INGEST_POOL_CAPACITY :: tree_hash.MAX_TREE_ENTRIES
// Format property: matches storage.freeze_tree maximum directory nesting depth.
RECIPES_TREE_DEPTH_MOST :: 32
// Inline capacity: one storage.list page per directory scan step.
RECIPES_LIST_PAGE_ROWS :: 64
RECIPES_LIST_PAGE_NAMES :: 4096
// Bounds for arena-backed console declaration_eval bundles and Tree_Absent fetches.
RECIPES_BUNDLE_ENTRIES_MOST :: 2048
RECIPES_BUNDLE_ARENA_RESERVE_PAGES :: 1024
RECIPES_TREE_FETCH_ROUNDS_MOST :: 1024
RECIPES_OBJECT_FETCH_FIRST_PAGES :: 4
RECIPES_OBJECT_FETCH_BYTES_MOST :: u64(4 * 1024 * 1024)
// Inline capacity for console declaration_eval output staging.
RECIPES_EVAL_OUTPUT_FIRST_PAGES :: 16
RECIPES_EVAL_OUTPUT_BYTES_MOST :: u64(256 * 1024)

@(private = "file")
recipes_entry_pool: [RECIPES_INGEST_POOL_CAPACITY]tree_hash.Tree_Entry
@(private = "file")
recipes_entry_pool_used: int

@(private = "file")
recipes_tree_encode_buf: [tree_hash.MAX_ENCODED_TREE_BYTES]u8

// recipes_build_mode_of_text parses the optional build mode text argument of
// recipes.build_lexicon. Empty text selects Prefer_Cache.
recipes_build_mode_of_text :: proc "contextless" (text: string) -> (mode: pr.Build_Mode, ok: bool) {
	switch text {
	case "", "prefer_cache":
		return .Prefer_Cache, true
	case "build_only":
		return .Build_Only, true
	case "cache_only":
		return .Cache_Only, true
	case "verify":
		return .Verify, true
	}
	return .None, false
}

// recipes_storage_borrow ensures the console is connected to the storage
// service and returns a storage.Client view backed by that sandbox connection.
// Call recipes_storage_release after using the client to keep call tags in sync.
@(private = "file")
recipes_storage_borrow :: proc "contextless" () -> (client: storage.Client, sandbox: ^Sandbox, ok: bool) {
	for &item in sandboxes {
		if item.service && item.name == "storage" && item.process != 0 {
			sandbox = &item
			break
		}
	}
	if sandbox == nil {
		connect_args := [1]Value{{kind = .Text, text = "storage"}}
		_ = connect_service(connect_args[:])
		if failed {
			return {}, nil, false
		}
		for &item in sandboxes {
			if item.service && item.name == "storage" && item.process != 0 {
				sandbox = &item
				break
			}
		}
	}
	if sandbox == nil {
		_ = fail("recipes: the storage service is not connected")
		return {}, nil, false
	}
	storage_file, _, has_file := image_module_file("storage")
	if !has_file {
		_ = fail("recipes: the boot image has no module storage")
		return {}, nil, false
	}
	client = storage.Client {
		ring_memory   = sandbox.ring_memory,
		region_memory = sandbox.region_memory,
		service       = sandbox.process,
		calls         = sandbox.ring,
		region        = sandbox.region,
		file          = storage_file,
		tag           = sandbox.calls,
	}
	return client, sandbox, true
}

@(private = "file")
recipes_storage_sync :: proc "contextless" (client: ^storage.Client, sandbox: ^Sandbox) {
	if sandbox != nil {
		sandbox.calls = client.tag
	}
}

// recipes_put_memory_bytes uploads a byte slice into recipes via
// recipes.put_memory (enforcing principal quotas and the 75% retention guard)
// and verifies the returned content hash.
@(private = "file")
recipes_put_memory_bytes :: proc "contextless" (kind: object_cache.Cache_Object_Kind, data: []u8, expected_hash: blake3.Hash) -> bool {
	if len(data) == 0 {
		_ = fail("recipes: cannot ingest an empty object")
		return false
	}
	pages := (u64(len(data)) + system.PAGE_SIZE - 1) / system.PAGE_SIZE
	mem, mem_ok := program_memory(pages, data)
	if !mem_ok {
		_ = fail("recipes: the budget of the console cannot pay for ", i64(pages * system.PAGE_SIZE), " bytes to ingest an object")
		return false
	}
	defer system.close(mem)
	args := [3]Value{
		{kind = .Integer, integer = i64(kind)},
		{kind = .Handle, integer = i64(mem)},
		{kind = .Integer, integer = i64(len(data))},
	}
	row_table := call_run("recipes.put_memory", args[:])
	if failed {
		return false
	}
	table, has_table := table_of(row_table)
	if !has_table || table.rows < 1 || len(row_table.record) < size_of(pr.Recipe_Reference) {
		_ = fail("recipes.put_memory: did not return a hash row")
		return false
	}
	ref := (^pr.Recipe_Reference)(raw_data(table_row(table, row_table, 0)))^
	if blake3.Hash(ref.recipe_hash) != expected_hash {
		_ = fail("recipes.put_memory: returned a different hash than the ingested bytes")
		return false
	}
	return true
}

// recipes_ingest_object reads one file object from a storage place into a lent
// memory object, hashes it, and uploads it into recipes via recipes.put_memory.
@(private = "file")
recipes_ingest_object :: proc "contextless" (client: ^storage.Client, sandbox: ^Sandbox, place: storage.Place, name: string) -> (digest: blake3.Hash, ok: bool) {
	size, sz_status := storage.size(client, place, name)
	recipes_storage_sync(client, sandbox)
	if sz_status != .Ok {
		_ = fail("recipes.ingest_tree: cannot read size of ", name)
		return {}, false
	}
	if size <= 0 {
		_ = fail("recipes.ingest_tree: the file ", name, " is empty; recipes does not accept 0-byte objects")
		return {}, false
	}
	if u64(size) > u64(pr.C_SOURCE_BYTES_LIMIT) {
		_ = fail("recipes.ingest_tree: the file ", name, " exceeds the 64 MiB ingestion bound")
		return {}, false
	}
	pages := (u64(size) + system.PAGE_SIZE - 1) / system.PAGE_SIZE
	mem, mem_ok := program_memory(pages, nil)
	if !mem_ok {
		_ = fail("recipes.ingest_tree: the budget of the console cannot pay for ", size, " bytes for ", name)
		return {}, false
	}
	defer system.close(mem)
	addr, map_status := system.memory_map(mem, {.Write})
	if map_status != .Succeeded {
		_ = fail("recipes.ingest_tree: cannot map memory for ", name)
		return {}, false
	}
	defer system.memory_unmap(addr)

	dst := ([^]u8)(addr)[:size]
	offset: i64 = 0
	for offset < size {
		piece, rd_status := storage.read_range(client, place, name, u64(offset), dst[offset:])
		recipes_storage_sync(client, sandbox)
		if rd_status != .Ok || len(piece) == 0 {
			_ = fail("recipes.ingest_tree: cannot read ", name)
			return {}, false
		}
		offset += i64(len(piece))
	}
	digest = blake3.hash(dst)

	args := [3]Value{
		{kind = .Integer, integer = i64(object_cache.Cache_Object_Kind.Blob)},
		{kind = .Handle, integer = i64(mem)},
		{kind = .Integer, integer = size},
	}
	row_table := call_run("recipes.put_memory", args[:])
	if failed {
		return {}, false
	}
	table, has_table := table_of(row_table)
	if !has_table || table.rows < 1 || len(row_table.record) < size_of(pr.Recipe_Reference) {
		_ = fail("recipes.put_memory: did not return a hash row for ", name)
		return {}, false
	}
	ref := (^pr.Recipe_Reference)(raw_data(table_row(table, row_table, 0)))^
	if blake3.Hash(ref.recipe_hash) != digest {
		_ = fail("recipes.put_memory: hash mismatch for ", name)
		return {}, false
	}
	return digest, true
}

// recipes_ingest_place recursively walks a storage tree in ascending byte
// order, uploads each leaf object and canonical content tree node into recipes
// through recipes.put_memory, and returns the canonical tree hash.
@(private = "file")
recipes_ingest_place :: proc "contextless" (client: ^storage.Client, sandbox: ^Sandbox, place: storage.Place, depth: int) -> (root_hash: blake3.Hash, ok: bool) {
	if depth > RECIPES_TREE_DEPTH_MOST {
		_ = fail("recipes.ingest_tree: directory nesting exceeds ", i64(RECIPES_TREE_DEPTH_MOST), " levels")
		return {}, false
	}
	base := recipes_entry_pool_used
	defer recipes_entry_pool_used = base

	rows: [RECIPES_LIST_PAGE_ROWS]storage.Listed
	names: [RECIPES_LIST_PAGE_NAMES]u8
	after_buf: [tree_hash.ENTRY_NAME_CAPACITY]u8
	after_len := 0

	// First pass: collect sorted entries of this directory into the flat pool
	// so recursive subtrees cannot alias the current directory's slice.
	for {
		page, list_status := storage.list(client, place, string(after_buf[:after_len]), rows[:], names[:])
		recipes_storage_sync(client, sandbox)
		if list_status != .Ok {
			_ = fail("recipes.ingest_tree: cannot list entries of the store")
			return {}, false
		}
		if len(page) == 0 {
			break
		}
		for row in page {
			if row.name_offset < 0 || row.name_count <= 0 || row.name_offset + row.name_count > i64(len(names)) {
				_ = fail("recipes.ingest_tree: storage returned an out-of-range entry name")
				return {}, false
			}
			entry_name := string(names[row.name_offset : row.name_offset + row.name_count])
			entry_kind, kind_ok := storage.entry_kind_of_word(row.kind)
			if !kind_ok {
				_ = fail("recipes.ingest_tree: storage returned an unknown entry kind")
				return {}, false
			}
			if recipes_entry_pool_used >= RECIPES_INGEST_POOL_CAPACITY {
				_ = fail("recipes.ingest_tree: tree exceeds ", i64(RECIPES_INGEST_POOL_CAPACITY), " entries")
				return {}, false
			}
			t_kind: tree_hash.Tree_Entry_Kind
			switch entry_kind {
			case .Object:
				t_kind = .Object
			case .Tree:
				t_kind = .Tree
			case .Release:
				_ = fail("recipes.ingest_tree: release entries are not supported in source trees")
				return {}, false
			case .None:
				_ = fail("recipes.ingest_tree: storage returned entry kind None")
				return {}, false
			}
			entry, make_ref := tree_hash.tree_entry_make(t_kind, entry_name, {})
			if make_ref != .None {
				_ = fail("recipes.ingest_tree: entry name ", entry_name, " is refused by tree_hash")
				return {}, false
			}
			recipes_entry_pool[recipes_entry_pool_used] = entry
			recipes_entry_pool_used += 1

			if len(entry_name) > len(after_buf) {
				_ = fail("recipes.ingest_tree: entry name exceeds bound")
				return {}, false
			}
			copy(after_buf[:], entry_name)
			after_len = len(entry_name)
		}
	}

	local_end := recipes_entry_pool_used
	for index in base ..< local_end {
		entry := &recipes_entry_pool[index]
		name := string(entry.name[:entry.name_length])
		switch entry.kind {
		case .Object:
			digest, obj_ok := recipes_ingest_object(client, sandbox, place, name)
			if !obj_ok {
				return {}, false
			}
			entry.hash = digest
		case .Tree:
			sub_place, open_status := storage.open_tree(client, place, name)
			recipes_storage_sync(client, sandbox)
			if open_status != .Ok {
				_ = fail("recipes.ingest_tree: cannot open subtree ", name)
				return {}, false
			}
			sub_hash, sub_ok := recipes_ingest_place(client, sandbox, sub_place, depth + 1)
			_ = storage.close_tree(client, sub_place)
			recipes_storage_sync(client, sandbox)
			if !sub_ok {
				return {}, false
			}
			entry.hash = sub_hash
		case .Part:
			_ = fail("recipes.ingest_tree: unexpected Part entry")
			return {}, false
		}
	}

	written, enc_ref := tree_hash.tree_encode(recipes_entry_pool[base:local_end], recipes_tree_encode_buf[:])
	if enc_ref != .None {
		_ = fail("recipes.ingest_tree: cannot encode canonical tree node")
		return {}, false
	}
	tree_digest, hash_ref := tree_hash.tree_hash(recipes_tree_encode_buf[:written])
	if hash_ref != .None {
		_ = fail("recipes.ingest_tree: cannot hash canonical tree node")
		return {}, false
	}
	if !recipes_put_memory_bytes(.Tree, recipes_tree_encode_buf[:written], tree_digest) {
		return {}, false
	}
	return tree_digest, true
}

// recipes_ingest_store opens the named store of the principal and ingests its
// complete directory tree into recipes's content-addressed object store.
@(private = "file")
recipes_ingest_store :: proc "contextless" (store_name: string) -> (here_hash: blake3.Hash, ok: bool) {
	if len(store_name) == 0 {
		_ = fail("recipes.ingest_tree: the store name is empty")
		return {}, false
	}
	client, sandbox, borrowed := recipes_storage_borrow()
	if !borrowed {
		return {}, false
	}
	root_place, open_status := storage.open_store(&client, store_name)
	recipes_storage_sync(&client, sandbox)
	if open_status != .Ok {
		_ = fail("recipes.ingest_tree: cannot open store ", store_name)
		return {}, false
	}
	defer {
		_ = storage.close_tree(&client, root_place)
		recipes_storage_sync(&client, sandbox)
	}
	return recipes_ingest_place(&client, sandbox, root_place, 0)
}

// recipes_ingest_tree_command runs recipes.ingest_tree(store_name) and returns
// the 64-hex canonical BLAKE3 tree hash for here().
recipes_ingest_tree_command :: proc "contextless" (arguments: []Value) -> Value {
	here_hash, ok := recipes_ingest_store(arguments[0].text)
	if !ok {
		return {}
	}
	return {kind = .Text, text = hex_text(here_hash[:])}
}

// recipes_read_small_store_file reads one .lex file from a store place into
// the provided arena.
@(private = "file")
recipes_read_small_store_file :: proc "contextless" (client: ^storage.Client, sandbox: ^Sandbox, place: storage.Place, name: string, arena: ^system.Arena) -> (text: string, ok: bool) {
	size, sz_status := storage.size(client, place, name)
	recipes_storage_sync(client, sandbox)
	if sz_status != .Ok || size <= 0 {
		return "", false
	}
	raw_ptr, push_status := system.arena_push(arena, u64(size), 1)
	if push_status != .Succeeded {
		_ = fail("recipes.build_lexicon: declaration files exceed bundle arena")
		return "", false
	}
	dst := ([^]u8)(raw_ptr)[:size]
	offset: i64 = 0
	for offset < size {
		piece, rd_status := storage.read_range(client, place, name, u64(offset), dst[offset:])
		recipes_storage_sync(client, sandbox)
		if rd_status != .Ok || len(piece) == 0 {
			_ = fail("recipes.build_lexicon: cannot read ", name)
			return "", false
		}
		offset += i64(len(piece))
	}
	return string(dst), true
}

// recipes_collect_lex_entries recursively gathers all .lex files under place
// (root and nested subdirectories) into entries, failing if the lexicon
// exceeds RECIPES_BUNDLE_ENTRIES_MOST files or arena space.
@(private = "file")
recipes_collect_lex_entries :: proc "contextless" (
	client: ^storage.Client,
	sandbox: ^Sandbox,
	place: storage.Place,
	prefix: string,
	depth: int,
	arena: ^system.Arena,
	entries: []declaration_eval.Bundle_Input_Entry,
	bundle_count: ^int,
) -> bool {
	if depth > RECIPES_TREE_DEPTH_MOST {
		_ = fail("recipes.build_lexicon: directory nesting exceeds ", i64(RECIPES_TREE_DEPTH_MOST), " levels")
		return false
	}
	rows: [RECIPES_LIST_PAGE_ROWS]storage.Listed
	names: [RECIPES_LIST_PAGE_NAMES]u8
	after_buf: [tree_hash.ENTRY_NAME_CAPACITY]u8
	after_len := 0
	for {
		page, list_status := storage.list(client, place, string(after_buf[:after_len]), rows[:], names[:])
		recipes_storage_sync(client, sandbox)
		if list_status != .Ok {
			_ = fail("recipes.build_lexicon: cannot list entries of the lexicon store")
			return false
		}
		if len(page) == 0 {
			break
		}
		for row in page {
			if row.name_offset < 0 || row.name_count <= 0 || row.name_offset + row.name_count > i64(len(names)) {
				continue
			}
			entry_name := string(names[row.name_offset : row.name_offset + row.name_count])
			if len(entry_name) <= len(after_buf) {
				copy(after_buf[:], entry_name)
				after_len = len(entry_name)
			}
			entry_kind, kind_ok := storage.entry_kind_of_word(row.kind)
			if !kind_ok {
				continue
			}
			rel_len := len(prefix) > 0 ? len(prefix) + 1 + len(entry_name) : len(entry_name)
			switch entry_kind {
			case .Tree:
				if rel_len > declaration_eval.DECLARATION_PATH_LIMIT {
					continue
				}
				sub_path_buf: [declaration_eval.DECLARATION_PATH_LIMIT]u8
				at := 0
				if len(prefix) > 0 {
					copy(sub_path_buf[:], prefix)
					at = len(prefix)
					sub_path_buf[at] = '/'
					at += 1
				}
				copy(sub_path_buf[at:], entry_name)
				at += len(entry_name)
				sub_place, open_status := storage.open_tree(client, place, entry_name)
				recipes_storage_sync(client, sandbox)
				if open_status != .Ok {
					_ = fail("recipes.build_lexicon: cannot open subtree ", string(sub_path_buf[:at]))
					return false
				}
				sub_ok := recipes_collect_lex_entries(client, sandbox, sub_place, string(sub_path_buf[:at]), depth + 1, arena, entries, bundle_count)
				_ = storage.close_tree(client, sub_place)
				recipes_storage_sync(client, sandbox)
				if !sub_ok {
					return false
				}
			case .Object:
				if len(prefix) == 0 && entry_name == "lexicon.lex" {
					continue
				}
				if rel_len > declaration_eval.DECLARATION_PATH_LIMIT {
					continue
				}
				path_buf: [declaration_eval.DECLARATION_PATH_LIMIT]u8
				at := 0
				if len(prefix) > 0 {
					copy(path_buf[:], prefix)
					at = len(prefix)
					path_buf[at] = '/'
					at += 1
				}
				copy(path_buf[at:], entry_name)
				if !declaration_eval.declaration_path_valid(string(path_buf[:rel_len])) {
					continue
				}
				if bundle_count^ >= len(entries) {
					_ = fail("recipes.build_lexicon: lexicon has more than ", i64(len(entries)), " bundle entries")
					return false
				}
				path_raw, path_status := system.arena_push(arena, u64(rel_len), 1)
				if path_status != .Succeeded {
					_ = fail("recipes.build_lexicon: declaration files exceed bundle arena")
					return false
				}
				path_slice := ([^]u8)(path_raw)[:rel_len]
				copy(path_slice, path_buf[:rel_len])
				content, read_ok := recipes_read_small_store_file(client, sandbox, place, entry_name, arena)
				if !read_ok {
					return false
				}
				entries[bundle_count^] = {
					kind    = .File_Path,
					path    = string(path_slice),
					content = content,
				}
				bundle_count^ += 1
			case .Release, .None:
			}
		}
	}
	return true
}

// recipes_parse_blake3_literal parses "blake3:<64 lowercase hex>" into a hash.
@(private = "file")
recipes_parse_blake3_literal :: proc "contextless" (text: string) -> (hash: blake3.Hash, ok: bool) {
	PREFIX :: "blake3:"
	if len(text) != len(PREFIX) + 2 * blake3.HASH_SIZE || text[:len(PREFIX)] != PREFIX {
		return {}, false
	}
	return pr.hash_of_hexadecimal(transmute([]u8)text[len(PREFIX):])
}

@(private = "file")
recipes_bundle_has_object :: proc "contextless" (entries: []declaration_eval.Bundle_Input_Entry, kind: declaration_eval.Bundle_Entry_Kind, hash: blake3.Hash) -> bool {
	for entry in entries {
		if entry.kind == kind && entry.hash == hash {
			return true
		}
	}
	return false
}

@(private = "file")
recipes_bundle_has_hash :: proc "contextless" (entries: []declaration_eval.Bundle_Input_Entry, hash: blake3.Hash) -> bool {
	for entry in entries {
		if (entry.kind == .Tree_Node || entry.kind == .Blob) && entry.hash == hash {
			return true
		}
	}
	return false
}

// recipes_image_modus_source returns the validated modus_source resource bytes
// from the running boot image, when present and valid.
@(private = "file")
recipes_image_modus_source :: proc "contextless" () -> (bytes: []u8, hdr: modus_source.Header, ok: bool) {
	if len(image) == 0 {
		return nil, {}, false
	}
	entry := system.image_resource_find(image, modus_source.RESOURCE_NAME)
	if entry == nil || entry.offset > u64(len(image)) || entry.size > u64(len(image)) - entry.offset {
		return nil, {}, false
	}
	candidate := image[entry.offset:][:entry.size]
	if blake3.hash(candidate) != entry.hash {
		return nil, {}, false
	}
	validated, ref := modus_source.validate(candidate)
	if ref != .None {
		return nil, {}, false
	}
	return candidate, validated, true
}

// recipes_append_modus_source_objects appends every reached source object from
// modus_source into entries as zero-copy slices into the read-only boot image.
@(private = "file")
recipes_append_modus_source_objects :: proc "contextless" (ms_bytes: []u8, ms_hdr: modus_source.Header, entries: []declaration_eval.Bundle_Input_Entry, bundle_count: ^int) -> bool {
	for idx in 0 ..< int(ms_hdr.object_count) {
		obj, obj_ok := modus_source.object_at(ms_bytes, idx)
		if !obj_ok {
			return false
		}
		entry_kind: declaration_eval.Bundle_Entry_Kind
		switch obj.kind {
		case .Tree_Node:
			entry_kind = .Tree_Node
		case .Blob:
			entry_kind = .Blob
		}
		if recipes_bundle_has_object(entries[:bundle_count^], entry_kind, obj.hash) {
			continue
		}
		if bundle_count^ >= len(entries) {
			_ = fail("recipes.build_lexicon: bundle exceeded ", i64(len(entries)), " entries while loading modus_source")
			return false
		}
		entries[bundle_count^] = {
			kind    = entry_kind,
			hash    = obj.hash,
			content = string(obj.bytes),
		}
		bundle_count^ += 1
	}
	return true
}

// recipes_fetch_bundle_object fetches one Tree_Absent object from recipes's
// local store or configured remote QUIC cache via recipes.fetch_object,
// verifies its hash and kind, copies it into arena, and appends it to entries.
@(private = "file")
recipes_fetch_bundle_object :: proc "contextless" (
	absent_hash: blake3.Hash,
	arena: ^system.Arena,
	entries: []declaration_eval.Bundle_Input_Entry,
	bundle_count: ^int,
) -> bool {
	if !recipes_ensure_connected() {
		return false
	}
	hex: [64]u8
	disk_process.hash_write(&hex, absent_hash)
	fetch_args := [3]Value{
		{kind = .Text, text = string(hex[:])},
		{kind = .Integer, integer = 1},
		{},
	}
	size_val, obj_mem, fetch_ok := program_call_with_room("recipes.fetch_object", fetch_args[:], 2, RECIPES_OBJECT_FETCH_FIRST_PAGES, RECIPES_OBJECT_FETCH_BYTES_MOST)
	if !fetch_ok {
		return false
	}
	defer system.close(obj_mem)
	if size_val.integer < 0 || u64(size_val.integer) > RECIPES_OBJECT_FETCH_BYTES_MOST {
		_ = fail("recipes.build_lexicon: fetched object size is out of range")
		return false
	}
	obj_len := int(size_val.integer)
	mapped, map_status := system.memory_map(obj_mem, {})
	if map_status != .Succeeded {
		_ = fail("recipes.build_lexicon: cannot map fetched object memory")
		return false
	}
	defer system.memory_unmap(mapped)
	raw := ([^]u8)(mapped)[:obj_len]

	entry_kind: declaration_eval.Bundle_Entry_Kind
	if obj_len > 0 && u64(obj_len) <= u64(object_cache.MAX_TREE_PAYLOAD_BYTES) {
		if computed, th_ref := tree_hash.tree_hash(raw); th_ref == .None && computed == absent_hash {
			entry_kind = .Tree_Node
		}
	}
	if entry_kind == {} {
		if blake3.hash(raw) == absent_hash {
			entry_kind = .Blob
		} else {
			_ = fail("recipes.build_lexicon: fetched object does not match blake3:", string(hex[:]))
			return false
		}
	}
	if bundle_count^ >= len(entries) {
		_ = fail("recipes.build_lexicon: bundle exceeded ", i64(len(entries)), " entries")
		return false
	}
	dst_slice: []u8
	if obj_len > 0 {
		dst_ptr, push_status := system.arena_push(arena, u64(obj_len), 1)
		if push_status != .Succeeded {
			_ = fail("recipes.build_lexicon: fetched tree objects exceed bundle arena")
			return false
		}
		dst_slice = ([^]u8)(dst_ptr)[:obj_len]
		copy(dst_slice, raw)
	}
	entries[bundle_count^] = {
		kind    = entry_kind,
		hash    = absent_hash,
		content = string(dst_slice),
	}
	bundle_count^ += 1
	return true
}

// recipes_bundle_encode_memory encodes entries into a new read-only lent
// memory object for declaration_eval.evaluate.
@(private = "file")
recipes_bundle_encode_memory :: proc "contextless" (entries: []declaration_eval.Bundle_Input_Entry, here_hash: blake3.Hash) -> (mem: system.Handle, size: int, ok: bool) {
	need := u64(declaration_eval.BUNDLE_HEADER_BYTES) + u64(len(entries)) * u64(declaration_eval.BUNDLE_ENTRY_BYTES)
	for entry in entries {
		need += u64(len(entry.path)) + u64(len(entry.content))
	}
	pages := max(u64(1), (need + system.PAGE_SIZE - 1) / system.PAGE_SIZE)
	created, created_ok := program_memory(pages, nil)
	if !created_ok {
		_ = fail("recipes.build_lexicon: the budget of the console cannot pay for ", i64(pages * system.PAGE_SIZE), " bytes of declaration bundle memory")
		return 0, 0, false
	}
	addr, map_status := system.memory_map(created, {.Write})
	if map_status != .Succeeded {
		system.close(created)
		_ = fail("recipes.build_lexicon: cannot map declaration bundle memory")
		return 0, 0, false
	}
	written, bundle_ref := declaration_eval.bundle_write(([^]u8)(addr)[:pages * system.PAGE_SIZE], entries, has_here = true, here_hash = here_hash)
	system.memory_unmap(addr)
	if bundle_ref != .None {
		system.close(created)
		_ = fail("recipes.build_lexicon: cannot encode declaration_eval bundle")
		return 0, 0, false
	}
	return created, written, true
}

// recipes_ensure_connected connects the console to the recipes service when it
// is not connected yet, so one-step commands such as lexicons.install work
// directly from a fresh console.
@(private = "file")
recipes_ensure_connected :: proc "contextless" () -> bool {
	if service_connected("recipes") {
		return true
	}
	connect_args := [1]Value{{kind = .Text, text = "recipes"}}
	_ = connect_service(connect_args[:])
	if failed {
		return false
	}
	if !service_connected("recipes") {
		_ = fail("lexicons.install: the recipes service is not connected")
		return false
	}
	return true
}

// recipes_build_lexicon_inner evaluates lexicon.lex (with pre-ingested
// here_hash) through the zero-grant declaration_eval call host, registers the
// evaluation with recipes, and runs recipes.build_stored in the requested mode.
@(private = "file")
recipes_build_lexicon_inner :: proc "contextless" (lexicon: string, mode: pr.Build_Mode, here_hash: blake3.Hash) -> (outcome_label: string, recipe_hash: blake3.Hash, recipe_hex: [64]u8, output_hex: [64]u8, ok: bool) {
	// 2. Read lexicon.lex and all .lex imports from the lexicon store (root and nested).
	client, sandbox, borrowed := recipes_storage_borrow()
	if !borrowed {
		return
	}
	root_place, open_status := storage.open_store(&client, lexicon)
	recipes_storage_sync(&client, sandbox)
	if open_status != .Ok {
		_ = fail("recipes.build_lexicon: cannot open store ", lexicon)
		return
	}
	defer {
		_ = storage.close_tree(&client, root_place)
		recipes_storage_sync(&client, sandbox)
	}

	bundle_arena, arena_status := system.arena_create(RECIPES_BUNDLE_ARENA_RESERVE_PAGES)
	if arena_status != .Succeeded {
		_ = fail("recipes.build_lexicon: cannot create declaration bundle arena")
		return
	}
	defer system.arena_end(&bundle_arena)

	entries_ptr, entries_status := system.arena_push(&bundle_arena, u64(RECIPES_BUNDLE_ENTRIES_MOST) * u64(size_of(declaration_eval.Bundle_Input_Entry)), align_of(declaration_eval.Bundle_Input_Entry))
	if entries_status != .Succeeded {
		_ = fail("recipes.build_lexicon: cannot allocate declaration bundle entry table")
		return
	}
	entries := ([^]declaration_eval.Bundle_Input_Entry)(entries_ptr)[:RECIPES_BUNDLE_ENTRIES_MOST]

	lexicon_lex, has_lexicon := recipes_read_small_store_file(&client, sandbox, root_place, "lexicon.lex", &bundle_arena)
	if !has_lexicon {
		if !failed {
			_ = fail("recipes.build_lexicon: store ", lexicon, " has no lexicon.lex")
		}
		return
	}

	// A declaration reads no catalog of the machine: a lexicon reads the
	// catalog of its input modus (src/md/features/lexicon_inputs.md).
	bundle_count := 0
	if !recipes_collect_lex_entries(&client, sandbox, root_place, "", 0, &bundle_arena, entries, &bundle_count) {
		return
	}

	// 3. Evaluate outputs.default inside a zero-grant declaration_eval call host,
	//    fetching any Tree_Absent object from modus_source (boot image) or
	//    recipes.fetch_object (local store / remote QUIC object cache).
	_, eval_handle := add_module_internal("declaration_eval", true, "__declaration_eval")
	if eval_handle == 0 || failed {
		return
	}
	defer unload_handle_id(eval_handle)

	ms_bytes, ms_hdr, has_ms := recipes_image_modus_source()
	modus_source_loaded := false

	eval_mem: system.Handle = 0
	eval_addr: rawptr = nil
	eval_bytes: []u8
	defer {
		if eval_addr != nil {
			system.memory_unmap(eval_addr)
		}
		if eval_mem != 0 {
			system.close(eval_mem)
		}
	}

	evaluated := false
	for _ in 0 ..< RECIPES_TREE_FETCH_ROUNDS_MOST {
		bundle_mem, bundle_len, bundle_ok := recipes_bundle_encode_memory(entries[:bundle_count], here_hash)
		if !bundle_ok {
			return
		}
		eval_args := [5]Value{
			{kind = .Text, text = lexicon_lex},
			{kind = .Text, text = "outputs.default"},
			{kind = .Handle, integer = i64(bundle_mem)},
			{kind = .Integer, integer = i64(bundle_len)},
			{},
		}
		eval_len_val, round_mem, eval_ok := program_call_with_room("__declaration_eval.evaluate", eval_args[:], 4, RECIPES_EVAL_OUTPUT_FIRST_PAGES, RECIPES_EVAL_OUTPUT_BYTES_MOST)
		system.close(bundle_mem)
		if !eval_ok {
			return
		}
		if eval_len_val.integer <= 0 || u64(eval_len_val.integer) > RECIPES_EVAL_OUTPUT_BYTES_MOST {
			system.close(round_mem)
			_ = fail("recipes.build_lexicon: declaration_eval returned an out-of-range byte count")
			return
		}
		round_addr, map_status := system.memory_map(round_mem, {})
		if map_status != .Succeeded {
			system.close(round_mem)
			_ = fail("recipes.build_lexicon: cannot map declaration_eval output")
			return
		}
		round_bytes := ([^]u8)(round_addr)[:eval_len_val.integer]
		header, reader, hdr_ref := declaration_eval.output_read_header(round_bytes)
		if hdr_ref != .None {
			system.memory_unmap(round_addr)
			system.close(round_mem)
			_ = fail("recipes.build_lexicon: declaration_eval output header is damaged")
			return
		}
		if header.status == .Ok {
			eval_mem = round_mem
			eval_addr = round_addr
			eval_bytes = round_bytes
			evaluated = true
			break
		}
		if header.failure_kind == .Tree_Absent {
			detail, detail_ref := declaration_eval.output_read_string(&reader)
			absent_hash, parsed := recipes_parse_blake3_literal(detail)
			system.memory_unmap(round_addr)
			system.close(round_mem)
			if detail_ref != .None || !parsed {
				_ = fail("recipes.build_lexicon: lexicon.lex evaluation reported Tree_Absent without a blake3 hash")
				return
			}
			if recipes_bundle_has_hash(entries[:bundle_count], absent_hash) {
				_ = fail("recipes.build_lexicon: declaration_eval repeatedly requested object blake3:", hex_text(absent_hash[:]))
				return
			}
			if has_ms && !modus_source_loaded {
				_, in_ms := modus_source.find_object_any_kind(ms_bytes, absent_hash)
				if absent_hash == ms_hdr.source_tree_root || in_ms {
					if !recipes_append_modus_source_objects(ms_bytes, ms_hdr, entries, &bundle_count) {
						return
					}
					modus_source_loaded = true
					continue
				}
			}
			if !recipes_fetch_bundle_object(absent_hash, &bundle_arena, entries, &bundle_count) {
				return
			}
			continue
		}
		system.memory_unmap(round_addr)
		system.close(round_mem)
		_ = fail("recipes.build_lexicon: lexicon.lex evaluation refused at line ", i64(header.line), ", column ", i64(header.column))
		return
	}
	if !evaluated {
		_ = fail("recipes.build_lexicon: lexicon.lex exceeded ", i64(RECIPES_TREE_FETCH_ROUNDS_MOST), " tree object fetch rounds")
		return
	}

	// 4. Register the evaluated recipe with recipes and build it.
	reg_args := [1]Value{{kind = .Bytes, record = eval_bytes}}
	reg_table_val := call_run("recipes.register_evaluation", reg_args[:])
	if failed {
		return
	}
	reg_table, has_reg := table_of(reg_table_val)
	if !has_reg || reg_table.rows < 1 || len(reg_table_val.record) < size_of(pr.Recipe_Reference) {
		_ = fail("recipes.register_evaluation: did not return a recipe hash")
		return
	}
	ref := (^pr.Recipe_Reference)(raw_data(table_row(reg_table, reg_table_val, 0)))^
	recipe_hash = blake3.Hash(ref.recipe_hash)
	disk_process.hash_write(&recipe_hex, recipe_hash)

	build_args := [2]Value{
		{kind = .Text, text = string(recipe_hex[:])},
		{kind = .Integer, integer = i64(mode)},
	}
	build_table_val := call_run("recipes.build_stored", build_args[:])
	if failed {
		return
	}
	build_table, has_build := table_of(build_table_val)
	if !has_build || build_table.rows < 1 || len(build_table_val.record) < size_of(pr.Recipe_Build_Row) {
		_ = fail("recipes.build_stored: did not return a build result row")
		return
	}
	row := (^pr.Recipe_Build_Row)(raw_data(table_row(build_table, build_table_val, 0)))^
	build_outcome, outcome_ok := pr.recipe_build_outcome_of_word(u64(row.outcome))
	if !outcome_ok {
		_ = fail("recipes.build_lexicon: recipes.build_stored returned an unknown build outcome")
		return
	}
	switch build_outcome {
	case .Built_Locally:
		outcome_label = "built"
	case .From_Cache:
		outcome_label = "cached"
	case .Building:
		outcome_label = "building"
	case .Refused, .None:
		_ = fail("recipes.build_lexicon: build was refused")
		return
	}
	disk_process.hash_write(&output_hex, blake3.Hash(row.output_hash))
	return outcome_label, recipe_hash, recipe_hex, output_hex, true
}

// recipes_build_lexicon_command evaluates a lexicon's lexicon.lex (with here()
// ingested into recipes's object store) through the isolated zero-grant
// declaration_eval call host, registers the evaluation with recipes, and runs
// recipes.build_stored in the requested build mode.
recipes_build_lexicon_command :: proc "contextless" (arguments: []Value) -> Value {
	lexicon := arguments[0].text
	mode_text := len(arguments) > 1 ? arguments[1].text : ""
	mode, mode_ok := recipes_build_mode_of_text(mode_text)
	if !mode_ok {
		return fail("recipes.build_lexicon: unknown build mode \"", mode_text, "\"; use prefer_cache, build_only, cache_only, or verify")
	}

	// 1. Freeze and ingest the lexicon's source tree into recipes so here()
	//    resolves to verified content-addressed objects.
	here_hash, ingested := recipes_ingest_store(lexicon)
	if !ingested {
		return {}
	}
	outcome_label, _, recipe_hex, out_hex, built := recipes_build_lexicon_inner(lexicon, mode, here_hash)
	if !built {
		return {}
	}
	columns := [3]Column{text_column("outcome", 16), text_column("recipe", 65), text_column("output", 65)}
	res_table, made := made_table("Lexicon_Build", columns[:])
	if !made {
		return fail("recipes.build_lexicon: the line has no room for the description of its result")
	}
	res_row := made_row(&res_table)
	made_text(&res_table, res_row, 0, outcome_label)
	made_text(&res_table, res_row, 1, string(recipe_hex[:]))
	made_text(&res_table, res_row, 2, string(out_hex[:]))
	return made_record(&res_table, "recipes.build_lexicon")
}

// recipes_provenance_lookup queries recipes.realisations() for target_hash and
// writes origin_label, output_hex, and signer_hex into caller-owned stack storage.
@(private = "file")
recipes_provenance_lookup :: proc "contextless" (caller: string, target_hash: blake3.Hash) -> (origin_label: string, out_hex: [64]u8, signer_hex: [64]u8, ok: bool) {
	table_val := call_run("recipes.realisations", nil)
	if failed {
		return
	}
	table, has_table := table_of(table_val)
	if !has_table {
		_ = fail(caller, ": recipes.realisations did not return a table")
		return
	}
	for index in 0 ..< table.rows {
		raw := table_row(table, table_val, index)
		if len(raw) < size_of(pr.Realisation_Row) {
			continue
		}
		row := (^pr.Realisation_Row)(raw_data(raw))^
		if blake3.Hash(row.recipe_hash) != target_hash {
			continue
		}
		origin, origin_ok := pr.provenance_origin_of_word(u64(row.origin))
		if !origin_ok {
			_ = fail(caller, ": realisation row carries an unknown origin")
			return
		}
		switch origin {
		case .Local_Build:
			origin_label = "local_build"
		case .Remote_Cache:
			origin_label = "remote_cache"
		case .Boot_Image:
			origin_label = "boot_image"
		case .None:
			_ = fail(caller, ": realisation row carries origin None")
			return
		}
		disk_process.hash_write(&out_hex, blake3.Hash(row.output_hash))
		disk_process.hash_write(&signer_hex, blake3.Hash(row.signer_public_key))
		return origin_label, out_hex, signer_hex, true
	}
	hash_hex: [64]u8
	disk_process.hash_write(&hash_hex, target_hash)
	_ = fail(caller, ": no realisation exists for recipe ", string(hash_hex[:]))
	return
}

// recipes_provenance_command queries recipes.realisations() for the named
// 64-hex recipe hash and returns a Provenance record with origin, output,
// and signer fields.
recipes_provenance_command :: proc "contextless" (arguments: []Value) -> Value {
	hex_arg := arguments[0].text
	target_hash, hash_ok := pr.hash_of_hexadecimal(transmute([]u8)hex_arg)
	if !hash_ok {
		return fail("recipes.provenance: expected 64 lowercase hexadecimal digits for the recipe hash")
	}
	origin_label, out_hex, signer_hex, ok := recipes_provenance_lookup("recipes.provenance", target_hash)
	if !ok {
		return {}
	}
	columns := [3]Column{text_column("origin", 16), text_column("output", 65), text_column("signer", 65)}
	res_table, made := made_table("Provenance", columns[:])
	if !made {
		return fail("recipes.provenance: the line has no room for the description of its result")
	}
	res_row := made_row(&res_table)
	made_text(&res_table, res_row, 0, origin_label)
	made_text(&res_table, res_row, 1, string(out_hex[:]))
	made_text(&res_table, res_row, 2, string(signer_hex[:]))
	return made_record(&res_table, "recipes.provenance")
}

// lexicons_install_command connects recipes when needed, ingests lexicon_name,
// evaluates and builds lexicon.lex in mode (default prefer_cache), validates
// and delivers the resulting module into module_files under lexicon_name, and
// returns a typed Lexicon_Install record with outcome, origin, signer, recipe,
// output, and module fields.
lexicons_install_command :: proc "contextless" (arguments: []Value) -> Value {
	lexicon_name := arguments[0].text
	if refusal := disk_process.nickname_refusal(lexicon_name, len(lexicon_name), 1, .Make); refusal.kind != 0 {
		return fail("lexicons.install: \"", lexicon_name, "\" cannot be used as a lexicon module nickname")
	}
	mode_text := len(arguments) > 1 ? arguments[1].text : ""
	mode, mode_ok := recipes_build_mode_of_text(mode_text)
	if !mode_ok {
		return fail("lexicons.install: unknown build mode \"", mode_text, "\"; use prefer_cache, build_only, cache_only, or verify")
	}
	if !recipes_ensure_connected() {
		return {}
	}
	here_hash, ingested := recipes_ingest_store(lexicon_name)
	if !ingested {
		return {}
	}
	outcome_label, recipe_hash, recipe_hex, output_hex, built := recipes_build_lexicon_inner(lexicon_name, mode, here_hash)
	if !built {
		return {}
	}
	if outcome_label == "building" {
		return fail("lexicons.install: build of \"", lexicon_name, "\" is still running and has no completed output yet")
	}
	deliver_args := [3]Value{
		{kind = .Text, text = string(output_hex[:])},
		{kind = .Text, text = "module"},
		{kind = .Text, text = lexicon_name},
	}
	delivered := recipes_deliver_module_command(deliver_args[:])
	if failed || delivered.kind != .Text || len(delivered.text) != disk_process.HASH_DIGITS {
		if !failed {
			return fail("lexicons.install: module delivery did not return a 64-digit module hash")
		}
		return {}
	}
	module_hex: [64]u8
	copy(module_hex[:], delivered.text)

	origin_label, _, signer_hex, prov_ok := recipes_provenance_lookup("lexicons.install", recipe_hash)
	if !prov_ok {
		return {}
	}
	signer_bytes, _ := pr.hash_of_hexadecimal(signer_hex[:])
	output_bytes, _ := pr.hash_of_hexadecimal(output_hex[:])
	// Keep the Lexicon_Install record within module.RECORD_SIZE_LIMIT (256 bytes):
	// outcome (16) + origin (16) + signer (32 Hash) + recipe (65 Text) +
	// output (32 Hash) + module (65 Text) = 226 bytes. recipe and module stay
	// Text so callers can pipe inst.recipe or pass inst.module to start_from_disk.
	columns := [6]Column{
		text_column("outcome", 16),
		text_column("origin", 16),
		{name = "signer", type = .Bytes, detail = blake3.HASH_SIZE, kind = .Hash},
		text_column("recipe", 65),
		{name = "output", type = .Bytes, detail = blake3.HASH_SIZE, kind = .Hash},
		text_column("module", 65),
	}
	res_table, made := made_table("Lexicon_Install", columns[:])
	if !made {
		return fail("lexicons.install: the line has no room for the description of its result")
	}
	res_row := made_row(&res_table)
	made_text(&res_table, res_row, 0, outcome_label)
	made_text(&res_table, res_row, 1, origin_label)
	if res_row != nil {
		copy(res_row[res_table.columns[2].offset:][:blake3.HASH_SIZE], signer_bytes[:])
		copy(res_row[res_table.columns[4].offset:][:blake3.HASH_SIZE], output_bytes[:])
	}
	made_text(&res_table, res_row, 3, string(recipe_hex[:]))
	made_text(&res_table, res_row, 5, string(module_hex[:]))
	return made_record(&res_table, "lexicons.install")
}

// recipes_deliver_module_command reads a verified output module from recipes
// (either a direct blob when entry_name is empty or a named entry of a
// verified Tree output, such as "module"), validates its module format, and
// stores it into module_files under nickname so start_from_disk or plans.apply
// can launch it by hash.
recipes_deliver_module_command :: proc "contextless" (arguments: []Value) -> Value {
	output_hex := arguments[0].text
	entry_name := arguments[1].text
	nickname := arguments[2].text
	if _, hash_ok := pr.hash_of_hexadecimal(transmute([]u8)output_hex); !hash_ok {
		return fail("recipes.deliver_module: argument 1 must be 64 lowercase hexadecimal digits")
	}
	if refusal := disk_process.nickname_refusal(nickname, len(nickname), 3, .Make); refusal.kind != 0 {
		return fail("recipes.deliver_module: \"", nickname, "\" is not a valid module nickname")
	}
	read_args := [3]Value{
		{kind = .Text, text = output_hex},
		{kind = .Text, text = entry_name},
		{},
	}
	size_val, mod_mem, read_ok := program_call_with_room("recipes.read_output", read_args[:], 2, PROGRAM_MODULE_FIRST_PAGES, PROGRAM_MODULE_BYTES_MOST)
	if !read_ok {
		return {}
	}
	defer system.close(mod_mem)
	if size_val.integer <= 0 || u64(size_val.integer) > PROGRAM_MODULE_BYTES_MOST {
		return fail("recipes.deliver_module: output size is out of range")
	}
	addr, map_status := system.memory_map(mod_mem, {})
	if map_status != .Succeeded {
		return fail("recipes.deliver_module: cannot map output module memory")
	}
	valid := module.validate(([^]u8)(addr)[:size_val.integer]) == .None
	system.memory_unmap(addr)
	if !valid {
		return fail("recipes.deliver_module: output bytes are not a valid modus module")
	}
	put_args := [3]Value{
		{kind = .Text, text = nickname},
		{kind = .Handle, integer = i64(mod_mem)},
		size_val,
	}
	digits := call_run("module_files.put", put_args[:])
	if failed {
		return {}
	}
	return digits
}

// Mirror of recipes_service.Collect_Result for decoding recipes.collect_garbage.
@(private = "file")
Recipes_Collect_Row :: struct {
	marked:  i64,
	kept:    i64,
	removed: i64,
}
#assert(size_of(Recipes_Collect_Row) == 24)

// recipes_ensure_connected_sandbox connects the console to the recipes service
// when needed and returns its 1-based sandbox number and boot-image module file.
// Matches an existing recipes sandbox even when process == 0 (after a service
// restart) so call_isolated reconnects it transparently through sandbox_start.
@(private = "file")
recipes_ensure_connected_sandbox :: proc "contextless" (caller: string) -> (sandbox_number: int, recipes_file: []u8, ok: bool) {
	for &item, index in sandboxes {
		if item.service && item.name == "recipes" {
			sandbox_number = index + 1
			break
		}
	}
	if sandbox_number == 0 {
		connect_args := [1]Value{{kind = .Text, text = "recipes"}}
		_ = connect_service(connect_args[:])
		if failed {
			return 0, nil, false
		}
		for &item, index in sandboxes {
			if item.service && item.name == "recipes" {
				sandbox_number = index + 1
				break
			}
		}
	}
	if sandbox_number == 0 {
		_ = fail(caller, ": the recipes service is not connected")
		return 0, nil, false
	}
	file, _, has_file := image_module_file("recipes")
	if !has_file {
		_ = fail(caller, ": the boot image has no module recipes")
		return 0, nil, false
	}
	return sandbox_number, file, true
}

// recipes_export_command builds a temporary Command descriptor for invoking one
// export of the connected recipes service directly through call_isolated without
// recursing into a built-in frontend of the same name.
@(private = "file")
recipes_export_command :: proc "contextless" (sandbox_number: int, recipes_file: []u8, export_name: string, display_name: string) -> (cmd: Command, ok: bool) {
	export_index := module.export_find(recipes_file, export_name)
	if export_index == 0 || !export_command_make(&cmd, recipes_file, export_index) {
		_ = fail(display_name, ": the recipes service does not export ", export_name)
		return {}, false
	}
	cmd.name = display_name
	cmd.sandbox = sandbox_number
	return cmd, true
}

// recipes_collect_garbage_command runs mark-and-sweep garbage collection over
// recipes's private store and reports marked, kept, and removed counts.
recipes_collect_garbage_command :: proc "contextless" (_: []Value) -> Value {
	sandbox_number, recipes_file, connected := recipes_ensure_connected_sandbox("recipes.collect_garbage")
	if !connected {
		return {}
	}
	cmd, cmd_ok := recipes_export_command(sandbox_number, recipes_file, "collect_garbage", "recipes.collect_garbage")
	if !cmd_ok {
		return {}
	}
	row_table := call_isolated(&cmd, nil)
	if failed {
		return {}
	}
	table, has_table := table_of(row_table)
	if !has_table || table.rows < 1 {
		return fail("recipes.collect_garbage: did not return a collection summary row")
	}
	raw := table_row(table, row_table, 0)
	if len(raw) < size_of(Recipes_Collect_Row) {
		return fail("recipes.collect_garbage: collection summary row is truncated")
	}
	row := (^Recipes_Collect_Row)(raw_data(raw))^
	return {kind = .Text, text = scratch_text("marked ", row.marked, " kept ", row.kept, " removed ", row.removed)}
}

// recipes_publisher_key_command connects recipes when needed and returns the
// caller principal's 64-hex Ed25519 cache publisher public key.
recipes_publisher_key_command :: proc "contextless" (_: []Value) -> Value {
	sandbox_number, recipes_file, connected := recipes_ensure_connected_sandbox("recipes.publisher_key")
	if !connected {
		return {}
	}
	cmd, cmd_ok := recipes_export_command(sandbox_number, recipes_file, "publisher_key", "recipes.publisher_key")
	if !cmd_ok {
		return {}
	}
	return call_isolated(&cmd, nil)
}

// recipes_configure_publisher_command validates a 64-hex non-zero Ed25519 seed,
// connects recipes when needed, stores the publisher key inside recipes, and
// returns only the 64-hex public key.
recipes_configure_publisher_command :: proc "contextless" (arguments: []Value) -> Value {
	seed_hex := arguments[0].text
	seed, seed_ok := pr.hash_of_hexadecimal(transmute([]u8)seed_hex)
	defer intrinsics.mem_zero_volatile(&seed[0], len(seed))
	if !seed_ok || object_cache.hash_is_zero(seed) {
		return fail("recipes.configure_publisher: argument 1 must be 64 non-zero lowercase hexadecimal digits")
	}
	sandbox_number, recipes_file, connected := recipes_ensure_connected_sandbox("recipes.configure_publisher")
	if !connected {
		return {}
	}
	cmd, cmd_ok := recipes_export_command(sandbox_number, recipes_file, "configure_publisher", "recipes.configure_publisher")
	if !cmd_ok {
		return {}
	}
	args := [1]Value{{kind = .Text, text = seed_hex}}
	return call_isolated(&cmd, args[:])
}

// recipes_publish_command validates a 64-hex recipe hash, connects recipes when
// needed, publishes the recipe's verified output closure and signed realisation
// to the caller principal's QUIC cache, and returns a typed Publish_Result record.
recipes_publish_command :: proc "contextless" (arguments: []Value) -> Value {
	recipe_hex_arg := arguments[0].text
	recipe_hash, hash_ok := pr.hash_of_hexadecimal(transmute([]u8)recipe_hex_arg)
	if !hash_ok || object_cache.hash_is_zero(recipe_hash) {
		return fail("recipes.publish: argument 1 must be 64 non-zero lowercase hexadecimal digits")
	}
	sandbox_number, recipes_file, connected := recipes_ensure_connected_sandbox("recipes.publish")
	if !connected {
		return {}
	}
	cmd, cmd_ok := recipes_export_command(sandbox_number, recipes_file, "publish", "recipes.publish")
	if !cmd_ok {
		return {}
	}
	args := [1]Value{{kind = .Text, text = recipe_hex_arg}}
	row_table := call_isolated(&cmd, args[:])
	if failed {
		return {}
	}
	table, has_table := table_of(row_table)
	if !has_table || table.rows < 1 {
		return fail("recipes.publish: did not return a publish summary row")
	}
	raw := table_row(table, row_table, 0)
	if len(raw) < size_of(pr.Publish_Row) {
		return fail("recipes.publish: publish summary row is truncated")
	}
	row := (^pr.Publish_Row)(raw_data(raw))^
	recipe_hex: [64]u8
	output_hex: [64]u8
	signer_hex: [64]u8
	disk_process.hash_write(&recipe_hex, blake3.Hash(row.recipe_hash))
	disk_process.hash_write(&output_hex, blake3.Hash(row.output_hash))
	disk_process.hash_write(&signer_hex, blake3.Hash(row.signer_public_key))

	columns := [6]Column{
		text_column("recipe", 65),
		text_column("output", 65),
		text_column("signer", 65),
		integer_column("objects_uploaded"),
		integer_column("objects_skipped"),
		integer_column("bytes_uploaded"),
	}
	res_table, made := made_table("Publish_Result", columns[:])
	if !made {
		return fail("recipes.publish: the line has no room for the description of its result")
	}
	res_row := made_row(&res_table)
	made_text(&res_table, res_row, 0, string(recipe_hex[:]))
	made_text(&res_table, res_row, 1, string(output_hex[:]))
	made_text(&res_table, res_row, 2, string(signer_hex[:]))
	made_integer(&res_table, res_row, 3, i64(min(row.objects_uploaded, u64(max(i64)))))
	made_integer(&res_table, res_row, 4, i64(min(row.objects_skipped, u64(max(i64)))))
	made_integer(&res_table, res_row, 5, i64(min(row.bytes_uploaded, u64(max(i64)))))
	return made_record(&res_table, "recipes.publish")
}
