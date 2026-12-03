// Thin Modus Ethernet device-service runtime bridging driver:igc (Intel I225-V,
// 82576 igb, and 82574L e1000e) onto the frame class ring protocol
// (src/md/features/device_services.md).
//
// Zero heap allocations, zero kernel driver code; frames move directly between
// the NIC's DMA descriptor rings and the client's frame and read regions.
package frame_service

import "driver:driver_harness"
import "driver:igc"
import "driver:pci"
import "modus:contract/call_outcome"
import "modus:contract/errors"
import "modus:contract/frame"
import "modus:contract/ring"
import "modus:system"

// Package-level BSS state so descriptor slot metadata never sits on the stack.
igc_ctrl: igc.Controller
igc_tx_slots: [igc.RING_SIZE]Slot
igc_rx_slots: [igc.RING_SIZE]Slot

@(private = "file")
igc_fail :: proc "contextless" (text: string) -> ! {
	igc.stop_controller(&igc_ctrl)
	fail(text)
}

@(private = "file")
igc_submit :: proc "contextless" (command: ring.Record, kind: frame.Command) -> (ended: call_outcome.Call_Outcome, progress: Request_Progress, values: [7]u64) {
	place, count := command.values[0], command.values[1]
	if region_memory == 0 {
		return .Argument_Refused, .Done, errors.ring_fail(command.kind, .Absent, .Region)
	}
	if place > region_size || count > region_size - place {
		return .Argument_Refused, .Done, errors.ring_fail(command.kind, .Out_Of_Range, .Bytes, 1, i64(min(place, 1 << 62) + min(count, 1 << 62)), i64(region_size))
	}
	if kind == .Send {
		if count < u64(igc.MIN_FRAME_BYTES) {
			return .Argument_Refused, .Done, errors.ring_fail(command.kind, .Too_Small, .Bytes, 2, i64(count), i64(igc.MIN_FRAME_BYTES))
		}
		if count > frame.FRAME_LIMIT {
			return .Argument_Refused, .Done, errors.ring_fail(command.kind, .Too_Long, .Bytes, 2, i64(count), frame.FRAME_LIMIT)
		}
		data_offset, data_count, region_place := command.values[2], command.values[3], command.values[4]
		if data_count > frame.FRAME_LIMIT - count {
			return .Argument_Refused, .Done, errors.ring_fail(command.kind, .Too_Long, .Bytes, 4, i64(min(data_count, 1 << 62) + count), frame.FRAME_LIMIT)
		}
		read_region: ^Read_Region
		data_phys: u64
		if data_count != 0 {
			if region_place >= frame.READ_REGION_CAPACITY || read_regions[region_place].memory == 0 || read_regions[region_place].removing {
				return .Argument_Refused, .Done, errors.ring_fail(command.kind, .Absent, .Region, 5, i64(min(region_place, 1 << 62)))
			}
			read_region = &read_regions[region_place]
			if data_offset > read_region.size || data_count > read_region.size - data_offset {
				return .Argument_Refused, .Done, errors.ring_fail(command.kind, .Out_Of_Range, .Bytes, 3, i64(min(data_offset, 1 << 62) + data_count), i64(read_region.size))
			}
			data_phys = read_region.physical + data_offset
		}
		head_idx, tx_ref := igc.transmit_frame_scattered(&igc_ctrl, region_physical + place, u16(count), data_phys, u16(data_count))
		if tx_ref == .Ring_Full {
			return .Succeeded, .Full, {}
		}
		if tx_ref != .None {
			return .Argument_Refused, .Done, errors.ring_fail(command.kind, .Bad_Value, .Bytes, 2, i64(tx_ref))
		}
		if read_region == nil {
			igc_tx_slots[head_idx] = {tag = command.tag, busy = true}
		} else {
			igc_tx_slots[head_idx] = {tag = command.tag, busy = true, reads_region = true, read_region_place = u32(region_place)}
			read_region.sends += 1
		}
		in_flight += 1
		bytes_sent += count + data_count
		return .Succeeded, .Sent, {}
	}

	// Receive: Intel RX Queue 0 writes up to RX_BUFFER_BYTES (2048B) per descriptor.
	if count < u64(igc.RX_BUFFER_BYTES) {
		return .Argument_Refused, .Done, errors.ring_fail(command.kind, .Too_Small, .Bytes, 2, i64(count), i64(igc.RX_BUFFER_BYTES))
	}
	if count > 1 << 16 {
		return .Argument_Refused, .Done, errors.ring_fail(command.kind, .Too_Long, .Bytes, 2, i64(count), 1 << 16)
	}
	desc_idx, rx_ref := igc.post_receive_buffer(&igc_ctrl, region_physical + place, u32(count))
	if rx_ref == .Ring_Full {
		return .Callee_Busy, .Done, errors.ring_fail(command.kind, .Busy, .Requests, 0, i64(receive_slot_count), i64(receive_slot_count))
	}
	if rx_ref != .None {
		return .Argument_Refused, .Done, errors.ring_fail(command.kind, .Bad_Value, .Bytes, 2, i64(rx_ref))
	}
	igc_rx_slots[desc_idx] = {tag = command.tag, busy = true}
	in_flight += 1
	return .Succeeded, .Sent, {}
}

