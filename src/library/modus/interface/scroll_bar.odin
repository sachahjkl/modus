package interface

import "modus:contract/draw_record"
import "modus:graphics"

// The scroll bar (docs/INTERFACE.md, "4.1 The scroll bar"): the one
// drawing of a scroll bar of the system. Its look is in the design rules
// (docs/DESIGN.md, "The scroll bar"). Its sizes and its colors are the
// table of src/library/modus/graphics/scroll_bar.odin, which the site reads too. A process gives the range that it shows and
// takes the new first unit: the element holds the pointer on the arrow
// buttons, on the track and on the thumb.

SCROLL_BAR_THICKNESS :: graphics.SCROLL_BAR_THICKNESS // The width that a caller keeps for a vertical bar, and the height for a horizontal one.

// Which way a scroll bar goes.
Scroll_Bar_Direction :: enum u8 {
	Vertical, // From the top down. Its gradients go from the left to the right.
	Horizontal, // From the left to the right. Its gradients go from the top down.
}

// The parts of a scroll bar that the pointer can be on.
Scroll_Bar_Part :: enum u8 {
	None,
	Arrow_Back, // The arrow button at the start: up, or left.
	Arrow_Forward, // The arrow button at the end: down, or right.
	Track_Back, // The track before the thumb.
	Track_Forward, // The track after the thumb.
	Thumb,
}

// What a scroll bar shows, in units of the caller (lines, rows, pixels).
Scroll_Range :: struct {
	total:   int, // The units of the whole content.
	visible: int, // The units that the view shows.
	first:   int, // The first unit of the view: 0 to total - visible.
}

// How far a press moves the view.
Scroll_Bar_Steps :: struct {
	line: int, // A press on an arrow button. 0: one unit.
	page: int, // A press on the track. 0: the units that the view shows.
}

// The places of the parts of a scroll bar, in pixels along it from its start.
Scroll_Bar_Geometry :: struct {
	length:       int, // The bar, along.
	thickness:    int, // The bar, across.
	arrow_length: int, // Each arrow button, along. 0: the bar is too short for its buttons, and the track takes it whole.
	track_start:  int,
	track_length: int,
	thumb_start:  int,
	thumb_length: int,
	thumb_room:   int, // The pixels that the thumb can move: the track less the thumb.
	range:        int, // The units that the view can move: the total less the visible ones.
	first:        int, // The first unit, cut to 0 ..= range.
	grip:         bool, // The thumb is long enough for its grip.
}

// The state of a scroll bar that its drawing shows.
Scroll_Bar_Look :: struct {
	under_pointer: bool, // The pointer is over the bar.
	hot:           Scroll_Bar_Part, // The arrow button under the pointer, or None.
	pressed:       Scroll_Bar_Part, // The part that holds the press, or None.
}

// What the input did to a scroll bar in one frame.
Scroll_Bar_Result :: struct {
	first:         int, // The first unit of the view after the input.
	changed:       bool, // `first` is not the first unit that the caller gave.
	under_pointer: bool, // The pointer is over the bar.
	pressed_now:   Scroll_Bar_Part, // The part where the button went down in this frame, or None.
	held:          Scroll_Bar_Part, // The part that holds the press, or None.
	drag_ended:    bool, // The button went up in this frame after a drag of the thumb.
	wheel_taken:   bool, // The bar took the notches of the wheel of this frame: the pointer is over its view or over it.
}

// The lines that one notch of the wheel moves a view, in units of the line
// step of the bar. A view shorter than this moves by its own height: a
// notch never passes a line that the view did not show.
SCROLL_WHEEL_LINES_PER_NOTCH :: 3

// The largest total of a range: past it, a product with a count of pixels
// could pass the integer.
SCROLL_RANGE_TOTAL_LIMIT :: 1 << 40

// The longest bar: a surface is far shorter.
SCROLL_BAR_LENGTH_LIMIT :: 1 << 20

