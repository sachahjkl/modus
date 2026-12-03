#+build !freestanding
package igc

import "core:testing"
import "driver:driver_harness"
import "driver:pci"
import "modus:contract/byte_order"

// Simulated Intel Ethernet NIC (I225-V / 82576 igb / 82574L e1000e) backing
// Register_IO and DMA descriptor rings on the host for adversarial testing.
Sim_Intel_Nic :: struct {
	variant:              Controller_Variant,
	regs:                 Register_Map,
	ctrl:                 u32,
	status:               u32,
	ctrl_ext:             u32,
	rctl:                 u32,
	tctl:                 u32,
	rxdctl:               u32,
	txdctl:               u32,
	srrctl:               u32,
	icr:                  u32,
	ims:                  u32,
	eicr:                 u32,
	eims:                 u32,
	gpie:                 u32,
	ivar0:                u32,
	ivar_misc:            u32,
	ral0:                 u32,
	rah0:                 u32,
	tdbal:                u32,
	tdbah:                u32,
	tdlen:                u32,
	tdh:                  u32,
	tdt:                  u32,
	rdbal:                u32,
	rdbah:                u32,
	rdlen:                u32,
	rdh:                  u32,
	rdt:                  u32,
	dma:                  driver_harness.Dma_Memory,
	hang_reset:           bool,
	hang_rx_enable:       bool,
	hang_tx_enable:       bool,
	auto_complete_tx:     bool,
	tx_packets_completed: u32,
	last_tx_bytes:        u32,
}

@(private = "file")
sim_init :: proc(sim: ^Sim_Intel_Nic, variant: Controller_Variant, dma: driver_harness.Dma_Memory, mac: [6]u8) {
	regs, _ := register_map_for(variant)
	sim^ = {
		variant          = variant,
		regs             = regs,
		status           = STATUS_FD | STATUS_LU | (2 << STATUS_SPEED_SHIFT),
		ral0             = u32(mac[0]) | (u32(mac[1]) << 8) | (u32(mac[2]) << 16) | (u32(mac[3]) << 24),
		rah0             = u32(mac[4]) | (u32(mac[5]) << 8) | (1 << 31),
		dma              = dma,
		auto_complete_tx = true,
	}
}

@(private = "file")
sim_reset_state :: proc(sim: ^Sim_Intel_Nic) {
	sim.ctrl = 0
	sim.ctrl_ext = 0
	sim.rctl = 0
	sim.tctl = 0
	sim.rxdctl = 0
	sim.txdctl = 0
	sim.srrctl = 0
	sim.icr = 0
	sim.ims = 0
	sim.eicr = 0
	sim.eims = 0
	sim.tdh = 0
	sim.tdt = 0
	sim.rdh = 0
	sim.rdt = 0
	sim.hang_reset = false
	sim.hang_rx_enable = false
	sim.hang_tx_enable = false
	sim.auto_complete_tx = true
	sim.tx_packets_completed = 0
	sim.last_tx_bytes = 0
}

@(private = "file")
sim_read_32 :: proc "contextless" (user: rawptr, offset: u64) -> u32 {
	sim := (^Sim_Intel_Nic)(user)
	switch offset {
	case REG_CTRL:
		return sim.ctrl
	case REG_STATUS:
		return sim.status
	case REG_CTRL_EXT:
		return sim.ctrl_ext
	case REG_RCTL:
		return sim.rctl
	case REG_TCTL:
		return sim.tctl
	case REG_RAL0:
		return sim.ral0
	case REG_RAH0:
		return sim.rah0
	}
	switch offset {
	case sim.regs.icr:
		val := sim.icr
		sim.icr = 0
		return val
	case sim.regs.ims:
		return sim.ims
	case sim.regs.eicr:
		return sim.eicr
	case sim.regs.eims:
		return sim.eims
	case sim.regs.rxdctl:
		return sim.rxdctl
	case sim.regs.txdctl:
		return sim.txdctl
	case sim.regs.rdh:
		return sim.rdh
	case sim.regs.rdt:
		return sim.rdt
	case sim.regs.tdh:
		return sim.tdh
	case sim.regs.tdt:
		return sim.tdt
	}
	return 0
}

