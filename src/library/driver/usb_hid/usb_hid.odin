// Pure freestanding USB HID 1.11 Boot Protocol parser and state machine
// (src/md/features/device_services.md).
//
// Parses USB HID Boot Protocol Keyboard reports (8 bytes: modifier bitmask +
// reserved byte + 6 simultaneous keycode slots, phantom rollover detection,
// press/release edge diffing), Boot Protocol Mouse reports (3 or 4 bytes:
// button bitmask + signed dx/dy + optional signed scroll wheel), and USB
// Configuration/Interface descriptors identifying boot HID keyboards and mice.
//
// Zero heap allocations, zero kernel operations.
package usb_hid

import "modus:contract/enum_word"
import "modus:contract/usb"

// Format property: USB HID 1.11 interface class, boot subclass, and class
// descriptor type wire values.
HID_INTERFACE_CLASS :: u8(0x03)
HID_BOOT_SUBCLASS :: u8(0x01)
HID_CLASS_DESCRIPTOR_TYPE :: u8(0x21)

// Format property: USB HID Boot Protocol report wire sizes (HID 1.11 Appendix B).
BOOT_KEYBOARD_REPORT_BYTES :: 8
BOOT_KEYBOARD_KEY_SLOTS :: 6
BOOT_MOUSE_REPORT_MIN_BYTES :: 3
BOOT_MOUSE_REPORT_WHEEL_BYTES :: 4

// Format property: first HID Usage Page 0x07 modifier keycode (Left Control = 0xE0).
MODIFIER_KEYCODE_BASE :: u8(0xE0)

// Computed: upper bound on edge events emitted from one 8-byte boot keyboard
// report (up to 8 modifier transitions + 6 key releases + 6 key presses).
MAX_KEYBOARD_EVENTS :: 20

// Computed: upper bound on edge events emitted from one 4-byte boot mouse
// report (up to 8 button transitions + 1 motion delta + 1 scroll wheel delta).
MAX_MOUSE_EVENTS :: 10

// Closed set of USB HID Boot Interface protocol codes (HID 1.11 section 4.3).
Boot_Protocol_Code :: enum u8 {
	None     = 0,
	Keyboard = 1,
	Mouse    = 2,
}

// Closed set of classified USB HID Boot devices.
Hid_Device_Kind :: enum u8 {
	None          = 0,
	Boot_Keyboard = 1,
	Boot_Mouse    = 2,
}

// Closed set of USB HID protocol modes accepted by SET_PROTOCOL (HID 1.11 section 7.2.6).
Hid_Protocol_Mode :: enum u8 {
	Boot   = 0,
	Report = 1,
}

// Closed set of USB HID class-specific bRequest values (HID 1.11 section 7.2).
Hid_Class_Request :: enum u8 {
	None         = 0x00,
	Get_Report   = 0x01,
	Get_Idle     = 0x02,
	Get_Protocol = 0x03,
	Set_Report   = 0x09,
	Set_Idle     = 0x0A,
	Set_Protocol = 0x0B,
}

// Closed set of USB HID report types carried in GET_REPORT / SET_REPORT wValue high byte.
Hid_Report_Type :: enum u8 {
	None    = 0,
	Input   = 1,
	Output  = 2,
	Feature = 3,
}

// Closed set of reserved HID Usage Page 0x07 special status keycodes (0x00..0x03).
Special_Keycode :: enum u8 {
	None            = 0x00,
	Error_Rollover  = 0x01,
	Post_Fail       = 0x02,
	Error_Undefined = 0x03,
}

// Closed set of refusals returned by USB HID classification and report parsing.
Hid_Refusal :: enum u8 {
	None                = 0,
	Not_Hid_Boot_Device = 1,
	Bad_Descriptor      = 2,
	Short_Report        = 3,
	Overlong_Report     = 4,
	Rollover_Error      = 5,
	Device_Error_Code   = 6,
	Output_Too_Small    = 7,
	Bad_State           = 8,
}

// Closed set of boot keyboard modifier bits in report byte 0 (HID 1.11 Appendix B.1).
Modifier_Bit :: enum u8 {
	Left_Control  = 0,
	Left_Shift    = 1,
	Left_Alt      = 2,
	Left_Gui      = 3,
	Right_Control = 4,
	Right_Shift   = 5,
	Right_Alt     = 6,
	Right_Gui     = 7,
}

Modifiers :: bit_set[Modifier_Bit; u8]

// Closed set of boot mouse button bits in report byte 0 (HID 1.11 Appendix B.2).
Mouse_Button :: enum u8 {
	Left     = 0,
	Right    = 1,
	Middle   = 2,
	Side     = 3,
	Extra    = 4,
	Button_6 = 5,
	Button_7 = 6,
	Button_8 = 7,
}

