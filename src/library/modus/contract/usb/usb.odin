// USB class contract and per-USB-device endpoint handle isolation
// (src/md/features/device_services.md).
//
// The xHCI host controller device service owns the controller and the bus.
// For each enumerated USB device, it mints one Device_Endpoint_Grant isolating
// that single USB device's slot and permitted endpoints (DCI mask), so a class
// device service (USB HID keyboard/mouse, USB mass storage) reaches only its
// granted USB device and never touches another device or the xHCI controller.
//
// Contract package: freestanding, zero allocations, calls no kernel operation.
package usb

import "modus:contract/byte_order"
import "modus:contract/enum_word"

// Plan value: ring capacity and context slots matching other device services.
RING_CAPACITY :: 32
SERVICE_RING :: 0
GRANT_RING :: 6
GRANT_SERVICE :: 10

// Format property: standard USB 2.0/3.0 descriptor byte sizes.
DEVICE_DESCRIPTOR_BYTES :: 18
CONFIGURATION_DESCRIPTOR_BYTES :: 9
INTERFACE_DESCRIPTOR_BYTES :: 9
ENDPOINT_DESCRIPTOR_BYTES :: 7
SETUP_PACKET_BYTES :: 8

// Format property: USB endpoint addressing limits (DCI 1..31 in xHCI).
MIN_DCI :: u8(1)
MAX_DCI :: u8(31)
EP0_DCI :: u8(1)

// Plan value: maximum simultaneously tracked USB devices and per-device grants.
MAX_DEVICES :: 16
MAX_ENDPOINTS_PER_DEVICE :: 16

// Plan value: maximum single control transfer payload fitting in one 4 KiB page.
MAX_CONTROL_TRANSFER_BYTES :: u32(4096)

// Format property: maximum transfer bytes carried inline in ring.Record values[1..6].
INLINE_TRANSFER_BYTES :: 6 * 8

// Plan value: maximum USB Configuration Descriptor tree fetched during enumeration.
MAX_CONFIG_DESCRIPTOR_BYTES :: u16(256)

// Closed set of USB link speeds reported by xHCI Port Speed ID (PSIV).
Speed :: enum u8 {
	Unknown    = 0,
	Full       = 1, // 12 Mbps (USB 1.1)
	Low        = 2, // 1.5 Mbps (USB 1.1)
	High       = 3, // 480 Mbps (USB 2.0)
	Super      = 4, // 5 Gbps (USB 3.0)
	Super_Plus = 5, // 10 Gbps (USB 3.1/3.2)
}

// Closed set of USB standard descriptor types.
Descriptor_Type :: enum u8 {
	Device        = 1,
	Configuration = 2,
	String        = 3,
	Interface     = 4,
	Endpoint      = 5,
}

// Closed set of USB standard device requests (bRequest).
Standard_Request :: enum u8 {
	Get_Status        = 0,
	Clear_Feature     = 1,
	Set_Feature       = 3,
	Set_Address       = 5,
	Get_Descriptor    = 6,
	Set_Descriptor    = 7,
	Get_Configuration = 8,
	Set_Configuration = 9,
	Get_Interface     = 10,
	Set_Interface     = 11,
}

// Closed set of USB endpoint transfer types (bmAttributes bits 1:0).
Transfer_Type :: enum u8 {
	Control     = 0,
	Isochronous = 1,
	Bulk        = 2,
	Interrupt   = 3,
}

// Closed set of USB endpoint directions.
Direction :: enum u8 {
	Out = 0,
	In  = 1,
}

// Closed set of commands accepted on the usb_xhci class ring.
Ring_Command :: enum u32 {
	None                   = 0,
	Controller_Info        = 1, // Returns max_slots, max_ports, enumerated_devices, active_grants.
	List_Device            = 2, // Returns enumerated USB device summary at index values[0].
	Open_Device_Grant      = 3, // Mints an isolated per-USB-device endpoint handle token for port values[0].
	Close_Device_Grant     = 4, // Revokes an active per-USB-device endpoint handle token values[0].
	Control_Transfer       = 5, // Executes an EP0 control transfer authorized strictly by token values[0].
	Configure_Interrupt_In = 6, // Configures a granted Interrupt-IN endpoint on slot values[1], dci values[2].
	Interrupt_In_Poll      = 7, // Non-blocking read of one pending Interrupt-IN report for token values[0].
}

