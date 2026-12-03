// Live desktop shell features integrated into the compositor:
// workspaces, edge-snapping, urgency-badged notifications with balanced
// spacing, viewport magnifier, positionable bar/tray state, and a live
// right-click filterable context menu.
package compositor

import "internal:compositor/bar"
import "modus:contract/desktop_layout"
import "modus:contract/enum_word"
import "modus:contract/desktop_shell"
import "modus:contract/notifications"
import "modus:contract/ring"
import "modus:contract/screen_reader"
import "modus:contract/settings"
import "modus:contract/value_kinds"
import "modus:system"
import "modus:display"
import "modus:graphics"
import "modus:interface"

NOTIFICATION_BANNER_WIDTH :: 312
NOTIFICATION_BANNER_HEIGHT :: 62
NOTIFICATION_BANNER_MARGIN :: 12
NOTIFICATION_BANNER_GAP :: 8
NOTIFICATION_RAIL_WIDTH :: 3
NOTIFICATION_MAX_VISIBLE :: 4

// Closed set of actions offered by the desktop right-click context menu.
Desktop_Context_Action :: enum u32 {
	None        = 0,
	New_Console = 1,
	Open_Monitor = 2,
	Open_Clock  = 3,
	Toggle_Mag  = 4,
	Restore_All = 5,
	Bar_Top     = 6,
	Bar_Bottom  = 7,
	Snap_Left   = 8,
	Snap_Right  = 9,
	Maximize    = 10,
	// The menu of a plate or titlebar: the acts on its window.
	Window_Front      = 11,
	Window_Minimize   = 12,
	Window_Close      = 13,
	Window_Maximize   = 14,
	Window_Snap_Left  = 15,
	Window_Snap_Right = 16,
	// The menu of a title bar: the move of its window to a workspace.
	Window_To_Workspace_One   = 17,
	Window_To_Workspace_Two   = 18,
	Window_To_Workspace_Three = 19,
	Window_To_Workspace_Four  = 20,
	Bar_Left                  = 21,
	Bar_Right                 = 22,
}

// The entry of the menu of a title bar that moves its window to a workspace.
@(rodata)
workspace_move_actions := [bar.Workspace]Desktop_Context_Action {
	.One   = .Window_To_Workspace_One,
	.Two   = .Window_To_Workspace_Two,
	.Three = .Window_To_Workspace_Three,
	.Four  = .Window_To_Workspace_Four,
}
@(rodata)
workspace_move_labels := [bar.Workspace]string {
	.One   = "Move to workspace 1",
	.Two   = "Move to workspace 2",
	.Three = "Move to workspace 3",
	.Four  = "Move to workspace 4",
}

// The workspace that the screen shows (src/md/features/workspaces.md).
desktop_workspace_shown: bar.Workspace
desktop_notifications: notifications.Notification_Queue
notification_hovered_active: bool
notification_hovered_slot: int
notification_hovered_dismiss: bool
desktop_magnifier: screen_reader.Magnifier_State
desktop_bar_position: desktop_shell.Bar_Position = .Top
desktop_tray: desktop_shell.Tray_State
desktop_context_menu: interface.Context_Menu_State
desktop_features_ready: bool

// desktop_bar_y gives the logical y of the first row of the bar: the
// layout of the bar holds its edge (src/md/features/bar_edge.md).
desktop_bar_y :: proc "contextless" () -> int {
	return bar.top(bar_layout)
}

// desktop_work_top gives the first row of the work area: under a row at
// the top, the first row of the screen at each other edge. It is the place
// of a maximized window and of the first notification.
desktop_work_top :: proc "contextless" () -> int {
	return bar.work_box(bar_layout).y
}

// desktop_work_bottom gives the row after the last row of the work area.
desktop_work_bottom :: proc "contextless" () -> int {
	work := bar.work_box(bar_layout)
	return work.y + work.height
}

// desktop_work_left gives the first column of the work area.
desktop_work_left :: proc "contextless" () -> int {
	return bar.work_box(bar_layout).x
}

// desktop_work_right gives the column after the last column of the work area.
desktop_work_right :: proc "contextless" () -> int {
	work := bar.work_box(bar_layout)
	return work.x + work.width
}

// desktop_work_area_of gives the work area of the layout of the bar in
// force, in the type of the snap zones and of the notifications.
desktop_work_area_of :: proc "contextless" () -> desktop_layout.Work_Area {
	work := bar.work_box(bar_layout)
	return {x = i32(work.x), y = i32(work.y), width = i32(work.width), height = i32(work.height)}
}

// The next edge of the quick action of the start menu and of the tile of
// the control center: the order of the members, around the end.
@(rodata)
bar_edge_next := [bar.Edge]desktop_shell.Bar_Position {
	.Top    = .Bottom,
	.Bottom = .Left,
	.Left   = .Right,
	.Right  = .Top,
}

// The word of each edge, as the tile of the control center shows it.
@(rodata)
bar_edge_names := [bar.Edge]string {
	.Top    = "Top",
	.Bottom = "Bottom",
	.Left   = "Left",
	.Right  = "Right",
}

// bar_edge_of gives the edge that the compositor draws for a setting of the
// bar. The two enums have the same members: the setting starts at the word 1
// at its border, the place at 0 so that the zero layout is a bar at the top.
bar_edge_of :: proc "contextless" (position: desktop_shell.Bar_Position) -> bar.Edge {
	switch position {
	case .Top:
		return .Top
	case .Bottom:
		return .Bottom
	case .Left:
		return .Left
	case .Right:
		return .Right
	}
	unreachable()
}

// desktop_bar_position_set takes a new setting of the bar and moves the bar
// and its menus. A maximized window takes the new work area, and a window
// snapped to a half of the old work area takes that half of the new one;
// each other window moves with the work area, into it when it fits
// (bar.window_place_after_bar_move). Each window is told its new work area.
desktop_bar_position_set :: proc "contextless" (position: desktop_shell.Bar_Position) {
	before := bar.work_box(bar_layout)
	desktop_bar_position = position
	bar_layout_update()
	work := bar.work_box(bar_layout)
	if work != before {
		for &client in clients {
			if !client.created {
				continue
			}
			frame := window_frame_of(&client)
			if client.maximized {
				saved_frame := bar.Window_Frame{outer_width = client.saved_width + 2 * BORDER, border = BORDER, close_size = CLOSE_SIZE, title_height = TITLE_HEIGHT}
				client.saved_x, client.saved_y = bar.window_place_after_bar_move(client.saved_x, client.saved_y, saved_frame, client.saved_height, before, work)
			}
			switch {
			case client.maximized:
				if window_waits_for_answer(&client) {
					client.bar_refit_due = true
				} else {
					client.bar_refit_due = false
					window_fit_now(&client) // scale.odin
				}
			case desktop_layout.snap_zone_is_half(client.snap_zone):
				if window_waits_for_answer(&client) {
					client.bar_refit_due = true
				} else {
					client.bar_refit_due = false
					_ = desktop_snap_window(&client, client.snap_zone)
				}
			case:
				client.bar_refit_due = false
				client.x, client.y = bar.window_place_after_bar_move(client.x, client.y, frame, client.height, before, work)
			}
			if client.ring.head != nil {
				work_area_send(&client) // main.odin
			}
		}
	}
	system.log_fact(.Info, Bar_Edge_Shown{edge = value_kinds.text_field(bar_edge_names[bar_layout.edge], BAR_EDGE_FIELD_BYTES)})
	damage_whole_screen()
}

desktop_features_init :: proc "contextless" () {
	desktop_bar_position = display_choices_in_force.bar_edge
	bar_layout_update() // main.odin
	notifications.queue_init(&desktop_notifications)
	mag_w := i32(frame.width > 0 ? frame.width : desktop_width)
	mag_h := i32(frame.height > 0 ? frame.height : desktop_height)
	_ = screen_reader.magnifier_init(&desktop_magnifier, mag_w, mag_h, u16(display_choices_in_force.magnifier_eighths))
	desktop_magnifier.enabled = false
	desktop_notifications.do_not_disturb = display_choices_in_force.do_not_disturb == .On
	desktop_tray = {}
	desktop_shell.tray_set(&desktop_tray, .Locale, true, false, "EN")
	desktop_context_menu = {}
	desktop_features_ready = true
}

// desktop_locale_tray_sync keeps the bar locale badge aligned with the active
// keyboard layout setting.
desktop_locale_tray_sync :: proc "contextless" (layout: settings.Keyboard_Layout) {
	if !desktop_features_ready {
		return
	}
	label: string
	switch layout {
	case .United_States:
		label = "EN"
	case .French:
		label = "FR"
	}
	desktop_shell.tray_set(&desktop_tray, .Locale, true, false, label)
}

desktop_notifications_reset :: proc "contextless" () {
	notifications.queue_init(&desktop_notifications)
	desktop_notifications.do_not_disturb = display_choices_in_force.do_not_disturb == .On
}

// desktop_features_resize follows a new size of the screen: the layout of
// the bar, then the work area of the zones and the notifications.
desktop_features_resize :: proc "contextless" () {
	if !desktop_features_ready {
		desktop_features_init()
		return
	}
	bar_layout_update() // main.odin
	desktop_magnifier.screen_w = i32(frame.width > 0 ? frame.width : desktop_width)
	desktop_magnifier.screen_h = i32(frame.height > 0 ? frame.height : desktop_height)
	if desktop_magnifier.enabled {
		desktop_magnifier_focus_logical(pointer_x, pointer_y)
	}
}

desktop_window_opened :: proc "contextless" (index: int) {
	// The card of the switcher lists the windows of its open: a new window
	// closes it (window_switcher.odin).
	window_switcher_cancel()
	if !desktop_features_ready || index < 0 {
		return
	}
	damage_bar()
}