Mouse_Buttons :: bit_set[Mouse_Button; u8]

// Closed set of press/release transitions for keys, modifiers, and buttons.
Key_Action :: enum u8 {
	None    = 0,
	Pressed = 1,
	Released = 2,
}

// Closed set of boot keyboard edge event kinds.
Keyboard_Event_Kind :: enum u8 {
	None     = 0,
	Key      = 1,
	Modifier = 2,
}

// One decoded edge event emitted by keyboard_parse_report.
Keyboard_Event :: struct {
	kind:     Keyboard_Event_Kind,
	action:   Key_Action,
	keycode:  u8,
	modifier: Modifier_Bit,
}

// Closed set of boot mouse event kinds.
Mouse_Event_Kind :: enum u8 {
	None   = 0,
	Button = 1,
	Motion = 2,
	Wheel  = 3,
}

// One decoded event emitted by mouse_parse_report.
Mouse_Event :: struct {
	kind:   Mouse_Event_Kind,
	action: Key_Action,
	button: Mouse_Button,
	dx:     i8,
	dy:     i8,
	wheel:  i8,
}

// Result of matching a Boot HID interface and its Interrupt-IN endpoint inside
// a raw USB Configuration Descriptor tree.
Boot_Hid_Match :: struct {
	kind:                Hid_Device_Kind,
	configuration_value: u8,
	interface_number:    u8,
	has_interrupt_in:    bool,
	interrupt_in:        usb.Endpoint_Descriptor,
}

// Pure zero-initialized state machine for USB HID Boot Protocol Keyboard reports.
Keyboard_State :: struct {
	modifiers:      Modifiers,
	pressed_keys:   [BOOT_KEYBOARD_KEY_SLOTS]u8,
	pressed_count:  u8,
	reports_parsed: u64,
	rollover_count: u64,
}

// Pure zero-initialized state machine for USB HID Boot Protocol Mouse reports.
Mouse_State :: struct {
	buttons:        Mouse_Buttons,
	total_dx:       i64,
	total_dy:       i64,
	total_wheel:    i64,
	reports_parsed: u64,
}

// classify_interface_codes classifies raw USB interface class/subclass/protocol
// bytes at the border, returning .Boot_Keyboard or .Boot_Mouse only for HID
// Boot Interface descriptors (class 0x03, subclass 0x01, protocol 0x01 or 0x02).
@(require_results)
classify_interface_codes :: proc "contextless" (
	interface_class: u8,
	interface_subclass: u8,
	interface_protocol: u8,
) -> (kind: Hid_Device_Kind, ok: bool) {
	if interface_class != HID_INTERFACE_CLASS || interface_subclass != HID_BOOT_SUBCLASS {
		return .None, false
	}
	proto, proto_ok := enum_word.member_of_word(Boot_Protocol_Code, u64(interface_protocol))
	if !proto_ok {
		return .None, false
	}
	switch proto {
	case .None:
		return .None, false
	case .Keyboard:
		return .Boot_Keyboard, true
	case .Mouse:
		return .Boot_Mouse, true
	}
	return .None, false
}

// classify_interface classifies a parsed USB Interface Descriptor.
@(require_results)
classify_interface :: proc "contextless" (iface: usb.Interface_Descriptor) -> (kind: Hid_Device_Kind, ok: bool) {
	return classify_interface_codes(iface.interface_class, iface.interface_subclass, iface.interface_protocol)
}

// boot_report_length returns the expected boot protocol report length in bytes
// for kind (8 for Boot_Keyboard, 4 for Boot_Mouse, 0 for None).
@(require_results)
boot_report_length :: proc "contextless" (kind: Hid_Device_Kind) -> u16 {
	switch kind {
	case .None:
		return 0
	case .Boot_Keyboard:
		return BOOT_KEYBOARD_REPORT_BYTES
	case .Boot_Mouse:
		return BOOT_MOUSE_REPORT_WHEEL_BYTES
	}
	return 0
}

