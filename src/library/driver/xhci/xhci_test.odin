#+build !freestanding
#+build !modus
package xhci

import "core:testing"
import "driver:driver_harness"
import "modus:contract/usb"

// Synthetic xHCI 1.2 hardware emulator backing Register_IO + DMA memory for
// deterministic host unit tests and adversarial fault-injection replay.
Fake_Xhci_Device :: struct {
	cap_length:          u8,
	max_slots:           u8,
	max_ports:           u8,
	max_scratchpad_bufs: u16,
	context_size_64:     bool,
	dboff:               u32,
	rtsoff:              u32,

	usbcmd:              u32,
	usbsts:              u32,
	crcr:                u64,
	dcbaap:              u64,
	config:              u32,
	portsc:              [8]u32,
	iman:                u32,
	imod:                u32,
	erstsz:              u32,
	erstba:              u64,
	erdp:                u64,

	dma:                 driver_harness.Dma_Memory,
	cmd_dequeue:         u32,
	cmd_cycle:           bool,
	ev_enqueue:          u32,
	ev_cycle:            bool,
	next_slot_id:        u8,

	// Fault injection flags inside the fake controller for adversarial TRB cases.
	inject_bad_ev_type:  bool,
	inject_bad_slot_id:  u8,
	inject_cmd_fail:     bool,
	inject_hcrst_stuck:  bool,
	device_descriptor:   [usb.DEVICE_DESCRIPTOR_BYTES]u8,
	config_descriptor:   [34]u8,
	intr_report:         [4]u8,
	intr_report_armed:   bool,
}

@(private = "file")
fake_xhci_init :: proc(dev: ^Fake_Xhci_Device, dma: driver_harness.Dma_Memory, connected_port1: bool = true) {
	dev^ = {
		cap_length   = 0x40,
		max_slots    = 8,
		max_ports    = 4,
		dboff        = 0x2000,
		rtsoff       = 0x1000,
		usbsts       = USBSTS_HCH,
		dma          = dma,
		cmd_cycle    = true,
		ev_cycle     = true,
		next_slot_id = 1,
		device_descriptor = {
			18, u8(usb.Descriptor_Type.Device),
			0x00, 0x02,
			0x00, 0x00, 0x00,
			64,
			0x27, 0x06, // QEMU USB HID vendor 0x0627
			0x01, 0x00, // product 0x0001
			0x00, 0x01,
			1, 2, 3, 1,
		},
		config_descriptor = {
			// Configuration Descriptor (9 bytes, total 34 bytes).
			9, u8(usb.Descriptor_Type.Configuration), 34, 0, 1, 1, 0, 0xA0, 50,
			// Interface Descriptor (9 bytes, HID Boot Mouse 0x03:0x01:0x02).
			9, u8(usb.Descriptor_Type.Interface), 0, 0, 1, 0x03, 0x01, 0x02, 0,
			// HID Class Descriptor (9 bytes, type 0x21).
			9, 0x21, 0x11, 0x01, 0x00, 1, 0x22, 52, 0,
			// Endpoint Descriptor (7 bytes, EP1 IN Interrupt, MPS 4, interval 10).
			7, u8(usb.Descriptor_Type.Endpoint), 0x81, u8(usb.Transfer_Type.Interrupt), 4, 0, 10,
		},
	}
	if connected_port1 {
		// Port 1 connected (CCS=1, PP=1, Full Speed = 1), requires Port Reset before PED=1.
		dev.portsc[0] = PORTSC_CCS | PORTSC_PP | (u32(usb.Speed.Full) << PORTSC_SPEED_SHIFT) | PORTSC_CSC
	}
}

