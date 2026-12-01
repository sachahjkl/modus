// Powerbox contract: grouped consent requests, trusted display dialogs,
// picker candidates, and trusted answers from the Display role holder
// (src/md/features/powerbox.md).
//
// Every request carries typed records only, with no free-text prose from the
// asking process. Every transport word crosses a single border parser that
// refuses zero and unknown values. This is a contract package: it imports base
// and contract packages only, calls no kernel operation, and allocates no
// memory.
package powerbox

import "modus:contract/blake3"
import "modus:contract/byte_order"
import "modus:contract/enum_word"
import "modus:contract/remote"
import "modus:contract/remote_display"
import "modus:contract/text_encoding"

// The arm time of each consent door of the trusted display: the grant
// dialog, the difference of a plan and the act of an agent. An answer counts
// only this long after the dialog showed whole, and again after each change
// of its rows or of its focus, so a key or a press meant for a window never
// answers it. A principal may ask for a longer arm time; nothing makes it
// shorter.
CONSENT_ARM_MILLISECONDS :: u64(500)
// The longest arm time that a principal may choose: past ten seconds, a
// dialog seems to take no key at all.
CONSENT_ARM_MILLISECONDS_MOST :: u64(10_000)

// consent_arm_milliseconds gives the arm time of a door: the one that the
// principal chose, never shorter than the one of the contract, whatever
// the word holds. One rule for each door of the trusted display.
consent_arm_milliseconds :: proc "contextless" (of_the_principal: u64) -> u64 {
	return max(min(of_the_principal, CONSENT_ARM_MILLISECONDS_MOST), CONSENT_ARM_MILLISECONDS)
}

// consent_armed says if an act at now counts on a door shown at
// shown: the arm time passed. A difference, not a sum: a large arm time
// never wraps to an early act, and a time before the show never counts.
consent_armed :: proc "contextless" (shown_milliseconds, now_milliseconds, of_the_principal: u64) -> bool {
	return now_milliseconds >= shown_milliseconds && now_milliseconds - shown_milliseconds >= consent_arm_milliseconds(of_the_principal)
}

// Maximum items in a single grouped consent request batch or dialog. Sixteen
// rows fit the reference screen without scrolling so the principal sees every
// item before acting.
MAX_REQUEST_ITEMS :: 16

// The store candidates of one page of a Store_Share picker. The list of a
// principal has any count of stores: the dialog carries its first page and
// the count of the whole list, and the trusted display reads the other
// pages with a cursor and a search text (picker_page_request_validate).
// Candidate names are never returned to the asking process.
PICKER_PAGE_CANDIDATES :: 32

// Maximum byte length of a service name, store name, or asker label.
MAX_NAME_BYTES :: 64

// Maximum byte length of a DNS hostname or textual IPv4 host literal.
MAX_HOST_BYTES :: 253

// Maximum byte length of a single DNS label between dots.
MAX_HOST_LABEL_BYTES :: 63

// Maximum request records drained per pass from one service ring.
REQUESTS_PER_PASS :: 4

// Context handle slots and value slots for the delegated powerbox service.
SERVICE_RING_SLOT :: 10 // The ring from the root service, opened to receive handles.
TRUSTED_DISPLAY_RING_SLOT :: 11 // The picker ring: the trusted display writes its commands, the powerbox answers.
SERVICE_REGION_SLOT :: 12 // The region of the root service and the powerbox.
PICKER_REGION_SLOT :: 13 // The picker region: the requests and the pages of the picker.
IMAGE_SLOT :: 3 // The boot image, read-only (matches system.GRANT_IMAGE; avoids op.CONTEXT_READY_RING at 19).
CONTEXT_VALUE_DISPLAY_SLOT :: 0
// Slots 1 and 2 hold GRANT_VALUE_FILE_ADDRESS and GRANT_VALUE_FILE_SIZE
// because the powerbox holds the start grant Serve.
CONTEXT_VALUE_IMAGE_SIZE :: 3

// The context of the holder of Display: the picker ring and the picker
// region, which the root service makes at its start and gives the
// powerbox at the start of the powerbox (src/md/features/powerbox.md, "The
// picker ring"). Slots 7..9 hold the role store of the display.
DISPLAY_PICKER_RING_SLOT :: 10
DISPLAY_PICKER_REGION_SLOT :: 11

// The service region of the root service and the powerbox: one page for
// each direction of its records and two spare pages, as the root service
// makes it.
SERVICE_REGION_PAGES :: 4

// The picker region: the request of a page from the trusted display at
// one place, the page that the powerbox writes at the other.
PICKER_REGION_PAGES :: 4
PICKER_REGION_REQUEST_OFFSET :: 0
PICKER_REGION_PAGE_OFFSET :: 4096

// The commands of the picker ring. The trusted display writes them, and
// the powerbox answers each with one completion of the same tag: its
// Picker_Ring_Status, then values {Powerbox_Refusal, dialog serial, total,
// first, next, more, candidate count}, with the page at
// PICKER_REGION_PAGE_OFFSET for Open and Page.
Picker_Ring_Command :: enum u32 {
	None  = 0,
	Open  = 1, // values[0]: the principal of the caller of the display. The powerbox asks the root service for the stores of that principal, then answers with the first page.
	Page  = 2, // A Picker_Page_Request at PICKER_REGION_REQUEST_OFFSET.
	Pick  = 3, // values[0]: the dialog serial, [1] the place in the whole list, [2] the change count, [3..6] the hash of the name.
	Close = 4, // values[0]: the dialog serial. The principal picked nothing.
}

Picker_Ring_Status :: enum u32 {
	Ok          = 0,
	Refused     = 1, // values[0]: the Powerbox_Refusal.
	Bad_Command = 2,
	Busy        = 3, // An Open waits for its list already.
	No_List     = 4, // The root service gave no list, or the list did not come within its bound.
	// The list came, and is not whole: values[0] is the Picker_List_Cause.
	// No page shows a list that misses stores.
	List_Not_Whole = 5,
}

// Why the picker shows no row for one store of the list that the storage
// service gave. A store that cannot show (Not_Display_Text, Repeated) is
// left out with its cause in the log, and each other store shows; a
// store that the table does not take (Table_Full) makes the list not
// whole, as the principal would not see a store that it holds.
Picker_Store_Refusal :: enum u64 {
	None             = 0,
	Not_Display_Text = 1, // The name is empty, past MAX_NAME_BYTES, or no display text: no row can show it. Or the store id is 0.
	Repeated         = 2, // The principal holds a store of that name or of that id already.
	Table_Full       = 3, // The budget of the powerbox pays no more rows of stores.
}