@(private = "file")
igc_harvest :: proc "contextless" () -> (count: int) {
	for {
		head_idx, completed, tx_ref := igc.reclaim_tx_frame(&igc_ctrl)
		if tx_ref != .None || !completed {
			break
		}
		slot := &igc_tx_slots[head_idx]
		if !slot.busy {
			continue
		}
		complete(slot.tag, .Succeeded)
		frames_sent += 1
		if slot.reads_region {
			region := &read_regions[slot.read_region_place]
			region.sends -= 1
			if region.removing && region.sends == 0 {
				tag := region.remove_tag
				read_region_close(region)
				complete(tag, .Succeeded)
				in_flight -= 1
				count += 1
			}
		}
		slot^ = {}
		in_flight -= 1
		count += 1
	}
	for {
		info, ready, rx_ref := igc.poll_receive_frame(&igc_ctrl)
		if !ready {
			break
		}
		slot := &igc_rx_slots[info.desc_index]
		if !slot.busy {
			continue
		}
		if rx_ref != .None {
			complete(slot.tag, .Callee_Unavailable, errors.ring_fail(u32(frame.Command.Receive), .Device, .Bytes, 0, i64(info.length), i64(igc.MIN_FRAME_BYTES)))
		} else {
			length := u64(info.length)
			complete(slot.tag, .Succeeded, {0 = length})
			frames_received += 1
			bytes_received += length
		}
		slot^ = {}
		in_flight -= 1
		count += 1
	}
	return count
}