// Closed set of refusals returned by USB descriptor parsing and endpoint grant
// border checks.
Usb_Refusal :: enum u8 {
	None                 = 0,
	Unknown_Command      = 1,
	Invalid_Token        = 2,
	Slot_Mismatch        = 3,
	Endpoint_Not_Granted = 4,
	Transfer_Too_Large   = 5,
	Bad_Descriptor       = 6,
	Device_Not_Found     = 7,
	Table_Full           = 8,
	Not_Ready            = 9,
	Hardware_Fault       = 10,
	Bad_Endpoint         = 11,
}

// Standard 18-byte USB Device Descriptor parsed from wire bytes.
Device_Descriptor :: struct {
	bcd_usb:            u16,
	device_class:       u8,
	device_subclass:    u8,
	device_protocol:    u8,
	max_packet_size_0:  u8,
	vendor_id:          u16,
	product_id:         u16,
	bcd_device:         u16,
	manufacturer_index: u8,
	product_index:      u8,
	serial_index:       u8,
	num_configurations: u8,
}

// Standard 9-byte USB Configuration Descriptor header.
Configuration_Descriptor :: struct {
	total_length:        u16,
	num_interfaces:      u8,
	configuration_value: u8,
	configuration_index: u8,
	attributes:          u8,
	max_power_2ma:       u8,
}

// Standard 9-byte USB Interface Descriptor.
Interface_Descriptor :: struct {
	interface_number:   u8,
	alternate_setting:  u8,
	num_endpoints:      u8,
	interface_class:    u8,
	interface_subclass: u8,
	interface_protocol: u8,
	interface_index:    u8,
}

// Standard 7-byte USB Endpoint Descriptor.
Endpoint_Descriptor :: struct {
	endpoint_address: u8,
	direction:        Direction,
	endpoint_number:  u8,
	transfer_type:    Transfer_Type,
	max_packet_size:  u16,
	interval:         u8,
	dci:              u8,
}

// Standard 8-byte USB Setup Packet for Control transfers.
Setup_Packet :: struct {
	request_type: u8,
	request:      u8,
	value:        u16,
	index:        u16,
	length:       u16,
}

// One enumerated USB device visible to the xHCI host controller service.
Enumerated_Device :: struct {
	active:              bool,
	slot_id:             u8,
	port_id:             u8,
	speed:               Speed,
	descriptor:          Device_Descriptor,
	configuration_value: u8,
	interface_number:    u8,
	interface_class:     u8,
	interface_subclass:  u8,
	interface_protocol:  u8,
	endpoints:           [MAX_ENDPOINTS_PER_DEVICE]Endpoint_Descriptor,
	endpoint_cnt:        u8,
}

// Isolated per-USB-device endpoint handle grant minted by usb_xhci for one
// USB class device service. Restricts every transfer to one slot_id and the
// exact bitmask of permitted xHCI Device Context Indices (DCI 1..31).
Device_Endpoint_Grant :: struct {
	active:           bool,
	token:            u64,
	slot_id:          u8,
	port_id:          u8,
	speed:            Speed,
	vendor_id:        u16,
	product_id:       u16,
	device_class:     u8,
	device_subclass:  u8,
	device_protocol:  u8,
	allowed_dci_mask: u32,
	max_transfer:     u32,
}

// Fixed-capacity table of active isolated per-USB-device endpoint grants.
Endpoint_Grant_Table :: struct {
	grants:     [MAX_DEVICES]Device_Endpoint_Grant,
	count:      u32,
	next_token: u64,
}

// ring_command_from_word converts a ring command word at the border, refusing
// zero and every unknown command.
@(require_results)
ring_command_from_word :: proc "contextless" (word: u32) -> (cmd: Ring_Command, ok: bool) {
	member := enum_word.member_of_word(Ring_Command, u64(word)) or_return
	if member == .None {
		return .None, false
	}
	return member, true
}

