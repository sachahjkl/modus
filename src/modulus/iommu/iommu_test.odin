#+build !freestanding
package iommu

import "core:testing"
import "modus:contract/bridge_requester"

store_16 :: proc(bytes: []u8, offset: int, value: u16) {
	bytes[offset] = u8(value)
	bytes[offset + 1] = u8(value >> 8)
}

store_64 :: proc(bytes: []u8, offset: int, value: u64) {
	for index in 0 ..< 8 {
		bytes[offset + index] = u8(value >> (8 * uint(index)))
	}
}

// A table DMAR that a test builds, structure after structure.
Table_Builder :: struct {
	bytes:  [4096]u8,
	length: int,
}

builder_start :: proc(builder: ^Table_Builder, width_minus_one: u8) {
	builder.bytes[DMAR_HOST_ADDRESS_WIDTH] = width_minus_one
	builder.length = DMAR_STRUCTURES_START
}

// unit_add writes the header of a remapping unit and gives its offset: its
// scopes follow, then structure_end writes its length.
unit_add :: proc(builder: ^Table_Builder, flags: u8, segment: u16, base: u64) -> int {
	start := builder.length
	store_16(builder.bytes[:], start, STRUCTURE_UNIT)
	builder.bytes[start + 4] = flags
	store_16(builder.bytes[:], start + 6, segment)
	store_64(builder.bytes[:], start + 8, base)
	builder.length += UNIT_SIZE
	structure_end(builder, start)
	return start
}

// reserved_add writes the header of a reserved memory range from its first
// and its last byte.
reserved_add :: proc(builder: ^Table_Builder, segment: u16, first, last: u64) -> int {
	start := builder.length
	store_16(builder.bytes[:], start, STRUCTURE_RESERVED_MEMORY)
	store_16(builder.bytes[:], start + 6, segment)
	store_64(builder.bytes[:], start + 8, first)
	store_64(builder.bytes[:], start + 16, last)
	builder.length += RESERVED_MEMORY_SIZE
	structure_end(builder, start)
	return start
}

// scope_add writes a device scope at the end of the last structure: path
// holds a device and a function for each pair.
scope_add :: proc(builder: ^Table_Builder, structure: int, kind: u8, bus: u8, path: []u8) {
	start := builder.length
	builder.bytes[start] = kind
	builder.bytes[start + 1] = u8(SCOPE_HEADER_SIZE + len(path))
	builder.bytes[start + 5] = bus
	copy(builder.bytes[start + SCOPE_HEADER_SIZE:], path)
	builder.length += SCOPE_HEADER_SIZE + len(path)
	structure_end(builder, structure)
}

structure_end :: proc(builder: ^Table_Builder, structure: int) {
	store_16(builder.bytes[:], structure + 2, u16(builder.length - structure))
}

builder_table :: proc(builder: ^Table_Builder) -> []u8 {
	return builder.bytes[:builder.length]
}

// The flag INTR_REMAP of the table: QEMU with intremap=on sets it (with the
// bit 1, the opt-out of x2APIC, which the kernel does not read); a firmware
// that clears it gives no interrupt remapping.
@(test)
the_flag_of_interrupt_remapping :: proc(t: ^testing.T) {
	builder: Table_Builder
	builder_start(&builder, 38)
	unit_add(&builder, UNIT_INCLUDES_EVERY_DEVICE, 0, 0xFED9_0000)
	dmar, problem := dmar_read(builder_table(&builder))
	testing.expect_value(t, problem, Dmar_Problem.None)
	testing.expect(t, !dmar.interrupt_remapping)
	builder.bytes[DMAR_FLAGS] = 0x3
	dmar, problem = dmar_read(builder_table(&builder))
	testing.expect_value(t, problem, Dmar_Problem.None)
	testing.expect(t, dmar.interrupt_remapping)
	builder.bytes[DMAR_FLAGS] = 0x2
	dmar, _ = dmar_read(builder_table(&builder))
	testing.expect(t, !dmar.interrupt_remapping)
}

// The bridges of the bus of the tests: a root port at 0:1C.0 with bus 1
// behind it; a root port at 0:1E.0 with the buses 2 and 3, and a switch
// port at 2:0.0 with bus 3; a bridge at 0:1D.0 whose secondary bus is 0,
// which would make a loop.
Test_Bridge :: struct {
	bus, device, function, secondary, subordinate: u32,
}

@(rodata)
TEST_BRIDGES := [?]Test_Bridge{{0, 0x1C, 0, 1, 1}, {0, 0x1E, 0, 2, 3}, {2, 0, 0, 3, 3}, {0, 0x1D, 0, 0, 0}}

test_bridge_read :: proc "contextless" (bus, device, function: u32) -> (secondary: u32, subordinate: u32, found: bool) {
	for bridge in TEST_BRIDGES {
		if bridge.bus == bus && bridge.device == device && bridge.function == function {
			return bridge.secondary, bridge.subordinate, true
		}
	}
	return 0, 0, false
}

// resolve_all resolves each scope of a table, as the kernel does at its
// start.
resolve_all :: proc(dmar: ^Dmar) -> (resolved: [SCOPE_CAPACITY]Resolved_Scope) {
	for index in 0 ..< int(dmar.scope_count) {
		resolved[index] = scope_resolve(dmar.scopes[index], test_bridge_read)
	}
	return resolved
}

// The table that QEMU gives with -device intel-iommu: a width of 39 bits
// and one unit at 0xFED90000 that covers every device of segment 0, behind
// a bridge too.
@(test)
one_unit_that_covers_every_device :: proc(t: ^testing.T) {
	builder: Table_Builder
	builder_start(&builder, 38)
	unit_add(&builder, UNIT_INCLUDES_EVERY_DEVICE, 0, 0xFED9_0000)
	dmar, problem := dmar_read(builder_table(&builder))
	testing.expect_value(t, problem, Dmar_Problem.None)
	testing.expect_value(t, dmar.host_address_width, u32(39))
	testing.expect_value(t, dmar.unit_count, u32(1))
	testing.expect_value(t, dmar.units[0].register_base, u64(0xFED9_0000))
	testing.expect_value(t, dmar.reserved_range_count, u32(0))
	resolved := resolve_all(&dmar)
	identifiers := [?]u16{requester(0, 2, 0), requester(1, 0, 0), requester(200, 31, 7)}
	for identifier in identifiers {
		unit, covered := unit_of(&dmar, &resolved, identifier)
		testing.expect(t, covered)
		testing.expect_value(t, unit, u32(0))
	}
}

