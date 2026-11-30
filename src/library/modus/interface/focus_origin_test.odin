#+build !freestanding
#+build !modus
package interface

import "core:testing"
import "modus:contract/accessibility"
import "modus:display"
import "modus:graphics"

// The outline of the focus follows the origin of the focus
// (src/md/features/accessibility.md, "The outline follows the origin of the
// focus"): a press of the pointer gives the focus and hides the outline, a
// key shows it, and the semantic tree marks the focus in both cases.

@(private = "file")
Origin_Memory :: struct {
	records: [512]Draw_Record,
	text:    [8192]u8,
	tree:    accessibility.Semantic_Tree,
}

@(private = "file")
FIRST_AREA :: Area{4, 4, 40, 20}
@(private = "file")
SECOND_AREA :: Area{56, 4, 40, 20}
@(private = "file")
FIELD_AREA :: Area{4, 40, 120, 24}

// What one frame of the scene gave: the results of its elements and the
// count of outline records around each one.
@(private = "file")
Origin_Frame :: struct {
	first, second, field:                   Element_Result,
	first_rings, second_rings, field_rings: int,
	focused_element:                        u32, // The element of the node that the semantic tree marks focused, or 0.
}

// rings_around counts the rectangles of the strong text that lie outside an
// area and touch the band of the outline around it.
@(private = "file")
rings_around :: proc(table: ^Draw_Table, area: Area) -> (count: int) {
	ring := focus_ring_area(area)
	for record in table.records[:table.record_count] {
		view := record_view(record)
		if !view.read || view.kind != .Rectangle || view.color != graphics.colors.text_strong {
			continue
		}
		inside_area := view.x < area.x + area.width && area.x < view.x + view.width && view.y < area.y + area.height && area.y < view.y + view.height
		inside_ring := view.x < ring.x + ring.width && ring.x < view.x + view.width && view.y < ring.y + ring.height && ring.y < view.y + view.height
		if inside_ring && !inside_area {
			count += 1
		}
	}
	return
}

// scene draws one frame with two buttons and a text field from the events
// already added to the input, then clears the input for the next frame.
@(private = "file")
scene :: proc(t: ^testing.T, memory: ^Origin_Memory, state: ^Interface_State, input: ^Input) -> (result: Origin_Frame) {
	table := Draw_Table{records = memory.records[:], text = memory.text[:]}
	typed: [16]u8
	count := copy(typed[:], "text")
	frame := frame_begin(&table, state, input)
	result.first = button(&frame, FIRST_AREA, identity("first"), "first")
	result.second = button(&frame, SECOND_AREA, identity("second"), "second")
	result.field = text_input(&frame, FIELD_AREA, identity("field"), typed[:], &count)
	frame_end(&frame)
	input_clear(input)
	result.first_rings = rings_around(&table, FIRST_AREA)
	result.second_rings = rings_around(&table, SECOND_AREA)
	result.field_rings = rings_around(&table, FIELD_AREA)
	refusal, _ := accessibility.semantic_tree_extract(table.records[:table.record_count], table.text[:table.text_count], &memory.tree)
	testing.expect_value(t, refusal, accessibility.Semantic_Tree_Refusal.None)
	if memory.tree.focused_node >= 0 {
		result.focused_element = memory.tree.nodes[memory.tree.focused_node].element
	}
	return
}

@(private = "file")
click :: proc(input: ^Input, area: Area) {
	x, y := area.x + area.width / 2, area.y + area.height / 2
	input_add(input, {kind = .Pointer, x = x, y = y, buttons = display.BUTTON_LEFT})
	input_add(input, {kind = .Pointer, x = x, y = y, buttons = 0})
}

@(private = "file")
key :: proc(input: ^Input, code: u32, character: rune = 0, modifiers: u32 = 0) -> bool {
	return input_add(input, {kind = .Key, pressed = true, code = code, character = character, modifiers = modifiers})
}

