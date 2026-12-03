// Principal Device_Grant bindings, firmware blob verification by BLAKE3 hash,
// hard IOMMU gating for disk/third-party device services, and read-only
// firmware context bundle helpers (src/md/features/device_services.md).
//
// Contract package: freestanding, zero allocations, calls no kernel operation.
package root_delegation

import "modus:contract/blake3"
import "modus:contract/byte_order"

// Plan value: maximum principal Device_Grant bindings persisted per principal.
DEVICE_GRANT_CAPACITY :: 16

// Plan value: maximum read-only firmware blobs bound to one Device_Grant.
FIRMWARE_BLOB_CAPACITY :: 4

// Format property: fixed serialized size of one Device_Grant row inside the
// persisted disk grant table (32-byte header + 32-byte module hash + 4*32-byte
// firmware blob hashes).
DEVICE_GRANT_ENCODED_SIZE :: 192

// Format property: closed bit flags packed into a Device_Grant record.
Device_Grant_Flag :: enum u8 {
	Match_Class              = 0,
	Match_Revision           = 1,
	Pin_Location             = 2,
	Allow_Shared_Iommu_Group = 3,
	From_Disk                = 4,
}
Device_Grant_Flags :: bit_set[Device_Grant_Flag; u8]

DEVICE_GRANT_FLAGS_KNOWN_MASK :: u8(
	(1 << u8(Device_Grant_Flag.Match_Class)) |
	(1 << u8(Device_Grant_Flag.Match_Revision)) |
	(1 << u8(Device_Grant_Flag.Pin_Location)) |
	(1 << u8(Device_Grant_Flag.Allow_Shared_Iommu_Group)) |
	(1 << u8(Device_Grant_Flag.From_Disk)),
)

// Closed set of refusals returned by Device_Grant validation, matching,
// IOMMU gating, and firmware blob verification.
Principal_Device_Grant_Refusal :: enum u8 {
	None                      = 0,
	Zero_Serial               = 1,
	Invalid_Pci_Id            = 2,
	Unknown_Device_Class      = 3,
	Invalid_Pci_Location      = 4,
	Nonzero_Unpinned_Location = 5,
	Zero_Module_Hash          = 6,
	Too_Many_Firmware_Blobs   = 7,
	Zero_Firmware_Hash        = 8,
	Trailing_Firmware_Hash    = 9,
	Invalid_Iommu_Group_Flag  = 10,
	Duplicate_Grant           = 11,
	Table_Full                = 12,
	Not_Found                 = 13,
	No_Iommu_Coverage         = 14,
	Firmware_Empty            = 15,
	Firmware_Hash_Mismatch    = 16,
	Unknown_Flags             = 17,
	Buffer_Too_Small          = 18,
	Malformed_Bundle          = 19,
}

// PCI identity match criteria for one principal Device_Grant: required PCI
// vendor/device pair, optional class/subclass and revision match, and optional
// PCI Bus/Device/Function location pin.
Pci_Identity_Match :: struct {
	pci_vendor_id:  u16,
	pci_device_id:  u16,
	pci_class:      u8,
	pci_subclass:   u8,
	pci_revision:   u8,
	match_class:    bool,
	match_revision: bool,
	pin_location:   bool,
	location:       Pci_Location,
}

// One revocable principal binding from a PCI device identity to a module
// BLAKE3 hash (from module_files or a lexicon) and optional read-only firmware
// blob BLAKE3 hashes.
Device_Grant :: struct {
	serial:                   u64,
	identity:                 Pci_Identity_Match,
	role:                     Device_Class_Role,
	module_hash:              blake3.Hash,
	firmware_hashes:          [FIRMWARE_BLOB_CAPACITY]blake3.Hash,
	firmware_count:           u8,
	allow_shared_iommu_group: bool,
	iommu_group_id:           u32,
	from_disk:                bool,
}

// Fixed-capacity table of revocable principal Device_Grant bindings.
Device_Grant_Table :: struct {
	grants:      [DEVICE_GRANT_CAPACITY]Device_Grant,
	count:       u32,
	next_serial: u64,
}

