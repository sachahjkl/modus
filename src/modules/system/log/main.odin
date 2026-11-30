// A system tool: the log of the machine, as rows that a developer filters,
// searches, follows and reads field by field
// (src/md/features/log_window.md).
//
// **What it is for.** The log is the one record of what the machine did:
// the kernel and every process write to it, and the serial port prints the
// same texts. This process shows the log as [log records](term:log-record)
// with typed fields, not as lines of text: a reader sees at once which
// process wrote a record, at which [level](term:level), and which parts of
// the text are values (a number, a size, a time, a module, a version, a
// status: the [value runs](term:value-run)).
//
// **What a reader sees.** Start it from the start menu, or with
// `start("log")` in the console. The window has:
//
// - the filter bar: the levels, each with its count of kept rows, the
//   search, and the toggle Follow;
// - the processes, each with its count of kept rows: a choice filters the
//   rows;
// - the table of the rows: the time in seconds, the process, the level
//   and the text, each value in the color of its kind. A
//   [log fact](term:log-fact) is the sentence of its fact template, which
//   the window writes from the module file of the boot image that the fact
//   names; a fact whose module the image does not hold is its raw form;
// - the chosen row with each of its fields, and the fields of a fact;
// - the rows shown and kept, the records gone before its start and the
//   records lost since.
//
// At its start it writes two records: `log: the memory of the log: <count>
// records in <size>` and `log: ok, <count> records, <count> gone before its
// start, <count> lost since, <count> processes`.
//
// **Its grants**: **Log_Records**, the memory of the log records with the
// right Read; **Serve**, its exports; **Image**, the boot image read-only,
// in which it finds the module file of a fact. The process writes no
// record in the name of another process: the kernel sets the process, the
// thread and the time of each record.
//
// **Its exports** (`exports.odin`): `records`, `value_runs` and
// `fact_records`: the records of its principal to a caller that
// [acts for the principal](term:acts-for-the-principal), and its
// [own records](term:own-records) to each other caller.
// `process_records` and `process_value_runs`: the records of one process
// whose process handle the caller lends, such as a child of the caller.
//
// ```
// connect("log")
// log.records(0)
// log.records(0) |> where(level = Error)
// ```
package log

import "base:intrinsics"
import "internal:log/log_history"
import "modus:contract/accessibility"
import "modus:contract/call_outcome"
import "modus:contract/enum_word"
import "modus:contract/isolated"
import "modus:contract/log_scope"
import module "modus:contract/module"
import op "modus:contract/operation"
import "modus:contract/scale_factor"
import "modus:contract/value_kinds"
import "modus:display"
import "modus:graphics"
import "modus:interface"
import "modus:layout"
import "modus:system"

// The size of the window at its start, and its bounds. At the least size
// the filter bar, the head of the detail pane and four rows fit, and the
// window fits the least work area with its title.
WIDTH :: 1040
HEIGHT :: 680
LEAST_WIDTH :: 720
LEAST_HEIGHT :: 320
#assert(LEAST_HEIGHT + 40 <= scale_factor.WORK_AREA_LEAST_HEIGHT)
LARGEST_WIDTH :: 1440
LARGEST_HEIGHT :: 900
// The tool counts the module, its stack, and its window at the largest size
// and scale.
MODULE_BUDGET :: system.Stated_Budget{window_width = LARGEST_WIDTH, window_height = LARGEST_HEIGHT}

// Inline capacity: the records of a frame at the largest size: the rows of
// the table (a band, a row element, two cells, the mark of the level and a
// piece for each value run), the rows of the processes, the filter bar and
// the detail pane with the fields of a fact. A table that is full draws the
// rest at the next whole frame.
WINDOW_RECORDS_CAPACITY :: 3072
WINDOW_TEXT_CAPACITY :: 32768
window_memory: interface.Window_Memory(WINDOW_RECORDS_CAPACITY, WINDOW_TEXT_CAPACITY)

MARGIN :: 12
GAP :: graphics.GAP
BAR_HEIGHT :: 32
FOLLOW_WIDTH :: 176
PROCESSES_WIDTH :: 232
DETAIL_HEIGHT :: 200
STATUS_HEIGHT :: 20
DETAIL_LABEL_WIDTH :: 96 // The labels of the fields, the longest "own number", and a gap.
DETAIL_FIELDS_WIDTH :: 344 // The fields of the head of a row; the text takes the rest of the pane.

// Computed: the rows of a table or of a list at the largest height, and the
// row that the body cuts.
TABLE_ROWS_MOST :: LARGEST_HEIGHT / interface.DATA_TABLE_ROW_HEIGHT + 2
PROCESS_ROWS_MOST :: LARGEST_HEIGHT / interface.TABLE_LINE + 2

