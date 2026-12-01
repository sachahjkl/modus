#+build !freestanding
package bar

import "core:testing"

@(test)
workspace_of_key_refuses_each_character_but_the_four_digits :: proc(t: ^testing.T) {
	for character in ([?]rune{'0', '5', '9', '%', ')', 'a', ' ', 0, -1, max(rune)}) {
		_, ok := workspace_of_key(character)
		testing.expect(t, !ok)
	}
	expected := [?]Workspace{.One, .Two, .Three, .Four}
	for character, place in "1234" {
		workspace, ok := workspace_of_key(character)
		testing.expect(t, ok)
		testing.expect_value(t, workspace, expected[place])
	}
	for character, place in "!@#$" {
		workspace, ok := workspace_of_key(character)
		testing.expect(t, ok)
		testing.expect_value(t, workspace, expected[place])
	}
	testing.expect_value(t, workspace_number(.One), 1)
	testing.expect_value(t, workspace_number(.Four), 4)
}

@(test)
workspace_order_refuses_a_short_result_and_an_unknown_index_with_nothing_written :: proc(t: ^testing.T) {
	workspace_of := [?]Workspace{.One, .Two, .One}
	order := [?]int{0, 1, 2}
	short := [2]int{7, 7}
	testing.expect(t, !workspace_order(order[:], workspace_of[:], .One, short[:]))
	testing.expect_value(t, short, [2]int{7, 7})
	for unknown in ([?]int{-1, len(workspace_of), max(int)}) {
		bad := [?]int{0, unknown, 2}
		result := [3]int{7, 7, 7}
		testing.expect(t, !workspace_order(bad[:], workspace_of[:], .One, result[:]))
		testing.expect_value(t, result, [3]int{7, 7, 7})
	}
}

@(test)
workspace_order_puts_the_shown_workspace_in_front_and_keeps_each_order :: proc(t: ^testing.T) {
	// No window: nothing to order.
	empty: [0]int
	testing.expect(t, workspace_order(empty[:], nil, .One, nil))
	// From the back: 0 on Two, 1 on One, 2 on Two, 3 on One, 4 on Three.
	workspace_of := [?]Workspace{.Two, .One, .Two, .One, .Three}
	order := [?]int{0, 1, 2, 3, 4}
	result: [5]int
	testing.expect(t, workspace_order(order[:], workspace_of[:], .Two, result[:]))
	// The window 2 had the focus on Two: it is in front again.
	testing.expect_value(t, result, [5]int{1, 3, 4, 0, 2})
	testing.expect(t, workspace_order(order[:], workspace_of[:], .One, result[:]))
	testing.expect_value(t, result, [5]int{0, 2, 4, 1, 3})
	// A workspace with no window: the order stays, and its last window is
	// of another workspace.
	testing.expect(t, workspace_order(order[:], workspace_of[:], .Four, result[:]))
	testing.expect_value(t, result, [5]int{0, 1, 2, 3, 4})
	// A result longer than the order keeps its rest.
	longer := [6]int{9, 9, 9, 9, 9, 9}
	testing.expect(t, workspace_order(order[:], workspace_of[:], .Three, longer[:]))
	testing.expect_value(t, longer, [6]int{0, 1, 2, 3, 4, 9})
}