// One entry in the read-only firmware bundle memory object mapped into a
// device service Context at pci.GRANT_FIRMWARE.
Firmware_Bundle_Entry :: struct {
	hash:        blake3.Hash,
	byte_offset: u64,
	byte_length: u64,
}

// Header placed at offset 0 of a read-only firmware bundle memory object
// delivered to a device service via Context. Verified by BLAKE3 hash by the
// root service before mapping read-only into the device service.
Firmware_Bundle_Header :: struct {
	blob_count:  u32,
	reserved:    u32,
	total_bytes: u64,
	entries:     [FIRMWARE_BLOB_CAPACITY]Firmware_Bundle_Entry,
}

FIRMWARE_BUNDLE_HEADER_BYTES :: size_of(Firmware_Bundle_Header)
#assert(FIRMWARE_BUNDLE_HEADER_BYTES == 16 + FIRMWARE_BLOB_CAPACITY * 48)

@(private = "file")
hashes_equal_constant_time :: proc "contextless" (a, b: blake3.Hash) -> bool {
	diff: u8
	for i in 0 ..< blake3.HASH_SIZE {
		diff |= a[i] ~ b[i]
	}
	return diff == 0
}

// device_grant_validate checks every border invariant of grant before storing
// or applying it.
@(require_results)
device_grant_validate :: proc "contextless" (grant: ^Device_Grant, require_serial: bool = true) -> Principal_Device_Grant_Refusal {
	if grant == nil {
		return .Invalid_Pci_Id
	}
	if require_serial && grant.serial == 0 {
		return .Zero_Serial
	}
	if !pci_id_valid(grant.identity.pci_vendor_id, grant.identity.pci_device_id) {
		return .Invalid_Pci_Id
	}
	if _, role_ok := device_class_role_from_word(u64(grant.role)); !role_ok {
		return .Unknown_Device_Class
	}
	if grant.identity.pin_location {
		if !pci_location_valid(grant.identity.location) {
			return .Invalid_Pci_Location
		}
	} else {
		if grant.identity.location.bus != 0 || grant.identity.location.device != 0 || grant.identity.location.function != 0 {
			return .Nonzero_Unpinned_Location
		}
	}
	if grant.module_hash == {} {
		return .Zero_Module_Hash
	}
	if grant.firmware_count > FIRMWARE_BLOB_CAPACITY {
		return .Too_Many_Firmware_Blobs
	}
	for idx in 0 ..< int(grant.firmware_count) {
		if grant.firmware_hashes[idx] == {} {
			return .Zero_Firmware_Hash
		}
	}
	for idx in int(grant.firmware_count) ..< FIRMWARE_BLOB_CAPACITY {
		if grant.firmware_hashes[idx] != {} {
			return .Trailing_Firmware_Hash
		}
	}
	if grant.allow_shared_iommu_group {
		if grant.iommu_group_id == 0 {
			return .Invalid_Iommu_Group_Flag
		}
	} else if grant.iommu_group_id != 0 {
		return .Invalid_Iommu_Group_Flag
	}
	return .None
}

// device_grant_matches_pci reports whether a validated Device_Grant matches a
// discovered PCI device identity and optional bus location.
@(require_results)
device_grant_matches_pci :: proc "contextless" (
	grant: ^Device_Grant,
	vendor_id, device_id: u16,
	class_code, subclass, revision: u8,
	location: Pci_Location,
) -> bool {
	if grant == nil || !pci_id_valid(vendor_id, device_id) || !pci_location_valid(location) {
		return false
	}
	id := grant.identity
	if id.pci_vendor_id != vendor_id || id.pci_device_id != device_id {
		return false
	}
	if id.match_class && (id.pci_class != class_code || id.pci_subclass != subclass) {
		return false
	}
	if id.match_revision && id.pci_revision != revision {
		return false
	}
	if id.pin_location && id.location != location {
		return false
	}
	return true
}

