// Thin Modus device service for USB 3.0 xHCI host controllers
// (AMD Matisse 1022:149C and QEMU qemu-xhci 1B36:000D)
// (src/md/features/device_services.md).
//
// Maps the MSI-X-excluded BAR0 register sub-range and DMA queue pages declared
// via Memory_Physical, drives the pure freestanding driver:xhci state machine,
// enumerates connected USB devices, and serves isolated per-USB-device endpoint
// handle grants over modus:contract/usb.
package usb_xhci_service

import "driver:driver_harness"
import "driver:pci"
import "driver:usb_hid"
import "driver:xhci"
import "modus:contract/call_outcome"
import "modus:contract/errors"
import "modus:contract/ring"
import "modus:contract/usb"
import "modus:system"

// Reserve working pages for optional hardware xHCI scratchpad DMA buffers
// (real AMD Matisse xHCI requests up to 31 4 KiB scratchpad pages).
MODULE_BUDGET :: system.Stated_Budget{working_memory_pages = 32}

// Package-level BSS state so controller tables never live on the thread stack.
controller: xhci.Controller
clients: ring.Ring
machine: system.Handle
interrupt: system.Handle
scratchpad_mem: system.Handle
scratchpad_addr: rawptr
ctrl_xfer_buf: [usb.MAX_CONTROL_TRANSFER_BYTES]u8

@(private = "file")
fail :: proc "contextless" (text: string) -> ! {
	xhci.controller_stop(&controller)
	system.log_fact(.Error, Service_Failed{failure = failure_field(text)})
	system.stop(.Failed)
}

@(private = "file")
reply :: proc "contextless" (tag: u32, outcome: call_outcome.Call_Outcome, values: [7]u64 = {}) {
	_ = system.send(&clients.completions, ring.Record{kind = u32(outcome), tag = tag, values = values})
}