// scroll_bar_geometry gives the places of the parts of a bar of a length
// and a thickness for a range. The thumb has the share of the track that
// the view has of the content, with a least length; a range that the view
// shows whole has a thumb as long as the track.
scroll_bar_geometry :: proc "contextless" (length, thickness: int, range: Scroll_Range) -> (geometry: Scroll_Bar_Geometry) {
	geometry.length = clamp(length, 0, SCROLL_BAR_LENGTH_LIMIT)
	geometry.thickness = clamp(thickness, 0, SCROLL_BAR_LENGTH_LIMIT)
	if geometry.length >= 2 * geometry.thickness + graphics.SCROLL_BAR_THUMB_LEAST {
		geometry.arrow_length = geometry.thickness
	}
	geometry.track_start = geometry.arrow_length
	geometry.track_length = geometry.length - 2 * geometry.arrow_length
	total := clamp(range.total, 1, SCROLL_RANGE_TOTAL_LIMIT)
	visible := clamp(range.visible, 0, total)
	track := geometry.track_length
	thumb := track * visible / total
	thumb = max(thumb, track * graphics.SCROLL_BAR_THUMB_LEAST_PERCENT / 100, graphics.SCROLL_BAR_THUMB_LEAST)
	thumb = min(thumb, track)
	geometry.thumb_length = thumb
	geometry.thumb_room = track - thumb
	geometry.range = total - visible
	geometry.first = clamp(range.first, 0, geometry.range)
	geometry.thumb_start = geometry.track_start
	if geometry.range > 0 {
		geometry.thumb_start += geometry.thumb_room * geometry.first / geometry.range
	}
	geometry.grip = thumb > graphics.SCROLL_BAR_GRIP_THUMB_LEAST
	return
}

// scroll_bar_part_at gives the part of a bar at a place along it.
scroll_bar_part_at :: proc "contextless" (geometry: Scroll_Bar_Geometry, along: int) -> Scroll_Bar_Part {
	switch {
	case along < 0 || along >= geometry.length:
		return .None
	case along < geometry.arrow_length:
		return .Arrow_Back
	case along >= geometry.length - geometry.arrow_length:
		return .Arrow_Forward
	case along < geometry.thumb_start:
		return .Track_Back
	case along >= geometry.thumb_start + geometry.thumb_length:
		return .Track_Forward
	}
	return .Thumb
}

// scroll_bar_first_at gives the first unit of the view for a thumb that
// starts at a place along the bar: the nearest unit, cut to the range.
scroll_bar_first_at :: proc "contextless" (geometry: Scroll_Bar_Geometry, thumb_start: int) -> int {
	if geometry.thumb_room <= 0 || geometry.range <= 0 {
		return 0
	}
	place := clamp(thumb_start - geometry.track_start, 0, geometry.thumb_room)
	return (place * geometry.range + geometry.thumb_room / 2) / geometry.thumb_room
}

// scroll_bar_along gives the place of a point along a bar, from its start.
@(private = "file")
scroll_bar_along :: proc "contextless" (area: Area, direction: Scroll_Bar_Direction, x, y: int) -> int {
	return direction == .Vertical ? y - area.y : x - area.x
}