// speed_from_psiv converts an xHCI 4-bit Port Speed ID Value into a closed
// Speed enum member.
@(require_results)
speed_from_psiv :: proc "contextless" (psiv: u8) -> (speed: Speed, ok: bool) {
	member := enum_word.member_of_word(Speed, u64(psiv)) or_return
	if member == .Unknown {
		return .Unknown, false
	}
	return member, true
}

// default_ep0_max_packet_size returns the initial EP0 Max Packet Size defined
// by the USB specification for speed before reading bMaxPacketSize0.
@(require_results)
default_ep0_max_packet_size :: proc "contextless" (speed: Speed) -> u16 {
	switch speed {
	case .Unknown:
		return 0
	case .Low:
		return 8
	case .Full:
		return 8
	case .High:
		return 64
	case .Super, .Super_Plus:
		return 512
	}
	return 0
}

// dci_of_endpoint computes the xHCI Device Context Index (1..31) from a USB
// endpoint number (0..15) and direction. Endpoint 0 always maps to DCI 1.
@(require_results)
dci_of_endpoint :: proc "contextless" (endpoint_number: u8, direction: Direction) -> (dci: u8, ok: bool) {
	if endpoint_number > 15 {
		return 0, false
	}
	if endpoint_number == 0 {
		return EP0_DCI, true
	}
	switch direction {
	case .Out:
		return endpoint_number * 2, true
	case .In:
		return endpoint_number * 2 + 1, true
	}
	return 0, false
}

// dci_bit returns the single bit representing dci inside allowed_dci_mask.
@(require_results)
dci_bit :: proc "contextless" (dci: u8) -> (mask: u32, ok: bool) {
	if dci < MIN_DCI || dci > MAX_DCI {
		return 0, false
	}
	return u32(1) << uint(dci), true
}

// setup_get_device_descriptor builds a standard IN GET_DESCRIPTOR(Device)
// Setup_Packet requesting byte_length bytes (typically 8 or 18).
@(require_results)
setup_get_device_descriptor :: proc "contextless" (byte_length: u16 = DEVICE_DESCRIPTOR_BYTES) -> Setup_Packet {
	return {
		request_type = 0x80, // Device-to-host, Standard, Device.
		request      = u8(Standard_Request.Get_Descriptor),
		value        = u16(Descriptor_Type.Device) << 8,
		index        = 0,
		length       = byte_length,
	}
}

// setup_get_configuration_descriptor builds a standard IN
// GET_DESCRIPTOR(Configuration) Setup_Packet for config_index.
@(require_results)
setup_get_configuration_descriptor :: proc "contextless" (config_index: u8, byte_length: u16) -> Setup_Packet {
	return {
		request_type = 0x80,
		request      = u8(Standard_Request.Get_Descriptor),
		value        = (u16(Descriptor_Type.Configuration) << 8) | u16(config_index),
		index        = 0,
		length       = byte_length,
	}
}

// setup_set_configuration builds a standard OUT SET_CONFIGURATION Setup_Packet.
@(require_results)
setup_set_configuration :: proc "contextless" (config_value: u8) -> Setup_Packet {
	return {
		request_type = 0x00,
		request      = u8(Standard_Request.Set_Configuration),
		value        = u16(config_value),
		index        = 0,
		length       = 0,
	}
}

// setup_packet_to_u64 packs a Setup_Packet into the 64-bit little-endian
// immediate parameter word carried by an xHCI Setup Stage TRB.
@(require_results)
setup_packet_to_u64 :: proc "contextless" (setup: Setup_Packet) -> u64 {
	return u64(setup.request_type) |
		(u64(setup.request) << 8) |
		(u64(setup.value) << 16) |
		(u64(setup.index) << 32) |
		(u64(setup.length) << 48)
}