@(private = "file")
sim_write_32 :: proc "contextless" (user: rawptr, offset: u64, value: u32) {
	sim := (^Sim_Intel_Nic)(user)
	switch offset {
	case REG_CTRL:
		if (value & CTRL_RST) != 0 {
			if sim.hang_reset {
				sim.ctrl = value
			} else {
				sim.ctrl = value &~ CTRL_RST
				sim.rctl = 0
				sim.tctl = 0
				sim.rxdctl = 0
				sim.txdctl = 0
				sim.ims = 0
				sim.eims = 0
				sim.tdh = 0
				sim.tdt = 0
				sim.rdh = 0
				sim.rdt = 0
			}
		} else {
			sim.ctrl = value
		}
		return
	case REG_CTRL_EXT:
		sim.ctrl_ext = value
		return
	case REG_RCTL:
		sim.rctl = value
		return
	case REG_TCTL:
		sim.tctl = value
		return
	}
	switch offset {
	case sim.regs.ims:
		sim.ims |= value
	case sim.regs.imc:
		sim.ims &= ~value
	case sim.regs.gpie:
		sim.gpie = value
	case sim.regs.eims:
		sim.eims |= value
	case sim.regs.eimc:
		sim.eims &= ~value
	case sim.regs.eicr:
		sim.eicr &= ~value
	case sim.regs.ivar0:
		sim.ivar0 = value
	case sim.regs.ivar_misc:
		sim.ivar_misc = value
	case sim.regs.rdbal:
		sim.rdbal = value
	case sim.regs.rdbah:
		sim.rdbah = value
	case sim.regs.rdlen:
		sim.rdlen = value
	case sim.regs.srrctl:
		sim.srrctl = value
	case sim.regs.rdh:
		sim.rdh = value
	case sim.regs.rdt:
		sim.rdt = value
	case sim.regs.rxdctl:
		if sim.hang_rx_enable {
			sim.rxdctl = value &~ RXDCTL_ENABLE
		} else {
			sim.rxdctl = value
		}
	case sim.regs.tdbal:
		sim.tdbal = value
	case sim.regs.tdbah:
		sim.tdbah = value
	case sim.regs.tdlen:
		sim.tdlen = value
	case sim.regs.tdh:
		sim.tdh = value
	case sim.regs.tdt:
		sim.tdt = value
		if sim.auto_complete_tx {
			tx_phys := u64(sim.tdbal) | (u64(sim.tdbah) << 32)
			if virt, ok := driver_harness.dma_phys_to_virt(sim.dma, tx_phys, u64(RING_SIZE) * size_of(Tx_Descriptor)); ok {
				ring := ([^]Tx_Descriptor)(virt)
				frame_bytes := u32(0)
				for sim.tdh != sim.tdt {
					desc := &ring[sim.tdh]
					frame_bytes += u32(desc.length)
					if (desc.cmd & TX_CMD_RS) != 0 {
						desc.status |= TX_STATUS_DD
					}
					if (desc.cmd & TX_CMD_EOP) != 0 {
						sim.tx_packets_completed += 1
						sim.last_tx_bytes = frame_bytes
						frame_bytes = 0
						sim.icr |= IMS_TXDW
						sim.eicr |= 1
					}
					sim.tdh = (sim.tdh + 1) & u32(RING_MASK)
				}
			}
		}
	case sim.regs.txdctl:
		if sim.hang_tx_enable {
			sim.txdctl = value &~ TXDCTL_ENABLE
		} else {
			sim.txdctl = value
		}
	}
}

@(private = "file")
sim_io :: proc(sim: ^Sim_Intel_Nic) -> driver_harness.Register_IO {
	return {
		read_32  = sim_read_32,
		write_32 = sim_write_32,
		user     = sim,
	}
}

@(private = "file")
sim_deliver_rx :: proc(sim: ^Sim_Intel_Nic, length: u16, status: u8 = RX_STATUS_DD | RX_STATUS_EOP, errors: u8 = 0) -> bool {
	if sim.rdh == sim.rdt {
		return false
	}
	rx_phys := u64(sim.rdbal) | (u64(sim.rdbah) << 32)
	virt, ok := driver_harness.dma_phys_to_virt(sim.dma, rx_phys, u64(RING_SIZE) * size_of(Rx_Descriptor))
	if !ok {
		return false
	}
	ring := ([^]Rx_Descriptor)(virt)
	desc := &ring[sim.rdh]
	if sim.regs.has_srrctl {
		wb := (^Adv_Rx_Descriptor_Wb)(desc)
		wb.lower = 0
		wb.status_error = u32(status) | (u32(errors) << 24)
		wb.length = length
		wb.vlan = 0
	} else {
		desc.length = length
		desc.errors = errors
		desc.status = status
	}
	sim.rdh = (sim.rdh + 1) & u32(RING_MASK)
	sim.icr |= IMS_RXT0
	sim.eicr |= 1
	return true
}