// The table that QEMU 10 gives: no flag, a scope of the interrupt
// controller, then one scope for each function of bus 0, with a bridge
// scope for a root port. A device behind the root port is covered through
// the buses of the bridge; a function that no scope names is not.
@(test)
one_unit_that_lists_its_functions :: proc(t: ^testing.T) {
	builder: Table_Builder
	builder_start(&builder, 47)
	unit := unit_add(&builder, 0, 0, 0xFED9_0000)
	scope_add(&builder, unit, 3, 0xFF, {0, 0}) // The interrupt controller: no requester.
	scope_add(&builder, unit, SCOPE_ENDPOINT, 0, {2, 0})
	scope_add(&builder, unit, SCOPE_BRIDGE, 0, {0x1E, 0}) // The buses 2 and 3.
	scope_add(&builder, unit, SCOPE_ENDPOINT, 0, {0x1C, 0, 0, 0}) // A path of two pairs: the device 0 of bus 1.
	scope_add(&builder, unit, SCOPE_ENDPOINT, 0, {0x1D, 0, 0, 0}) // Through the bridge that loops: not resolved.
	scope_add(&builder, unit, SCOPE_ENDPOINT, 0, {0x1F, 0, 0, 0}) // Through no bridge: not resolved.
	dmar, problem := dmar_read(builder_table(&builder))
	testing.expect_value(t, problem, Dmar_Problem.None)
	testing.expect_value(t, dmar.scope_count, u32(5))
	resolved := resolve_all(&dmar)
	testing.expect(t, resolved[0].found && resolved[0].requester == requester(0, 2, 0))
	testing.expect(t, resolved[1].found && resolved[1].first_bus == 2 && resolved[1].last_bus == 3)
	testing.expect(t, resolved[2].found && resolved[2].requester == requester(1, 0, 0))
	testing.expect(t, !resolved[3].found)
	testing.expect(t, !resolved[4].found)
	covered_requesters := [?]u16{requester(0, 2, 0), requester(0, 0x1E, 0), requester(2, 0, 0), requester(3, 4, 1), requester(1, 0, 0)}
	for identifier in covered_requesters {
		_, covered := unit_of(&dmar, &resolved, identifier)
		testing.expect(t, covered)
	}
	uncovered_requesters := [?]u16{requester(0, 3, 0), requester(0, 2, 1), requester(1, 3, 0), requester(4, 0, 0)}
	for identifier in uncovered_requesters {
		_, covered := unit_of(&dmar, &resolved, identifier)
		testing.expect(t, !covered)
	}
}

// A machine of Intel: a unit for the graphics device at 0:2.0, a unit with
// INCLUDE_PCI_ALL for every other device, a reserved range of the graphics
// device and one of the USB controller at 0:14.0, which the firmware uses
// for its keyboard.
@(test)
two_units_and_reserved_ranges :: proc(t: ^testing.T) {
	builder: Table_Builder
	builder_start(&builder, 38)
	graphics := unit_add(&builder, 0, 0, 0xFED9_0000)
	scope_add(&builder, graphics, SCOPE_ENDPOINT, 0, {2, 0})
	every := unit_add(&builder, UNIT_INCLUDES_EVERY_DEVICE, 0, 0xFED9_1000)
	scope_add(&builder, every, 3, 0xF0, {0x1F, 0}) // The interrupt controller.
	stolen := reserved_add(&builder, 0, 0x7C00_0000, 0x7C7F_FFFF)
	scope_add(&builder, stolen, SCOPE_ENDPOINT, 0, {2, 0})
	keyboard := reserved_add(&builder, 0, 0x7B80_0000, 0x7B81_FFFF)
	scope_add(&builder, keyboard, SCOPE_ENDPOINT, 0, {0x14, 0})
	dmar, problem := dmar_read(builder_table(&builder))
	testing.expect_value(t, problem, Dmar_Problem.None)
	testing.expect_value(t, dmar.unit_count, u32(2))
	testing.expect_value(t, dmar.units[1].register_base, u64(0xFED9_1000))
	testing.expect(t, !dmar.units[0].includes_every_device && dmar.units[1].includes_every_device)
	testing.expect_value(t, dmar.reserved_range_count, u32(2))
	testing.expect_value(t, dmar.reserved_ranges[0].start, u64(0x7C00_0000))
	testing.expect_value(t, dmar.reserved_ranges[0].end, u64(0x7C80_0000))
	testing.expect_value(t, dmar.reserved_ranges[1].end, u64(0x7B82_0000))
	testing.expect_value(t, dmar.scope_count, u32(3))
	testing.expect(t, dmar.scopes[1].reserved && dmar.scopes[1].owner == 0)
	testing.expect(t, dmar.scopes[2].reserved && dmar.scopes[2].owner == 1)
	resolved := resolve_all(&dmar)
	testing.expect(t, resolved[2].found && resolved[2].requester == requester(0, 0x14, 0))
	// The graphics device goes to its own unit; the USB controller, a device
	// behind a root port and any other device to the unit of every device. A
	// scope of a reserved range chooses no unit.
	unit, covered := unit_of(&dmar, &resolved, requester(0, 2, 0))
	testing.expect(t, covered)
	testing.expect_value(t, unit, u32(0))
	others := [?]u16{requester(0, 0x14, 0), requester(1, 0, 0), requester(0, 2, 1)}
	for identifier in others {
		unit, covered = unit_of(&dmar, &resolved, identifier)
		testing.expect(t, covered)
		testing.expect_value(t, unit, u32(1))
	}
}