// igc_device_entry maps BAR0 and DMA queue memory for a supported Intel
// Ethernet controller (I225-V, 82576 igb, or 82574L e1000e), initializes TX
// and RX descriptor rings via driver:igc, and serves the frame class ring.
igc_device_entry :: proc "contextless" (ctx: ^system.Context, variant: igc.Controller_Variant) -> ! {
	bar0_handle := ctx.handles[pci.GRANT_BAR]
	if bar0_handle == 0 {
		fail("the intel network device has no BAR0 registers")
	}
	bar0_pages, bar0_size_status := system.memory_size(bar0_handle)
	if bar0_size_status != .Succeeded || bar0_pages == 0 {
		fail("the intel network BAR0 register window has no pages")
	}
	bar0_addr, bar0_map_status := system.memory_map(bar0_handle, {.Write})
	if bar0_map_status != .Succeeded {
		fail("the intel network BAR0 registers did not map")
	}

	queues := ctx.handles[pci.GRANT_QUEUES]
	queue_pages, queue_size_status := system.memory_size(queues)
	if queue_size_status != .Succeeded || queue_pages < igc.MIN_DMA_PAGES {
		fail("the memory of the intel network queues is too small")
	}
	queue_addr, queue_map_status := system.memory_map(queues, {.Write})
	queue_phys, queue_phys_status := system.memory_physical(machine, queues)
	if queue_map_status != .Succeeded || queue_phys_status != .Succeeded {
		fail("no physical address for the intel network queues")
	}

	dma := driver_harness.Dma_Memory{
		virt = uintptr(queue_addr),
		phys = queue_phys,
		size = queue_pages * system.PAGE_SIZE,
	}
	start_ref := igc.start_controller(
		&igc_ctrl,
		variant,
		driver_harness.mmio_register_io(bar0_addr),
		bar0_pages * system.PAGE_SIZE,
		dma,
	)
	if start_ref != .None {
		igc_fail("the intel network controller did not start")
	}

	hardware_address = igc.mac_to_u64(igc_ctrl.mac)
	receive_slot_count = u32(igc.RING_SIZE - 1)
	send_slot_count = u32((igc.RING_SIZE - 1) / 2)

	// Wait up to 2000 ms for PHY autonegotiation (STATUS.LU) after CTRL.RST
	// so network receives the negotiated link state before starting DHCP.
	if !igc_ctrl.link.up {
		deadline := system.time() + 2000
		for !igc_ctrl.link.up {
			now := system.time()
			if now >= deadline {
				break
			}
			wait := system.wait_begin()
			if _, ack_ref := igc.acknowledge_interrupts(&igc_ctrl); ack_ref != .None {
				igc_fail("the intel network controller stopped answering")
			}
			ls, ls_ref := igc.link_status(&igc_ctrl)
			if ls_ref != .None {
				igc_fail("the intel network controller stopped answering")
			}
			if ls.up {
				break
			}
			step_deadline := now + 25
			if step_deadline > deadline {
				step_deadline = deadline
			}
			system.wait_end(&wait, step_deadline)
		}
	}

	if igc_ctrl.link.up {
		system.log_fact(.Info, Device_Ready_Link_Up{
			receive_queue    = u64(igc.RING_SIZE),
			send_queue       = u64(igc.RING_SIZE),
			places           = u64(receive_slot_count),
			hardware_address = hardware_address_field(),
		})
	} else {
		system.log_fact(.Info, Device_Ready_Link_Down{
			receive_queue    = u64(igc.RING_SIZE),
			send_queue       = u64(igc.RING_SIZE),
			places           = u64(receive_slot_count),
			hardware_address = hardware_address_field(),
		})
	}

	waiting: ring.Record
	has_waiting := false
	system.ready()
	for {
		wait := system.wait_begin()
		if _, ack_ref := igc.acknowledge_interrupts(&igc_ctrl); ack_ref != .None {
			igc_fail("the intel network controller stopped answering")
		}
		changed := igc_harvest()
		for room() {
			command: ring.Record
			if has_waiting {
				command, has_waiting = waiting, false
			} else {
				ok: bool
				if command, ok = system.receive(&clients.commands); !ok {
					break
				}
			}
			result := call_outcome.Call_Outcome.Succeeded
			values: [7]u64
			kind, kind_ok := frame.command_of_ring_word(command.kind)
			if !kind_ok {
				complete(command.tag, .Operation_Unsupported, errors.ring_fail(command.kind, .Unsupported, .None, 0, i64(command.kind)))
				changed += 1
				continue
			}
			switch kind {
			case .None:
			case .Attach:
				result, values = attach(system.Handle(command.values[0]))
			case .Info:
				ls, ls_ref := igc.link_status(&igc_ctrl)
				if ls_ref != .None {
					igc_fail("the intel network controller stopped answering")
				}
				values = {0 = hardware_address, 1 = u64(ls.up), 2 = frame.FRAME_LIMIT, 3 = u64(receive_slot_count), 4 = u64(send_slot_count)}
			case .Statistics:
				results, _ := system.call(.Interrupt_Read, u64(interrupt))
				interrupts += results[0]
				values = {0 = frames_sent, 1 = frames_received, 2 = system.kernel_entries(), 3 = interrupts, 4 = bytes_sent, 5 = bytes_received}
			case .Send, .Receive, .Read_Region_Add, .Read_Region_Remove:
				progress: Request_Progress
				switch {
				case kind == .Read_Region_Add:
					result, progress, values = read_region_add(command)
				case kind == .Read_Region_Remove:
					result, progress, values = read_region_remove(command)
				case:
					result, progress, values = igc_submit(command, kind)
				}
				if progress == .Sent {
					continue
				}
				if progress == .Full {
					waiting, has_waiting = command, true
				}
			}
			if has_waiting {
				break
			}
			complete(command.tag, result, values)
			changed += 1
		}
		if changed != 0 {
			system.wake_reader(&clients.completions)
		}
		if igc.tx_completed_ready(&igc_ctrl) || igc.rx_completed_ready(&igc_ctrl) {
			continue
		}
		if room() && !has_waiting {
			system.wait_records(&wait, &clients.commands)
		}
		system.wait_end(&wait)
	}
}