// device_grant_iommu_gate_allows enforces the hard IOMMU gate:
// - Third-party / disk device services (from_disk == true) never start unless
//   an active IOMMU unit covers the device with a non-zero hardware group ID.
// - Shared hardware IOMMU groups require an explicit matching shared-group
//   grant for that exact group ID.
// - Boot-image device services (from_disk == false) remain allowed on
//   non-IOMMU test machines.
@(require_results)
device_grant_iommu_gate_allows :: proc "contextless" (
	from_disk: bool,
	iommu_covered: bool,
	iommu_group_id: u32,
	shared_group: bool,
	allow_shared_group: bool,
	granted_group_id: u32,
) -> Principal_Device_Grant_Refusal {
	if from_disk && (!iommu_covered || iommu_group_id == 0) {
		return .No_Iommu_Coverage
	}
	if shared_group {
		if !allow_shared_group || iommu_group_id == 0 || granted_group_id != iommu_group_id {
			return .Invalid_Iommu_Group_Flag
		}
	}
	return .None
}

// firmware_blob_verify checks that bytes are non-empty and match expected_hash
// under BLAKE3 in constant time.
@(require_results)
firmware_blob_verify :: proc "contextless" (bytes: []u8, expected_hash: blake3.Hash) -> Principal_Device_Grant_Refusal {
	if expected_hash == {} {
		return .Zero_Firmware_Hash
	}
	if len(bytes) == 0 {
		return .Firmware_Empty
	}
	actual := blake3.hash(bytes)
	if !hashes_equal_constant_time(actual, expected_hash) {
		return .Firmware_Hash_Mismatch
	}
	return .None
}

// firmware_bundle_build validates each blob against its expected BLAKE3 hash
// and packs them into dst with a Firmware_Bundle_Header so the root service
// can map dst read-only into a device service Context.
@(require_results)
firmware_bundle_build :: proc "contextless" (
	dst: []u8,
	blobs: [][]u8,
	expected_hashes: []blake3.Hash,
) -> (total_bytes: u64, refusal: Principal_Device_Grant_Refusal) {
	if len(blobs) != len(expected_hashes) || len(blobs) > FIRMWARE_BLOB_CAPACITY {
		return 0, .Too_Many_Firmware_Blobs
	}
	if len(dst) < FIRMWARE_BUNDLE_HEADER_BYTES {
		return 0, .Buffer_Too_Small
	}
	for idx in 0 ..< len(dst) {
		dst[idx] = 0
	}
	header: Firmware_Bundle_Header
	header.blob_count = u32(len(blobs))
	cursor := u64(FIRMWARE_BUNDLE_HEADER_BYTES)
	for idx in 0 ..< len(blobs) {
		ref := firmware_blob_verify(blobs[idx], expected_hashes[idx])
		if ref != .None {
			return 0, ref
		}
		blob_len := u64(len(blobs[idx]))
		if blob_len > u64(len(dst)) || cursor > u64(len(dst)) - blob_len {
			return 0, .Buffer_Too_Small
		}
		copy(dst[cursor:cursor + blob_len], blobs[idx])
		header.entries[idx] = {
			hash        = expected_hashes[idx],
			byte_offset = cursor,
			byte_length = blob_len,
		}
		cursor += blob_len
	}
	header.total_bytes = cursor
	header_bytes := transmute([FIRMWARE_BUNDLE_HEADER_BYTES]u8)header
	copy(dst[:FIRMWARE_BUNDLE_HEADER_BYTES], header_bytes[:])
	return cursor, .None
}