// The rows, the filter, the view, and what the window took.
history: log_history.History
filter: log_history.Filter
view: log_history.View
take_state: log_history.Take_State
gone_before_start: u64 // The records that the kernel wrote over before this reader kept its first record.
lost: u64 // The records after the first kept record that this reader did not read.

// The colors of the frame, from the appearance in force.
element_tokens: layout.Element_Tokens

// The columns of the table of the rows.
Table_Column :: enum u8 {
	Time    = 0,
	Process = 1,
	Level   = 2,
	Text    = 3,
}

// The columns in the order of Table_Column: the table takes slices.
@(rodata)
table_columns := [len(Table_Column)]interface.Data_Table_Column {
	{title = "Time (s)", min_width = 88, alignment = .Right},
	{title = "Process", min_width = 96},
	{title = "Level", min_width = 80},
	{title = "Text", min_width = 160},
}
table_widths := [len(Table_Column)]int{96, 128, 88, 400}
table_state := interface.Data_Table_State{active_row = -1}

@(rodata)
level_names := [op.Log_Level]string {
	.Info    = "info",
	.Debug   = "debug",
	.Warning = "warning",
	.Error   = "error",
}

@(rodata)
form_names := [log_history.Entry_Form]string {
	.Text         = "text",
	.Fact         = "fact",
	.Fact_Raw     = "raw fact",
	.Unknown_Form = "unknown form",
}

// level_color gives the color of a level in the appearance in force: a
// record of a process that runs as it must, in the color of a process; a
// debug record of less weight; a warning; a failure.
level_color :: proc "contextless" (level: op.Log_Level) -> graphics.Color {
	switch level {
	case .Info:
		return element_tokens.expected
	case .Debug:
		return element_tokens.text_dim
	case .Warning:
		return element_tokens.warning
	case .Error:
		return element_tokens.failed
	}
	return element_tokens.text
}

// The places of a frame, from the size of the window.
Log_Places :: struct {
	levels:    interface.Area,
	search:    interface.Area,
	follow:    interface.Area,
	processes: interface.Area,
	records:   interface.Area,
	detail:    interface.Area,
	status:    interface.Area,
}

// log_places splits the window: the filter bar at the top, the status line
// at the bottom, the detail pane over it, and the processes beside the
// table in the height left. The levels take the room of their labels, the
// search the rest of the bar.
log_places :: proc "contextless" (table: ^interface.Draw_Table, width, height: int, level_labels: []string) -> (places: Log_Places) {
	inner := interface.area_inset({0, 0, width, height}, MARGIN)
	column := interface.column_of(inner, GAP)
	bar := interface.column_take(&column, BAR_HEIGHT)
	rest := interface.column_rest(&column)
	places.status = {rest.x, rest.y + rest.height - STATUS_HEIGHT, rest.width, STATUS_HEIGHT}
	// A low window gives the table two parts of the height and the detail
	// pane one, down to the title of the pane and two lines.
	detail_height := clamp((rest.height - STATUS_HEIGHT - GAP) / 3, graphics.TITLE + 2 * DETAIL_LINE, DETAIL_HEIGHT)
	places.detail = {rest.x, places.status.y - GAP - detail_height, rest.width, detail_height}
	body := interface.Area{rest.x, rest.y, rest.width, max(places.detail.y - GAP - rest.y, 0)}
	// The segmented control gives each label the same width: the widest
	// label sets it, so no count is cut.
	widest := 0
	for label in level_labels {
		widest = max(widest, interface.text_measured_width(table, interface.FONT_INTERFACE_BOLD, label))
	}
	levels_width := len(level_labels) * (widest + 2 * GAP) + 4
	bar_sizes := [3]interface.Size{interface.pixels(levels_width), interface.share(1), interface.pixels(FOLLOW_WIDTH)}
	bar_areas: [3]interface.Area
	interface.row_split(bar, bar_sizes[:], bar_areas[:], GAP)
	places.levels, places.search, places.follow = bar_areas[0], bar_areas[1], bar_areas[2]
	body_sizes := [2]interface.Size{interface.pixels(PROCESSES_WIDTH), interface.share(1)}
	body_areas: [2]interface.Area
	interface.row_split(body, body_sizes[:], body_areas[:], GAP)
	places.processes, places.records = body_areas[0], body_areas[1]
	return
}

// The labels of the levels, with the count of the kept rows of each one.
// All has no count: the status line gives the total.
level_label_builders: [len(log_history.Level_Choice)]interface.Text_Builder