// The cause of each refusal of a store, as a log writes it.
@(rodata)
picker_store_refusal_texts := [Picker_Store_Refusal]string {
	.None             = "no cause",
	.Not_Display_Text = "its name is no display text of 1 to 64 bytes, or it has no number",
	.Repeated         = "the principal holds a store of that name or that number already",
	.Table_Full       = "the budget of the powerbox pays no more rows of stores",
}

// Why a list of stores is not whole.
Picker_List_Cause :: enum u64 {
	None              = 0,
	Text_Past_Region  = 1, // The text of `stores` passed the call region of the connection.
	Table_Full        = 2, // The budget of the powerbox pays no more rows of stores.
}

#assert(size_of(Picker_Page_Request) <= PICKER_REGION_PAGE_OFFSET)
#assert(PICKER_REGION_PAGE_OFFSET + size_of(Picker_Page) <= PICKER_REGION_PAGES * 4096)

// stores_text_next_name gives the next store name of the text that the
// export `stores` of the storage service gives: a first line of the disk,
// then one line for each store, its name before ": ". place is the byte
// after the last line read; it starts at 0. ok is false at the end. A
// line with no ": " gives an empty name, which the caller refuses.
stores_text_next_name :: proc "contextless" (text: []u8, place: ^int) -> (name: []u8, ok: bool) {
	// The first line is the disk: skip to the first line end.
	if place^ == 0 {
		for place^ < len(text) && text[place^] != '\n' {
			place^ += 1
		}
	}
	if place^ >= len(text) {
		return nil, false
	}
	// place is at a line end: the line starts after it.
	start := place^ + 1
	end := start
	for end < len(text) && text[end] != '\n' {
		end += 1
	}
	place^ = end
	line := text[start:end]
	for index in 0 ..< len(line) {
		if line[index] == ':' && index + 1 < len(line) && line[index + 1] == ' ' {
			return line[:index], true
		}
	}
	return nil, true
}

// picker_ring_command_of_word is the one border of a word of the picker
// ring: a word that names no command is refused.
picker_ring_command_of_word :: proc "contextless" (word: u32) -> (command: Picker_Ring_Command, ok: bool) {
	command, ok = enum_word.member_of_word(Picker_Ring_Command, u64(word))
	return command, ok && command != .None
}

// Domain separator prefix written into every canonical dialog digest so a
// dialog hash cannot collide with module hashes or other signed records.
DIALOG_HASH_DOMAIN_TAG :: "MODUS_POWERBOX_DIALOG_V1"

// Stack buffer capacity for canonical dialog encoding before BLAKE3 hashing.
DIALOG_HASH_BUFFER_CAPACITY :: 16384

// Closed set of grant item kinds that a process can ask the powerbox for.
// Zero means unset and is refused at the border.
Request_Item_Kind :: enum u64 {
	None               = 0,
	Network_Endpoint   = 1,
	Store_Share        = 2,
	Service_Connection = 3,
	Plan_Difference    = 4,
}

// Closed set of grant durations. Zero means unset; ordinary items require a
// non-zero duration, whereas Plan_Difference requires None because plans apply
// whole with no duration choice.
Grant_Duration :: enum u64 {
	None     = 0,
	Once     = 1,
	This_Run = 2,
	Always   = 3,
}

// Closed set of per-item outcomes returned to the asking process or carried in
// a Display answer.
Item_Decision :: enum u64 {
	None    = 0,
	Granted = 1,
	Held    = 2,
	Refused = 3,
	Expired = 4,
	Invalid = 5,
}

// Closed set of access modes for a Store_Share item.
Store_Access_Mode :: enum u64 {
	None       = 0,
	Read_Only  = 1,
	Read_Write = 2,
}

// Closed set of actions sent from the powerbox to the trusted Display holder.
Dialog_Action :: enum u64 {
	None                 = 0,
	Show_Grant_Dialog    = 1,
	Show_Plan_Difference = 2,
	Dismiss_Dialog       = 3,
}

// Closed set of refusal reasons returned by border validators and the powerbox
// policy state machine.
Powerbox_Refusal :: enum u64 {
	None                             = 0,
	No_Window                        = 1,
	Empty_Batch                      = 2,
	Too_Many_Items                   = 3,
	Duplicate_Item                   = 4,
	Invalid_Kind                     = 5,
	Invalid_Duration                 = 6,
	Invalid_Host                     = 7,
	Always_Forbidden_For_Boot_Module = 8,
	Dialog_Queue_Full                = 9,
	Rate_Limited                     = 10,
	Untrusted_Answer                 = 11,
	Picker_Selection_Invalid         = 12,
}

// Closed set of network transports for Network_Endpoint items.
Network_Transport :: enum u64 {
	None = 0,
	Udp  = 1,
	Tcp  = 2,
}

// Rights bits requested on a Network_Endpoint item.
Network_Endpoint_Right :: enum u64 {
	Connect = 0,
	Listen  = 1,
}

Network_Endpoint_Rights :: bit_set[Network_Endpoint_Right;u64]

NETWORK_RIGHTS_KNOWN_MASK :: (u64(1) << u64(Network_Endpoint_Right.Connect)) | (u64(1) << u64(Network_Endpoint_Right.Listen))

// Closed set of optional structured reasons claimed by the asking process.
// Zero means no reason. Free-text prose is never carried across the border.
Grant_Reason :: enum u64 {
	None  = 0,
	Open  = 1,
	Save  = 2,
	Fetch = 3,
	Send  = 4,
	Serve = 5,
	Use   = 6,
}

// Where the deliberate input that produced a Display answer originated. Only
// Local_Machine input can answer a trusted dialog.
Input_Origin :: enum u64 {
	None           = 0,
	Local_Machine  = 1,
	Remote_Display = 2,
}

// Whether the asking process came from the signed boot image or from the disk.
// Boot_Image modules are never eligible for Always grants.
Module_Origin :: enum u64 {
	None        = 0,
	Boot_Image  = 1,
	Disk_Module = 2,
}

