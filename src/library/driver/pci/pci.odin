// PCI: the bus of the devices of the first machine. The root service reads
// and writes the configuration of each device through two ports; it holds
// them, and no other process does. It gives a device service exactly one
// device (GRANT_ roles below): the memory of its registers, one message
// interrupt, memory for its queues, and a copy of its configuration. A
// device behind a conventional bridge comes with the registers of each
// other device behind that bridge.
//
// The device service does not write the configuration: the root service
// enables the device, gives it the right to use memory (bus master), and
// sets its message interrupt (MSI-X) before the start of the service.
package pci

import "base:intrinsics"
import "driver:driver_harness"
import op "modus:contract/operation"
import "modus:system"

// The roles of the context of a device service of a PCI device.
GRANT_INTERRUPT :: 1 // A message interrupt (operation.Device_Kind.Message).
GRANT_QUEUES :: 2 // Memory for the queues of the device: the device reads and writes it.
GRANT_MACHINE :: 3 // The machine, with the right Physical only.
GRANT_CONFIGURATION :: 4 // Memory, with Read: one page, the first 256 bytes of the configuration.
GRANT_BAR :: 5 // GRANT_BAR + n: memory, the registers in BAR n. 0: not given.
BAR_COUNT :: 6 // The base address registers of a device of type 0.
// GRANT_BRIDGE_DEVICE + n: memory, the registers of the first memory BAR of
// another device behind the same conventional bridge. Every device there
// shares one requester, and the kernel makes its domain only for a service
// that holds the registers of each of them. 0: not given.
GRANT_BRIDGE_DEVICE :: GRANT_BAR + BAR_COUNT
BRIDGE_DEVICE_COUNT :: 2 // The other devices behind one conventional bridge that a device service can hold.
// Read-only verified firmware blob bundle memory object delivered to a device
// service when its Device_Grant names firmware blob hashes (0: none).
GRANT_FIRMWARE :: GRANT_BRIDGE_DEVICE + BRIDGE_DEVICE_COUNT
#assert(GRANT_FIRMWARE < op.CONTEXT_LOG)
// Context values carrying firmware bundle byte length and blob count when
// GRANT_FIRMWARE is present.
VALUE_FIRMWARE_BYTES :: 0
VALUE_FIRMWARE_COUNT :: 1

// service_context_trial writes a stand-in handle into each slot that the
// context of a device service can take: the log, the machine, each other
// device behind a bridge, the interrupt, each BAR, the configuration, the
// queues, and the ring of its contract at ring_slot. The root service reads
// its refusal before it arms the device, so a layout whose slots meet
// stops the start while the device still makes no request. Each real start
// takes a part of these slots, so a trial that passes is a start that
// passes.
service_context_trial :: proc "contextless" (ring_slot: int) -> (trial: system.Context_Grants) {
	stand_in := system.Grant{handle = 1}
	system.grant_put(&trial, op.CONTEXT_LOG, stand_in)
	system.grant_put(&trial, GRANT_MACHINE, stand_in)
	for index in 0 ..< BRIDGE_DEVICE_COUNT {
		system.grant_put(&trial, GRANT_BRIDGE_DEVICE + index, stand_in)
	}
	system.grant_put(&trial, GRANT_FIRMWARE, stand_in)
	system.grant_put(&trial, GRANT_INTERRUPT, stand_in)
	for index in 0 ..< BAR_COUNT {
		system.grant_put(&trial, GRANT_BAR + index, stand_in)
	}
	system.grant_put(&trial, GRANT_CONFIGURATION, stand_in)
	system.grant_put(&trial, GRANT_QUEUES, stand_in)
	system.grant_put(&trial, ring_slot, stand_in)
	return trial
}

CONFIGURATION_SIZE :: 256 // The bytes of the configuration of a device that the copy holds: the space of PCI before PCI Express.
QUEUE_PAGES :: 8 // The pages of the memory of the queues that the root service gives a device service.