// The labels are in the order of Level_Choice: the segmented control takes
// a slice, and gives the index of its label.
level_labels_write :: proc "contextless" () -> (labels: [len(log_history.Level_Choice)]string) {
	for choice in log_history.Level_Choice {
		builder := &level_label_builders[int(choice)]
		builder.count = 0
		switch choice {
		case .All:
			interface.text_put(builder, "All")
		case .Info:
			interface.text_put(builder, "Info ")
			interface.text_put_number(builder, history.level_rows[.Info])
		case .Warning:
			interface.text_put(builder, "Warning ")
			interface.text_put_number(builder, history.level_rows[.Warning])
		case .Error:
			interface.text_put(builder, "Error ")
			interface.text_put_number(builder, history.level_rows[.Error])
		case .Debug:
			interface.text_put(builder, "Debug ")
			interface.text_put_number(builder, history.level_rows[.Debug])
		}
		labels[int(choice)] = interface.text_of(builder)
	}
	return
}

// filter_changed builds the rows of the view again, frees the place of a
// process that the filter named and that has no kept row, and finds the
// row of the chosen process in the list.
filter_changed :: proc "contextless" () {
	log_history.matches_rebuild(&history, &filter)
	log_history.history_process_release(&history, &filter)
	process_choice_find()
}

// The row of the list of the processes that the filter names: 0 is All
// processes, n is the place process_order[n - 1]. It is found again when
// the list or the filter changes, never at a frame.
process_choice_row: int
process_list_first: int

process_choice_find :: proc "contextless" () {
	process_choice_row = 0
	if !filter.process_chosen {
		return
	}
	for index in 0 ..< history.process_count {
		counted := &history.processes[history.process_order[index]]
		if counted.process == filter.process && counted.serial == filter.serial {
			process_choice_row = index + 1
			return
		}
	}
}

// process_choose takes a row of the list as the process of the filter.
process_choose :: proc "contextless" (row: int) {
	if row <= 0 || row > history.process_count {
		filter.process_chosen = false
	} else {
		counted := &history.processes[history.process_order[row - 1]]
		filter.process_chosen, filter.process, filter.serial = true, counted.process, counted.serial
	}
	filter_changed()
}

// filter_bar_draw draws the levels, the search and the toggle Follow. It
// says if the filter or the view changed: the frame shows the state before
// the change, so the caller draws again.
filter_bar_draw :: proc "contextless" (frame: ^interface.Frame, places: Log_Places, labels: ^[len(log_history.Level_Choice)]string, first_row: int) -> (again: bool) {
	chosen := int(filter.level)
	if interface.segmented_control(frame, places.levels, interface.identity("levels"), labels[:], &chosen).changed {
		// The control gives the index of a label of this list.
		if level, level_ok := enum_word.member_of_word(log_history.Level_Choice, u64(chosen)); level_ok {
			filter.level = level
			filter_changed()
			again = true
		}
	}
	if interface.text_input(frame, places.search, interface.identity("search"), filter.search[:], &filter.search_count, "Search the text and the processes", "search").changed {
		filter_changed()
		again = true
	}
	follow_label: interface.Text_Builder
	interface.text_put(&follow_label, "Follow")
	if view.follow == .Paused && view.new_rows > 0 {
		interface.text_put(&follow_label, ", ")
		interface.text_put_number(&follow_label, view.new_rows)
		interface.text_put(&follow_label, " new")
	}
	toggle := view.follow == .Following ? accessibility.Toggle_State.True : accessibility.Toggle_State.False
	if interface.button(frame, places.follow, interface.identity("follow"), interface.text_of(&follow_label), toggle = toggle).activated {
		log_history.view_follow_toggle(&history, &view, first_row)
		again = true
	}
	return
}

// process_list_draw draws the list of the processes, with the count of the
// kept rows of each one. It takes the keys and the pointer as a list with
// a choice; the rows that it draws are the rows in view only.
process_count_builders: [PROCESS_ROWS_MOST]interface.Text_Builder