// firmware_bundle_verify checks a read-only firmware bundle received in Context
// against expected_hashes and verifies every contained blob's bounds and hash.
@(require_results)
firmware_bundle_verify :: proc "contextless" (
	bundle: []u8,
	expected_hashes: []blake3.Hash,
) -> (header: Firmware_Bundle_Header, refusal: Principal_Device_Grant_Refusal) {
	if len(expected_hashes) > FIRMWARE_BLOB_CAPACITY {
		return {}, .Too_Many_Firmware_Blobs
	}
	if len(bundle) < FIRMWARE_BUNDLE_HEADER_BYTES {
		return {}, .Malformed_Bundle
	}
	header_raw: [FIRMWARE_BUNDLE_HEADER_BYTES]u8
	copy(header_raw[:], bundle[:FIRMWARE_BUNDLE_HEADER_BYTES])
	header = transmute(Firmware_Bundle_Header)header_raw
	if header.reserved != 0 || int(header.blob_count) != len(expected_hashes) || header.total_bytes < u64(FIRMWARE_BUNDLE_HEADER_BYTES) || header.total_bytes > u64(len(bundle)) {
		return {}, .Malformed_Bundle
	}
	for idx in 0 ..< int(header.blob_count) {
		entry := header.entries[idx]
		if entry.byte_offset < u64(FIRMWARE_BUNDLE_HEADER_BYTES) || entry.byte_length == 0 || entry.byte_length > header.total_bytes || entry.byte_offset > header.total_bytes - entry.byte_length {
			return {}, .Malformed_Bundle
		}
		if !hashes_equal_constant_time(entry.hash, expected_hashes[idx]) {
			return {}, .Firmware_Hash_Mismatch
		}
		blob_slice := bundle[entry.byte_offset:entry.byte_offset + entry.byte_length]
		if ref := firmware_blob_verify(blob_slice, expected_hashes[idx]); ref != .None {
			return {}, ref
		}
	}
	for idx in int(header.blob_count) ..< FIRMWARE_BLOB_CAPACITY {
		entry := header.entries[idx]
		if entry.hash != {} || entry.byte_offset != 0 || entry.byte_length != 0 {
			return {}, .Malformed_Bundle
		}
	}
	return header, .None
}

// firmware_bundle_entry_bytes returns the validated slice for blob index inside
// bundle after firmware_bundle_verify succeeded.
@(require_results)
firmware_bundle_entry_bytes :: proc "contextless" (bundle: []u8, header: ^Firmware_Bundle_Header, index: int) -> (bytes: []u8, ok: bool) {
	if header == nil || index < 0 || index >= int(header.blob_count) || index >= FIRMWARE_BLOB_CAPACITY {
		return nil, false
	}
	entry := header.entries[index]
	if entry.byte_length == 0 || entry.byte_offset > u64(len(bundle)) || entry.byte_length > u64(len(bundle)) - entry.byte_offset {
		return nil, false
	}
	return bundle[entry.byte_offset:entry.byte_offset + entry.byte_length], true
}

// device_grant_table_add validates grant, refuses duplicates on identical
// identity/location bindings, assigns a monotonic non-zero serial when
// grant.serial == 0, and appends it to table.
@(require_results)
device_grant_table_add :: proc "contextless" (table: ^Device_Grant_Table, grant: Device_Grant) -> (serial: u64, refusal: Principal_Device_Grant_Refusal) {
	if table == nil || table.count > DEVICE_GRANT_CAPACITY {
		return 0, .Table_Full
	}
	candidate := grant
	if candidate.serial == 0 {
		next := table.next_serial + 1
		if next == 0 {
			next = 1
		}
		candidate.serial = next
	}
	if ref := device_grant_validate(&candidate, true); ref != .None {
		return 0, ref
	}
	for idx in u32(0) ..< table.count {
		existing := table.grants[idx]
		if existing.serial == candidate.serial {
			return 0, .Duplicate_Grant
		}
		if existing.identity == candidate.identity && existing.role == candidate.role {
			return 0, .Duplicate_Grant
		}
	}
	if table.count >= DEVICE_GRANT_CAPACITY {
		return 0, .Table_Full
	}
	table.grants[table.count] = candidate
	table.count += 1
	if candidate.serial > table.next_serial {
		table.next_serial = candidate.serial
	}
	return candidate.serial, .None
}

// device_grant_allows_shared_group reports whether grant explicitly authorizes
// shared membership in hardware IOMMU group iommu_group_id.
@(require_results)
device_grant_allows_shared_group :: proc "contextless" (grant: ^Device_Grant, iommu_group_id: u32) -> bool {
	if grant == nil || iommu_group_id == 0 {
		return false
	}
	return grant.allow_shared_iommu_group && grant.iommu_group_id == iommu_group_id
}

