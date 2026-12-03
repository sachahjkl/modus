#+build !freestanding
#+build !modus
package usb_hid

import "core:testing"
import "modus:contract/usb"

@(test)
hid_descriptor_classification_and_config_tree_matching :: proc(t: ^testing.T) {
	// Refusal cases first: wrong class, wrong subclass, unknown or none protocol.
	for bad in ([?][3]u8{
		{0x00, 0x00, 0x00},
		{0x08, 0x06, 0x50}, // Mass storage
		{HID_INTERFACE_CLASS, 0x00, 0x01}, // Non-boot HID subclass
		{HID_INTERFACE_CLASS, 0x02, 0x01}, // Reserved subclass
		{HID_INTERFACE_CLASS, HID_BOOT_SUBCLASS, 0x00}, // Protocol None
		{HID_INTERFACE_CLASS, HID_BOOT_SUBCLASS, 0x03}, // Unknown protocol
		{HID_INTERFACE_CLASS, HID_BOOT_SUBCLASS, 0xFF},
	}) {
		kind, ok := classify_interface_codes(bad[0], bad[1], bad[2])
		testing.expect(t, !ok && kind == .None)
	}

	// Valid Boot Keyboard and Boot Mouse interface classifications.
	kbd_kind, kbd_ok := classify_interface(usb.Interface_Descriptor{
		interface_class    = HID_INTERFACE_CLASS,
		interface_subclass = HID_BOOT_SUBCLASS,
		interface_protocol = u8(Boot_Protocol_Code.Keyboard),
	})
	testing.expect(t, kbd_ok && kbd_kind == .Boot_Keyboard)
	testing.expect_value(t, boot_report_length(kbd_kind), u16(8))

	mouse_kind, mouse_ok := classify_interface(usb.Interface_Descriptor{
		interface_class    = HID_INTERFACE_CLASS,
		interface_subclass = HID_BOOT_SUBCLASS,
		interface_protocol = u8(Boot_Protocol_Code.Mouse),
	})
	testing.expect(t, mouse_ok && mouse_kind == .Boot_Mouse)
	testing.expect_value(t, boot_report_length(mouse_kind), u16(4))
	testing.expect_value(t, boot_report_length(.None), u16(0))

	// Full Configuration Descriptor tree for a QEMU USB HID Boot Mouse.
	mouse_cfg := [?]u8{
		9, u8(usb.Descriptor_Type.Configuration), 34, 0, 1, 1, 0, 0xA0, 50,
		9, u8(usb.Descriptor_Type.Interface), 0, 0, 1, HID_INTERFACE_CLASS, HID_BOOT_SUBCLASS, u8(Boot_Protocol_Code.Mouse), 0,
		9, HID_CLASS_DESCRIPTOR_TYPE, 0x11, 0x01, 0x00, 1, 0x22, 52, 0,
		7, u8(usb.Descriptor_Type.Endpoint), 0x81, u8(usb.Transfer_Type.Interrupt), 4, 0, 10,
	}
	match, ref := find_boot_hid_interface(mouse_cfg[:])
	testing.expect_value(t, ref, Hid_Refusal.None)
	testing.expect_value(t, match.kind, Hid_Device_Kind.Boot_Mouse)
	testing.expect_value(t, match.configuration_value, u8(1))
	testing.expect_value(t, match.interface_number, u8(0))
	testing.expect(t, match.has_interrupt_in)
	testing.expect_value(t, match.interrupt_in.dci, u8(3))
	testing.expect_value(t, match.interrupt_in.max_packet_size, u16(4))
	testing.expect_value(t, match.interrupt_in.interval, u8(10))

	// Composite device: interface 0 is Mass Storage, interface 1 is Boot Keyboard on EP2 IN (DCI 5).
	composite_cfg := [?]u8{
		9, u8(usb.Descriptor_Type.Configuration), 57, 0, 2, 1, 0, 0x80, 50,
		9, u8(usb.Descriptor_Type.Interface), 0, 0, 1, 0x08, 0x06, 0x50, 0,
		7, u8(usb.Descriptor_Type.Endpoint), 0x81, u8(usb.Transfer_Type.Bulk), 64, 0, 0,
		9, u8(usb.Descriptor_Type.Interface), 1, 0, 1, HID_INTERFACE_CLASS, HID_BOOT_SUBCLASS, u8(Boot_Protocol_Code.Keyboard), 0,
		9, HID_CLASS_DESCRIPTOR_TYPE, 0x11, 0x01, 0x00, 1, 0x22, 63, 0,
		7, u8(usb.Descriptor_Type.Endpoint), 0x82, u8(usb.Transfer_Type.Interrupt), 8, 0, 8,
		// Trailing OUT endpoint on same interface must not overwrite Interrupt-IN match.
		7, u8(usb.Descriptor_Type.Endpoint), 0x02, u8(usb.Transfer_Type.Interrupt), 8, 0, 8,
	}
	comp_match, comp_ref := find_boot_hid_interface(composite_cfg[:])
	testing.expect_value(t, comp_ref, Hid_Refusal.None)
	testing.expect_value(t, comp_match.kind, Hid_Device_Kind.Boot_Keyboard)
	testing.expect_value(t, comp_match.interface_number, u8(1))
	testing.expect(t, comp_match.has_interrupt_in)
	testing.expect_value(t, comp_match.interrupt_in.dci, u8(5))

	// Refusals: truncated buffer, corrupt bLength = 0, non-HID configuration.
	_, trunc_ref := find_boot_hid_interface(mouse_cfg[:len(mouse_cfg) - 1])
	testing.expect_value(t, trunc_ref, Hid_Refusal.Bad_Descriptor)
	bad_len := mouse_cfg
	bad_len[9] = 0
	_, bad_len_ref := find_boot_hid_interface(bad_len[:])
	testing.expect_value(t, bad_len_ref, Hid_Refusal.Bad_Descriptor)

	non_hid_cfg := [?]u8{
		9, u8(usb.Descriptor_Type.Configuration), 18, 0, 1, 1, 0, 0x80, 50,
		9, u8(usb.Descriptor_Type.Interface), 0, 0, 0, 0x08, 0x06, 0x50, 0,
	}
	_, non_hid_ref := find_boot_hid_interface(non_hid_cfg[:])
	testing.expect_value(t, non_hid_ref, Hid_Refusal.Not_Hid_Boot_Device)

	// Setup packet helpers match USB HID 1.11 wire format.
	set_proto := setup_set_protocol(1, .Boot)
	testing.expect_value(t, set_proto.request_type, u8(0x21))
	testing.expect_value(t, set_proto.request, u8(Hid_Class_Request.Set_Protocol))
	testing.expect_value(t, set_proto.value, u16(0))
	testing.expect_value(t, set_proto.index, u16(1))
	testing.expect_value(t, set_proto.length, u16(0))

	set_idle := setup_set_idle(0, 0, 0)
	testing.expect_value(t, set_idle.request_type, u8(0x21))
	testing.expect_value(t, set_idle.request, u8(Hid_Class_Request.Set_Idle))
	testing.expect_value(t, set_idle.value, u16(0))

	get_rep := setup_get_report(0, .Input, 0, 4)
	testing.expect_value(t, get_rep.request_type, u8(0xA1))
	testing.expect_value(t, get_rep.request, u8(Hid_Class_Request.Get_Report))
	testing.expect_value(t, get_rep.value, u16(0x0100))
	testing.expect_value(t, get_rep.length, u16(4))
}

