#+build !freestanding
package pci

import "base:intrinsics"
import "core:testing"
import "driver:driver_harness"

@(private = "file")
write_cfg_u16 :: proc(cfg: []u8, offset: u32, value: u16) {
	intrinsics.unaligned_store((^u16)(&cfg[offset]), value)
}

@(private = "file")
write_cfg_u32 :: proc(cfg: []u8, offset: u32, value: u32) {
	intrinsics.unaligned_store((^u32)(&cfg[offset]), value)
}

@(test)
msix_layout_parse_and_bar_splitter_edges :: proc(t: ^testing.T) {
	// Short or empty config gives not found.
	short: [CONFIGURATION_SIZE - 1]u8
	_, found := msix_layout_parse(short[:])
	testing.expect(t, !found)

	cfg: [CONFIGURATION_SIZE]u8
	_, found = msix_layout_parse(cfg[:])
	testing.expect(t, !found)

	// Install MSI-X capability at 0x80: 32 vectors (N-1 = 31), table in BAR0 @ 0x2000, PBA in BAR0 @ 0x3000.
	cfg[OFFSET_CAPABILITIES] = 0x80
	cfg[0x80] = u8(Capability_Id.Msi_X)
	cfg[0x81] = 0
	write_cfg_u16(cfg[:], 0x82, 31) // 32 entries -> 512B table, 8B PBA.
	write_cfg_u32(cfg[:], 0x84, 0x2000 | 0) // BAR0 @ 0x2000.
	write_cfg_u32(cfg[:], 0x88, 0x3000 | 0) // BAR0 @ 0x3000.

	layout, ok := msix_layout_parse(cfg[:])
	testing.expect(t, ok)
	testing.expect_value(t, layout.table_size, u16(32))
	testing.expect_value(t, layout.table_bar, u32(0))
	testing.expect_value(t, layout.table_offset, u64(0x2000))
	testing.expect_value(t, layout.table_bytes, u64(512))
	testing.expect_value(t, layout.pba_bar, u32(0))
	testing.expect_value(t, layout.pba_offset, u64(0x3000))
	testing.expect_value(t, layout.pba_bytes, u64(8))

	// Refusal edges: invalid BAR index, zero base/size, misaligned base, overflow, OOB table/PBA.
	_, ref := bar_split_excluding_msix(BAR_COUNT, {0xFE00_0000, 0x4000}, layout)
	testing.expect_value(t, ref, Bar_Subrange_Refusal.Invalid_Bar)
	_, ref = bar_split_excluding_msix(0, {0, 0x4000}, layout)
	testing.expect_value(t, ref, Bar_Subrange_Refusal.Invalid_Bar)
	_, ref = bar_split_excluding_msix(0, {0xFE00_0000, 0}, layout)
	testing.expect_value(t, ref, Bar_Subrange_Refusal.Invalid_Bar)
	_, ref = bar_split_excluding_msix(0, {0xFE00_0001, 0x4000}, layout)
	testing.expect_value(t, ref, Bar_Subrange_Refusal.Invalid_Bar)
	_, ref = bar_split_excluding_msix(0, {max(u64) - 0xFFF, 0x4000}, layout)
	testing.expect_value(t, ref, Bar_Subrange_Refusal.Address_Overflow)
	_, ref = bar_split_excluding_msix(0, {0xFE00_0000, max(u64) - 0x100}, layout)
	testing.expect_value(t, ref, Bar_Subrange_Refusal.Address_Overflow)

	// Table out of BAR (BAR is only 0x2000 bytes, table starts at 0x2000).
	_, ref = bar_split_excluding_msix(0, {0xFE00_0000, 0x2000}, layout)
	testing.expect_value(t, ref, Bar_Subrange_Refusal.Msix_Table_Out_Of_Bar)

	// PBA out of BAR (BAR is 0x3000 bytes, PBA starts at 0x3000).
	_, ref = bar_split_excluding_msix(0, {0xFE00_0000, 0x3000}, layout)
	testing.expect_value(t, ref, Bar_Subrange_Refusal.Msix_Pba_Out_Of_Bar)

	// Samsung NVMe 144d:a808 shape: BAR0 16 KiB, MSI-X at 0x2000, PBA at 0x3000 -> 1 sub-range [0x0000..0x2000).
	split, split_ref := bar_split_excluding_msix(0, {0xFE00_0000, 0x4000}, layout)
	testing.expect_value(t, split_ref, Bar_Subrange_Refusal.None)
	testing.expect_value(t, split.count, 1)
	testing.expect_value(t, split.ranges[0], Bar{address = 0xFE00_0000, size = 0x2000})

	// Unrelated BAR2 is returned whole.
	split, split_ref = bar_split_excluding_msix(2, {0xFE10_0000, 0x8000}, layout)
	testing.expect_value(t, split_ref, Bar_Subrange_Refusal.None)
	testing.expect_value(t, split.count, 1)
	testing.expect_value(t, split.ranges[0], Bar{address = 0xFE10_0000, size = 0x8000})

	// Dedicated 4 KiB MSI-X BAR -> 0 sub-ranges (whole BAR excluded).
	ded := Msix_Layout{table_bar = 1, table_offset = 0, table_bytes = 64, pba_bar = 1, pba_offset = 0x800, pba_bytes = 8, table_size = 4}
	split, split_ref = bar_split_excluding_msix(1, {0xFE20_0000, 0x1000}, ded)
	testing.expect_value(t, split_ref, Bar_Subrange_Refusal.None)
	testing.expect_value(t, split.count, 0)

	// MSI-X at page 0 -> 1 sub-range starting at page 1 (after excluded MSI-X page).
	split, split_ref = bar_split_excluding_msix(1, {0xFE20_0000, 0x4000}, ded)
	testing.expect_value(t, split_ref, Bar_Subrange_Refusal.None)
	testing.expect_value(t, split.count, 1)
	testing.expect_value(t, split.ranges[0], Bar{address = 0xFE20_1000, size = 0x3000})

	// Separated MSI-X table (page 2) and PBA (page 5) inside 32 KiB BAR -> 3 disjoint sub-ranges.
	three := Msix_Layout{table_bar = 0, table_offset = 0x5000, table_bytes = 64, pba_bar = 0, pba_offset = 0x2000, pba_bytes = 8, table_size = 4}
	split, split_ref = bar_split_excluding_msix(0, {0xFE30_0000, 0x8000}, three)
	testing.expect_value(t, split_ref, Bar_Subrange_Refusal.None)
	testing.expect_value(t, split.count, 3)
	testing.expect_value(t, split.ranges[0], Bar{address = 0xFE30_0000, size = 0x2000})
	testing.expect_value(t, split.ranges[1], Bar{address = 0xFE30_3000, size = 0x2000})
	testing.expect_value(t, split.ranges[2], Bar{address = 0xFE30_6000, size = 0x2000})
}