desktop_window_closed :: proc "contextless" (index: int) {
	window_switcher_cancel()
	// The menu of a plate names its window by its client index, which a
	// new window can take: the menu of a window that closed closes with it.
	if index >= 0 && taskbar_menu_window == index {
		taskbar_menu_window = -1
		if desktop_context_menu.open {
			desktop_context_menu_damage()
			desktop_context_menu.open = false
		}
	}
	if !desktop_features_ready || index < 0 {
		return
	}
	damage_bar()
}

desktop_features_tick :: proc "contextless" (now_ms: u64) {
	if !desktop_features_ready {
		return
	}
	if notifications.queue_expire(&desktop_notifications, now_ms) > 0 {
		desktop_damage_notifications()
	}
}

desktop_damage_notifications :: proc "contextless" () {
	right := desktop_work_right()
	x := max(0, right - NOTIFICATION_BANNER_WIDTH - NOTIFICATION_BANNER_MARGIN - 2)
	h := NOTIFICATION_MAX_VISIBLE * (NOTIFICATION_BANNER_HEIGHT + NOTIFICATION_BANNER_GAP) + NOTIFICATION_BANNER_MARGIN * 2
	work_top := desktop_work_top()
	damage_add(x, work_top, right - x, min(h, max(0, desktop_work_bottom() - work_top)))
}

// desktop_notifications_visible_count returns how many active banners are
// currently shown on screen (at most NOTIFICATION_MAX_VISIBLE).
@(private = "file")
desktop_notifications_visible_count :: proc "contextless" () -> int {
	if !desktop_features_ready {
		return 0
	}
	count := 0
	for &item in desktop_notifications.items {
		if item.active {
			count += 1
			if count >= NOTIFICATION_MAX_VISIBLE {
				break
			}
		}
	}
	return count
}

// desktop_notifications_pointer_move updates hover state over visible
// notification banners and their dismiss buttons.
desktop_notifications_pointer_move :: proc "contextless" (x, y: int) {
	visible := desktop_notifications_visible_count()
	slot, on_dismiss := bar.notification_banner_hit(
		desktop_work_right(),
		desktop_work_top(),
		NOTIFICATION_BANNER_WIDTH,
		NOTIFICATION_BANNER_HEIGHT,
		NOTIFICATION_BANNER_MARGIN,
		NOTIFICATION_BANNER_GAP,
		visible,
		x,
		y,
	)
	active := slot >= 0
	if active != notification_hovered_active || (active && (slot != notification_hovered_slot || on_dismiss != notification_hovered_dismiss)) {
		notification_hovered_active = active
		notification_hovered_slot = active ? slot : 0
		notification_hovered_dismiss = active && on_dismiss
		desktop_damage_notifications()
	}
}

// desktop_notifications_press dismisses a visible notification banner when
// pressed and consumes the pointer press so nothing beneath receives it.
desktop_notifications_press :: proc "contextless" (x, y: int) -> bool {
	visible := desktop_notifications_visible_count()
	if visible == 0 {
		return false
	}
	slot, _ := bar.notification_banner_hit(
		desktop_work_right(),
		desktop_work_top(),
		NOTIFICATION_BANNER_WIDTH,
		NOTIFICATION_BANNER_HEIGHT,
		NOTIFICATION_BANNER_MARGIN,
		NOTIFICATION_BANNER_GAP,
		visible,
		x,
		y,
	)
	if slot < 0 {
		return false
	}
	shown := 0
	for &item in desktop_notifications.items {
		if !item.active {
			continue
		}
		if shown == slot {
			_ = notifications.queue_dismiss(&desktop_notifications, item.id)
			notification_hovered_active = false
			notification_hovered_slot = 0
			notification_hovered_dismiss = false
			desktop_damage_notifications()
			return true
		}
		shown += 1
	}
	return false
}

// desktop_notifications_records draws urgency-badged rectangular notification
// cards with symmetric top/bottom padding and a dismiss button in the
// top-right corner of the work area.
desktop_notifications_records :: proc "contextless" (table: ^interface.Draw_Table) {
	if !desktop_features_ready {
		return
	}
	shown := 0
	for &item in desktop_notifications.items {
		if !item.active {
			continue
		}
		if shown >= NOTIFICATION_MAX_VISIBLE {
			break
		}
		box := bar.notification_banner_rect(
			desktop_work_right(),
			desktop_work_top(),
			NOTIFICATION_BANNER_WIDTH,
			NOTIFICATION_BANNER_HEIGHT,
			NOTIFICATION_BANNER_MARGIN,
			NOTIFICATION_BANNER_GAP,
			shown,
		)
		x, y := box.x, box.y
		rail_color := graphics.colors.title
		switch item.urgency {
		case .Low:
			rail_color = graphics.colors.dim
		case .Normal:
			rail_color = graphics.colors.title
		case .Critical:
			rail_color = graphics.colors.stop_process
		}
		// A card plate: the gradient of the cards, a line of light under its
		// top edge and a border of the track. The title is the strong text:
		// white on the dark card, black on the white one.
		interface.draw_vertical_gradient(table, x, y, box.width, box.height, graphics.colors.card_top, graphics.colors.card_bottom)
		interface.draw_outline(table, x, y, box.width, box.height, 1, graphics.colors.track)
		interface.draw_rectangle(table, x + 1, y + 1, box.width - 2, 1, graphics.shade(graphics.colors.card_top, 125))
		// Crisp 3px urgency accent rail (matching Kernel theme Control Panel / Notifications).
		interface.draw_rectangle(table, x + 11, y + 12, NOTIFICATION_RAIL_WIDTH, box.height - 24, rail_color)

		dismiss := bar.notification_banner_dismiss_button(box)
		dismiss_hot := notification_hovered_active && notification_hovered_slot == shown && notification_hovered_dismiss
		if dismiss.width > 0 {
			if dismiss_hot {
				interface.draw_vertical_gradient(table, dismiss.x, dismiss.y, dismiss.width, dismiss.height, graphics.colors.stop_process, graphics.shade(graphics.colors.stop_process, 86))
			} else if notification_hovered_active && notification_hovered_slot == shown {
				interface.draw_rectangle(table, dismiss.x, dismiss.y, dismiss.width, dismiss.height, graphics.colors.track)
			}
			interface.draw_character(table, dismiss.x + (dismiss.width - graphics.CELL_WIDTH) / 2, dismiss.y + (dismiss.height - graphics.CELL_HEIGHT) / 2, 'x', dismiss_hot ? graphics.COLOR_WHITE : graphics.colors.dim)
		}

		text_x := x + 24
		text_right := dismiss.width > 0 ? dismiss.x - 6 : x + box.width - 12
		text_room := max(0, text_right - text_x)
		// The label of a caller: its process name, in the dim color before
		// the title (src/md/features/tray_widgets.md, "The export notify").
		if item.label_len > 0 {
			label_str := string(item.label[:min(int(item.label_len), notifications.MAX_LABEL_BYTES)])
			label_fit := interface.text_fit(table, interface.FONT_INTERFACE, label_str, text_room / 2)
			label_y := item.body_len > 0 ? y + 12 : y + (box.height - graphics.CELL_HEIGHT) / 2
			after := interface.draw_text(table, text_x, label_y, label_fit, graphics.colors.dim, interface.FONT_INTERFACE)
			text_room = max(0, text_right - (after + 8))
			text_x = after + 8
		}
		title_str := string(item.title[:item.title_len])
		title_fit := interface.text_fit(table, interface.FONT_INTERFACE, title_str, text_room)
		if item.body_len > 0 {
			interface.draw_text(table, text_x, y + 12, title_fit, graphics.colors.text_strong, interface.FONT_INTERFACE)
			body_str := string(item.body[:item.body_len])
			body_room := max(0, x + box.width - 12 - (x + 24))
			body_fit := interface.text_fit(table, interface.FONT_INTERFACE, body_str, body_room)
			interface.draw_text(table, x + 24, y + 34, body_fit, graphics.colors.dim, interface.FONT_INTERFACE)
		} else {
			interface.draw_text(table, text_x, y + (box.height - graphics.CELL_HEIGHT) / 2, title_fit, graphics.colors.text_strong, interface.FONT_INTERFACE)
		}
		shown += 1
	}
}

// desktop_context_menu_open opens the filterable fuzzy right-click menu at (x, y).
desktop_context_menu_open :: proc "contextless" (x, y: int) {
	window_switcher_cancel() // window_switcher.odin: a menu takes the keys.
	taskbar_menu_window = -1
	if !desktop_features_ready {
		return
	}
	tray_widget_close() // tray_widgets.odin: one card at a time.
	// A shortcut is shown only for an act that desktop_shortcut_key does
	// with the same keys. The edge that the bar holds now is disabled.
	edge := bar_layout.edge
	// The entry of the toggle names what it does to the window in front.
	front_index, front_shown := front_window_shown()
	front_maximized := front_shown && clients[front_index].maximized
	front_can_maximize := front_shown && (clients[front_index].resizable || clients[front_index].maximized)
	items := [12]interface.Context_Menu_Item{
		{id = u32(Desktop_Context_Action.New_Console), label = "New console"},
		{id = u32(Desktop_Context_Action.Open_Monitor), label = "Open monitor"},
		{id = u32(Desktop_Context_Action.Open_Clock), label = "Open clock"},
		{id = u32(Desktop_Context_Action.Snap_Left), label = "Snap window left", shortcut = "Ctrl+Shift+Left"},
		{id = u32(Desktop_Context_Action.Snap_Right), label = "Snap window right", shortcut = "Ctrl+Shift+Right"},
		{id = u32(Desktop_Context_Action.Maximize), label = front_maximized ? "Restore window" : "Maximize window", shortcut = "Ctrl+Shift+Up", disabled = !front_can_maximize},
		{id = u32(Desktop_Context_Action.Toggle_Mag), label = "Toggle magnifier", shortcut = "Ctrl+Shift+M"},
		{id = u32(Desktop_Context_Action.Restore_All), label = "Restore minimized"},
		{id = u32(Desktop_Context_Action.Bar_Top), label = "Bar position top", disabled = edge == .Top},
		{id = u32(Desktop_Context_Action.Bar_Bottom), label = "Bar position bottom", disabled = edge == .Bottom},
		{id = u32(Desktop_Context_Action.Bar_Left), label = "Bar position left", disabled = edge == .Left},
		{id = u32(Desktop_Context_Action.Bar_Right), label = "Bar position right", disabled = edge == .Right},
	}
	// The menu stays in the work area: it never covers the bar.
	interface.context_menu_open(&desktop_context_menu, max(x, desktop_work_left()), y, desktop_work_right(), desktop_work_bottom(), items[:], "Desktop")
	damage_whole_screen()
}

