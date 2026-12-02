#+build !freestanding
#+build !modus
package declaration_eval

import "core:fmt"
import "core:strings"
import "core:testing"
import "modus:contract/blake3"
import "modus:contract/tree_hash"
import "modus:contract/byte_order"

// declaration_path_valid refuses every hostile or non-.lex path and accepts
// valid relative paths inside a tree.
@(test)
declaration_paths_at_the_border :: proc(t: ^testing.T) {
	refused := [?]string {
		"",
		".lex",
		"/pins.lex",
		"pins.lex/",
		"a//b.lex",
		"./pins.lex",
		"../pins.lex",
		"a/../b.lex",
		"a/./b.lex",
		"a/..",
		"a\\b.lex",
		"pins.txt",
		"pins.lexx",
		"pins\x00.lex",
		"pins\n.lex",
		strings.concatenate({strings.repeat("a", DECLARATION_PATH_LIMIT - 3, context.temp_allocator), ".lex"}, context.temp_allocator),
	}
	for path in refused {
		testing.expectf(t, !declaration_path_valid(path), "%q must be refused", path)
	}
	exact_limit := strings.concatenate({strings.repeat("a", DECLARATION_PATH_LIMIT - 4, context.temp_allocator), ".lex"}, context.temp_allocator)
	testing.expect_value(t, len(exact_limit), DECLARATION_PATH_LIMIT)
	accepted := [?]string {
		"pins.lex",
		"lexicon.lex",
		"src/plan.lex",
		"a/b/c/mod.lex",
		"a..b.lex",
		exact_limit,
	}
	for path in accepted {
		testing.expectf(t, declaration_path_valid(path), "%q must be accepted", path)
	}
}