@(private = "file")
fake_push_event :: proc "contextless" (dev: ^Fake_Xhci_Device, trb: Trb) {
	erst_virt, ok := driver_harness.dma_phys_to_virt(dev.dma, dev.erstba, size_of(Erst_Entry))
	if !ok {
		return
	}
	erst := (^Erst_Entry)(erst_virt)
	ev_virt, ev_ok := driver_harness.dma_phys_to_virt(dev.dma, erst.ring_segment_base, u64(erst.ring_segment_size) * size_of(Trb))
	if !ev_ok {
		return
	}
	ring := ([^]Trb)(ev_virt)
	placed := trb
	if dev.ev_cycle {
		placed.control |= TRB_CYCLE
	} else {
		placed.control &~= TRB_CYCLE
	}
	ring[dev.ev_enqueue] = placed
	dev.ev_enqueue += 1
	if dev.ev_enqueue >= erst.ring_segment_size {
		dev.ev_enqueue = 0
		dev.ev_cycle = !dev.ev_cycle
	}
}

@(private = "file")
fake_process_command_doorbell :: proc "contextless" (dev: ^Fake_Xhci_Device) {
	ring_base := dev.crcr &~ u64(0x3F)
	cmd_virt, ok := driver_harness.dma_phys_to_virt(dev.dma, ring_base, u64(CMD_RING_TRBS) * size_of(Trb))
	if !ok {
		return
	}
	ring := ([^]Trb)(cmd_virt)
	trb := ring[dev.cmd_dequeue]
	if ((trb.control & TRB_CYCLE) != 0) != dev.cmd_cycle {
		return
	}
	trb_phys := ring_base + u64(dev.cmd_dequeue) * size_of(Trb)
	dev.cmd_dequeue += 1
	if dev.cmd_dequeue >= CMD_RING_TRBS - 1 {
		dev.cmd_dequeue = 0
		dev.cmd_cycle = !dev.cmd_cycle
	}

	if dev.inject_bad_ev_type {
		fake_push_event(dev, Trb{
			parameter = trb_phys,
			status    = u32(Completion_Code.Success) << 24,
			control   = u32(63) << 10, // Unknown TRB type.
		})
		return
	}

	kind, _ := trb_type_of(trb)
	code := dev.inject_cmd_fail ? Completion_Code.No_Slots_Available : Completion_Code.Success
	slot_id := u8((trb.control >> 24) & 0xFF)
	if kind == .Enable_Slot {
		if dev.inject_bad_slot_id != 0 {
			slot_id = dev.inject_bad_slot_id
		} else if code == .Success {
			slot_id = dev.next_slot_id
			dev.next_slot_id += 1
		}
	}
	fake_push_event(dev, Trb{
		parameter = trb_phys,
		status    = u32(code) << 24,
		control   = (u32(Trb_Type.Command_Completion_Event) << 10) | (u32(slot_id) << 24),
	})
}

@(private = "file")
fake_process_ep0_doorbell :: proc "contextless" (dev: ^Fake_Xhci_Device, slot_id: u8) {
	// Walk the slot's EP0 transfer ring from DCBAA[slot_id] -> Slot's managed EP0 ring.
	managed_idx := int(slot_id) - 1
	if managed_idx < 0 || managed_idx >= MAX_MANAGED_DEVICES {
		return
	}
	ep0_phys := dev.dma.phys + DMA_OFF_DEVICE_SLOTS + u64(managed_idx) * DMA_STRIDE_DEVICE_SLOT + DMA_SLOT_OFF_EP0_RING
	ep0_virt, ok := driver_harness.dma_phys_to_virt(dev.dma, ep0_phys, u64(EP0_RING_TRBS) * size_of(Trb))
	if !ok {
		return
	}
	ring := ([^]Trb)(ep0_virt)
	// Find the latest Setup/Data/Status TRBs and copy the requested descriptor into Data Stage TRB.
	setup_word: u64
	data_phys: u64
	data_len: u32
	status_trb_phys: u64
	for i in u32(0) ..< EP0_RING_TRBS - 1 {
		t := ring[i]
		if t.control == 0 {
			break
		}
		kind, kind_ok := trb_type_of(t)
		if !kind_ok {
			continue
		}
		if kind == .Setup_Stage {
			setup_word = t.parameter
			data_phys = 0
			data_len = 0
		} else if kind == .Data_Stage {
			data_phys = t.parameter
			data_len = t.status & 0x1FFFF
		} else if kind == .Status_Stage {
			status_trb_phys = ep0_phys + u64(i) * size_of(Trb)
		}
	}
	if data_phys != 0 && data_len > 0 {
		if buf_virt, buf_ok := driver_harness.dma_phys_to_virt(dev.dma, data_phys, u64(data_len)); buf_ok {
			dst := ([^]u8)(buf_virt)
			desc_type := u8((setup_word >> 24) & 0xFF)
			if desc_type == u8(usb.Descriptor_Type.Configuration) {
				n := min(int(data_len), len(dev.config_descriptor))
				for j in 0 ..< n {
					dst[j] = dev.config_descriptor[j]
				}
			} else {
				n := min(int(data_len), len(dev.device_descriptor))
				for j in 0 ..< n {
					dst[j] = dev.device_descriptor[j]
				}
			}
		}
	}
	if status_trb_phys != 0 {
		fake_push_event(dev, Trb{
			parameter = status_trb_phys,
			status    = u32(Completion_Code.Success) << 24,
			control   = (u32(Trb_Type.Transfer_Event) << 10) | (u32(slot_id) << 24) | (u32(usb.EP0_DCI) << 16),
		})
	}
}