// desktop_context_menu_damage records the card of the open context menu
// including its title, shadow, and any group separators, so closing or
// filtering leaves no stale pixels.
desktop_context_menu_damage :: proc "contextless" () {
	height := interface.CONTEXT_MENU_TITLE_HEIGHT + interface.CONTEXT_MENU_HEADER_HEIGHT + max(1, desktop_context_menu.item_count) * (interface.CONTEXT_MENU_ROW_HEIGHT + interface.CONTEXT_MENU_SEPARATOR_HEIGHT + interface.CONTEXT_MENU_SECTION_HEIGHT) + interface.CONTEXT_MENU_FOOT + interface.CONTEXT_MENU_SHADOW_OFFSET
	width := max(desktop_context_menu.width, interface.CONTEXT_MENU_WIDTH) + interface.CONTEXT_MENU_SHADOW_OFFSET
	damage_add(desktop_context_menu.x, desktop_context_menu.y, width, height)
}

// desktop_context_menu_pointer gives the pointer to the open context menu.
// It gives true when the menu took the event: nothing under it receives it.
desktop_context_menu_pointer :: proc "contextless" (x, y: int, pressed: bool) -> bool {
	if !desktop_context_menu.open {
		return false
	}
	result := interface.context_menu_pointer(&desktop_context_menu, x, y, pressed)
	if result.changed {
		desktop_context_menu_damage()
	}
	if result.triggered {
		desktop_context_action(result.triggered_id)
	}
	return result.consumed
}

desktop_context_menu_key :: proc "contextless" (code: u32, character: rune, pressed: bool, modifiers: u32) -> bool {
	if !desktop_context_menu.open {
		return false
	}
	consumed, act_id := interface.context_menu_handle_key(&desktop_context_menu, code, character, pressed, modifiers)
	if !consumed {
		return false
	}
	desktop_context_menu_damage()
	desktop_context_action(act_id)
	return true
}

// desktop_context_action does the act of an item of the context menu. The
// word of the menu becomes its enum here, and nowhere else.
desktop_context_action :: proc "contextless" (act_id: u32) {
	if action, ok := enum_word.member_of_word(Desktop_Context_Action, u64(act_id)); ok {
		switch action {
		case .None:
			// A key that filters or moves the choice: the menu damaged its card.
			return
		case .New_Console:
			packed := system.name_pack("console")
			system.send(&control.completions, ring.Record{kind = u32(display.Control.Start), values = {0 = packed[0], 1 = packed[1], 2 = packed[2], 3 = packed[3]}})
		case .Open_Monitor:
			packed := system.name_pack("monitor")
			system.send(&control.completions, ring.Record{kind = u32(display.Control.Start), values = {0 = packed[0], 1 = packed[1], 2 = packed[2], 3 = packed[3]}})
		case .Open_Clock:
			packed := system.name_pack("clock")
			system.send(&control.completions, ring.Record{kind = u32(display.Control.Start), values = {0 = packed[0], 1 = packed[1], 2 = packed[2], 3 = packed[3]}})
		case .Toggle_Mag:
			desktop_magnifier_toggle(i32(pointer_x), i32(pointer_y))
		case .Restore_All:
			// The windows of the shown workspace: the others stay off the
			// screen. A minimized window went to the back of the order,
			// behind the windows of the other workspaces: the order is
			// made again, so the window in front is a window that shows.
			for &c in clients {
				if window_listed(&c) && c.minimized {
					c.minimized = false
				}
			}
			pointer_lock_release(.Focus_Lost)
			pointer_leaves_front()
			workspace_order_apply()
			palette_entries_refresh()
		case .Bar_Top:
			display_bar_edge_choose(.Top)
		case .Bar_Bottom:
			display_bar_edge_choose(.Bottom)
		case .Bar_Left:
			display_bar_edge_choose(.Left)
		case .Bar_Right:
			display_bar_edge_choose(.Right)
		case .Snap_Left:
			_ = desktop_snap_front_window(.Left_Half)
		case .Snap_Right:
			_ = desktop_snap_front_window(.Right_Half)
		case .Maximize:
			_ = desktop_snap_front_window(.Maximized)
		case .Window_Front:
			if index, window_there := taskbar_menu_window_take(); window_there {
				clients[index].minimized = false
				for position in 0 ..< order_count {
					if order[position] == index {
						raise(position)
						break
					}
				}
			}
		case .Window_Minimize:
			if index, window_there := taskbar_menu_window_take(); window_there {
				window_minimize(index)
			}
		case .Window_Close:
			if index, window_there := taskbar_menu_window_take(); window_there {
				window_close_ask(&clients[index]) // window_close.odin
			}
		case .Window_Maximize:
			if index, window_there := taskbar_menu_window_take(); window_there {
				clients[index].minimized = false
				for position in 0 ..< order_count {
					if order[position] == index {
						raise(position)
						break
					}
				}
				_ = desktop_toggle_maximize(&clients[index])
			}
		case .Window_Snap_Left:
			if index, window_there := taskbar_menu_window_take(); window_there {
				clients[index].minimized = false
				for position in 0 ..< order_count {
					if order[position] == index {
						raise(position)
						break
					}
				}
				_ = desktop_snap_window(&clients[index], .Left_Half)
			}
		case .Window_Snap_Right:
			if index, window_there := taskbar_menu_window_take(); window_there {
				clients[index].minimized = false
				for position in 0 ..< order_count {
					if order[position] == index {
						raise(position)
						break
					}
				}
				_ = desktop_snap_window(&clients[index], .Right_Half)
			}
		case .Window_To_Workspace_One:
			desktop_menu_window_workspace_move(.One)
		case .Window_To_Workspace_Two:
			desktop_menu_window_workspace_move(.Two)
		case .Window_To_Workspace_Three:
			desktop_menu_window_workspace_move(.Three)
		case .Window_To_Workspace_Four:
			desktop_menu_window_workspace_move(.Four)
		}
		damage_whole_screen()
	}
}

TRAY_BADGE_GAP :: 4
TASKBAR_PREVIEW_WIDTH :: 184
TASKBAR_PREVIEW_TITLE :: 26 // The name of the group and the line under it.
TASKBAR_PREVIEW_LINE :: 20 // One window of the group.
TASKBAR_PREVIEW_FOOT :: 6
TASKBAR_PREVIEW_GAP :: 2 // Between the bar and the card.
TASKBAR_TRAY_GAP :: 8 // Between the last plate and the tray.

// The plate under the pointer at the last move, and whether its preview
// shows (bar.Taskbar_Preview): a change draws the plates and the preview
// again.
taskbar_preview_state: bar.Taskbar_Preview
// The first place along the bar that no plate reaches, in the last frame:
// the start of the tray. A press and a move read the plates that the eye sees.
taskbar_plates_right: int
// The plates that the last frame drew: the keys walk the plates that the
// eye sees.
taskbar_plate_count: int
// The card of the preview in the last frame; a width of 0: none.
taskbar_preview_area: interface.Area
// The group of the plate under the pointer in this frame: the plates find
// it, and the preview is drawn over the menus after them. A count of 0: none.
taskbar_preview_group: struct {
	x:     int, // The corner of the plate of the group.
	y:     int,
	title: string, // The name as the plate shows it: cut to its room.
	name:  string, // The name of the windows of the group.
	count: int,
}

// taskbar_preview_height gives the height of the preview of a group of
// count windows.
taskbar_preview_height :: proc "contextless" (count: int) -> int {
	return TASKBAR_PREVIEW_TITLE + max(count, 1) * TASKBAR_PREVIEW_LINE + TASKBAR_PREVIEW_FOOT
}

// taskbar_preview_corner gives the corner of the preview of a height of
// the plate at (plate_x, plate_y): next to the bar, away from its edge,
// with a gap of its own. Beside a row it starts at the left of the plate,
// beside a column at the top of the plate; both stay on the screen.
taskbar_preview_corner :: proc "contextless" (plate_x, plate_y, height: int) -> (x, y: int) {
	x, y = bar.menu_corner(bar_layout, plate_x, plate_y, TASKBAR_PREVIEW_WIDTH, height)
	switch bar_layout.edge {
	case .Top:
		return clamp(plate_x, 0, max(0, desktop_width - TASKBAR_PREVIEW_WIDTH)), y + TASKBAR_PREVIEW_GAP
	case .Bottom:
		return clamp(plate_x, 0, max(0, desktop_width - TASKBAR_PREVIEW_WIDTH)), max(0, y - TASKBAR_PREVIEW_GAP)
	case .Left:
		return x + TASKBAR_PREVIEW_GAP, clamp(plate_y, 0, max(0, desktop_height - height))
	case .Right:
		return max(0, x - TASKBAR_PREVIEW_GAP), clamp(plate_y, 0, max(0, desktop_height - height))
	}
	return x, y
}

