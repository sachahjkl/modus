#+build !freestanding
#+build !modus
package desktop_layout

import "core:testing"

@(test)
notifications_never_steal_focus_and_enforce_quotas :: proc(t: ^testing.T) {
	q: Notification_Queue
	notification_queue_init(&q, 42)

	// Refusal edges: nil, sender 0, empty title, control byte, bad TTL, backwards time.
	_, r := notification_post(nil, 1, "hi", "body", 5_000, 100)
	testing.expect_value(t, r, Notification_Refusal.Nil_State)
	_, r = notification_post(&q, 0, "hi", "body", 5_000, 100)
	testing.expect_value(t, r, Notification_Refusal.Invalid_Sender)
	_, r = notification_post(&q, 1, "", "body", 5_000, 100)
	testing.expect_value(t, r, Notification_Refusal.Empty_Title)
	_, r = notification_post(&q, 1, "bad\ntitle", "body", 5_000, 100)
	testing.expect_value(t, r, Notification_Refusal.Control_Byte_In_Text)
	_, r = notification_post(&q, 1, "ok", "body", NOTIFICATION_MIN_TTL_MS - 1, 100)
	testing.expect_value(t, r, Notification_Refusal.Invalid_Ttl)
	_, r = notification_post(&q, 1, "ok", "body", NOTIFICATION_MAX_TTL_MS + 1, 100)
	testing.expect_value(t, r, Notification_Refusal.Invalid_Ttl)
	testing.expect_value(t, q.focused_window_id, u64(42))

	// Post up to per-sender quota (4), 5th refused; focus remains 42.
	ids: [MAX_NOTIFICATIONS_PER_SENDER]u64
	for i in 0 ..< MAX_NOTIFICATIONS_PER_SENDER {
		id, post_r := notification_post(&q, 7, "build", "done", 5_000, 1_000)
		testing.expect_value(t, post_r, Notification_Refusal.None)
		testing.expect(t, id != 0)
		ids[i] = id
	}
	_, r = notification_post(&q, 7, "build", "spam", 5_000, 1_000)
	testing.expect_value(t, r, Notification_Refusal.Sender_Quota_Full)
	testing.expect_value(t, q.focused_window_id, u64(42))

	// Backwards time refused without mutating queue.
	_, r = notification_expire(&q, 999)
	testing.expect_value(t, r, Notification_Refusal.Backwards_Time)
	testing.expect_value(t, q.active_count, MAX_NOTIFICATIONS_PER_SENDER)

	// Explicit dismiss frees a slot without changing focus.
	testing.expect_value(t, notification_dismiss(&q, ids[0]), Notification_Refusal.None)
	testing.expect_value(t, notification_dismiss(&q, ids[0]), Notification_Refusal.Not_Found)
	testing.expect_value(t, q.active_count, MAX_NOTIFICATIONS_PER_SENDER - 1)
	testing.expect_value(t, q.focused_window_id, u64(42))

	// Expiry at exact expires_at_ms clears remaining notifications.
	expired, exp_r := notification_expire(&q, 6_000)
	testing.expect_value(t, exp_r, Notification_Refusal.None)
	testing.expect_value(t, expired, MAX_NOTIFICATIONS_PER_SENDER - 1)
	testing.expect_value(t, q.active_count, 0)
	testing.expect_value(t, q.focused_window_id, u64(42))

	// Corner placement stays below top bar and inside screen bounds.
	area := Work_Area{x = 0, y = 32, width = 1920, height = 1048}
	card0, ok0 := notification_corner_rect(area, 0)
	testing.expect(t, ok0)
	testing.expect(t, card0.y == 44 && card0.x + card0.width == 1920 - NOTIFICATION_CARD_MARGIN)
	_, bad_ok := notification_corner_rect(area, -1)
	testing.expect(t, !bad_ok)
}

@(test)
window_snapping_saves_and_restores_floating_geometry :: proc(t: ^testing.T) {
	_, bad_zone := snap_zone_of_word(99)
	testing.expect(t, !bad_zone)
	z, ok_zone := snap_zone_of_word(u64(Snap_Zone.Left_Half))
	testing.expect(t, ok_zone && z == .Left_Half)

	area := Work_Area{x = 0, y = 32, width = 1920, height = 1048}
	initial := Rect{x = 120, y = 80, width = 800, height = 600}
	s: Window_Snap_State
	testing.expect(t, !window_snap_init(&s, Rect{0, 0, 0, 100}))
	testing.expect(t, window_snap_init(&s, initial))

	// Left half, right half, top half, bottom half, maximize, minimize, then restore.
	testing.expect(t, window_snap_apply(&s, area, .Left_Half))
	testing.expect_value(t, s.current_rect, Rect{0, 32, 960, 1048})
	testing.expect(t, window_snap_apply(&s, area, .Right_Half))
	testing.expect_value(t, s.current_rect, Rect{960, 32, 960, 1048})
	testing.expect(t, window_snap_apply(&s, area, .Top_Half))
	testing.expect_value(t, s.current_rect, Rect{0, 32, 1920, 524})
	testing.expect(t, window_snap_apply(&s, area, .Bottom_Half))
	testing.expect_value(t, s.current_rect, Rect{0, 556, 1920, 524})
	testing.expect(t, window_snap_apply(&s, area, .Maximized))
	testing.expect_value(t, s.current_rect, Rect{0, 32, 1920, 1048})
	testing.expect(t, window_snap_apply(&s, area, .Minimized))
	testing.expect_value(t, s.zone, Snap_Zone.Minimized)
	testing.expect(t, window_snap_apply(&s, area, .Floating))
	testing.expect_value(t, s.current_rect, initial)

	// Invalid work area refused without mutation.
	testing.expect(t, !window_snap_apply(&s, Work_Area{0, 32, 0, 1048}, .Maximized))
	testing.expect_value(t, s.zone, Snap_Zone.Floating)
	testing.expect_value(t, s.current_rect, initial)
}