@(test)
boot_keyboard_parser_edges_rollover_and_diffing :: proc(t: ^testing.T) {
	state: Keyboard_State
	events: [MAX_KEYBOARD_EVENTS]Keyboard_Event

	// Refusal cases first: nil state, short reports (0, 1, 7 bytes), overlong report (9 bytes).
	_, nil_ref := keyboard_parse_report(nil, ([]u8{0, 0, 0, 0, 0, 0, 0, 0}), events[:])
	testing.expect_value(t, nil_ref, Hid_Refusal.Bad_State)

	empty_buf: [0]u8
	_, zero_ref := keyboard_parse_report(&state, empty_buf[:], events[:])
	testing.expect_value(t, zero_ref, Hid_Refusal.Short_Report)
	short_7 := [7]u8{0, 0, 0x04, 0, 0, 0, 0}
	_, short_ref := keyboard_parse_report(&state, short_7[:], events[:])
	testing.expect_value(t, short_ref, Hid_Refusal.Short_Report)
	over_9 := [9]u8{0, 0, 0x04, 0, 0, 0, 0, 0, 0}
	_, over_ref := keyboard_parse_report(&state, over_9[:], events[:])
	testing.expect_value(t, over_ref, Hid_Refusal.Overlong_Report)
	testing.expect_value(t, state.reports_parsed, u64(0))

	// Device error codes (POSTFail 0x02, ErrorUndefined 0x03) refused with zero state change.
	post_fail := [8]u8{0, 0, 0x02, 0x02, 0x02, 0x02, 0x02, 0x02}
	_, pf_ref := keyboard_parse_report(&state, post_fail[:], events[:])
	testing.expect_value(t, pf_ref, Hid_Refusal.Device_Error_Code)
	err_undef := [8]u8{0, 0, 0x03, 0, 0, 0, 0, 0}
	_, eu_ref := keyboard_parse_report(&state, err_undef[:], events[:])
	testing.expect_value(t, eu_ref, Hid_Refusal.Device_Error_Code)
	testing.expect_value(t, state.reports_parsed, u64(0))

	// Output buffer too small refuses without mutating state.
	press_shift_a := [8]u8{0x02, 0x00, 0x04, 0x00, 0x00, 0x00, 0x00, 0x00} // Left_Shift + 'a'
	_, small_ref := keyboard_parse_report(&state, press_shift_a[:], events[:1])
	testing.expect_value(t, small_ref, Hid_Refusal.Output_Too_Small)
	testing.expect_value(t, state.reports_parsed, u64(0))
	testing.expect_value(t, state.pressed_count, u8(0))
	testing.expect(t, state.modifiers == {})

	// Press Left_Shift + 'a' (with duplicate 0x04 slot to verify deduplication).
	dup_press := [8]u8{0x02, 0x00, 0x04, 0x04, 0x00, 0x00, 0x00, 0x00}
	n, ref := keyboard_parse_report(&state, dup_press[:], events[:])
	testing.expect_value(t, ref, Hid_Refusal.None)
	testing.expect_value(t, n, 2)
	testing.expect_value(t, events[0].kind, Keyboard_Event_Kind.Modifier)
	testing.expect_value(t, events[0].action, Key_Action.Pressed)
	testing.expect_value(t, events[0].modifier, Modifier_Bit.Left_Shift)
	testing.expect_value(t, events[0].keycode, u8(0xE1))
	testing.expect_value(t, events[1].kind, Keyboard_Event_Kind.Key)
	testing.expect_value(t, events[1].action, Key_Action.Pressed)
	testing.expect_value(t, events[1].keycode, u8(0x04))
	testing.expect_value(t, state.pressed_count, u8(1))

	// Phantom rollover report (0x01 in all 6 slots) must preserve previous state and emit 0 events.
	rollover := [8]u8{0x00, 0x00, 0x01, 0x01, 0x01, 0x01, 0x01, 0x01}
	rn, rref := keyboard_parse_report(&state, rollover[:], events[:])
	testing.expect_value(t, rref, Hid_Refusal.Rollover_Error)
	testing.expect_value(t, rn, 0)
	testing.expect_value(t, state.rollover_count, u64(1))
	testing.expect_value(t, state.pressed_count, u8(1))
	testing.expect_value(t, state.pressed_keys[0], u8(0x04))
	testing.expect(t, .Left_Shift in state.modifiers)

	// Hold 'a', release Left_Shift, press Right_Control and 'b' (0x05) and 'c' (0x06).
	step2 := [8]u8{0x10, 0x00, 0x04, 0x05, 0x06, 0x00, 0x00, 0x00}
	n2, ref2 := keyboard_parse_report(&state, step2[:], events[:])
	testing.expect_value(t, ref2, Hid_Refusal.None)
	testing.expect_value(t, n2, 4) // Left_Shift release, Right_Control press, 'b' press, 'c' press.
	testing.expect_value(t, events[0].kind, Keyboard_Event_Kind.Modifier)
	testing.expect_value(t, events[0].action, Key_Action.Released)
	testing.expect_value(t, events[0].modifier, Modifier_Bit.Left_Shift)
	testing.expect_value(t, events[1].kind, Keyboard_Event_Kind.Modifier)
	testing.expect_value(t, events[1].action, Key_Action.Pressed)
	testing.expect_value(t, events[1].modifier, Modifier_Bit.Right_Control)
	testing.expect_value(t, events[2].kind, Keyboard_Event_Kind.Key)
	testing.expect_value(t, events[2].action, Key_Action.Pressed)
	testing.expect_value(t, events[2].keycode, u8(0x05))
	testing.expect_value(t, events[3].kind, Keyboard_Event_Kind.Key)
	testing.expect_value(t, events[3].action, Key_Action.Pressed)
	testing.expect_value(t, events[3].keycode, u8(0x06))

	// Duplicate steady-state report emits 0 edge events.
	n_same, ref_same := keyboard_parse_report(&state, step2[:], events[:])
	testing.expect_value(t, ref_same, Hid_Refusal.None)
	testing.expect_value(t, n_same, 0)

	// Release everything.
	all_up := [8]u8{0, 0, 0, 0, 0, 0, 0, 0}
	n3, ref3 := keyboard_parse_report(&state, all_up[:], events[:])
	testing.expect_value(t, ref3, Hid_Refusal.None)
	testing.expect_value(t, n3, 4) // Right_Control release + 'a', 'b', 'c' releases.
	testing.expect_value(t, state.pressed_count, u8(0))
	testing.expect(t, state.modifiers == {})
	testing.expect_value(t, state.reports_parsed, u64(4))

	keyboard_reset(&state)
	testing.expect_value(t, state.reports_parsed, u64(0))
}

