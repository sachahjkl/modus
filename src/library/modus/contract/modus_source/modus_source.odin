// Contract for the boot-image resource `modus_source`
// (src/md/features/lexicon_inputs.md, "The catalog of modus is an output of
// the lexicon of modus"): the root tree hash of the source of modus, the
// unsigned Boot_Image realisations of the module recipes shipped in that boot
// image, and the source tree objects reached by evaluating `catalog`.
//
// Format (little-endian, zero padding):
//   [0..12)   format_header.Header ("MODUSSRC", version 1)
//   [12..16)  reserved (0)
//   [16..48)  source_tree_root (non-zero BLAKE3 tree hash)
//   [48..52)  realisation_count (u32)
//   [52..56)  object_count (u32)
//   Table 1:  realisation_count * 64-byte Realisation_Entry, sorted ascending
//             and unique by recipe_hash:
//               [0..32)  recipe_hash (non-zero)
//               [32..64) module_hash (non-zero)
//   Table 2:  object_count * 48-byte Object_Entry, sorted ascending and unique
//             by (kind, hash):
//               [0]      kind (Object_Kind: 1 = Tree_Node, 2 = Blob)
//               [1..4)   pad (0)
//               [4..8)   data_offset (u32, byte offset from start of resource)
//               [8..12)  data_length (u32)
//               [12..16) reserved (0)
//               [16..48) hash (non-zero)
//   Payload:  contiguous object bytes referenced by Table 2.
//
// This is a contract package: it imports no support package, calls no kernel
// operation, and allocates no memory.
package modus_source

import "modus:contract/blake3"
import "modus:contract/byte_order"
import "modus:contract/enum_word"
import "modus:contract/format_header"
import "modus:contract/tree_hash"

// Name of the resource entry in a boot image.
RESOURCE_NAME :: "modus_source"

// Format properties.
HEADER_BYTES :: 56
REALISATION_ENTRY_BYTES :: 64
OBJECT_ENTRY_BYTES :: 48

// Kind of a reached source object stored in Table 2.
Object_Kind :: enum u8 {
	Tree_Node = 1,
	Blob      = 2,
}

// Why a modus_source resource or encode request is refused at the border.
Refusal :: enum u8 {
	None                  = 0,
	Too_Small             = 1,
	Bad_Header            = 2,
	Bad_Reserved          = 3,
	Zero_Hash             = 4,
	Entry_Out_Of_Bounds   = 5,
	Unknown_Object_Kind   = 6,
	Unsorted_Entries      = 7,
	Duplicate_Entry       = 8,
	Bad_Object_Hash       = 9,
	Buffer_Too_Small      = 10,
}

// Decoded header of a modus_source resource.
Header :: struct {
	source_tree_root:  blake3.Hash,
	realisation_count: u32,
	object_count:      u32,
}

// One Boot_Image module recipe realisation: its module recipe hash and the
// BLAKE3 hash of the module file shipped in the boot image.
Realisation_Entry :: struct {
	recipe_hash: blake3.Hash,
	module_hash: blake3.Hash,
}

// One reached source object (tree node or file blob) for encoding or reading.
Object_Entry :: struct {
	kind:  Object_Kind,
	hash:  blake3.Hash,
	bytes: []u8,
}

@(private)
hash_is_zero :: proc "contextless" (h: blake3.Hash) -> bool {
	acc := u8(0)
	for b in h {
		acc |= b
	}
	return acc == 0
}

@(private)
hash_compare :: proc "contextless" (a, b: blake3.Hash) -> int {
	for i in 0 ..< blake3.HASH_SIZE {
		if a[i] < b[i] {
			return -1
		}
		if a[i] > b[i] {
			return 1
		}
	}
	return 0
}

@(private)
object_key_compare :: proc "contextless" (a_kind: Object_Kind, a_hash: blake3.Hash, b_kind: Object_Kind, b_hash: blake3.Hash) -> int {
	if a_kind != b_kind {
		return a_kind < b_kind ? -1 : 1
	}
	return hash_compare(a_hash, b_hash)
}

@(private)
object_hash_matches :: proc "contextless" (kind: Object_Kind, expected: blake3.Hash, bytes: []u8) -> bool {
	switch kind {
	case .Tree_Node:
		computed, ref := tree_hash.tree_hash(bytes)
		return ref == .None && computed == expected
	case .Blob:
		return blake3.hash(bytes) == expected
	}
	return false
}