process_list_draw :: proc "contextless" (frame: ^interface.Frame, area: interface.Area) -> (again: bool) {
	element := interface.identity("processes")
	total := history.process_count + 1
	visible := max(area.height / interface.TABLE_LINE, 1)
	result := interface.element_interact(frame, element, area, .List)
	choice := process_choice_row
	if result.focused {
		for &key in frame.input.keys[:frame.input.key_count] {
			if key.taken {
				continue
			}
			switch key.code {
			case display.KEY_UP:
				choice = max(choice - 1, 0)
				key.taken = true
			case display.KEY_DOWN:
				choice = min(choice + 1, total - 1)
				key.taken = true
			case display.KEY_HOME:
				choice = 0
				key.taken = true
			case display.KEY_END:
				choice = total - 1
				key.taken = true
			case display.KEY_PAGE_UP:
				choice = max(choice - visible, 0)
				key.taken = true
			case display.KEY_PAGE_DOWN:
				choice = min(choice + visible, total - 1)
				key.taken = true
			}
		}
	}
	scroll_width := total > visible ? interface.LIST_ROW_SCROLL_WIDTH : 0
	if result.under_pointer && frame.input.pressed && frame.input.pointer_x < area.x + area.width - scroll_width {
		if row := process_list_first + (frame.input.pointer_y - area.y) / interface.TABLE_LINE; row < total {
			choice = row
		}
	}
	if choice != process_choice_row {
		process_choose(choice)
		// The view follows the choice of a key.
		if choice < process_list_first {
			process_list_first = choice
		} else if choice >= process_list_first + visible {
			process_list_first = choice - visible + 1
		}
		again = true
	}
	process_list_first = clamp(process_list_first, 0, max(total - visible, 0))
	rows: [PROCESS_ROWS_MOST]interface.List_Row
	shown := clamp(total - process_list_first, 0, min(visible + 1, PROCESS_ROWS_MOST))
	for index in 0 ..< shown {
		row := process_list_first + index
		if row == 0 {
			rows[index] = {name = "All processes"}
			continue
		}
		counted := &history.processes[history.process_order[row - 1]]
		rows[index] = {
			name       = log_history.name_of_bytes(counted.name[:]),
			right_text = interface.number_text(&process_count_builders[index], counted.rows),
		}
	}
	interface.draw_rectangle(frame.table, area.x, area.y, area.width, area.height, element_tokens.surface_recess)
	scrolled: interface.Scroll_Bar_Result
	interface.list_of_rows(frame, area, rows[:shown], {
		chosen          = process_choice_row - process_list_first,
		first           = process_list_first,
		total           = total,
		scroll_bar      = interface.identity_in(element, "scroll bar"),
		scrolled        = &scrolled,
		scroll_bar_name = "processes",
		element         = element,
		name            = "processes",
	})
	if scrolled.changed {
		process_list_first = scrolled.first
		again = true
	}
	if result.focused {
		interface.draw_focus_ring(frame.table, area, u32(element))
	}
	return
}

// Per frame: the texts of the cells of the rows in view, and the name of
// each row for the semantic tree. Globals: they are too large for the stack.
table_cells: [TABLE_ROWS_MOST * len(Table_Column)]string
table_row_names: [TABLE_ROWS_MOST]string
time_builders: [TABLE_ROWS_MOST]interface.Text_Builder

// time_text writes a time of the log, in microseconds, as seconds with
// three decimals: "12.345".
time_text :: proc "contextless" (builder: ^interface.Text_Builder, microseconds: u64, decimals: int = 3) -> string {
	builder.count = 0
	unit := u64(1)
	for _ in 0 ..< decimals {
		unit *= 10
	}
	interface.text_put_number(builder, microseconds / 1_000_000)
	interface.text_put(builder, ".")
	interface.text_put_number(builder, microseconds % 1_000_000 / (1_000_000 / unit), decimals)
	return interface.text_of(builder)
}

// runs_line_draw draws one line of a text from the byte at: the line that
// room holds, cut (wrap false) or ended at a space (wrap true). Each value
// run is in the color of its kind, the rest in plain. It gives the byte
// where the next line starts. A run that the end of a line cuts keeps its
// color on the next line.
runs_line_draw :: proc "contextless" (table: ^interface.Draw_Table, x, y, room: int, text: string, at: int, runs: []log_history.Entry_Run, plain: graphics.Color, wrap: bool) -> (next: int) {
	line, rest: string
	if wrap {
		line, rest = interface.text_wrap_line(table, {}, text[at:], room)
		next = len(text) - len(rest)
	} else {
		line = interface.text_fit(table, {}, text[at:], room)
		next = at + len(line)
	}
	end := at + len(line)
	left := x
	place := at
	for run in runs {
		start, stop := max(int(run.start), place), min(int(run.end), end)
		if start >= stop {
			continue
		}
		if start > place {
			left = interface.draw_text(table, left, y, text[place:start], plain)
		}
		left = interface.draw_text(table, left, y, text[start:stop], graphics.value_kind_color(run.kind, graphics.appearance, plain))
		place = stop
	}
	if place < end {
		interface.draw_text(table, left, y, text[place:end], plain)
	}
	return
}

// text_color gives the plain color of the text of a row: a record of the
// level error is in the color of a failure.
text_color :: proc "contextless" (level: op.Log_Level) -> graphics.Color {
	return level == .Error ? element_tokens.failed : element_tokens.text
}