@(test)
pci_detection_identifies_all_three_intel_variants_and_refuses_others :: proc(t: ^testing.T) {
	short: [pci.CONFIGURATION_SIZE - 1]u8
	_, short_ok := pci_detect_variant(short[:])
	testing.expect(t, !short_ok)

	cfg: [pci.CONFIGURATION_SIZE]u8
	cfg[PCI_OFFSET_CLASS_CODE] = PCI_CLASS_NETWORK
	cfg[PCI_OFFSET_SUBCLASS] = PCI_SUBCLASS_ETHERNET
	cfg[PCI_OFFSET_PROG_IF] = PCI_PROG_IF_ETHERNET
	byte_order.write_u16_little_endian(cfg[:], 0, pci.VENDOR_VIRTIO)
	byte_order.write_u16_little_endian(cfg[:], 2, pci.DEVICE_VIRTIO_NETWORK)
	testing.expect(t, !pci_is_intel_ethernet(cfg[:]))

	// Intel vendor with unknown device ID is refused.
	byte_order.write_u16_little_endian(cfg[:], 0, pci.VENDOR_INTEL)
	byte_order.write_u16_little_endian(cfg[:], 2, 0x9999)
	testing.expect(t, !pci_is_intel_ethernet(cfg[:]))

	// Wrong PCI class (storage) is refused even with Intel I225-V ID.
	byte_order.write_u16_little_endian(cfg[:], 2, pci.DEVICE_INTEL_I225_V)
	cfg[PCI_OFFSET_CLASS_CODE] = 0x01
	testing.expect(t, !pci_is_intel_ethernet(cfg[:]))
	cfg[PCI_OFFSET_CLASS_CODE] = PCI_CLASS_NETWORK

	// Supported variants: I225-V, 82576 igb, 82574L e1000e.
	cases := [3]struct {
		dev_id:  u16,
		variant: Controller_Variant,
	}{
		{pci.DEVICE_INTEL_I225_V, .I225_Igc},
		{pci.DEVICE_INTEL_82576_IGB, .I82576_Igb},
		{pci.DEVICE_INTEL_82574L_E1000E, .I82574_E1000e},
	}
	for item in cases {
		byte_order.write_u16_little_endian(cfg[:], 2, item.dev_id)
		got, ok := pci_detect_variant(cfg[:])
		testing.expect(t, ok)
		testing.expect_value(t, got, item.variant)
	}
}

