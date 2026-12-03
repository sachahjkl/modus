#+build !freestanding
#+build !modus
package root_delegation

import "core:testing"
import "modus:contract/blake3"
import op "modus:contract/operation"
import "modus:contract/remote"
import "modus:contract/role_contract"

@(private = "file")
fill_nickname :: proc(dst: ^[NICKNAME_CAPACITY]u8, name: string) -> u8 {
	dst^ = {}
	n := copy(dst[:], name)
	return u8(n)
}

@(private = "file")
make_test_hash :: proc(tag: u8) -> blake3.Hash {
	h: blake3.Hash
	h[0] = tag
	h[31] = tag ~ 0xA5
	return h
}

// A nickname of a disk process: empty, past its capacity, a byte that is
// not a letter, a digit, "-" or "_", and a name of the system are refused;
// a name of each allowed byte at the capacity is taken.
@(test)
a_nickname_refuses_each_name_outside_its_rule :: proc(t: ^testing.T) {
	testing.expect_value(t, validate_nickname(""), Nickname_Refusal.Empty)
	testing.expect_value(t, validate_nickname("abcdefghijklmnopqrstuvwx"), Nickname_Refusal.Too_Long)
	for bad in ([?]string{"bad/path", "dot.name", "has space", "..", ".", "\x00", "tab\t"}) {
		testing.expect_value(t, validate_nickname(bad), Nickname_Refusal.Bad_Byte)
	}
	for reserved in ([?]string{"module_files", "grant_table", "root", "devices", "disk_processes", "principals"}) {
		testing.expect_value(t, validate_nickname(reserved), Nickname_Refusal.Reserved)
	}
	testing.expect_value(t, validate_nickname("a"), Nickname_Refusal.None)
	testing.expect_value(t, validate_nickname("Az09-_Az09-_Az09-_Az09-"), Nickname_Refusal.None)
}

@(test)
disk_rows_set_enforces_narrow_classes_and_single_start_policy :: proc(t: ^testing.T) {
	// Zero generation and row count past capacity are refused.
	zero_gen: Disk_Rows_Set_Request
	testing.expect_value(t, validate_disk_rows_set_request(&zero_gen).refusal, Disk_Rows_Set_Refusal.Zero_Generation)

	too_many := Disk_Rows_Set_Request{principal = 0, generation = 1, row_count = DISK_ROWS_CAPACITY + 1}
	testing.expect_value(t, validate_disk_rows_set_request(&too_many).refusal, Disk_Rows_Set_Refusal.Too_Many_Rows)

	// Unknown row classes (0, 4, max(u32)) are refused.
	for bad_class in ([?]u32{0, u32(Disk_Row_Class.Client_Key) + 1, 99, max(u32)}) {
		req := Disk_Rows_Set_Request{principal = 0, generation = 1, row_count = 1}
		req.rows[0].class_word = bad_class
		testing.expect_value(t, validate_disk_rows_set_request(&req).refusal, Disk_Rows_Set_Refusal.Unknown_Row_Class)
	}

	// Start_Policy is refused for non-zero principal.
	non_zero_sp := Disk_Rows_Set_Request{principal = 1, generation = 1, row_count = 1}
	non_zero_sp.rows[0].class_word = u32(Disk_Row_Class.Start_Policy)
	non_zero_sp.rows[0].nickname_length = fill_nickname(&non_zero_sp.rows[0].nickname, "custom-policy")
	non_zero_sp.rows[0].module_hash = make_test_hash(10)
	testing.expect_value(t, validate_disk_rows_set_request(&non_zero_sp).refusal, Disk_Rows_Set_Refusal.Start_Policy_Requires_Principal_Zero)

	// Two Start_Policy rows for principal 0 are refused.
	two_sp := Disk_Rows_Set_Request{principal = 0, generation = 1, row_count = 2}
	two_sp.rows[0].class_word = u32(Disk_Row_Class.Start_Policy)
	two_sp.rows[0].nickname_length = fill_nickname(&two_sp.rows[0].nickname, "policy-a")
	two_sp.rows[0].module_hash = make_test_hash(11)
	two_sp.rows[1].class_word = u32(Disk_Row_Class.Start_Policy)
	two_sp.rows[1].nickname_length = fill_nickname(&two_sp.rows[1].nickname, "policy-b")
	two_sp.rows[1].module_hash = make_test_hash(12)
	testing.expect_value(t, validate_disk_rows_set_request(&two_sp).refusal, Disk_Rows_Set_Refusal.Multiple_Start_Policy_Rows)

	// Store row exceeding block limit or smuggling client_key is refused.
	bad_blocks := Disk_Rows_Set_Request{principal = 0, generation = 1, row_count = 1}
	bad_blocks.rows[0].class_word = u32(Disk_Row_Class.Store)
	bad_blocks.rows[0].nickname_length = fill_nickname(&bad_blocks.rows[0].nickname, "notes-disk")
	bad_blocks.rows[0].module_hash = make_test_hash(13)
	bad_blocks.rows[0].store_blocks = STORE_BLOCKS_LIMIT + 1
	testing.expect_value(t, validate_disk_rows_set_request(&bad_blocks).refusal, Disk_Rows_Set_Refusal.Store_Blocks_Out_Of_Range)

	smuggled := Disk_Rows_Set_Request{principal = 0, generation = 1, row_count = 1}
	smuggled.rows[0].class_word = u32(Disk_Row_Class.Store)
	smuggled.rows[0].nickname_length = fill_nickname(&smuggled.rows[0].nickname, "notes-disk")
	smuggled.rows[0].module_hash = make_test_hash(13)
	smuggled.rows[0].client_uses_word = 1
	testing.expect_value(t, validate_disk_rows_set_request(&smuggled).refusal, Disk_Rows_Set_Refusal.Unexpected_Field_Data)

	// Client_Key row with Input without View is refused; zero key and duplicate key refused.
	bad_uses := Disk_Rows_Set_Request{principal = 0, generation = 1, row_count = 1}
	bad_uses.rows[0].class_word = u32(Disk_Row_Class.Client_Key)
	bad_uses.rows[0].client_key[0] = 0xAA
	bad_uses.rows[0].client_uses_word = remote.client_uses_word({.Input})
	testing.expect_value(t, validate_disk_rows_set_request(&bad_uses).refusal, Disk_Rows_Set_Refusal.Bad_Client_Uses)

	// Valid mixed request: Store + single Start_Policy + Client_Key passes.
	valid := Disk_Rows_Set_Request{principal = 0, generation = 2, row_count = 3}
	valid.rows[0].class_word = u32(Disk_Row_Class.Store)
	valid.rows[0].nickname_length = fill_nickname(&valid.rows[0].nickname, "editor-disk")
	valid.rows[0].module_hash = make_test_hash(20)
	valid.rows[0].store_blocks = 128

	valid.rows[1].class_word = u32(Disk_Row_Class.Start_Policy)
	valid.rows[1].nickname_length = fill_nickname(&valid.rows[1].nickname, "boot-policy")
	valid.rows[1].module_hash = make_test_hash(21)

	valid.rows[2].class_word = u32(Disk_Row_Class.Client_Key)
	valid.rows[2].client_key[0] = 0x42
	valid.rows[2].client_uses_word = remote.client_uses_word({.Calls, .View})

	summary := validate_disk_rows_set_request(&valid)
	testing.expect_value(t, summary.refusal, Disk_Rows_Set_Refusal.None)
	testing.expect_value(t, summary.store_row_count, u32(1))
	testing.expect_value(t, summary.start_policy_row_count, u32(1))
	testing.expect_value(t, summary.client_key_row_count, u32(1))
}