// Commands carried on the powerbox service ring.
Service_Ring_Command :: enum u32 {
	None            = 0,
	Submit_Batch    = 1,
	Display_Shown   = 2,
	Display_Answer  = 3,
	Withdraw_Dialog = 4,
	Query_Counts    = 5,
	Picker_Page     = 6, // The trusted display reads one page of the candidates of a pending dialog.
	// The root service gives the powerbox, for one call of `stores`, a
	// connection to the storage service that acts for a principal and
	// reads only: values[0..2] the handles of the storage service, of the
	// call ring and of the call region, as the powerbox names them;
	// values[3] the principal; values[4] the place of the storage module
	// in the boot image, from 1. The powerbox completes it when the call
	// ended, and the root service then ends the connection.
	Stores_Connection = 7,
	// The root service gives no list of the principal values[0]: the
	// principal is not unlocked, or the storage service gave no
	// connection. The Open that waits for it ends with No_List.
	Stores_Refused = 8,
}

// Completion statuses returned on the powerbox service ring.
Service_Ring_Status :: enum u32 {
	Ok          = 0,
	Refused     = 1,
	Bad_Command = 2,
	Busy        = 3,
	// A record that answers no command (tag 0): the powerbox asks the root
	// service for the stores of the principal values[0].
	Stores_Wanted = 4,
}

// Closed allowlist of services that a running process can request a caller-only
// connection to through the powerbox. Privileged machine services are excluded.
@(rodata)
REQUESTABLE_SERVICES := [?]string {
	"settings",
	"date",
	"manual",
	"sound",
	"speech",
}

// Reserved system service ports that no powerbox Network_Endpoint item may name.
@(rodata)
RESERVED_SYSTEM_PORTS := [?]u16 {
	remote.LISTEN_PORT,
	remote_display.LISTEN_PORT,
}

// One requested capability item in a grouped consent batch. There is no
// free-text reason field; reasons use Grant_Reason only.
Request_Item :: struct {
	kind_word:           u64,
	duration_word:       u64,
	reason_word:         u64,
	// Network_Endpoint fields:
	ipv4_address:        u32,
	port:                u16,
	transport_word:      u64,
	network_rights_word: u64,
	host_bytes:          [MAX_HOST_BYTES]u8,
	host_length:         u16,
	// Store_Share fields (the asking process never names a store or sees candidates):
	store_access_word:   u64,
	// Service_Connection fields:
	service_name_bytes:  [MAX_NAME_BYTES]u8,
	service_name_length: u8,
	// Plan_Difference fields:
	plan_hash:           blake3.Hash,
	// Optional serial of an already-held grant when requesting wider rights:
	former_grant_serial: u64,
}

// Grouped consent request batch submitted by an asking process. One batch opens
// at most one grouped screen for all items.
Request_Batch :: struct {
	request_serial:      u64,
	asker_process_slot:  u32,
	asker_principal:     u64,
	asker_has_window:    bool,
	asker_module_origin: u64,
	asker_module_hash:   blake3.Hash,
	asker_label_bytes:   [MAX_NAME_BYTES]u8,
	asker_label_length:  u8,
	item_count:          u32,
	items:               [MAX_REQUEST_ITEMS]Request_Item,
}

// One store candidate shown by the trusted Display picker. Never returned to
// the asking process.
Picker_Candidate :: struct {
	name_bytes:  [MAX_NAME_BYTES]u8,
	name_length: u8,
	name_hash:   blake3.Hash,
	store_id:    u64,
	// The place of the candidate in the whole list of the principal, from
	// 0. A pick names this place, whatever page showed it.
	list_index:  u32,
}

// A request of the trusted display for one page of the candidates of a
// pending dialog: the place in the whole list where the page starts, and a
// search text that each candidate name of the page holds (ASCII case
// folded; empty: each name).
Picker_Page_Request :: struct {
	dialog_serial: u64,
	first:         u32,
	query_bytes:   [MAX_NAME_BYTES]u8,
	query_length:  u8,
}

// One page of the candidates of a pending dialog. next is the place of the
// whole list where the next page starts; more is false when no candidate
// that matches follows.
Picker_Page :: struct {
	dialog_serial:   u64,
	change_count:    u64,
	first:           u32,
	next:            u32,
	total:           u32,
	more:            bool,
	candidate_count: u32,
	candidates:      [PICKER_PAGE_CANDIDATES]Picker_Candidate,
}

// Dialog payload sent from the powerbox to the trusted Display role holder.
Dialog_Record :: struct {
	action_word:            u64,
	dialog_serial:          u64,
	request_serial:         u64,
	session_principal:      u64,
	asker_process_slot:     u32,
	asker_module_origin:    u64,
	asker_module_hash:      blake3.Hash,
	asker_label_bytes:      [MAX_NAME_BYTES]u8,
	asker_label_length:     u8,
	allow_per_item_ticks:   bool,
	allow_duration_choice:  bool,
	allow_always_duration:  bool,
	item_count:             u32,
	items:                  [MAX_REQUEST_ITEMS]Request_Item,
	picker_change_count:    u64,
	picker_candidate_total: u32, // The candidates of the whole list.
	picker_candidate_count: u32, // The candidates of the first page, below.
	picker_candidates:      [PICKER_PAGE_CANDIDATES]Picker_Candidate,
	record_hash:            blake3.Hash,
}

// Per-item decision carried inside a trusted Grant_Answer from the Display holder.
Item_Answer :: struct {
	decision_word:       u64,
	duration_word:       u64,
	picker_selected:     bool,
	picker_index:        u32, // The place of the pick in the whole list.
	picker_change_count: u64,
	picker_name_hash:    blake3.Hash,
}

// Trusted answer returned by the Display role holder after the principal acts.
Grant_Answer :: struct {
	dialog_serial:            u64,
	request_serial:           u64,
	dialog_record_hash:       blake3.Hash,
	display_holder_slot:      u32,
	input_origin_word:        u64,
	shown_timestamp_ms:       u64,
	input_press_timestamp_ms: u64,
	answer_timestamp_ms:      u64,
	arm_milliseconds:         u64, // The arm time that the display applied: the one of the principal. The core checks the times against consent_arm_milliseconds of it.
	never_ask_again:          bool,
	whole_plan_accepted:      bool,
	item_count:               u32,
	items:                    [MAX_REQUEST_ITEMS]Item_Answer,
}

// grant_answer_make gives the answer of a display to a dialog: its
// serials and hash, the slot of the display, where the input came from,
// the times, and the arm time that the display applied, the one of the
// principal (consent_arm_milliseconds of it). The display writes each
// answer with it, so no answer leaves the arm time out; the items and their
// decisions are the caller's.
grant_answer_make :: proc "contextless" (dialog: ^Dialog_Record, display_slot: u32, origin: Input_Origin, shown_ms, press_ms, answer_ms, arm_of_the_principal: u64) -> Grant_Answer {
	return {
		dialog_serial            = dialog.dialog_serial,
		request_serial           = dialog.request_serial,
		dialog_record_hash       = dialog.record_hash,
		display_holder_slot      = display_slot,
		input_origin_word        = u64(origin),
		shown_timestamp_ms       = shown_ms,
		input_press_timestamp_ms = press_ms,
		answer_timestamp_ms      = answer_ms,
		arm_milliseconds         = consent_arm_milliseconds(arm_of_the_principal),
		item_count               = dialog.item_count,
	}
}