// desktop_taskbar_preview_records draws the preview of the group of the
// plate under the pointer: a card in the gradient of the cards with a line
// of light under its top border, the icon and the name, a line under them,
// then one line for each window with its state. The window in front has
// the bar of the focus, as in the menu of the windows.
desktop_taskbar_preview_records :: proc "contextless" (table: ^interface.Draw_Table) {
	group := taskbar_preview_group
	if group.count == 0 {
		return
	}
	height := taskbar_preview_height(group.count)
	left, y := taskbar_preview_corner(group.x, group.y, height)
	taskbar_preview_area = {left, y, TASKBAR_PREVIEW_WIDTH, height}
	interface.draw_vertical_gradient(table, left, y, TASKBAR_PREVIEW_WIDTH, height, graphics.colors.card_top, graphics.colors.card_bottom)
	interface.draw_outline(table, left, y, TASKBAR_PREVIEW_WIDTH, height, 1, graphics.colors.title)
	interface.draw_rectangle(table, left + 1, y + 1, TASKBAR_PREVIEW_WIDTH - 2, 1, graphics.shade(graphics.colors.card_top, 135))
	bar.icon_records(table, left + 8, y + 5, bar.icon_of(group.name), graphics.colors.text, graphics.colors.title)
	interface.draw_text(table, left + 8 + bar.ICON_SIZE + 6, y + 5, group.title, graphics.colors.text_strong, interface.FONT_INTERFACE)
	interface.draw_rectangle(table, left + 1, y + TASKBAR_PREVIEW_TITLE - 1, TASKBAR_PREVIEW_WIDTH - 2, 1, graphics.colors.track)
	row := 0
	for position in 0 ..< opened_count {
		client := &clients[opened[position]]
		if !window_listed(client) || system.name_of(client.title[:]) != group.name {
			continue
		}
		line_y := y + TASKBAR_PREVIEW_TITLE + row * TASKBAR_PREVIEW_LINE
		in_front := window_in_front(opened[position])
		state := client.minimized ? "minimized" : (in_front ? (client.maximized ? "active, maximized" : "active") : (client.maximized ? "maximized" : "open"))
		color := client.minimized ? graphics.colors.dim : (in_front ? graphics.colors.text_strong : graphics.colors.text)
		if in_front {
			interface.draw_rectangle(table, left + 10, line_y + 3, 2, TASKBAR_PREVIEW_LINE - 6, graphics.colors.title)
		}
		interface.draw_text(table, left + 24, line_y + 2, state, color, interface.FONT_INTERFACE)
		row += 1
	}
}

// desktop_taskbar_pointer_move draws the plates and the preview again when
// the pointer reaches another plate slot or leaves the plates. The slots
// are at fixed places, so the test needs no pass over the windows; only a
// change damages the card of the preview, the old one and the room of the
// new one.
desktop_taskbar_pointer_move :: proc "contextless" (x, y: int) {
	slot := -1
	if desktop_features_ready && menu_open == .None && tray_state.open == .None {
		slot = bar.plate_at(bar_layout, taskbar_plates_right, x, y)
	}
	if !bar.taskbar_preview_pointer(&taskbar_preview_state, slot, taskbar_preview_reaches(x, y)) {
		return
	}
	taskbar_preview_damage()
	if slot >= 0 {
		height := taskbar_preview_height(order_count)
		plate_x, plate_y, _, _ := bar.plate(bar_layout, slot)
		left, top := taskbar_preview_corner(plate_x, plate_y, height)
		damage_add(left, top, TASKBAR_PREVIEW_WIDTH, height)
	}
}

// taskbar_preview_reaches says if a place is on the card of the preview of
// the last frame, or in the gap between the card and the bar: the pointer
// that goes from the plate to the card crosses that gap.
taskbar_preview_reaches :: proc "contextless" (x, y: int) -> bool {
	area := taskbar_preview_area
	if area.width == 0 {
		return false
	}
	left, top, width, height := area.x, area.y, area.width, area.height
	switch bar_layout.edge {
	case .Top:
		top, height = top - TASKBAR_PREVIEW_GAP, height + TASKBAR_PREVIEW_GAP
	case .Bottom:
		height += TASKBAR_PREVIEW_GAP
	case .Left:
		left, width = left - TASKBAR_PREVIEW_GAP, width + TASKBAR_PREVIEW_GAP
	case .Right:
		width += TASKBAR_PREVIEW_GAP
	}
	return inside(x, y, left, top, width, height)
}

// taskbar_preview_damage draws the plates and the card of the last frame
// again.
taskbar_preview_damage :: proc "contextless" () {
	damage_bar()
	if taskbar_preview_area.width > 0 {
		damage_add(taskbar_preview_area.x, taskbar_preview_area.y, taskbar_preview_area.width, taskbar_preview_area.height)
	}
}

// taskbar_preview_dismiss closes the card of the preview that shows:
// Escape, a press outside the card, a change of the windows
// (src/md/features/desktop_shell_look.md, "The preview closes as a hover
// card does"). It says whether a card closed.
taskbar_preview_dismiss :: proc "contextless" () -> bool {
	if !bar.taskbar_preview_close(&taskbar_preview_state) {
		return false
	}
	taskbar_preview_damage()
	return true
}

// taskbar_preview_press gives a press of any button to the preview: a press
// outside the card closes it.
taskbar_preview_press :: proc "contextless" (x, y: int) {
	if bar.taskbar_preview_press(&taskbar_preview_state, taskbar_preview_reaches(x, y)) {
		taskbar_preview_damage()
	}
}

// taskbar_group_first reports whether the window at a position of the
// order of opening is the first of its name on the shown workspace: the
// plate of a group stands for it, at the place of the first window of the
// group that opened. The bar has the plates of the shown workspace only.
taskbar_group_first :: proc "contextless" (position: int) -> bool {
	client := &clients[opened[position]]
	if !window_listed(client) {
		return false
	}
	name := system.name_of(client.title[:])
	for earlier in 0 ..< position {
		if window_listed(&clients[opened[earlier]]) && system.name_of(clients[opened[earlier]].title[:]) == name {
			return false
		}
	}
	return true
}

// taskbar_group_last_used gives the position in order of the window of a
// name used last on the shown workspace: among the windows shown, or among
// the minimized ones; -1 when the group has none of them.
taskbar_group_last_used :: proc "contextless" (name: string, minimized: bool) -> int {
	for position := order_count - 1; position >= 0; position -= 1 {
		client := &clients[order[position]]
		if window_listed(client) && client.minimized == minimized && system.name_of(client.title[:]) == name {
			return position
		}
	}
	return -1
}

// window_in_front reports whether a client is the window in front and is
// shown: the one that receives the keys.
window_in_front :: proc "contextless" (index: int) -> bool {
	return order_count > 0 && order[order_count - 1] == index && window_shown(&clients[index])
}

// window_shown says whether the screen shows a window: on the shown
// workspace and not minimized. A window that the screen does not show takes
// no press, no key and no pointer event (src/md/features/workspaces.md).
window_shown :: proc "contextless" (client: ^Client) -> bool {
	return !client.minimized && client.workspace == desktop_workspace_shown
}

// window_listed says whether the lists of the desktop name a window: the
// menu of the windows, the plates and the switcher. A minimized window of
// the shown workspace is listed, so the principal can restore it.
window_listed :: proc "contextless" (client: ^Client) -> bool {
	return client.created && client.workspace == desktop_workspace_shown
}

// front_window_shown gives the client of the window in front when the
// screen shows it: the one that receives the keys. ok is false with no such
// window, as when every window of the shown workspace is minimized.
front_window_shown :: proc "contextless" () -> (index: int, ok: bool) {
	if order_count == 0 || !window_shown(&clients[order[order_count - 1]]) {
		return -1, false
	}
	return order[order_count - 1], true
}

// window_minimize minimizes a window and moves it to the back, so the
// keys go to the window that is in front after it.
window_minimize :: proc "contextless" (index: int) {
	clients[index].minimized = true
	for position in 0 ..< order_count {
		if order[position] == index {
			lower(position)
			break
		}
	}
	damage_whole_screen()
}

// The client of the window whose plate the right button pressed: the menu
// of the plate acts on it. -1: none.
taskbar_menu_window := -1

// desktop_taskbar_menu_open opens the menu of the window acts at a press of
// the right button on a plate: on the window of its group used last.
desktop_taskbar_menu_open :: proc "contextless" (x, y: int) -> bool {
	if !desktop_features_ready {
		return false
	}
	position := taskbar_slot_first_position(bar.plate_at(bar_layout, taskbar_plates_right, x, y))
	if position < 0 {
		return false
	}
	name := system.name_of(clients[opened[position]].title[:])
	last_used := taskbar_group_last_used(name, false)
	if last_used < 0 {
		last_used = taskbar_group_last_used(name, true)
	}
	if last_used < 0 {
		return false
	}
	window_switcher_cancel() // window_switcher.odin: a menu takes the keys.
	tray_widget_close()
	taskbar_menu_window = order[last_used]
	client := &clients[taskbar_menu_window]
	items := [4]interface.Context_Menu_Item {
		{id = u32(Desktop_Context_Action.Window_Front), label = client.minimized ? "Restore" : "Bring to front", disabled = window_in_front(taskbar_menu_window)},
		{id = u32(Desktop_Context_Action.Window_Maximize), label = client.maximized ? "Restore size" : "Maximize", shortcut = "Ctrl+Shift+Up", disabled = !client.resizable && !client.maximized},
		{id = u32(Desktop_Context_Action.Window_Minimize), label = "Minimize", disabled = client.minimized},
		{id = u32(Desktop_Context_Action.Window_Close), label = "Close", danger = true, separator_before = true},
	}
	// The menu of a plate opens in the work area, at the pointer, titled with its window.
	interface.context_menu_open_compact(&desktop_context_menu, max(x, desktop_work_left()), max(y, desktop_work_top()), desktop_work_right(), desktop_work_bottom(), items[:], system.name_of(client.title[:]))
	damage_whole_screen()
	return true
}