@(private = "file")
fake_process_intr_doorbell :: proc "contextless" (dev: ^Fake_Xhci_Device, slot_id: u8, dci: u8) {
	if !dev.intr_report_armed {
		return
	}
	managed_idx := int(slot_id) - 1
	if managed_idx < 0 || managed_idx >= MAX_MANAGED_DEVICES {
		return
	}
	intr_phys := dev.dma.phys + DMA_OFF_DEVICE_SLOTS + u64(managed_idx) * DMA_STRIDE_DEVICE_SLOT + DMA_SLOT_OFF_INTR_RING
	intr_virt, ok := driver_harness.dma_phys_to_virt(dev.dma, intr_phys, u64(INTR_RING_TRBS) * size_of(Trb))
	if !ok {
		return
	}
	ring := ([^]Trb)(intr_virt)
	last_trb: Trb
	last_phys: u64
	for i in u32(0) ..< INTR_RING_TRBS - 1 {
		t := ring[i]
		if t.control == 0 {
			break
		}
		last_trb = t
		last_phys = intr_phys + u64(i) * size_of(Trb)
	}
	if last_phys == 0 {
		return
	}
	req_len := last_trb.status & 0x1FFFF
	if buf_virt, buf_ok := driver_harness.dma_phys_to_virt(dev.dma, last_trb.parameter, u64(req_len)); buf_ok {
		dst := ([^]u8)(buf_virt)
		n := min(int(req_len), len(dev.intr_report))
		for j in 0 ..< n {
			dst[j] = dev.intr_report[j]
		}
	}
	dev.intr_report_armed = false
	fake_push_event(dev, Trb{
		parameter = last_phys,
		status    = u32(Completion_Code.Success) << 24,
		control   = (u32(Trb_Type.Transfer_Event) << 10) | (u32(slot_id) << 24) | (u32(dci) << 16),
	})
}