PORT_ADDRESS :: 0xCF8 // The port of the address of the configuration (mechanism 1).
PORT_DATA :: 0xCFC // The port of the data of the configuration.
PORT_COUNT :: 8 // The ports from PORT_ADDRESS that the root service holds: 0xCF8 to 0xCFF.

// A place on the bus.
Place :: struct {
	bus, device, function: u32, // Bus 0 to 255, device 0 to 31, function 0 to 7.
}

// read_32 reads a word of the configuration of a device, through the two
// ports. The offset is aligned down on 4. Only the holder of the ports, the
// root service, calls it.
read_32 :: proc "contextless" (place: Place, offset: u32) -> u32 {
	system.port_write_32(PORT_ADDRESS, 1 << 31 | place.bus << 16 | place.device << 11 | place.function << 8 | offset &~ 3)
	return system.port_read_32(PORT_DATA)
}

// write_32 writes a word of the configuration of a device.
write_32 :: proc "contextless" (place: Place, offset: u32, value: u32) {
	system.port_write_32(PORT_ADDRESS, 1 << 31 | place.bus << 16 | place.device << 11 | place.function << 8 | offset &~ 3)
	system.port_write_32(PORT_DATA, value)
}

// read_16 reads 16 bits of the configuration, at an offset aligned on 2.
read_16 :: proc "contextless" (place: Place, offset: u32) -> u16 {
	return u16(read_32(place, offset) >> (8 * (offset & 2)))
}

// write_16 writes 16 bits of the configuration: it reads the word, changes
// its half, and writes it back.
write_16 :: proc "contextless" (place: Place, offset: u32, value: u16) {
	word := read_32(place, offset)
	shift := 8 * (offset & 2)
	write_32(place, offset, word &~ (0xFFFF << shift) | u32(value) << shift)
}

OFFSET_COMMAND :: 0x04 // The command register.
OFFSET_HEADER_TYPE :: 0x0C // The word whose byte 2 is the header type: 1 is a bridge.
OFFSET_BUS_NUMBERS :: 0x18 // A bridge: the primary, the secondary and the subordinate bus, one byte each.
OFFSET_BAR :: 0x10 // The first base address register.
OFFSET_CAPABILITIES :: 0x34 // The pointer to the first capability.
COMMAND_MEMORY :: 1 << 1 // The device answers its memory.
COMMAND_BUS_MASTER :: 1 << 2 // The device can read and write memory: its queues.
COMMAND_NO_LINE_INTERRUPT :: 1 << 10 // The device sends no interrupt of a line: it uses message interrupts.
// Closed set of PCI capability identifiers read by device services.
Capability_Id :: enum u8 {
	Pci_Express = 0x10,
	Msi_X       = 0x11,
}

// Format property: PCIe capability register offsets and Function-Level Reset bits.
PCIE_OFFSET_DEVICE_CAPABILITIES :: u32(0x04) // u32
PCIE_OFFSET_DEVICE_CONTROL :: u32(0x08) // u16
PCIE_OFFSET_DEVICE_STATUS :: u32(0x0A) // u16
PCIE_DEV_CAP_FLR :: u32(1) << 28 // Device supports Function-Level Reset.
PCIE_DEV_CTL_INITIATE_FLR :: u16(1) << 15 // Initiate Function-Level Reset.
PCIE_DEV_STS_TRANSACTIONS_PENDING :: u16(1) << 5 // Non-posted transactions still in flight.
// Format property: PCIe Base Specification minimum 100 ms FLR completion time.
PCIE_FLR_WAIT_MILLISECONDS :: u64(100)
// Plan value: bounded poll iterations waiting for Transactions Pending to clear.
PCIE_FLR_PENDING_POLL_LIMIT :: u32(1000)

