package boot_info

import "modus:contract/enum_word"
import "modus:contract/format_header"

// Browser machine live viewport resize control page (src/md/features/browser_machine.md).
//
// Placed in one trailing 4 KiB page right after BROWSER_RESIZE_MAX_BYTES of the
// browser machine framebuffer memory object. On real hardware and QEMU, no such
// magic page exists and the compositor ignores it completely.

// Format property: maximum live browser machine viewport size (1920x1200x32-bit
// BGRA = 9,216,000 bytes = 2250 4 KiB pages) plus one trailing control page.
BROWSER_RESIZE_MAX_WIDTH :: 1920
BROWSER_RESIZE_MAX_HEIGHT :: 1200
BROWSER_RESIZE_MIN_WIDTH :: 640
BROWSER_RESIZE_MIN_HEIGHT :: 400
BROWSER_RESIZE_MAX_BYTES :: BROWSER_RESIZE_MAX_WIDTH * BROWSER_RESIZE_MAX_HEIGHT * 4
BROWSER_RESIZE_MAX_PAGES :: BROWSER_RESIZE_MAX_BYTES / 4096
BROWSER_RESIZE_TOTAL_PAGES :: BROWSER_RESIZE_MAX_PAGES + 1

// The page starts with the row Browser_Resize of format_header: the host of
// the page and the kernel are two programs, so the compositor takes the
// page only with the magic and the version of this system.

// browser_resize_header_check is the one border of the header of the
// control page: the kernel and the compositor both take the page through
// it, so a host of another build is refused by its version.
browser_resize_header_check :: proc "contextless" (header: format_header.Header) -> (reading: format_header.Header_Reading, accepted: bool) {
	reading = format_header.header_check(header, .Browser_Resize)
	return reading, format_header.accepted(reading)
}

// Closed set of keyboard layout hints published by the browser host in
// Browser_Resize_Page. Values cross the shared control page, so they are
// explicit; browser_keyboard_layout_hint_of_word is their single border.
Browser_Keyboard_Layout_Hint :: enum u32 {
	None          = 0,
	United_States = 1,
	French        = 2,
}

// browser_keyboard_layout_hint_of_word converts the raw word from the browser
// control page into its enum member and refuses unknown values.
browser_keyboard_layout_hint_of_word :: proc "contextless" (word: u32) -> (hint: Browser_Keyboard_Layout_Hint, ok: bool) {
	return enum_word.member_of_word(Browser_Keyboard_Layout_Hint, u64(word))
}

Browser_Resize_Page :: struct {
	format:               format_header.Header, // 0:  The row Browser_Resize of format_header.
	max_width:            u32, // 12: Maximum pixel width backed by the framebuffer.
	max_height:           u32, // 16: Maximum pixel height backed by the framebuffer.
	req_width:            u32, // 20: Requested viewport width from the browser host.
	req_height:           u32, // 24: Requested viewport height from the browser host.
	req_seq:              u32, // 28: Monotonic sequence incremented by the browser host.
	ack_width:            u32, // 32: Active compositor width after full redraw.
	ack_height:           u32, // 36: Active compositor height after full redraw.
	ack_seq:              u32, // 40: Sequence written with .Release after screen.pixels is painted.
	frame_seq:            u32, // 44: Monotonic frame counter written with .Release after every draw().
	dirty_x:              u32, // 48: Left X of the bounding box painted in this frame.
	dirty_y:              u32, // 52: Top Y of the bounding box painted in this frame.
	dirty_w:              u32, // 56: Width of the bounding box painted in this frame.
	dirty_h:              u32, // 60: Height of the bounding box painted in this frame.
	desktop_width:        u32, // 64: Active compositor logical desktop width (for 1:1 pointer mapping).
	desktop_height:       u32, // 68: Active compositor logical desktop height (for 1:1 pointer mapping).
	keyboard_layout_hint: u32, // 72: Browser_Keyboard_Layout_Hint word written by the browser host.
	keyboard_layout_seq:  u32, // 76: Monotonic sequence written with .Release when keyboard_layout_hint updates.
}

#assert(size_of(Browser_Resize_Page) == 80)
#assert(offset_of(Browser_Resize_Page, format) == 0)
#assert(offset_of(Browser_Resize_Page, max_width) == 12)
#assert(offset_of(Browser_Resize_Page, max_height) == 16)
#assert(offset_of(Browser_Resize_Page, req_width) == 20)
#assert(offset_of(Browser_Resize_Page, req_height) == 24)
#assert(offset_of(Browser_Resize_Page, req_seq) == 28)
#assert(offset_of(Browser_Resize_Page, ack_width) == 32)
#assert(offset_of(Browser_Resize_Page, ack_height) == 36)
#assert(offset_of(Browser_Resize_Page, ack_seq) == 40)
#assert(offset_of(Browser_Resize_Page, frame_seq) == 44)
#assert(offset_of(Browser_Resize_Page, dirty_x) == 48)
#assert(offset_of(Browser_Resize_Page, dirty_y) == 52)
#assert(offset_of(Browser_Resize_Page, dirty_w) == 56)
#assert(offset_of(Browser_Resize_Page, dirty_h) == 60)
#assert(offset_of(Browser_Resize_Page, desktop_width) == 64)
#assert(offset_of(Browser_Resize_Page, desktop_height) == 68)
#assert(offset_of(Browser_Resize_Page, keyboard_layout_hint) == 72)
#assert(offset_of(Browser_Resize_Page, keyboard_layout_seq) == 76)