// The work area of a bar at each edge: the zones and the corner of the
// notifications stay inside it, and a work area with no room, or with a
// corner before the screen, is refused with nothing changed.
@(test)
work_area_at_each_edge_holds_the_zones_and_the_notifications :: proc(t: ^testing.T) {
	refused := [?]Work_Area{{0, 0, 0, 768}, {0, 0, 1024, 0}, {-1, 0, 1024, 768}, {0, -1, 1024, 768}, {0, 0, -5, 768}, {0, 0, 1024, min(i32)}}
	for area in refused {
		testing.expect(t, !work_area_valid(area))
		_, zone_ok := snap_zone_rect(area, .Maximized)
		testing.expect(t, !zone_ok)
		_, card_ok := notification_corner_rect(area, 0)
		testing.expect(t, !card_ok)
	}
	// A work area of one pixel has no half.
	_, half_ok := snap_zone_rect(Work_Area{96, 0, 1, 1}, .Left_Half)
	testing.expect(t, !half_ok)

	left_bar := Work_Area{x = 96, y = 0, width = 1280 - 96, height = 768}
	right_bar := Work_Area{x = 0, y = 0, width = 1280 - 96, height = 768}
	bottom_bar := Work_Area{x = 0, y = 0, width = 1280, height = 768 - 32}
	for area in ([3]Work_Area{left_bar, right_bar, bottom_bar}) {
		testing.expect(t, work_area_valid(area))
		maximized, ok := snap_zone_rect(area, .Maximized)
		testing.expect(t, ok)
		testing.expect_value(t, maximized, Rect{area.x, area.y, area.width, area.height})
		left_half, _ := snap_zone_rect(area, .Left_Half)
		right_half, _ := snap_zone_rect(area, .Right_Half)
		testing.expect_value(t, left_half.x, area.x)
		testing.expect_value(t, right_half.x + right_half.width, area.x + area.width)
		testing.expect_value(t, left_half.x + left_half.width, right_half.x)
		bottom_half, _ := snap_zone_rect(area, .Bottom_Half)
		testing.expect_value(t, bottom_half.y + bottom_half.height, area.y + area.height)
		card, card_ok := notification_corner_rect(area, 0)
		testing.expect(t, card_ok)
		testing.expect_value(t, card.x + card.width, area.x + area.width - NOTIFICATION_CARD_MARGIN)
		testing.expect_value(t, card.y, area.y + NOTIFICATION_CARD_MARGIN)
	}
	// A rectangle of a zone gives the zone back; one pixel off, or a work
	// area that is refused, gives none.
	for zone in ([5]Snap_Zone{.Left_Half, .Right_Half, .Top_Half, .Bottom_Half, .Maximized}) {
		rect, _ := snap_zone_rect(left_bar, zone)
		found, found_ok := snap_zone_of_rect(left_bar, rect)
		testing.expect(t, found_ok && found == zone)
		moved := rect
		moved.x += 1
		_, moved_ok := snap_zone_of_rect(left_bar, moved)
		testing.expect(t, !moved_ok)
		_, refused_ok := snap_zone_of_rect(Work_Area{0, 0, 0, 768}, rect)
		testing.expect(t, !refused_ok)
	}
	// The last card that fits the height of the work area, then the one past it.
	short := Work_Area{x = 0, y = 32, width = 400, height = NOTIFICATION_CARD_MARGIN + NOTIFICATION_CARD_HEIGHT}
	_, first_ok := notification_corner_rect(short, 0)
	_, second_ok := notification_corner_rect(short, 1)
	testing.expect(t, first_ok && !second_ok)
	// snap_zone_is_half classifies only the four half zones.
	for zone in Snap_Zone {
		expected := zone == .Left_Half || zone == .Right_Half || zone == .Top_Half || zone == .Bottom_Half
		testing.expect_value(t, snap_zone_is_half(zone), expected)
	}
}