// Format property: MSI-X table entry size (16 bytes) and max disjoint BAR
// sub-ranges after subtracting up to 2 page ranges (table + PBA).
MSIX_ENTRY_BYTES :: u64(16)
BAR_SUBRANGE_CAPACITY :: 3

// Bar: the memory of one base address register.
Bar :: struct {
	address: u64, // The physical address of the registers.
	size:    u64, // 0: no memory.
}

// bars reads the memory of the six base address registers. A register of
// ports gives no memory. The size comes from the bits that the device keeps
// at 0; the memory of the device is off during the read, so it is only for
// a device that nothing uses yet. A device in use: bar_address.
bars :: proc "contextless" (place: Place) -> (result: [BAR_COUNT]Bar) {
	command := read_16(place, OFFSET_COMMAND)
	write_16(place, OFFSET_COMMAND, command &~ COMMAND_MEMORY)
	defer write_16(place, OFFSET_COMMAND, command)
	for index := 0; index < BAR_COUNT; index += 1 {
		offset := u32(OFFSET_BAR + 4 * index)
		low := read_32(place, offset)
		if low & 1 != 0 {
			continue // Ports.
		}
		wide := low >> 1 & 3 == 2
		write_32(place, offset, max(u32))
		mask := u64(read_32(place, offset) &~ 0xF)
		write_32(place, offset, low)
		address := u64(low &~ 0xF)
		if wide && index + 1 < BAR_COUNT {
			high := read_32(place, offset + 4)
			write_32(place, offset + 4, max(u32))
			mask |= u64(read_32(place, offset + 4)) << 32
			write_32(place, offset + 4, high)
			address |= u64(high) << 32
		} else {
			mask |= 0xFFFF_FFFF_0000_0000
		}
		if mask != 0xFFFF_FFFF_0000_0000 && address != 0 {
			result[index] = {address = address, size = ~mask + 1}
		}
		if wide {
			index += 1
		}
	}
	return result
}

// bar_address reads the address of the memory of one base address register
// and writes nothing: the memory of the device stays on. 0: a register of
// ports, or no address. It gives no size: a size needs a write of all ones
// with the memory of the device off, which a device in use cannot take
// (src/md/infrastructure/whole_frame.md).
bar_address :: proc "contextless" (place: Place, index: int) -> u64 {
	if index < 0 || index >= BAR_COUNT {
		return 0
	}
	offset := u32(OFFSET_BAR + 4 * index)
	low := read_32(place, offset)
	if low & 1 != 0 {
		return 0 // Ports.
	}
	address := u64(low &~ 0xF)
	if low >> 1 & 3 == 2 && index + 1 < BAR_COUNT {
		address |= u64(read_32(place, offset + 4)) << 32
	}
	return address
}

// bar_addresses reads the memory address of each base address register from
// a copy of the configuration, with no port access and no write. A port
// register, an unset register, and the upper half of a 64-bit register
// give 0.
bar_addresses :: proc "contextless" (configuration: []u8) -> (addresses: [BAR_COUNT]u64) {
	if len(configuration) < CONFIGURATION_SIZE {
		return {}
	}
	for index := 0; index < BAR_COUNT; index += 1 {
		offset := OFFSET_BAR + 4 * index
		low := intrinsics.unaligned_load((^u32)(&configuration[offset]))
		if low & 1 != 0 {
			continue // Ports.
		}
		wide := (low >> 1) & 3 == 2
		address := u64(low &~ 0xF)
		if wide {
			if index + 1 < BAR_COUNT {
				high := intrinsics.unaligned_load((^u32)(&configuration[offset + 4]))
				address |= u64(high) << 32
			} else {
				address = 0 // A 64-bit BAR cannot start at the last slot.
			}
		}
		addresses[index] = address
		if wide {
			index += 1
		}
	}
	return addresses
}