// records_table_draw draws the table of the rows in view. It gives the
// cells of the rows in view only, draws the level and the text of each row
// itself, and turns the choice and the scroll of the table into entry
// numbers. again: a key, the wheel or the scroll bar moved the view after
// the cells were given, or the choice changed.
records_table_draw :: proc "contextless" (frame: ^interface.Frame, area: interface.Area) -> (again: bool) {
	visible := interface.data_table_visible_rows(area)
	count := log_history.matches_count(&history)
	first := log_history.view_first_row(&history, &view, visible)
	table_state.scroll_row = first
	table_state.active_row = log_history.view_chosen_row(&history, &view)
	shown := clamp(count - first, 0, min(visible + 1, TABLE_ROWS_MOST))
	columns := len(Table_Column)
	for index in 0 ..< shown {
		entry := log_history.history_entry(&history, log_history.matches_at(&history, first + index))
		cells := table_cells[index * columns:][:columns]
		cells[int(Table_Column.Time)] = time_text(&time_builders[index], entry.time)
		cells[int(Table_Column.Process)] = log_history.entry_process_name(&history, entry)
		cells[int(Table_Column.Level)] = ""
		cells[int(Table_Column.Text)] = ""
		table_row_names[index] = log_history.entry_shown_text(&history, entry)
	}
	options := interface.Data_Table_Options {
		cells_first_row         = first,
		chosen_is_active        = true,
		columns_drawn_by_caller = {int(Table_Column.Level), int(Table_Column.Text)},
		name                    = "records",
		row_names               = table_row_names[:shown],
	}
	columns_described := table_columns
	result := interface.data_table(frame, area, interface.identity("records"), columns_described[:], table_widths[:], count, table_cells[:shown * columns], nil, &table_state, false, options)
	if result.first_row == first {
		cells_draw(frame, result, first, shown)
	} else {
		log_history.view_scrolled(&history, &view, result.first_row, visible)
		again = true
	}
	if result.selection_changed {
		log_history.view_choose(&history, &view, table_state.active_row)
		again = true
	}
	return
}

// cells_draw draws the cells of the level and of the text of the rows in
// view, inside the body of the table.
cells_draw :: proc "contextless" (frame: ^interface.Frame, result: interface.Data_Table_Result, first, shown: int) {
	table := frame.table
	theme := interface.theme_current(frame)
	interface.draw_clip_push(table, result.body.x, result.body.y, result.body.width, result.body.height)
	defer interface.draw_clip_pop(table)
	for index in 0 ..< shown {
		row := first + index
		entry := log_history.history_entry(&history, log_history.matches_at(&history, row))
		chosen := row == table_state.active_row
		if cell, ok := interface.data_table_cell(result, row, int(Table_Column.Level)); ok {
			interface.draw_rectangle(table, cell.x, cell.y + 8, 8, 8, level_color(entry.level))
			interface.draw_text(table, cell.x + 14, cell.y + 4, interface.text_fit(table, {}, level_names[entry.level], cell.width - 14), chosen ? theme.text_on_chosen : theme.text)
		}
		if cell, ok := interface.data_table_cell(result, row, int(Table_Column.Text)); ok {
			plain := chosen ? theme.text_on_chosen : text_color(entry.level)
			// A chosen row is one color: the colors of the kinds do not
			// keep their contrast on the fill of a chosen row.
			runs: []log_history.Entry_Run
			if !chosen {
				runs = log_history.entry_runs(&history, entry)
			}
			runs_line_draw(table, cell.x, cell.y + 4, cell.width, log_history.entry_text(&history, entry), int(entry.shown_from), runs, plain, false)
		}
	}
}

// The fields of the fact of the chosen row, written when the choice
// changes, never at a frame.
detail_number: u64
detail_known: bool
detail_template: string
detail_fields: [module.FACT_FIELD_CAPACITY]module.Fact_Field_Text
detail_field_count: int
detail_values: [module.FACT_SENTENCE_BYTES_MOST]u8

detail_fields_write :: proc "contextless" (entry: ^log_history.Entry) {
	if detail_known && detail_number == view.chosen {
		return
	}
	detail_known, detail_number = true, view.chosen
	detail_template, detail_field_count = "", 0
	if entry.form != .Fact {
		return
	}
	file := fact_module_of_hash(entry.module_hash)
	if file == nil {
		return
	}
	template, count, refusal := module.fact_fields_write(file, entry.key, log_history.entry_values(&history, entry), detail_values[:], detail_fields[:])
	if refusal == .None {
		detail_template, detail_field_count = template, count
	}
}

DETAIL_LINE :: 18