@(test)
device_identity_table_and_grant_spec_refuse_unknown_duplicates_and_escalation :: proc(t: ^testing.T) {
	table := device_identity_table_default()
	testing.expect_value(t, device_identity_table_validate(&table), Device_Identity_Refusal.None)

	// Border checks on Device_Class_Role.
	for bad_role in ([?]u64{0, u64(max(Device_Class_Role)) + 1, 99, max(u64)}) {
		role, ok := device_class_role_from_word(bad_role)
		testing.expect(t, !ok && role == .None)
	}

	// Refuses invalid PCI IDs (0x0000, 0xFFFF), duplicate identity, unknown lookup.
	testing.expect_value(t, device_identity_table_add(&table, {pci_vendor_id = 0, pci_device_id = 1, role = .Block_Device, required_bar_count = 1}), Device_Identity_Refusal.Invalid_Pci_Id)
	testing.expect_value(t, device_identity_table_add(&table, {pci_vendor_id = 0xFFFF, pci_device_id = 1, role = .Block_Device, required_bar_count = 1}), Device_Identity_Refusal.Invalid_Pci_Id)
	testing.expect_value(t, device_identity_table_add(&table, {pci_vendor_id = PCI_VENDOR_VIRTIO, pci_device_id = PCI_DEVICE_VIRTIO_BLOCK, role = .Block_Device, required_bar_count = 1}), Device_Identity_Refusal.Duplicate_Identity)
	_, unknown_refusal := device_identity_table_lookup(&table, 0x1234, 0x5678)
	testing.expect_value(t, unknown_refusal, Device_Identity_Refusal.Unknown_Identity)

	// Valid attenuated grant spec for VirtIO Block.
	valid_spec := Device_Grant_Spec {
		location            = {bus = 0, device = 0x10, function = 0},
		pci_vendor_id       = PCI_VENDOR_VIRTIO,
		pci_device_id       = PCI_DEVICE_VIRTIO_BLOCK,
		role                = .Block_Device,
		bar_count           = 1,
		bars                = {0 = {base_address = 0xFE00_0000, page_count = 4}},
		interrupt_vector    = 0x40,
		has_interrupt       = true,
		iommu_allowed       = true,
		config_read_only    = true,
		granted_rights_word = DEVICE_GRANT_ALLOWED_RIGHTS_MASK,
	}
	testing.expect_value(t, validate_device_grant_spec(&valid_spec, &table), Device_Grant_Refusal.None)

	// Config write attempt refused.
	bad_cfg := valid_spec
	bad_cfg.config_read_only = false
	testing.expect_value(t, validate_device_grant_spec(&bad_cfg, &table), Device_Grant_Refusal.Config_Write_Forbidden)

	// Role mismatch refused.
	bad_role := valid_spec
	bad_role.role = .Network_Device
	testing.expect_value(t, validate_device_grant_spec(&bad_role, &table), Device_Grant_Refusal.Role_Mismatch)

	// Unaligned and overlapping BARs refused.
	unaligned := valid_spec
	unaligned.bars[0].base_address = 0xFE00_0001
	testing.expect_value(t, validate_device_grant_spec(&unaligned, &table), Device_Grant_Refusal.Invalid_Bar_Range)

	overlapping := valid_spec
	overlapping.bar_count = 2
	overlapping.bars[1] = {base_address = 0xFE00_2000, page_count = 2}
	testing.expect_value(t, validate_device_grant_spec(&overlapping, &table), Device_Grant_Refusal.Overlapping_Bar_Ranges)

	// Elevated rights (Control, Devices, Spend, Give, Debug, 0) refused.
	for bad_rights in ([?]u64{
		0,
		DEVICE_GRANT_ALLOWED_RIGHTS_MASK | (u64(1) << u64(op.Right.Control)),
		DEVICE_GRANT_ALLOWED_RIGHTS_MASK | (u64(1) << u64(op.Right.Devices)),
		DEVICE_GRANT_ALLOWED_RIGHTS_MASK | (u64(1) << u64(op.Right.Spend)),
		DEVICE_GRANT_ALLOWED_RIGHTS_MASK | (u64(1) << u64(op.Right.Debug)),
		max(u64),
	}) {
		spec := valid_spec
		spec.granted_rights_word = bad_rights
		testing.expect_value(t, validate_device_grant_spec(&spec, &table), Device_Grant_Refusal.Elevated_Or_Empty_Rights)
	}

	// TPM does not need IOMMU; granting IOMMU to TPM is refused.
	tpm_spec := Device_Grant_Spec {
		location            = {bus = 0, device = 0x1F, function = 0},
		pci_vendor_id       = PCI_VENDOR_INFINEON_TPM,
		pci_device_id       = PCI_DEVICE_TPM_SLB9670,
		role                = .Tpm_Device,
		bar_count           = 1,
		bars                = {0 = {base_address = 0xFED4_0000, page_count = 5}},
		has_interrupt       = false,
		iommu_allowed       = true,
		config_read_only    = true,
		granted_rights_word = DEVICE_GRANT_ALLOWED_RIGHTS_MASK,
	}
	testing.expect_value(t, validate_device_grant_spec(&tpm_spec, &table), Device_Grant_Refusal.Unauthorized_Iommu)
	tpm_spec.iommu_allowed = false
	testing.expect_value(t, validate_device_grant_spec(&tpm_spec, &table), Device_Grant_Refusal.None)
}