// capability gives the offset of the first capability of a kind in a copy
// of the configuration, or 0.
capability :: proc "contextless" (configuration: []u8, kind: Capability_Id) -> u32 {
	if len(configuration) < CONFIGURATION_SIZE {
		return 0
	}
	offset := u32(configuration[OFFSET_CAPABILITIES]) &~ 3
	for _ in 0 ..< 48 {
		if offset < 0x40 || offset > CONFIGURATION_SIZE - 4 {
			return 0
		}
		if configuration[offset] == u8(kind) {
			return offset
		}
		offset = u32(configuration[offset + 1]) &~ 3
	}
	return 0
}

// Parsed MSI-X capability layout: table and PBA BAR indices, byte offsets,
// and byte sizes.
Msix_Layout :: struct {
	table_bar:    u32,
	table_offset: u64,
	table_bytes:  u64,
	pba_bar:      u32,
	pba_offset:   u64,
	pba_bytes:    u64,
	table_size:   u16, // 1..=2048 entries.
}

// Why bar_split_excluding_msix refused a BAR or MSI-X layout.
Bar_Subrange_Refusal :: enum u8 {
	None                  = 0,
	Invalid_Bar           = 1,
	Msix_Table_Out_Of_Bar = 2,
	Msix_Pba_Out_Of_Bar   = 3,
	Address_Overflow      = 4,
}

// Disjoint, ascending, page-aligned sub-ranges of one BAR after excluding
// MSI-X Table and PBA pages.
Bar_Subrange_Split :: struct {
	ranges: [BAR_SUBRANGE_CAPACITY]Bar,
	count:  int,
}

// msix_layout_parse parses the MSI-X capability (ID 0x11) from a 256-byte
// PCI configuration copy.
msix_layout_parse :: proc "contextless" (configuration: []u8) -> (layout: Msix_Layout, found: bool) {
	cap := capability(configuration, .Msi_X)
	if cap == 0 || int(cap) + 12 > len(configuration) {
		return {}, false
	}
	control := intrinsics.unaligned_load((^u16)(&configuration[cap + 2]))
	table_word := intrinsics.unaligned_load((^u32)(&configuration[cap + 4]))
	pba_word := intrinsics.unaligned_load((^u32)(&configuration[cap + 8]))
	entries := u16((control & 0x07FF) + 1)
	table_bytes := u64(entries) * MSIX_ENTRY_BYTES
	pba_bytes := ((u64(entries) + 63) / 64) * 8
	return {
		table_bar    = table_word & 7,
		table_offset = u64(table_word &~ u32(7)),
		table_bytes  = table_bytes,
		pba_bar      = pba_word & 7,
		pba_offset   = u64(pba_word &~ u32(7)),
		pba_bytes    = pba_bytes,
		table_size   = entries,
	}, true
}