// detail_draw draws the chosen row: the fields of its head at the left;
// at the right its whole text, then for a fact its template and each field
// with its value and its value kind.
detail_draw :: proc "contextless" (frame: ^interface.Frame, area: interface.Area) {
	table := frame.table
	if !view.has_chosen {
		content := interface.card(frame, area, "Record", "", element_tokens.text_dim)
		interface.draw_text(table, content.x, content.y, "Choose a row to see each of its fields.", element_tokens.text_dim, interface.FONT_INTERFACE)
		return
	}
	entry := log_history.history_entry(&history, view.chosen)
	detail_fields_write(entry)
	title: interface.Text_Builder
	interface.text_put(&title, "Record ")
	interface.text_put_number(&title, entry.number)
	content := interface.card(frame, area, interface.text_of(&title), "", level_color(entry.level))
	interface.draw_clip_push(table, content.x, content.y, content.width, content.height)
	defer interface.draw_clip_pop(table)

	fields := interface.column_of({content.x, content.y, min(DETAIL_FIELDS_WIDTH, content.width), content.height})
	value: interface.Text_Builder
	line :: proc "contextless" (frame: ^interface.Frame, fields: ^interface.Column, label, value: string, color: Maybe(graphics.Color) = nil) {
		interface.label_value_line(frame, interface.column_take(fields, DETAIL_LINE), label, value, color, DETAIL_LABEL_WIDTH)
	}
	line(frame, &fields, "time", time_text(&value, entry.time, 6))
	line(frame, &fields, "process", log_history.entry_process_name(&history, entry))
	value.count = 0
	interface.text_put_number(&value, u64(entry.process))
	interface.text_put(&value, ", serial ")
	interface.text_put_number(&value, u64(entry.process_serial))
	interface.text_put(&value, ", thread ")
	interface.text_put_number(&value, u64(entry.thread))
	line(frame, &fields, "slot", interface.text_of(&value))
	line(frame, &fields, "own number", interface.number_text(&value, u64(entry.own_number)))
	line(frame, &fields, "level", level_names[entry.level], level_color(entry.level))
	value.count = 0
	interface.text_put(&value, form_names[entry.form])
	interface.text_put(&value, ", ")
	interface.text_put_number(&value, u64(entry.record_count))
	interface.text_put(&value, entry.record_count == 1 ? " record" : " records")
	line(frame, &fields, "form", interface.text_of(&value))

	x := content.x + DETAIL_FIELDS_WIDTH + GAP
	room := content.x + content.width - x
	if room <= 0 {
		return
	}
	bottom := content.y + content.height
	y := content.y
	text := log_history.entry_text(&history, entry)
	runs := log_history.entry_runs(&history, entry)
	for at := 0; at < len(text) && y < bottom; y += DETAIL_LINE {
		at = runs_line_draw(table, x, y, room, text, at, runs, text_color(entry.level), true)
	}
	if detail_field_count == 0 && detail_template == "" {
		return
	}
	y += GAP / 2
	if y < bottom {
		after := interface.draw_text(table, x, y, "template ", element_tokens.text_dim)
		interface.draw_text(table, after, y, interface.text_fit(table, {}, detail_template, x + room - after), element_tokens.text_dim)
		y += DETAIL_LINE
	}
	for item in detail_fields[:detail_field_count] {
		if y >= bottom {
			break
		}
		name_end := interface.draw_text(table, x, y, interface.text_fit(table, {}, item.name, DETAIL_LABEL_WIDTH * 2 - GAP), element_tokens.text_dim)
		value_x := max(x + DETAIL_LABEL_WIDTH * 2, name_end + GAP)
		kind_name := value_kinds.VALUE_KIND_NAMES[item.kind]
		kind_room := kind_name != "" ? interface.text_measured_width(table, {}, kind_name) + 2 * GAP : 0
		shown := interface.text_fit(table, {}, string(detail_values[item.start:item.end]), x + room - value_x - kind_room)
		value_end := interface.draw_text(table, value_x, y, shown, graphics.value_kind_color(item.kind, graphics.appearance, element_tokens.text))
		if kind_name != "" {
			interface.draw_text(table, value_end + 2 * GAP, y, kind_name, element_tokens.text_dim)
		}
		y += DETAIL_LINE
	}
}

// status_draw draws the rows that the view shows, the rows that the window
// keeps, and the records that the window did not read.
status_draw :: proc "contextless" (frame: ^interface.Frame, area: interface.Area) {
	table := frame.table
	y := area.y + 2
	x := interface.draw_unsigned(table, area.x, y, u64(log_history.matches_count(&history)), element_tokens.text)
	x = interface.draw_text(table, x, y, " of ", element_tokens.text_dim)
	x = interface.draw_unsigned(table, x, y, u64(log_history.history_count(&history)), element_tokens.text)
	x = interface.draw_text(table, x, y, " rows, ", element_tokens.text_dim)
	// Records gone before the start are a fact of the boot, not a fault
	// of this reader: only the count lost since is in the color of a
	// failure (src/md/features/log_window_losses.md).
	x = interface.draw_unsigned(table, x, y, gone_before_start, element_tokens.text)
	x = interface.draw_text(table, x, y, " gone before its start, ", element_tokens.text_dim)
	not_read := lost_since()
	x = interface.draw_unsigned(table, x, y, not_read, not_read == 0 ? element_tokens.text : element_tokens.failed)
	interface.draw_text(table, x, y, " lost since", element_tokens.text_dim)
}