// bundle_validate refuses every damaged or hostile bundle before any lookup:
// overflow entry_count, unsorted entries, duplicates, unknown kind, bad flags,
// bad paths, and out-of-bounds offsets.
@(test)
bundle_refusals_at_the_border :: proc(t: ^testing.T) {
	// Empty and one byte below header size.
	testing.expect_value(t, bundle_validate(nil), Bundle_Refusal.Too_Small)
	small: [BUNDLE_HEADER_BYTES - 1]u8
	testing.expect_value(t, bundle_validate(small[:]), Bundle_Refusal.Too_Small)

	// Build a valid bundle (intentionally given unsorted input to verify bundle_write sorts).
	here := blake3.hash(transmute([]u8)string("tree"))
	decl_text := "{ b = 2 }"
	decl_hash := blake3.hash(transmute([]u8)decl_text)
	seed := u64(0xdeadbeefcafebabe)
	entries := [3]Bundle_Input_Entry {
		{kind = .Blob, hash = decl_hash, content = decl_text},
		{kind = .File_Path, path = "z.lex", content = "{ z = 9 }"},
		{kind = .File_Path, path = "pins.lex", content = "{ a = 1 }"},
	}
	buf: [1024]u8
	written, write_err := bundle_write(buf[:], entries[:], true, here, seed)
	testing.expect_value(t, write_err, Bundle_Refusal.None)
	testing.expect_value(t, bundle_validate(buf[:written]), Bundle_Refusal.None)
	testing.expect_value(t, bundle_hash_seed(buf[:written]), seed)

	// A byte of the 8 zero bytes, the first and the last.
	bad := make([]u8, written, context.temp_allocator)
	copy(bad, buf[:written])
	bad[0] ~= 0xff
	testing.expect_value(t, bundle_validate(bad), Bundle_Refusal.Bad_Reserved)
	copy(bad, buf[:written])
	bad[7] = 1
	testing.expect_value(t, bundle_validate(bad), Bundle_Refusal.Bad_Reserved)

	// Unknown flag bit.
	copy(bad, buf[:written])
	byte_order.write_u32_little_endian(bad, 12, 2)
	testing.expect_value(t, bundle_validate(bad), Bundle_Refusal.Bad_Flags)

	// Overflowing entry_count (max u32 and table larger than buffer).
	copy(bad, buf[:written])
	byte_order.write_u32_little_endian(bad, 8, max(u32))
	testing.expect_value(t, bundle_validate(bad), Bundle_Refusal.Entry_Out_Of_Bounds)
	copy(bad, buf[:written])
	byte_order.write_u32_little_endian(bad, 8, 100)
	testing.expect_value(t, bundle_validate(bad), Bundle_Refusal.Entry_Out_Of_Bounds)

	// Unknown entry kind enum word (0 and 99).
	for bad_kind in ([2]u8{0, 99}) {
		copy(bad, buf[:written])
		bad[BUNDLE_HEADER_BYTES] = bad_kind
		testing.expect_value(t, bundle_validate(bad), Bundle_Refusal.Unknown_Entry_Kind)
	}

	// Non-zero reserved byte.
	copy(bad, buf[:written])
	bad[BUNDLE_HEADER_BYTES + 1] = 1
	testing.expect_value(t, bundle_validate(bad), Bundle_Refusal.Bad_Reserved)

	// Out-of-bounds offset and overflowing length.
	copy(bad, buf[:written])
	byte_order.write_u32_little_endian(bad, BUNDLE_HEADER_BYTES + 12, u32(written) + 1)
	testing.expect_value(t, bundle_validate(bad), Bundle_Refusal.Entry_Out_Of_Bounds)

	copy(bad, buf[:written])
	byte_order.write_u32_little_endian(bad, BUNDLE_HEADER_BYTES + 16, max(u32))
	testing.expect_value(t, bundle_validate(bad), Bundle_Refusal.Entry_Out_Of_Bounds)

	// Unsorted entries on wire refused cleanly (swap slot 0 and slot 1).
	copy(bad, buf[:written])
	tmp: [BUNDLE_ENTRY_BYTES]u8
	copy(tmp[:], bad[BUNDLE_HEADER_BYTES:BUNDLE_HEADER_BYTES + BUNDLE_ENTRY_BYTES])
	copy(bad[BUNDLE_HEADER_BYTES:BUNDLE_HEADER_BYTES + BUNDLE_ENTRY_BYTES], bad[BUNDLE_HEADER_BYTES + BUNDLE_ENTRY_BYTES:BUNDLE_HEADER_BYTES + 2 * BUNDLE_ENTRY_BYTES])
	copy(bad[BUNDLE_HEADER_BYTES + BUNDLE_ENTRY_BYTES:BUNDLE_HEADER_BYTES + 2 * BUNDLE_ENTRY_BYTES], tmp[:])
	testing.expect_value(t, bundle_validate(bad), Bundle_Refusal.Unsorted_Entries)

	// Duplicate entries on wire refused cleanly (overwrite slot 1 with slot 0).
	copy(bad, buf[:written])
	copy(bad[BUNDLE_HEADER_BYTES + BUNDLE_ENTRY_BYTES:BUNDLE_HEADER_BYTES + 2 * BUNDLE_ENTRY_BYTES], bad[BUNDLE_HEADER_BYTES:BUNDLE_HEADER_BYTES + BUNDLE_ENTRY_BYTES])
	testing.expect_value(t, bundle_validate(bad), Bundle_Refusal.Duplicate_Entry)

	// Duplicate entries passed to bundle_write refused cleanly.
	dup_buf: [512]u8
	dup_entries := [2]Bundle_Input_Entry {
		{kind = .File_Path, path = "a.lex", content = "1"},
		{kind = .File_Path, path = "a.lex", content = "2"},
	}
	_, dup_err := bundle_write(dup_buf[:], dup_entries[:])
	testing.expect_value(t, dup_err, Bundle_Refusal.Duplicate_Entry)

	// Buffer too small and bad path refused by bundle_write.
	_, short_err := bundle_write(dup_buf[:written - 1], entries[:], true, here, seed)
	testing.expect_value(t, short_err, Bundle_Refusal.Buffer_Too_Small)
	bad_path_entries := [1]Bundle_Input_Entry{{kind = .File_Path, path = "../escape.lex", content = "1"}}
	_, path_err := bundle_write(dup_buf[:], bad_path_entries[:])
	testing.expect_value(t, path_err, Bundle_Refusal.Bad_Path)

	// Valid O(log N) lookup round-trip.
	got_here, has_here := bundle_here_hash(buf[:written])
	testing.expect(t, has_here && got_here == here)
	pins_src, pins_ok := bundle_lookup_path(buf[:written], "pins.lex")
	testing.expect(t, pins_ok && pins_src == "{ a = 1 }")
	z_src, z_ok := bundle_lookup_path(buf[:written], "z.lex")
	testing.expect(t, z_ok && z_src == "{ z = 9 }")
	decl_src, decl_found := bundle_lookup_object(buf[:written], .Blob, decl_hash)
	testing.expect(t, decl_found && string(decl_src) == "{ b = 2 }")
	_, missing_ok := bundle_lookup_path(buf[:written], "nope.lex")
	testing.expect(t, !missing_ok)
	// An object of another kind or of another hash is not found; a file
	// of the folder is no object.
	_, as_node := bundle_lookup_object(buf[:written], .Tree_Node, decl_hash)
	testing.expect(t, !as_node)
	_, other_hash := bundle_lookup_object(buf[:written], .Blob, here)
	testing.expect(t, !other_hash)
	_, folder_object := bundle_lookup_object(buf[:written], .Blob, blake3.hash(transmute([]u8)string("{ a = 1 }")))
	testing.expect(t, !folder_object)

	// A file of the folder whose hash bytes are not zero, and a file of a
	// tree with no valid path.
	file_slot := -1
	for index in 0 ..< 3 {
		if buf[BUNDLE_HEADER_BYTES + index * BUNDLE_ENTRY_BYTES] == u8(Bundle_Entry_Kind.File_Path) {
			file_slot = index
			break
		}
	}
	copy(bad, buf[:written])
	bad[BUNDLE_HEADER_BYTES + file_slot * BUNDLE_ENTRY_BYTES + 20] = 1
	testing.expect_value(t, bundle_validate(bad), Bundle_Refusal.Bad_Reserved)
	// An object with a path, an object whose bytes do not give its hash,
	// and a node that is no tree node: each refused at the write, and the
	// changed byte of an object refused at the border.
	object_with_path := [1]Bundle_Input_Entry{{kind = .Blob, hash = decl_hash, path = "lexicon.lex", content = decl_text}}
	_, object_path_err := bundle_write(dup_buf[:], object_with_path[:])
	testing.expect_value(t, object_path_err, Bundle_Refusal.Bad_Path)
	wrong_hash := [1]Bundle_Input_Entry{{kind = .Blob, hash = here, content = decl_text}}
	_, wrong_hash_err := bundle_write(dup_buf[:], wrong_hash[:])
	testing.expect_value(t, wrong_hash_err, Bundle_Refusal.Bad_Object_Hash)
	not_a_node := [1]Bundle_Input_Entry{{kind = .Tree_Node, hash = decl_hash, content = decl_text}}
	_, not_a_node_err := bundle_write(dup_buf[:], not_a_node[:])
	testing.expect_value(t, not_a_node_err, Bundle_Refusal.Bad_Object_Hash)
	object_slot := -1
	for index in 0 ..< 3 {
		if buf[BUNDLE_HEADER_BYTES + index * BUNDLE_ENTRY_BYTES] == u8(Bundle_Entry_Kind.Blob) {
			object_slot = index
			break
		}
	}
	copy(bad, buf[:written])
	content_offset := int(byte_order.read_u32_little_endian(bad, BUNDLE_HEADER_BYTES + object_slot * BUNDLE_ENTRY_BYTES + 12))
	bad[content_offset] ~= 1
	testing.expect_value(t, bundle_validate(bad), Bundle_Refusal.Bad_Object_Hash)
	copy(bad, buf[:written])
	byte_order.write_u32_little_endian(bad, BUNDLE_HEADER_BYTES + object_slot * BUNDLE_ENTRY_BYTES + 8, 1)
	testing.expect_value(t, bundle_validate(bad), Bundle_Refusal.Bad_Reserved)
}