// A click gives the focus and no outline; Tab shows the outline on the next
// element; a click hides it again; the semantic focus is the same in both.
@(test)
a_click_gives_the_focus_without_the_outline :: proc(t: ^testing.T) {
	process_drawing_begin()
	memory := new(Origin_Memory)
	defer free(memory)
	state: Interface_State
	input: Input

	// The first frame builds the order of Tab: no focus, no outline.
	before := scene(t, memory, &state, &input)
	testing.expect_value(t, before.first_rings + before.second_rings + before.field_rings, 0)
	testing.expect_value(t, before.focused_element, u32(0))

	click(&input, FIRST_AREA)
	clicked := scene(t, memory, &state, &input)
	testing.expect(t, clicked.first.focused)
	testing.expect(t, !clicked.first.focus_ring_shown)
	testing.expect_value(t, clicked.first_rings, 0)
	testing.expect_value(t, state.focus_origin, Focus_Origin.Pointer)
	testing.expect_value(t, clicked.focused_element, u32(identity("first")))

	key(&input, KEY_TAB)
	tabbed := scene(t, memory, &state, &input)
	testing.expect(t, !tabbed.first.focused)
	testing.expect(t, tabbed.second.focused && tabbed.second.focus_ring_shown)
	testing.expect_value(t, tabbed.first_rings, 0)
	testing.expect_value(t, tabbed.second_rings, 4)
	testing.expect_value(t, tabbed.focused_element, u32(identity("second")))

	// A frame with no event keeps the origin: the outline stays.
	quiet := scene(t, memory, &state, &input)
	testing.expect_value(t, quiet.second_rings, 4)

	// A click on the element that has the focus hides its outline and
	// keeps the focus where it is.
	click(&input, SECOND_AREA)
	again := scene(t, memory, &state, &input)
	testing.expect(t, again.second.focused && !again.second.focus_ring_shown)
	testing.expect_value(t, again.second_rings, 0)
	testing.expect_value(t, again.focused_element, u32(identity("second")))

	// Shift+Tab walks back and shows the outline on the first.
	key(&input, KEY_TAB, 0, display.MODIFIER_SHIFT)
	back := scene(t, memory, &state, &input)
	testing.expect_value(t, back.first_rings, 4)
	testing.expect_value(t, back.second_rings, 0)
	testing.expect_value(t, back.focused_element, u32(identity("first")))
}

// Each key that reaches the interface shows the outline, as the browsers
// do; a shortcut with Control or Alt does not; Tab does with any modifier.
@(test)
the_keys_that_show_the_outline :: proc(t: ^testing.T) {
	process_drawing_begin()
	memory := new(Origin_Memory)
	defer free(memory)
	Case :: struct {
		name:      string,
		code:      u32,
		character: rune,
		modifiers: u32,
		shown:     bool,
	}
	cases := [?]Case{
		{"a character", 0x1E, 'a', 0, true},
		{"a capital, with Shift", 0x1E, 'A', display.MODIFIER_SHIFT, true},
		{"an arrow", display.KEY_RIGHT, 0, 0, true},
		{"Escape", display.KEY_ESCAPE, 0, 0, true},
		{"Control+C", 0x2E, 'c', display.MODIFIER_CONTROL, false},
		{"Alt+F", 0x21, 'f', display.MODIFIER_ALT, false},
		{"Control+Alt+Delete", display.KEY_DELETE, 0, display.MODIFIER_CONTROL | display.MODIFIER_ALT, false},
		{"Control+Tab", KEY_TAB, 0, display.MODIFIER_CONTROL, true},
	}
	for each in cases {
		state: Interface_State
		input: Input
		scene(t, memory, &state, &input)
		click(&input, FIELD_AREA)
		scene(t, memory, &state, &input)
		testing.expectf(t, key(&input, each.code, each.character, each.modifiers), "%s: the input refused the key", each.name)
		after := scene(t, memory, &state, &input)
		rings := after.first_rings + after.second_rings + after.field_rings
		testing.expectf(t, rings == (each.shown ? 4 : 0), "%s: %d outline records", each.name, rings)
		testing.expectf(t, state.focus_origin == (each.shown ? Focus_Origin.Keyboard : Focus_Origin.Pointer), "%s: the origin is %v", each.name, state.focus_origin)
		testing.expectf(t, after.focused_element != 0, "%s: the semantic tree lost the focus", each.name)
	}
}

// In one frame, the later of a press and a key sets the origin: the input
// keeps the order of the events.
@(test)
the_later_event_of_a_frame_sets_the_origin :: proc(t: ^testing.T) {
	process_drawing_begin()
	memory := new(Origin_Memory)
	defer free(memory)
	{
		state: Interface_State
		input: Input
		scene(t, memory, &state, &input)
		key(&input, 0x1E, 'a')
		click(&input, FIRST_AREA)
		origin, known := input.focus_origin.?
		testing.expect(t, known && origin == .Pointer)
		result := scene(t, memory, &state, &input)
		testing.expect(t, result.first.focused && !result.first.focus_ring_shown)
	}
	{
		state: Interface_State
		input: Input
		scene(t, memory, &state, &input)
		click(&input, FIRST_AREA)
		key(&input, 0x1E, 'a')
		origin, known := input.focus_origin.?
		testing.expect(t, known && origin == .Keyboard)
		result := scene(t, memory, &state, &input)
		testing.expect(t, result.first.focused && result.first.focus_ring_shown)
	}
}