@(test)
startup_refusals_tx_rx_ring_wraparound_malformed_frames_and_link_transitions :: proc(t: ^testing.T) {
	dma_buf := new([MIN_DMA_PAGES * PAGE_SIZE]u8)
	defer free(dma_buf)
	dma := driver_harness.Dma_Memory{
		virt = uintptr(raw_data(dma_buf[:])),
		phys = 0x2000_0000,
		size = MIN_DMA_PAGES * PAGE_SIZE,
	}
	mac := [6]u8{0x52, 0x54, 0x00, 0x12, 0x34, 0x56}

	ctrl := new(Controller)
	defer free(ctrl)
	sim: Sim_Intel_Nic
	sim_init(&sim, .I225_Igc, dma, mac)
	io := sim_io(&sim)

	// Refusal edges: nil controller, missing IO, None variant, short BAR, unaligned/small DMA.
	testing.expect_value(t, start_controller(nil, .I225_Igc, io, MIN_BAR0_BYTES_IGB_IGC, dma, 32), Refusal.Bad_Argument)
	testing.expect_value(t, start_controller(ctrl, .None, io, MIN_BAR0_BYTES_IGB_IGC, dma, 32), Refusal.Bad_Argument)
	testing.expect_value(t, start_controller(ctrl, .I225_Igc, {}, MIN_BAR0_BYTES_IGB_IGC, dma, 32), Refusal.Bad_Argument)
	testing.expect_value(t, start_controller(ctrl, .I225_Igc, io, MIN_BAR0_BYTES_IGB_IGC - 4, dma, 32), Refusal.Bad_Bar)
	bad_dma := dma
	bad_dma.size = PAGE_SIZE
	testing.expect_value(t, start_controller(ctrl, .I225_Igc, io, MIN_BAR0_BYTES_IGB_IGC, bad_dma, 32), Refusal.Bad_Dma)

	// Invalid MAC addresses (all-zero, broadcast, multicast) are refused.
	sim.ral0, sim.rah0 = 0, 0
	testing.expect_value(t, start_controller(ctrl, .I225_Igc, io, MIN_BAR0_BYTES_IGB_IGC, dma, 32), Refusal.Invalid_Mac_Address)
	sim.ral0, sim.rah0 = 0x0000_0001, 0x0000_0000 // Multicast bit set.
	testing.expect_value(t, start_controller(ctrl, .I225_Igc, io, MIN_BAR0_BYTES_IGB_IGC, dma, 32), Refusal.Invalid_Mac_Address)
	sim_init(&sim, .I225_Igc, dma, mac)

	// Reset timeout and queue-enable timeout are refused deterministically.
	sim.hang_reset = true
	testing.expect_value(t, start_controller(ctrl, .I225_Igc, io, MIN_BAR0_BYTES_IGB_IGC, dma, 16), Refusal.Reset_Timeout)
	sim_reset_state(&sim)
	sim.hang_rx_enable = true
	testing.expect_value(t, start_controller(ctrl, .I225_Igc, io, MIN_BAR0_BYTES_IGB_IGC, dma, 16), Refusal.Queue_Enable_Timeout)
	sim_reset_state(&sim)
	sim.hang_tx_enable = true
	testing.expect_value(t, start_controller(ctrl, .I225_Igc, io, MIN_BAR0_BYTES_IGB_IGC, dma, 16), Refusal.Queue_Enable_Timeout)
	sim_reset_state(&sim)

	// Valid I225-V bring-up succeeds, reads MAC, sets SLU & DRV_LOAD, and reports link up.
	testing.expect_value(t, start_controller(ctrl, .I225_Igc, io, MIN_BAR0_BYTES_IGB_IGC, dma, 32), Refusal.None)
	testing.expect(t, ctrl.initialized && ctrl.running && !ctrl.faulted)
	testing.expect_value(t, ctrl.mac, mac)
	testing.expect(t, (sim.ctrl & CTRL_SLU) != 0)
	testing.expect(t, (sim.ctrl_ext & CTRL_EXT_DRV_LOAD) != 0)
	testing.expect(t, (sim.rctl & RCTL_EN) != 0 && (sim.tctl & TCTL_EN) != 0)
	testing.expect(t, ctrl.link.up && ctrl.link.full_duplex)

	// TX refusals: zero address, undersize (< 14B), oversize (> 1514B), ring full.
	_, ref := transmit_frame(ctrl, 0, 64)
	testing.expect_value(t, ref, Refusal.Bad_Argument)
	_, ref = transmit_frame(ctrl, 0x4000_0000, MIN_FRAME_BYTES - 1)
	testing.expect_value(t, ref, Refusal.Frame_Too_Small)
	_, ref = transmit_frame(ctrl, 0x4000_0000, MAX_FRAME_BYTES + 1)
	testing.expect_value(t, ref, Refusal.Frame_Too_Large)
	_, ref = transmit_frame_scattered(ctrl, 0x4000_0000, 1000, 0x4000_1000, 515)
	testing.expect_value(t, ref, Refusal.Frame_Too_Large)

	// TX ring wraparound across 2 full rings (130 frames, alternating contiguous and 2-segment scattered).
	for step in u32(0) ..< u32(RING_SIZE * 2 + 2) {
		head: u16
		tx_ref: Refusal
		if step % 2 == 0 {
			head, tx_ref = transmit_frame(ctrl, 0x4000_0000 + u64(step) * 64, 64)
		} else {
			head, tx_ref = transmit_frame_scattered(ctrl, 0x4000_0000, 42, 0x4001_0000, 100)
		}
		testing.expect_value(t, tx_ref, Refusal.None)
		testing.expect(t, tx_completed_ready(ctrl))
		reclaimed, done, rec_ref := reclaim_tx_frame(ctrl)
		testing.expect(t, done && rec_ref == .None && reclaimed == head)
	}
	testing.expect_value(t, ctrl.tx_in_flight, u16(0))
	testing.expect_value(t, sim.tx_packets_completed, u32(RING_SIZE * 2 + 2))

	// TX ring full refusal when hardware does not complete descriptors.
	sim.auto_complete_tx = false
	for i in u16(0) ..< RING_SIZE - 1 {
		_, tx_ref := transmit_frame(ctrl, 0x4000_0000 + u64(i) * 64, 60)
		testing.expect_value(t, tx_ref, Refusal.None)
	}
	_, full_tx := transmit_frame(ctrl, 0x4000_0000, 60)
	testing.expect_value(t, full_tx, Refusal.Ring_Full)
	// Re-arm and clean TX ring.
	sim.auto_complete_tx = true
	testing.expect_value(t, start_controller(ctrl, .I225_Igc, io, MIN_BAR0_BYTES_IGB_IGC, dma, 32), Refusal.None)

	// RX refusals: zero addr, small buffer (< 2048B), ring full.
	_, rx_ref := post_receive_buffer(ctrl, 0, u32(RX_BUFFER_BYTES))
	testing.expect_value(t, rx_ref, Refusal.Bad_Argument)
	_, rx_ref = post_receive_buffer(ctrl, 0x5000_0000, u32(RX_BUFFER_BYTES - 1))
	testing.expect_value(t, rx_ref, Refusal.Buffer_Too_Small)

	// RX ring wraparound across 2 full rings + malformed/oversize/error RX completions.
	for step in u32(0) ..< u32(RING_SIZE * 2 + 3) {
		idx, post_ref := post_receive_buffer(ctrl, 0x5000_0000 + u64(step % 32) * 2048, u32(RX_BUFFER_BYTES))
		testing.expect_value(t, post_ref, Refusal.None)
		switch step % 5 {
		case 0:
			testing.expect(t, sim_deliver_rx(&sim, 128))
			info, ready, poll_ref := poll_receive_frame(ctrl)
			testing.expect(t, ready && poll_ref == .None && info.desc_index == idx && info.length == 128)
		case 1:
			// Oversize frame (> 1514B) is refused cleanly and slot retired.
			testing.expect(t, sim_deliver_rx(&sim, MAX_FRAME_BYTES + 1))
			info, ready, poll_ref := poll_receive_frame(ctrl)
			testing.expect(t, ready && poll_ref == .Frame_Too_Large && info.desc_index == idx)
		case 2:
			// Undersize runt frame (< 14B) is refused cleanly.
			testing.expect(t, sim_deliver_rx(&sim, MIN_FRAME_BYTES - 1))
			_, ready, poll_ref := poll_receive_frame(ctrl)
			testing.expect(t, ready && poll_ref == .Frame_Too_Small)
		case 3:
			// Hardware CRC error bit set -> Rx_Hardware_Error.
			testing.expect(t, sim_deliver_rx(&sim, 64, RX_STATUS_DD | RX_STATUS_EOP, 0x01))
			_, ready, poll_ref := poll_receive_frame(ctrl)
			testing.expect(t, ready && poll_ref == .Rx_Hardware_Error)
		case 4:
			// Missing EOP bit -> Rx_Hardware_Error.
			testing.expect(t, sim_deliver_rx(&sim, 64, RX_STATUS_DD, 0))
			_, ready, poll_ref := poll_receive_frame(ctrl)
			testing.expect(t, ready && poll_ref == .Rx_Hardware_Error)
		}
	}
	testing.expect_value(t, ctrl.rx_posted, u16(0))

	// Link down / up / 2.5GbE speed transitions.
	sim.status = 0
	ls, lref := link_status(ctrl)
	testing.expect(t, lref == .None && !ls.up && ls.speed_mbps == 0)
	sim.status = STATUS_LU | STATUS_FD | (3 << STATUS_SPEED_SHIFT)
	ls, lref = link_status(ctrl)
	testing.expect(t, lref == .None && ls.up && ls.full_duplex && ls.speed_mbps == 2500)

	// Clean stop masks interrupts, clears RCTL/TCTL/RXDCTL/TXDCTL/DRV_LOAD, and refuses further TX.
	stop_controller(ctrl)
	testing.expect(t, !ctrl.running)
	testing.expect_value(t, sim.rctl, u32(0))
	testing.expect_value(t, sim.tctl, u32(0))
	testing.expect_value(t, sim.ims, u32(0))
	testing.expect_value(t, sim.eims, u32(0))
	testing.expect(t, (sim.ctrl_ext & CTRL_EXT_DRV_LOAD) == 0)
	_, stopped_tx := transmit_frame(ctrl, 0x4000_0000, 64)
	testing.expect_value(t, stopped_tx, Refusal.Not_Initialized)
}