// parse_device_descriptor validates and parses an 18-byte USB Device Descriptor.
@(require_results)
parse_device_descriptor :: proc "contextless" (raw: []u8) -> (desc: Device_Descriptor, refusal: Usb_Refusal) {
	if len(raw) < DEVICE_DESCRIPTOR_BYTES {
		return {}, .Bad_Descriptor
	}
	if raw[0] < DEVICE_DESCRIPTOR_BYTES || raw[1] != u8(Descriptor_Type.Device) {
		return {}, .Bad_Descriptor
	}
	mps0 := raw[7]
	if mps0 != 8 && mps0 != 16 && mps0 != 32 && mps0 != 64 && mps0 != 9 {
		// USB 2.0 allows 8, 16, 32, 64; USB 3.0 encodes exponent 9 (2^9 = 512).
		return {}, .Bad_Descriptor
	}
	return {
		bcd_usb            = byte_order.read_u16_little_endian(raw, 2),
		device_class       = raw[4],
		device_subclass    = raw[5],
		device_protocol    = raw[6],
		max_packet_size_0  = mps0,
		vendor_id          = byte_order.read_u16_little_endian(raw, 8),
		product_id         = byte_order.read_u16_little_endian(raw, 10),
		bcd_device         = byte_order.read_u16_little_endian(raw, 12),
		manufacturer_index = raw[14],
		product_index      = raw[15],
		serial_index       = raw[16],
		num_configurations = raw[17],
	}, .None
}

// parse_configuration_descriptor validates and parses a 9-byte USB
// Configuration Descriptor header.
@(require_results)
parse_configuration_descriptor :: proc "contextless" (raw: []u8) -> (cfg: Configuration_Descriptor, refusal: Usb_Refusal) {
	if len(raw) < CONFIGURATION_DESCRIPTOR_BYTES {
		return {}, .Bad_Descriptor
	}
	if raw[0] < CONFIGURATION_DESCRIPTOR_BYTES || raw[1] != u8(Descriptor_Type.Configuration) {
		return {}, .Bad_Descriptor
	}
	total_len := byte_order.read_u16_little_endian(raw, 2)
	if int(total_len) < CONFIGURATION_DESCRIPTOR_BYTES {
		return {}, .Bad_Descriptor
	}
	return {
		total_length        = total_len,
		num_interfaces      = raw[4],
		configuration_value = raw[5],
		configuration_index = raw[6],
		attributes          = raw[7],
		max_power_2ma       = raw[8],
	}, .None
}

// parse_interface_descriptor validates and parses a 9-byte USB Interface
// Descriptor.
@(require_results)
parse_interface_descriptor :: proc "contextless" (raw: []u8) -> (iface: Interface_Descriptor, refusal: Usb_Refusal) {
	if len(raw) < INTERFACE_DESCRIPTOR_BYTES {
		return {}, .Bad_Descriptor
	}
	if raw[0] < INTERFACE_DESCRIPTOR_BYTES || raw[1] != u8(Descriptor_Type.Interface) {
		return {}, .Bad_Descriptor
	}
	return {
		interface_number   = raw[2],
		alternate_setting  = raw[3],
		num_endpoints      = raw[4],
		interface_class    = raw[5],
		interface_subclass = raw[6],
		interface_protocol = raw[7],
		interface_index    = raw[8],
	}, .None
}

// parse_endpoint_descriptor validates and parses a 7-byte USB Endpoint Descriptor.
@(require_results)
parse_endpoint_descriptor :: proc "contextless" (raw: []u8) -> (ep: Endpoint_Descriptor, refusal: Usb_Refusal) {
	if len(raw) < ENDPOINT_DESCRIPTOR_BYTES {
		return {}, .Bad_Descriptor
	}
	if raw[0] < ENDPOINT_DESCRIPTOR_BYTES || raw[1] != u8(Descriptor_Type.Endpoint) {
		return {}, .Bad_Descriptor
	}
	addr := raw[2]
	ep_num := addr & 0x0F
	dir: Direction = (addr & 0x80) != 0 ? .In : .Out
	dci, dci_ok := dci_of_endpoint(ep_num, dir)
	if !dci_ok {
		return {}, .Bad_Endpoint
	}
	tt, tt_ok := enum_word.member_of_word(Transfer_Type, u64(raw[3] & 0x03))
	if !tt_ok {
		return {}, .Bad_Endpoint
	}
	mps := byte_order.read_u16_little_endian(raw, 4) & 0x07FF
	if mps == 0 {
		return {}, .Bad_Endpoint
	}
	return {
		endpoint_address = addr,
		direction        = dir,
		endpoint_number  = ep_num,
		transfer_type    = tt,
		max_packet_size  = mps,
		interval         = raw[6],
		dci              = dci,
	}, .None
}