// Each form that the kernel does not program gives its problem, and the
// IOMMU stays off.
@(test)
the_forms_that_the_kernel_refuses :: proc(t: ^testing.T) {
	{
		table: [DMAR_STRUCTURES_START - 1]u8
		_, problem := dmar_read(table[:])
		testing.expect_value(t, problem, Dmar_Problem.Too_Short)
	}
	{
		table: [DMAR_STRUCTURES_START]u8
		_, problem := dmar_read(table[:])
		testing.expect_value(t, problem, Dmar_Problem.No_Unit)
	}
	{
		builder: Table_Builder
		builder_start(&builder, 38)
		for index in 0 ..< UNIT_CAPACITY + 1 {
			unit_add(&builder, 0, 0, 0xFED9_0000 + u64(index) * 0x1000)
		}
		_, problem := dmar_read(builder_table(&builder))
		testing.expect_value(t, problem, Dmar_Problem.Too_Many_Units)
	}
	{
		builder: Table_Builder
		builder_start(&builder, 38)
		unit_add(&builder, UNIT_INCLUDES_EVERY_DEVICE, 1, 0xFED9_0000)
		_, problem := dmar_read(builder_table(&builder))
		testing.expect_value(t, problem, Dmar_Problem.Other_Segment)
	}
	{
		// A reserved range that is not whole pages, and one whose end wraps.
		builder: Table_Builder
		builder_start(&builder, 38)
		unit_add(&builder, UNIT_INCLUDES_EVERY_DEVICE, 0, 0xFED9_0000)
		reserved := reserved_add(&builder, 0, 0x7B80_0000, 0x7B80_0FFE)
		_, problem := dmar_read(builder_table(&builder))
		testing.expect_value(t, problem, Dmar_Problem.Bad_Structure)
		store_64(builder.bytes[:], reserved + 16, max(u64))
		_, problem = dmar_read(builder_table(&builder))
		testing.expect_value(t, problem, Dmar_Problem.Bad_Structure)
		store_64(builder.bytes[:], reserved + 8, 0x7B80_1000)
		store_64(builder.bytes[:], reserved + 16, 0x7B80_0FFF) // The last byte before the first.
		_, problem = dmar_read(builder_table(&builder))
		testing.expect_value(t, problem, Dmar_Problem.Bad_Structure)
	}
	{
		builder: Table_Builder
		builder_start(&builder, 38)
		unit_add(&builder, UNIT_INCLUDES_EVERY_DEVICE, 0, 0xFED9_0000)
		for _ in 0 ..< RESERVED_RANGE_CAPACITY + 1 {
			reserved_add(&builder, 0, 0x7B80_0000, 0x7B80_0FFF)
		}
		_, problem := dmar_read(builder_table(&builder))
		testing.expect_value(t, problem, Dmar_Problem.Too_Many_Ranges)
	}
	{
		builder: Table_Builder
		builder_start(&builder, 38)
		unit := unit_add(&builder, 0, 0, 0xFED9_0000)
		scope_add(&builder, unit, SCOPE_ENDPOINT, 0, {0x1C, 0, 0, 0, 0, 0, 0, 0, 0, 0})
		_, problem := dmar_read(builder_table(&builder))
		testing.expect_value(t, problem, Dmar_Problem.Long_Path)
	}
	{
		builder: Table_Builder
		builder_start(&builder, 38)
		unit := unit_add(&builder, 0, 0, 0xFED9_0000)
		for index in 0 ..< SCOPE_CAPACITY + 1 {
			scope_add(&builder, unit, SCOPE_ENDPOINT, u8(index / 32), {u8(index % 32), 0})
		}
		_, problem := dmar_read(builder_table(&builder))
		testing.expect_value(t, problem, Dmar_Problem.Too_Many_Scopes)
	}
	{
		// A path with an odd count of bytes, and with none.
		builder: Table_Builder
		builder_start(&builder, 38)
		unit := unit_add(&builder, 0, 0, 0xFED9_0000)
		scope_add(&builder, unit, SCOPE_ENDPOINT, 0, {2, 0, 3})
		_, problem := dmar_read(builder_table(&builder))
		testing.expect_value(t, problem, Dmar_Problem.Bad_Structure)
		builder_start(&builder, 38)
		unit = unit_add(&builder, 0, 0, 0xFED9_0000)
		scope_add(&builder, unit, SCOPE_BRIDGE, 0, {})
		_, problem = dmar_read(builder_table(&builder))
		testing.expect_value(t, problem, Dmar_Problem.Bad_Structure)
	}
	{
		// A scope that passes the end of its unit, a scope shorter than its
		// header, which would never move the reader, and a unit that ends
		// with too few bytes for the header of a scope.
		builder: Table_Builder
		builder_start(&builder, 38)
		unit := unit_add(&builder, 0, 0, 0xFED9_0000)
		scope_add(&builder, unit, SCOPE_ENDPOINT, 0, {2, 0})
		scope := unit + UNIT_SIZE
		builder.bytes[scope + 1] = SCOPE_HEADER_SIZE + 3
		_, problem := dmar_read(builder_table(&builder))
		testing.expect_value(t, problem, Dmar_Problem.Bad_Structure)
		builder.bytes[scope + 1] = 0
		_, problem = dmar_read(builder_table(&builder))
		testing.expect_value(t, problem, Dmar_Problem.Bad_Structure)
		builder.bytes[scope + 1] = SCOPE_HEADER_SIZE + 2
		store_16(builder.bytes[:], unit + 2, UNIT_SIZE + SCOPE_HEADER_SIZE - 1)
		builder.length = unit + UNIT_SIZE + SCOPE_HEADER_SIZE - 1
		_, problem = dmar_read(builder_table(&builder))
		testing.expect_value(t, problem, Dmar_Problem.Bad_Structure)
	}
	{
		// A length that passes the end of the table, and a length of 0,
		// which would never move the reader.
		builder: Table_Builder
		builder_start(&builder, 38)
		unit := unit_add(&builder, UNIT_INCLUDES_EVERY_DEVICE, 0, 0xFED9_0000)
		store_16(builder.bytes[:], unit + 2, UNIT_SIZE + 1)
		_, problem := dmar_read(builder_table(&builder))
		testing.expect_value(t, problem, Dmar_Problem.Bad_Structure)
		store_16(builder.bytes[:], unit + 2, 0)
		_, problem = dmar_read(builder_table(&builder))
		testing.expect_value(t, problem, Dmar_Problem.Bad_Structure)
	}
}

// The header of a bridge, and its secondary and subordinate buses. The kind
// of a bridge is in the host tests of the package bridge_requester.
@(test)
the_header_of_a_bridge :: proc(t: ^testing.T) {
	header: [HEADER_WORDS]u32
	header[3] = 0x0001_0000 // The header type 1.
	header[6] = 0x0003_0200 // Primary 0, secondary 2, subordinate 3.
	testing.expect(t, header_is_bridge(header))
	secondary, subordinate := bridge_buses(header)
	testing.expect_value(t, secondary, u32(2))
	testing.expect_value(t, subordinate, u32(3))
	header[3] = 0
	testing.expect(t, !header_is_bridge(header))
}