// lost_since gives the records after the first kept record that the
// window did not read, and the rows that the history refused, which the
// window read and does not show.
lost_since :: proc "contextless" () -> u64 {
	return lost + take_state.rows_refused
}

// The line of the chosen row that the key of the copy gives: the time, the
// process, the level and the whole text.
copy_bytes: [log_history.ENTRY_TEXT_BYTES_MOST + 128]u8

copy_answer :: proc "contextless" (frame: ^interface.Frame) {
	if !frame.input.copy_asked || frame.copy_given || !view.has_chosen {
		return
	}
	entry := log_history.history_entry(&history, view.chosen)
	time: interface.Text_Builder
	count := copy(copy_bytes[:], time_text(&time, entry.time, 6))
	count += copy(copy_bytes[count:], " ")
	count += copy(copy_bytes[count:], log_history.entry_process_name(&history, entry))
	count += copy(copy_bytes[count:], " ")
	count += copy(copy_bytes[count:], level_names[entry.level])
	count += copy(copy_bytes[count:], " ")
	count += copy(copy_bytes[count:], log_history.entry_text(&history, entry))
	frame.copied, frame.copy_given = copy_bytes[:count], true
}

// draw draws the whole window. again: the input of this frame changed the
// filter or the view, which the next frame shows.
draw :: proc "contextless" (frame: ^interface.Frame, width, height: int) -> (again: bool) {
	element_tokens, _ = layout.tokens_for(graphics.appearance, .Standard)
	table := frame.table
	interface.draw_rectangle(table, 0, 0, width, height, element_tokens.surface_background)
	labels := level_labels_write()
	places := log_places(table, width, height, labels[:])
	first := log_history.view_first_row(&history, &view, interface.data_table_visible_rows(places.records))
	again |= filter_bar_draw(frame, places, &labels, first)
	again |= process_list_draw(frame, places.processes)
	again |= records_table_draw(frame, places.records)
	detail_draw(frame, places.detail)
	status_draw(frame, places.status)
	copy_answer(frame)
	return
}

