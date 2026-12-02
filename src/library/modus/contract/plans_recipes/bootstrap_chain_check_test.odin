#+build !freestanding
#+build !modus
package plans_recipes

import "core:slice"
import "core:testing"
import "modus:contract/blake3"

@(private = "file")
Fake_Realisation :: struct {
	recipe_hash: blake3.Hash,
	output_hash: blake3.Hash,
	present:     bool,
}

@(private = "file")
Fake_Object :: struct {
	hash:  blake3.Hash,
	bytes: []u8,
}

@(private = "file")
Fake_Chain_Store :: struct {
	realisations: [16]Fake_Realisation,
	real_count:   int,
	objects:      [16]Fake_Object,
	obj_count:    int,
}

@(private = "file")
fake_store_put :: proc(store: ^Fake_Chain_Store, recipe_hash: blake3.Hash, output_bytes: []u8) -> blake3.Hash {
	out_hash := blake3.hash(output_bytes)
	store.objects[store.obj_count] = {hash = out_hash, bytes = output_bytes}
	store.obj_count += 1
	store.realisations[store.real_count] = {recipe_hash = recipe_hash, output_hash = out_hash, present = true}
	store.real_count += 1
	return out_hash
}

@(private = "file")
fake_lookup :: proc "contextless" (data: rawptr, recipe_hash: blake3.Hash) -> (output_hash: blake3.Hash, found: bool) {
	store := (^Fake_Chain_Store)(data)
	for index in 0 ..< store.real_count {
		r := store.realisations[index]
		if r.present && r.recipe_hash == recipe_hash {
			return r.output_hash, true
		}
	}
	return {}, false
}

@(private = "file")
fake_read :: proc "contextless" (data: rawptr, output_hash: blake3.Hash, buffer: []u8) -> (bytes: []u8, ok: bool) {
	store := (^Fake_Chain_Store)(data)
	for index in 0 ..< store.obj_count {
		obj := store.objects[index]
		if obj.hash == output_hash {
			if len(obj.bytes) > len(buffer) {
				return nil, false
			}
			copy(buffer[:len(obj.bytes)], obj.bytes)
			return buffer[:len(obj.bytes)], true
		}
	}
	return nil, false
}