// bar_split_excluding_msix subtracts the page-aligned MSI-X Table and PBA
// page ranges from bar (at bar_index), yielding 0..3 disjoint page-aligned
// sub-ranges. Refuses zero/unaligned BARs, out-of-bounds MSI-X table/PBA
// offsets, and arithmetic overflow.
bar_split_excluding_msix :: proc "contextless" (bar_index: u32, bar: Bar, msix: Msix_Layout) -> (split: Bar_Subrange_Split, refusal: Bar_Subrange_Refusal) {
	page_size := u64(op.PAGE_SIZE)
	page_mask := page_size - 1
	if bar_index >= BAR_COUNT || bar.address == 0 || bar.size == 0 || (bar.address & page_mask) != 0 {
		return {}, .Invalid_Bar
	}
	if bar.size > max(u64) - page_mask {
		return {}, .Address_Overflow
	}
	bar_aligned_size := (bar.size + page_mask) &~ page_mask
	if bar_aligned_size > max(u64) - bar.address {
		return {}, .Address_Overflow
	}

	Span :: struct {
		start: u64,
		end:   u64,
	}
	excluded: [2]Span
	ex_count := 0

	if msix.table_bar == bar_index {
		if msix.table_bytes == 0 || msix.table_offset > bar.size || msix.table_bytes > bar.size - msix.table_offset {
			return {}, .Msix_Table_Out_Of_Bar
		}
		raw_end := msix.table_offset + msix.table_bytes
		if raw_end > max(u64) - page_mask {
			return {}, .Address_Overflow
		}
		excluded[ex_count] = {
			start = msix.table_offset &~ page_mask,
			end   = min((raw_end + page_mask) &~ page_mask, bar_aligned_size),
		}
		ex_count += 1
	}

	if msix.pba_bar == bar_index {
		if msix.pba_bytes == 0 || msix.pba_offset > bar.size || msix.pba_bytes > bar.size - msix.pba_offset {
			return {}, .Msix_Pba_Out_Of_Bar
		}
		raw_end := msix.pba_offset + msix.pba_bytes
		if raw_end > max(u64) - page_mask {
			return {}, .Address_Overflow
		}
		excluded[ex_count] = {
			start = msix.pba_offset &~ page_mask,
			end   = min((raw_end + page_mask) &~ page_mask, bar_aligned_size),
		}
		ex_count += 1
	}

	if ex_count == 2 && excluded[1].start < excluded[0].start {
		excluded[0], excluded[1] = excluded[1], excluded[0]
	}
	// Merge overlapping or adjacent excluded page intervals.
	if ex_count == 2 && excluded[1].start <= excluded[0].end {
		if excluded[1].end > excluded[0].end {
			excluded[0].end = excluded[1].end
		}
		ex_count = 1
	}

	cursor := u64(0)
	for i in 0 ..< ex_count {
		ex := excluded[i]
		if ex.start > cursor {
			split.ranges[split.count] = {address = bar.address + cursor, size = ex.start - cursor}
			split.count += 1
		}
		if ex.end > cursor {
			cursor = ex.end
		}
	}
	if cursor < bar_aligned_size {
		split.ranges[split.count] = {address = bar.address + cursor, size = bar_aligned_size - cursor}
		split.count += 1
	}
	return split, .None
}

// pcie_flr_capability_offset finds the PCI Express capability (0x10) in a
// 256-byte configuration copy and reports whether Device Capabilities bit 28
// (Function-Level Reset) is set.
pcie_flr_capability_offset :: proc "contextless" (configuration: []u8) -> (pcie_cap_offset: u32, flr_capable: bool) {
	cap := capability(configuration, .Pci_Express)
	if cap == 0 || int(cap + PCIE_OFFSET_DEVICE_STATUS + 2) > len(configuration) {
		return 0, false
	}
	dev_cap := intrinsics.unaligned_load((^u32)(&configuration[cap + PCIE_OFFSET_DEVICE_CAPABILITIES]))
	if driver_harness.is_surprise_unplug_32(dev_cap) {
		return cap, false
	}
	return cap, (dev_cap & PCIE_DEV_CAP_FLR) != 0
}

// pcie_flr_control_word sets bit 15 (Initiate FLR) on a Device Control word.
pcie_flr_control_word :: proc "contextless" (device_control: u16) -> u16 {
	return device_control | PCIE_DEV_CTL_INITIATE_FLR
}

// pcie_flr_transactions_pending reports whether Device Status bit 5
// (Transactions Pending) is set.
pcie_flr_transactions_pending :: proc "contextless" (device_status: u16) -> bool {
	return (device_status & PCIE_DEV_STS_TRANSACTIONS_PENDING) != 0
}

// Closed state of one PCIe Function-Level Reset sequence.
Flr_State :: enum u8 {
	Not_Supported = 0,
	Idle          = 1,
	Draining      = 2,
	Resetting     = 3,
	Completed     = 4,
	Timed_Out     = 5,
}

// Next hardware step emitted by flr_step.
Flr_Step_Action :: enum u8 {
	None                = 0,
	Poll_Pending        = 1,
	Write_Initiate_Flr  = 2,
	Wait_Reset_Duration = 3,
	Done                = 4,
	Failed_Timeout      = 5,
}

