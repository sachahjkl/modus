// Pure freestanding desktop layout state machines for system notifications
// and floating window edge snapping (src/md/features/desktop_to_browser.md).
// The workspaces are in internal:compositor/bar (src/md/features/workspaces.md).
//
// Zero dynamic allocations, zero kernel operations, strict closed-enum borders,
// and zero state mutation on any refusal.
package desktop_layout

import "modus:contract/enum_word"
import "modus:contract/notifications"

// Geometry rectangle in logical desktop pixels.
Rect :: struct {
	x:      i32,
	y:      i32,
	width:  i32,
	height: i32,
}

// The work area: the rectangle of the logical screen that the bar of the
// desktop does not cover, at whichever edge the bar is
// (src/md/features/bar_edge.md).
Work_Area :: struct {
	x:      i32,
	y:      i32,
	width:  i32,
	height: i32,
}

// ============================================================================
// 1. System Notifications (non-focus-stealing, unforgeable reserved corner)
// ============================================================================

MAX_NOTIFICATIONS :: 16
MAX_NOTIFICATIONS_PER_SENDER :: 4
MAX_NOTIFICATION_TITLE_BYTES :: 64
MAX_NOTIFICATION_BODY_BYTES :: 192
// The range of the time that a card shows is the one of the contract of
// the notifications: one fact, one number.
NOTIFICATION_MIN_TTL_MS :: notifications.SHOW_MILLISECONDS_LEAST
NOTIFICATION_MAX_TTL_MS :: notifications.SHOW_MILLISECONDS_MOST
NOTIFICATION_CARD_WIDTH :: i32(340)
NOTIFICATION_CARD_HEIGHT :: i32(72)
NOTIFICATION_CARD_GAP :: i32(8)
NOTIFICATION_CARD_MARGIN :: i32(12)

Notification_Refusal :: enum u8 {
	None                 = 0,
	Nil_State            = 1,
	Invalid_Sender       = 2,
	Empty_Title          = 3,
	Title_Too_Long       = 4,
	Body_Too_Long        = 5,
	Control_Byte_In_Text = 6,
	Invalid_Ttl          = 7,
	Backwards_Time       = 8,
	Sender_Quota_Full    = 9,
	Queue_Full           = 10,
	Not_Found            = 11,
}

Notification_Entry :: struct {
	active:        bool,
	id:            u64,
	sender_id:     u64,
	created_at_ms: u64,
	expires_at_ms: u64,
	title:         [MAX_NOTIFICATION_TITLE_BYTES]u8,
	title_len:     u16,
	body:          [MAX_NOTIFICATION_BODY_BYTES]u8,
	body_len:      u16,
}

Notification_Queue :: struct {
	entries:           [MAX_NOTIFICATIONS]Notification_Entry,
	active_count:      int,
	next_id:           u64,
	has_time:          bool,
	last_time_ms:      u64,
	focused_window_id: u64, // Preserved verbatim across every notification operation.
}

@(private = "file")
text_has_control_byte :: proc "contextless" (text: string) -> bool {
	bytes := transmute([]u8)text
	for b in bytes {
		if b < 0x20 || b == 0x7F {
			return true
		}
	}
	return false
}

notification_queue_init :: proc "contextless" (q: ^Notification_Queue, focused_window_id: u64) {
	if q == nil {
		return
	}
	q^ = {
		next_id           = 1,
		focused_window_id = focused_window_id,
	}
}

// notification_expire removes all notifications whose expires_at_ms <= now_ms.
// Never changes focused_window_id. Refuses backwards timestamps without mutation.
notification_expire :: proc "contextless" (q: ^Notification_Queue, now_ms: u64) -> (expired: int, refusal: Notification_Refusal) {
	if q == nil {
		return 0, .Nil_State
	}
	if q.has_time && now_ms < q.last_time_ms {
		return 0, .Backwards_Time
	}
	q.has_time = true
	q.last_time_ms = now_ms
	for &e in q.entries {
		if e.active && now_ms >= e.expires_at_ms {
			e = {}
			q.active_count -= 1
			expired += 1
		}
	}
	return expired, .None
}