@(test)
pcie_flr_state_machine_and_fault_edges :: proc(t: ^testing.T) {
	cfg: [CONFIGURATION_SIZE]u8
	machine: Flr_Machine

	// No PCIe capability -> Not_Supported.
	testing.expect_value(t, flr_begin(&machine, cfg[:]), Flr_State.Not_Supported)
	testing.expect_value(t, flr_step(&machine, 0, 100), Flr_Step_Action.None)

	// PCIe capability present at 0x70 without FLR bit 28 -> Not_Supported.
	cfg[OFFSET_CAPABILITIES] = 0x70
	cfg[0x70] = u8(Capability_Id.Pci_Express)
	write_cfg_u32(cfg[:], 0x70 + PCIE_OFFSET_DEVICE_CAPABILITIES, 0)
	off, capable := pcie_flr_capability_offset(cfg[:])
	testing.expect_value(t, off, u32(0x70))
	testing.expect(t, !capable)
	testing.expect_value(t, flr_begin(&machine, cfg[:]), Flr_State.Not_Supported)

	// Surprise unplug (0xFFFF_FFFF) in Device Capabilities -> refused as not capable.
	write_cfg_u32(cfg[:], 0x70 + PCIE_OFFSET_DEVICE_CAPABILITIES, driver_harness.SURPRISE_UNPLUG_32)
	_, capable = pcie_flr_capability_offset(cfg[:])
	testing.expect(t, !capable)

	// FLR capable: drain pending transactions, write Initiate FLR, wait 100 ms, complete.
	write_cfg_u32(cfg[:], 0x70 + PCIE_OFFSET_DEVICE_CAPABILITIES, PCIE_DEV_CAP_FLR)
	testing.expect_value(t, flr_begin(&machine, cfg[:], poll_limit = 3), Flr_State.Draining)
	testing.expect_value(t, pcie_flr_control_word(0x0010), u16(0x0010 | PCIE_DEV_CTL_INITIATE_FLR))

	testing.expect_value(t, flr_step(&machine, PCIE_DEV_STS_TRANSACTIONS_PENDING, 1000), Flr_Step_Action.Poll_Pending)
	testing.expect_value(t, flr_step(&machine, 0, 1005), Flr_Step_Action.Write_Initiate_Flr)
	testing.expect_value(t, flr_step(&machine, 0, 1050), Flr_Step_Action.Wait_Reset_Duration)
	testing.expect_value(t, flr_step(&machine, 0, 1104), Flr_Step_Action.Wait_Reset_Duration)
	testing.expect_value(t, flr_step(&machine, 0, 1105), Flr_Step_Action.Done)
	testing.expect_value(t, machine.state, Flr_State.Completed)

	// Bounded poll timeout when Transactions Pending never clears.
	testing.expect_value(t, flr_begin(&machine, cfg[:], poll_limit = 2), Flr_State.Draining)
	testing.expect_value(t, flr_step(&machine, PCIE_DEV_STS_TRANSACTIONS_PENDING, 2000), Flr_Step_Action.Poll_Pending)
	testing.expect_value(t, flr_step(&machine, PCIE_DEV_STS_TRANSACTIONS_PENDING, 2001), Flr_Step_Action.Failed_Timeout)
	testing.expect_value(t, machine.state, Flr_State.Timed_Out)

	// Surprise unplug (0xFFFF) during drain or after reset wait fails closed.
	testing.expect_value(t, flr_begin(&machine, cfg[:], poll_limit = 4), Flr_State.Draining)
	testing.expect_value(t, flr_step(&machine, driver_harness.SURPRISE_UNPLUG_16, 3000), Flr_Step_Action.Failed_Timeout)
	testing.expect_value(t, machine.state, Flr_State.Timed_Out)

	testing.expect_value(t, flr_begin(&machine, cfg[:], poll_limit = 4), Flr_State.Draining)
	testing.expect_value(t, flr_step(&machine, 0, 4000), Flr_Step_Action.Write_Initiate_Flr)
	testing.expect_value(t, flr_step(&machine, driver_harness.SURPRISE_UNPLUG_16, 4200), Flr_Step_Action.Failed_Timeout)
	testing.expect_value(t, machine.state, Flr_State.Timed_Out)
}