// Pure PCIe Function-Level Reset state machine (drain Transactions Pending ->
// write Initiate FLR -> wait at least 100 ms until reset completes).
Flr_Machine :: struct {
	state:           Flr_State,
	pcie_cap_offset: u32,
	pending_polls:   u32,
	poll_limit:      u32,
	reset_start_ms:  u64,
}

// flr_begin initializes an FLR state machine from a 256-byte configuration copy.
flr_begin :: proc "contextless" (machine: ^Flr_Machine, configuration: []u8, poll_limit: u32 = PCIE_FLR_PENDING_POLL_LIMIT) -> Flr_State {
	if machine == nil {
		return .Not_Supported
	}
	cap, capable := pcie_flr_capability_offset(configuration)
	if !capable {
		machine^ = {state = .Not_Supported, pcie_cap_offset = cap}
		return .Not_Supported
	}
	machine^ = {
		state           = .Draining,
		pcie_cap_offset = cap,
		poll_limit      = poll_limit > 0 ? poll_limit : PCIE_FLR_PENDING_POLL_LIMIT,
	}
	return .Draining
}

// flr_step advances machine by one Device Status sample at time now_ms.
// Detects surprise unplug (0xFFFF) and bounded pending-transaction timeouts.
flr_step :: proc "contextless" (machine: ^Flr_Machine, device_status: u16, now_ms: u64) -> Flr_Step_Action {
	if machine == nil {
		return .None
	}
	switch machine.state {
	case .Not_Supported, .Idle:
		return .None
	case .Completed:
		return .Done
	case .Timed_Out:
		return .Failed_Timeout
	case .Draining:
		if driver_harness.is_surprise_unplug_16(device_status) {
			machine.state = .Timed_Out
			return .Failed_Timeout
		}
		if pcie_flr_transactions_pending(device_status) {
			machine.pending_polls += 1
			if machine.pending_polls >= machine.poll_limit {
				machine.state = .Timed_Out
				return .Failed_Timeout
			}
			return .Poll_Pending
		}
		machine.state = .Resetting
		machine.reset_start_ms = now_ms
		return .Write_Initiate_Flr
	case .Resetting:
		deadline := PCIE_FLR_WAIT_MILLISECONDS > max(u64) - machine.reset_start_ms ? max(u64) : machine.reset_start_ms + PCIE_FLR_WAIT_MILLISECONDS
		if now_ms < deadline {
			return .Wait_Reset_Duration
		}
		if driver_harness.is_surprise_unplug_16(device_status) || pcie_flr_transactions_pending(device_status) {
			machine.state = .Timed_Out
			return .Failed_Timeout
		}
		machine.state = .Completed
		return .Done
	}
	return .None
}

// flr_execute performs PCIe Function-Level Reset on place over PCI config
// ports when the device advertises FLR capability. Only the holder of the
// configuration ports (the root service) calls it.
flr_execute :: proc "contextless" (place: Place) -> Flr_State {
	configuration: [CONFIGURATION_SIZE / 4]u32
	for &word, index in configuration {
		word = read_32(place, u32(index * 4))
	}
	bytes := transmute([CONFIGURATION_SIZE]u8)configuration
	machine: Flr_Machine
	if flr_begin(&machine, bytes[:]) != .Draining {
		return machine.state
	}
	ctl_off := machine.pcie_cap_offset + PCIE_OFFSET_DEVICE_CONTROL
	sts_off := machine.pcie_cap_offset + PCIE_OFFSET_DEVICE_STATUS
	for {
		status := read_16(place, sts_off)
		action := flr_step(&machine, status, system.time())
		switch action {
		case .None, .Done, .Failed_Timeout:
			return machine.state
		case .Poll_Pending:
			intrinsics.cpu_relax()
		case .Write_Initiate_Flr:
			ctl := read_16(place, ctl_off)
			write_16(place, ctl_off, pcie_flr_control_word(ctl))
		case .Wait_Reset_Duration:
			wait := system.wait_begin()
			_ = system.wait_end(&wait, machine.reset_start_ms + PCIE_FLR_WAIT_MILLISECONDS)
		}
	}
}