// origin_of gives the origin that the input of a frame holds, and whether
// an event of the frame set one.
@(private = "file")
origin_of :: proc(input: ^Input) -> (origin: Focus_Origin, known: bool) {
	return input.focus_origin.?
}

// The events that move nothing leave the origin as it was: a key that goes
// up, a key past the capacity of the frame, a move of the pointer with no
// press, a release, the wheel. A right press is a press of the pointer.
@(test)
the_events_that_leave_the_origin :: proc(t: ^testing.T) {
	input: Input
	_, known := origin_of(&input)
	testing.expect(t, !known)
	input_add(&input, {kind = .Pointer, x = 3, y = 3})
	input_add(&input, {kind = .Pointer, x = 9, y = 9, wheel = 2})
	_, known = origin_of(&input)
	testing.expect(t, !known)
	testing.expect(t, !input_add(&input, {kind = .Key, pressed = false, code = KEY_TAB}))
	_, known = origin_of(&input)
	testing.expect(t, !known)

	for _ in 0 ..< KEY_CAPACITY {
		testing.expect(t, key(&input, 0x1E, 'a'))
	}
	origin: Focus_Origin
	origin, known = origin_of(&input)
	testing.expect(t, known && origin == .Keyboard)
	input_add(&input, {kind = .Pointer, x = 9, y = 9, buttons = display.BUTTON_RIGHT})
	origin, known = origin_of(&input)
	testing.expect(t, known && origin == .Pointer)
	// The key past the capacity waits in the ring of the window for the next
	// frame: it sets nothing in this one.
	testing.expect(t, !key(&input, 0x1E, 'a'))
	origin, known = origin_of(&input)
	testing.expect(t, known && origin == .Pointer)
	// A button that stays held is no new press; its release neither.
	input_clear(&input)
	_, known = origin_of(&input)
	testing.expect(t, !known)
	input_add(&input, {kind = .Pointer, x = 10, y = 10, buttons = display.BUTTON_RIGHT})
	input_add(&input, {kind = .Pointer, x = 10, y = 10, buttons = 0})
	_, known = origin_of(&input)
	testing.expect(t, !known)

	// A frame with no event leaves the origin of the state.
	state := Interface_State{focus_origin = .Keyboard}
	records: [8]Draw_Record
	table := Draw_Table{records = records[:]}
	frame := frame_begin(&table, &state, &input)
	frame_end(&frame)
	testing.expect_value(t, state.focus_origin, Focus_Origin.Keyboard)
}

// The palette that goes to an act name moves the focus with no pointer: the
// outline shows. An act name that no element named changes nothing.
@(test)
a_move_of_the_focus_by_the_palette_shows_the_outline :: proc(t: ^testing.T) {
	process_drawing_begin()
	memory := new(Origin_Memory)
	defer free(memory)
	state: Interface_State
	input: Input
	scene(t, memory, &state, &input)
	click(&input, FIRST_AREA)
	scene(t, memory, &state, &input)
	testing.expect_value(t, state.focus_origin, Focus_Origin.Pointer)

	table := Draw_Table{records = memory.records[:], text = memory.text[:]}
	frame := frame_begin(&table, &state, &input)
	button(&frame, FIRST_AREA, identity("first"), "first")
	button(&frame, SECOND_AREA, identity("second"), "second")
	element_act_name(&frame, identity("second"), "test.go:second")
	frame_end(&frame)
	input_clear(&input)

	_, found := focus_by_act_name(&state, display.act_name_hash("test.go:nothing"))
	testing.expect(t, !found)
	testing.expect_value(t, state.focus, identity("first"))
	testing.expect_value(t, state.focus_origin, Focus_Origin.Pointer)

	_, found = focus_by_act_name(&state, display.act_name_hash("test.go:second"))
	testing.expect(t, found)
	after := scene(t, memory, &state, &input)
	testing.expect(t, after.second.focused && after.second.focus_ring_shown)
	testing.expect_value(t, after.second_rings, 4)
	testing.expect_value(t, after.first_rings, 0)
	testing.expect_value(t, after.focused_element, u32(identity("second")))
}