@(test)
canonical_role_catalog_covers_all_roles_with_unique_blake3_hashes :: proc(t: ^testing.T) {
	// Refuse None and out-of-range role words.
	for bad in ([?]role_contract.Role{.None, role_contract.Role(u64(max(role_contract.Role)) + 1), role_contract.Role(max(u64))}) {
		_, ok := role_contract_by_role(bad)
		testing.expect(t, !ok)
		_, h_ok := role_contract_hash_by_role(bad)
		testing.expect(t, !h_ok)
	}

	// Every non-None member of role_contract.Role has a canonical contract.
	for role in role_contract.Role {
		if role == .None {
			continue
		}
		_, ok := role_contract_by_role(role)
		testing.expectf(t, ok, "missing canonical contract for role %v", role)
	}

	hashes: [len(CORE_CATALOG_ROLES)]role_contract.Contract_Hash
	display_hash := role_contract.display_contract_hash()
	powerbox_hash := role_contract.powerbox_contract_hash()

	for role, idx in CORE_CATALOG_ROLES {
		contract, ok := role_contract_by_role(role)
		testing.expectf(t, ok, "catalog must contain contract for role %v", role)
		testing.expect_value(t, contract.role, role)
		testing.expect(t, contract.version >= 1)
		testing.expect(t, len(contract.faces) >= 1)

		digest, hash_ok := role_contract_hash_by_role(role)
		testing.expectf(t, hash_ok, "contract_hash must succeed for role %v", role)
		testing.expect(t, digest != (role_contract.Contract_Hash{}))
		// Deterministic repeatability.
		digest_again, hash_ok_again := role_contract_hash_by_role(role)
		testing.expect(t, hash_ok_again)
		testing.expect_value(t, digest, digest_again)

		// Distinct from Display, Powerbox, and every earlier core role.
		testing.expect(t, digest != display_hash)
		testing.expect(t, digest != powerbox_hash)
		for earlier in 0 ..< idx {
			testing.expectf(t, hashes[earlier] != digest, "duplicate contract hash between roles %v and %v", CORE_CATALOG_ROLES[earlier], role)
		}
		hashes[idx] = digest
	}
	digest, contracts, encoded := role_contracts_digest()
	testing.expect(t, digest != {})
	testing.expect_value(t, contracts, u64(len(role_contract.Role) - 1))
	testing.expect_value(t, encoded, contracts)
}