@(private)
range_fits :: proc "contextless" (offset, length: u32, min_offset, total: int) -> bool {
	if u64(offset) < u64(min_offset) || u64(offset) > u64(total) {
		return false
	}
	return u64(length) <= u64(total) - u64(offset)
}

// encoded_size computes the exact byte size required to encode realisations
// and objects into a modus_source resource.
encoded_size :: proc "contextless" (realisations: []Realisation_Entry, objects: []Object_Entry) -> (size: int, ok: bool) {
	total := u64(HEADER_BYTES)
	r_bytes := u64(len(realisations)) * u64(REALISATION_ENTRY_BYTES)
	o_bytes := u64(len(objects)) * u64(OBJECT_ENTRY_BYTES)
	if len(realisations) > int(max(u32)) || len(objects) > int(max(u32)) {
		return 0, false
	}
	total += r_bytes + o_bytes
	for obj in objects {
		if u64(len(obj.bytes)) > u64(max(u32)) - total {
			return 0, false
		}
		total += u64(len(obj.bytes))
	}
	if total > u64(max(u32)) {
		return 0, false
	}
	return int(total), true
}

// encode writes a canonical modus_source resource into destination.
// realisations must be strictly ascending and unique by recipe_hash; objects
// must be strictly ascending and unique by (kind, hash) and each payload must
// match its hash.
encode :: proc "contextless" (
	destination: []u8,
	source_tree_root: blake3.Hash,
	realisations: []Realisation_Entry,
	objects: []Object_Entry,
) -> (written: int, refusal: Refusal) {
	if hash_is_zero(source_tree_root) {
		return 0, .Zero_Hash
	}
	needed, size_ok := encoded_size(realisations, objects)
	if !size_ok || needed > len(destination) {
		return 0, .Buffer_Too_Small
	}
	for r, idx in realisations {
		if hash_is_zero(r.recipe_hash) || hash_is_zero(r.module_hash) {
			return 0, .Zero_Hash
		}
		if idx > 0 {
			cmp := hash_compare(realisations[idx - 1].recipe_hash, r.recipe_hash)
			if cmp > 0 {
				return 0, .Unsorted_Entries
			}
			if cmp == 0 {
				return 0, .Duplicate_Entry
			}
		}
	}
	for obj, idx in objects {
		if _, kind_ok := enum_word.member_of_word(Object_Kind, u64(obj.kind)); !kind_ok {
			return 0, .Unknown_Object_Kind
		}
		if hash_is_zero(obj.hash) {
			return 0, .Zero_Hash
		}
		if !object_hash_matches(obj.kind, obj.hash, obj.bytes) {
			return 0, .Bad_Object_Hash
		}
		if idx > 0 {
			prev := objects[idx - 1]
			cmp := object_key_compare(prev.kind, prev.hash, obj.kind, obj.hash)
			if cmp > 0 {
				return 0, .Unsorted_Entries
			}
			if cmp == 0 {
				return 0, .Duplicate_Entry
			}
		}
	}

	table1_off := HEADER_BYTES
	table2_off := table1_off + len(realisations) * REALISATION_ENTRY_BYTES
	payload_off := table2_off + len(objects) * OBJECT_ENTRY_BYTES

	for &b in destination[:payload_off] {
		b = 0
	}
	if !format_header.header_write(destination, .Modus_Source) {
		return 0, .Buffer_Too_Small
	}
	byte_order.write_u32_little_endian(destination, 12, 0)
	root := source_tree_root
	copy(destination[16:48], root[:])
	byte_order.write_u32_little_endian(destination, 48, u32(len(realisations)))
	byte_order.write_u32_little_endian(destination, 52, u32(len(objects)))

	for r, idx in realisations {
		off := table1_off + idx * REALISATION_ENTRY_BYTES
		rh := r.recipe_hash
		mh := r.module_hash
		copy(destination[off:off + 32], rh[:])
		copy(destination[off + 32:off + 64], mh[:])
	}

	cursor := payload_off
	for obj, idx in objects {
		off := table2_off + idx * OBJECT_ENTRY_BYTES
		destination[off] = u8(obj.kind)
		byte_order.write_u32_little_endian(destination, off + 4, u32(cursor))
		byte_order.write_u32_little_endian(destination, off + 8, u32(len(obj.bytes)))
		byte_order.write_u32_little_endian(destination, off + 12, 0)
		h := obj.hash
		copy(destination[off + 16:off + 48], h[:])
		copy(destination[cursor:cursor + len(obj.bytes)], obj.bytes)
		cursor += len(obj.bytes)
	}
	return cursor, .None
}