// A tree node enters the bundle by its tree hash, and a node whose hash is
// another node's is refused.
@(test)
bundle_holds_tree_nodes :: proc(t: ^testing.T) {
	file := "{ a = 1 }"
	entry, _ := tree_hash.tree_entry_make(.Object, "lexicon.lex", blake3.hash(transmute([]u8)file))
	node: [tree_hash.HEADER_SIZE + tree_hash.ENTRY_SIZE_MOST]u8
	node_length, _ := tree_hash.tree_encode([]tree_hash.Tree_Entry{entry}, node[:])
	node_hash, _ := tree_hash.tree_hash(node[:node_length])
	entries := [2]Bundle_Input_Entry {
		{kind = .Tree_Node, hash = node_hash, content = string(node[:node_length])},
		{kind = .Blob, hash = blake3.hash(transmute([]u8)file), content = file},
	}
	buf: [1024]u8
	written, refusal := bundle_write(buf[:], entries[:])
	testing.expect_value(t, refusal, Bundle_Refusal.None)
	testing.expect_value(t, bundle_validate(buf[:written]), Bundle_Refusal.None)
	got, found := bundle_lookup_object(buf[:written], .Tree_Node, node_hash)
	testing.expect(t, found && string(got) == string(node[:node_length]))
	// The node under the hash of its file is refused.
	swapped := [1]Bundle_Input_Entry{{kind = .Tree_Node, hash = blake3.hash(transmute([]u8)file), content = string(node[:node_length])}}
	_, refusal = bundle_write(buf[:], swapped[:])
	testing.expect_value(t, refusal, Bundle_Refusal.Bad_Object_Hash)
}