@(private = "file")
fake_read_32 :: proc "contextless" (user: rawptr, offset: u64) -> u32 {
	dev := (^Fake_Xhci_Device)(user)
	switch offset {
	case REG_CAP_LENGTH_VERSION:
		return u32(dev.cap_length) | (u32(0x0110) << 16)
	case REG_CAP_HCSPARAMS1:
		return u32(dev.max_slots) | (u32(1) << 8) | (u32(dev.max_ports) << 24)
	case REG_CAP_HCSPARAMS2:
		lo := u32(dev.max_scratchpad_bufs & 0x1F)
		hi := u32((dev.max_scratchpad_bufs >> 5) & 0x1F)
		return (hi << 21) | (lo << 27)
	case REG_CAP_HCCPARAMS1:
		val := u32(1) // AC64=1
		if dev.context_size_64 {
			val |= 1 << 2
		}
		return val
	case REG_CAP_DBOFF:
		return dev.dboff
	case REG_CAP_RTSOFF:
		return dev.rtsoff
	}

	op_base := u64(dev.cap_length)
	if offset >= op_base && offset < u64(dev.rtsoff) {
		rel := offset - op_base
		switch rel {
		case OP_USBCMD:
			return dev.usbcmd
		case OP_USBSTS:
			return dev.usbsts
		case OP_PAGESIZE:
			return 1 // 4 KiB pages
		case OP_CONFIG:
			return dev.config
		}
		if rel >= OP_PORTSC_BASE && rel < OP_PORTSC_BASE + u64(dev.max_ports) * OP_PORTSC_STRIDE && (rel - OP_PORTSC_BASE) % OP_PORTSC_STRIDE == 0 {
			port_idx := int((rel - OP_PORTSC_BASE) / OP_PORTSC_STRIDE)
			if port_idx >= 0 && port_idx < len(dev.portsc) {
				return dev.portsc[port_idx]
			}
		}
	}

	ir_base := u64(dev.rtsoff) + RUNTIME_INTERRUPTER_0_OFFSET
	if offset >= ir_base && offset < ir_base + 0x20 {
		switch offset - ir_base {
		case IR_IMAN:
			return dev.iman
		case IR_IMOD:
			return dev.imod
		case IR_ERSTSZ:
			return dev.erstsz
		}
	}
	return 0
}

@(private = "file")
fake_write_32 :: proc "contextless" (user: rawptr, offset: u64, val: u32) {
	dev := (^Fake_Xhci_Device)(user)
	op_base := u64(dev.cap_length)
	if offset >= op_base && offset < u64(dev.rtsoff) {
		rel := offset - op_base
		switch rel {
		case OP_USBCMD:
			dev.usbcmd = val
			if (val & USBCMD_HCRST) != 0 {
				if !dev.inject_hcrst_stuck {
					dev.usbcmd &~= USBCMD_HCRST
					dev.usbsts = USBSTS_HCH
					dev.cmd_dequeue = 0
					dev.cmd_cycle = true
					dev.ev_enqueue = 0
					dev.ev_cycle = true
					dev.next_slot_id = 1
				}
			} else if (val & USBCMD_RUN_STOP) != 0 {
				dev.usbsts &~= USBSTS_HCH
			} else {
				dev.usbsts |= USBSTS_HCH
			}
			return
		case OP_CONFIG:
			dev.config = val
			return
		}
		if rel >= OP_PORTSC_BASE && rel < OP_PORTSC_BASE + u64(dev.max_ports) * OP_PORTSC_STRIDE && (rel - OP_PORTSC_BASE) % OP_PORTSC_STRIDE == 0 {
			port_idx := int((rel - OP_PORTSC_BASE) / OP_PORTSC_STRIDE)
			if port_idx >= 0 && port_idx < len(dev.portsc) {
				// Clear RW1CS bits written as 1.
				dev.portsc[port_idx] &~= (val & PORTSC_RW1CS_MASK)
				// Completing PR enables port and latches PRC.
				if (val & PORTSC_PR) != 0 && (dev.portsc[port_idx] & PORTSC_CCS) != 0 {
					dev.portsc[port_idx] &~= PORTSC_PR
					dev.portsc[port_idx] |= PORTSC_PED | PORTSC_PRC
				}
			}
			return
		}
	}

	ir_base := u64(dev.rtsoff) + RUNTIME_INTERRUPTER_0_OFFSET
	if offset >= ir_base && offset < ir_base + 0x20 {
		switch offset - ir_base {
		case IR_IMAN:
			dev.iman = val &~ IMAN_IP
		case IR_IMOD:
			dev.imod = val
		case IR_ERSTSZ:
			dev.erstsz = val
		}
		return
	}

	if offset >= u64(dev.dboff) && offset < u64(dev.dboff) + u64(dev.max_slots + 1) * 4 {
		slot_id := u8((offset - u64(dev.dboff)) / 4)
		if slot_id == 0 {
			fake_process_command_doorbell(dev)
		} else if val == u32(usb.EP0_DCI) {
			fake_process_ep0_doorbell(dev, slot_id)
		} else if val >= 3 && (val & 1) == 1 {
			fake_process_intr_doorbell(dev, slot_id, u8(val))
		}
	}
}

