package usb_hid_service

import "driver:usb_hid"
import "modus:contract/value_kinds"

// Structured log facts of the user-space USB HID class device service
// (src/md/features/device_services.md).

FAILURE_FIELD_BYTES :: 96
KIND_FIELD_BYTES :: 16
ACTION_FIELD_BYTES :: 16

@(log_fact = "usb_hid: {failure}")
Service_Failed :: struct {
	failure: [96]u8,
}

@(log_fact = "usb_hid: ok, no USB HID boot device among {devices} enumerated device(s)")
No_Hid_Device :: struct {
	devices: u64,
}

@(log_fact = "usb_hid: ok, bound boot {kind} on port {port} slot {slot} grant {token} USB {vendor}:{product} (dci {dci})")
Device_Bound :: struct {
	kind:    [16]u8,
	port:    u64,
	slot:    u64,
	token:   u64,
	vendor:  u64,
	product: u64,
	dci:     u64,
}

@(log_fact = "usb_hid: initial boot report decoded ({bytes} bytes, {events} event(s), interrupt-in {interrupt_in})")
Initial_Report :: struct {
	bytes:        u64,
	events:       u64,
	interrupt_in: u64,
}

@(log_fact = "usb_hid: key {keycode} {action}")
Keyboard_Event_Fact :: struct {
	keycode: u64,
	action:  [16]u8,
}

@(log_fact = "usb_hid: mouse button {button} {action}")
Mouse_Button_Fact :: struct {
	button: u64,
	action: [16]u8,
}

@(log_fact = "usb_hid: mouse motion dx {dx} dy {dy}")
Mouse_Motion_Fact :: struct {
	dx: i64,
	dy: i64,
}

@(log_fact = "usb_hid: mouse wheel {wheel}")
Mouse_Wheel_Fact :: struct {
	wheel: i64,
}

@(log_fact = "usb_hid: USB host controller stopped; exiting")
Service_Stopped_Host :: struct {}

#assert(size_of(Service_Failed) == FAILURE_FIELD_BYTES)

failure_field :: proc "contextless" (text: string) -> [FAILURE_FIELD_BYTES]u8 {
	return value_kinds.text_field(text, FAILURE_FIELD_BYTES)
}

kind_field :: proc "contextless" (kind: usb_hid.Hid_Device_Kind) -> [KIND_FIELD_BYTES]u8 {
	switch kind {
	case .None:
		return value_kinds.text_field("unknown", KIND_FIELD_BYTES)
	case .Boot_Keyboard:
		return value_kinds.text_field("keyboard", KIND_FIELD_BYTES)
	case .Boot_Mouse:
		return value_kinds.text_field("mouse", KIND_FIELD_BYTES)
	}
	return value_kinds.text_field("unknown", KIND_FIELD_BYTES)
}

action_field :: proc "contextless" (action: usb_hid.Key_Action) -> [ACTION_FIELD_BYTES]u8 {
	switch action {
	case .None:
		return value_kinds.text_field("none", ACTION_FIELD_BYTES)
	case .Pressed:
		return value_kinds.text_field("pressed", ACTION_FIELD_BYTES)
	case .Released:
		return value_kinds.text_field("released", ACTION_FIELD_BYTES)
	}
	return value_kinds.text_field("none", ACTION_FIELD_BYTES)
}