// notification_post appends one system notification without changing focus.
notification_post :: proc "contextless" (
	q: ^Notification_Queue,
	sender_id: u64,
	title: string,
	body: string,
	ttl_ms: u64,
	now_ms: u64,
) -> (id: u64, refusal: Notification_Refusal) {
	if q == nil {
		return 0, .Nil_State
	}
	if sender_id == 0 {
		return 0, .Invalid_Sender
	}
	if len(title) == 0 {
		return 0, .Empty_Title
	}
	if len(title) > MAX_NOTIFICATION_TITLE_BYTES {
		return 0, .Title_Too_Long
	}
	if len(body) > MAX_NOTIFICATION_BODY_BYTES {
		return 0, .Body_Too_Long
	}
	if text_has_control_byte(title) || text_has_control_byte(body) {
		return 0, .Control_Byte_In_Text
	}
	if ttl_ms < NOTIFICATION_MIN_TTL_MS || ttl_ms > NOTIFICATION_MAX_TTL_MS {
		return 0, .Invalid_Ttl
	}
	if q.has_time && now_ms < q.last_time_ms {
		return 0, .Backwards_Time
	}
	if now_ms > max(u64) - ttl_ms {
		return 0, .Invalid_Ttl
	}

	// Expire stale notifications before checking quotas.
	_, _ = notification_expire(q, now_ms)

	sender_count := 0
	free_idx := -1
	for &e, i in q.entries {
		if !e.active {
			if free_idx < 0 {
				free_idx = i
			}
			continue
		}
		if e.sender_id == sender_id {
			sender_count += 1
		}
	}
	if sender_count >= MAX_NOTIFICATIONS_PER_SENDER {
		return 0, .Sender_Quota_Full
	}
	if free_idx < 0 {
		return 0, .Queue_Full
	}

	assigned := q.next_id
	if assigned == 0 {
		assigned = 1
	}
	q.next_id = assigned == max(u64) ? 1 : assigned + 1

	entry := &q.entries[free_idx]
	entry^ = {
		active        = true,
		id            = assigned,
		sender_id     = sender_id,
		created_at_ms = now_ms,
		expires_at_ms = now_ms + ttl_ms,
		title_len     = u16(len(title)),
		body_len      = u16(len(body)),
	}
	copy(entry.title[:], transmute([]u8)title)
	copy(entry.body[:], transmute([]u8)body)
	q.active_count += 1
	return assigned, .None
}

// notification_dismiss explicitly removes one notification by id without changing focus.
notification_dismiss :: proc "contextless" (q: ^Notification_Queue, id: u64) -> Notification_Refusal {
	if q == nil {
		return .Nil_State
	}
	if id == 0 {
		return .Not_Found
	}
	for &e in q.entries {
		if e.active && e.id == id {
			e = {}
			q.active_count -= 1
			return .None
		}
	}
	return .Not_Found
}

// notification_corner_rect computes the card rect for slot_rank (0-based)
// in the top-right corner of the work area.
notification_corner_rect :: proc "contextless" (area: Work_Area, slot_rank: int) -> (rect: Rect, ok: bool) {
	if !work_area_valid(area) || slot_rank < 0 || slot_rank >= MAX_NOTIFICATIONS {
		return {}, false
	}
	avail_w := area.width - 2 * NOTIFICATION_CARD_MARGIN
	if avail_w <= 0 {
		return {}, false
	}
	w := min(NOTIFICATION_CARD_WIDTH, avail_w)
	x := area.x + area.width - NOTIFICATION_CARD_MARGIN - w
	y := area.y + NOTIFICATION_CARD_MARGIN + i32(slot_rank) * (NOTIFICATION_CARD_HEIGHT + NOTIFICATION_CARD_GAP)
	if y + NOTIFICATION_CARD_HEIGHT > area.y + area.height {
		return {}, false
	}
	return Rect{x = x, y = y, width = w, height = NOTIFICATION_CARD_HEIGHT}, true
}

// ============================================================================
// 2. Floating Window Edge Snapping
// ============================================================================

Snap_Zone :: enum u8 {
	Floating    = 0,
	Left_Half   = 1,
	Right_Half  = 2,
	Top_Half    = 3,
	Bottom_Half = 4,
	Maximized   = 5,
	Minimized   = 6,
}

snap_zone_of_word :: proc "contextless" (word: u64) -> (zone: Snap_Zone, ok: bool) {
	return enum_word.member_of_word(Snap_Zone, word)
}