// parse_configuration_tree walks a USB Configuration Descriptor buffer,
// extracting the Configuration header, its first Interface Descriptor, and up
// to MAX_ENDPOINTS_PER_DEVICE Endpoint Descriptors while safely skipping class
// descriptors (such as HID 0x21).
@(require_results)
parse_configuration_tree :: proc "contextless" (
	raw: []u8,
	endpoints: ^[MAX_ENDPOINTS_PER_DEVICE]Endpoint_Descriptor,
) -> (
	cfg: Configuration_Descriptor,
	primary_iface: Interface_Descriptor,
	has_iface: bool,
	endpoint_cnt: u8,
	refusal: Usb_Refusal,
) {
	cfg, refusal = parse_configuration_descriptor(raw)
	if refusal != .None {
		return {}, {}, false, 0, refusal
	}
	limit := min(len(raw), int(cfg.total_length))
	offset := int(raw[0])
	if offset > limit {
		return {}, {}, false, 0, .Bad_Descriptor
	}
	for offset < limit {
		if offset + 2 > limit {
			return {}, {}, false, 0, .Bad_Descriptor
		}
		desc_len := int(raw[offset])
		desc_type := raw[offset + 1]
		if desc_len < 2 || offset + desc_len > limit {
			return {}, {}, false, 0, .Bad_Descriptor
		}
		sub := raw[offset : offset + desc_len]
		if desc_type == u8(Descriptor_Type.Interface) {
			iface, iface_ref := parse_interface_descriptor(sub)
			if iface_ref != .None {
				return {}, {}, false, 0, iface_ref
			}
			if !has_iface {
				primary_iface = iface
				has_iface = true
			}
		} else if desc_type == u8(Descriptor_Type.Endpoint) {
			ep, ep_ref := parse_endpoint_descriptor(sub)
			if ep_ref != .None {
				return {}, {}, false, 0, ep_ref
			}
			if endpoints != nil && int(endpoint_cnt) < MAX_ENDPOINTS_PER_DEVICE {
				endpoints[endpoint_cnt] = ep
				endpoint_cnt += 1
			}
		}
		offset += desc_len
	}
	return cfg, primary_iface, has_iface, endpoint_cnt, .None
}

// payload_pack encodes total_transferred in values[0] and up to
// INLINE_TRANSFER_BYTES bytes little-endian across values[1..6].
@(require_results)
payload_pack :: proc "contextless" (bytes: []u8, total_transferred: u32) -> (values: [7]u64) {
	values[0] = u64(total_transferred)
	count := min(len(bytes), INLINE_TRANSFER_BYTES)
	for index in 0 ..< count {
		values[1 + index / 8] |= u64(bytes[index]) << (8 * uint(index % 8))
	}
	return
}

// payload_unpack decodes total_transferred from values[0] and unpacks up to
// INLINE_TRANSFER_BYTES inline payload bytes from values[1..6] into out.
@(require_results)
payload_unpack :: proc "contextless" (values: [7]u64, out: ^[INLINE_TRANSFER_BYTES]u8) -> (transferred: u32, inline_count: int) {
	transferred = u32(min(values[0], u64(max(u32))))
	inline_count = int(min(values[0], u64(INLINE_TRANSFER_BYTES)))
	if out == nil {
		return transferred, 0
	}
	for index in 0 ..< inline_count {
		out[index] = u8(values[1 + index / 8] >> (8 * uint(index % 8)))
	}
	return transferred, inline_count
}

