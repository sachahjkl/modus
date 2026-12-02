#+build !freestanding
#+build !modus
package modus_source

import "core:testing"
import "modus:contract/blake3"
import "modus:contract/byte_order"
import "modus:contract/tree_hash"

@(private = "file")
test_hash :: proc(label: string) -> blake3.Hash {
	return blake3.hash(transmute([]u8)label)
}

@(private = "file")
make_tree_node :: proc(buf: []u8, name: string, target: blake3.Hash) -> (node: []u8, hash: blake3.Hash) {
	entry, _ := tree_hash.tree_entry_make(.Object, name, target)
	written, _ := tree_hash.tree_encode([]tree_hash.Tree_Entry{entry}, buf)
	hash, _ = tree_hash.tree_hash(buf[:written])
	return buf[:written], hash
}

@(test)
modus_source_refuses_corrupt_and_invalid_inputs_then_round_trips :: proc(t: ^testing.T) {
	blob_bytes := transmute([]u8)string("lexicon { source = here(), outputs = {} }\n")
	blob_hash := blake3.hash(blob_bytes)
	node_buf: [tree_hash.HEADER_SIZE + tree_hash.ENTRY_SIZE_MOST]u8
	node_bytes, node_hash := make_tree_node(node_buf[:], "lexicon.lex", blob_hash)

	r_low := Realisation_Entry{recipe_hash = test_hash("recipe_a"), module_hash = test_hash("mod_a")}
	r_high := Realisation_Entry{recipe_hash = test_hash("recipe_b"), module_hash = test_hash("mod_b")}
	if hash_compare(r_low.recipe_hash, r_high.recipe_hash) > 0 {
		r_low, r_high = r_high, r_low
	}
	reals := [?]Realisation_Entry{r_low, r_high}
	objs := [?]Object_Entry{
		{kind = .Tree_Node, hash = node_hash, bytes = node_bytes},
		{kind = .Blob, hash = blob_hash, bytes = blob_bytes},
	}

	need, ok := encoded_size(reals[:], objs[:])
	testing.expect(t, ok && need > HEADER_BYTES)
	buf := make([]u8, need, context.temp_allocator)

	// Encode refusals first.
	_, ref := encode(buf, {}, reals[:], objs[:])
	testing.expect_value(t, ref, Refusal.Zero_Hash)

	_, ref = encode(buf[:need - 1], node_hash, reals[:], objs[:])
	testing.expect_value(t, ref, Refusal.Buffer_Too_Small)

	unsorted_reals := [?]Realisation_Entry{r_high, r_low}
	_, ref = encode(buf, node_hash, unsorted_reals[:], objs[:])
	testing.expect_value(t, ref, Refusal.Unsorted_Entries)

	dup_reals := [?]Realisation_Entry{r_low, r_low}
	_, ref = encode(buf, node_hash, dup_reals[:], objs[:])
	testing.expect_value(t, ref, Refusal.Duplicate_Entry)

	bad_obj := [?]Object_Entry{{kind = .Blob, hash = node_hash, bytes = blob_bytes}}
	_, ref = encode(buf, node_hash, reals[:], bad_obj[:])
	testing.expect_value(t, ref, Refusal.Bad_Object_Hash)

	bad_kind := [?]Object_Entry{{kind = Object_Kind(99), hash = blob_hash, bytes = blob_bytes}}
	_, ref = encode(buf, node_hash, reals[:], bad_kind[:])
	testing.expect_value(t, ref, Refusal.Unknown_Object_Kind)

	// Valid encode and round-trip lookups.
	written, encode_ref := encode(buf, node_hash, reals[:], objs[:])
	testing.expect_value(t, encode_ref, Refusal.None)
	testing.expect_value(t, written, need)

	hdr, val_ref := validate(buf[:written])
	testing.expect_value(t, val_ref, Refusal.None)
	testing.expect_value(t, hdr.source_tree_root, node_hash)
	testing.expect_value(t, hdr.realisation_count, u32(2))
	testing.expect_value(t, hdr.object_count, u32(2))

	m_low, found_low := find_realisation(buf[:written], r_low.recipe_hash)
	testing.expect(t, found_low && m_low == r_low.module_hash)
	m_high, found_high := find_realisation(buf[:written], r_high.recipe_hash)
	testing.expect(t, found_high && m_high == r_high.module_hash)
	_, found_missing := find_realisation(buf[:written], test_hash("absent"))
	testing.expect(t, !found_missing)

	got_node, has_node := find_object(buf[:written], .Tree_Node, node_hash)
	testing.expect(t, has_node && string(got_node) == string(node_bytes))
	got_blob, has_blob := find_object(buf[:written], .Blob, blob_hash)
	testing.expect(t, has_blob && string(got_blob) == string(blob_bytes))
	any_blob, has_any := find_object_any_kind(buf[:written], blob_hash)
	testing.expect(t, has_any && any_blob.kind == .Blob && string(any_blob.bytes) == string(blob_bytes))
	_, wrong_kind := find_object(buf[:written], .Blob, node_hash)
	testing.expect(t, !wrong_kind)

	// Validate refusals on mutated wire bytes.
	_, ref = validate(buf[:HEADER_BYTES - 1])
	testing.expect_value(t, ref, Refusal.Too_Small)

	mutated := make([]u8, written, context.temp_allocator)
	copy(mutated, buf[:written])
	mutated[0] = 'X'
	_, ref = validate(mutated)
	testing.expect_value(t, ref, Refusal.Bad_Header)

	copy(mutated, buf[:written])
	byte_order.write_u32_little_endian(mutated, 8, 2) // wrong version
	_, ref = validate(mutated)
	testing.expect_value(t, ref, Refusal.Bad_Header)

	copy(mutated, buf[:written])
	byte_order.write_u32_little_endian(mutated, 12, 1) // non-zero reserved
	_, ref = validate(mutated)
	testing.expect_value(t, ref, Refusal.Bad_Reserved)

	copy(mutated, buf[:written])
	mutated[written - 1] ~= 0x01 // corrupt last byte of payload
	_, ref = validate(mutated)
	testing.expect_value(t, ref, Refusal.Bad_Object_Hash)
}