// desktop_window_menu_open opens the compact window action menu on a right
// click over a window's titlebar or frame.
desktop_window_menu_open :: proc "contextless" (client_index, x, y: int) {
	if !desktop_features_ready || client_index < 0 || client_index >= len(clients) || !clients[client_index].created {
		return
	}
	window_switcher_cancel()
	tray_widget_close()
	taskbar_menu_window = client_index
	client := &clients[client_index]
	items: [4 + len(bar.Workspace) - 1 + 1]interface.Context_Menu_Item
	items[0] = {id = u32(Desktop_Context_Action.Window_Maximize), label = client.maximized ? "Restore" : "Maximize", shortcut = "Ctrl+Shift+Up", disabled = !client.resizable && !client.maximized}
	items[1] = {id = u32(Desktop_Context_Action.Window_Minimize), label = "Minimize"}
	items[2] = {id = u32(Desktop_Context_Action.Window_Snap_Left), label = "Snap left", shortcut = "Ctrl+Shift+Left", separator_before = true}
	items[3] = {id = u32(Desktop_Context_Action.Window_Snap_Right), label = "Snap right", shortcut = "Ctrl+Shift+Right"}
	// The other workspaces, in their order. The keys Ctrl+Alt+Shift with a
	// digit do the same; their text does not fit the compact menu.
	count := 4
	for workspace in bar.Workspace {
		if workspace == client.workspace {
			continue
		}
		items[count] = {id = u32(workspace_move_actions[workspace]), label = workspace_move_labels[workspace], separator_before = count == 4}
		count += 1
	}
	items[count] = {id = u32(Desktop_Context_Action.Window_Close), label = "Close", danger = true, separator_before = true}
	count += 1
	interface.context_menu_open_compact(&desktop_context_menu, max(x, desktop_work_left()), max(y, desktop_work_top()), desktop_work_right(), desktop_work_bottom(), items[:count], system.name_of(client.title[:]))
	damage_whole_screen()
}

// desktop_front_window_menu_open opens the menu of the title bar of the
// window in front, under its title bar: Alt+Space, so each act of that menu
// has a key too.
desktop_front_window_menu_open :: proc "contextless" () -> bool {
	index, shown := front_window_shown()
	if !desktop_features_ready || !shown || !clients[index].created {
		return false
	}
	client := &clients[index]
	desktop_window_menu_open(index, max(client.x, 0), client.y + TITLE_HEIGHT)
	system.log_fact(.Info, Window_Menu_Opened_By_Key{window = window_field(client.title[:])})
	return true
}

// desktop_menu_window_workspace_move moves the window of the menu of a title
// bar to a workspace.
desktop_menu_window_workspace_move :: proc "contextless" (workspace: bar.Workspace) {
	if index, window_there := taskbar_menu_window_take(); window_there {
		_ = desktop_window_workspace_move(index, workspace)
	}
}

// taskbar_menu_window_take gives the window of the menu of a plate, if it
// is still there: a window can close while its menu is open.
taskbar_menu_window_take :: proc "contextless" () -> (index: int, ok: bool) {
	index = taskbar_menu_window
	taskbar_menu_window = -1
	return index, index >= 0 && index < len(clients) && clients[index].created
}

// tray_icon_of gives the icon of a pill of the tray. ok is false for a pill
// that shows its label only.
tray_icon_of :: proc "contextless" (kind: desktop_shell.Tray_Icon_Kind) -> (icon: bar.Icon, ok: bool) {
	switch kind {
	case .Network:
		return .Network, true
	case .Sound:
		return .Sound, true
	case .Capture:
		return .Capture, true
	case .Wide_Grant:
		return .Grant, true
	case .Locale:
		return .Window, false
	}
	return .Window, false
}

// desktop_taskbar_and_tray_records draws the pills of the tray from end, a
// place along the bar, toward the plates, then the plates of the groups of
// windows from the divider to the tray: one plate for each name, with its icon, its name, the count
// of its windows when there are several, and the accent of the group of the
// window in front.
desktop_taskbar_and_tray_records :: proc "contextless" (table: ^interface.Draw_Table, end: int) {
	taskbar_preview_area = {}
	taskbar_preview_group = {}
	if !desktop_features_ready {
		taskbar_plates_right, taskbar_plate_count = 0, 0
		return
	}
	// 1. The tray, from end along the bar toward the plates
	// (bar.tray_item): a pill keeps the room of one plate at least. A pill
	// too wide for a column shows its icon alone, or its label cut to the
	// column.
	tray_end := end
	for &entry in desktop_tray.entries {
		if !entry.active {
			continue
		}
		label := string(entry.label[:entry.len])
		icon, has_icon := tray_icon_of(entry.kind)
		room := bar.tray_room(bar_layout, tray_end, TASKBAR_TRAY_GAP)
		content := label != "" ? interface.text_measured_width(table, interface.FONT_INTERFACE, label) : 0
		if has_icon {
			content += bar.ICON_SIZE + (label != "" ? 4 : 0)
		}
		if content + 2 * bar.PADDING > room && bar.is_column(bar_layout) && room > 0 {
			if has_icon {
				label, content = "", bar.ICON_SIZE
			} else {
				label = interface.text_fit(table, interface.FONT_INTERFACE, label, room - 2 * bar.PADDING)
				content = interface.text_measured_width(table, interface.FONT_INTERFACE, label)
			}
		}
		pill_width := content + 2 * bar.PADDING
		if pill_width > room {
			break
		}
		pill_x, pill_y, pill_start := bar.tray_item(bar_layout, tray_end, pill_width, bar.TRAY_HEIGHT)
		foreground := graphics.colors.text
		if entry.alert {
			interface.draw_vertical_gradient(table, pill_x, pill_y, pill_width, bar.TRAY_HEIGHT, graphics.shade(graphics.colors.stop_process, 115), graphics.shade(graphics.colors.stop_process, 85))
			interface.draw_rectangle(table, pill_x, pill_y, pill_width, 1, graphics.shade(graphics.colors.stop_process, 140))
			foreground = graphics.COLOR_WHITE
		}
		content_x := pill_x + bar.PADDING
		if has_icon {
			bar.icon_records(table, content_x, pill_y + (bar.TRAY_HEIGHT - bar.ICON_SIZE) / 2, icon, foreground, entry.alert ? graphics.COLOR_WHITE : graphics.colors.title)
			content_x += bar.ICON_SIZE + 4
		}
		if label != "" {
			interface.draw_text(table, content_x, pill_y + (bar.TRAY_HEIGHT - graphics.CELL_HEIGHT) / 2, label, foreground, interface.FONT_INTERFACE)
		}
		tray_end = pill_start - TRAY_BADGE_GAP
	}
	taskbar_plates_right = tray_end - TASKBAR_TRAY_GAP
	// 2. The plates of the groups of windows, in the order in which their
	// first windows opened: the focus changes the look of a plate, never its
	// place.
	slot := 0
	for position in 0 ..< opened_count {
		if !taskbar_group_first(position) {
			continue
		}
		x, y, width, height := bar.plate(bar_layout, slot)
		if bar.plate_end(bar_layout, slot) > taskbar_plates_right {
			break
		}
		client := &clients[opened[position]]
		name := system.name_of(client.title[:])
		same_count := 0
		any_focus := false
		all_minimized := true
		for other in position ..< opened_count {
			other_client := &clients[opened[other]]
			if !window_listed(other_client) || system.name_of(other_client.title[:]) != name {
				continue
			}
			same_count += 1
			if window_in_front(opened[other]) {
				any_focus = true
			}
			if !other_client.minimized {
				all_minimized = false
			}
		}
		hovered := slot == bar.taskbar_preview_slot(&taskbar_preview_state) && menu_open == .None && tray_state.open == .None
		// The plate in front is a step lighter than the bar: white text
		// reads on the steel plate of the dark appearance and vanishes on
		// the white plate of the light one, so the text is the strong text.
		// The light blue of the accent vanishes there too.
		foreground := any_focus ? graphics.colors.text_strong : (all_minimized ? graphics.colors.dim : graphics.colors.text)
		focus_accent := graphics.appearance == .Dark ? graphics.shade(graphics.colors.title, 160) : graphics.colors.title
		if any_focus {
			// The group of the window in front: a raised steel plate, a line
			// of light under its top edge, and an accent of 2 pixels at its foot.
			interface.draw_vertical_gradient(table, x, y, width, height, graphics.shade(graphics.colors.card_top, 135), graphics.shade(graphics.colors.card_bottom, 120))
			interface.draw_outline(table, x, y, width, height, 1, graphics.shade(graphics.colors.track, 130))
			interface.draw_rectangle(table, x + 1, y + 1, width - 2, 1, graphics.shade(graphics.colors.card_top, 155))
			interface.draw_rectangle(table, x + 1, y + height - 3, width - 2, 2, graphics.colors.title)
		} else if !all_minimized || hovered {
			// An open group, or one under the pointer: a quiet plate.
			top_color := hovered ? graphics.shade(graphics.colors.card_top, 120) : graphics.colors.card_top
			bottom_color := hovered ? graphics.shade(graphics.colors.card_bottom, 110) : graphics.colors.card_bottom
			interface.draw_vertical_gradient(table, x, y, width, height, top_color, bottom_color)
			interface.draw_outline(table, x, y, width, height, 1, graphics.colors.track)
		} else {
			// A group of minimized windows: no plate, a quiet line at its foot.
			interface.draw_rectangle(table, x + 10, y + height - 2, width - 20, 1, graphics.colors.dim)
		}
		bar.icon_records(table, x + bar.PADDING, y + (height - bar.ICON_SIZE) / 2, client.icon, foreground, any_focus ? focus_accent : graphics.colors.title)
		text_x := x + bar.PADDING + bar.ICON_SIZE + 6
		count_room := same_count > 1 ? bar.PLATE_COUNT_ROOM : 0
		fit := interface.text_fit(table, interface.FONT_INTERFACE, name, x + width - bar.PADDING - count_room - text_x)
		interface.draw_text(table, text_x, y + (height - graphics.CELL_HEIGHT) / 2, fit, foreground, interface.FONT_INTERFACE)
		if same_count > 1 {
			// A stack of windows: an edge at the right of the plate, and the count.
			interface.draw_rectangle(table, x + width - 3, y + 4, 1, height - 8, graphics.colors.dim)
			digit := u8('0' + min(same_count, 9))
			interface.draw_character(table, x + width - 15, y + (height - graphics.CELL_HEIGHT) / 2, digit, graphics.colors.dim)
		}
		// The preview lists the windows of a group of several, under the
		// pointer: a plate of one window says all that the preview would.
		if hovered && taskbar_preview_state.shown && same_count > 1 && !desktop_context_menu.open {
			taskbar_preview_group = {x = x, y = y, title = fit, name = name, count = same_count}
		}
		slot += 1
	}
	taskbar_plate_count = slot
}