// The shared requester of a conventional bridge, as QEMU 10 gives it to the
// unit: a bridge from PCI Express to PCI (pcie-pci-bridge) makes each
// request with its secondary bus, the device 0 and the function 0; a bridge
// with no capability of PCI Express (pci-bridge, i82801b11-bridge) makes it
// with its own requester.
@(test)
the_shared_requester_of_a_conventional_bridge :: proc(t: ^testing.T) {
	configuration: [bridge_requester.CONFIGURATION_WORDS]u32
	// No list of capabilities: the bridge itself, at 0:1C.0, before bus 1.
	testing.expect_value(t, bridge_shared_requester(&configuration, 0, 0x1C, 0, 1), requester(0, 0x1C, 0))
	configuration[1] = bridge_requester.STATUS_CAPABILITIES
	configuration[0x34 / 4] = 0x40
	configuration[0x40 / 4] = u32(bridge_requester.PORT_PCI_EXPRESS_TO_PCI) << 20 | bridge_requester.CAPABILITY_PCI_EXPRESS
	port, found := bridge_requester.express_port_type(&configuration)
	testing.expect(t, found)
	testing.expect_value(t, port, u32(bridge_requester.PORT_PCI_EXPRESS_TO_PCI))
	// A bridge from PCI Express to PCI at 1:0.0, before bus 2.
	testing.expect_value(t, bridge_shared_requester(&configuration, 1, 0, 0, 2), requester(2, 0, 0))
	// A bridge from PCI to PCI Express (the port type after it) is
	// conventional too, and names itself.
	configuration[0x40 / 4] = u32(bridge_requester.PORT_PCI_EXPRESS_TO_PCI + 1) << 20 | bridge_requester.CAPABILITY_PCI_EXPRESS
	testing.expect(t, !bridge_requester.bridge_passes_requesters(&configuration))
	testing.expect_value(t, bridge_shared_requester(&configuration, 3, 4, 1, 5), requester(3, 4, 1))
}

// The descriptors of the queue of invalidations, bit by bit from the
// specification: the kind in the bits 3:0, the granularity in 5:4, the
// domain identifier in 31:16, and no bit that QEMU checks as reserved.
@(test)
the_descriptors_of_the_queue :: proc(t: ^testing.T) {
	testing.expect_value(t, descriptor_context(5), [2]u64{1 | 2 << 4 | 5 << 16, 0})
	testing.expect_value(t, descriptor_context(0)[0], u64(1 | 2 << 4)) // The identifier 0 of the caching mode.
	testing.expect_value(t, descriptor_context(7, true), [2]u64{1 | 1 << 4, 0})
	// The IOTLB with the drain of the writes (bit 6) and of the reads (bit 7).
	testing.expect_value(t, descriptor_iotlb(5), [2]u64{2 | 2 << 4 | 1 << 6 | 1 << 7 | 5 << 16, 0})
	testing.expect_value(t, descriptor_iotlb(0, true), [2]u64{2 | 1 << 4 | 1 << 6 | 1 << 7, 0})
	testing.expect_value(t, descriptor_interrupt_entry(9), [2]u64{4 | 1 << 4 | 9 << 32, 0})
	testing.expect_value(t, descriptor_interrupt_entry(0, true), [2]u64{4, 0})
	// The wait: the status write (bit 5), the fence (bit 6), the number in
	// 63:32, and the address aligned to 4 bytes.
	wait := descriptor_wait(0x1234_5040, 77)
	testing.expect_value(t, wait, [2]u64{5 | 1 << 5 | 1 << 6 | u64(77) << 32, 0x1234_5040})
	testing.expect_value(t, descriptor_wait(0x1234_5043, 1)[1], u64(0x1234_5040))
	// The reserved bits that QEMU 10 refuses in each kind.
	testing.expect_value(t, descriptor_context(0xFFFF)[0] & 0xFFFC_0000_0000_F1C0, u64(0))
	testing.expect_value(t, descriptor_iotlb(0xFFFF)[0] & 0xFFFF_FFFF_0000_F100, u64(0))
	testing.expect_value(t, descriptor_interrupt_entry(0xFFFF)[0] & 0xFFFF_0000_07FF_F1E0, u64(0))
	testing.expect_value(t, wait[0] & 0xFFFF_F180, u64(0))
	// The queue of one page, and its tail in the bits 18:4.
	testing.expect_value(t, queue_address_register(0x7654_3000), u64(0x7654_3000))
	testing.expect_value(t, queue_tail_register(3), u64(0x30))
	testing.expect_value(t, queue_tail_register(QUEUE_DESCRIPTORS), u64(0))
	testing.expect_value(t, QUEUE_DESCRIPTORS * DESCRIPTOR_SIZE, 4096)
}

// The device windows.
@(test)
the_device_windows :: proc(t: ^testing.T) {
	testing.expect_value(t, window_address(0), u64(1) << 38)
	testing.expect_value(t, window_address(1) - window_address(0), WINDOW_SIZE)
	// The windows of 2048 memory objects end where a domain of 39 bits ends.
	testing.expect_value(t, window_address(2047) + WINDOW_SIZE, domain_address_end(3))
	testing.expect_value(t, WINDOW_PAGES, u64(32768))
}

// The range of segment 0 that holds bus 0, as QEMU q35 gives it.
@(test)
the_configuration_memory_of_bus_0 :: proc(t: ^testing.T) {
	table: [MCFG_ENTRIES_START + 2 * MCFG_ENTRY_SIZE]u8
	// First a range of another segment, then the range of segment 0.
	store_64(table[:], MCFG_ENTRIES_START, 0xC000_0000)
	store_16(table[:], MCFG_ENTRIES_START + 8, 1)
	store_64(table[:], MCFG_ENTRIES_START + MCFG_ENTRY_SIZE, 0xB000_0000)
	table[MCFG_ENTRIES_START + MCFG_ENTRY_SIZE + 11] = 0xFF
	memory, found := mcfg_read(table[:])
	testing.expect(t, found)
	testing.expect_value(t, memory.base, u64(0xB000_0000))
	testing.expect_value(t, memory.last_bus, u8(0xFF))
	_, found = mcfg_read(table[:MCFG_ENTRIES_START + MCFG_ENTRY_SIZE])
	testing.expect(t, !found)
	testing.expect_value(t, configuration_offset(0, 17, 0, 0x10), u64(17 << 15 | 0x10))
	testing.expect_value(t, configuration_offset(1, 0, 0, 0), CONFIGURATION_BUS_SIZE)
}

// A device with a register of ports, a memory register of 32 bits and one
// of 64 bits: two bases. A bridge gives no base.
@(test)
the_memory_bases_of_a_function :: proc(t: ^testing.T) {
	header: [HEADER_WORDS]u32
	header[0] = 0x1042_1AF4
	header[4] = 0xC041 // Ports.
	header[5] = 0xFEB1_1000 // Memory, 32 bits.
	header[8] = 0xFE00_000C // Memory, 64 bits, prefetchable: the low half.
	header[9] = 0x0000_0001 // The high half.
	bases, count := header_memory_bases(header)
	testing.expect_value(t, count, 2)
	testing.expect_value(t, bases[0], u64(0xFEB1_1000))
	testing.expect_value(t, bases[1], u64(0x1_FE00_0000))
	testing.expect(t, !header_is_multi_function(header))

	header[3] = 0x0081_0000 // A bridge, with several functions.
	bases, count = header_memory_bases(header)
	testing.expect_value(t, count, 0)
	testing.expect(t, header_is_multi_function(header))

	identifier := requester(0, 17, 0)
	testing.expect_value(t, identifier, u16(0x88))
	testing.expect_value(t, requester_device(identifier), u32(17))
	testing.expect_value(t, requester_function(requester(0, 31, 7)), u32(7))
	testing.expect_value(t, requester_bus(requester(3, 0, 0)), u32(3))
}