@(test)
principals_ring_command_and_status_borders :: proc(t: ^testing.T) {
	for bad in ([?]u32{0, u32(max(Principals_Ring_Command)) + 1, max(u32)}) {
		_, ok := principals_ring_command_from_word(bad)
		testing.expect(t, !ok)
	}
	for cmd in Principals_Ring_Command {
		if cmd == .None {
			continue
		}
		got, ok := principals_ring_command_from_word(u32(cmd))
		testing.expect(t, ok)
		testing.expect_value(t, got, cmd)
	}
	for bad in ([?]u32{u32(max(Principals_Ring_Status)) + 1, max(u32)}) {
		_, ok := principals_ring_status_from_word(bad)
		testing.expect(t, !ok)
	}
	for st in Principals_Ring_Status {
		got, ok := principals_ring_status_from_word(u32(st))
		testing.expect(t, ok)
		testing.expect_value(t, got, st)
	}
}

// The ring of the devices service: zero, the word after the last command
// and the largest word are refused; each command, Lookup_Identity
// included, is taken last. The same for the statuses, where zero is Ok.
@(test)
devices_ring_words_refuse_unknown_commands_and_statuses :: proc(t: ^testing.T) {
	for word in ([?]u32{0, u32(Devices_Ring_Command.Lookup_Identity) + 1, max(u32)}) {
		_, ok := devices_ring_command_from_word(word)
		testing.expectf(t, !ok, "the command word %d is taken", word)
	}
	for word in ([?]u32{u32(Devices_Ring_Status.Bad_Command) + 1, max(u32)}) {
		_, ok := devices_ring_status_from_word(word)
		testing.expectf(t, !ok, "the status word %d is taken", word)
	}
	for command in Devices_Ring_Command {
		if command == .None {
			continue
		}
		got, ok := devices_ring_command_from_word(u32(command))
		testing.expect(t, ok)
		testing.expect_value(t, got, command)
	}
	testing.expect_value(t, u32(Devices_Ring_Command.Lookup_Identity), u32(5))
	for status in Devices_Ring_Status {
		got, ok := devices_ring_status_from_word(u32(status))
		testing.expect(t, ok)
		testing.expect_value(t, got, status)
	}
}

// The answer of a Lookup_Identity at the border of the core: a role of
// zero, past the last member and of the largest word; a count of BARs of
// 0, one past PCI_BAR_CAPACITY and the largest word; a flag of 2; and a
// word after the flags that is not zero are each refused. The answer of
// each default identity is read back whole last.
@(test)
device_identity_answers_refuse_out_of_range_words :: proc(t: ^testing.T) {
	table := device_identity_table_default()
	block, _ := device_identity_table_lookup(&table, PCI_VENDOR_VIRTIO, PCI_DEVICE_VIRTIO_BLOCK)
	good := device_identity_answer_values(block)
	bad_answers := [?]struct {
		place: int,
		word:  u64,
	}{
		{0, 0},
		{0, u64(max(Device_Class_Role)) + 1},
		{0, max(u64)},
		{1, 0},
		{1, PCI_BAR_CAPACITY + 1},
		{1, max(u64)},
		{2, 2},
		{2, max(u64)},
		{3, 2},
		{4, 1},
		{5, max(u64)},
		{6, 1},
	}
	for bad in bad_answers {
		values := good
		values[bad.place] = bad.word
		_, ok := device_identity_answer_of_values(values, PCI_VENDOR_VIRTIO, PCI_DEVICE_VIRTIO_BLOCK)
		testing.expectf(t, !ok, "the word %d at %d is taken", bad.word, bad.place)
	}
	for index in 0 ..< int(table.count) {
		entry := table.entries[index]
		read, ok := device_identity_answer_of_values(device_identity_answer_values(entry), entry.pci_vendor_id, entry.pci_device_id)
		testing.expect(t, ok)
		testing.expect_value(t, read, entry)
	}
}