@(private = "file")
fake_read_64 :: proc "contextless" (user: rawptr, offset: u64) -> u64 {
	return u64(fake_read_32(user, offset)) | (u64(fake_read_32(user, offset + 4)) << 32)
}

@(private = "file")
fake_write_64 :: proc "contextless" (user: rawptr, offset: u64, val: u64) {
	dev := (^Fake_Xhci_Device)(user)
	op_base := u64(dev.cap_length)
	if offset == op_base + OP_CRCR {
		dev.crcr = val
		return
	}
	if offset == op_base + OP_DCBAAP {
		dev.dcbaap = val
		return
	}
	ir_base := u64(dev.rtsoff) + RUNTIME_INTERRUPTER_0_OFFSET
	if offset == ir_base + IR_ERSTBA {
		dev.erstba = val
		return
	}
	if offset == ir_base + IR_ERDP {
		dev.erdp = val &~ ERDP_EHB
		return
	}
	fake_write_32(user, offset, u32(val))
	fake_write_32(user, offset + 4, u32(val >> 32))
}

@(private = "file")
fake_io :: proc(dev: ^Fake_Xhci_Device) -> driver_harness.Register_IO {
	return {
		read_32  = fake_read_32,
		write_32 = fake_write_32,
		read_64  = fake_read_64,
		write_64 = fake_write_64,
		user     = dev,
	}
}