// Bundles beyond the former 64-entry cap (e.g. 512 entries: 256 paths + 256
// hashes) write, validate, and look up cleanly in O(log N).
@(test)
bundle_scales_past_former_64_entry_cap :: proc(t: ^testing.T) {
	N :: 256
	entries := make([]Bundle_Input_Entry, 2 * N, context.temp_allocator)
	for i in 0 ..< N {
		// Reverse order so heapsort exercises every comparison path.
		idx := N - 1 - i
		entries[i] = {
			kind    = .File_Path,
			path    = fmt.aprintf("pkg/mod_%04d.lex", idx, allocator = context.temp_allocator),
			content = fmt.aprintf("{{ id = %d }}", idx, allocator = context.temp_allocator),
		}
		blob := fmt.aprintf("{{ h = %d }}", idx, allocator = context.temp_allocator)
		entries[N + i] = {
			kind    = .Blob,
			hash    = blake3.hash(transmute([]u8)blob),
			content = blob,
		}
	}
	buf := make([]u8, 256 * 1024, context.temp_allocator)
	written, err := bundle_write(buf, entries, hash_seed = 42)
	testing.expect_value(t, err, Bundle_Refusal.None)
	testing.expect_value(t, bundle_validate(buf[:written]), Bundle_Refusal.None)
	for i in 0 ..< N {
		path := fmt.aprintf("pkg/mod_%04d.lex", i, allocator = context.temp_allocator)
		want := fmt.aprintf("{{ id = %d }}", i, allocator = context.temp_allocator)
		got, ok := bundle_lookup_path(buf[:written], path)
		testing.expectf(t, ok && got == want, "path %s: got %q (%v), want %q", path, got, ok, want)

		want_h := fmt.aprintf("{{ h = %d }}", i, allocator = context.temp_allocator)
		h := blake3.hash(transmute([]u8)want_h)
		got_h, ok_h := bundle_lookup_object(buf[:written], .Blob, h)
		testing.expectf(t, ok_h && string(got_h) == want_h, "hash %d: got %q (%v), want %q", i, string(got_h), ok_h, want_h)
	}
}