// The fixed machine: the system targets one fixed machine at a time, so the
// places of its devices are constants. The tool puts each disk at a place on bus
// 0. The boot volume is at another place: no service receives it. The
// machines with the IOMMU put the disk of the measures behind a bridge at
// SCRATCH_BRIDGE_DEVICE, at the place 0 of its secondary bus, so that a
// device behind a bridge is tested: a root port of PCI Express with the
// IOMMU of Intel, a conventional bridge with the IOMMU of AMD.
DATA_DISK_DEVICE :: 0x10 // The disk of the storage service.
SCRATCH_DISK_DEVICE :: 0x11 // A disk for the measures of the block service.
SCRATCH_BRIDGE_DEVICE :: 0x1C // The bridge in front of the disk of the measures, on the machines with the IOMMU.
NETWORK_DEVICE :: 0x12 // The network device of the frame service.
// The entropy device of the entropy service, when the machine has one: a
// machine with no such device still starts (src/md/features/entropy_device.md).
ENTROPY_DEVICE :: 0x13
// The sound device of the sound service, when the machine has one: its
// service starts for the process with the grant Sound_Device
// (src/md/features/timed_stream.md).
SOUND_DEVICE :: 0x14
// The virtio tablet device, when the machine has one: the input service
// drives it alongside the PS/2 fallback.
TABLET_DEVICE :: 0x15
// The virtio GPU device, when the machine has one.
GPU_DEVICE :: 0x16
// The USB 3.0 xHCI host controller device on bus 0, when the machine has one.
USB_XHCI_DEVICE :: 0x18
VENDOR_VIRTIO :: 0x1AF4 // The vendor identifier of the virtio devices.
VENDOR_AMD :: 0x1022 // AMD PCI vendor identifier.
DEVICE_AMD_MATISSE_XHCI :: 0x149C // AMD Starship/Matisse USB 3.0 xHCI Host Controller.
VENDOR_QEMU :: 0x1B36 // QEMU PCI vendor identifier.
DEVICE_QEMU_XHCI :: 0x000D // QEMU qemu-xhci USB 3.0 Host Controller.
VENDOR_MAXIO :: 0x1E4B // MAXIO Technology PCI vendor identifier.
DEVICE_MAXIO_NVME_MAP1202 :: 0x1202 // MAXIO MAP1202 NVMe SSD Controller.
VENDOR_INTEL :: 0x8086 // Intel Corporation PCI vendor identifier.
DEVICE_INTEL_I225_V :: 0x15F3 // Intel Ethernet Controller I225-V 2.5GbE.
DEVICE_INTEL_82576_IGB :: 0x10C9 // Intel 82576 Gigabit Ethernet Controller (QEMU igb).
DEVICE_INTEL_82574L_E1000E :: 0x10D3 // Intel 82574L Gigabit Ethernet Controller (QEMU e1000e).
DEVICE_VIRTIO_BLOCK :: 0x1042 // A virtio 1 block device with no older interface.
DEVICE_VIRTIO_NETWORK :: 0x1041 // A virtio 1 network device with no older interface.
DEVICE_VIRTIO_ENTROPY :: 0x1044 // A virtio 1 entropy device with no older interface.
DEVICE_VIRTIO_GPU :: 0x1050 // A virtio 1 GPU device (0x1040 + 16) with no older interface.
DEVICE_VIRTIO_INPUT :: 0x1052 // A virtio 1 input device (0x1040 + 18): tablet, keyboard, or mouse.
DEVICE_VIRTIO_SOUND :: 0x1059 // A virtio 1 sound device: 0x1040 and the device number 25; it has no older interface.