// The bits of each entry, from the specification.
@(test)
the_entries_of_the_tables :: proc(t: ^testing.T) {
	root := root_entry(0x1234_5000)
	testing.expect_value(t, root[0], u64(0x1234_5001))
	testing.expect_value(t, root[1], u64(0))

	entry := context_entry(0x7_6543_2000, 4, 9)
	testing.expect_value(t, entry[0], u64(0x7_6543_2001)) // Present; FPD and the type 0.
	testing.expect_value(t, entry[1], u64(2 | 9 << 8)) // 48 bits; the domain 9.
	testing.expect_value(t, context_entry(0x2000, 3, 1)[1], u64(1 | 1 << 8)) // 39 bits.

	table := table_entry(0xABC_DEF0_1FFF)
	testing.expect_value(t, table, u64(0xABC_DEF0_1003))
	// A page that the service can write, and one that it can only read:
	// the device gets no right that the handle did not carry.
	testing.expect_value(t, page_entry(0xABC_DEF0_1FFF, true), u64(0xABC_DEF0_1003))
	read_only := page_entry(0xABC_DEF0_1FFF, false)
	testing.expect_value(t, read_only, u64(0xABC_DEF0_1001))
	testing.expect(t, read_only & ENTRY_WRITE == 0)
	testing.expect(t, entry_present(read_only))
	testing.expect(t, !entry_present(0))
	testing.expect_value(t, domain_address_end(3), u64(1) << 39)
	testing.expect_value(t, domain_address_end(4), u64(1) << 48)

	address := u64(3) << 39 | u64(5) << 30 | u64(7) << 21 | u64(11) << 12 | 0x123
	testing.expect_value(t, level_index(address, 4), u64(3))
	testing.expect_value(t, level_index(address, 3), u64(5))
	testing.expect_value(t, level_index(address, 2), u64(7))
	testing.expect_value(t, level_index(address, 1), u64(11))
}

// The fields of the capability that the kernel reads, with the values of
// the unit of QEMU: 48 and 39 bits, the fault records at 0x220, the IOTLB
// at 0x200.
@(test)
the_capability_of_a_unit :: proc(t: ^testing.T) {
	capability := u64(6) << 8 | u64(0x22) << 24 | u64(1) << 55 | u64(1) << 54 | 2
	testing.expect_value(t, capability_levels(capability), u32(4))
	testing.expect_value(t, capability_levels(u64(2) << 8), u32(3))
	testing.expect_value(t, capability_levels(u64(1) << 8), u32(0))
	offset, count := capability_fault_records(capability)
	testing.expect_value(t, offset, u64(0x220))
	testing.expect_value(t, count, u64(1))
	testing.expect(t, capability_drains(capability))
	testing.expect(t, !capability_drains(capability &~ (1 << 54)))
	testing.expect(t, !capability_drains(capability &~ (1 << 55)))
	testing.expect_value(t, capability_domain_count(capability), u64(256))
	testing.expect(t, !capability_caching_mode(capability))
	testing.expect(t, capability_caching_mode(capability | 1 << 7))
	// The extended capability of QEMU with intremap=on: the queue (bit 1)
	// and interrupt remapping (bit 3).
	extended := u64(0x20) << 8 | 1 << 1 | 1 << 3
	testing.expect(t, extended_queue(extended))
	testing.expect(t, extended_interrupt_remapping(extended))
	testing.expect(t, !extended_queue(extended &~ (1 << 1)))
	testing.expect(t, !extended_interrupt_remapping(extended &~ (1 << 3)))
	testing.expect(t, !extended_coherent(0))
	// QEMU gives a width of 39 bits by default: MGAW 38 in the bits 21:16.
	testing.expect_value(t, capability_address_width(u64(38) << 16), u32(WINDOW_ADDRESS_WIDTH))
	testing.expect_value(t, capability_address_width(u64(35) << 16 | capability), u32(36))

	// A command keeps translation on and drops the one-shot bits.
	status := GLOBAL_TRANSLATION | GLOBAL_ROOT_TABLE | GLOBAL_WRITE_BUFFER
	testing.expect_value(t, global_command(status, GLOBAL_ROOT_TABLE), GLOBAL_TRANSLATION | GLOBAL_ROOT_TABLE)
	// It keeps the queue and remapping on, and drops the one-shot bit of the
	// interrupt table.
	status = GLOBAL_TRANSLATION | GLOBAL_QUEUED_INVALIDATION | GLOBAL_INTERRUPT_TABLE
	testing.expect_value(t, global_command(status, GLOBAL_INTERRUPT_REMAPPING), GLOBAL_TRANSLATION | GLOBAL_QUEUED_INVALIDATION | GLOBAL_INTERRUPT_REMAPPING)
}

// A mode that the firmware left on refuses the unit, in this order.
@(test)
the_modes_that_the_firmware_left_on :: proc(t: ^testing.T) {
	testing.expect_value(t, global_status_problem(0), Global_Status_Problem.None)
	testing.expect_value(t, global_status_problem(GLOBAL_ROOT_TABLE), Global_Status_Problem.None)
	testing.expect_value(t, global_status_problem(GLOBAL_TRANSLATION | GLOBAL_QUEUED_INVALIDATION), Global_Status_Problem.Translation_On)
	testing.expect_value(t, global_status_problem(GLOBAL_QUEUED_INVALIDATION), Global_Status_Problem.Queued_Invalidation_On)
	testing.expect_value(t, global_status_problem(GLOBAL_INTERRUPT_REMAPPING), Global_Status_Problem.Interrupt_Remapping_On)
}