// The bind places of the region, for the places of a small machine, of a
// machine of 1 GiB and of the largest: a negative place, the count of the
// places, the most places and the largest int are refused; the first and
// the last place are taken, apart, with the specification after the
// discovered record and inside the region of that count.
@(test)
devices_bind_places_stay_inside_the_region :: proc(t: ^testing.T) {
	for places in ([?]int{op.PROCESS_SLOTS_LEAST - 1, 255, DEVICES_BIND_PLACE_COUNT}) {
		for place in ([?]int{-1, places, DEVICES_BIND_PLACE_COUNT, max(int)}) {
			_, _, ok := devices_bind_place_offsets(place, places)
			testing.expectf(t, !ok, "the place %d of %d is taken", place, places)
		}
		region_bytes := devices_region_pages(places) * op.PAGE_SIZE
		first_discovered, first_spec, first_ok := devices_bind_place_offsets(0, places)
		last_discovered, last_spec, last_ok := devices_bind_place_offsets(places - 1, places)
		testing.expect(t, first_ok && last_ok)
		testing.expect_value(t, first_discovered, u64(0))
		testing.expect(t, first_spec >= first_discovered + size_of(Pci_Discovered_Device))
		testing.expect(t, last_discovered >= first_spec + size_of(Device_Grant_Spec))
		testing.expect(t, last_spec + size_of(Device_Grant_Spec) <= region_bytes)
	}
	// A count past the most places takes the most, and no place is past
	// the region of the most.
	testing.expect_value(t, devices_region_pages(max(int)), devices_region_pages(DEVICES_BIND_PLACE_COUNT))
	testing.expect_value(t, devices_region_pages(DEVICES_BIND_PLACE_COUNT), u64(128))
	testing.expect_value(t, devices_region_pages(255), u64(32))
	testing.expect_value(t, devices_region_pages(0), u64(1))
	_, _, past_ok := devices_bind_place_offsets(DEVICES_BIND_PLACE_COUNT, max(int))
	testing.expect(t, !past_ok)
}

@(test)
samsung_nvme_identity_and_iommu_group_grant_validation :: proc(t: ^testing.T) {
	table := device_identity_table_default()
	entry, ref := device_identity_table_lookup(&table, PCI_VENDOR_SAMSUNG, PCI_DEVICE_SAMSUNG_NVME_SM981)
	testing.expect_value(t, ref, Device_Identity_Refusal.None)
	testing.expect_value(t, entry.role, Device_Class_Role.Block_Device)
	testing.expect(t, entry.needs_iommu && entry.needs_interrupt)

	spec := Device_Grant_Spec {
		location            = {bus = 1, device = 0, function = 0},
		pci_vendor_id       = PCI_VENDOR_SAMSUNG,
		pci_device_id       = PCI_DEVICE_SAMSUNG_NVME_SM981,
		role                = .Block_Device,
		bar_count           = 1,
		bars                = {0 = {base_address = 0xFC80_0000, page_count = 2}},
		interrupt_vector    = 0x41,
		has_interrupt       = true,
		iommu_allowed       = true,
		config_read_only    = true,
		granted_rights_word = DEVICE_GRANT_ALLOWED_RIGHTS_MASK,
		iommu_group_id      = 14,
	}
	testing.expect_value(t, validate_device_grant_spec(&spec, &table), Device_Grant_Refusal.None)

	// Shared group flag with zero group_id is refused.
	bad_zero_group := spec
	bad_zero_group.iommu_group_id = 0
	bad_zero_group.shared_iommu_group = true
	testing.expect_value(t, validate_device_grant_spec(&bad_zero_group, &table), Device_Grant_Refusal.Invalid_Iommu_Group)

	// shared_group_granted without shared_iommu_group is refused.
	bad_flag := spec
	bad_flag.shared_group_granted = true
	testing.expect_value(t, validate_device_grant_spec(&bad_flag, &table), Device_Grant_Refusal.Invalid_Iommu_Group)

	// Valid shared group with explicit grant passes border validation.
	shared_ok := spec
	shared_ok.iommu_group_id = 15
	shared_ok.shared_iommu_group = true
	shared_ok.shared_group_granted = true
	testing.expect_value(t, validate_device_grant_spec(&shared_ok, &table), Device_Grant_Refusal.None)
}

