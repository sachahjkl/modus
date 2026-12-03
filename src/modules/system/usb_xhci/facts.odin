package usb_xhci_service

import "modus:contract/value_kinds"

// Structured log facts of the USB 3.0 xHCI host controller device service
// (src/md/features/device_services.md).

FAILURE_FIELD_BYTES :: 96

@(log_fact = "usb_xhci: {failure}")
Service_Failed :: struct {
	failure: [96]u8,
}

@(log_fact = "usb_xhci: ok, xHCI {version}, {slots} slots, {ports} ports, {devices} USB device(s) enumerated")
Controller_Ready :: struct {
	version: u64,
	slots:   u64,
	ports:   u64,
	devices: u64,
}

@(log_fact = "usb_xhci: port {port} slot {slot} speed {speed} USB {vendor}:{product} class {class_code}")
Device_Enumerated :: struct {
	port:       u64,
	slot:       u64,
	speed:      u64,
	vendor:     u64,
	product:    u64,
	class_code: u64,
}

@(log_fact = "usb_xhci: port {port} slot {slot} classified as USB HID boot kind {hid_kind} (dci {dci})")
Hid_Boot_Classified :: struct {
	port:     u64,
	slot:     u64,
	hid_kind: u64,
	dci:      u64,
}

@(log_fact = "usb_xhci: opened endpoint grant {token} for USB slot {slot} port {port}")
Endpoint_Grant_Opened :: struct {
	token: u64,
	slot:  u64,
	port:  u64,
}

@(log_fact = "usb_xhci: closed endpoint grant {token}")
Endpoint_Grant_Closed :: struct {
	token: u64,
}

@(log_fact = "usb_xhci: controller fault {refusal}; stopping")
Controller_Fault :: struct {
	refusal: u64,
}

#assert(size_of(Service_Failed) == FAILURE_FIELD_BYTES)

failure_field :: proc "contextless" (text: string) -> [FAILURE_FIELD_BYTES]u8 {
	return value_kinds.text_field(text, FAILURE_FIELD_BYTES)
}