// device_grant_table_shared_group_count returns the count of validated grants
// in table that explicitly record shared trust for iommu_group_id.
@(require_results)
device_grant_table_shared_group_count :: proc "contextless" (table: ^Device_Grant_Table, iommu_group_id: u32) -> u32 {
	if table == nil || iommu_group_id == 0 || table.count > DEVICE_GRANT_CAPACITY {
		return 0
	}
	matched := u32(0)
	for idx in u32(0) ..< table.count {
		if device_grant_allows_shared_group(&table.grants[idx], iommu_group_id) {
			matched += 1
		}
	}
	return matched
}

// device_grant_table_revoke_group removes every Device_Grant in table whose
// explicit shared-group authorization targets iommu_group_id, compacting the
// table and returning how many grants were removed.
@(require_results)
device_grant_table_revoke_group :: proc "contextless" (table: ^Device_Grant_Table, iommu_group_id: u32) -> (removed_count: u32) {
	if table == nil || iommu_group_id == 0 || table.count > DEVICE_GRANT_CAPACITY {
		return 0
	}
	write_idx := u32(0)
	for read_idx in u32(0) ..< table.count {
		entry := table.grants[read_idx]
		if entry.allow_shared_iommu_group && entry.iommu_group_id == iommu_group_id {
			removed_count += 1
			continue
		}
		table.grants[write_idx] = entry
		write_idx += 1
	}
	for idx in write_idx ..< table.count {
		table.grants[idx] = {}
	}
	table.count = write_idx
	return removed_count
}

// device_grant_table_revoke removes the Device_Grant matching serial, shifting
// remaining rows to keep the table compact.
@(require_results)
device_grant_table_revoke :: proc "contextless" (table: ^Device_Grant_Table, serial: u64) -> (removed: Device_Grant, ok: bool) {
	if table == nil || serial == 0 || table.count > DEVICE_GRANT_CAPACITY {
		return {}, false
	}
	for idx in u32(0) ..< table.count {
		if table.grants[idx].serial == serial {
			removed = table.grants[idx]
			for shift := idx + 1; shift < table.count; shift += 1 {
				table.grants[shift - 1] = table.grants[shift]
			}
			table.grants[table.count - 1] = {}
			table.count -= 1
			return removed, true
		}
	}
	return {}, false
}

// device_grant_table_find_serial returns a pointer to the grant with serial.
@(require_results)
device_grant_table_find_serial :: proc "contextless" (table: ^Device_Grant_Table, serial: u64) -> (grant: ^Device_Grant, found: bool) {
	if table == nil || serial == 0 || table.count > DEVICE_GRANT_CAPACITY {
		return nil, false
	}
	for idx in u32(0) ..< table.count {
		if table.grants[idx].serial == serial {
			return &table.grants[idx], true
		}
	}
	return nil, false
}

// device_grant_table_find_matching finds the first Device_Grant matching the
// discovered PCI identity and location, preferring location-pinned grants over
// unpinned identity grants.
@(require_results)
device_grant_table_find_matching :: proc "contextless" (
	table: ^Device_Grant_Table,
	vendor_id, device_id: u16,
	class_code, subclass, revision: u8,
	location: Pci_Location,
) -> (grant: ^Device_Grant, found: bool) {
	if table == nil || table.count > DEVICE_GRANT_CAPACITY {
		return nil, false
	}
	unpinned: ^Device_Grant
	for idx in u32(0) ..< table.count {
		candidate := &table.grants[idx]
		if !device_grant_matches_pci(candidate, vendor_id, device_id, class_code, subclass, revision, location) {
			continue
		}
		if candidate.identity.pin_location {
			return candidate, true
		}
		if unpinned == nil {
			unpinned = candidate
		}
	}
	if unpinned != nil {
		return unpinned, true
	}
	return nil, false
}

// device_grant_flags_pack encodes Device_Grant boolean flags into a closed byte.
device_grant_flags_pack :: proc "contextless" (grant: ^Device_Grant) -> u8 {
	flags: Device_Grant_Flags
	if grant.identity.match_class {
		flags += {.Match_Class}
	}
	if grant.identity.match_revision {
		flags += {.Match_Revision}
	}
	if grant.identity.pin_location {
		flags += {.Pin_Location}
	}
	if grant.allow_shared_iommu_group {
		flags += {.Allow_Shared_Iommu_Group}
	}
	if grant.from_disk {
		flags += {.From_Disk}
	}
	return transmute(u8)flags
}