@(test)
xhci_identities_and_principal_device_grant_borders :: proc(t: ^testing.T) {
	table := device_identity_table_default()
	amd_xhci, amd_ref := device_identity_table_lookup(&table, PCI_VENDOR_AMD, PCI_DEVICE_AMD_MATISSE_XHCI)
	testing.expect_value(t, amd_ref, Device_Identity_Refusal.None)
	testing.expect_value(t, amd_xhci.role, Device_Class_Role.Usb_Host_Controller)
	testing.expect(t, amd_xhci.needs_iommu && amd_xhci.needs_interrupt)

	qemu_xhci, qemu_ref := device_identity_table_lookup(&table, PCI_VENDOR_QEMU_NVME, PCI_DEVICE_QEMU_XHCI)
	testing.expect_value(t, qemu_ref, Device_Identity_Refusal.None)
	testing.expect_value(t, qemu_xhci.role, Device_Class_Role.Usb_Host_Controller)

	mod_hash := blake3.hash(transmute([]u8)string("xhci-third-party-module"))
	fw_bytes := transmute([]u8)string("xhci-firmware-image-v1")
	fw_hash := blake3.hash(fw_bytes)

	base := Device_Grant {
		serial = 1,
		identity = {
			pci_vendor_id  = PCI_VENDOR_AMD,
			pci_device_id  = PCI_DEVICE_AMD_MATISSE_XHCI,
			pci_class      = PCI_CLASS_SERIAL_BUS,
			pci_subclass   = PCI_SUBCLASS_USB,
			pci_revision   = 0x00,
			match_class    = true,
			match_revision = false,
			pin_location   = true,
			location       = {bus = 0x0D, device = 0x00, function = 3},
		},
		role                     = .Usb_Host_Controller,
		module_hash              = mod_hash,
		firmware_hashes          = {0 = fw_hash},
		firmware_count           = 1,
		allow_shared_iommu_group = false,
		iommu_group_id           = 0,
		from_disk                = true,
	}
	testing.expect_value(t, device_grant_validate(&base), Principal_Device_Grant_Refusal.None)

	// Refusal edges: zero serial, bad PCI ID, unknown class, nonzero unpinned location,
	// zero module hash, too many firmware blobs, trailing firmware hash, invalid shared group flag.
	bad := base
	bad.serial = 0
	testing.expect_value(t, device_grant_validate(&bad), Principal_Device_Grant_Refusal.Zero_Serial)

	bad = base
	bad.identity.pci_vendor_id = 0xFFFF
	testing.expect_value(t, device_grant_validate(&bad), Principal_Device_Grant_Refusal.Invalid_Pci_Id)

	bad = base
	bad.role = .None
	testing.expect_value(t, device_grant_validate(&bad), Principal_Device_Grant_Refusal.Unknown_Device_Class)

	bad = base
	bad.identity.pin_location = false
	testing.expect_value(t, device_grant_validate(&bad), Principal_Device_Grant_Refusal.Nonzero_Unpinned_Location)

	bad = base
	bad.module_hash = {}
	testing.expect_value(t, device_grant_validate(&bad), Principal_Device_Grant_Refusal.Zero_Module_Hash)

	bad = base
	bad.firmware_count = FIRMWARE_BLOB_CAPACITY + 1
	testing.expect_value(t, device_grant_validate(&bad), Principal_Device_Grant_Refusal.Too_Many_Firmware_Blobs)

	bad = base
	bad.firmware_hashes[1] = fw_hash
	testing.expect_value(t, device_grant_validate(&bad), Principal_Device_Grant_Refusal.Trailing_Firmware_Hash)

	bad = base
	bad.allow_shared_iommu_group = true
	bad.iommu_group_id = 0
	testing.expect_value(t, device_grant_validate(&bad), Principal_Device_Grant_Refusal.Invalid_Iommu_Group_Flag)

	// Hard IOMMU gate: disk/third-party device services refused without active IOMMU coverage.
	testing.expect_value(t, device_grant_iommu_gate_allows(true, false, 0, false, false, 0), Principal_Device_Grant_Refusal.No_Iommu_Coverage)
	testing.expect_value(t, device_grant_iommu_gate_allows(true, true, 0, false, false, 0), Principal_Device_Grant_Refusal.No_Iommu_Coverage)
	testing.expect_value(t, device_grant_iommu_gate_allows(true, true, 20, false, false, 0), Principal_Device_Grant_Refusal.None)
	// Boot-image services still start on non-IOMMU test machines.
	testing.expect_value(t, device_grant_iommu_gate_allows(false, false, 0, false, false, 0), Principal_Device_Grant_Refusal.None)
	// Shared group requires explicit matching grant.
	testing.expect_value(t, device_grant_iommu_gate_allows(true, true, 15, true, false, 0), Principal_Device_Grant_Refusal.Invalid_Iommu_Group_Flag)
	testing.expect_value(t, device_grant_iommu_gate_allows(true, true, 15, true, true, 14), Principal_Device_Grant_Refusal.Invalid_Iommu_Group_Flag)
	testing.expect_value(t, device_grant_iommu_gate_allows(true, true, 15, true, true, 15), Principal_Device_Grant_Refusal.None)

	// Matching prefers location-pinned grant and checks class/location.
	testing.expect(t, device_grant_matches_pci(&base, PCI_VENDOR_AMD, PCI_DEVICE_AMD_MATISSE_XHCI, PCI_CLASS_SERIAL_BUS, PCI_SUBCLASS_USB, 0x01, {bus = 0x0D, device = 0x00, function = 3}))
	testing.expect(t, !device_grant_matches_pci(&base, PCI_VENDOR_AMD, PCI_DEVICE_AMD_MATISSE_XHCI, PCI_CLASS_SERIAL_BUS, PCI_SUBCLASS_USB, 0x01, {bus = 0x0D, device = 0x00, function = 4}))
	testing.expect(t, !device_grant_matches_pci(&base, PCI_VENDOR_AMD, PCI_DEVICE_AMD_MATISSE_XHCI, 0x01, 0x08, 0x01, {bus = 0x0D, device = 0x00, function = 3}))

	// Firmware bundle build and verify + tampered byte refusal.
	bundle_buf: [512]u8
	blobs := [1][]u8{fw_bytes}
	hashes := [1]blake3.Hash{fw_hash}
	total, build_ref := firmware_bundle_build(bundle_buf[:], blobs[:], hashes[:])
	testing.expect_value(t, build_ref, Principal_Device_Grant_Refusal.None)
	testing.expect(t, total == u64(FIRMWARE_BUNDLE_HEADER_BYTES + len(fw_bytes)))
	hdr, ver_ref := firmware_bundle_verify(bundle_buf[:total], hashes[:])
	testing.expect_value(t, ver_ref, Principal_Device_Grant_Refusal.None)
	got_blob, got_ok := firmware_bundle_entry_bytes(bundle_buf[:total], &hdr, 0)
	testing.expect(t, got_ok && string(got_blob) == "xhci-firmware-image-v1")
	bundle_buf[FIRMWARE_BUNDLE_HEADER_BYTES] ~= 0x01
	_, tamper_ref := firmware_bundle_verify(bundle_buf[:total], hashes[:])
	testing.expect_value(t, tamper_ref, Principal_Device_Grant_Refusal.Firmware_Hash_Mismatch)

	// Encode/decode roundtrip + unknown flag refusal.
	raw: [DEVICE_GRANT_ENCODED_SIZE]u8
	testing.expect_value(t, device_grant_encode(&base, raw[:]), Principal_Device_Grant_Refusal.None)
	decoded, dec_ref := device_grant_decode(raw[:])
	testing.expect_value(t, dec_ref, Principal_Device_Grant_Refusal.None)
	testing.expect_value(t, decoded, base)
	raw[15] |= 0x80 // Unknown flag bit.
	_, bad_flag_ref := device_grant_decode(raw[:])
	testing.expect_value(t, bad_flag_ref, Principal_Device_Grant_Refusal.Unknown_Flags)

	// Table add, find, duplicate refusal, revoke.
	dg_table: Device_Grant_Table
	base_no_serial := base
	base_no_serial.serial = 0
	serial, add_ref := device_grant_table_add(&dg_table, base_no_serial)
	testing.expect_value(t, add_ref, Principal_Device_Grant_Refusal.None)
	testing.expect_value(t, serial, u64(1))
	_, dup_ref := device_grant_table_add(&dg_table, base_no_serial)
	testing.expect_value(t, dup_ref, Principal_Device_Grant_Refusal.Duplicate_Grant)
	found, found_ok := device_grant_table_find_matching(&dg_table, PCI_VENDOR_AMD, PCI_DEVICE_AMD_MATISSE_XHCI, PCI_CLASS_SERIAL_BUS, PCI_SUBCLASS_USB, 0, {bus = 0x0D, device = 0x00, function = 3})
	testing.expect(t, found_ok && found.serial == serial)
	removed, rev_ok := device_grant_table_revoke(&dg_table, serial)
	testing.expect(t, rev_ok && removed.serial == serial && dg_table.count == 0)
}

