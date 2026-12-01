package cache_server

import "core:os"
import "core:slice"
import "core:testing"
import "modus:contract/blake3"
import "modus:contract/byte_order"
import "modus:contract/format_header"
import "modus:contract/object_cache"

@(private = "file")
build_host_outboard :: proc(t: ^testing.T, data: []u8) -> (root: blake3.Hash, outboard: [][object_cache.OUTBOARD_ENTRY_SIZE]u8) {
	builder, ok := object_cache.frame_tree_builder_start(u64(len(data)))
	testing.expect(t, ok)
	outboard = make([][object_cache.OUTBOARD_ENTRY_SIZE]u8, int(builder.frame_count - 1), context.temp_allocator)
	for idx in u64(0) ..< builder.frame_count {
		flen, len_ok := object_cache.object_frame_length(u64(len(data)), idx)
		testing.expect(t, len_ok)
		start := int(idx * object_cache.FRAME_PAYLOAD_BYTES)
		parents: [object_cache.MAX_PROOF_DEPTH]object_cache.Frame_Parent
		pcount, add_ok := object_cache.frame_tree_builder_add(&builder, data[start:start + int(flen)], &parents)
		testing.expect(t, add_ok)
		for p in parents[:pcount] {
			outboard[int(p.index)] = object_cache.frame_parent_entry(p)
		}
	}
	testing.expect(t, builder.finished)
	return builder.root, outboard
}

@(private = "file")
host_frame_proof :: proc(
	t: ^testing.T,
	frame_count: u64,
	frame_index: u64,
	outboard: [][object_cache.OUTBOARD_ENTRY_SIZE]u8,
	dst: []u8,
) -> []u8 {
	path, ok := object_cache.object_frame_path(frame_count, frame_index)
	testing.expect(t, ok)
	for level in 0 ..< path.depth {
		sibling := object_cache.frame_proof_entry(outboard[int(path.parent_index[level])], path.in_left[level])
		copy(dst[level * object_cache.PROOF_ENTRY_SIZE:(level + 1) * object_cache.PROOF_ENTRY_SIZE], sibling[:])
	}
	return dst[:path.depth * object_cache.PROOF_ENTRY_SIZE]
}