// device_grant_encode writes a validated Device_Grant into a 192-byte fixed
// little-endian record for persisted disk grant tables.
@(require_results)
device_grant_encode :: proc "contextless" (grant: ^Device_Grant, out: []u8) -> Principal_Device_Grant_Refusal {
	if len(out) < DEVICE_GRANT_ENCODED_SIZE {
		return .Buffer_Too_Small
	}
	if ref := device_grant_validate(grant, true); ref != .None {
		return ref
	}
	for idx in 0 ..< DEVICE_GRANT_ENCODED_SIZE {
		out[idx] = 0
	}
	byte_order.write_u64_little_endian(out, 0, grant.serial)
	byte_order.write_u16_little_endian(out, 8, grant.identity.pci_vendor_id)
	byte_order.write_u16_little_endian(out, 10, grant.identity.pci_device_id)
	out[12] = grant.identity.pci_class
	out[13] = grant.identity.pci_subclass
	out[14] = grant.identity.pci_revision
	out[15] = device_grant_flags_pack(grant)
	out[16] = grant.identity.location.bus
	out[17] = grant.identity.location.device
	out[18] = grant.identity.location.function
	out[19] = grant.firmware_count
	byte_order.write_u32_little_endian(out, 20, u32(grant.role))
	byte_order.write_u32_little_endian(out, 24, grant.iommu_group_id)
	// Bytes 28..31 stay zero (reserved).
	copy(out[32:64], grant.module_hash[:])
	for idx in 0 ..< FIRMWARE_BLOB_CAPACITY {
		base := 64 + idx * blake3.HASH_SIZE
		copy(out[base:base + blake3.HASH_SIZE], grant.firmware_hashes[idx][:])
	}
	return .None
}

// device_grant_decode reads a 192-byte little-endian persisted Device_Grant
// record at the border, refusing unknown flag bits, non-zero reserved bytes,
// and any invariant violation.
@(require_results)
device_grant_decode :: proc "contextless" (raw: []u8) -> (grant: Device_Grant, refusal: Principal_Device_Grant_Refusal) {
	if len(raw) < DEVICE_GRANT_ENCODED_SIZE {
		return {}, .Buffer_Too_Small
	}
	if byte_order.read_u32_little_endian(raw, 28) != 0 {
		return {}, .Unknown_Flags
	}
	flags_byte := raw[15]
	if (flags_byte &~ DEVICE_GRANT_FLAGS_KNOWN_MASK) != 0 {
		return {}, .Unknown_Flags
	}
	flags := transmute(Device_Grant_Flags)flags_byte
	role, role_ok := device_class_role_from_word(u64(byte_order.read_u32_little_endian(raw, 20)))
	if !role_ok {
		return {}, .Unknown_Device_Class
	}
	grant = {
		serial = byte_order.read_u64_little_endian(raw, 0),
		identity = {
			pci_vendor_id  = byte_order.read_u16_little_endian(raw, 8),
			pci_device_id  = byte_order.read_u16_little_endian(raw, 10),
			pci_class      = raw[12],
			pci_subclass   = raw[13],
			pci_revision   = raw[14],
			match_class    = .Match_Class in flags,
			match_revision = .Match_Revision in flags,
			pin_location   = .Pin_Location in flags,
			location       = {bus = raw[16], device = raw[17], function = raw[18]},
		},
		role                     = role,
		firmware_count           = raw[19],
		allow_shared_iommu_group = .Allow_Shared_Iommu_Group in flags,
		iommu_group_id           = byte_order.read_u32_little_endian(raw, 24),
		from_disk                = .From_Disk in flags,
	}
	copy(grant.module_hash[:], raw[32:64])
	for idx in 0 ..< FIRMWARE_BLOB_CAPACITY {
		base := 64 + idx * blake3.HASH_SIZE
		copy(grant.firmware_hashes[idx][:], raw[base:base + blake3.HASH_SIZE])
	}
	if ref := device_grant_validate(&grant, true); ref != .None {
		return {}, ref
	}
	return grant, .None
}