// Border parsers: each converts a raw transport word into its closed enum,
// refusing unknown words and zero where zero means unset.

request_item_kind_from_word :: proc "contextless" (word: u64) -> (kind: Request_Item_Kind, ok: bool) {
	member := enum_word.member_of_word(Request_Item_Kind, word) or_return
	if member == .None {
		return .None, false
	}
	return member, true
}

grant_duration_from_word :: proc "contextless" (word: u64) -> (duration: Grant_Duration, ok: bool) {
	member := enum_word.member_of_word(Grant_Duration, word) or_return
	if member == .None {
		return .None, false
	}
	return member, true
}

item_decision_from_word :: proc "contextless" (word: u64) -> (decision: Item_Decision, ok: bool) {
	member := enum_word.member_of_word(Item_Decision, word) or_return
	if member == .None {
		return .None, false
	}
	return member, true
}

store_access_mode_from_word :: proc "contextless" (word: u64) -> (mode: Store_Access_Mode, ok: bool) {
	member := enum_word.member_of_word(Store_Access_Mode, word) or_return
	if member == .None {
		return .None, false
	}
	return member, true
}

dialog_action_from_word :: proc "contextless" (word: u64) -> (action: Dialog_Action, ok: bool) {
	member := enum_word.member_of_word(Dialog_Action, word) or_return
	if member == .None {
		return .None, false
	}
	return member, true
}

powerbox_refusal_from_word :: proc "contextless" (word: u64) -> (refusal: Powerbox_Refusal, ok: bool) {
	return enum_word.member_of_word(Powerbox_Refusal, word)
}

network_transport_from_word :: proc "contextless" (word: u64) -> (transport: Network_Transport, ok: bool) {
	member := enum_word.member_of_word(Network_Transport, word) or_return
	if member == .None {
		return .None, false
	}
	return member, true
}

grant_reason_from_word :: proc "contextless" (word: u64) -> (reason: Grant_Reason, ok: bool) {
	return enum_word.member_of_word(Grant_Reason, word)
}

input_origin_from_word :: proc "contextless" (word: u64) -> (origin: Input_Origin, ok: bool) {
	member := enum_word.member_of_word(Input_Origin, word) or_return
	if member == .None {
		return .None, false
	}
	return member, true
}

module_origin_from_word :: proc "contextless" (word: u64) -> (origin: Module_Origin, ok: bool) {
	member := enum_word.member_of_word(Module_Origin, word) or_return
	if member == .None {
		return .None, false
	}
	return member, true
}

service_ring_command_from_word :: proc "contextless" (word: u32) -> (command: Service_Ring_Command, ok: bool) {
	member := enum_word.member_of_word(Service_Ring_Command, u64(word)) or_return
	if member == .None {
		return .None, false
	}
	return member, true
}

network_endpoint_rights_from_word :: proc "contextless" (word: u64) -> (rights: Network_Endpoint_Rights, ok: bool) {
	if word == 0 || word & ~NETWORK_RIGHTS_KNOWN_MASK != 0 {
		return {}, false
	}
	result: Network_Endpoint_Rights
	if word & (u64(1) << u64(Network_Endpoint_Right.Connect)) != 0 {
		result += {.Connect}
	}
	if word & (u64(1) << u64(Network_Endpoint_Right.Listen)) != 0 {
		result += {.Listen}
	}
	return result, true
}

// grant_reason_allowed_for_kind reports whether the given structured reason is
// valid for the item kind. None is always allowed.
grant_reason_allowed_for_kind :: proc "contextless" (kind: Request_Item_Kind, reason: Grant_Reason) -> bool {
	if reason == .None {
		return true
	}
	switch kind {
	case .None:
		return false
	case .Network_Endpoint:
		switch reason {
		case .Fetch, .Send, .Serve:
			return true
		case .None, .Open, .Save, .Use:
			return false
		}
	case .Store_Share:
		switch reason {
		case .Open, .Save:
			return true
		case .None, .Fetch, .Send, .Serve, .Use:
			return false
		}
	case .Service_Connection:
		switch reason {
		case .Use:
			return true
		case .None, .Open, .Save, .Fetch, .Send, .Serve:
			return false
		}
	case .Plan_Difference:
		return false
	}
	return false
}

// network_port_valid refuses port 0 and reserved ports of system services.
network_port_valid :: proc "contextless" (port: u16) -> bool {
	if port == 0 {
		return false
	}
	for reserved in RESERVED_SYSTEM_PORTS {
		if port == reserved {
			return false
		}
	}
	return true
}

// ipv4_address_valid checks an IPv4 address for a Network_Endpoint item.
// Connect requires a non-zero, non-broadcast, non-loopback, non-link-local
// address. Pure Listen may leave ipv4_address as 0 to accept on the local port.
ipv4_address_valid :: proc "contextless" (address: u32, rights: Network_Endpoint_Rights) -> bool {
	if address == 0 {
		return .Listen in rights && .Connect not_in rights
	}
	if address == 0xFFFF_FFFF {
		return false
	}
	first_octet := address >> 24
	if first_octet == 0 || first_octet == 127 {
		return false
	}
	if (address >> 16) == 0xA9FE {
		return false
	}
	return true
}

// host_name_valid validates a DNS hostname or textual IPv4 literal: non-empty,
// valid UTF-8, bounded length, ASCII hostname labels separated by single dots,
// with no leading or trailing hyphen or dot.
host_name_valid :: proc "contextless" (bytes: []u8) -> bool {
	if len(bytes) == 0 || len(bytes) > MAX_HOST_BYTES {
		return false
	}
	if !text_encoding.text_valid(bytes) {
		return false
	}
	label_length := 0
	last_byte: u8 = 0
	for value in bytes {
		if value == '.' {
			if label_length == 0 || last_byte == '-' {
				return false
			}
			label_length = 0
			last_byte = value
			continue
		}
		is_letter := (value >= 'a' && value <= 'z') || (value >= 'A' && value <= 'Z')
		is_digit := value >= '0' && value <= '9'
		is_hyphen := value == '-'
		if !is_letter && !is_digit && !is_hyphen {
			return false
		}
		if label_length == 0 && is_hyphen {
			return false
		}
		label_length += 1
		if label_length > MAX_HOST_LABEL_BYTES {
			return false
		}
		last_byte = value
	}
	if label_length == 0 || last_byte == '-' {
		return false
	}
	return true
}