@(test)
resumable_upload_interrupt_resume_refusal_and_commit :: proc(t: ^testing.T) {
	dir := make_temp_store_dir(t)
	defer {
		os.remove_all(dir)
		delete(dir)
	}

	server, opened := cache_server_open(dir, nil)
	testing.expect(t, opened)
	defer cache_server_destroy(&server)

	// 3 frames: 2 full 1 MiB frames + 19_001-byte tail.
	total_size := int(2 * object_cache.FRAME_PAYLOAD_BYTES + 19_001)
	blob := make([]u8, total_size)
	defer delete(blob)
	for i in 0 ..< total_size {
		blob[i] = u8((i * 113 + 7) & 0xFF)
	}
	root, outboard := build_host_outboard(t, blob)
	proof_buf: [object_cache.MAX_PROOF_DEPTH * object_cache.PROOF_ENTRY_SIZE]u8

	// Phase 1: open upload, send frame 0 and frame 1, then simulate disconnect by closing handle.
	h1, open_ref1, ok1 := resumable_upload_open(&server, .Blob, root, u64(total_size))
	testing.expect(t, ok1)
	testing.expect_value(t, open_ref1, object_cache.Resumable_Put_Refusal.None)

	p0 := host_frame_proof(t, 3, 0, outboard, proof_buf[:])
	ref0, done0 := resumable_upload_write_frame(&h1, 0, p0, blob[:object_cache.FRAME_PAYLOAD_BYTES])
	testing.expect_value(t, ref0, object_cache.Resumable_Put_Refusal.None)
	testing.expect(t, !done0)

	p1 := host_frame_proof(t, 3, 1, outboard, proof_buf[:])
	ref1, done1 := resumable_upload_write_frame(&h1, 1, p1, blob[object_cache.FRAME_PAYLOAD_BYTES:2 * object_cache.FRAME_PAYLOAD_BYTES])
	testing.expect_value(t, ref1, object_cache.Resumable_Put_Refusal.None)
	testing.expect(t, !done1)
	testing.expect(t, !cache_server_has(&server, root), "incomplete resumable upload must not appear in objects/")
	resumable_upload_close(&h1)

	// Phase 2: resume from durable .part + .state -> resume offset must be exactly 2 MiB.
	h2, open_ref2, ok2 := resumable_upload_open(&server, .Blob, root, u64(total_size))
	testing.expect(t, ok2)
	testing.expect_value(t, open_ref2, object_cache.Resumable_Put_Refusal.None)
	defer resumable_upload_close(&h2)

	resume_off, off_ok := object_cache.resumable_put_resume_offset(&h2.session)
	testing.expect(t, off_ok)
	testing.expect_value(t, resume_off, u64(2 * object_cache.FRAME_PAYLOAD_BYTES))

	// Re-sending already-verified frame 0 is refused with Frame_Conflict.
	p0_again := host_frame_proof(t, 3, 0, outboard, proof_buf[:])
	dup_ref, dup_done := resumable_upload_write_frame(&h2, 0, p0_again, blob[:object_cache.FRAME_PAYLOAD_BYTES])
	testing.expect_value(t, dup_ref, object_cache.Resumable_Put_Refusal.Frame_Conflict)
	testing.expect(t, !dup_done)

	// Sending a tampered final frame 2 is refused with Hash_Mismatch and commits nothing.
	p2 := host_frame_proof(t, 3, 2, outboard, proof_buf[:])
	bad_tail := make([]u8, 19_001)
	defer delete(bad_tail)
	copy(bad_tail, blob[2 * object_cache.FRAME_PAYLOAD_BYTES:])
	bad_tail[42] ~= 0xFF
	bad_ref, bad_done := resumable_upload_write_frame(&h2, 2, p2, bad_tail)
	testing.expect_value(t, bad_ref, object_cache.Resumable_Put_Refusal.Hash_Mismatch)
	testing.expect(t, !bad_done)
	testing.expect(t, !cache_server_has(&server, root))

	// Sending valid final frame 2 completes upload and commits objects/<hex> + outboards/<hex>.
	ref2, done2 := resumable_upload_write_frame(&h2, 2, p2, blob[2 * object_cache.FRAME_PAYLOAD_BYTES:])
	testing.expect_value(t, ref2, object_cache.Resumable_Put_Refusal.None)
	testing.expect(t, done2)
	testing.expect(t, cache_server_has(&server, root))

	hex := hash_to_hex(root)
	stored, found, read_ok := store_read_by_hex(&server, .Objects, string(hex[:]), context.allocator)
	defer delete(stored)
	testing.expect(t, read_ok && found)
	testing.expect(t, slice.equal(stored, blob))

	ob_path, ob_ok := store_path_for_hex(server.root_directory, .Outboards, string(hex[:]), context.temp_allocator)
	testing.expect(t, ob_ok && os.exists(ob_path))
}

