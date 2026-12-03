// Least-privilege user-space USB HID boot-protocol class device service
// (src/md/features/device_services.md).
//
// Consumes ONLY a modus:contract/usb ring handle (and optional read-only host
// controller process handle) with zero PCI, zero MMIO, zero interrupts, and
// zero IOMMU access. Binds one enumerated USB HID boot keyboard or mouse via
// an isolated per-USB-device Device_Endpoint_Grant token, configures Boot
// Protocol, reads reports through EP0 GET_REPORT and Interrupt-IN polling,
// decodes them with driver:usb_hid, and emits structured input facts.
package usb_hid_service

import "driver:usb_hid"
import "modus:contract/call_outcome"
import op "modus:contract/operation"
import "modus:contract/ring"
import "modus:contract/usb"
import "modus:system"

// Plan value: calm 50 Hz idle polling cadence for non-blocking Interrupt-IN reads.
POLL_INTERVAL_MILLISECONDS :: u64(20)

// Package-level zero-initialized state (never lives on the thread stack).
usb_ring: ring.Ring
usb_service_process: system.Handle
usb_tag: u32
keyboard_state: usb_hid.Keyboard_State
mouse_state: usb_hid.Mouse_State

@(private = "file")
fail :: proc "contextless" (text: string) -> ! {
	system.log_fact(.Error, Service_Failed{failure = failure_field(text)})
	system.stop(.Failed)
}

@(private = "file")
usb_service_state :: proc "contextless" () -> op.Process_State {
	if usb_service_process == 0 {
		return .Ready
	}
	state, _, _ := system.process_state(usb_service_process)
	return state
}

// usb_call sends one modus:contract/usb ring command and waits up to
// system.ANSWER_BOUND_MILLISECONDS (ending immediately if usb_xhci stops).
@(private = "file")
@(require_results)
usb_call :: proc "contextless" (cmd: usb.Ring_Command, values: [7]u64 = {}) -> (reply: ring.Record, ok: bool) {
	usb_tag += 1
	if usb_tag == 0 {
		usb_tag = 1
	}
	tag := usb_tag
	if !system.send(&usb_ring.commands, ring.Record{kind = u32(cmd), tag = tag, values = values}) {
		return {}, false
	}
	deadline := system.answer_deadline(system.time())
	for {
		wait := system.wait_begin()
		state := usb_service_state()
		if record, got := system.receive(&usb_ring.completions); got {
			if record.tag == tag {
				return record, record.kind == u32(call_outcome.Call_Outcome.Succeeded)
			}
			continue
		}
		if system.answer_wait_of(system.time(), deadline, state) != .Waits {
			return {}, false
		}
		system.wait_records(&wait, &usb_ring.completions)
		system.wait_end(&wait, deadline)
	}
}

@(private = "file")
@(require_results)
usb_control :: proc "contextless" (
	token: u64,
	slot_id: u8,
	setup: usb.Setup_Packet,
) -> (reply: ring.Record, ok: bool) {
	return usb_call(.Control_Transfer, {
		0 = token,
		1 = u64(slot_id),
		2 = usb.setup_packet_to_u64(setup),
	})
}

@(private = "file")
decode_and_log_report :: proc "contextless" (kind: usb_hid.Hid_Device_Kind, raw: []u8) -> int {
	switch kind {
	case .None:
		return 0
	case .Boot_Keyboard:
		events: [usb_hid.MAX_KEYBOARD_EVENTS]usb_hid.Keyboard_Event
		n, ref := usb_hid.keyboard_parse_report(&keyboard_state, raw, events[:])
		if ref != .None {
			return 0
		}
		for i in 0 ..< n {
			ev := events[i]
			system.log_fact(.Info, Keyboard_Event_Fact{
				keycode = u64(ev.keycode),
				action  = action_field(ev.action),
			})
		}
		return n
	case .Boot_Mouse:
		events: [usb_hid.MAX_MOUSE_EVENTS]usb_hid.Mouse_Event
		n, ref := usb_hid.mouse_parse_report(&mouse_state, raw, events[:])
		if ref != .None {
			return 0
		}
		for i in 0 ..< n {
			ev := events[i]
			switch ev.kind {
			case .None:
			case .Button:
				system.log_fact(.Info, Mouse_Button_Fact{
					button = u64(ev.button),
					action = action_field(ev.action),
				})
			case .Motion:
				system.log_fact(.Info, Mouse_Motion_Fact{
					dx = i64(ev.dx),
					dy = i64(ev.dy),
				})
			case .Wheel:
				system.log_fact(.Info, Mouse_Wheel_Fact{
					wheel = i64(ev.wheel),
				})
			}
		}
		return n
	}
	return 0
}

@(private = "file")
wait_for_host_stop :: proc "contextless" () -> ! {
	for {
		if system.answer_wait_of(system.time(), system.WAIT_FOREVER, usb_service_state()) == .Stopped {
			system.log_fact(.Info, Service_Stopped_Host{})
			system.stop(.Done)
		}
		wait := system.wait_begin()
		next := system.time() + POLL_INTERVAL_MILLISECONDS * 5
		system.wait_end(&wait, next)
	}
}