// output_validate refuses every damaged output buffer and accepts valid
// canonical values and refusal records.
@(test)
output_validation_and_round_trip :: proc(t: ^testing.T) {
	buf: [512]u8
	writer := output_writer_start(buf[:], {status = .Ok, failure_kind = .None, steps_taken = 7})
	output_write_u8(&writer, u8(Value_Tag.Record))
	output_write_u32(&writer, 2)
	output_write_string(&writer, "a")
	output_write_integer(&writer, 42)
	output_write_string(&writer, "b")
	output_write_boolean(&writer, true)
	testing.expect(t, !writer.overflow)

	valid := buf[:writer.written]
	header, err := output_validate(valid)
	testing.expect_value(t, err, Output_Refusal.None)
	testing.expect_value(t, header.status, Output_Status.Ok)
	testing.expect_value(t, header.steps_taken, u32(7))

	// Truncated at every prefix.
	for cut in 0 ..< len(valid) {
		_, cut_err := output_validate(valid[:cut])
		testing.expectf(t, cut_err != .None, "prefix of %d bytes must be refused", cut)
	}

	// Trailing byte refused.
	buf[writer.written] = 0
	_, trailing_err := output_validate(buf[:writer.written + 1])
	testing.expect_value(t, trailing_err, Output_Refusal.Trailing_Bytes)

	// Unknown status, unknown failure kind, bad boolean, unknown value tag.
	bad := make([]u8, len(valid), context.temp_allocator)
	copy(bad, valid)
	bad[8] = 99
	_, err = output_validate(bad)
	testing.expect_value(t, err, Output_Refusal.Unknown_Status)

	copy(bad, valid)
	bad[9] = 99
	_, err = output_validate(bad)
	testing.expect_value(t, err, Output_Refusal.Unknown_Failure_Kind)

	copy(bad, valid)
	bad[OUTPUT_HEADER_BYTES] = 99
	_, err = output_validate(bad)
	testing.expect_value(t, err, Output_Refusal.Unknown_Value_Tag)

	// Integer_Unit round-trip and Bad_Integer_Unit refusal on wire.
	ubuf: [128]u8
	uw := output_writer_start(ubuf[:], {status = .Ok, failure_kind = .None, steps_taken = 1})
	output_write_integer_unit(&uw, 64, {kind = .Size, unit = 2}) // 64 MiB
	testing.expect(t, !uw.overflow)
	_, uerr := output_validate(ubuf[:uw.written])
	testing.expect_value(t, uerr, Output_Refusal.None)
	_, ur, hr := output_read_header(ubuf[:uw.written])
	testing.expect_value(t, hr, Output_Refusal.None)
	utag, tr := output_read_tag(&ur)
	testing.expect_value(t, tr, Output_Refusal.None)
	testing.expect_value(t, utag, Value_Tag.Integer_Unit)
	uv, uu, uref := output_read_integer_unit(&ur)
	testing.expect(t, uref == .None && uv == 64 && uu.kind == .Size && uu.unit == 2 && ur.offset == uw.written)

	// Corrupt unit byte past valid Size_Unit range -> Bad_Integer_Unit.
	ubuf[OUTPUT_HEADER_BYTES + 2] = 99
	_, bad_uerr := output_validate(ubuf[:uw.written])
	testing.expect_value(t, bad_uerr, Output_Refusal.Bad_Integer_Unit)

	copy(bad, valid)
	bad[len(bad) - 1] = 2 // boolean must be 0 or 1
	_, err = output_validate(bad)
	testing.expect_value(t, err, Output_Refusal.Bad_Boolean)

	// Unsorted record fields refused.
	unsorted_writer := output_writer_start(buf[:], {status = .Ok})
	output_write_u8(&unsorted_writer, u8(Value_Tag.Record))
	output_write_u32(&unsorted_writer, 2)
	output_write_string(&unsorted_writer, "z")
	output_write_integer(&unsorted_writer, 1)
	output_write_string(&unsorted_writer, "a")
	output_write_integer(&unsorted_writer, 2)
	_, err = output_validate(buf[:unsorted_writer.written])
	testing.expect_value(t, err, Output_Refusal.Unsorted_Record)

	// Refusal output round-trip.
	ref_len, ref_ok := output_write_refusal(buf[:], .Cycle_Detected, 12, 3, 9, "a")
	testing.expect(t, ref_ok)
	ref_header, ref_err := output_validate(buf[:ref_len])
	testing.expect_value(t, ref_err, Output_Refusal.None)
	testing.expect_value(t, ref_header.status, Output_Status.Refused)
	testing.expect_value(t, ref_header.failure_kind, Failure_Kind.Cycle_Detected)
	testing.expect_value(t, ref_header.line, u32(3))
	testing.expect_value(t, ref_header.column, u32(9))
}

// An input value crosses as its declaration reference: the tree and the
// overrides. The reader refuses a reference cut short and a count of
// overrides past the bytes, and reads one with an override.
@(test)
declaration_reference_output_reads :: proc(t: ^testing.T) {
	tree := blake3.hash(transmute([]u8)string("a tree of a lexicon"))
	buffer: [256]u8
	writer := output_writer_start(buffer[:], {status = .Ok})
	output_write_declaration_ref_head(&writer, tree, 0)
	testing.expect(t, !writer.overflow)
	whole := buffer[:writer.written]
	testing.expect_value(t, len(whole), OUTPUT_HEADER_BYTES + 1 + blake3.HASH_SIZE + 4)
	_, refusal := output_validate(whole)
	testing.expect_value(t, refusal, Output_Refusal.None)
	for cut in ([?]int{1, 4, 5, 4 + blake3.HASH_SIZE}) {
		_, refusal = output_validate(whole[:len(whole) - cut])
		testing.expectf(t, refusal == .Truncated, "cut %d: %v", cut, refusal)
	}
	// A count of overrides that no byte holds.
	counted := make([]u8, len(whole), context.temp_allocator)
	copy(counted, whole)
	byte_order.write_u32_little_endian(counted, len(counted) - 4, max(u32))
	_, refusal = output_validate(counted)
	testing.expect_value(t, refusal, Output_Refusal.Truncated)
	// One override, a path and a value: the form that the overrides take.
	writer = output_writer_start(buffer[:], {status = .Ok})
	output_write_u8(&writer, u8(Value_Tag.Declaration_Ref))
	output_write_bytes(&writer, tree[:])
	output_write_u32(&writer, 1)
	output_write_string(&writer, "inputs.modus")
	output_write_declaration_ref_head(&writer, tree, 0)
	_, refusal = output_validate(buffer[:writer.written])
	testing.expect_value(t, refusal, Output_Refusal.None)
}