@(test)
resumable_upload_rejects_corrupt_bitmap_state_and_commits_single_frame_and_empty :: proc(t: ^testing.T) {
	dir := make_temp_store_dir(t)
	defer {
		os.remove_all(dir)
		delete(dir)
	}
	server, opened := cache_server_open(dir, nil)
	testing.expect(t, opened)
	defer cache_server_destroy(&server)

	// Corrupt bitmap states must be refused by decode_resumable_state.
	fake_hash := blake3.hash(transmute([]u8)string("bitmap-invariant-test"))
	total_size := u64(3 * object_cache.FRAME_PAYLOAD_BYTES)
	base: object_cache.Resumable_Put_Session
	testing.expect_value(t, object_cache.resumable_put_init(&base, .Blob, fake_hash, total_size), object_cache.Resumable_Put_Refusal.None)

	raw: [RESUMABLE_STATE_SIZE]u8
	decoded: object_cache.Resumable_Put_Session

	// Each case of the format header of the state: the version 0, one
	// before, one after, the largest u32, another magic and 11 bytes are
	// refused; the state of base reads.
	encode_resumable_state(&base, &raw)
	for header_case in format_header.Header_Case {
		changed := raw
		testing.expectf(t, !decode_resumable_state(format_header.header_case_write(changed[:], .Resumable_Put_State, header_case), .Blob, fake_hash, total_size, &decoded), "%v: taken", header_case)
	}
	testing.expect(t, decode_resumable_state(raw[:], .Blob, fake_hash, total_size, &decoded))

	// 1. Bit 0 set while contiguous < frame_count -> refused.
	bad_bit0 := base
	bad_bit0.received_count = 1
	bad_bit0.received_bitmap[0] = 1
	encode_resumable_state(&bad_bit0, &raw)
	testing.expect(t, !decode_resumable_state(raw[:], .Blob, fake_hash, total_size, &decoded))

	// 2. Bit set past frame_count - contiguous -> refused.
	bad_past := base
	bad_past.received_count = 1
	bad_past.received_bitmap[0] = u64(1) << 3
	encode_resumable_state(&bad_past, &raw)
	testing.expect(t, !decode_resumable_state(raw[:], .Blob, fake_hash, total_size, &decoded))

	// 3. Popcount mismatch (received_count disagrees with bitmap bits) -> refused.
	bad_pop := base
	bad_pop.received_count = 2
	bad_pop.received_bitmap[0] = u64(1) << 1
	encode_resumable_state(&bad_pop, &raw)
	testing.expect(t, !decode_resumable_state(raw[:], .Blob, fake_hash, total_size, &decoded))

	// 4. Valid 0-byte blob upload verifies on-disk .part and commits cleanly.
	empty_hash := blake3.hash(nil)
	h_empty, ref_e, ok_e := resumable_upload_open(&server, .Blob, empty_hash, 0)
	testing.expect(t, ok_e && ref_e == .None)
	defer resumable_upload_close(&h_empty)
	wref_e, done_e := resumable_upload_write_frame(&h_empty, 0, nil, nil)
	testing.expect_value(t, wref_e, object_cache.Resumable_Put_Refusal.None)
	testing.expect(t, done_e)
	testing.expect(t, cache_server_has(&server, empty_hash))

	// 5. Valid single-frame small blob commits cleanly.
	small := transmute([]u8)string("single-frame-resumable-object")
	small_hash := blake3.hash(small)
	h_small, ref_s, ok_s := resumable_upload_open(&server, .Blob, small_hash, u64(len(small)))
	testing.expect(t, ok_s && ref_s == .None)
	defer resumable_upload_close(&h_small)
	wref_s, done_s := resumable_upload_write_frame(&h_small, 0, nil, small)
	testing.expect_value(t, wref_s, object_cache.Resumable_Put_Refusal.None)
	testing.expect(t, done_s)
	testing.expect(t, cache_server_has(&server, small_hash))
}

// The state file is read only with the format header of this system: another
// magic, another version, or too few bytes is refused, and the good file is
// read.
@(test)
resumable_state_refuses_other_format_header :: proc(t: ^testing.T) {
	fake_hash := blake3.hash(transmute([]u8)string("format-header-test"))
	total_size := u64(3 * object_cache.FRAME_PAYLOAD_BYTES)
	base: object_cache.Resumable_Put_Session
	testing.expect_value(t, object_cache.resumable_put_init(&base, .Blob, fake_hash, total_size), object_cache.Resumable_Put_Refusal.None)
	good: [RESUMABLE_STATE_SIZE]u8
	encode_resumable_state(&base, &good)
	decoded: object_cache.Resumable_Put_Session

	damaged := good
	damaged[0] = 'X'
	testing.expect(t, !decode_resumable_state(damaged[:], .Blob, fake_hash, total_size, &decoded))
	for version in ([]u32{0, format_header.identity(.Resumable_Put_State).version - 1, format_header.identity(.Resumable_Put_State).version + 1, max(u32)}) {
		damaged = good
		byte_order.write_u32_little_endian(damaged[:], format_header.VERSION_OFFSET, version)
		testing.expect(t, !decode_resumable_state(damaged[:], .Blob, fake_hash, total_size, &decoded))
	}
	testing.expect(t, !decode_resumable_state(good[:format_header.HEADER_SIZE - 1], .Blob, fake_hash, total_size, &decoded))
	testing.expect(t, decode_resumable_state(good[:], .Blob, fake_hash, total_size, &decoded))
}