// service_name_is_requestable reports whether bytes name a service in the
// closed allowlist of services that a process can ask to connect to.
service_name_is_requestable :: proc "contextless" (bytes: []u8) -> bool {
	if len(bytes) == 0 || len(bytes) > MAX_NAME_BYTES {
		return false
	}
	if !text_encoding.identifier_valid(bytes) {
		return false
	}
	candidate := string(bytes)
	for allowed in REQUESTABLE_SERVICES {
		if candidate == allowed {
			return true
		}
	}
	return false
}

// picker_candidate_make builds a validated Picker_Candidate with its BLAKE3
// name hash for trusted pick verification.
picker_candidate_make :: proc "contextless" (name: string, store_id: u64) -> (candidate: Picker_Candidate, ok: bool) {
	raw := transmute([]u8)name
	if store_id == 0 || len(raw) == 0 || len(raw) > MAX_NAME_BYTES {
		return {}, false
	}
	if !text_encoding.display_text_valid(raw) {
		return {}, false
	}
	copy(candidate.name_bytes[:len(raw)], raw)
	candidate.name_length = u8(len(raw))
	candidate.name_hash = blake3.hash(candidate.name_bytes[:len(raw)])
	candidate.store_id = store_id
	return candidate, true
}

@(private = "file")
ascii_lower :: proc "contextless" (value: u8) -> u8 {
	if value >= 'A' && value <= 'Z' {
		return value + ('a' - 'A')
	}
	return value
}

@(private = "file")
ascii_bytes_equal_case_insensitive :: proc "contextless" (first, second: []u8) -> bool {
	if len(first) != len(second) {
		return false
	}
	for index in 0 ..< len(first) {
		if ascii_lower(first[index]) != ascii_lower(second[index]) {
			return false
		}
	}
	return true
}

@(private = "file")
bytes_equal :: proc "contextless" (first, second: []u8) -> bool {
	if len(first) != len(second) {
		return false
	}
	for index in 0 ..< len(first) {
		if first[index] != second[index] {
			return false
		}
	}
	return true
}

// request_item_same_target reports whether two validated Request_Item records
// refer to the same target object, used for duplicate detection within a batch
// and for already-held grant matching.
request_item_same_target :: proc "contextless" (first, second: ^Request_Item) -> bool {
	first_kind, first_ok := request_item_kind_from_word(first.kind_word)
	second_kind, second_ok := request_item_kind_from_word(second.kind_word)
	if !first_ok || !second_ok || first_kind != second_kind {
		return false
	}
	switch first_kind {
	case .None:
		return false
	case .Network_Endpoint:
		if first.port != second.port || first.transport_word != second.transport_word {
			return false
		}
		if first.host_length != 0 || second.host_length != 0 {
			if first.host_length != second.host_length {
				return false
			}
			if int(first.host_length) > MAX_HOST_BYTES {
				return false
			}
			return ascii_bytes_equal_case_insensitive(first.host_bytes[:first.host_length], second.host_bytes[:second.host_length])
		}
		return first.ipv4_address == second.ipv4_address
	case .Store_Share:
		return first.store_access_word == second.store_access_word &&
			first.reason_word == second.reason_word &&
			first.former_grant_serial == second.former_grant_serial
	case .Service_Connection:
		if first.service_name_length != second.service_name_length || int(first.service_name_length) > MAX_NAME_BYTES {
			return false
		}
		return bytes_equal(first.service_name_bytes[:first.service_name_length], second.service_name_bytes[:second.service_name_length])
	case .Plan_Difference:
		return true
	}
	return false
}

@(private = "file")
validate_single_request_item :: proc "contextless" (item: ^Request_Item, module_origin: Module_Origin) -> Powerbox_Refusal {
	kind, kind_ok := request_item_kind_from_word(item.kind_word)
	if !kind_ok {
		return .Invalid_Kind
	}
	reason, reason_ok := grant_reason_from_word(item.reason_word)
	if !reason_ok || !grant_reason_allowed_for_kind(kind, reason) {
		return .Invalid_Kind
	}

	switch kind {
	case .None:
		return .Invalid_Kind
	case .Network_Endpoint:
		duration, duration_ok := grant_duration_from_word(item.duration_word)
		if !duration_ok {
			return .Invalid_Duration
		}
		if module_origin == .Boot_Image && duration == .Always {
			return .Always_Forbidden_For_Boot_Module
		}
		if _, transport_ok := network_transport_from_word(item.transport_word); !transport_ok {
			return .Invalid_Kind
		}
		rights, rights_ok := network_endpoint_rights_from_word(item.network_rights_word)
		if !rights_ok {
			return .Invalid_Kind
		}
		if !network_port_valid(item.port) {
			return .Invalid_Host
		}
		if int(item.host_length) > MAX_HOST_BYTES {
			return .Invalid_Host
		}
		if item.host_length > 0 {
			if !host_name_valid(item.host_bytes[:item.host_length]) {
				return .Invalid_Host
			}
		} else {
			if !ipv4_address_valid(item.ipv4_address, rights) {
				return .Invalid_Host
			}
		}
		return .None
	case .Store_Share:
		duration, duration_ok := grant_duration_from_word(item.duration_word)
		if !duration_ok {
			return .Invalid_Duration
		}
		if module_origin == .Boot_Image && duration == .Always {
			return .Always_Forbidden_For_Boot_Module
		}
		if _, mode_ok := store_access_mode_from_word(item.store_access_word); !mode_ok {
			return .Invalid_Kind
		}
		return .None
	case .Service_Connection:
		duration, duration_ok := grant_duration_from_word(item.duration_word)
		if !duration_ok {
			return .Invalid_Duration
		}
		if module_origin == .Boot_Image && duration == .Always {
			return .Always_Forbidden_For_Boot_Module
		}
		if int(item.service_name_length) > MAX_NAME_BYTES {
			return .Invalid_Host
		}
		if !service_name_is_requestable(item.service_name_bytes[:item.service_name_length]) {
			return .Invalid_Host
		}
		return .None
	case .Plan_Difference:
		if item.duration_word != u64(Grant_Duration.None) {
			return .Invalid_Duration
		}
		if item.plan_hash == (blake3.Hash{}) {
			return .Invalid_Host
		}
		return .None
	}
	return .Invalid_Kind
}