// validate checks the format header, reserved bytes, table bounds, ordering,
// uniqueness, and every object's BLAKE3 or canonical tree hash.
validate :: proc "contextless" (bytes: []u8) -> (header: Header, refusal: Refusal) {
	if len(bytes) < HEADER_BYTES {
		return {}, .Too_Small
	}
	if reading := format_header.header_read(bytes, .Modus_Source); reading.refusal != .Accepted {
		return {}, .Bad_Header
	}
	if byte_order.read_u32_little_endian(bytes, 12) != 0 {
		return {}, .Bad_Reserved
	}
	copy(header.source_tree_root[:], bytes[16:48])
	if hash_is_zero(header.source_tree_root) {
		return {}, .Zero_Hash
	}
	header.realisation_count = byte_order.read_u32_little_endian(bytes, 48)
	header.object_count = byte_order.read_u32_little_endian(bytes, 52)

	r_bytes := u64(header.realisation_count) * u64(REALISATION_ENTRY_BYTES)
	o_bytes := u64(header.object_count) * u64(OBJECT_ENTRY_BYTES)
	if r_bytes > u64(len(bytes)) - u64(HEADER_BYTES) {
		return {}, .Entry_Out_Of_Bounds
	}
	table2_off := u64(HEADER_BYTES) + r_bytes
	if o_bytes > u64(len(bytes)) - table2_off {
		return {}, .Entry_Out_Of_Bounds
	}
	payload_off := int(table2_off + o_bytes)

	prev_recipe: blake3.Hash
	for idx in 0 ..< int(header.realisation_count) {
		off := HEADER_BYTES + idx * REALISATION_ENTRY_BYTES
		rh, mh: blake3.Hash
		copy(rh[:], bytes[off:off + 32])
		copy(mh[:], bytes[off + 32:off + 64])
		if hash_is_zero(rh) || hash_is_zero(mh) {
			return {}, .Zero_Hash
		}
		if idx > 0 {
			cmp := hash_compare(prev_recipe, rh)
			if cmp > 0 {
				return {}, .Unsorted_Entries
			}
			if cmp == 0 {
				return {}, .Duplicate_Entry
			}
		}
		prev_recipe = rh
	}

	prev_kind: Object_Kind
	prev_hash: blake3.Hash
	for idx in 0 ..< int(header.object_count) {
		off := int(table2_off) + idx * OBJECT_ENTRY_BYTES
		kind, kind_ok := enum_word.member_of_word(Object_Kind, u64(bytes[off]))
		if !kind_ok {
			return {}, .Unknown_Object_Kind
		}
		if bytes[off + 1] != 0 || bytes[off + 2] != 0 || bytes[off + 3] != 0 || byte_order.read_u32_little_endian(bytes, off + 12) != 0 {
			return {}, .Bad_Reserved
		}
		data_off := byte_order.read_u32_little_endian(bytes, off + 4)
		data_len := byte_order.read_u32_little_endian(bytes, off + 8)
		if !range_fits(data_off, data_len, payload_off, len(bytes)) {
			return {}, .Entry_Out_Of_Bounds
		}
		h: blake3.Hash
		copy(h[:], bytes[off + 16:off + 48])
		if hash_is_zero(h) {
			return {}, .Zero_Hash
		}
		if idx > 0 {
			cmp := object_key_compare(prev_kind, prev_hash, kind, h)
			if cmp > 0 {
				return {}, .Unsorted_Entries
			}
			if cmp == 0 {
				return {}, .Duplicate_Entry
			}
		}
		payload := bytes[data_off:data_off + data_len]
		if !object_hash_matches(kind, h, payload) {
			return {}, .Bad_Object_Hash
		}
		prev_kind = kind
		prev_hash = h
	}
	return header, .None
}

// header_read reads the header from an already-validated modus_source resource.
header_read :: proc "contextless" (bytes: []u8) -> (header: Header, ok: bool) {
	if len(bytes) < HEADER_BYTES {
		return {}, false
	}
	copy(header.source_tree_root[:], bytes[16:48])
	header.realisation_count = byte_order.read_u32_little_endian(bytes, 48)
	header.object_count = byte_order.read_u32_little_endian(bytes, 52)
	return header, true
}

