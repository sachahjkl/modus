#+build !freestanding
package bar

import "core:testing"

// The time between the two presses: 0, exactly the bound, and one past it.
// A clock that went back gives no double press.
@(test)
a_double_press_ends_at_its_time_bound :: proc(t: ^testing.T) {
	cases := [?]struct {
		second:   u64,
		expected: bool,
	}{{1000, true}, {1000 + DOUBLE_PRESS_MILLISECONDS, true}, {1000 + DOUBLE_PRESS_MILLISECONDS + 1, false}, {999, false}, {max(u64), false}}
	for item in cases {
		state: Double_Press
		testing.expect(t, !double_press_take(&state, 1000, 50, 10, 3))
		testing.expectf(t, double_press_take(&state, item.second, 50, 10, 3) == item.expected, "a second press at %d after a first at 1000", item.second)
	}
}

// The distance between the two presses on each axis: the bound, and one
// past it, in each direction.
@(test)
a_double_press_ends_at_its_distance_bound :: proc(t: ^testing.T) {
	cases := [?]struct {
		dx, dy:   int,
		expected: bool,
	}{
		{0, 0, true},
		{PRESS_STILL_DISTANCE, 0, true},
		{-PRESS_STILL_DISTANCE, PRESS_STILL_DISTANCE, true},
		{PRESS_STILL_DISTANCE + 1, 0, false},
		{0, -PRESS_STILL_DISTANCE - 1, false},
		{-PRESS_STILL_DISTANCE - 1, -PRESS_STILL_DISTANCE - 1, false},
	}
	for item in cases {
		state: Double_Press
		testing.expect(t, !double_press_take(&state, 0, 100, 100, 1))
		testing.expectf(t, double_press_take(&state, 10, 100 + item.dx, 100 + item.dy, 1) == item.expected, "a second press %d, %d away", item.dx, item.dy)
	}
}

// A press on another window starts a new pair; a double press disarms, so
// the third press is a first press; a press with no first press is never a
// double press.
@(test)
a_double_press_needs_one_window_and_starts_again_after_it :: proc(t: ^testing.T) {
	state: Double_Press
	testing.expect(t, !double_press_take(&state, 0, 5, 5, 0))
	testing.expect(t, !double_press_take(&state, 10, 5, 5, 1)) // Another window.
	testing.expect(t, double_press_take(&state, 20, 5, 5, 1))
	testing.expect(t, !state.armed)
	testing.expect(t, !double_press_take(&state, 30, 5, 5, 1)) // The third press.
	testing.expect(t, double_press_take(&state, 40, 5, 5, 1))
	forgotten: Double_Press
	testing.expect(t, !double_press_take(&forgotten, 0, 0, 0, 0)) // The zero state with the zero window is no first press.
}

// The hold of the title after the restore: a hold outside the maximized
// window, or a width that is no width, gives the left edge; the edges of
// the title give the edges of the restored title.
@(test)
the_hold_of_a_restored_title_keeps_its_part :: proc(t: ^testing.T) {
	testing.expect_value(t, restored_hold_x(0, 1536, 640), 0)
	testing.expect_value(t, restored_hold_x(768, 1536, 640), 320)
	testing.expect_value(t, restored_hold_x(1535, 1536, 640), 639)
	testing.expect_value(t, restored_hold_x(1536, 1536, 640), 0) // One past the window.
	testing.expect_value(t, restored_hold_x(-1, 1536, 640), 0)
	testing.expect_value(t, restored_hold_x(10, 0, 640), 0)
	testing.expect_value(t, restored_hold_x(10, 1536, 0), 0)
	testing.expect_value(t, restored_hold_x(10, -5, 640), 0)
}

@(test)
fixed_windows_hide_maximize_and_resizable_windows_show_all_controls :: proc(t: ^testing.T) {
	// Resizable window shows Close, Maximize, and Minimize in order.
	resizable := title_buttons_layout(100, 400, 2, 24, 28, 40, 28, true, false)
	testing.expect(t, resizable.has_maximize)
	testing.expect(t, resizable.has_minimize)
	testing.expect_value(t, resizable.close_x, 100 + 400 - 2 - 24)
	testing.expect_value(t, resizable.maximize_x, resizable.close_x - 28)
	testing.expect_value(t, resizable.minimize_x, resizable.maximize_x - 28)
	testing.expect_value(t, title_button_hit(resizable, 50, 24, 24, 28, resizable.close_x + 4, 60), Title_Button.Close)
	testing.expect_value(t, title_button_hit(resizable, 50, 24, 24, 28, resizable.maximize_x + 4, 60), Title_Button.Maximize)
	testing.expect_value(t, title_button_hit(resizable, 50, 24, 24, 28, resizable.minimize_x + 4, 60), Title_Button.Minimize)
	testing.expect_value(t, title_button_hit(resizable, 50, 24, 24, 28, resizable.minimize_x - 1, 60), Title_Button.None)

	// Fixed window hides Maximize, places Minimize beside Close, and widens title room.
	fixed := title_buttons_layout(100, 400, 2, 24, 28, 40, 28, false, false)
	testing.expect(t, !fixed.has_maximize)
	testing.expect(t, fixed.has_minimize)
	testing.expect_value(t, fixed.close_x, resizable.close_x)
	testing.expect_value(t, fixed.minimize_x, fixed.close_x - 28)
	testing.expect_value(t, fixed.title_room, resizable.title_room + 28)
	// Clicking where Maximize was on a resizable window hits Minimize on a fixed window.
	testing.expect_value(t, title_button_hit(fixed, 50, 24, 24, 28, resizable.maximize_x + 4, 60), Title_Button.Minimize)
	// Clicking where Minimize was on a resizable window hits title area (.None) on a fixed window.
	testing.expect_value(t, title_button_hit(fixed, 50, 24, 24, 28, resizable.minimize_x + 4, 60), Title_Button.None)

	// Very narrow fixed window hides Minimize too when it would collide with icon/title.
	narrow := title_buttons_layout(100, 90, 2, 24, 28, 40, 28, false, false)
	testing.expect(t, !narrow.has_maximize)
	testing.expect(t, !narrow.has_minimize)
	testing.expect_value(t, title_button_hit(narrow, 50, 24, 24, 28, narrow.close_x + 2, 60), Title_Button.Close)
	testing.expect_value(t, title_button_hit(narrow, 50, 24, 24, 28, narrow.minimize_x + 2, 60), Title_Button.None)
}