// The entry of a message interrupt and the address that its device writes,
// bit by bit from the specification, and as QEMU 10 reads them.
@(test)
the_interrupt_entries :: proc(t: ^testing.T) {
	// The vector 64 to the processor 3, for the device 1:0.0 only.
	entry := interrupt_entry(64, 3, requester(1, 0, 0))
	testing.expect_value(t, entry[0], u64(1) | u64(64) << 16 | u64(3) << 40)
	testing.expect_value(t, entry[1], u64(0x100) | u64(1) << 18)
	// Physical mode, fixed delivery, at the edge, faults recorded: the bits
	// 15:1 are 0.
	testing.expect_value(t, entry[0] & 0xFFFE, u64(0))
	// The register of the table: 16 entries are 2^(3 + 1), and no x2APIC.
	testing.expect_value(t, interrupt_table_register(0x55_5000), u64(0x55_5003))
	testing.expect_value(t, interrupt_table_register(0x55_5000) & (1 << 11), u64(0))
	// The remappable form: 0xFEE, the index in the bits 19:5, its bit 15 in
	// the bit 2, the bit 4 set, no subhandle.
	testing.expect_value(t, message_address(0), u64(0xFEE0_0010))
	testing.expect_value(t, message_address(5), u64(0xFEE0_00B0))
	testing.expect_value(t, message_address(0x8001), u64(0xFEE0_0034))
	testing.expect_value(t, message_address(15) & (1 << 3), u64(0))
	// The forged message of the test: 0xFEEF_0010 names the entry 0x7800.
	forged := u64(0xFEEF_0010)
	testing.expect_value(t, forged >> 5 & 0x7FFF | (forged >> 2 & 1) << 15, u64(0x7800))
	testing.expect(t, 0x7800 >= INTERRUPT_TABLE_ENTRIES)
}

// The first faults of a device are whole lines, then one line at each
// power of two.
@(test)
the_lines_of_a_fault_storm :: proc(t: ^testing.T) {
	testing.expect_value(t, fault_line(0), Fault_Line.None)
	for count in u64(1) ..= FAULT_LINES {
		testing.expect_value(t, fault_line(count), Fault_Line.Whole)
	}
	testing.expect_value(t, fault_line(5), Fault_Line.None)
	testing.expect_value(t, fault_line(8), Fault_Line.Count)
	testing.expect_value(t, fault_line(9), Fault_Line.None)
	testing.expect_value(t, fault_line(1 << 20), Fault_Line.Count)
	lines := 0
	for count in u64(1) ..= 1_000_000 {
		if fault_line(count) != .None {
			lines += 1
		}
	}
	testing.expect_value(t, lines, FAULT_LINES + 17) // The powers of two from 8 to 524 288.
}

// A record of a write of the device 0:17.0 to the page 0x3F2A000, with the
// reason 6, and a free record.
@(test)
a_fault_record :: proc(t: ^testing.T) {
	high := u64(1) << 63 | u64(6) << 32 | u64(requester(0, 17, 0))
	fault, recorded := fault_read(0x3F2_A123, high)
	testing.expect(t, recorded)
	testing.expect_value(t, fault.address, u64(0x3F2_A000))
	testing.expect_value(t, fault.requester, u16(0x88))
	testing.expect_value(t, fault.reason, u16(6))
	testing.expect(t, !fault.read)
	fault, recorded = fault_read(0, high | 1 << 62)
	testing.expect(t, fault.read)
	_, recorded = fault_read(0x3F2_A000, high &~ (1 << 63))
	testing.expect(t, !recorded)
	testing.expect(t, !fault.interrupt)
}

// A record of a refused interrupt, as QEMU writes it for a DMA write to the
// interrupt addresses: the requester 0xFFFF, the reason 0x21 (an index past
// the table), the index in the bits 63:48 of the first word, and no address.
@(test)
a_record_of_a_refused_interrupt :: proc(t: ^testing.T) {
	high := u64(1) << 63 | u64(0x21) << 32 | 0xFFFF
	fault, recorded := fault_read(u64(0x7800) << 48, high)
	testing.expect(t, recorded)
	testing.expect(t, fault.interrupt)
	testing.expect_value(t, fault.index, u16(0x7800))
	testing.expect_value(t, fault.address, u64(0))
	testing.expect_value(t, fault.requester, u16(0xFFFF))
	testing.expect_value(t, fault.reason, u16(0x21))
	// Each reason from 0x20 to 0x26 is a refused interrupt; 0x1F and 0x30
	// are not.
	for reason in u64(0x20) ..= 0x26 {
		fault, _ = fault_read(0, u64(1) << 63 | reason << 32)
		testing.expect(t, fault.interrupt)
	}
	fault, _ = fault_read(0, u64(1) << 63 | u64(0x1F) << 32)
	testing.expect(t, !fault.interrupt)
	fault, _ = fault_read(0, u64(1) << 63 | u64(0x30) << 32)
	testing.expect(t, !fault.interrupt)
}

@(private = "file")
ecam_array_read_32 :: proc "contextless" (user: rawptr, offset: u32) -> u32 {
	words := (^[PCIE_CONFIG_SIZE / 4]u32)(user)
	if offset > PCIE_CONFIG_SIZE - 4 || (offset & 3) != 0 {
		return max(u32)
	}
	return words[offset / 4]
}

// PCIe Extended Capability ACS (0x000D) parser handles malformed chains,
// surprise unplug, loops, partial bits, and full isolation bits.
@(test)
pcie_acs_extended_capability_parsing :: proc(t: ^testing.T) {
	// Nil callback and empty/all-ones ECAM space return not found.
	testing.expect(t, !pcie_acs_read(nil, nil).found)

	words: [PCIE_CONFIG_SIZE / 4]u32
	testing.expect(t, !pcie_acs_read(ecam_array_read_32, &words).found)

	words[0x100 / 4] = max(u32)
	testing.expect(t, !pcie_acs_read(ecam_array_read_32, &words).found)

	// Self-loop and two-node cycle terminate without hanging.
	words[0x100 / 4] = u32(0x0001) | (u32(0x100) << 20)
	testing.expect(t, !pcie_acs_read(ecam_array_read_32, &words).found)
	words[0x100 / 4] = u32(0x0001) | (u32(0x140) << 20)
	words[0x140 / 4] = u32(0x0002) | (u32(0x100) << 20)
	testing.expect(t, !pcie_acs_read(ecam_array_read_32, &words).found)

	// Out-of-bounds next pointer (> 0xFF8) is refused cleanly.
	words[0x100 / 4] = u32(0x0001) | (u32(0xFFC) << 20)
	testing.expect(t, !pcie_acs_read(ecam_array_read_32, &words).found)

	// Valid chain: AER (0x0001) at 0x100 -> ACS (0x000D) at 0x180.
	words = {}
	words[0x100 / 4] = u32(0x0001) | (u32(1) << 16) | (u32(0x180) << 20)
	words[0x180 / 4] = u32(PCIE_EXT_CAP_ACS) | (u32(1) << 16)
	// Capability supports ACS_ISOLATION_MASK, but control has bits disabled -> no isolation.
	words[0x184 / 4] = u32(ACS_ISOLATION_MASK) | (u32(ACS_SOURCE_VALIDATION) << 16)
	info := pcie_acs_read(ecam_array_read_32, &words)
	testing.expect(t, info.found)
	testing.expect_value(t, info.offset, u32(0x180))
	testing.expect_value(t, info.capability, ACS_ISOLATION_MASK)
	testing.expect_value(t, info.control, ACS_SOURCE_VALIDATION)
	testing.expect(t, !acs_isolates(info))

	// Exact 0x001D (SV | RR | CR | UF) in both capability and control isolates.
	words[0x184 / 4] = u32(ACS_ISOLATION_MASK) | (u32(ACS_ISOLATION_MASK) << 16)
	testing.expect(t, acs_isolates(pcie_acs_read(ecam_array_read_32, &words)))

	// Including TB (0x001F) also isolates; missing UF (0x000D) does not.
	words[0x184 / 4] = u32(ACS_ISOLATION_MASK | ACS_TRANSLATION_BLOCKING) | (u32(ACS_ISOLATION_MASK | ACS_TRANSLATION_BLOCKING) << 16)
	testing.expect(t, acs_isolates(pcie_acs_read(ecam_array_read_32, &words)))
	words[0x184 / 4] = u32(ACS_ISOLATION_MASK) | (u32(ACS_ISOLATION_MASK &~ ACS_UPSTREAM_FORWARDING) << 16)
	testing.expect(t, !acs_isolates(pcie_acs_read(ecam_array_read_32, &words)))
}