// desktop_taskbar_press acts on the group of a plate of the bar.
desktop_taskbar_press :: proc "contextless" (click_x, click_y: int) -> bool {
	if !desktop_features_ready {
		return false
	}
	return desktop_taskbar_slot_activate(bar.plate_at(bar_layout, taskbar_plates_right, click_x, click_y))
}

// taskbar_slot_first_position gives the position in the order of opening
// of the first window of the group of a plate slot, or -1.
taskbar_slot_first_position :: proc "contextless" (wanted: int) -> int {
	if wanted < 0 {
		return -1
	}
	slot := 0
	for position in 0 ..< opened_count {
		if !taskbar_group_first(position) {
			continue
		}
		if slot == wanted {
			return position
		}
		slot += 1
	}
	return -1
}

// desktop_taskbar_slot_activate does the act of a press on a plate slot
// (bar.plate_act): from the pointer, or from Enter on the plate that has
// the focus of the keys. false: no group has that slot.
desktop_taskbar_slot_activate :: proc "contextless" (wanted: int) -> bool {
	if !desktop_features_ready {
		return false
	}
	first := taskbar_slot_first_position(wanted)
	if first < 0 {
		return false
	}
	name := system.name_of(clients[opened[first]].title[:])
	// The windows of the shown workspace, from the back: the last is the
	// window in front, since a switch puts them in front of the others.
	windows: [CLIENT_CAPACITY]bar.Plate_Window
	positions: [CLIENT_CAPACITY]int
	count := 0
	for position in 0 ..< order_count {
		client := &clients[order[position]]
		if !window_listed(client) {
			continue
		}
		windows[count] = {name = system.name_of(client.title[:]), minimized = client.minimized}
		positions[count] = position
		count += 1
	}
	act, place, found := bar.plate_press(windows[:count], name)
	if !found {
		return false
	}
	position := positions[place]
	index := order[position]
	switch act {
	case .Minimize:
		window_minimize(index)
		system.log_fact(.Info, Plate_Minimized{window = window_field(clients[index].title[:])})
	case .Raise:
		if raise(position) {
			system.log_fact(.Info, Plate_Raised{window = window_field(clients[index].title[:])})
		}
	case .Restore:
		if raise(position) {
			clients[index].minimized = false
			system.log_fact(.Info, Plate_Restored{window = window_field(clients[index].title[:])})
		}
	}
	damage_whole_screen()
	return true
}

desktop_context_menu_records :: proc "contextless" (table: ^interface.Draw_Table) {
	if desktop_context_menu.open {
		interface.context_menu_draw(table, &desktop_context_menu)
	}
}

desktop_magnifier_sample :: proc "contextless" (dst_x, dst_y: int) -> graphics.Color {
	zoom := max(i32(12), i32(desktop_magnifier.zoom_eighths))
	src_x := clamp(int(desktop_magnifier.view_x) + (dst_x * 8) / int(zoom), 0, max(0, frame.width - 1))
	src_y := clamp(int(desktop_magnifier.view_y) + (dst_y * 8) / int(zoom), 0, max(0, frame.height - 1))
	color := frame.pixels[src_y * frame.stride + src_x]
	switch desktop_magnifier.filter {
	case .Normal:
		return color
	case .Inverted:
		return (^graphics.Color)(&color)^ ~ 0x00FF_FFFF
	case .High_Contrast:
		r := (color >> 16) & 0xFF
		g := (color >> 8) & 0xFF
		b := color & 0xFF
		luma := (r * 3 + g * 6 + b) / 10
		return luma >= 96 ? graphics.COLOR_WHITE : graphics.Color(0x0000_0000)
	}
	return color
}

// desktop_workspace_show shows a workspace. Its windows go in front of the
// others in the order, each group in its order, so the window that had the
// focus on that workspace has it again (src/md/features/workspaces.md).
// false: a drag holds a window, and would go on with a window that the
// screen no longer shows.
desktop_workspace_show :: proc "contextless" (workspace: bar.Workspace) -> bool {
	if !desktop_features_ready || workspace_refused_during_drag(workspace) {
		return false
	}
	if workspace == desktop_workspace_shown {
		return true
	}
	pointer_lock_release(.Focus_Lost)
	pointer_leaves_front()
	// A mode of the arrow keys keeps what it did, as a press of the pointer
	// does: its window leaves the screen.
	keyboard_window_end(true)
	desktop_workspace_shown = workspace
	workspace_order_apply()
	// What names a window of the workspace that leaves the screen closes.
	window_switcher_cancel()
	taskbar_preview_dismiss()
	if desktop_context_menu.open {
		desktop_context_menu_damage()
		desktop_context_menu.open = false
	}
	taskbar_menu_window = -1
	if bar_focus.kind != .None {
		bar_focus_leave() // keyboard_desktop.odin: it closes the menu too.
	} else if menu_open != .None {
		menu_close()
	}
	windows_menu_rows_build() // start_menu.odin
	palette_entries_refresh()
	damage_whole_screen()
	system.log_fact(.Info, Workspace_Shown{workspace = u64(bar.workspace_number(workspace))})
	return true
}

// workspace_refused_during_drag says whether a drag of a window holds it,
// and logs the refusal of the workspace: the drag would go on with a window
// that the screen no longer shows. The workspace already shown is no change.
workspace_refused_during_drag :: proc "contextless" (workspace: bar.Workspace) -> bool {
	if workspace == desktop_workspace_shown || (dragging < 0 && resizing < 0) {
		return false
	}
	system.log_fact(.Info, Workspace_Refused_During_Drag{workspace = u64(bar.workspace_number(workspace))})
	return true
}

// workspace_order_apply puts the windows of the shown workspace in front of
// the others in the order, each group in its order (bar.workspace_order).
workspace_order_apply :: proc "contextless" () {
	workspace_of: [CLIENT_CAPACITY]bar.Workspace
	for &client, index in clients {
		workspace_of[index] = client.workspace
	}
	ordered: [CLIENT_CAPACITY]int
	if bar.workspace_order(order[:order_count], workspace_of[:], desktop_workspace_shown, ordered[:]) {
		copy(order[:order_count], ordered[:order_count])
	}
}

// desktop_window_workspace_move moves a window to a workspace, shows that
// workspace and brings the window to its front: the principal sees where
// the window went, and the window keeps the focus. A move to the workspace
// of the window changes nothing.
desktop_window_workspace_move :: proc "contextless" (index: int, workspace: bar.Workspace) -> bool {
	if !desktop_features_ready || index < 0 || index >= CLIENT_CAPACITY || !clients[index].created || workspace_refused_during_drag(workspace) {
		return false
	}
	client := &clients[index]
	if client.workspace == workspace {
		return true
	}
	client.workspace = workspace
	system.log_fact(.Info, Window_Moved_To_Workspace{window = window_field(client.title[:]), workspace = u64(bar.workspace_number(workspace))})
	_ = desktop_workspace_show(workspace)
	client.minimized = false
	for position in 0 ..< order_count {
		if order[position] == index {
			raise(position)
			break
		}
	}
	return true
}

// desktop_snap_window gives client the frame of a zone of the work area.
desktop_snap_window :: proc "contextless" (client: ^Client, zone: desktop_layout.Snap_Zone) -> bool {
	if !desktop_features_ready || client == nil {
		return false
	}
	if zone == .Maximized {
		return desktop_toggle_maximize(client)
	}
	// The same refusal as the maximize: the answer to a request would give
	// the window a size under the new one.
	if !client.created || window_held_by_input(client) || window_waits_for_answer(client) {
		return false
	}
	x, y, outer_width, outer_height, ok := desktop_zone_frame(zone)
	if !ok {
		return false
	}
	if client.maximized {
		client.maximized = false
		system.log_fact(.Info, Window_Restored{window = window_field(client.title[:])})
		palette_entries_refresh()
	}
	client.snap_zone = zone
	client.restore_size_due = false
	client.bar_refit_due = false
	window_frame_take(client, x, y, outer_width, outer_height)
	return true
}