@(test)
bootstrap_chain_check_verifies_realisations_and_catches_faults :: proc(t: ^testing.T) {
	seed_bytes := [?]u8{0x4D, 0x4F, 0x44, 0x55, 0x01, 0x02, 0x03, 0x04}
	hex1_bytes := [?]u8{0x55, 0x48, 0x89, 0xE5, 0x31, 0xC0, 0x5D, 0xC3}
	hex2_bytes := [?]u8{0x41, 0x54, 0x53, 0x48, 0x83, 0xEC, 0x10, 0x90}

	r_hex0 := blake3.hash(transmute([]u8)string("recipe-hex0"))
	r_hex1 := blake3.hash(transmute([]u8)string("recipe-hex1"))
	r_hex1_fp := blake3.hash(transmute([]u8)string("recipe-hex1-fp"))
	r_hex2 := blake3.hash(transmute([]u8)string("recipe-hex2"))
	r_hex2_fp := blake3.hash(transmute([]u8)string("recipe-hex2-fp"))

	store: Fake_Chain_Store
	seed_hash := fake_store_put(&store, r_hex0, seed_bytes[:])
	_ = fake_store_put(&store, r_hex1, hex1_bytes[:])
	_ = fake_store_put(&store, r_hex1_fp, hex1_bytes[:])
	_ = fake_store_put(&store, r_hex2, hex2_bytes[:])
	_ = fake_store_put(&store, r_hex2_fp, hex2_bytes[:])

	stages := [?]Bootstrap_Chain_Stage {
		{name = "hex0", recipe_hash = r_hex0, kind = .Equals_Hash, expected_hash = seed_hash, expected_bytes = seed_bytes[:]},
		{name = "hex1", recipe_hash = r_hex1, kind = .Present},
		{name = "hex1_fixed_point", recipe_hash = r_hex1_fp, kind = .Equals_Stage, target_index = 1},
		{name = "hex2", recipe_hash = r_hex2, kind = .Present},
		{name = "hex2_fixed_point", recipe_hash = r_hex2_fp, kind = .Equals_Stage, target_index = 3},
	}

	reader := Bootstrap_Chain_Reader{data = &store, lookup_realisation = fake_lookup, read_output = fake_read}
	actual_buf: [64]u8
	expected_buf: [64]u8
	resolved: [8]blake3.Hash

	// Happy path: every stage realised and matching.
	ok_rep := bootstrap_chain_check(stages[:], reader, actual_buf[:], expected_buf[:], resolved[:])
	testing.expect_value(t, ok_rep.status, Bootstrap_Chain_Status.Ok)
	testing.expect_value(t, ok_rep.stages_checked, len(stages))

	// Empty chain refused.
	empty_rep := bootstrap_chain_check(nil, reader, actual_buf[:], expected_buf[:], resolved[:])
	testing.expect_value(t, empty_rep.status, Bootstrap_Chain_Status.Empty_Chain)

	// Missing realisation fails naming that exact stage (never compares absent == absent).
	store.realisations[3].present = false
	store.realisations[4].present = false
	miss_rep := bootstrap_chain_check(stages[:], reader, actual_buf[:], expected_buf[:], resolved[:])
	testing.expect_value(t, miss_rep.status, Bootstrap_Chain_Status.Missing_Realisation)
	testing.expect_value(t, miss_rep.failed_stage_name, "hex2")
	testing.expect_value(t, miss_rep.failed_stage_index, 3)
	store.realisations[3].present = true
	store.realisations[4].present = true

	// One changed byte in stored output object (realisation record unchanged): Output_Damaged naming stage.
	corrupted_hex1 := slice.clone(hex1_bytes[:], context.temp_allocator)
	corrupted_hex1[5] ~= 0x01
	store.objects[1].bytes = corrupted_hex1
	dmg_rep := bootstrap_chain_check(stages[:], reader, actual_buf[:], expected_buf[:], resolved[:])
	testing.expect_value(t, dmg_rep.status, Bootstrap_Chain_Status.Output_Damaged)
	testing.expect_value(t, dmg_rep.failed_stage_name, "hex1")
	store.objects[1].bytes = hex1_bytes[:]

	// One changed byte in fixed-point stage output with matching realisation hash: Hash_Mismatch + exact byte offset.
	mutated_hex2 := slice.clone(hex2_bytes[:], context.temp_allocator)
	mutated_hex2[6] ~= 0x80
	mutated_hash := blake3.hash(mutated_hex2)
	store.objects[4] = {hash = mutated_hash, bytes = mutated_hex2}
	store.realisations[4].output_hash = mutated_hash
	mis_rep := bootstrap_chain_check(stages[:], reader, actual_buf[:], expected_buf[:], resolved[:])
	testing.expect_value(t, mis_rep.status, Bootstrap_Chain_Status.Hash_Mismatch)
	testing.expect_value(t, mis_rep.failed_stage_name, "hex2_fixed_point")
	testing.expect_value(t, mis_rep.compared_stage_name, "hex2")
	testing.expect_value(t, mis_rep.first_different_byte, 6)
	testing.expect(t, mis_rep.has_byte_values)
	testing.expect_value(t, mis_rep.expected_byte, hex2_bytes[6])
	testing.expect_value(t, mis_rep.actual_byte, mutated_hex2[6])
	store.objects[4] = {hash = blake3.hash(hex2_bytes[:]), bytes = hex2_bytes[:]}
	store.realisations[4].output_hash = store.objects[4].hash

	// One changed byte in seed fixed point (.Equals_Hash): Hash_Mismatch naming "hex0" and exact offset.
	mutated_seed := slice.clone(seed_bytes[:], context.temp_allocator)
	mutated_seed[0] ~= 0xFF
	mutated_seed_hash := blake3.hash(mutated_seed)
	store.objects[0] = {hash = mutated_seed_hash, bytes = mutated_seed}
	store.realisations[0].output_hash = mutated_seed_hash
	seed_rep := bootstrap_chain_check(stages[:], reader, actual_buf[:], expected_buf[:], resolved[:])
	testing.expect_value(t, seed_rep.status, Bootstrap_Chain_Status.Hash_Mismatch)
	testing.expect_value(t, seed_rep.failed_stage_name, "hex0")
	testing.expect_value(t, seed_rep.first_different_byte, 0)
	testing.expect(t, seed_rep.has_byte_values)
	testing.expect_value(t, seed_rep.expected_byte, seed_bytes[0])
	testing.expect_value(t, seed_rep.actual_byte, mutated_seed[0])
}