// scroll_bar draws a scroll bar in an area and gives what the pointer did
// to it. A press on an arrow button moves the view by one line, and again
// while the button is held and the pointer stays on it, by the clock of the
// frame. A press on the track moves the view by one page toward the
// pointer. A press on the thumb holds it: the thumb follows the pointer
// until the button goes up, also when the pointer leaves the bar. The
// caller shows the range from result.first in its next frame.
//
// A scroll bar takes no key and is not in the order of Tab: the keys of
// the view belong to the element that owns the view.
//
// The wheel moves the view of a vertical bar: view is the area of the
// content that the bar moves (the lines, the rows). When the pointer is
// over the view or over the bar, each notch of the frame moves the view by
// SCROLL_WHEEL_LINES_PER_NOTCH lines, and the bar takes the notches: a
// second view of the frame under the pointer does not move. A caller with
// a view inside another view (a list over the lines) calls the bar of the
// inner view first. A zero view: the wheel moves the view only over the
// bar. A horizontal bar takes no notch.
//
// A name gives its arrow buttons element names (element_name): "<name>
// arrow up" and "<name> arrow down" for a vertical bar, "arrow left" and
// "arrow right" for a horizontal one, and its view "<name> view". The
// thumb has none: it moves each time the content grows, and each move
// would be a line of the log. A bar too short for its arrow buttons names
// no button.
scroll_bar :: proc "contextless" (frame: ^Frame, area: Area, element: Element_Identity, direction: Scroll_Bar_Direction, range: Scroll_Range, steps: Scroll_Bar_Steps = {}, name := "", view: Area = {}, controls: u32 = 0) -> (result: Scroll_Bar_Result) {
	state := frame.state
	input := frame.input
	vertical := direction == .Vertical
	length := vertical ? area.height : area.width
	thickness := vertical ? area.width : area.height
	geometry := scroll_bar_geometry(length, thickness, range)
	line_step := max(steps.line, 1)
	page_step := steps.page > 0 ? steps.page : max(range.visible, 1)
	first := geometry.first
	along := scroll_bar_along(area, direction, input.pointer_x, input.pointer_y)
	inside := input.pointer_known && area_contains(area, input.pointer_x, input.pointer_y)
	if inside {
		frame.under_pointer = element
	}
	// The press is at the place where the button went down: the pointer of
	// the frame can be past it already.
	if input.pressed && input.pointer_known && area_contains(area, input.press_x, input.press_y) {
		press_along := scroll_bar_along(area, direction, input.press_x, input.press_y)
		part := scroll_bar_part_at(geometry, press_along)
		state.pressed = element
		state.scroll_bar_part = part
		state.scroll_bar_grab = press_along - geometry.thumb_start
		state.scroll_bar_repeat_at = 0
		result.pressed_now = part
		switch part {
		case .None, .Thumb:
			// The thumb moves with the pointer below; no part moves nothing.
		case .Arrow_Back:
			first -= line_step
		case .Arrow_Forward:
			first += line_step
		case .Track_Back:
			first -= page_step
		case .Track_Forward:
			first += page_step
		}
		if (part == .Arrow_Back || part == .Arrow_Forward) && frame.time != 0 {
			state.scroll_bar_repeat_at = frame.time + graphics.SCROLL_BAR_REPEAT_AFTER
		}
	}
	over_view := input.pointer_known && area_contains(view, input.pointer_x, input.pointer_y)
	if vertical && input.wheel != 0 && (inside || over_view) {
		// A move past the range ends at an end of the view, so the
		// notches, the step and their product are cut to the range first:
		// the product of two large numbers would pass the integer and
		// move the view the other way.
		limit := geometry.range + 1
		notch_step := clamp(SCROLL_WHEEL_LINES_PER_NOTCH * min(line_step, limit), 1, max(min(range.visible, limit), 1))
		notches := clamp(input.wheel, -limit, limit)
		if abs(notches) > limit / notch_step {
			first += notches > 0 ? limit : -limit
		} else {
			first += notches * notch_step
		}
		input.wheel = 0
		result.wheel_taken = true
	}
	held := state.pressed == element ? state.scroll_bar_part : Scroll_Bar_Part.None
	if held != .None {
		frame.scroll_bar_held_drawn = true
		switch held {
		case .None, .Track_Back, .Track_Forward:
			// A press on the track moved one page; holding it repeats nothing.
		case .Thumb:
			// A thumb that the pointer did not move keeps its unit: the
			// place of a thumb is coarser than the units of a long content.
			if wanted := along - state.scroll_bar_grab; wanted != geometry.thumb_start {
				first = scroll_bar_first_at(geometry, wanted)
			}
			result.drag_ended = input.released
		case .Arrow_Back, .Arrow_Forward:
			if result.pressed_now == .None && input.button_held {
				on_button := inside && scroll_bar_part_at(geometry, along) == held
				switch {
				case !on_button || frame.time == 0:
					state.scroll_bar_repeat_at = 0
				case state.scroll_bar_repeat_at == 0:
					// The pointer came back on the held button.
					state.scroll_bar_repeat_at = frame.time + graphics.SCROLL_BAR_REPEAT_EVERY
				case frame.time >= state.scroll_bar_repeat_at:
					first += held == .Arrow_Back ? -line_step : line_step
					state.scroll_bar_repeat_at = frame.time + graphics.SCROLL_BAR_REPEAT_EVERY
				}
			}
		}
	}
	first = clamp(first, 0, geometry.range)
	result.first = first
	result.changed = first != geometry.first
	if result.changed {
		frame.scroll_moved = true
	}
	result.under_pointer = inside
	result.held = held

	// The bar is drawn at the place that the input gave.
	shown := range
	shown.first = first
	drawn := scroll_bar_geometry(length, thickness, shown)
	look := Scroll_Bar_Look{under_pointer = inside, pressed = input.released ? Scroll_Bar_Part.None : held}
	if inside {
		under := scroll_bar_part_at(drawn, along)
		if (under == .Arrow_Back || under == .Arrow_Forward) && (look.pressed == .None || look.pressed == under) {
			look.hot = under
		}
	}
	if look.under_pointer || look.pressed == .Thumb {
		frame.scroll_bar_lit = element
	}
	draw_element_push(frame.table, area, u32(element), .Scroll_Bar, {
		name              = name != "" ? name : "scroll bar",
		orientation       = vertical ? .Vertical : .Horizontal,
		has_value_now     = true,
		value_now         = i64(first),
		has_value_minimum = true,
		value_minimum     = 0,
		has_value_maximum = true,
		value_maximum     = i64(geometry.range),
		controls          = controls,
		actions           = {.Increment, .Decrement, .Set_Value},
	})
	scroll_bar_draw(frame.table, area, direction, drawn, look, nil, u32(element))
	draw_element_pop(frame.table)
	if name != "" {
		scroll_bar_parts_name(frame, area, direction, drawn, name)
		if view.width > 0 && view.height > 0 {
			element_name_joined(frame, view, name, "view")
		}
	}
	return
}