// find_boot_hid_interface walks a raw USB Configuration Descriptor tree and
// locates the first HID Boot Interface (keyboard or mouse) together with its
// Interrupt-IN endpoint descriptor, refusing truncated or corrupt descriptors.
@(require_results)
find_boot_hid_interface :: proc "contextless" (config_raw: []u8) -> (match: Boot_Hid_Match, refusal: Hid_Refusal) {
	cfg, cfg_ref := usb.parse_configuration_descriptor(config_raw)
	if cfg_ref != .None {
		return {}, .Bad_Descriptor
	}
	if int(cfg.total_length) > len(config_raw) {
		return {}, .Bad_Descriptor
	}
	limit := int(cfg.total_length)
	offset := int(config_raw[0])
	if offset > limit {
		return {}, .Bad_Descriptor
	}
	in_matched_iface := false
	found := false
	for offset < limit {
		if offset + 2 > limit {
			return {}, .Bad_Descriptor
		}
		desc_len := int(config_raw[offset])
		desc_type := config_raw[offset + 1]
		if desc_len < 2 || offset + desc_len > limit {
			return {}, .Bad_Descriptor
		}
		sub := config_raw[offset : offset + desc_len]
		if desc_type == u8(usb.Descriptor_Type.Interface) {
			iface, iface_ref := usb.parse_interface_descriptor(sub)
			if iface_ref != .None {
				return {}, .Bad_Descriptor
			}
			if !found {
				if kind, is_boot := classify_interface(iface); is_boot {
					match = {
						kind                = kind,
						configuration_value = cfg.configuration_value,
						interface_number    = iface.interface_number,
					}
					found = true
					in_matched_iface = true
				} else {
					in_matched_iface = false
				}
			} else {
				in_matched_iface = false
			}
		} else if desc_type == u8(usb.Descriptor_Type.Endpoint) {
			ep, ep_ref := usb.parse_endpoint_descriptor(sub)
			if ep_ref != .None {
				return {}, .Bad_Descriptor
			}
			if in_matched_iface && !match.has_interrupt_in && ep.direction == .In && ep.transfer_type == .Interrupt {
				match.interrupt_in = ep
				match.has_interrupt_in = true
			}
		}
		offset += desc_len
	}
	if !found {
		return {}, .Not_Hid_Boot_Device
	}
	return match, .None
}

// setup_set_protocol builds a class-specific OUT SET_PROTOCOL Setup_Packet
// selecting Boot or Report protocol on interface_number.
@(require_results)
setup_set_protocol :: proc "contextless" (interface_number: u8, mode: Hid_Protocol_Mode) -> usb.Setup_Packet {
	return {
		request_type = 0x21, // Host-to-device, Class, Interface.
		request      = u8(Hid_Class_Request.Set_Protocol),
		value        = u16(mode),
		index        = u16(interface_number),
		length       = 0,
	}
}

// setup_set_idle builds a class-specific OUT SET_IDLE Setup_Packet.
// duration_4ms == 0 instructs the device to report only on input change.
@(require_results)
setup_set_idle :: proc "contextless" (interface_number: u8, duration_4ms: u8 = 0, report_id: u8 = 0) -> usb.Setup_Packet {
	return {
		request_type = 0x21,
		request      = u8(Hid_Class_Request.Set_Idle),
		value        = (u16(duration_4ms) << 8) | u16(report_id),
		index        = u16(interface_number),
		length       = 0,
	}
}

// setup_get_report builds a class-specific IN GET_REPORT Setup_Packet to fetch
// one report over EP0 (required of every HID Boot Protocol device).
@(require_results)
setup_get_report :: proc "contextless" (
	interface_number: u8,
	report_type: Hid_Report_Type,
	report_id: u8,
	byte_length: u16,
) -> usb.Setup_Packet {
	return {
		request_type = 0xA1, // Device-to-host, Class, Interface.
		request      = u8(Hid_Class_Request.Get_Report),
		value        = (u16(report_type) << 8) | u16(report_id),
		index        = u16(interface_number),
		length       = byte_length,
	}
}

// keyboard_reset clears Keyboard_State back to zero (all keys released).
keyboard_reset :: proc "contextless" (state: ^Keyboard_State) {
	if state == nil {
		return
	}
	state^ = {}
}

// mouse_reset clears Mouse_State back to zero (all buttons released, zero totals).
mouse_reset :: proc "contextless" (state: ^Mouse_State) {
	if state == nil {
		return
	}
	state^ = {}
}

@(private = "file")
keycode_in_slice :: proc "contextless" (keys: []u8, keycode: u8) -> bool {
	for item in keys {
		if item == keycode {
			return true
		}
	}
	return false
}