// request_batch_validate strictly validates a Request_Batch at the border.
// Refuses missing window, empty batch, >MAX_REQUEST_ITEMS items, invalid enum
// words, invalid hosts/ports/UTF-8, duplicate items, mixed Plan_Difference
// batches, and Always grants for boot-image modules.
request_batch_validate :: proc "contextless" (batch: ^Request_Batch) -> (refusal: Powerbox_Refusal, item_index: u32) {
	if !batch.asker_has_window {
		return .No_Window, 0
	}
	if batch.request_serial == 0 || batch.asker_process_slot == 0 {
		return .Invalid_Kind, 0
	}
	origin, origin_ok := module_origin_from_word(batch.asker_module_origin)
	if !origin_ok {
		return .Invalid_Kind, 0
	}
	if batch.asker_module_hash == (blake3.Hash{}) {
		return .Invalid_Kind, 0
	}
	if int(batch.asker_label_length) == 0 || int(batch.asker_label_length) > MAX_NAME_BYTES {
		return .Invalid_Host, 0
	}
	if !text_encoding.display_text_valid(batch.asker_label_bytes[:batch.asker_label_length]) {
		return .Invalid_Host, 0
	}
	if batch.item_count == 0 {
		return .Empty_Batch, 0
	}
	if batch.item_count > MAX_REQUEST_ITEMS {
		return .Too_Many_Items, 0
	}

	has_plan_difference := false
	has_ordinary_item := false
	for index in u32(0) ..< batch.item_count {
		item := &batch.items[index]
		item_refusal := validate_single_request_item(item, origin)
		if item_refusal != .None {
			return item_refusal, index
		}
		kind, _ := request_item_kind_from_word(item.kind_word)
		if kind == .Plan_Difference {
			has_plan_difference = true
		} else {
			has_ordinary_item = true
		}
		if has_plan_difference && has_ordinary_item {
			return .Invalid_Kind, index
		}
		for earlier in u32(0) ..< index {
			if request_item_same_target(&batch.items[earlier], item) {
				return .Duplicate_Item, index
			}
		}
	}
	return .None, 0
}

@(private = "file")
Hash_Writer :: struct {
	buffer:   []u8,
	position: int,
	overflow: bool,
}

@(private = "file")
hash_write_byte :: proc "contextless" (hash_writer: ^Hash_Writer, value: u8) {
	if hash_writer.overflow || hash_writer.position >= len(hash_writer.buffer) {
		hash_writer.overflow = true
		return
	}
	hash_writer.buffer[hash_writer.position] = value
	hash_writer.position += 1
}

@(private = "file")
hash_write_u16 :: proc "contextless" (writer: ^Hash_Writer, value: u16) {
	if writer.overflow || len(writer.buffer) - writer.position < 2 {
		writer.overflow = true
		return
	}
	byte_order.write_u16_little_endian(writer.buffer, writer.position, value)
	writer.position += 2
}

@(private = "file")
hash_write_u32 :: proc "contextless" (writer: ^Hash_Writer, value: u32) {
	if writer.overflow || len(writer.buffer) - writer.position < 4 {
		writer.overflow = true
		return
	}
	byte_order.write_u32_little_endian(writer.buffer, writer.position, value)
	writer.position += 4
}

@(private = "file")
hash_write_u64 :: proc "contextless" (writer: ^Hash_Writer, value: u64) {
	if writer.overflow || len(writer.buffer) - writer.position < 8 {
		writer.overflow = true
		return
	}
	byte_order.write_u64_little_endian(writer.buffer, writer.position, value)
	writer.position += 8
}

@(private = "file")
hash_write_slice :: proc "contextless" (hash_writer: ^Hash_Writer, data: []u8) {
	hash_write_u32(hash_writer, u32(len(data)))
	if hash_writer.overflow || len(hash_writer.buffer) - hash_writer.position < len(data) {
		hash_writer.overflow = true
		return
	}
	for index in 0 ..< len(data) {
		hash_writer.buffer[hash_writer.position + index] = data[index]
	}
	hash_writer.position += len(data)
}

// dialog_record_hash computes the deterministic BLAKE3 digest of the canonical
// payload of a Dialog_Record (excluding record_hash itself).
dialog_record_hash :: proc "contextless" (dialog: ^Dialog_Record) -> (digest: blake3.Hash, refusal: Powerbox_Refusal) {
	if dialog.item_count > MAX_REQUEST_ITEMS {
		return {}, .Too_Many_Items
	}
	if dialog.picker_candidate_count > PICKER_PAGE_CANDIDATES {
		return {}, .Picker_Selection_Invalid
	}
	if int(dialog.asker_label_length) > MAX_NAME_BYTES {
		return {}, .Invalid_Host
	}

	buffer: [DIALOG_HASH_BUFFER_CAPACITY]u8
	writer := Hash_Writer{buffer = buffer[:]}
	tag := DIALOG_HASH_DOMAIN_TAG
	hash_write_slice(&writer, transmute([]u8)tag)
	hash_write_u64(&writer, dialog.action_word)
	hash_write_u64(&writer, dialog.dialog_serial)
	hash_write_u64(&writer, dialog.request_serial)
	hash_write_u64(&writer, dialog.session_principal)
	hash_write_u32(&writer, dialog.asker_process_slot)
	hash_write_u64(&writer, dialog.asker_module_origin)
	hash_write_slice(&writer, dialog.asker_module_hash[:])
	hash_write_slice(&writer, dialog.asker_label_bytes[:dialog.asker_label_length])
	hash_write_byte(&writer, dialog.allow_per_item_ticks ? 1 : 0)
	hash_write_byte(&writer, dialog.allow_duration_choice ? 1 : 0)
	hash_write_byte(&writer, dialog.allow_always_duration ? 1 : 0)
	hash_write_u32(&writer, dialog.item_count)

	for index in u32(0) ..< dialog.item_count {
		item := &dialog.items[index]
		if int(item.host_length) > MAX_HOST_BYTES || int(item.service_name_length) > MAX_NAME_BYTES {
			return {}, .Invalid_Host
		}
		hash_write_u64(&writer, item.kind_word)
		hash_write_u64(&writer, item.duration_word)
		hash_write_u64(&writer, item.reason_word)
		hash_write_u32(&writer, item.ipv4_address)
		hash_write_u16(&writer, item.port)
		hash_write_u64(&writer, item.transport_word)
		hash_write_u64(&writer, item.network_rights_word)
		hash_write_slice(&writer, item.host_bytes[:item.host_length])
		hash_write_u64(&writer, item.store_access_word)
		hash_write_slice(&writer, item.service_name_bytes[:item.service_name_length])
		hash_write_slice(&writer, item.plan_hash[:])
		hash_write_u64(&writer, item.former_grant_serial)
	}

	hash_write_u64(&writer, dialog.picker_change_count)
	hash_write_u32(&writer, dialog.picker_candidate_total)
	hash_write_u32(&writer, dialog.picker_candidate_count)
	for index in u32(0) ..< dialog.picker_candidate_count {
		candidate := &dialog.picker_candidates[index]
		if int(candidate.name_length) > MAX_NAME_BYTES {
			return {}, .Picker_Selection_Invalid
		}
		hash_write_slice(&writer, candidate.name_bytes[:candidate.name_length])
		hash_write_slice(&writer, candidate.name_hash[:])
		hash_write_u64(&writer, candidate.store_id)
		hash_write_u32(&writer, candidate.list_index)
	}

	if writer.overflow {
		return {}, .Too_Many_Items
	}
	return blake3.hash(buffer[:writer.position]), .None
}