// desktop_snap_front_window gives the window in front the frame of a zone
// of the work area. The zone Maximized toggles the maximized state, so the
// button of the title bar, the menu and Ctrl+Shift+Up take one path.
desktop_snap_front_window :: proc "contextless" (zone: desktop_layout.Snap_Zone) -> bool {
	index, shown := front_window_shown()
	if !desktop_features_ready || !shown {
		return false
	}
	return desktop_snap_window(&clients[index], zone)
}

// desktop_zone_frame gives the frame of a zone of the work area: its place
// and its outer size, in logical pixels.
desktop_zone_frame :: proc "contextless" (zone: desktop_layout.Snap_Zone) -> (x, y, outer_width, outer_height: int, ok: bool) {
	rect, found := desktop_layout.snap_zone_rect(desktop_work_area_of(), zone)
	if !found {
		return 0, 0, 0, 0, false
	}
	return int(rect.x), int(rect.y), int(rect.width), int(rect.height), true
}

// desktop_toggle_maximize gives a window the whole work area, or gives a
// maximized window back the place and the size that it had before. The size
// is a request to the process of the window, as at the end of a drag of its
// edges, within the limits that the process declared: a window that is not
// resizable only moves. A window whose last request has no answer yet is
// not maximized: the answer would change its size under the new one. A
// maximized window in that state takes back its place at once, and asks
// for its saved size when the request ends (desktop_restore_size_after_answer):
// a process that never answers cannot keep its window over the whole screen. A drag of the edges of the window
// or a resize by keys holds it: the toggle waits for their end.
desktop_toggle_maximize :: proc "contextless" (client: ^Client) -> bool {
	if client == nil || !client.created || window_held_by_input(client) {
		return false
	}
	if !client.maximized {
		if !client.resizable || window_waits_for_answer(client) {
			return false
		}
		x, y, outer_width, outer_height, ok := desktop_zone_frame(.Maximized)
		if !ok {
			return false
		}
		client.saved_x, client.saved_y = client.x, client.y
		client.saved_width, client.saved_height = client.width, client.height
		client.maximized = true
		client.snap_zone = .Maximized
		client.restore_size_due = false
		client.bar_refit_due = false
		system.log_fact(.Info, Window_Maximized{window = window_field(client.title[:])})
		window_frame_take(client, x, y, outer_width, outer_height)
	} else {
		client.maximized = false
		client.snap_zone = .Floating
		client.bar_refit_due = false
		system.log_fact(.Info, Window_Restored{window = window_field(client.title[:])})
		// A request that waits cannot be crossed: the window takes its
		// place now, and asks for its size when the request ends.
		client.restore_size_due = window_waits_for_answer(client)
		window_place_and_size_take(client, client.saved_x, client.saved_y, client.saved_width, client.saved_height)
	}
	palette_entries_refresh() // The entry of the window in front names the maximize or the restore.
	damage_whole_screen()
	return true
}

// desktop_restore_size_after_answer asks for the saved size of a window
// whose restore came while a request waited, once that request ended: its
// answer, a decline or a refusal. The place stays where the restore put it.
// Also runs any deferred bar refit for a maximized or snapped window.
desktop_restore_size_after_answer :: proc "contextless" (client: ^Client) {
	if window_waits_for_answer(client) {
		return
	}
	if client.restore_size_due && !client.maximized {
		client.restore_size_due = false
		window_place_and_size_take(client, client.x, client.y, client.saved_width, client.saved_height)
		return
	}
	if client.bar_refit_due {
		client.bar_refit_due = false
		if client.maximized {
			window_fit_now(client) // scale.odin
		} else if desktop_layout.snap_zone_is_half(client.snap_zone) {
			_ = desktop_snap_window(client, client.snap_zone)
		}
	}
}

// desktop_restore_under_pointer gives a maximized window that a drag of its
// title moves the place and the size of before its maximize. The pointer
// keeps the same part of the title, so the smaller window comes under the
// pointer and the drag goes on. While a request of the window waits for its
// answer, the window stays maximized and moves: the next move tries again.
desktop_restore_under_pointer :: proc "contextless" (client: ^Client) {
	if !client.maximized || window_waits_for_answer(client) {
		return
	}
	frame_width := client.decoration == .Client ? 0 : 2 * BORDER
	drag_x = bar.restored_hold_x(drag_x, client.width + frame_width, client.saved_width + frame_width)
	client.maximized = false
	client.snap_zone = .Floating
	client.bar_refit_due = false
	system.log_fact(.Info, Window_Restored{window = window_field(client.title[:])})
	window_place_and_size_take(client, pointer_x - drag_x, pointer_y - drag_y, client.saved_width, client.saved_height)
	palette_entries_refresh()
	damage_whole_screen()
}

// window_waits_for_answer says whether the process of a window has a
// request of a size or a surface to answer: a new request would cross it.
window_waits_for_answer :: proc "contextless" (client: ^Client) -> bool {
	return client.resize_asked || client.resize_pictures != nil || client.released
}

// window_held_by_input says whether a drag of the edges or a mode of the
// arrow keys holds a window: their end asks for its size.
window_held_by_input :: proc "contextless" (client: ^Client) -> bool {
	return (resizing >= 0 && &clients[resizing] == client) || (keyboard_window_mode != .None && keyboard_window >= 0 && &clients[keyboard_window] == client)
}

desktop_toggle_minimize :: proc "contextless" (client: ^Client) {
	if client == nil {
		return
	}
	if !client.minimized {
		// A minimized window gives the keys to the window behind it.
		for index in 0 ..< len(clients) {
			if &clients[index] == client {
				window_minimize(index)
				return
			}
		}
	}
	client.minimized = !client.minimized
	damage_whole_screen()
}

desktop_magnifier_set :: proc "contextless" (zoom_eighths: u16, tx, ty: i32) -> bool {
	if !desktop_features_ready {
		return false
	}
	// The principal took the magnifier over: the last assistive holder that
	// detaches must not end a magnification that it did not ask for.
	assistive_magnifying = false
	if zoom_eighths == 0 {
		desktop_magnifier.enabled = false
		damage_whole_screen()
		return true
	}
	if zoom_eighths < 12 || zoom_eighths > 64 {
		return false
	}
	desktop_magnifier.zoom_eighths = zoom_eighths
	desktop_magnifier.enabled = true
	desktop_magnifier_focus_logical(int(tx), int(ty))
	damage_whole_screen()
	return true
}

desktop_magnifier_toggle :: proc "contextless" (tx, ty: i32) {
	if !desktop_features_ready {
		return
	}
	assistive_magnifying = false
	desktop_magnifier.enabled = !desktop_magnifier.enabled
	if desktop_magnifier.enabled {
		desktop_magnifier_focus_logical(int(tx), int(ty))
	}
	damage_whole_screen()
}

// desktop_magnifier_focus_logical maps a logical pointer coordinate into
// physical framebuffer pixels and pans the magnified viewport proportionally
// so the magnified pixel under the cursor always matches the pointer across
// the entire screen, including corners and the bar.
desktop_magnifier_focus_logical :: proc "contextless" (lx, ly: int) {
	if !desktop_magnifier.enabled || frame.width <= 0 || frame.height <= 0 {
		return
	}
	desktop_magnifier.screen_w = i32(frame.width)
	desktop_magnifier.screen_h = i32(frame.height)
	zoom := max(i32(12), i32(desktop_magnifier.zoom_eighths))
	view_w := (desktop_magnifier.screen_w * 8) / zoom
	view_h := (desktop_magnifier.screen_h * 8) / zoom
	max_x := max(i32(0), desktop_magnifier.screen_w - view_w)
	max_y := max(i32(0), desktop_magnifier.screen_h - view_h)
	px := clamp(i32(screen_pixel_of(lx)), 0, max(i32(0), desktop_magnifier.screen_w - 1))
	py := clamp(i32(screen_pixel_of(ly)), 0, max(i32(0), desktop_magnifier.screen_h - 1))
	desktop_magnifier.view_x = clamp((px * max_x) / max(i32(1), desktop_magnifier.screen_w - 1), 0, max_x)
	desktop_magnifier.view_y = clamp((py * max_y) / max(i32(1), desktop_magnifier.screen_h - 1), 0, max_y)
}

desktop_magnifier_zoom_step :: proc "contextless" (delta_eighths: i32) {
	if !desktop_features_ready || !desktop_magnifier.enabled {
		return
	}
	next := clamp(i32(desktop_magnifier.zoom_eighths) + delta_eighths, 12, 64)
	if u16(next) == desktop_magnifier.zoom_eighths {
		return
	}
	desktop_magnifier.zoom_eighths = u16(next)
	desktop_magnifier_focus_logical(pointer_x, pointer_y)
	damage_whole_screen()
}

desktop_magnifier_track :: proc "contextless" (tx, ty: i32) {
	if !desktop_features_ready || !desktop_magnifier.enabled {
		return
	}
	before_x, before_y := desktop_magnifier.view_x, desktop_magnifier.view_y
	desktop_magnifier_focus_logical(int(tx), int(ty))
	if desktop_magnifier.view_x != before_x || desktop_magnifier.view_y != before_y {
		damage_whole_screen()
	}
}