@(private = "file")
handle_command :: proc "contextless" (command: ring.Record) {
	parsed, ok := usb.ring_command_from_word(command.kind)
	if !ok {
		reply(command.tag, .Operation_Unsupported, errors.ring_fail(command.kind, .Unsupported, .None, 0, i64(command.kind)))
		return
	}
	switch parsed {
	case .None:
		reply(command.tag, .Operation_Unsupported, errors.ring_fail(command.kind, .Unsupported, .None, 0, i64(command.kind)))
	case .Controller_Info:
		reply(command.tag, .Succeeded, {
			0 = u64(controller.caps.hci_version),
			1 = u64(controller.enabled_slots),
			2 = u64(controller.caps.max_ports),
			3 = u64(controller.device_count),
			4 = u64(controller.endpoint_grants.count),
			5 = controller.events_processed,
			6 = controller.commands_issued,
		})
	case .List_Device:
		idx := command.values[0]
		if idx >= u64(controller.device_count) {
			reply(command.tag, .Nothing_Has_That_Name, errors.ring_fail(command.kind, .Absent, .None, 1, i64(idx), i64(controller.device_count)))
			return
		}
		dev := &controller.devices[idx]
		intr_dci: u8
		intr_mps: u16
		intr_interval: u8
		ep_cnt := min(int(dev.endpoint_cnt), usb.MAX_ENDPOINTS_PER_DEVICE)
		for i in 0 ..< ep_cnt {
			ep := dev.endpoints[i]
			if ep.direction == .In && ep.transfer_type == .Interrupt {
				intr_dci = ep.dci
				intr_mps = ep.max_packet_size
				intr_interval = ep.interval
				break
			}
		}
		reply(command.tag, .Succeeded, {
			0 = u64(dev.slot_id),
			1 = u64(dev.port_id),
			2 = u64(dev.speed),
			3 = u64(dev.descriptor.vendor_id) | (u64(dev.descriptor.product_id) << 16),
			4 = u64(dev.descriptor.device_class) |
				(u64(dev.descriptor.device_subclass) << 8) |
				(u64(dev.descriptor.device_protocol) << 16) |
				(u64(dev.interface_class) << 24) |
				(u64(dev.interface_subclass) << 32) |
				(u64(dev.interface_protocol) << 40) |
				(u64(dev.interface_number) << 48) |
				(u64(dev.configuration_value) << 56),
			5 = u64(dev.descriptor.max_packet_size_0) |
				(u64(dev.endpoint_cnt) << 8) |
				(u64(intr_dci) << 16) |
				(u64(intr_mps) << 24) |
				(u64(intr_interval) << 40),
			6 = u64(controller.device_count),
		})
	case .Open_Device_Grant:
		port_id := command.values[0]
		target: ^usb.Enumerated_Device
		for i in u32(0) ..< controller.device_count {
			if controller.devices[i].active && u64(controller.devices[i].port_id) == port_id {
				target = &controller.devices[i]
				break
			}
		}
		if target == nil {
			reply(command.tag, .Nothing_Has_That_Name, errors.ring_fail(command.kind, .Absent, .None, 1, i64(port_id)))
			return
		}
		grant, ref := usb.endpoint_grant_mint(&controller.endpoint_grants, target)
		if ref != .None {
			reply(command.tag, .Wrong_State, errors.ring_fail(command.kind, .Refused, .Grants, 1, i64(ref)))
			return
		}
		system.log_fact(.Info, Endpoint_Grant_Opened{token = grant.token, slot = u64(grant.slot_id), port = u64(grant.port_id)})
		reply(command.tag, .Succeeded, {
			0 = grant.token,
			1 = u64(grant.slot_id),
			2 = u64(grant.port_id),
			3 = u64(grant.allowed_dci_mask),
			4 = u64(grant.vendor_id) | (u64(grant.product_id) << 16),
			5 = u64(grant.max_transfer),
		})
	case .Close_Device_Grant:
		token := command.values[0]
		if !usb.endpoint_grant_revoke(&controller.endpoint_grants, token) {
			reply(command.tag, .Nothing_Has_That_Name, errors.ring_fail(command.kind, .Absent, .Grants, 1))
			return
		}
		system.log_fact(.Info, Endpoint_Grant_Closed{token = token})
		reply(command.tag, .Succeeded)
	case .Control_Transfer:
		token := command.values[0]
		slot_id := u8(command.values[1] & 0xFF)
		setup_word := command.values[2]
		setup := usb.Setup_Packet{
			request_type = u8(setup_word & 0xFF),
			request      = u8((setup_word >> 8) & 0xFF),
			value        = u16((setup_word >> 16) & 0xFFFF),
			index        = u16((setup_word >> 32) & 0xFFFF),
			length       = u16((setup_word >> 48) & 0xFFFF),
		}
		if u32(setup.length) > usb.MAX_CONTROL_TRANSFER_BYTES {
			reply(command.tag, .Argument_Refused, errors.ring_fail(command.kind, .Too_Long, .Bytes, 3, i64(setup.length), i64(usb.MAX_CONTROL_TRANSFER_BYTES)))
			return
		}
		transferred, ref := xhci.control_transfer_granted(&controller, token, slot_id, setup, ctrl_xfer_buf[:setup.length])
		if ref != .None {
			outcome: call_outcome.Call_Outcome = ref == .Endpoint_Access_Refused ? .Grant_Or_Right_Missing : .Wrong_State
			reply(command.tag, outcome, errors.ring_fail(command.kind, .Refused, .None, 1, i64(ref)))
			return
		}
		dir_in := (setup.request_type & 0x80) != 0
		if dir_in && transferred > 0 {
			reply(command.tag, .Succeeded, usb.payload_pack(ctrl_xfer_buf[:transferred], transferred))
		} else {
			reply(command.tag, .Succeeded, {0 = u64(transferred)})
		}
	case .Configure_Interrupt_In:
		token := command.values[0]
		slot_id := u8(command.values[1] & 0xFF)
		dci := u8(command.values[2] & 0xFF)
		mps := u16(command.values[3] & 0xFFFF)
		interval := u8(command.values[4] & 0xFF)
		ref := xhci.configure_interrupt_in_granted(&controller, token, slot_id, dci, mps, interval)
		if ref != .None {
			outcome: call_outcome.Call_Outcome = ref == .Endpoint_Access_Refused ? .Grant_Or_Right_Missing : .Wrong_State
			reply(command.tag, outcome, errors.ring_fail(command.kind, .Refused, .None, 1, i64(ref)))
			return
		}
		reply(command.tag, .Succeeded, {0 = u64(dci), 1 = u64(mps)})
	case .Interrupt_In_Poll:
		token := command.values[0]
		slot_id := u8(command.values[1] & 0xFF)
		dci := u8(command.values[2] & 0xFF)
		poll_buf: [usb.INLINE_TRANSFER_BYTES]u8
		received, ready, ref := xhci.poll_interrupt_in_granted(&controller, token, slot_id, dci, poll_buf[:])
		if ref != .None {
			outcome: call_outcome.Call_Outcome = ref == .Endpoint_Access_Refused ? .Grant_Or_Right_Missing : .Wrong_State
			reply(command.tag, outcome, errors.ring_fail(command.kind, .Refused, .None, 1, i64(ref)))
			return
		}
		if ready && received > 0 {
			reply(command.tag, .Succeeded, usb.payload_pack(poll_buf[:received], received))
		} else {
			reply(command.tag, .Succeeded, {0 = 0})
		}
	}
}