// dialog_record_seal validates the structural fields of a Dialog_Record and
// populates its canonical record_hash.
dialog_record_seal :: proc "contextless" (dialog: ^Dialog_Record) -> Powerbox_Refusal {
	digest, hash_refusal := dialog_record_hash(dialog)
	if hash_refusal != .None {
		return hash_refusal
	}
	dialog.record_hash = digest
	refusal, _ := dialog_record_validate(dialog)
	return refusal
}

// dialog_record_validate checks a Dialog_Record at the trusted display border.
dialog_record_validate :: proc "contextless" (dialog: ^Dialog_Record) -> (refusal: Powerbox_Refusal, item_index: u32) {
	action, action_ok := dialog_action_from_word(dialog.action_word)
	if !action_ok {
		return .Invalid_Kind, 0
	}
	if dialog.dialog_serial == 0 {
		return .Invalid_Kind, 0
	}

	switch action {
	case .None:
		return .Invalid_Kind, 0
	case .Dismiss_Dialog:
		if dialog.item_count != 0 || dialog.picker_candidate_count != 0 {
			return .Invalid_Kind, 0
		}
		expected_hash, hash_refusal := dialog_record_hash(dialog)
		if hash_refusal != .None {
			return hash_refusal, 0
		}
		if dialog.record_hash != expected_hash {
			return .Untrusted_Answer, 0
		}
		return .None, 0
	case .Show_Grant_Dialog, .Show_Plan_Difference:
		if dialog.request_serial == 0 || dialog.asker_process_slot == 0 {
			return .Invalid_Kind, 0
		}
		origin, origin_ok := module_origin_from_word(dialog.asker_module_origin)
		if !origin_ok {
			return .Invalid_Kind, 0
		}
		if dialog.asker_module_hash == (blake3.Hash{}) {
			return .Invalid_Kind, 0
		}
		if int(dialog.asker_label_length) == 0 || int(dialog.asker_label_length) > MAX_NAME_BYTES {
			return .Invalid_Host, 0
		}
		if !text_encoding.display_text_valid(dialog.asker_label_bytes[:dialog.asker_label_length]) {
			return .Invalid_Host, 0
		}
		if origin == .Boot_Image && dialog.allow_always_duration {
			return .Always_Forbidden_For_Boot_Module, 0
		}
		if dialog.item_count == 0 {
			return .Empty_Batch, 0
		}
		if dialog.item_count > MAX_REQUEST_ITEMS {
			return .Too_Many_Items, 0
		}
		if dialog.picker_candidate_count > PICKER_PAGE_CANDIDATES || dialog.picker_candidate_count > dialog.picker_candidate_total {
			return .Picker_Selection_Invalid, 0
		}

		if action == .Show_Plan_Difference {
			// A plan difference applies whole or refuses whole: no per-item
			// ticks, no duration choice, and no picker candidates.
			if dialog.allow_per_item_ticks || dialog.allow_duration_choice || dialog.allow_always_duration {
				return .Invalid_Duration, 0
			}
			if dialog.picker_candidate_count != 0 || dialog.picker_candidate_total != 0 {
				return .Picker_Selection_Invalid, 0
			}
		}

		for index in u32(0) ..< dialog.item_count {
			item := &dialog.items[index]
			item_refusal := validate_single_request_item(item, origin)
			if item_refusal != .None {
				return item_refusal, index
			}
			kind, _ := request_item_kind_from_word(item.kind_word)
			if action == .Show_Plan_Difference && kind != .Plan_Difference {
				return .Invalid_Kind, index
			}
			if action == .Show_Grant_Dialog && kind == .Plan_Difference {
				return .Invalid_Kind, index
			}
			for earlier in u32(0) ..< index {
				if request_item_same_target(&dialog.items[earlier], item) {
					return .Duplicate_Item, index
				}
			}
		}

		if candidates_refusal, cand_index := picker_candidates_validate(dialog.picker_candidates[:dialog.picker_candidate_count], 0, dialog.picker_candidate_total); candidates_refusal != .None {
			return candidates_refusal, cand_index
		}

		expected_hash, hash_refusal := dialog_record_hash(dialog)
		if hash_refusal != .None {
			return hash_refusal, 0
		}
		if dialog.record_hash != expected_hash {
			return .Untrusted_Answer, 0
		}
		return .None, 0
	}
	return .Invalid_Kind, 0
}