// scroll_bar_parts_name gives the arrow buttons of a bar their element
// names, at the places of a geometry.
@(private = "file")
scroll_bar_parts_name :: proc "contextless" (frame: ^Frame, area: Area, direction: Scroll_Bar_Direction, geometry: Scroll_Bar_Geometry, name: string) {
	part_area :: proc "contextless" (area: Area, direction: Scroll_Bar_Direction, along, along_size: int) -> Area {
		if direction == .Vertical {
			return {area.x, area.y + along, area.width, along_size}
		}
		return {area.x + along, area.y, along_size, area.height}
	}
	if geometry.arrow_length == 0 {
		return
	}
	vertical := direction == .Vertical
	element_name_joined(frame, part_area(area, direction, 0, geometry.arrow_length), name, vertical ? "arrow up" : "arrow left")
	element_name_joined(frame, part_area(area, direction, geometry.length - geometry.arrow_length, geometry.arrow_length), name, vertical ? "arrow down" : "arrow right")
}

// scroll_bar_wants_frame says if a process that draws only after a change
// must build a frame for the pointer: the pointer is over the bar, the
// button went down on it, the bar holds the press, the last frame drew the
// bar lit and the pointer left it, or the wheel turned with the pointer
// over the view of the bar (the view that the caller gives scroll_bar).
scroll_bar_wants_frame :: proc "contextless" (state: ^Interface_State, input: ^Input, area: Area, element: Element_Identity, view: Area = {}) -> bool {
	if state.pressed == element || state.scroll_bar_lit == element {
		return true
	}
	if !input.pointer_known {
		return false
	}
	if input.wheel != 0 && area_contains(view, input.pointer_x, input.pointer_y) {
		return true
	}
	return area_contains(area, input.pointer_x, input.pointer_y) || input.pressed && area_contains(area, input.press_x, input.press_y)
}

// scroll_bar_part_rectangle appends one rectangle of a bar, given along
// and across the bar.
@(private = "file")
scroll_bar_part_rectangle :: proc "contextless" (table: ^Draw_Table, area: Area, direction: Scroll_Bar_Direction, along, along_size, across, across_size: int, color: graphics.Color, element: u32) {
	if direction == .Vertical {
		draw_rectangle(table, area.x + across, area.y + along, across_size, along_size, color, element)
	} else {
		draw_rectangle(table, area.x + along, area.y + across, along_size, across_size, color, element)
	}
}