// Page-aligned BAR sub-range lookup matches sub-ranges inside a BAR (even
// after an excluded MSI-X page) and refuses misaligned, out-of-range, or
// overflowing queries.
@(test)
bar_subrange_lookup_and_edges :: proc(t: ^testing.T) {
	// Normalization refusals and alignment.
	_, ok := bar_window_page_aligned(0, 0x4000)
	testing.expect(t, !ok)
	_, ok = bar_window_page_aligned(0xFE00_0000, 0)
	testing.expect(t, !ok)
	_, ok = bar_window_page_aligned(max(u64) - 0xFFF, 0x2000)
	testing.expect(t, !ok)

	win, win_ok := bar_window_page_aligned(0xFE00_0000, 0x4000)
	testing.expect(t, win_ok)
	testing.expect_value(t, win, Bar_Window{base = 0xFE00_0000, size = 0x4000})

	// Refusal edges: zero, unaligned, before base, past end, overflow.
	testing.expect(t, !bar_subrange_matches(win, 0, 0x1000))
	testing.expect(t, !bar_subrange_matches(win, 0xFE00_0000, 0))
	testing.expect(t, !bar_subrange_matches(win, 0xFE00_0001, 0x1000))
	testing.expect(t, !bar_subrange_matches(win, 0xFE00_0000, 0x1001))
	testing.expect(t, !bar_subrange_matches(win, 0xFDFF_F000, 0x1000))
	testing.expect(t, !bar_subrange_matches(win, 0xFE00_0000, 0x5000))
	testing.expect(t, !bar_subrange_matches(win, 0xFE00_3000, 0x2000))
	testing.expect(t, !bar_subrange_matches(win, 0xFE00_0000, max(u64) - 0xFFF))

	// Valid sub-ranges: whole BAR, before MSI-X page, and after MSI-X page.
	testing.expect(t, bar_subrange_matches(win, 0xFE00_0000, 0x4000))
	testing.expect(t, bar_subrange_matches(win, 0xFE00_0000, 0x2000))
	testing.expect(t, bar_subrange_matches(win, 0xFE00_2000, 0x2000))
	testing.expect(t, bar_subrange_matches(win, 0xFE00_3000, 0x1000))

	// Topology lookup resolves sub-range after excluded MSI-X page and skips bridges.
	topo: Topology_Table
	topo.functions[0] = {requester = requester(0, 1, 1), is_bridge = true, bar_count = 1, bars = {0 = win}}
	topo.functions[1] = {requester = requester(1, 0, 0), is_bridge = false, bar_count = 1, bars = {0 = win}}
	topo.count = 2
	idx, found := topology_find_bar_owner(&topo, 0xFE00_2000, 0x2000)
	testing.expect(t, found)
	testing.expect_value(t, idx, 1)
	// Size 0 probe (Device_Create .Message) matches BAR base.
	idx, found = topology_find_bar_owner(&topo, 0xFE00_0000, 0)
	testing.expect(t, found)
	testing.expect_value(t, idx, 1)
	// Sub-range past end finds nothing.
	_, found = topology_find_bar_owner(&topo, 0xFE00_4000, 0x1000)
	testing.expect(t, !found)
}