// endpoint_grant_mint creates an isolated per-USB-device endpoint handle grant
// for dev inside table, granting EP0 plus the device's declared endpoints and
// never granting any other device's slot_id.
@(require_results)
endpoint_grant_mint :: proc "contextless" (table: ^Endpoint_Grant_Table, dev: ^Enumerated_Device) -> (grant: Device_Endpoint_Grant, refusal: Usb_Refusal) {
	if table == nil || dev == nil || !dev.active || dev.slot_id == 0 {
		return {}, .Device_Not_Found
	}
	if table.count >= MAX_DEVICES {
		return {}, .Table_Full
	}
	// Refuse duplicate active grant for the same USB device slot.
	for idx in u32(0) ..< table.count {
		if table.grants[idx].active && table.grants[idx].slot_id == dev.slot_id {
			return {}, .Table_Full
		}
	}
	dci_mask, _ := dci_bit(EP0_DCI)
	ep_cnt := min(int(dev.endpoint_cnt), MAX_ENDPOINTS_PER_DEVICE)
	for i in 0 ..< ep_cnt {
		if bit, bit_ok := dci_bit(dev.endpoints[i].dci); bit_ok {
			dci_mask |= bit
		}
	}
	next := table.next_token + 1
	if next == 0 {
		next = 1
	}
	table.next_token = next
	grant = {
		active           = true,
		token            = next,
		slot_id          = dev.slot_id,
		port_id          = dev.port_id,
		speed            = dev.speed,
		vendor_id        = dev.descriptor.vendor_id,
		product_id       = dev.descriptor.product_id,
		device_class     = dev.descriptor.device_class,
		device_subclass  = dev.descriptor.device_subclass,
		device_protocol  = dev.descriptor.device_protocol,
		allowed_dci_mask = dci_mask,
		max_transfer     = MAX_CONTROL_TRANSFER_BYTES,
	}
	table.grants[table.count] = grant
	table.count += 1
	return grant, .None
}

// endpoint_grant_revoke immediately revokes the per-USB-device grant matching
// token so no further transfer can use that handle.
@(require_results)
endpoint_grant_revoke :: proc "contextless" (table: ^Endpoint_Grant_Table, token: u64) -> bool {
	if table == nil || token == 0 || table.count > MAX_DEVICES {
		return false
	}
	for idx in u32(0) ..< table.count {
		if table.grants[idx].active && table.grants[idx].token == token {
			for shift := idx + 1; shift < table.count; shift += 1 {
				table.grants[shift - 1] = table.grants[shift]
			}
			table.grants[table.count - 1] = {}
			table.count -= 1
			return true
		}
	}
	return false
}

// endpoint_grant_find looks up an active Device_Endpoint_Grant by token.
@(require_results)
endpoint_grant_find :: proc "contextless" (table: ^Endpoint_Grant_Table, token: u64) -> (grant: ^Device_Endpoint_Grant, found: bool) {
	if table == nil || token == 0 || table.count > MAX_DEVICES {
		return nil, false
	}
	for idx in u32(0) ..< table.count {
		if table.grants[idx].active && table.grants[idx].token == token {
			return &table.grants[idx], true
		}
	}
	return nil, false
}

// endpoint_access_allowed is the strict border check enforced before every USB
// transfer: verifies that token matches grant, grant is active, slot_id equals
// the single granted USB device, dci is permitted in allowed_dci_mask, and
// transfer_bytes fits within max_transfer.
@(require_results)
endpoint_access_allowed :: proc "contextless" (
	grant: ^Device_Endpoint_Grant,
	token: u64,
	slot_id: u8,
	dci: u8,
	transfer_bytes: u32,
) -> Usb_Refusal {
	if grant == nil || !grant.active || token == 0 || grant.token != token {
		return .Invalid_Token
	}
	if slot_id == 0 || slot_id != grant.slot_id {
		return .Slot_Mismatch
	}
	bit, bit_ok := dci_bit(dci)
	if !bit_ok || (grant.allowed_dci_mask & bit) == 0 {
		return .Endpoint_Not_Granted
	}
	if transfer_bytes > grant.max_transfer {
		return .Transfer_Too_Large
	}
	return .None
}