// answer_record_validate strictly checks a Grant_Answer from the Display role
// holder against the Dialog_Record that was shown. Refuses non-Display callers,
// remote-display input, serial or hash mismatches, partial ticks on a plan
// difference, Always for boot modules, invalid enum words, and out-of-range or
// tampered picker selections.
answer_record_validate :: proc "contextless" (dialog: ^Dialog_Record, answer: ^Grant_Answer, trusted_display_slot: u32) -> (refusal: Powerbox_Refusal, item_index: u32) {
	dialog_refusal, bad_dialog_item := dialog_record_validate(dialog)
	if dialog_refusal != .None {
		return dialog_refusal, bad_dialog_item
	}
	action, _ := dialog_action_from_word(dialog.action_word)
	origin, _ := module_origin_from_word(dialog.asker_module_origin)

	if trusted_display_slot == 0 || answer.display_holder_slot != trusted_display_slot {
		return .Untrusted_Answer, 0
	}
	input_origin, input_ok := input_origin_from_word(answer.input_origin_word)
	if !input_ok || input_origin != .Local_Machine {
		return .Untrusted_Answer, 0
	}
	if answer.dialog_serial == 0 || answer.request_serial == 0 {
		return .Untrusted_Answer, 0
	}
	if answer.dialog_serial != dialog.dialog_serial || answer.request_serial != dialog.request_serial {
		return .Untrusted_Answer, 0
	}
	if answer.dialog_record_hash == (blake3.Hash{}) || answer.dialog_record_hash != dialog.record_hash {
		return .Untrusted_Answer, 0
	}
	if answer.item_count != dialog.item_count {
		return .Untrusted_Answer, 0
	}

	switch action {
	case .None, .Dismiss_Dialog:
		return .Untrusted_Answer, 0
	case .Show_Plan_Difference:
		for index in u32(0) ..< answer.item_count {
			item_ans := &answer.items[index]
			decision, dec_ok := item_decision_from_word(item_ans.decision_word)
			if !dec_ok {
				return .Untrusted_Answer, index
			}
			if item_ans.duration_word != u64(Grant_Duration.None) {
				return .Invalid_Duration, index
			}
			if item_ans.picker_selected {
				return .Picker_Selection_Invalid, index
			}
			if answer.whole_plan_accepted {
				if decision != .Granted {
					return .Untrusted_Answer, index
				}
			} else {
				if decision != .Refused && decision != .Expired {
					return .Untrusted_Answer, index
				}
			}
		}
		return .None, 0
	case .Show_Grant_Dialog:
		for index in u32(0) ..< answer.item_count {
			req_item := &dialog.items[index]
			item_ans := &answer.items[index]
			req_kind, _ := request_item_kind_from_word(req_item.kind_word)
			decision, dec_ok := item_decision_from_word(item_ans.decision_word)
			if !dec_ok {
				return .Untrusted_Answer, index
			}
			switch decision {
			case .None, .Held, .Invalid:
				// The Display holder cannot forge Held or Invalid outcomes.
				return .Untrusted_Answer, index
			case .Refused, .Expired:
				if item_ans.picker_selected {
					return .Picker_Selection_Invalid, index
				}
				if item_ans.duration_word != u64(Grant_Duration.None) {
					if _, dur_ok := grant_duration_from_word(item_ans.duration_word); !dur_ok {
						return .Invalid_Duration, index
					}
				}
			case .Granted:
				duration, dur_ok := grant_duration_from_word(item_ans.duration_word)
				if !dur_ok {
					return .Invalid_Duration, index
				}
				if (origin == .Boot_Image || !dialog.allow_always_duration) && duration == .Always {
					return .Always_Forbidden_For_Boot_Module, index
				}
				switch req_kind {
				case .None, .Plan_Difference:
					return .Invalid_Kind, index
				case .Store_Share:
					if !item_ans.picker_selected {
						return .Picker_Selection_Invalid, index
					}
					if dialog.picker_candidate_total == 0 || item_ans.picker_index >= dialog.picker_candidate_total {
						return .Picker_Selection_Invalid, index
					}
					if item_ans.picker_change_count != dialog.picker_change_count {
						return .Picker_Selection_Invalid, index
					}
					// A pick on the first page is checked here; a pick on a later
					// page is checked by the holder of the whole list against its
					// copy, with the same index, change count and name hash.
					for &shown in dialog.picker_candidates[:dialog.picker_candidate_count] {
						if shown.list_index == item_ans.picker_index && item_ans.picker_name_hash != shown.name_hash {
							return .Picker_Selection_Invalid, index
						}
					}
				case .Network_Endpoint, .Service_Connection:
					if item_ans.picker_selected {
						return .Picker_Selection_Invalid, index
					}
				}
			}
		}
		return .None, 0
	}
	return .Untrusted_Answer, 0
}

// picker_candidates_validate checks the candidates of one page: each a store,
// a name of display text with its hash, and places in the whole list that
// grow, from first on, under total.
picker_candidates_validate :: proc "contextless" (candidates: []Picker_Candidate, first: u32, total: u32) -> (refusal: Powerbox_Refusal, index: u32) {
	previous: u32 = 0
	for &cand, position in candidates {
		cand_index := u32(position)
		if cand.store_id == 0 || int(cand.name_length) == 0 || int(cand.name_length) > MAX_NAME_BYTES {
			return .Picker_Selection_Invalid, cand_index
		}
		if !text_encoding.display_text_valid(cand.name_bytes[:cand.name_length]) {
			return .Picker_Selection_Invalid, cand_index
		}
		if cand.name_hash != blake3.hash(cand.name_bytes[:cand.name_length]) {
			return .Picker_Selection_Invalid, cand_index
		}
		if cand.list_index < first || cand.list_index >= total || (position > 0 && cand.list_index <= previous) {
			return .Picker_Selection_Invalid, cand_index
		}
		previous = cand.list_index
	}
	return .None, 0
}

// picker_page_request_validate checks a request for a page at the border:
// a dialog serial, and a search text of UTF-8 no longer than a name.
picker_page_request_validate :: proc "contextless" (request: ^Picker_Page_Request) -> Powerbox_Refusal {
	if request.dialog_serial == 0 {
		return .Untrusted_Answer
	}
	if int(request.query_length) > MAX_NAME_BYTES || !text_encoding.text_valid(request.query_bytes[:request.query_length]) {
		return .Invalid_Host
	}
	return .None
}

// picker_page_validate checks a page that the trusted display reads: its
// counts against its capacity and the whole list, and each candidate.
picker_page_validate :: proc "contextless" (page: ^Picker_Page) -> (refusal: Powerbox_Refusal, index: u32) {
	if page.dialog_serial == 0 || page.candidate_count > PICKER_PAGE_CANDIDATES || page.first > page.total || page.next > page.total || page.next < page.first {
		return .Picker_Selection_Invalid, 0
	}
	return picker_candidates_validate(page.candidates[:page.candidate_count], page.first, page.total)
}

// picker_name_matches says if a candidate name holds the search text, with
// the case of ASCII folded. An empty search text matches each name.
picker_name_matches :: proc "contextless" (name: []u8, query: []u8) -> bool {
	if len(query) == 0 {
		return true
	}
	if len(query) > len(name) {
		return false
	}
	for start in 0 ..= len(name) - len(query) {
		if ascii_bytes_equal_case_insensitive(name[start:][:len(query)], query) {
			return true
		}
	}
	return false
}