// Hardware IOMMU group computation models house-desktop isolation: isolated
// NVMe (Group 14), coalesced non-ACS chipset switch (Group 15), multi-function
// GPU+audio without ACS (Group 16), isolated multi-function CPU xHCI+audio
// with ACS (Groups 20 & 21), conventional PCI bridge, and IVRS alias coalescing.
@(test)
hardware_iommu_group_coalescing :: proc(t: ^testing.T) {
	topo: Topology_Table
	add_fn :: proc(tbl: ^Topology_Table, fn: Topology_Function) -> u16 {
		idx := u16(tbl.count)
		tbl.functions[idx] = fn
		tbl.count += 1
		return idx
	}

	// Root Port 00:01.1 (ACS on) -> Samsung NVMe 01:00.0 (dedicated group).
	rp_nvme := add_fn(&topo, {requester = requester(0, 1, 1), is_bridge = true, passes_requesters = true, acs_isolates = true})
	_ = add_fn(&topo, {requester = requester(1, 0, 0), has_parent_bridge = true, parent_bridge_index = rp_nvme})

	// Root Port 00:01.2 (ACS on) -> AMD 500 Chipset 02:00.0 (xHCI), 02:00.1 (SATA), 02:00.2 (Switch Upstream, no ACS)
	// -> Downstream ports 03:04.0 & 03:08.0 (no ACS) -> Wi-Fi 06:00.0, MAXIO NVMe 08:00.0, I225-V 0a:00.0.
	rp_chipset := add_fn(&topo, {requester = requester(0, 1, 2), is_bridge = true, passes_requesters = true, acs_isolates = true})
	_ = add_fn(&topo, {requester = requester(2, 0, 0), is_multi_function = true, has_parent_bridge = true, parent_bridge_index = rp_chipset})
	_ = add_fn(&topo, {requester = requester(2, 0, 1), is_multi_function = true, has_parent_bridge = true, parent_bridge_index = rp_chipset})
	sw_up := add_fn(&topo, {requester = requester(2, 0, 2), is_bridge = true, is_multi_function = true, passes_requesters = true, acs_isolates = false, has_parent_bridge = true, parent_bridge_index = rp_chipset})
	sw_dn1 := add_fn(&topo, {requester = requester(3, 4, 0), is_bridge = true, passes_requesters = true, acs_isolates = false, has_parent_bridge = true, parent_bridge_index = sw_up})
	sw_dn2 := add_fn(&topo, {requester = requester(3, 8, 0), is_bridge = true, passes_requesters = true, acs_isolates = false, has_parent_bridge = true, parent_bridge_index = sw_up})
	_ = add_fn(&topo, {requester = requester(6, 0, 0), has_parent_bridge = true, parent_bridge_index = sw_dn1})
	_ = add_fn(&topo, {requester = requester(8, 0, 0), has_parent_bridge = true, parent_bridge_index = sw_dn2})
	_ = add_fn(&topo, {requester = requester(0x0A, 0, 0), has_parent_bridge = true, parent_bridge_index = sw_dn2})

	// Root Port 00:03.1 (ACS on) -> RTX 4070 SUPER 0b:00.0 + Audio 0b:00.1 (multi-function without ACS).
	rp_gpu := add_fn(&topo, {requester = requester(0, 3, 1), is_bridge = true, passes_requesters = true, acs_isolates = true})
	_ = add_fn(&topo, {requester = requester(0x0B, 0, 0), is_multi_function = true, has_parent_bridge = true, parent_bridge_index = rp_gpu})
	_ = add_fn(&topo, {requester = requester(0x0B, 0, 1), is_multi_function = true, has_parent_bridge = true, parent_bridge_index = rp_gpu})

	// Root Port 00:08.1 (ACS on) -> Matisse 0d:00.3 (xHCI, ACS on) & 0d:00.4 (HD Audio, ACS on).
	rp_cpu := add_fn(&topo, {requester = requester(0, 8, 1), is_bridge = true, passes_requesters = true, acs_isolates = true})
	_ = add_fn(&topo, {requester = requester(0x0D, 0, 3), is_multi_function = true, acs_isolates = true, has_parent_bridge = true, parent_bridge_index = rp_cpu})
	_ = add_fn(&topo, {requester = requester(0x0D, 0, 4), is_multi_function = true, acs_isolates = true, has_parent_bridge = true, parent_bridge_index = rp_cpu})

	// Conventional PCI bridge 00:1C.0 -> two endpoints 0E:01.0 and 0E:02.0.
	conv_br := add_fn(&topo, {requester = requester(0, 0x1C, 0), is_bridge = true, passes_requesters = false})
	_ = add_fn(&topo, {requester = requester(0x0E, 1, 0), has_parent_bridge = true, parent_bridge_index = conv_br})
	_ = add_fn(&topo, {requester = requester(0x0E, 2, 0), has_parent_bridge = true, parent_bridge_index = conv_br})

	// Standalone bus 0 devices coalesced by an IVRS alias pair.
	_ = add_fn(&topo, {requester = requester(0, 0x15, 0)})
	_ = add_fn(&topo, {requester = requester(0, 0x16, 0)})
	aliases := [?]Alias_Pair{{source = requester(0, 0x16, 0), target = requester(0, 0x15, 0)}}

	groups := groups_compute(&topo, aliases[:])

	// Group 14 (Samsung NVMe): isolated, endpoint_count == 1, shared == false.
	nvme_g, nvme_ok := group_lookup(&groups, requester(1, 0, 0))
	testing.expect(t, nvme_ok)
	testing.expect(t, nvme_g.group_id != 0)
	testing.expect_value(t, nvme_g.endpoint_count, u16(1))
	testing.expect(t, !nvme_g.shared)

	// Group 15 (AMD 500 Chipset): all 5 endpoints share one group_id, shared == true.
	chipset_reqs := [?]u16{requester(2, 0, 0), requester(2, 0, 1), requester(6, 0, 0), requester(8, 0, 0), requester(0x0A, 0, 0)}
	chip_g, chip_ok := group_lookup(&groups, chipset_reqs[0])
	testing.expect(t, chip_ok)
	testing.expect(t, chip_g.group_id != nvme_g.group_id)
	testing.expect_value(t, chip_g.endpoint_count, u16(5))
	testing.expect(t, chip_g.shared)
	for req in chipset_reqs[1:] {
		member, ok := group_lookup(&groups, req)
		testing.expect(t, ok)
		testing.expect_value(t, member.group_id, chip_g.group_id)
		testing.expect(t, member.shared)
	}

	// Group 16 (RTX 4070 SUPER + Audio): coalesced, endpoint_count == 2, shared == true.
	gpu_g, gpu_ok := group_lookup(&groups, requester(0x0B, 0, 0))
	aud_g, aud_ok := group_lookup(&groups, requester(0x0B, 0, 1))
	testing.expect(t, gpu_ok && aud_ok)
	testing.expect_value(t, gpu_g.group_id, aud_g.group_id)
	testing.expect_value(t, gpu_g.endpoint_count, u16(2))
	testing.expect(t, gpu_g.shared)
	testing.expect(t, gpu_g.group_id != nvme_g.group_id && gpu_g.group_id != chip_g.group_id)

	// Groups 20 & 21 (Matisse xHCI & Audio with ACS): separate isolated groups.
	xhci_g, xhci_ok := group_lookup(&groups, requester(0x0D, 0, 3))
	hda_g, hda_ok := group_lookup(&groups, requester(0x0D, 0, 4))
	testing.expect(t, xhci_ok && hda_ok)
	testing.expect(t, xhci_g.group_id != hda_g.group_id)
	testing.expect(t, !xhci_g.shared && !hda_g.shared)

	// Conventional bridge endpoints coalesce into one shared group.
	conv1, c1_ok := group_lookup(&groups, requester(0x0E, 1, 0))
	conv2, c2_ok := group_lookup(&groups, requester(0x0E, 2, 0))
	testing.expect(t, c1_ok && c2_ok)
	testing.expect_value(t, conv1.group_id, conv2.group_id)
	testing.expect(t, conv1.shared)

	// IVRS alias pair coalesces 00:15.0 and 00:16.0.
	al1, a1_ok := group_lookup(&groups, requester(0, 0x15, 0))
	al2, a2_ok := group_lookup(&groups, requester(0, 0x16, 0))
	testing.expect(t, a1_ok && a2_ok)
	testing.expect_value(t, al1.group_id, al2.group_id)
	testing.expect(t, al1.shared)

	// Unknown requester returns found = false.
	_, unknown_ok := group_lookup(&groups, requester(0x7F, 0, 0))
	testing.expect(t, !unknown_ok)
}