// snap_zone_is_half reports whether zone is one of the four half-screen snap
// zones (excluding Floating, Maximized, and Minimized).
snap_zone_is_half :: proc "contextless" (zone: Snap_Zone) -> bool {
	switch zone {
	case .Left_Half, .Right_Half, .Top_Half, .Bottom_Half:
		return true
	case .Floating, .Maximized, .Minimized:
		return false
	}
	return false
}

Window_Snap_State :: struct {
	zone:          Snap_Zone,
	current_rect:  Rect,
	floating_rect: Rect, // Preserved across snap/maximize/minimize transitions.
	has_floating:  bool,
}

// work_area_valid refuses a work area with no room, or with a corner
// before the screen.
work_area_valid :: proc "contextless" (area: Work_Area) -> bool {
	return area.x >= 0 && area.y >= 0 && area.width > 0 && area.height > 0
}

rect_valid :: proc "contextless" (r: Rect) -> bool {
	return r.width > 0 && r.height > 0
}

// snap_zone_rect computes the exact target rectangle for zone within area.
// Returns ok = false for .Floating, .Minimized, or invalid work areas.
snap_zone_rect :: proc "contextless" (area: Work_Area, zone: Snap_Zone) -> (rect: Rect, ok: bool) {
	if !work_area_valid(area) {
		return {}, false
	}
	half_w := area.width / 2
	half_h := area.height / 2
	if half_w <= 0 || half_h <= 0 {
		return {}, false
	}
	switch zone {
	case .Floating, .Minimized:
		return {}, false
	case .Left_Half:
		return Rect{x = area.x, y = area.y, width = half_w, height = area.height}, true
	case .Right_Half:
		return Rect{x = area.x + half_w, y = area.y, width = area.width - half_w, height = area.height}, true
	case .Top_Half:
		return Rect{x = area.x, y = area.y, width = area.width, height = half_h}, true
	case .Bottom_Half:
		return Rect{x = area.x, y = area.y + half_h, width = area.width, height = area.height - half_h}, true
	case .Maximized:
		return Rect{x = area.x, y = area.y, width = area.width, height = area.height}, true
	}
	return {}, false
}

// snap_zone_of_rect gives the zone of a work area whose rectangle is rect:
// a window that holds the frame of a half or of the whole work area is
// snapped there. ok is false for each other rectangle, and for a work area
// that work_area_valid refuses.
snap_zone_of_rect :: proc "contextless" (area: Work_Area, rect: Rect) -> (zone: Snap_Zone, ok: bool) {
	for candidate in ([5]Snap_Zone{.Left_Half, .Right_Half, .Top_Half, .Bottom_Half, .Maximized}) {
		if zone_rect, zone_ok := snap_zone_rect(area, candidate); zone_ok && zone_rect == rect {
			return candidate, true
		}
	}
	return .Floating, false
}

// window_snap_init initializes a floating window with its initial rectangle.
window_snap_init :: proc "contextless" (state: ^Window_Snap_State, initial: Rect) -> bool {
	if state == nil || !rect_valid(initial) {
		return false
	}
	state^ = {
		zone          = .Floating,
		current_rect  = initial,
		floating_rect = initial,
		has_floating  = true,
	}
	return true
}

// window_snap_apply transitions a window to target_zone, saving floating_rect
// when leaving .Floating and restoring floating_rect identically on unsnap.
// Refuses invalid inputs without mutating state.
window_snap_apply :: proc "contextless" (state: ^Window_Snap_State, area: Work_Area, target_zone: Snap_Zone) -> bool {
	if state == nil || !state.has_floating || !work_area_valid(area) {
		return false
	}
	switch target_zone {
	case .Floating:
		state.zone = .Floating
		state.current_rect = state.floating_rect
		return true
	case .Minimized:
		if state.zone == .Floating {
			state.floating_rect = state.current_rect
		}
		state.zone = .Minimized
		return true
	case .Left_Half, .Right_Half, .Top_Half, .Bottom_Half, .Maximized:
		target_rect, ok := snap_zone_rect(area, target_zone)
		if !ok {
			return false
		}
		if state.zone == .Floating {
			state.floating_rect = state.current_rect
		}
		state.zone = target_zone
		state.current_rect = target_rect
		return true
	}
	return false
}