// realisation_at returns the index-th Boot_Image realisation from a validated
// modus_source resource.
realisation_at :: proc "contextless" (bytes: []u8, index: int) -> (entry: Realisation_Entry, ok: bool) {
	hdr, hdr_ok := header_read(bytes)
	if !hdr_ok || index < 0 || u32(index) >= hdr.realisation_count {
		return {}, false
	}
	off := HEADER_BYTES + index * REALISATION_ENTRY_BYTES
	if off + REALISATION_ENTRY_BYTES > len(bytes) {
		return {}, false
	}
	copy(entry.recipe_hash[:], bytes[off:off + 32])
	copy(entry.module_hash[:], bytes[off + 32:off + 64])
	return entry, true
}

// find_realisation looks up recipe_hash by binary search in a validated
// modus_source resource and returns the shipped module_hash.
find_realisation :: proc "contextless" (bytes: []u8, recipe_hash: blake3.Hash) -> (module_hash: blake3.Hash, found: bool) {
	hdr, hdr_ok := header_read(bytes)
	if !hdr_ok || hdr.realisation_count == 0 {
		return {}, false
	}
	lo := 0
	hi := int(hdr.realisation_count) - 1
	for lo <= hi {
		mid := lo + (hi - lo) / 2
		entry, ok := realisation_at(bytes, mid)
		if !ok {
			return {}, false
		}
		cmp := hash_compare(entry.recipe_hash, recipe_hash)
		if cmp == 0 {
			return entry.module_hash, true
		}
		if cmp < 0 {
			lo = mid + 1
		} else {
			hi = mid - 1
		}
	}
	return {}, false
}

// object_at returns the index-th reached source object from a validated
// modus_source resource.
object_at :: proc "contextless" (bytes: []u8, index: int) -> (entry: Object_Entry, ok: bool) {
	hdr, hdr_ok := header_read(bytes)
	if !hdr_ok || index < 0 || u32(index) >= hdr.object_count {
		return {}, false
	}
	table2_off := HEADER_BYTES + int(hdr.realisation_count) * REALISATION_ENTRY_BYTES
	off := table2_off + index * OBJECT_ENTRY_BYTES
	if off + OBJECT_ENTRY_BYTES > len(bytes) {
		return {}, false
	}
	kind, kind_ok := enum_word.member_of_word(Object_Kind, u64(bytes[off]))
	if !kind_ok {
		return {}, false
	}
	data_off := byte_order.read_u32_little_endian(bytes, off + 4)
	data_len := byte_order.read_u32_little_endian(bytes, off + 8)
	if u64(data_off) + u64(data_len) > u64(len(bytes)) {
		return {}, false
	}
	entry.kind = kind
	copy(entry.hash[:], bytes[off + 16:off + 48])
	entry.bytes = bytes[data_off:data_off + data_len]
	return entry, true
}

// find_object looks up (kind, hash) by binary search in a validated
// modus_source resource.
find_object :: proc "contextless" (bytes: []u8, kind: Object_Kind, hash: blake3.Hash) -> (payload: []u8, found: bool) {
	hdr, hdr_ok := header_read(bytes)
	if !hdr_ok || hdr.object_count == 0 {
		return nil, false
	}
	lo := 0
	hi := int(hdr.object_count) - 1
	for lo <= hi {
		mid := lo + (hi - lo) / 2
		entry, ok := object_at(bytes, mid)
		if !ok {
			return nil, false
		}
		cmp := object_key_compare(entry.kind, entry.hash, kind, hash)
		if cmp == 0 {
			return entry.bytes, true
		}
		if cmp < 0 {
			lo = mid + 1
		} else {
			hi = mid - 1
		}
	}
	return nil, false
}

// find_object_any_kind looks up hash as either a Tree_Node or a Blob in a
// validated modus_source resource.
find_object_any_kind :: proc "contextless" (bytes: []u8, hash: blake3.Hash) -> (entry: Object_Entry, found: bool) {
	if payload, ok := find_object(bytes, .Tree_Node, hash); ok {
		return {kind = .Tree_Node, hash = hash, bytes = payload}, true
	}
	if payload, ok := find_object(bytes, .Blob, hash); ok {
		return {kind = .Blob, hash = hash, bytes = payload}, true
	}
	return {}, false
}