@(export, link_name = "entry")
entry :: proc "c" (ctx: ^system.Context) -> ! {
	if ctx == nil {
		fail("missing context")
	}
	ring_status: call_outcome.Call_Outcome
	if clients, ring_status = system.ring_open(ctx.handles[usb.SERVICE_RING]); ring_status != .Succeeded {
		fail("no USB service ring")
	}
	interrupt = ctx.handles[pci.GRANT_INTERRUPT]
	machine = ctx.handles[pci.GRANT_MACHINE]
	if interrupt == 0 || machine == 0 {
		fail("missing interrupt or machine handle")
	}

	// Verify PCI class/subclass/prog-if (0x0C:0x03:0x30) from read-only configuration copy.
	cfg_handle := ctx.handles[pci.GRANT_CONFIGURATION]
	if cfg_handle == 0 {
		fail("missing PCI configuration handle")
	}
	cfg_addr, cfg_map_status := system.memory_map(cfg_handle, {})
	if cfg_map_status != .Succeeded {
		fail("cannot map PCI configuration copy")
	}
	is_xhci := xhci.pci_is_xhci_controller(([^]u8)(cfg_addr)[:pci.CONFIGURATION_SIZE])
	system.memory_unmap(cfg_addr)
	if !is_xhci {
		fail("PCI device is not an xHCI USB 3.0 controller")
	}

	// Map MSI-X-excluded BAR0 register window.
	bar0_handle := ctx.handles[pci.GRANT_BAR]
	if bar0_handle == 0 {
		fail("missing xHCI BAR0 register window")
	}
	bar0_pages, bar0_size_status := system.memory_size(bar0_handle)
	if bar0_size_status != .Succeeded || bar0_pages == 0 {
		fail("xHCI BAR0 register window has no pages")
	}
	bar0_addr, bar0_map_status := system.memory_map(bar0_handle, {.Write})
	if bar0_map_status != .Succeeded {
		fail("cannot map xHCI BAR0 register window")
	}

	// Map DMA queue memory and declare physical address via Memory_Physical.
	queues_handle := ctx.handles[pci.GRANT_QUEUES]
	queue_pages, queue_size_status := system.memory_size(queues_handle)
	if queue_size_status != .Succeeded || queue_pages < xhci.MIN_DMA_PAGES {
		fail("xHCI DMA queue memory is too small")
	}
	queue_addr, queue_map_status := system.memory_map(queues_handle, {.Write})
	queue_phys, queue_phys_status := system.memory_physical(machine, queues_handle)
	if queue_map_status != .Succeeded || queue_phys_status != .Succeeded {
		fail("cannot map or declare xHCI DMA queue memory")
	}

	bar_io := driver_harness.mmio_register_io(bar0_addr)
	bar_bytes := bar0_pages * system.PAGE_SIZE
	caps, cap_ref := xhci.probe_capabilities(bar_io, bar_bytes)
	if cap_ref != .None {
		fail("xHCI capability probe did not succeed")
	}

	// Allocate and declare scratchpad buffers when hardware requests them (real AMD xHCI).
	scratchpad_dma: driver_harness.Dma_Memory
	if caps.max_scratchpad_bufs > 0 {
		sp_pages := u64(caps.max_scratchpad_bufs)
		sp_status: call_outcome.Call_Outcome
		scratchpad_mem, sp_status = system.memory_create(sp_pages, 0, {.Contiguous})
		if sp_status != .Succeeded {
			fail("cannot allocate xHCI scratchpad DMA pages")
		}
		sp_map_status: call_outcome.Call_Outcome
		scratchpad_addr, sp_map_status = system.memory_map(scratchpad_mem, {.Write})
		sp_phys, sp_phys_status := system.memory_physical(machine, scratchpad_mem)
		if sp_map_status != .Succeeded || sp_phys_status != .Succeeded {
			fail("cannot map or declare xHCI scratchpad DMA pages")
		}
		scratchpad_dma = {
			virt = uintptr(scratchpad_addr),
			phys = sp_phys,
			size = sp_pages * system.PAGE_SIZE,
		}
	}

	dma := driver_harness.Dma_Memory{
		virt = uintptr(queue_addr),
		phys = queue_phys,
		size = queue_pages * system.PAGE_SIZE,
	}
	start_ref := xhci.controller_start(&controller, bar_io, bar_bytes, dma, scratchpad_dma)
	if start_ref != .None {
		fail("xHCI controller did not start")
	}

	enumerated, enum_ref := xhci.enumerate_ports(&controller)
	if enum_ref != .None {
		system.log_fact(.Error, Controller_Fault{refusal = u64(enum_ref)})
		fail("xHCI port enumeration faulted")
	}

	for i in u32(0) ..< enumerated {
		dev := &controller.devices[i]
		system.log_fact(.Info, Device_Enumerated{
			port       = u64(dev.port_id),
			slot       = u64(dev.slot_id),
			speed      = u64(dev.speed),
			vendor     = u64(dev.descriptor.vendor_id),
			product    = u64(dev.descriptor.product_id),
			class_code = u64(dev.descriptor.device_class),
		})
		if hid_kind, is_hid := usb_hid.classify_interface_codes(dev.interface_class, dev.interface_subclass, dev.interface_protocol); is_hid {
			intr_dci: u64
			ep_cnt := min(int(dev.endpoint_cnt), usb.MAX_ENDPOINTS_PER_DEVICE)
			for e in 0 ..< ep_cnt {
				if dev.endpoints[e].direction == .In && dev.endpoints[e].transfer_type == .Interrupt {
					intr_dci = u64(dev.endpoints[e].dci)
					break
				}
			}
			system.log_fact(.Info, Hid_Boot_Classified{
				port     = u64(dev.port_id),
				slot     = u64(dev.slot_id),
				hid_kind = u64(hid_kind),
				dci      = intr_dci,
			})
		}
	}

	system.log_fact(.Info, Controller_Ready{
		version = u64(controller.caps.hci_version),
		slots   = u64(controller.enabled_slots),
		ports   = u64(controller.caps.max_ports),
		devices = u64(enumerated),
	})

	system.ready()
	for {
		wait := system.wait_begin()
		if health := xhci.controller_check_health(&controller); health != .None {
			system.log_fact(.Error, Controller_Fault{refusal = u64(health)})
			xhci.controller_stop(&controller)
			system.stop(.Failed)
		}
		// Acknowledge any pending message interrupts and drain controller events,
		// capturing any completed asynchronous Interrupt-IN transfers.
		_, _ = system.call(.Interrupt_Read, u64(interrupt))
		if drain_ref := xhci.drain_events(&controller); drain_ref != .None {
			system.log_fact(.Error, Controller_Fault{refusal = u64(drain_ref)})
			xhci.controller_stop(&controller)
			system.stop(.Failed)
		}
		answered := false
		for ring.count(&clients.completions) < ring.capacity(&clients.completions) {
			command := system.receive(&clients.commands) or_break
			handle_command(command)
			answered = true
		}
		if answered {
			system.wake_reader(&clients.completions)
		}
		system.wait_records(&wait, &clients.commands)
		system.wait_end(&wait)
	}
}