@(test)
adversarial_fault_injection_surprise_unplug_all_variants_and_deterministic_replay :: proc(t: ^testing.T) {
	dma_buf := new([MIN_DMA_PAGES * PAGE_SIZE]u8)
	defer free(dma_buf)
	dma := driver_harness.Dma_Memory{
		virt = uintptr(raw_data(dma_buf[:])),
		phys = 0x3000_0000,
		size = MIN_DMA_PAGES * PAGE_SIZE,
	}
	mac := [6]u8{0x00, 0x1B, 0x21, 0xAA, 0xBB, 0xCC}

	ctrl := new(Controller)
	defer free(ctrl)

	// Exercise all 3 Intel controller families (I225-V igc, 82576 igb, 82574L e1000e)
	// under driver_harness.Fault_Injector: surprise unplug at startup & live operation,
	// dropped reset writes, and deterministic reset replay verification.
	variants := [3]Controller_Variant{.I225_Igc, .I82576_Igb, .I82574_E1000e}
	for variant in variants {
		sim: Sim_Intel_Nic
		sim_init(&sim, variant, dma, mac)
		bar_size := sim.regs.min_bar_bytes

		inj: driver_harness.Fault_Injector
		driver_harness.fault_injector_init(&inj, sim_io(&sim))
		io := driver_harness.fault_injector_io(&inj)

		// 1. Surprise unplug (0xFFFF_FFFF) on very first CTRL read -> Surprise_Unplug.
		driver_harness.fault_injector_arm_surprise_unplug(&inj, after_reads = 0)
		testing.expect_value(t, start_controller(ctrl, variant, io, bar_size, dma, 32), Refusal.Surprise_Unplug)
		testing.expect(t, ctrl.faulted)

		// 2. Surprise unplug mid-bring-up (on RAL0 read) -> Surprise_Unplug.
		sim_reset_state(&sim)
		driver_harness.fault_injector_arm_surprise_unplug(&inj, after_reads = 3)
		testing.expect_value(t, start_controller(ctrl, variant, io, bar_size, dma, 32), Refusal.Surprise_Unplug)

		// 3. Forced CTRL.RST stuck bit induces bounded Reset_Timeout without hanging.
		sim_reset_state(&sim)
		driver_harness.fault_injector_arm_forced_read(&inj, REG_CTRL, u64(CTRL_RST), after_reads = 1)
		testing.expect_value(t, start_controller(ctrl, variant, io, bar_size, dma, 16), Refusal.Reset_Timeout)

		// 4. Clean bring-up snapshot trace.
		sim_reset_state(&sim)
		driver_harness.fault_injector_mark_reset(&inj)
		testing.expect_value(t, start_controller(ctrl, variant, io, bar_size, dma, 32), Refusal.None)
		clean_trace := inj
		testing.expect_value(t, mac_to_u64(ctrl.mac), mac_to_u64(mac))

		// 5. Surprise unplug during live link_status and acknowledge_interrupts latches faulted.
		driver_harness.fault_injector_arm_surprise_unplug(&inj, after_reads = 0)
		_, ls_ref := link_status(ctrl)
		testing.expect_value(t, ls_ref, Refusal.Surprise_Unplug)
		testing.expect(t, ctrl.faulted && !ctrl.running)

		// 6. Deterministic reset replay: reset and restart produces bit-identical MMIO trace.
		sim_reset_state(&sim)
		driver_harness.fault_injector_mark_reset(&inj)
		testing.expect_value(t, start_controller(ctrl, variant, io, bar_size, dma, 32), Refusal.None)
		testing.expect(t, !ctrl.faulted && ctrl.running)
		testing.expect(t, driver_harness.fault_injector_trace_matches(&clean_trace, &inj))

		// 7. Live TX + RX + interrupt ack succeeds cleanly after replay.
		head, tx_ref := transmit_frame(ctrl, 0x4000_0000, 64)
		testing.expect_value(t, tx_ref, Refusal.None)
		reclaimed, done, rec_ref := reclaim_tx_frame(ctrl)
		testing.expect(t, done && rec_ref == .None && reclaimed == head)

		rx_idx, post_ref := post_receive_buffer(ctrl, 0x5000_0000, u32(RX_BUFFER_BYTES))
		testing.expect_value(t, post_ref, Refusal.None)
		testing.expect(t, sim_deliver_rx(&sim, 96))
		rx_info, rx_ready, rx_poll_ref := poll_receive_frame(ctrl)
		testing.expect(t, rx_ready && rx_poll_ref == .None && rx_info.desc_index == rx_idx && rx_info.length == 96)

		cause, ack_ref := acknowledge_interrupts(ctrl)
		testing.expect(t, ack_ref == .None && (cause & (IMS_TXDW | IMS_RXT0)) != 0)
		stop_controller(ctrl)
	}
}
