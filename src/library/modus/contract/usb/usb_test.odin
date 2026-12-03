#+build !freestanding
#+build !modus
package usb

import "core:testing"

@(test)
usb_descriptors_and_endpoint_grant_isolation :: proc(t: ^testing.T) {
	// Refuse unknown ring command words and unknown speeds.
	for bad_cmd in ([?]u32{0, u32(max(Ring_Command)) + 1, max(u32)}) {
		_, ok := ring_command_from_word(bad_cmd)
		testing.expect(t, !ok)
	}
	for bad_speed in ([?]u8{0, u8(max(Speed)) + 1, 255}) {
		_, ok := speed_from_psiv(bad_speed)
		testing.expect(t, !ok)
	}

	// Valid USB HID keyboard device descriptor.
	raw_dev := [DEVICE_DESCRIPTOR_BYTES]u8 {
		18, u8(Descriptor_Type.Device),
		0x00, 0x02, // bcdUSB 2.00
		0x00, 0x00, 0x00, // class defined at interface level
		64, // bMaxPacketSize0
		0x27, 0x06, // QEMU USB Keyboard vendor 0x0627
		0x01, 0x00, // product 0x0001
		0x00, 0x01, // bcdDevice
		1, 2, 3, 1,
	}
	desc, ref := parse_device_descriptor(raw_dev[:])
	testing.expect_value(t, ref, Usb_Refusal.None)
	testing.expect_value(t, desc.vendor_id, u16(0x0627))
	testing.expect_value(t, desc.product_id, u16(0x0001))
	testing.expect_value(t, desc.max_packet_size_0, u8(64))

	// Truncated, wrong type, and invalid bMaxPacketSize0 refused.
	_, ref = parse_device_descriptor(raw_dev[:DEVICE_DESCRIPTOR_BYTES - 1])
	testing.expect_value(t, ref, Usb_Refusal.Bad_Descriptor)
	bad_dev := raw_dev
	bad_dev[7] = 7 // Invalid max packet size.
	_, ref = parse_device_descriptor(bad_dev[:])
	testing.expect_value(t, ref, Usb_Refusal.Bad_Descriptor)

	// Endpoint descriptor (EP1 IN Interrupt, 8 bytes -> DCI 3).
	raw_ep := [ENDPOINT_DESCRIPTOR_BYTES]u8 {
		7, u8(Descriptor_Type.Endpoint),
		0x81, // EP1 IN
		u8(Transfer_Type.Interrupt),
		8, 0, // max packet size 8
		10,
	}
	ep, ep_ref := parse_endpoint_descriptor(raw_ep[:])
	testing.expect_value(t, ep_ref, Usb_Refusal.None)
	testing.expect_value(t, ep.dci, u8(3))
	testing.expect_value(t, ep.direction, Direction.In)
	testing.expect_value(t, ep.transfer_type, Transfer_Type.Interrupt)

	// Mint isolated grant for device slot 2 (allows EP0 DCI 1 and EP1 IN DCI 3 only).
	dev := Enumerated_Device {
		active       = true,
		slot_id      = 2,
		port_id      = 1,
		speed        = .Full,
		descriptor   = desc,
		endpoints    = {0 = ep},
		endpoint_cnt = 1,
	}
	table: Endpoint_Grant_Table
	grant, mint_ref := endpoint_grant_mint(&table, &dev)
	testing.expect_value(t, mint_ref, Usb_Refusal.None)
	testing.expect(t, grant.token != 0)

	// Allowed: own slot, EP0 (DCI 1) and EP1 IN (DCI 3).
	testing.expect_value(t, endpoint_access_allowed(&grant, grant.token, 2, 1, 18), Usb_Refusal.None)
	testing.expect_value(t, endpoint_access_allowed(&grant, grant.token, 2, 3, 8), Usb_Refusal.None)

	// Refused: cross-device slot access (slot 1 or 3), ungranted endpoint (DCI 2, DCI 5),
	// wrong token, oversized transfer.
	testing.expect_value(t, endpoint_access_allowed(&grant, grant.token, 1, 1, 8), Usb_Refusal.Slot_Mismatch)
	testing.expect_value(t, endpoint_access_allowed(&grant, grant.token, 3, 1, 8), Usb_Refusal.Slot_Mismatch)
	testing.expect_value(t, endpoint_access_allowed(&grant, grant.token, 2, 2, 8), Usb_Refusal.Endpoint_Not_Granted)
	testing.expect_value(t, endpoint_access_allowed(&grant, grant.token, 2, 5, 8), Usb_Refusal.Endpoint_Not_Granted)
	testing.expect_value(t, endpoint_access_allowed(&grant, grant.token + 1, 2, 1, 8), Usb_Refusal.Invalid_Token)
	testing.expect_value(t, endpoint_access_allowed(&grant, grant.token, 2, 1, MAX_CONTROL_TRANSFER_BYTES + 1), Usb_Refusal.Transfer_Too_Large)

	// Live revocation removes grant immediately.
	testing.expect(t, endpoint_grant_revoke(&table, grant.token))
	_, found := endpoint_grant_find(&table, grant.token)
	testing.expect(t, !found && table.count == 0)

	// Configuration tree parsing (Configuration + HID Boot Mouse Interface + HID class desc + EP1 IN).
	raw_cfg := [?]u8{
		// Configuration Descriptor (9 bytes, total 34 bytes).
		9, u8(Descriptor_Type.Configuration), 34, 0, 1, 1, 0, 0xA0, 50,
		// Interface Descriptor (9 bytes, HID Boot Mouse 0x03:0x01:0x02).
		9, u8(Descriptor_Type.Interface), 0, 0, 1, 0x03, 0x01, 0x02, 0,
		// HID Class Descriptor (9 bytes, type 0x21 — skipped by generic parser).
		9, 0x21, 0x11, 0x01, 0x00, 1, 0x22, 52, 0,
		// Endpoint Descriptor (7 bytes, EP1 IN Interrupt, MPS 4, interval 10).
		7, u8(Descriptor_Type.Endpoint), 0x81, u8(Transfer_Type.Interrupt), 4, 0, 10,
	}
	endpoints: [MAX_ENDPOINTS_PER_DEVICE]Endpoint_Descriptor
	cfg, iface, has_iface, ep_cnt, cfg_ref := parse_configuration_tree(raw_cfg[:], &endpoints)
	testing.expect_value(t, cfg_ref, Usb_Refusal.None)
	testing.expect_value(t, cfg.configuration_value, u8(1))
	testing.expect(t, has_iface)
	testing.expect_value(t, iface.interface_class, u8(0x03))
	testing.expect_value(t, iface.interface_subclass, u8(0x01))
	testing.expect_value(t, iface.interface_protocol, u8(0x02))
	testing.expect_value(t, ep_cnt, u8(1))
	testing.expect_value(t, endpoints[0].dci, u8(3))
	testing.expect_value(t, endpoints[0].max_packet_size, u16(4))

	// Truncated/corrupt configuration descriptor refused.
	_, _, _, _, bad_cfg_ref := parse_configuration_tree(raw_cfg[:8], &endpoints)
	testing.expect_value(t, bad_cfg_ref, Usb_Refusal.Bad_Descriptor)
	bad_len_cfg := raw_cfg
	bad_len_cfg[9] = 0 // Zero bLength on interface descriptor must refuse without looping.
	_, _, _, _, zero_len_ref := parse_configuration_tree(bad_len_cfg[:], &endpoints)
	testing.expect_value(t, zero_len_ref, Usb_Refusal.Bad_Descriptor)

	// Inline payload pack/unpack round-trip and clamping.
	src := [?]u8{0x01, 0xFE, 0x03, 0xFF, 0x11, 0x22, 0x33, 0x44, 0x55}
	packed := payload_pack(src[:], u32(len(src)))
	out: [INLINE_TRANSFER_BYTES]u8
	got_total, got_inline := payload_unpack(packed, &out)
	testing.expect_value(t, got_total, u32(len(src)))
	testing.expect_value(t, got_inline, len(src))
	for b, i in src {
		testing.expect_value(t, out[i], b)
	}
}