@(test)
boot_mouse_parser_edges_buttons_motion_and_wheel :: proc(t: ^testing.T) {
	state: Mouse_State
	events: [MAX_MOUSE_EVENTS]Mouse_Event

	// Refusal cases first: nil state, short (0, 2 bytes), overlong (5 bytes).
	_, nil_ref := mouse_parse_report(nil, ([]u8{0, 0, 0}), events[:])
	testing.expect_value(t, nil_ref, Hid_Refusal.Bad_State)

	short_2 := [2]u8{0x01, 0x05}
	_, s_ref := mouse_parse_report(&state, short_2[:], events[:])
	testing.expect_value(t, s_ref, Hid_Refusal.Short_Report)
	over_5 := [5]u8{0x01, 0x05, 0x05, 0x01, 0x00}
	_, o_ref := mouse_parse_report(&state, over_5[:], events[:])
	testing.expect_value(t, o_ref, Hid_Refusal.Overlong_Report)
	testing.expect_value(t, state.reports_parsed, u64(0))

	// Output too small refuses without mutating state.
	combo := [4]u8{0x03, 0x0A, 0xF6, 0x01} // Left+Right pressed, dx=+10, dy=-10, wheel=+1 -> 4 events.
	_, small_ref := mouse_parse_report(&state, combo[:], events[:3])
	testing.expect_value(t, small_ref, Hid_Refusal.Output_Too_Small)
	testing.expect_value(t, state.reports_parsed, u64(0))
	testing.expect(t, state.buttons == {})
	testing.expect_value(t, state.total_dx, i64(0))

	// Parse 4-byte mouse report with Left+Right press, signed dx=+10, dy=-10, wheel=+1.
	n, ref := mouse_parse_report(&state, combo[:], events[:])
	testing.expect_value(t, ref, Hid_Refusal.None)
	testing.expect_value(t, n, 4)
	testing.expect_value(t, events[0].kind, Mouse_Event_Kind.Button)
	testing.expect_value(t, events[0].action, Key_Action.Pressed)
	testing.expect_value(t, events[0].button, Mouse_Button.Left)
	testing.expect_value(t, events[1].kind, Mouse_Event_Kind.Button)
	testing.expect_value(t, events[1].action, Key_Action.Pressed)
	testing.expect_value(t, events[1].button, Mouse_Button.Right)
	testing.expect_value(t, events[2].kind, Mouse_Event_Kind.Motion)
	testing.expect_value(t, events[2].dx, i8(10))
	testing.expect_value(t, events[2].dy, i8(-10))
	testing.expect_value(t, events[3].kind, Mouse_Event_Kind.Wheel)
	testing.expect_value(t, events[3].wheel, i8(1))

	// Parse 3-byte boot mouse report (no wheel byte) releasing Right, pressing Middle, extreme negative dx=-128, dy=+127.
	step3 := [3]u8{0x05, 0x80, 0x7F}
	n2, ref2 := mouse_parse_report(&state, step3[:], events[:])
	testing.expect_value(t, ref2, Hid_Refusal.None)
	testing.expect_value(t, n2, 3) // Right released, Middle pressed, Motion (-128, +127).
	testing.expect_value(t, events[0].action, Key_Action.Released)
	testing.expect_value(t, events[0].button, Mouse_Button.Right)
	testing.expect_value(t, events[1].action, Key_Action.Pressed)
	testing.expect_value(t, events[1].button, Mouse_Button.Middle)
	testing.expect_value(t, events[2].kind, Mouse_Event_Kind.Motion)
	testing.expect_value(t, events[2].dx, i8(-128))
	testing.expect_value(t, events[2].dy, i8(127))
	testing.expect_value(t, state.total_dx, i64(-118))
	testing.expect_value(t, state.total_dy, i64(117))
	testing.expect_value(t, state.total_wheel, i64(1))

	// Idle report with no button changes and zero motion emits 0 events.
	idle := [4]u8{0x05, 0x00, 0x00, 0x00}
	n3, ref3 := mouse_parse_report(&state, idle[:], events[:])
	testing.expect_value(t, ref3, Hid_Refusal.None)
	testing.expect_value(t, n3, 0)
	testing.expect_value(t, state.reports_parsed, u64(3))

	// Scroll down (-3) with zero motion and unchanged buttons emits 1 wheel event.
	scroll_down := [4]u8{0x05, 0x00, 0x00, 0xFD}
	n4, ref4 := mouse_parse_report(&state, scroll_down[:], events[:])
	testing.expect_value(t, ref4, Hid_Refusal.None)
	testing.expect_value(t, n4, 1)
	testing.expect_value(t, events[0].kind, Mouse_Event_Kind.Wheel)
	testing.expect_value(t, events[0].wheel, i8(-3))
	testing.expect_value(t, state.total_wheel, i64(-2))

	mouse_reset(&state)
	testing.expect_value(t, state.reports_parsed, u64(0))
	testing.expect_value(t, state.total_dx, i64(0))
}