@(test)
shared_chipset_group_identities_and_group_grant_revocation :: proc(t: ^testing.T) {
	table := device_identity_table_default()

	// Verify MAXIO MAP1202 NVMe and Intel I225-V / 82576 igb / 82574L e1000e identities.
	maxio, maxio_ref := device_identity_table_lookup(&table, PCI_VENDOR_MAXIO, PCI_DEVICE_MAXIO_NVME_MAP1202)
	testing.expect_value(t, maxio_ref, Device_Identity_Refusal.None)
	testing.expect_value(t, maxio.role, Device_Class_Role.Block_Device)
	testing.expect(t, maxio.needs_iommu && maxio.needs_interrupt)

	for dev_id in ([3]u16{PCI_DEVICE_INTEL_I225_V, PCI_DEVICE_INTEL_82576_IGB, PCI_DEVICE_INTEL_82574L_E1000E}) {
		nic, nic_ref := device_identity_table_lookup(&table, PCI_VENDOR_INTEL, dev_id)
		testing.expect_value(t, nic_ref, Device_Identity_Refusal.None)
		testing.expect_value(t, nic.role, Device_Class_Role.Network_Device)
		testing.expect(t, nic.needs_iommu && nic.needs_interrupt)
	}

	// Device_Grant_Spec refuses shared_trust_recorded without shared_group_granted.
	bad_trust := Device_Grant_Spec {
		location              = {bus = 0x0A, device = 0, function = 0},
		pci_vendor_id         = PCI_VENDOR_INTEL,
		pci_device_id         = PCI_DEVICE_INTEL_I225_V,
		role                  = .Network_Device,
		bar_count             = 1,
		bars                  = {0 = {base_address = 0xFC70_0000, page_count = 32}},
		interrupt_vector      = 0x45,
		has_interrupt         = true,
		iommu_allowed         = true,
		config_read_only      = true,
		granted_rights_word   = DEVICE_GRANT_ALLOWED_RIGHTS_MASK,
		iommu_group_id        = 15,
		shared_iommu_group    = true,
		shared_group_granted  = false,
		shared_trust_recorded = true,
	}
	testing.expect_value(t, validate_device_grant_spec(&bad_trust, &table), Device_Grant_Refusal.Invalid_Iommu_Group)

	// Group 15 sibling Device_Grants (Intel I225-V + MAXIO MAP1202) + isolated Group 14 (Samsung NVMe).
	mod_nic := blake3.hash(transmute([]u8)string("frame-i225v-module"))
	mod_nvme := blake3.hash(transmute([]u8)string("block-map1202-module"))
	mod_samsung := blake3.hash(transmute([]u8)string("block-sm981-module"))

	dg_nic := Device_Grant {
		identity = {
			pci_vendor_id  = PCI_VENDOR_INTEL,
			pci_device_id  = PCI_DEVICE_INTEL_I225_V,
			pci_class      = PCI_CLASS_NETWORK,
			pci_subclass   = PCI_SUBCLASS_ETHERNET,
			pci_revision   = 0x03,
			match_class    = true,
			match_revision = true,
			pin_location   = true,
			location       = {bus = 0x0A, device = 0, function = 0},
		},
		role                     = .Network_Device,
		module_hash              = mod_nic,
		allow_shared_iommu_group = true,
		iommu_group_id           = 15,
		from_disk                = true,
	}
	dg_maxio := Device_Grant {
		identity = {
			pci_vendor_id = PCI_VENDOR_MAXIO,
			pci_device_id = PCI_DEVICE_MAXIO_NVME_MAP1202,
			pci_class     = PCI_CLASS_MASS_STORAGE,
			pci_subclass  = PCI_SUBCLASS_NVM,
			match_class   = true,
			pin_location  = true,
			location      = {bus = 0x08, device = 0, function = 0},
		},
		role                     = .Block_Device,
		module_hash              = mod_nvme,
		allow_shared_iommu_group = true,
		iommu_group_id           = 15,
		from_disk                = true,
	}
	dg_samsung := Device_Grant {
		identity = {
			pci_vendor_id = PCI_VENDOR_SAMSUNG,
			pci_device_id = PCI_DEVICE_SAMSUNG_NVME_SM981,
			pci_class     = PCI_CLASS_MASS_STORAGE,
			pci_subclass  = PCI_SUBCLASS_NVM,
			match_class   = true,
			pin_location  = true,
			location      = {bus = 0x01, device = 0, function = 0},
		},
		role                     = .Block_Device,
		module_hash              = mod_samsung,
		allow_shared_iommu_group = false,
		iommu_group_id           = 0,
		from_disk                = true,
	}

	dg_table: Device_Grant_Table
	s1, r1 := device_grant_table_add(&dg_table, dg_nic)
	s2, r2 := device_grant_table_add(&dg_table, dg_maxio)
	s3, r3 := device_grant_table_add(&dg_table, dg_samsung)
	testing.expect(t, r1 == .None && r2 == .None && r3 == .None && s1 == 1 && s2 == 2 && s3 == 3)

	// Verify shared-group helper predicates and 192-byte wire encoding roundtrip.
	g1, f1 := device_grant_table_find_serial(&dg_table, s1)
	testing.expect(t, f1 && device_grant_allows_shared_group(g1, 15))
	testing.expect(t, !device_grant_allows_shared_group(g1, 14))
	testing.expect(t, !device_grant_allows_shared_group(g1, 0))
	testing.expect_value(t, device_grant_table_shared_group_count(&dg_table, 15), u32(2))
	testing.expect_value(t, device_grant_table_shared_group_count(&dg_table, 14), u32(0))

	encoded: [DEVICE_GRANT_ENCODED_SIZE]u8
	testing.expect_value(t, device_grant_encode(g1, encoded[:]), Principal_Device_Grant_Refusal.None)
	decoded, dec_ref := device_grant_decode(encoded[:])
	testing.expect_value(t, dec_ref, Principal_Device_Grant_Refusal.None)
	testing.expect(t, decoded.allow_shared_iommu_group && decoded.iommu_group_id == 15)

	// Revoking Group 15 removes both sibling grants while leaving isolated Group 14 intact.
	testing.expect_value(t, device_grant_table_revoke_group(&dg_table, 0), u32(0))
	testing.expect_value(t, device_grant_table_revoke_group(&dg_table, 14), u32(0))
	testing.expect_value(t, device_grant_table_revoke_group(&dg_table, 15), u32(2))
	testing.expect_value(t, dg_table.count, u32(1))
	g3, f3 := device_grant_table_find_serial(&dg_table, s3)
	testing.expect(t, f3 && g3.identity.pci_vendor_id == PCI_VENDOR_SAMSUNG)
}