@(export, link_name = "entry")
entry :: proc "c" (ctx: ^system.Context) -> ! {
	if ctx == nil {
		fail("missing context")
	}
	ring_handle := ctx.handles[usb.GRANT_RING]
	if ring_handle == 0 {
		fail("missing USB class ring handle")
	}
	ring_status: call_outcome.Call_Outcome
	if usb_ring, ring_status = system.ring_open(ring_handle); ring_status != .Succeeded {
		fail("cannot open USB class ring")
	}
	usb_service_process = ctx.handles[usb.GRANT_SERVICE]

	info_reply, info_ok := usb_call(.Controller_Info)
	if !info_ok {
		fail("USB host controller did not answer Controller_Info")
	}
	device_count := info_reply.values[3]

	// Locate the first enumerated USB HID Boot Protocol keyboard or mouse.
	found_kind: usb_hid.Hid_Device_Kind
	found_port: u8
	found_vendor: u16
	found_product: u16
	found_iface_number: u8
	found_config_value: u8
	found_intr_dci: u8
	found_intr_mps: u16
	found_intr_interval: u8

	for idx in u64(0) ..< device_count {
		dev_reply, dev_ok := usb_call(.List_Device, {0 = idx})
		if !dev_ok {
			continue
		}
		iface_class := u8((dev_reply.values[4] >> 24) & 0xFF)
		iface_subclass := u8((dev_reply.values[4] >> 32) & 0xFF)
		iface_protocol := u8((dev_reply.values[4] >> 40) & 0xFF)
		kind, is_hid := usb_hid.classify_interface_codes(iface_class, iface_subclass, iface_protocol)
		if !is_hid {
			continue
		}
		found_kind = kind
		found_port = u8(dev_reply.values[1] & 0xFF)
		found_vendor = u16(dev_reply.values[3] & 0xFFFF)
		found_product = u16((dev_reply.values[3] >> 16) & 0xFFFF)
		found_iface_number = u8((dev_reply.values[4] >> 48) & 0xFF)
		found_config_value = u8((dev_reply.values[4] >> 56) & 0xFF)
		found_intr_dci = u8((dev_reply.values[5] >> 16) & 0xFF)
		found_intr_mps = u16((dev_reply.values[5] >> 24) & 0xFFFF)
		found_intr_interval = u8((dev_reply.values[5] >> 40) & 0xFF)
		break
	}

	if found_kind == .None {
		system.log_fact(.Info, No_Hid_Device{devices = device_count})
		system.ready()
		wait_for_host_stop()
	}

	// Mint an isolated per-USB-device endpoint grant token for this single device.
	grant_reply, grant_ok := usb_call(.Open_Device_Grant, {0 = u64(found_port)})
	if !grant_ok {
		fail("cannot open isolated USB device endpoint grant")
	}
	token := grant_reply.values[0]
	slot_id := u8(grant_reply.values[1] & 0xFF)
	allowed_dci_mask := u32(grant_reply.values[3] & 0xFFFF_FFFF)

	system.log_fact(.Info, Device_Bound{
		kind    = kind_field(found_kind),
		port    = u64(found_port),
		slot    = u64(slot_id),
		token   = token,
		vendor  = u64(found_vendor),
		product = u64(found_product),
		dci     = u64(found_intr_dci),
	})

	// Configure the USB HID device strictly through its isolated endpoint grant token.
	if found_config_value != 0 {
		_, _ = usb_control(token, slot_id, usb.setup_set_configuration(found_config_value))
	}
	_, _ = usb_control(token, slot_id, usb_hid.setup_set_protocol(found_iface_number, .Boot))
	_, _ = usb_control(token, slot_id, usb_hid.setup_set_idle(found_iface_number, 0, 0))

	// Configure the granted Interrupt-IN endpoint when present in allowed_dci_mask.
	intr_configured := false
	if found_intr_dci >= 3 && found_intr_mps > 0 {
		if bit, bit_ok := usb.dci_bit(found_intr_dci); bit_ok && (allowed_dci_mask & bit) != 0 {
			_, cfg_ok := usb_call(.Configure_Interrupt_In, {
				0 = token,
				1 = u64(slot_id),
				2 = u64(found_intr_dci),
				3 = u64(found_intr_mps),
				4 = u64(found_intr_interval),
			})
			intr_configured = cfg_ok
		}
	}

	// Read and decode one initial boot report over EP0 GET_REPORT.
	report_len := usb_hid.boot_report_length(found_kind)
	if rep_reply, rep_ok := usb_control(token, slot_id, usb_hid.setup_get_report(found_iface_number, .Input, 0, report_len)); rep_ok {
		buf: [usb.INLINE_TRANSFER_BYTES]u8
		_, inline_count := usb.payload_unpack(rep_reply.values, &buf)
		decoded := 0
		if inline_count > 0 {
			decoded = decode_and_log_report(found_kind, buf[:inline_count])
		}
		system.log_fact(.Info, Initial_Report{
			bytes        = u64(inline_count),
			events       = u64(decoded),
			interrupt_in = intr_configured ? 1 : 0,
		})
	}

	system.ready()

	// Calm non-blocking polling loop over the granted Interrupt-IN endpoint.
	for {
		if system.answer_wait_of(system.time(), system.WAIT_FOREVER, usb_service_state()) == .Stopped {
			system.log_fact(.Info, Service_Stopped_Host{})
			system.stop(.Done)
		}
		if intr_configured {
			poll_reply, poll_ok := usb_call(.Interrupt_In_Poll, {
				0 = token,
				1 = u64(slot_id),
				2 = u64(found_intr_dci),
			})
			if poll_ok && poll_reply.values[0] > 0 {
				buf: [usb.INLINE_TRANSFER_BYTES]u8
				_, inline_count := usb.payload_unpack(poll_reply.values, &buf)
				if inline_count > 0 {
					_ = decode_and_log_report(found_kind, buf[:inline_count])
				}
			}
		}
		wait := system.wait_begin()
		next := system.time() + POLL_INTERVAL_MILLISECONDS
		system.wait_end(&wait, next)
	}
}