MAGNIFIER_BAR_WIDTH :: 236
MAGNIFIER_BAR_HEIGHT :: 30
MAGNIFIER_BAR_MARGIN :: 8
MAGNIFIER_BUTTON_GAP :: 6
MAGNIFIER_STEP_BUTTON_WIDTH :: 24
MAGNIFIER_OFF_BUTTON_WIDTH :: 44
MAGNIFIER_BUTTON_HEIGHT :: 22

// desktop_magnifier_bar_layout gives the logical rectangles of the floating
// magnifier control bar and its zoom-out, zoom-in, and off buttons.
desktop_magnifier_bar_layout :: proc "contextless" () -> (bar_rect, minus_rect, plus_rect, off_rect: Rectangle) {
	bx := max(desktop_work_left() + MAGNIFIER_BAR_MARGIN, (desktop_work_left() + desktop_work_right() - MAGNIFIER_BAR_WIDTH) / 2)
	by := desktop_work_top() + MAGNIFIER_BAR_MARGIN
	bar_rect = {bx, by, bx + MAGNIFIER_BAR_WIDTH, by + MAGNIFIER_BAR_HEIGHT}
	btn_y := by + (MAGNIFIER_BAR_HEIGHT - MAGNIFIER_BUTTON_HEIGHT) / 2
	off_x := bar_rect.right - MAGNIFIER_BAR_MARGIN - MAGNIFIER_OFF_BUTTON_WIDTH
	plus_x := off_x - MAGNIFIER_BUTTON_GAP - MAGNIFIER_STEP_BUTTON_WIDTH
	minus_x := plus_x - MAGNIFIER_BUTTON_GAP - MAGNIFIER_STEP_BUTTON_WIDTH
	minus_rect = {minus_x, btn_y, minus_x + MAGNIFIER_STEP_BUTTON_WIDTH, btn_y + MAGNIFIER_BUTTON_HEIGHT}
	plus_rect = {plus_x, btn_y, plus_x + MAGNIFIER_STEP_BUTTON_WIDTH, btn_y + MAGNIFIER_BUTTON_HEIGHT}
	off_rect = {off_x, btn_y, off_x + MAGNIFIER_OFF_BUTTON_WIDTH, btn_y + MAGNIFIER_BUTTON_HEIGHT}
	return
}

// desktop_magnifier_bar_records draws the compact magnifier control bar at the
// top-center of the work area whenever magnification is active.
desktop_magnifier_bar_records :: proc "contextless" (table: ^interface.Draw_Table) {
	if !desktop_features_ready || !desktop_magnifier.enabled {
		return
	}
	bar_rect, minus_rect, plus_rect, off_rect := desktop_magnifier_bar_layout()
	bw := bar_rect.right - bar_rect.left
	bh := bar_rect.bottom - bar_rect.top
	interface.draw_vertical_gradient(table, bar_rect.left, bar_rect.top, bw, bh, graphics.colors.card_top, graphics.colors.card_bottom)
	interface.draw_outline(table, bar_rect.left, bar_rect.top, bw, bh, 1, graphics.colors.title)
	interface.draw_rectangle(table, bar_rect.left + 1, bar_rect.top + 1, bw - 2, 1, graphics.shade(graphics.colors.card_top, 125))

	// Format zoom factor in eighths ("Magnifier 2x" or "Magnifier 1.5x").
	label_buf: [24]u8
	w := system.Writer{buffer = label_buf[:]}
	system.write_part(&w, "Magnifier ")
	eighths := u64(max(u16(12), desktop_magnifier.zoom_eighths))
	system.write_unsigned(&w, eighths / 8)
	rem := eighths % 8
	if rem != 0 {
		system.write_part(&w, ".")
		// Eighths fractional tenths: 4->5, 2->25, 6->75, 1->12, 3->37, 5->62, 7->87.
		frac := (rem * 100) / 8
		if frac % 10 == 0 {
			system.write_unsigned(&w, frac / 10)
		} else {
			system.write_unsigned(&w, frac)
		}
	}
	system.write_part(&w, "x")
	text_y := bar_rect.top + (bh - graphics.CELL_HEIGHT) / 2
	interface.draw_text(table, bar_rect.left + 10, text_y, system.written(&w), graphics.colors.text_strong, interface.FONT_INTERFACE)

	draw_btn :: proc "contextless" (table: ^interface.Draw_Table, r: Rectangle, label: string, accent: bool) {
		rw := r.right - r.left
		rh := r.bottom - r.top
		hovered := pointer_x >= r.left && pointer_x < r.right && pointer_y >= r.top && pointer_y < r.bottom
		bg := accent ? graphics.colors.title : (hovered ? graphics.colors.card_top : graphics.colors.background)
		fg := accent ? graphics.COLOR_WHITE : graphics.colors.text_strong
		border := accent ? graphics.colors.title : graphics.colors.track
		interface.draw_rectangle(table, r.left, r.top, rw, rh, bg)
		interface.draw_outline(table, r.left, r.top, rw, rh, 1, border)
		tw := interface.text_measured_width(table, interface.FONT_INTERFACE, label)
		tx := r.left + max(2, (rw - tw) / 2)
		ty := r.top + (rh - graphics.CELL_HEIGHT) / 2
		interface.draw_text(table, tx, ty, label, fg, interface.FONT_INTERFACE)
	}
	draw_btn(table, minus_rect, "-", false)
	draw_btn(table, plus_rect, "+", false)
	draw_btn(table, off_rect, "Off", true)
}

// desktop_magnifier_bar_press handles left-clicks on the active magnifier bar.
desktop_magnifier_bar_press :: proc "contextless" (px, py: int) -> bool {
	if !desktop_features_ready || !desktop_magnifier.enabled {
		return false
	}
	bar_rect, minus_rect, plus_rect, off_rect := desktop_magnifier_bar_layout()
	if px < bar_rect.left || px >= bar_rect.right || py < bar_rect.top || py >= bar_rect.bottom {
		return false
	}
	if px >= minus_rect.left && px < minus_rect.right && py >= minus_rect.top && py < minus_rect.bottom {
		desktop_magnifier_zoom_step(-4)
		return true
	}
	if px >= plus_rect.left && px < plus_rect.right && py >= plus_rect.top && py < plus_rect.bottom {
		desktop_magnifier_zoom_step(4)
		return true
	}
	if px >= off_rect.left && px < off_rect.right && py >= off_rect.top && py < off_rect.bottom {
		desktop_magnifier_toggle(i32(pointer_x), i32(pointer_y))
		return true
	}
	return true
}

desktop_shortcut_key :: proc "contextless" (code: u32, character: rune, pressed: bool, modifiers: u32) -> bool {
	if !desktop_features_ready || !pressed {
		return false
	}
	ctrl_shift := u32(display.MODIFIER_CONTROL | display.MODIFIER_SHIFT)
	if code == display.KEY_SPACE && modifiers & (ctrl_shift | display.MODIFIER_ALT) == display.MODIFIER_ALT {
		return desktop_front_window_menu_open()
	}
	if (modifiers & ctrl_shift) != ctrl_shift {
		return false
	}
	// Control+Shift with a digit shows a workspace; with Alt too, the
	// window in front moves there (src/md/features/workspaces.md).
	if workspace, is_digit := bar.workspace_of_key(character); is_digit {
		if modifiers & display.MODIFIER_ALT == 0 {
			return desktop_workspace_show(workspace)
		}
		index, shown := front_window_shown()
		return shown && desktop_window_workspace_move(index, workspace)
	}
	switch code {
	case display.KEY_LEFT:
		return desktop_snap_front_window(.Left_Half)
	case display.KEY_RIGHT:
		return desktop_snap_front_window(.Right_Half)
	case display.KEY_UP:
		return desktop_snap_front_window(.Maximized)
	}
	switch character {
	case 'm', 'M':
		desktop_magnifier_toggle(i32(pointer_x), i32(pointer_y))
		return true
	case '+', '=':
		if desktop_magnifier.enabled {
			desktop_magnifier_zoom_step(4)
			return true
		}
	case '-', '_':
		if desktop_magnifier.enabled {
			desktop_magnifier_zoom_step(-4)
			return true
		}
	case '0', ')':
		if desktop_magnifier.enabled {
			desktop_magnifier_toggle(i32(pointer_x), i32(pointer_y))
			return true
		}
	}
	return false
}

desktop_notification_post :: proc "contextless" (source_id: u64, urgency: notifications.Urgency, now_ms: u64, title, body: []u8, label: []u8 = nil, cards_limit := 0) -> (id: u64, refusal: notifications.Notification_Refusal) {
	if !desktop_features_ready {
		return 0, .Nil_Queue
	}
	id, refusal = notifications.queue_post(&desktop_notifications, source_id, urgency, now_ms, display_choices_in_force.notification_show_milliseconds, title, body, label, cards_limit)
	if refusal != .None {
		return 0, refusal
	}
	desktop_damage_notifications()
	// The history shows the label too: "clock: the timer ended". The
	// label comes from the connection, so a card of the history names its
	// process as the banner does.
	// A labelled source keeps at most bar.NOTIFICATION_RECORDS_PER_SOURCE_LIMIT
	// records in the history: it cannot push the cards of the principal out.
	if len(label) == 0 {
		tray_notification_keep(title, body, source_id) // tray_widgets.odin
	} else {
		labelled: [notifications.MAX_LABEL_BYTES + 2 + notifications.MAX_TITLE_BYTES]u8
		count := copy(labelled[:], label)
		count += copy(labelled[count:], ": ")
		count += copy(labelled[count:], title)
		tray_notification_keep(labelled[:count], body, source_id, bar.NOTIFICATION_RECORDS_PER_SOURCE_LIMIT)
	}
	return id, .None
}