// entry opens the window of the log and runs its loop: it shows each new
// log record until the process is stopped.
//
// **What it sets up**: a window, the reader of the log records (the memory
// of the records that the grant **Log_Records** gives, mapped read-only),
// and the service ring of its exports, which read the same memory.
//
// **The loop.** One wait covers the window, the counter of the log and the
// service ring. After each wake it takes every new record (log_history.take_record):
// each whole text and each whole fact becomes a row of the history. It adds
// the records that the kernel wrote over before the read to the count gone
// before its start while it kept no record, and to the count lost since
// after that. It draws the window again when a record or an event came. At
// the first turn it writes two records of its own: the records that the
// ring keeps and the size of the memory of the log, then `log: ok, <count>
// records, <count> gone before its start, <count> lost since, <count>
// processes`. Then it runs the calls of its exports.
//
// **The stop**: with no window, it stops with `Failed`. With no grant of
// the log records, it writes `log: cannot read the records of the log:
// status <status>` at the level error, and stops with `Failed`. Else it
// never returns.
@(export, link_name = "entry")
entry :: proc "c" (ctx: ^system.Context) -> ! {
	window, ok := display.open(ctx, WIDTH, HEIGHT, "log")
	if !ok {
		system.stop(.Failed)
	}
	_, _ = display.resizable_set(&window, {least_width = LEAST_WIDTH, least_height = LEAST_HEIGHT, largest_width = LARGEST_WIDTH, largest_height = LARGEST_HEIGHT})
	reader, status := system.log_open(ctx.handles[system.GRANT_LOG_RECORDS])
	if status != .Succeeded {
		system.log_fact(.Error, Records_Not_Readable{status = call_outcome.Call_Outcome_Word(status)})
		system.stop(.Failed)
	}
	// The service reads the same memory object: exports.odin. Its handle
	// also reads the own log ring of a caller (Log_Read).
	reader_head, reader_records = reader.head, reader.records
	// The first follower joins from the head of the log, not from its
	// first record, also when it joins before the first pass of the pump.
	log_memory = ctx.handles[system.GRANT_LOG_RECORDS]
	session_table_open(ctx) // principal_scope.odin
	follow_next = intrinsics.atomic_load(&reader_head.written)
	window_scope := log_scope.Scope{kind = .Principal_Records, principal = window_principal}
	take_state = {history = &history, filter = &filter, view = &view, fact_module = fact_module_of_hash}
	// The catalog of the facts: with no image, each fact shows raw.
	if address, mapped := system.memory_map(ctx.handles[system.GRANT_IMAGE], {}); mapped == .Succeeded {
		image = ([^]u8)(address)[:ctx.values[system.GRANT_VALUE_IMAGE_SIZE]]
	}
	service, _ = system.service_open(ctx)
	system.wiring_ring_open()
	logged := false
	picture_owed := true // The window does not show the last state.
	for {
		// The pass first: the window takes the settled records of its
		// principal only (principal_scope.odin).
		settle_deadline := principals_settle()
		taken_before := take_state.records_taken
		for reader.next < settled_next {
			record, late, has := system.log_next(&reader)
			// Before the first kept record, a gap only says how long the
			// machine ran before this process; after it, a gap is a
			// record that this reader was too slow to read.
			if take_state.records_taken == 0 {
				gone_before_start += late
			} else {
				lost += late
			}
			if !has {
				break
			}
			place, settled := record_settled(record.sequence)
			if !settled || !log_scope.record_in_scope(window_scope, place.principal, place.known) {
				continue
			}
			if !log_history.take_record(&take_state, &record) {
				// A level byte that names no member: no reader can read
				// the record, so it counts as a record that this reader
				// did not read.
				if take_state.records_taken == 0 {
					gone_before_start += 1
				} else {
					lost += 1
				}
			}
		}
		if take_state.records_taken != taken_before {
			// A new process or a process that left moves the rows of the
			// list.
			process_choice_find()
			picture_owed = true
		}
		// The followers of log.follow: the records since the last pass, or
		// the record that a full ring refused at it, and a gap where the
		// kernel wrote over records first (follow.odin).
		follow_pump()
		// The keys, the pointer, a new appearance, font, size or scaled
		// surface: each needs a picture.
		if interface.window_events(&window_memory.drawing, &window) {
			picture_owed = true
		}
		// This service never waits for the compositor: while the
		// compositor did not take the last picture, the window owes its
		// picture, and the wait below ends when the compositor has read.
		// An input that changed the filter or the view owes one more.
		if picture_owed && display.canvas_free(&window) {
			frame := interface.window_frame_start(&window_memory, &window)
			again := draw(&frame, window.width, window.height)
			interface.window_frame_end(&window_memory.drawing, &frame, &window)
			picture_owed = again || window_memory.drawing.late
		}
		if !logged {
			logged = true
			// The memory object of the log is its head and its records,
			// each of the size of one record.
			memory_bytes := (reader.head.capacity + 1) * size_of(system.Log_Record)
			system.log_fact(.Info, Log_Memory{capacity = reader.head.capacity, memory = value_kinds.Size_In_Kibibytes(memory_bytes / 1024)})
			system.log_fact(.Info, Window_Ready{records = take_state.records_taken, gone_before_start = gone_before_start, lost = lost_since(), processes = u64(history.process_count)})
			continue
		}
		// The list comes after the reads and after the question to the
		// canvas: a record or a call that arrived since ends the wait at
		// once.
		log_wait_follow_the_ends() // follow.odin
		wait := system.wait_of_set(&log_wait.set)
		display.wait_events(&wait, &window)
		// A new record of the log ends the wait; a record that waits for
		// its row ends it at the deadline of the pass.
		system.wait_word(&wait, (^u32)(&reader.head.written), u32(intrinsics.atomic_load(&reader.head.written)))
		// A new end of log.follow: the pump takes it at the next pass, so
		// the follower joins without a wait for the next log record.
		system.wait_wiring(&wait)
		// A follower whose full ring refused a row: its read wakes the
		// pump, which writes the row that it kept, or the gap of the
		// records that the kernel wrote over meanwhile. The list holds each
		// ring of follow and leaves the words of the service after them.
		follow_rings := max(system.wait_room_left(&wait) - 2 * (1 + isolated.SERVICE_CONNECTION_CAPACITY), 0) / system.OUTPUT_ROOM_WAIT_WORDS
		_ = system.wait_output_room(&wait, &follow, follow_rings)
		system.service_wait(&wait, &service)
		// A picture that the window owes for an input, with a free canvas,
		// is drawn at once.
		deadline := settle_deadline
		if picture_owed && display.canvas_free(&window) {
			deadline = system.time()
		}
		system.wait_end(&wait, deadline)
		system.service_run(&service)
	}
}