// scroll_bar_gradient_across appends a gradient of several stops across a
// box of a bar: one record for each pair of stops, from the place of the
// first to the place of the second. Two pairs share the pixels of their
// common stop, which both draw in its color.
@(private = "file")
scroll_bar_gradient_across :: proc "contextless" (table: ^Draw_Table, area: Area, direction: Scroll_Bar_Direction, along, along_size, across, across_size: int, colors: []graphics.Color, percents: []int, element: u32) {
	if along_size <= 0 || across_size <= 0 {
		return
	}
	for index in 0 ..< min(len(colors), len(percents)) - 1 {
		from := across + graphics.scroll_bar_stop_place(percents[index], across_size)
		to := across + graphics.scroll_bar_stop_place(percents[index + 1], across_size)
		size := to - from + 1
		if direction == .Vertical {
			draw_horizontal_gradient(table, area.x + from, area.y + along, size, along_size, colors[index], colors[index + 1], element)
		} else {
			draw_vertical_gradient(table, area.x + along, area.y + from, along_size, size, colors[index], colors[index + 1], element)
		}
	}
}

// scroll_bar_triangle_draw appends a smooth vector triangle for an arrow
// button, centered across the button with its point toward the end of the
// bar that the button scrolls to. Base and height come from
// src/library/modus/graphics/scroll_bar.odin; the flat base sits on a whole
// pixel line and the two sloped edges are anti-aliased by draw_path.
@(private = "file")
scroll_bar_triangle_draw :: proc "contextless" (table: ^Draw_Table, area: Area, direction: Scroll_Bar_Direction, start, arrow_length, thickness: int, forward: bool, color: graphics.Color, element: u32) {
	UNITS :: draw_record.UNITS_PER_PIXEL
	HALF :: UNITS / 2
	along_margin := (arrow_length - graphics.SCROLL_BAR_TRIANGLE_HEIGHT) / 2
	across_from := (thickness - graphics.SCROLL_BAR_TRIANGLE_BASE) / 2
	across_to := across_from + graphics.SCROLL_BAR_TRIANGLE_BASE
	apex_along := forward ? start + arrow_length - along_margin : start + along_margin
	base_along := forward ? apex_along - graphics.SCROLL_BAR_TRIANGLE_HEIGHT : apex_along + graphics.SCROLL_BAR_TRIANGLE_HEIGHT
	apex_along_u := i32(apex_along * UNITS)
	base_along_u := i32(base_along * UNITS)
	across_from_u := i32(across_from * UNITS)
	across_to_u := i32(across_to * UNITS)
	across_mid_u := i32((across_from + across_to) * HALF)
	origin_x := i32(area.x * UNITS)
	origin_y := i32(area.y * UNITS)
	points: [4]Path_Point
	if direction == .Vertical {
		points = {
			{command = .Move, x = origin_x + across_mid_u, y = origin_y + apex_along_u},
			{command = .Line, x = origin_x + across_to_u, y = origin_y + base_along_u},
			{command = .Line, x = origin_x + across_from_u, y = origin_y + base_along_u},
			{command = .Close},
		}
	} else {
		points = {
			{command = .Move, x = origin_x + apex_along_u, y = origin_y + across_mid_u},
			{command = .Line, x = origin_x + base_along_u, y = origin_y + across_from_u},
			{command = .Line, x = origin_x + base_along_u, y = origin_y + across_to_u},
			{command = .Close},
		}
	}
	draw_path(table, points[:], draw_record.opaque(color), 0, 0, element)
}