@(test)
xhci_bringup_enumeration_and_endpoint_isolation :: proc(t: ^testing.T) {
	dma_buf := make([]u8, int(MIN_DMA_PAGES * PAGE_SIZE))
	defer delete(dma_buf)
	dma := driver_harness.Dma_Memory{
		virt = uintptr(raw_data(dma_buf)),
		phys = 0x0010_0000,
		size = u64(len(dma_buf)),
	}

	fake: Fake_Xhci_Device
	fake_xhci_init(&fake, dma, true)
	// Also test 64-byte context size (CSZ=1) + Scratchpad Buffer setup (like real AMD hardware).
	fake.context_size_64 = true
	fake.max_scratchpad_bufs = 2

	sp_buf := make([]u8, int(2 * PAGE_SIZE))
	defer delete(sp_buf)
	sp_dma := driver_harness.Dma_Memory{
		virt = uintptr(raw_data(sp_buf)),
		phys = 0x0020_0000,
		size = u64(len(sp_buf)),
	}

	ctrl: Controller
	// Refuses missing scratchpad when hardware requests max_scratchpad_bufs > 0.
	testing.expect_value(t, controller_start(&ctrl, fake_io(&fake), 0x3000, dma, {}, 64), Xhci_Refusal.Scratchpad_Missing)

	// Starts cleanly with valid scratchpad DMA.
	testing.expect_value(t, controller_start(&ctrl, fake_io(&fake), 0x3000, dma, sp_dma, 64), Xhci_Refusal.None)
	testing.expect(t, ctrl.initialized && ctrl.caps.context_size_64)
	testing.expect_value(t, ctrl.dcbaa[0], dma.phys + DMA_OFF_SCRATCHPAD_ARRAY)

	// Enumerates Port 1 -> Enable Slot -> Address Device -> Device + Configuration Descriptors.
	count, enum_ref := enumerate_ports(&ctrl)
	testing.expect_value(t, enum_ref, Xhci_Refusal.None)
	testing.expect_value(t, count, u32(1))
	testing.expect_value(t, ctrl.devices[0].slot_id, u8(1))
	testing.expect_value(t, ctrl.devices[0].descriptor.vendor_id, u16(0x0627))
	testing.expect_value(t, ctrl.devices[0].descriptor.product_id, u16(0x0001))
	testing.expect_value(t, ctrl.devices[0].interface_class, u8(0x03))
	testing.expect_value(t, ctrl.devices[0].interface_subclass, u8(0x01))
	testing.expect_value(t, ctrl.devices[0].interface_protocol, u8(0x02))
	testing.expect_value(t, ctrl.devices[0].endpoint_cnt, u8(1))
	testing.expect_value(t, ctrl.devices[0].endpoints[0].dci, u8(3))

	// Mint isolated per-USB-device endpoint grant and enforce slot/token border.
	grant, mint_ref := usb.endpoint_grant_mint(&ctrl.endpoint_grants, &ctrl.devices[0])
	testing.expect_value(t, mint_ref, usb.Usb_Refusal.None)

	out_desc: [usb.DEVICE_DESCRIPTOR_BYTES]u8
	got, xfer_ref := control_transfer_granted(&ctrl, grant.token, 1, usb.setup_get_device_descriptor(), out_desc[:])
	testing.expect_value(t, xfer_ref, Xhci_Refusal.None)
	testing.expect_value(t, got, u32(usb.DEVICE_DESCRIPTOR_BYTES))

	// Cross-device slot attempt (slot 2) and forged token are refused before hardware access.
	_, bad_slot := control_transfer_granted(&ctrl, grant.token, 2, usb.setup_get_device_descriptor(), out_desc[:])
	testing.expect_value(t, bad_slot, Xhci_Refusal.Endpoint_Access_Refused)
	_, bad_tok := control_transfer_granted(&ctrl, grant.token + 99, 1, usb.setup_get_device_descriptor(), out_desc[:])
	testing.expect_value(t, bad_tok, Xhci_Refusal.Endpoint_Access_Refused)

	// Interrupt-IN configuration refuses ungranted DCI, OUT DCI, and cross-slot attempts.
	testing.expect_value(t, configure_interrupt_in_granted(&ctrl, grant.token, 1, 5, 4, 10), Xhci_Refusal.Endpoint_Access_Refused)
	testing.expect_value(t, configure_interrupt_in_granted(&ctrl, grant.token, 1, 2, 4, 10), Xhci_Refusal.Endpoint_Access_Refused)
	testing.expect_value(t, configure_interrupt_in_granted(&ctrl, grant.token, 2, 3, 4, 10), Xhci_Refusal.Endpoint_Access_Refused)

	// Arm a synthetic 4-byte mouse report and verify Interrupt-IN configure + non-blocking poll.
	fake.intr_report = {0x01, 0x05, 0xFB, 0x01}
	fake.intr_report_armed = true
	testing.expect_value(t, configure_interrupt_in_granted(&ctrl, grant.token, 1, 3, 4, 10), Xhci_Refusal.None)

	report_buf: [8]u8
	got_intr, intr_ready, intr_ref := poll_interrupt_in_granted(&ctrl, grant.token, 1, 3, report_buf[:])
	testing.expect_value(t, intr_ref, Xhci_Refusal.None)
	testing.expect(t, intr_ready)
	testing.expect_value(t, got_intr, u32(4))
	testing.expect_value(t, report_buf[0], u8(0x01))
	testing.expect_value(t, report_buf[1], u8(0x05))
	testing.expect_value(t, report_buf[2], u8(0xFB))
	testing.expect_value(t, report_buf[3], u8(0x01))

	// Subsequent poll with no new report returns non-blocking ready == false.
	got_idle, idle_ready, idle_ref := poll_interrupt_in_granted(&ctrl, grant.token, 1, 3, report_buf[:])
	testing.expect_value(t, idle_ref, Xhci_Refusal.None)
	testing.expect(t, !idle_ready && got_idle == 0)

	controller_stop(&ctrl)
	testing.expect(t, !ctrl.initialized && ctrl.endpoint_grants.count == 0)
}