// keyboard_parse_report parses one 8-byte USB HID Boot Protocol Keyboard report,
// detects phantom rollover and device error codes without disturbing pressed-key
// state, and emits modifier transitions, key releases, and key presses into
// out_events. On any refusal, state is untouched (except rollover_count on
// .Rollover_Error).
@(require_results)
keyboard_parse_report :: proc "contextless" (
	state: ^Keyboard_State,
	raw: []u8,
	out_events: []Keyboard_Event,
) -> (event_count: int, refusal: Hid_Refusal) {
	if state == nil {
		return 0, .Bad_State
	}
	if len(raw) < BOOT_KEYBOARD_REPORT_BYTES {
		return 0, .Short_Report
	}
	if len(raw) > BOOT_KEYBOARD_REPORT_BYTES {
		return 0, .Overlong_Report
	}

	next_keys: [BOOT_KEYBOARD_KEY_SLOTS]u8
	next_count: u8 = 0
	for slot_idx in 0 ..< BOOT_KEYBOARD_KEY_SLOTS {
		code := raw[2 + slot_idx]
		if special, is_special := enum_word.member_of_word(Special_Keycode, u64(code)); is_special {
			switch special {
			case .None:
				continue
			case .Error_Rollover:
				state.rollover_count += 1
				return 0, .Rollover_Error
			case .Post_Fail, .Error_Undefined:
				return 0, .Device_Error_Code
			}
		}
		if !keycode_in_slice(next_keys[:next_count], code) {
			next_keys[next_count] = code
			next_count += 1
		}
	}

	prev_mods := state.modifiers
	next_mods := transmute(Modifiers)raw[0]
	prev_count := min(int(state.pressed_count), BOOT_KEYBOARD_KEY_SLOTS)
	prev_slice := state.pressed_keys[:prev_count]
	next_slice := next_keys[:next_count]

	// Stage events locally first so an undersized out_events never partially mutates state.
	staged: [MAX_KEYBOARD_EVENTS]Keyboard_Event
	count := 0

	for bit in Modifier_Bit {
		was_down := bit in prev_mods
		now_down := bit in next_mods
		if was_down && !now_down {
			staged[count] = {
				kind     = .Modifier,
				action   = .Released,
				keycode  = MODIFIER_KEYCODE_BASE + u8(bit),
				modifier = bit,
			}
			count += 1
		} else if !was_down && now_down {
			staged[count] = {
				kind     = .Modifier,
				action   = .Pressed,
				keycode  = MODIFIER_KEYCODE_BASE + u8(bit),
				modifier = bit,
			}
			count += 1
		}
	}

	for prev_key in prev_slice {
		if !keycode_in_slice(next_slice, prev_key) {
			staged[count] = {
				kind    = .Key,
				action  = .Released,
				keycode = prev_key,
			}
			count += 1
		}
	}

	for next_key in next_slice {
		if !keycode_in_slice(prev_slice, next_key) {
			staged[count] = {
				kind    = .Key,
				action  = .Pressed,
				keycode = next_key,
			}
			count += 1
		}
	}

	if count > len(out_events) {
		return 0, .Output_Too_Small
	}
	for i in 0 ..< count {
		out_events[i] = staged[i]
	}

	state.modifiers = next_mods
	state.pressed_keys = next_keys
	state.pressed_count = next_count
	state.reports_parsed += 1
	return count, .None
}

// mouse_parse_report parses one 3-byte or 4-byte USB HID Boot Protocol Mouse
// report, emitting button press/release edge transitions, non-zero signed
// motion deltas (dx, dy), and non-zero signed wheel deltas into out_events.
// On any refusal, state is untouched.
@(require_results)
mouse_parse_report :: proc "contextless" (
	state: ^Mouse_State,
	raw: []u8,
	out_events: []Mouse_Event,
) -> (event_count: int, refusal: Hid_Refusal) {
	if state == nil {
		return 0, .Bad_State
	}
	if len(raw) < BOOT_MOUSE_REPORT_MIN_BYTES {
		return 0, .Short_Report
	}
	if len(raw) > BOOT_MOUSE_REPORT_WHEEL_BYTES {
		return 0, .Overlong_Report
	}

	prev_buttons := state.buttons
	next_buttons := transmute(Mouse_Buttons)raw[0]
	dx := i8(raw[1])
	dy := i8(raw[2])
	wheel: i8 = len(raw) == BOOT_MOUSE_REPORT_WHEEL_BYTES ? i8(raw[3]) : 0

	staged: [MAX_MOUSE_EVENTS]Mouse_Event
	count := 0

	for btn in Mouse_Button {
		was_down := btn in prev_buttons
		now_down := btn in next_buttons
		if was_down && !now_down {
			staged[count] = {
				kind   = .Button,
				action = .Released,
				button = btn,
			}
			count += 1
		} else if !was_down && now_down {
			staged[count] = {
				kind   = .Button,
				action = .Pressed,
				button = btn,
			}
			count += 1
		}
	}

	if dx != 0 || dy != 0 {
		staged[count] = {
			kind = .Motion,
			dx   = dx,
			dy   = dy,
		}
		count += 1
	}

	if wheel != 0 {
		staged[count] = {
			kind  = .Wheel,
			wheel = wheel,
		}
		count += 1
	}

	if count > len(out_events) {
		return 0, .Output_Too_Small
	}
	for i in 0 ..< count {
		out_events[i] = staged[i]
	}

	state.buttons = next_buttons
	state.total_dx += i64(dx)
	state.total_dy += i64(dy)
	state.total_wheel += i64(wheel)
	state.reports_parsed += 1
	return count, .None
}