// scroll_bar_draw appends the records of a scroll bar: the track with its
// border, the two arrow buttons, the thumb with its border, its inner line
// and its grip. It takes no input: a bar that only shows a place (a list
// whose owner is another process) is drawn with an empty look. colors nil
// is the form of the appearance in force of the process.
scroll_bar_draw :: proc "contextless" (table: ^Draw_Table, area: Area, direction: Scroll_Bar_Direction, geometry: Scroll_Bar_Geometry, look: Scroll_Bar_Look = {}, colors: ^graphics.Scroll_Bar_Colors = nil, element: u32 = 0) {
	BORDER :: graphics.SCROLL_BAR_BORDER
	// A copy of the colors: the table is read-only data of the package.
	used := graphics.scroll_bar_colors_of(graphics.appearance)
	if colors != nil {
		used = colors^
	}
	inner := geometry.thickness - 2 * BORDER
	if geometry.length <= 2 * BORDER || inner <= 0 {
		return
	}
	lit := look.under_pointer || look.pressed == .Thumb

	// The track: its border, then its fill inside the border.
	scroll_bar_part_rectangle(table, area, direction, 0, geometry.length, 0, geometry.thickness, used.track_border, element)
	track_colors := used.track
	track_percents := graphics.SCROLL_BAR_TRACK_STOP_PERCENTS
	scroll_bar_gradient_across(table, area, direction, BORDER, geometry.length - 2 * BORDER, BORDER, inner, track_colors[:], track_percents[:], element)

	// The arrow buttons. At rest a button has no fill and no border: the
	// track shows under its triangle.
	if geometry.arrow_length > 0 {
		arrow_percents := [2]int{0, 100}
		for which in ([2]Scroll_Bar_Part{.Arrow_Back, .Arrow_Forward}) {
			start := which == .Arrow_Back ? 0 : geometry.length - geometry.arrow_length
			hot := look.hot == which
			pressed := look.pressed == which
			if pressed || hot || lit {
				fill_colors := used.arrow_lit
				border_color := used.lit_border
				switch {
				case pressed:
					fill_colors, border_color = used.arrow_pressed, used.hot_border
				case hot:
					fill_colors, border_color = used.arrow_hot, used.hot_border
				}
				scroll_bar_part_rectangle(table, area, direction, start, geometry.arrow_length, 0, geometry.thickness, border_color, element)
				scroll_bar_gradient_across(table, area, direction, start + BORDER, geometry.arrow_length - 2 * BORDER, BORDER, inner, fill_colors[:], arrow_percents[:], element)
			}
			// The triangle: its point toward the end of the bar that the
			// button scrolls to, on the middle line of the bar.
			triangle_color := pressed || hot ? used.triangle_hot : used.triangle
			scroll_bar_triangle_draw(table, area, direction, start, geometry.arrow_length, geometry.thickness, which == .Arrow_Forward, triangle_color, element)
		}
	}

	// The thumb: its border, its fill, the inner line, the grip.
	if geometry.thumb_length <= 2 * BORDER {
		return
	}
	stops := used.thumb_rest
	switch {
	case look.pressed == .Thumb:
		stops = used.thumb_pressed
	case look.under_pointer:
		stops = used.thumb_hot
	}
	thumb_percents := graphics.SCROLL_BAR_THUMB_STOP_PERCENTS
	scroll_bar_part_rectangle(table, area, direction, geometry.thumb_start, geometry.thumb_length, 0, geometry.thickness, lit ? used.hot_border : used.thumb_border, element)
	inner_start := geometry.thumb_start + BORDER
	inner_length := geometry.thumb_length - 2 * BORDER
	if inner_length >= 3 {
		// The inner line is the fill moved toward white, one pixel wide
		// inside the border: the whole inner box in the colors of the line,
		// then the fill over all of it but its first and last pixel along
		// the bar, then the two ends of the line across the bar.
		lined: [4]graphics.Color
		for &color, index in lined {
			color = graphics.scroll_bar_thumb_line_color(&used, stops[index])
		}
		scroll_bar_gradient_across(table, area, direction, inner_start, inner_length, BORDER, inner, lined[:], thumb_percents[:], element)
		scroll_bar_gradient_across(table, area, direction, inner_start + 1, inner_length - 2, BORDER, inner, stops[:], thumb_percents[:], element)
		scroll_bar_part_rectangle(table, area, direction, inner_start + 1, inner_length - 2, BORDER, 1, lined[0], element)
		scroll_bar_part_rectangle(table, area, direction, inner_start + 1, inner_length - 2, BORDER + inner - 1, 1, lined[3], element)
	} else {
		scroll_bar_gradient_across(table, area, direction, inner_start, inner_length, BORDER, inner, stops[:], thumb_percents[:], element)
	}
	if geometry.grip {
		grip_color := lit ? used.grip_lit : used.grip
		grip_start := geometry.thumb_start + (geometry.thumb_length - graphics.SCROLL_BAR_GRIP_LENGTH) / 2
		grip_across := (geometry.thickness - graphics.SCROLL_BAR_GRIP_LINE_LENGTH) / 2
		for grip_line in 0 ..< graphics.SCROLL_BAR_GRIP_LINES {
			scroll_bar_part_rectangle(table, area, direction, grip_start + grip_line * graphics.SCROLL_BAR_GRIP_LINE_STEP, 1, grip_across, graphics.SCROLL_BAR_GRIP_LINE_LENGTH, grip_color, element)
		}
	}
}