@(test)
xhci_adversarial_fault_injection_and_reset_replay :: proc(t: ^testing.T) {
	dma_buf := make([]u8, int(MIN_DMA_PAGES * PAGE_SIZE))
	defer delete(dma_buf)
	dma := driver_harness.Dma_Memory{
		virt = uintptr(raw_data(dma_buf)),
		phys = 0x0030_0000,
		size = u64(len(dma_buf)),
	}

	// 1. Surprise unplug (0xFFFF_FFFF) at probe and during active run.
	{
		fake: Fake_Xhci_Device
		fake_xhci_init(&fake, dma)
		inj: driver_harness.Fault_Injector
		driver_harness.fault_injector_init(&inj, fake_io(&fake))
		driver_harness.fault_injector_arm_surprise_unplug(&inj, 0)
		ctrl: Controller
		testing.expect_value(t, controller_start(&ctrl, driver_harness.fault_injector_io(&inj), 0x3000, dma, {}, 32), Xhci_Refusal.Surprise_Unplug)

		// Surprise unplug mid-run triggers health check fault immediately.
		driver_harness.fault_injector_clear(&inj)
		testing.expect_value(t, controller_start(&ctrl, driver_harness.fault_injector_io(&inj), 0x3000, dma, {}, 32), Xhci_Refusal.None)
		driver_harness.fault_injector_arm_surprise_unplug(&inj, 0)
		testing.expect_value(t, controller_check_health(&ctrl), Xhci_Refusal.Surprise_Unplug)
		testing.expect(t, ctrl.faulted)
	}

	// 2. HCRST reset timeout (HCRST stays stuck at 1).
	{
		fake: Fake_Xhci_Device
		fake_xhci_init(&fake, dma)
		fake.inject_hcrst_stuck = true
		ctrl: Controller
		testing.expect_value(t, controller_start(&ctrl, fake_io(&fake), 0x3000, dma, {}, 16), Xhci_Refusal.Reset_Timeout)
	}

	// 3. Malformed completion TRB (unknown TRB type) sets faulted and refuses cleanly.
	{
		fake: Fake_Xhci_Device
		fake_xhci_init(&fake, dma)
		fake.inject_bad_ev_type = true
		ctrl: Controller
		testing.expect_value(t, controller_start(&ctrl, fake_io(&fake), 0x3000, dma, {}, 32), Xhci_Refusal.None)
		_, ref := command_enable_slot(&ctrl)
		testing.expect_value(t, ref, Xhci_Refusal.Malformed_Event_Trb)
		testing.expect(t, ctrl.faulted)
	}

	// 4. Invalid slot ID returned by Enable Slot (slot_id past enabled_slots).
	{
		fake: Fake_Xhci_Device
		fake_xhci_init(&fake, dma)
		fake.inject_bad_slot_id = 99
		ctrl: Controller
		testing.expect_value(t, controller_start(&ctrl, fake_io(&fake), 0x3000, dma, {}, 32), Xhci_Refusal.None)
		_, ref := command_enable_slot(&ctrl)
		testing.expect_value(t, ref, Xhci_Refusal.Invalid_Slot_Id)
		testing.expect(t, ctrl.faulted)
	}

	// 5. Deterministic reset replay: two resets over Fault_Injector produce identical MMIO traces.
	{
		fake_a, fake_b: Fake_Xhci_Device
		fake_xhci_init(&fake_a, dma)
		fake_xhci_init(&fake_b, dma)
		inj_a, inj_b: driver_harness.Fault_Injector
		driver_harness.fault_injector_init(&inj_a, fake_io(&fake_a))
		driver_harness.fault_injector_init(&inj_b, fake_io(&fake_b))

		ctrl_a, ctrl_b: Controller
		driver_harness.fault_injector_mark_reset(&inj_a)
		testing.expect_value(t, controller_start(&ctrl_a, driver_harness.fault_injector_io(&inj_a), 0x3000, dma, {}, 32), Xhci_Refusal.None)
		driver_harness.fault_injector_mark_reset(&inj_b)
		testing.expect_value(t, controller_start(&ctrl_b, driver_harness.fault_injector_io(&inj_b), 0x3000, dma, {}, 32), Xhci_Refusal.None)
		testing.expect(t, driver_harness.fault_injector_trace_matches(&inj_a, &inj_b))
	}
}
