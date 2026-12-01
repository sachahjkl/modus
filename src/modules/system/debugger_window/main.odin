// The window of the debugger: the threads, the stack, the variables, the
// source lines and the memory of a process, with no line to type in the
// console (docs/TOOLS.md, "The window of the debugger").
//
// **What it is for.** The service `debugger` holds the debug access to one
// process and serves its exports. The console reaches them by commands.
// This process reaches the same exports through a connection of its own,
// and shows their rows in one window: a developer follows a thread with a
// key or a click for each act.
//
// **Start**: the start menu, or `start("debugger_window")`. Choose a
// process in the list, with a click or with up, down and Enter: the window
// attaches to it.
//
// **Grants**: Connect, for a connection to the service `debugger` and to
// no other service; Image, to read the description of the exports of that
// service in the boot image; Acts_For_Principal, because the service
// debugs a process only for a caller that acts for the principal. It holds
// no right over a process: the service does, and the root service decides
// which process a caller can debug, and so which processes the list shows.
//
// **No call on the thread of the window.** Each call of the service runs
// in a job of interface.Background_Work (work.odin): the thread of the
// window draws, takes the input and copies the view of the last job. A key
// or a click while a job runs waits in the queue of the acts
// (src/md/features/debugger_window.md).
//
// **What a reader sees.** A window that the principal resizes, laid out by
// the layout tree of modus:layout (src/md/features/box_layout.md). In the
// top band: a state label with the process and the state of its chosen
// thread, the debug place field and its three buttons. Under it two panes,
// with a divider that a drag moves: at the left the threads and the
// breakpoints, or the processes that the window can debug; at the right
// the source line of the chosen frame, the memory view, the stack of the
// chosen thread and the variables of the chosen frame, in columns. Then
// the status band: what the last act did, or the sentence of a refusal,
// and how the debug place field reads its text. The action bar at the
// bottom names the keys; a press on an item does what its key does, and
// the items that do not fit are behind its button "more".
//
// **Keys**, with a process attached and no focus in the field:
//
// - up, down: the thread. page up, page down: the frame.
// - h: hold the thread. r: let it run. c: let each thread run.
// - s: one instruction. l: one line. o: one line, over each call.
// - b: a breakpoint at the source line of the chosen frame. 0 to 3: remove
//   the breakpoint with that number.
// - g: the registers of the chosen thread, or its variables again.
// - d: detach. escape: the keys leave the debug place field.
//
// **The debug place field**: break at, watch and memory take its text, as
// `break_at`, `watch` and `memory` take it in the console. A click on a row
// does what a key does: a thread or a frame is chosen, a source line gets a
// breakpoint, a breakpoint is removed.
package debugger_window

import "modus:contract/operation"
import "modus:contract/value_kinds"
import "modus:display"
import "modus:graphics"
import "modus:interface"
import box_layout "modus:layout"
import "modus:system"

// The tool counts the module, its load, its two threads (the window and the
// worker of interface.Background_Work, which runs each call of the service)
// with their stacks, and its window at the largest scale.
MODULE_BUDGET :: system.Stated_Budget{threads = 2, window_width = LARGEST_WIDTH, window_height = LARGEST_HEIGHT}

LINE :: graphics.LINE_HEIGHT
ROW_HEIGHT :: interface.TABLE_LINE // A text field and a button.
// The top band: a text field or a button, with a gap above and below.
TOP_BAND_HEIGHT :: ROW_HEIGHT + 2 * graphics.GAP
BUTTON_WIDTH :: 96
STATE_LABEL_HEIGHT :: 20
DIVIDER_THICKNESS :: 8
// The part of the workspace that the left pane takes at the start, in
// parts of 10 000.
SPLIT_RATIO_START :: 3_400
// The least widths of the panes: the left one holds a thread row; the right
// one holds a row of the memory view inside its card.
LEFT_LEAST_WIDTH :: 240
RIGHT_LEAST_WIDTH :: MEMORY_ROW_WIDTH + 2 * graphics.MARGIN
// The cards with a height of their own: the breakpoints hold their four
// rows, the memory view its eight rows.
BREAKS_HEIGHT :: 168
MEMORY_HEIGHT :: 184
// The least heights of the cards that take the rest: a title and rows.
SOURCE_LEAST_HEIGHT :: 96
LOW_LEAST_HEIGHT :: 160
STACK_LEAST_WIDTH :: 200
// The window opens at WIDTH by HEIGHT; the principal resizes it from
// LEAST_WIDTH by LEAST_HEIGHT up to LARGEST_WIDTH by LARGEST_HEIGHT
// (src/md/features/window_resize.md). Literals, so the tool reads the
// window of the budget; the assertions keep them the sizes of the layout.
WIDTH :: 1000
HEIGHT :: 704
LEAST_WIDTH :: 912
#assert(LEAST_WIDTH >= 2 * graphics.GAP + LEFT_LEAST_WIDTH + DIVIDER_THICKNESS + RIGHT_LEAST_WIDTH)
#assert(WIDTH >= LEAST_WIDTH)
LEAST_HEIGHT :: 600
#assert(LEAST_HEIGHT >= TOP_BAND_HEIGHT + SOURCE_LEAST_HEIGHT + MEMORY_HEIGHT + LOW_LEAST_HEIGHT + 2 * graphics.GAP + 2 * LINE + interface.ACTION_BAR_ROW_HEIGHT)
#assert(HEIGHT >= LEAST_HEIGHT)
LARGEST_WIDTH :: 1440
LARGEST_HEIGHT :: 960

// Plan value: the period of the read again. A thread that ran and stopped
// at a breakpoint shows within it, and the list of the processes follows
// the starts and the stops; a job that runs longer than it shows on the
// status band as a wait.
REFRESH_MILLISECONDS :: 500
PLACE_LIMIT :: 160 // Format property: the bytes of a text that the service takes as a debug place.
THREAD_ROWS :: 32
FRAME_ROWS :: 16
VARIABLE_ROWS :: 16
SOURCE_ROWS :: 16
EVENT_ROWS :: 8
BREAK_ROWS :: 4 // Format property: the breakpoints of a process are the debug address registers of a thread.
REGISTER_ROWS :: 24
WATCH_LENGTH :: 8 // The bytes of a watch whose place names no length.
// Format property: the kernel has at most this many processes, and the
// list names each one once, so it holds each row that the service gives.
// The rows of 32 bytes fit the call region of a connection.
PROCESS_ROWS :: operation.PROCESS_SLOTS_MOST
// Plan value: the bytes of the status line. A sentence of an error record
// of the service, with the name of its export, holds less than 400 bytes;
// the writer of the sentence marks a longer one as cut.
STATUS_BYTES :: 512
// Plan value: the acts that wait while a job runs. A developer presses a
// few keys during one call; past them, an act does not run, and the
// status band says so.
ACT_QUEUE_CAPACITY :: 8

// The memory view: eight rows of 16 bytes, the height of its card.
MEMORY_ROWS :: 8
MEMORY_ROW_BYTES :: 16
MEMORY_BYTES :: MEMORY_ROWS * MEMORY_ROW_BYTES
// An address of a process is below the end of the user half, so it has 12
// hexadecimal digits at most with no leading zero. A row is that address,
// 16 bytes of two digits with a space between two of them, and their 16
// characters, in the font of the cells, with a gap of 8 pixels between two
// columns: it has the width of the card.
MEMORY_ADDRESS_DIGITS :: 12
MEMORY_GAP :: 8
MEMORY_BYTES_X :: MEMORY_ADDRESS_DIGITS * graphics.CELL_WIDTH + MEMORY_GAP
MEMORY_TEXT_X :: MEMORY_BYTES_X + (3 * MEMORY_ROW_BYTES - 1) * graphics.CELL_WIDTH + MEMORY_GAP
MEMORY_ROW_WIDTH :: MEMORY_TEXT_X + MEMORY_ROW_BYTES * graphics.CELL_WIDTH
#assert(MEMORY_ROWS * LINE <= MEMORY_HEIGHT - graphics.TITLE - 8)

// The records of the exports of the service, as its description has them
// (src/modules/system/debugger/exports.odin). The first job checks that
// the description of each one has the size of its record here, and the
// window calls nothing when one differs: it never reads a row by a layout
// that the service does not have.
Process_Row :: struct {
	process: [32]u8,
}

Attached :: struct {
	process:   [32]u8,
	slot:      i64,
	threads:   i64,
	modules:   i64,
	described: i64,
}

Detached :: struct {
	process:     [32]u8,
	breakpoints: i64,
	threads:     i64,
}

Thread_Row :: struct {
	thread:      i64,
	state:       [12]u8,
	instruction: [20]u8,
	module:      [32]u8,
	procedure:   [80]u8,
	offset:      i64,
	file:        [80]u8,
	line:        i64,
	pending:     i64,
}

Frame_Row :: struct {
	frame:          i64,
	module:         [32]u8,
	procedure:      [80]u8,
	offset:         i64,
	file:           [80]u8,
	line:           i64,
	frame_pointer:  [20]u8,
	return_address: [20]u8,
}

Variable_Row :: struct {
	name:     [48]u8,
	role:     [12]u8,
	type:     [48]u8,
	value:    [96]u8,
	location: [28]u8,
}

Source_Row :: struct {
	line: i64,
	mark: [4]u8,
	text: [80]u8,
	path: [80]u8,
	hash: [68]u8,
}

Event_Row :: struct {
	thread:      i64,
	kind:        [20]u8,
	instruction: [20]u8,
	module:      [32]u8,
	procedure:   [80]u8,
	offset:      i64,
	file:        [80]u8,
	line:        i64,
}

Break_Row :: struct {
	number:  i64,
	kind:    [12]u8,
	address: [20]u8,
	length:  i64,
	place:   [160]u8,
}

Register_Row :: struct {
	name:  [8]u8,
	value: [20]u8,
	about: [128]u8,
}

Memory_Row :: struct {
	address: [20]u8,
	bytes:   [48]u8,
	text:    [20]u8,
}

// One export of the service that the window calls, and the size of the
// record of its rows here.
Export :: enum {
	Processes,
	Attach,
	Detach,
	Threads,
	Hold,
	Release,
	Continue_All,
	Stack,
	Locals,
	Source,
	Step,
	Step_Line,
	Step_Over,
	Events,
	Break_At,
	Watch,
	Breaks,
	Break_Remove,
	Registers,
	Memory,
}

@(rodata)
export_names := [Export]string {
	.Processes    = "processes",
	.Attach       = "attach",
	.Detach       = "detach",
	.Threads      = "threads",
	.Hold         = "hold",
	.Release      = "release",
	.Continue_All = "continue_all",
	.Stack        = "stack",
	.Locals       = "locals",
	.Source       = "source",
	.Step         = "step",
	.Step_Line    = "step_line",
	.Step_Over    = "step_over",
	.Events       = "events",
	.Break_At     = "break_at",
	.Watch        = "watch",
	.Breaks       = "breaks",
	.Break_Remove = "break_remove",
	.Registers    = "registers",
	.Memory       = "memory",
}

@(rodata)
export_row_sizes := [Export]u32 {
	.Processes    = size_of(Process_Row),
	.Attach       = size_of(Attached),
	.Detach       = size_of(Detached),
	.Threads      = size_of(Thread_Row),
	.Hold         = size_of(Thread_Row),
	.Release      = size_of(Thread_Row),
	.Continue_All = size_of(Thread_Row),
	.Stack        = size_of(Frame_Row),
	.Locals       = size_of(Variable_Row),
	.Source       = size_of(Source_Row),
	.Step         = size_of(Thread_Row),
	.Step_Line    = size_of(Thread_Row),
	.Step_Over    = size_of(Thread_Row),
	.Events       = size_of(Event_Row),
	.Break_At     = size_of(Break_Row),
	.Watch        = size_of(Break_Row),
	.Breaks       = size_of(Break_Row),
	.Break_Remove = size_of(Break_Row),
	.Registers    = size_of(Register_Row),
	.Memory       = size_of(Memory_Row),
}

// What the window shows: the rows that the last job read, and the status
// line. The window draws the shown view; a job fills the work view, which
// the window copies before the ask and back after the take
// (src/md/features/debugger_window.md, "No call on the thread of the
// window").
Debugger_View :: struct {
	reached:            bool, // A connection to the service is open, and each record has the size of its description.
	attached:           bool,
	attached_row:       Attached,
	// The last thing that the window did, in words, or the sentence of a
	// refusal, and whether it failed.
	status_text:        [STATUS_BYTES]u8,
	status_count:       int,
	status_failed:      bool,
	process_rows:       [PROCESS_ROWS]Process_Row,
	process_count:      int,
	thread_rows:        [THREAD_ROWS]Thread_Row,
	thread_count:       int,
	thread_chosen:      int, // The place of the chosen thread in thread_rows.
	frame_rows:         [FRAME_ROWS]Frame_Row,
	frame_count:        int,
	frame_chosen:       int,
	variable_rows:      [VARIABLE_ROWS]Variable_Row,
	variable_count:     int,
	source_rows:        [SOURCE_ROWS]Source_Row,
	source_count:       int,
	break_rows:         [BREAK_ROWS]Break_Row,
	break_count:        int,
	register_rows:      [REGISTER_ROWS]Register_Row,
	register_count:     int,
	registers_shown:    bool, // The card of the variables shows the registers of the chosen thread.
	// The memory view: the place that the button memory took, and its rows.
	memory_place:       [PLACE_LIMIT]u8,
	memory_place_count: int,
	memory_rows:        [MEMORY_ROWS]Memory_Row,
	memory_count:       int,
	// The service took the text of the debug place field: the window
	// empties the field when it still holds that text.
	place_taken:        bool,
}

// One act of the developer: a key, a click on a row or a button. A closed
// set: each one is a key or an element of the window.
Window_Act :: enum u8 {
	Attach, // A click on a process, or Enter on the chosen one.
	Detach,
	Hold,
	Release,
	Continue_All,
	Step,
	Step_Line,
	Step_Over,
	Thread_Before,
	Thread_After,
	Choose_Thread, // A click on a row of the threads.
	Frame_Before,
	Frame_After,
	Choose_Frame, // A click on a row of the stack.
	Break_At_Frame_Line,
	Break_At_Source_Row, // A click on a row of the source.
	Break_At_Place, // The button break at, or Enter in the debug place field.
	Watch_Place, // The button watch.
	Memory_Place, // The button memory.
	Remove_Breakpoint, // A click on a row of the breakpoints, or the key of its number.
	Registers_Toggle,
}

// What the status band says while a job of an act waits for the service.
@(rodata)
act_words := [Window_Act]string {
	.Attach              = "the attach",
	.Detach              = "the detach",
	.Hold                = "the hold of the thread",
	.Release             = "the release of the thread",
	.Continue_All        = "the release of each thread",
	.Step                = "one instruction",
	.Step_Line           = "one line",
	.Step_Over           = "one line, over each call",
	.Thread_Before       = "the thread before",
	.Thread_After        = "the thread after",
	.Choose_Thread       = "the chosen thread",
	.Frame_Before        = "the frame before",
	.Frame_After         = "the frame after",
	.Choose_Frame        = "the chosen frame",
	.Break_At_Frame_Line = "the breakpoint at the line of the frame",
	.Break_At_Source_Row = "the breakpoint at the source line",
	.Break_At_Place      = "the breakpoint at the debug place",
	.Watch_Place         = "the watch at the debug place",
	.Memory_Place        = "the memory at the debug place",
	.Remove_Breakpoint   = "the removal of the breakpoint",
	.Registers_Toggle    = "the registers or the variables",
}

// One act in the queue, with what it needs: the row of a click, the
// number of a breakpoint, the name of a process or the debug place, copied
// when the act came.
Queued_Act :: struct {
	act:        Window_Act,
	index:      int,
	text:       [PLACE_LIMIT]u8,
	text_count: int,
}

// The acts of one frame: the keys that no element took, and whether the
// action bar gave a key to the next frame. The acts of the elements go to
// the queue as the frame draws them.
Frame_Keys :: struct {
	keys:          [interface.KEY_CAPACITY]interface.Key_Press,
	key_count:     int,
	// A press on an item of the action bar put its key in the input of the
	// next frame: that frame runs it.
	bar_key_given: bool,
}

// The keys of the window, in its action bar (docs/INTERFACE.md, "4.4 The
// action bar"). The keys 0 to 3 remove a breakpoint by its number: a key
// with an argument is no item, and a press on a row of the breakpoints
// does the same. Detach has the lowest priority: it is the first item to
// go into the list, and the rarest act.
// Procedures, not global arrays: an item is made by a call, and a
// freestanding process runs no call before its entry.
attached_items :: proc "contextless" () -> [14]interface.Action_Bar_Item {
	return {
		interface.action_bar_item("Thread before", 6, "Up"),
		interface.action_bar_item("Thread after", 6, "Down"),
		interface.action_bar_item("Frame before", 5, "Page Up"),
		interface.action_bar_item("Frame after", 5, "Page Down"),
		interface.action_bar_item("Hold", 8, "h"),
		interface.action_bar_item("Let run", 8, "r"),
		interface.action_bar_item("Let each run", 4, "c"),
		interface.action_bar_item("One instruction", 7, "s"),
		interface.action_bar_item("One line", 7, "l"),
		interface.action_bar_item("One line, over each call", 5, "o"),
		interface.action_bar_item("Breakpoint at line", 3, "b"),
		interface.action_bar_item("Registers or variables", 2, "g"),
		interface.action_bar_item("Keys leave field", 1, "Esc"),
		interface.action_bar_item("Detach", 0, "d"),
	}
}
detached_items :: proc "contextless" () -> [3]interface.Action_Bar_Item {
	return {interface.action_bar_item("Process before", 1, "Up"), interface.action_bar_item("Process after", 1, "Down"), interface.action_bar_item("Attach", 2, "Enter")}
}
bar: interface.Action_Bar_State

// The state of the thread of the window. The job never reads it.
shown: Debugger_View
// The text of the debug place field.
place_text: [PLACE_LIMIT]u8
place_count: int
// The chosen row of the list of the processes, and the first row that its
// card shows: the window alone moves them, with no call.
process_chosen: int
process_first: int
// The acts that wait for the end of the job, oldest first.
act_queue: [ACT_QUEUE_CAPACITY]Queued_Act
act_queue_count: int
// A fact of the window itself, not of the service: an act that did not
// run, or a worker that did not start. The take of the next act clears it.
window_note: [160]u8
window_note_count: int
// The job that runs, what it does, and when the window asked it.
worker_started: bool
job_asked_at: u64
job_kind_asked: Job_Kind
job_act_asked: Window_Act
next_read: u64 // The time of the next read again.

window_memory: interface.Window_Memory(2048, 32768)
frame_table: ^interface.Draw_Table
frame_keys: Frame_Keys // The keys of the frame that draw builds now.

// The layout tree of each frame and the state of its boxes across frames.
// They are large: they live in the memory of the module, never on the
// stack (src/md/features/box_layout.md, "Constraints").
box_tree: box_layout.Box_Tree
box_states: box_layout.Box_States
tokens: box_layout.Element_Tokens // The tokens of the frame in progress.
// The split ratio when the press on the divider began: a drag moves the
// ratio by its distance from there.
divider_ratio_at_press: i32

status_set :: proc "contextless" (view: ^Debugger_View, failed: bool, parts: ..system.Part) {
	writer := system.Writer{buffer = view.status_text[:]}
	for part in parts {
		system.write_part(&writer, part)
	}
	view.status_count = len(system.written(&writer))
	view.status_failed = failed
}

note_set :: proc "contextless" (parts: ..system.Part) {
	writer := system.Writer{buffer = window_note[:]}
	for part in parts {
		system.write_part(&writer, part)
	}
	window_note_count = len(system.written(&writer))
}

// view_tables_clear forgets the rows of a process: none is attached.
view_tables_clear :: proc "contextless" (view: ^Debugger_View) {
	view.thread_count, view.frame_count, view.variable_count, view.source_count = 0, 0, 0, 0
	view.break_count, view.register_count, view.memory_count = 0, 0, 0
}

// bytes_of gives the memory of a table of rows, for a call.
bytes_of :: proc "contextless" (rows: []$T) -> []u8 {
	return ([^]u8)(raw_data(rows))[:len(rows) * size_of(T)]
}

thread_number :: proc "contextless" (view: ^Debugger_View) -> i64 {
	if view.thread_chosen < view.thread_count {
		return view.thread_rows[view.thread_chosen].thread
	}
	return -1
}

// thread_can_be_read says if the chosen thread is held or stopped: its
// stack, its variables and its source line exist only then.
thread_can_be_read :: proc "contextless" (view: ^Debugger_View) -> bool {
	if view.thread_chosen >= view.thread_count {
		return false
	}
	state := system.name_of(view.thread_rows[view.thread_chosen].state[:])
	return state == "held" || state == "stopped"
}

// text_trimmed gives a text with no space at its start or at its end.
text_trimmed :: proc "contextless" (text: string) -> string {
	first, end := 0, len(text)
	for first < end && text[first] == ' ' {
		first += 1
	}
	for end > first && text[end - 1] == ' ' {
		end -= 1
	}
	return text[first:end]
}

// watch_place_and_length splits the text of a watch: a last word 1, 2, 4
// or 8, after a space, is the length of the watch. An address and a value
// path hold no space, so that word is never a part of the place.
watch_place_and_length :: proc "contextless" (text: string) -> (place: string, length: i64) {
	place, length = text, WATCH_LENGTH
	count := len(text)
	if count >= 3 && text[count - 2] == ' ' {
		switch text[count - 1] {
		case '1', '2', '4', '8':
			place, length = text_trimmed(text[:count - 2]), i64(text[count - 1] - '0')
		}
	}
	return
}

// act_queue_add puts an act at the end of the queue. A full queue takes
// no act, and the status band says so.
act_queue_add :: proc "contextless" (act: Window_Act, index := 0, text := "") {
	if act_queue_count >= ACT_QUEUE_CAPACITY {
		note_set("the window holds ", u64(ACT_QUEUE_CAPACITY), " acts that wait for the service debugger already: ", act_words[act], " did not run")
		return
	}
	queued := &act_queue[act_queue_count]
	queued^ = {act = act, index = index}
	queued.text_count = copy(queued.text[:], text)
	act_queue_count += 1
}

// act_queue_take takes the oldest act of the queue.
act_queue_take :: proc "contextless" () -> (act: Queued_Act, taken: bool) {
	if act_queue_count == 0 {
		return {}, false
	}
	act = act_queue[0]
	copy(act_queue[:act_queue_count - 1], act_queue[1:act_queue_count])
	act_queue_count -= 1
	return act, true
}

// place_act puts an act of the debug place field in the queue, with the
// text of the field as it is now.
place_act :: proc "contextless" (act: Window_Act) {
	act_queue_add(act, 0, text_trimmed(string(place_text[:place_count])))
}

// process_attach puts the attach to a row of the list in the queue.
process_attach :: proc "contextless" (index: int) {
	if index < 0 || index >= shown.process_count {
		return
	}
	act_queue_add(.Attach, index, system.name_of(shown.process_rows[index].process[:]))
}

// key_act maps a key that no element of the frame took to an act.
key_act :: proc "contextless" (press: interface.Key_Press) {
	if press.code == display.KEY_ESCAPE {
		// The letters act again: no element has the focus.
		window_memory.drawing.state.focus = 0
		return
	}
	if !shown.attached {
		switch press.code {
		case display.KEY_UP:
			process_chosen = max(process_chosen - 1, 0)
		case display.KEY_DOWN:
			process_chosen = clamp(process_chosen + 1, 0, max(shown.process_count - 1, 0))
		case display.KEY_ENTER:
			process_attach(process_chosen)
		}
		return
	}
	switch {
	case press.code == display.KEY_UP:
		act_queue_add(.Thread_Before)
	case press.code == display.KEY_DOWN:
		act_queue_add(.Thread_After)
	case press.code == display.KEY_PAGE_UP:
		act_queue_add(.Frame_Before)
	case press.code == display.KEY_PAGE_DOWN:
		act_queue_add(.Frame_After)
	case press.character == 'h':
		act_queue_add(.Hold)
	case press.character == 'r':
		act_queue_add(.Release)
	case press.character == 'c':
		act_queue_add(.Continue_All)
	case press.character == 's':
		act_queue_add(.Step)
	case press.character == 'l':
		act_queue_add(.Step_Line)
	case press.character == 'o':
		act_queue_add(.Step_Over)
	case press.character == 'd':
		act_queue_add(.Detach)
	case press.character == 'b':
		act_queue_add(.Break_At_Frame_Line)
	case press.character >= '0' && press.character < '0' + BREAK_ROWS:
		act_queue_add(.Remove_Breakpoint, int(press.character - '0'))
	case press.character == 'g':
		act_queue_add(.Registers_Toggle)
	}
}

write :: proc "contextless" (area: interface.Area, x, y: int, characters: string, color: graphics.Color) -> int {
	return interface.draw_text(frame_table, area.x + x, area.y + y, characters, color) - area.x
}

// lines draws a text in a box of an area, on the lines that it needs, and
// gives the y after it.
lines :: proc "contextless" (area: interface.Area, x, y, width: int, characters: string, color: graphics.Color) -> int {
	count := interface.draw_text_wrapped(frame_table, area.x + x, area.y + y, width, characters, color)
	return y + max(count, 1) * LINE
}

// line_count gives the lines that a text takes in a width: at least one.
line_count :: proc "contextless" (characters: string, width: int) -> int {
	return max(interface.text_wrapped_line_count(frame_table, {}, characters, width), 1)
}

// rest_line says how many rows a card does not show.
rest_line :: proc "contextless" (area: interface.Area, y: int, shown_rows, total: int, what: string) {
	if shown_rows < total {
		buffer: [64]u8
		write(area, 0, y, system.format(buffer[:], "and ", u64(total - shown_rows), " more ", what), tokens.text_dim)
	}
}

// row_element makes a row of a card an element of the frame: a press and a
// release on it activate it, with the focus, Tab and Enter of each other
// element. The row is lit while the pointer is over it, under its text.
// The name of the row is its element name: "frame 0", "process clock".
row_element :: proc "contextless" (frame: ^interface.Frame, element: interface.Element_Identity, area: interface.Area, chosen: bool, parts: ..system.Part) -> bool {
	result := interface.element_interact(frame, element, area, .Button)
	name_buffer: [interface.ELEMENT_NAME_CAPACITY]u8
	writer := system.Writer{buffer = name_buffer[:]}
	for part in parts {
		system.write_part(&writer, part)
	}
	interface.element_name(frame, area, system.written(&writer))
	switch {
	case chosen:
		interface.draw_rectangle(frame_table, area.x, area.y, area.width, area.height, tokens.surface_chosen)
	case result.under_pointer || result.focused:
		interface.draw_rectangle(frame_table, area.x, area.y, area.width, area.height, tokens.surface_pointer_over)
	}
	return result.activated
}

state_color :: proc "contextless" (state: string) -> graphics.Color {
	switch state {
	case "stopped":
		return tokens.failed
	case "held":
		return tokens.warning
	}
	return tokens.expected
}

// The boxes of the window whose rectangles a frame reads after the solve.
Window_Boxes :: struct {
	top_band, state_label, field, status, status_text, status_notice, status_help, action_bar: box_layout.Box_Index,
	buttons:                                                                               [3]box_layout.Box_Index,
	threads, breakpoints, divider, source, memory, stack, variables:                       box_layout.Box_Index,
}

// The labels of the three buttons of the debug place field, and their acts.
@(rodata)
place_button_labels := [3]string{"Break at", "Watch", "Memory"}
@(rodata)
place_button_acts := [3]Window_Act{.Break_At_Place, .Watch_Place, .Memory_Place}

// The identity of the divider between the panes: its state keeps the split
// ratio across frames, and its input gives the drag.
DIVIDER_LABEL :: "debugger_window divider"

// area_of gives the rectangle of a box of the solved tree, as an area of
// the interface package. A box that the tree refused has no area.
area_of :: proc "contextless" (index: box_layout.Box_Index) -> interface.Area {
	box := box_layout.box_of(&box_tree, index)
	if box == nil {
		return {}
	}
	return {int(box.rect.x), int(box.rect.y), int(box.rect.width), int(box.rect.height)}
}

// The state label of the top band: the attached process and the state of
// its chosen thread, or what to do with none.
state_label_words :: proc "contextless" (buffer: []u8) -> (words: string, color: graphics.Color) {
	if !shown.attached {
		return "choose a process to debug in the list", tokens.text_dim
	}
	state := shown.thread_chosen < shown.thread_count ? system.name_of(shown.thread_rows[shown.thread_chosen].state[:]) : ""
	if state == "" {
		return system.format(buffer, system.name_of(shown.attached_row.process[:])), tokens.text
	}
	return system.format(buffer, system.name_of(shown.attached_row.process[:]), ": thread ", thread_number(&shown), " ", state), state_color(state)
}

// The help of the debug place field, under the status.
PLACE_HELP :: "break at: a procedure, or file:line. watch, memory: an address or a global; a last word 1, 2, 4 or 8 is the bytes of a watch"

// notice_words gives the line of the status band that the window writes
// itself: an act that did not run, or the act that waits for the service
// longer than one period. An empty text: none.
notice_words :: proc "contextless" (buffer: []u8, now: u64) -> string {
	if window_note_count > 0 {
		return string(window_note[:window_note_count])
	}
	if !interface.background_work_busy(&work) || now < job_asked_at + REFRESH_MILLISECONDS {
		return ""
	}
	switch job_kind_asked {
	case .Act:
		return system.format(buffer, "waiting for the service debugger: ", act_words[job_act_asked])
	case .Read_Again:
		return system.format(buffer, "waiting for the service debugger: ", shown.attached ? "the read of the threads" : "the list of the processes")
	}
	return ""
}

// divider_drag gives the split ratio of this frame, which the state of the
// divider keeps across frames, moved by a drag of the divider since its
// press, and whether the divider holds the press.
divider_drag :: proc "contextless" (room: i32) -> (ratio: i32, held: bool) {
	identity := box_layout.identity_of(DIVIDER_LABEL)
	input, input_status := box_layout.box_input(&box_states, identity)
	state, status := box_layout.state_of(&box_states, identity)
	if status != .Done || input_status != .Done {
		return SPLIT_RATIO_START, false
	}
	if state.split_ratio == 0 {
		state.split_ratio = SPLIT_RATIO_START
	}
	if input.held && box_states.input.primary_pressed {
		divider_ratio_at_press = state.split_ratio
	}
	if input.dragging {
		state.split_ratio = box_layout.split_ratio_dragged(divider_ratio_at_press, input.drag_x, room)
	}
	return state.split_ratio, input.held
}

// layout_build makes the layout tree of the window at its size, and solves
// it: the top band, the two panes and their divider, the status band and
// the action bar.
layout_build :: proc "contextless" (window: ^display.Window, split_ratio: i32, state_label: string, notice: string) -> (boxes: Window_Boxes) {
	width := i32(clamp(window.width, 0, box_layout.LENGTH_LIMIT))
	height := i32(clamp(window.height, 0, box_layout.LENGTH_LIMIT))
	gap := tokens.gap
	_ = box_layout.tree_begin(&box_tree, width, height, {label = "debugger_window", child_axis = .Y})
	// The top band: the state label, and with a process attached the debug
	// place field and its buttons.
	boxes.top_band, _ = box_layout.box_open(&box_tree, {size = {.X = box_layout.fill(), .Y = box_layout.px(TOP_BAND_HEIGHT)}, child_axis = .X, cross_align = .Center, padding = {.X = gap, .Y = 0}, gap = gap})
	boxes.state_label, _ = box_layout.box_add(&box_tree, {size = {.X = box_layout.text_size(gap, 5_000), .Y = box_layout.px(STATE_LABEL_HEIGHT)}, text_width = i32(interface.text_measured_width(frame_table, {}, state_label))})
	if shown.attached {
		boxes.field, _ = box_layout.box_add(&box_tree, {size = {.X = box_layout.fill_least(120), .Y = box_layout.px(ROW_HEIGHT)}})
		for &button in boxes.buttons {
			button, _ = box_layout.box_add(&box_tree, {size = {.X = box_layout.px(BUTTON_WIDTH), .Y = box_layout.px(ROW_HEIGHT)}})
		}
	}
	_ = box_layout.box_close(&box_tree)
	// The workspace: the left pane, the divider and the right pane, with
	// the widths of the split pane. Each pane keeps its least width while
	// the window has room for both.
	_, _ = box_layout.box_open(&box_tree, {size = {.X = box_layout.fill(), .Y = box_layout.fill()}, child_axis = .X, padding = {.X = gap, .Y = gap}, overflow = {.X = .Clip, .Y = .Clip}})
	room := max(width - 2 * gap, 0)
	pane, _ := box_layout.split_pane({0, 0, room, 0}, .X, split_ratio, min(DIVIDER_THICKNESS, room))
	panes_room := pane.first.width + pane.second.width
	left_width := clamp(pane.first.width, min(LEFT_LEAST_WIDTH, panes_room), max(panes_room - RIGHT_LEAST_WIDTH, min(LEFT_LEAST_WIDTH, panes_room)))
	_, _ = box_layout.box_open(&box_tree, {size = {.X = box_layout.px(left_width), .Y = box_layout.fill()}, child_axis = .Y, gap = gap})
	boxes.threads, _ = box_layout.box_add(&box_tree, {size = {.X = box_layout.fill(), .Y = box_layout.fill_least(2 * graphics.TITLE)}})
	boxes.breakpoints, _ = box_layout.box_add(&box_tree, {size = {.X = box_layout.fill(), .Y = box_layout.px(BREAKS_HEIGHT)}})
	_ = box_layout.box_close(&box_tree)
	boxes.divider, _ = box_layout.box_add(&box_tree, {identity = box_layout.identity_of(DIVIDER_LABEL), size = {.X = box_layout.px(pane.divider.width), .Y = box_layout.fill()}})
	_, _ = box_layout.box_open(&box_tree, {size = {.X = box_layout.px(panes_room - left_width), .Y = box_layout.fill()}, child_axis = .Y, gap = gap})
	boxes.source, _ = box_layout.box_add(&box_tree, {size = {.X = box_layout.fill(), .Y = {kind = .Percent, value = 3_000, strictness = 0, least = SOURCE_LEAST_HEIGHT}}})
	boxes.memory, _ = box_layout.box_add(&box_tree, {size = {.X = box_layout.fill(), .Y = box_layout.px(MEMORY_HEIGHT)}})
	_, _ = box_layout.box_open(&box_tree, {size = {.X = box_layout.fill(), .Y = box_layout.fill_least(LOW_LEAST_HEIGHT)}, child_axis = .X, gap = gap})
	boxes.stack, _ = box_layout.box_add(&box_tree, {size = {.X = {kind = .Percent, value = 4_000, strictness = 0, least = STACK_LEAST_WIDTH}, .Y = box_layout.fill()}})
	boxes.variables, _ = box_layout.box_add(&box_tree, {size = {.X = box_layout.fill(), .Y = box_layout.fill()}})
	_ = box_layout.box_close(&box_tree)
	_ = box_layout.box_close(&box_tree)
	_ = box_layout.box_close(&box_tree)
	// The status band: the last act, the notice of the window, then the
	// help of the field, each on the lines that it needs, so no text is
	// cut.
	text_room := int(max(width - 2 * gap, 1))
	status_lines := shown.status_count > 0 ? min(line_count(string(shown.status_text[:shown.status_count]), text_room), 4) : 0
	notice_lines := notice != "" ? min(line_count(notice, text_room), 2) : 0
	help_lines := shown.attached ? min(line_count(PLACE_HELP, text_room), 3) : 0
	boxes.status, _ = box_layout.box_open(&box_tree, {size = {.X = box_layout.fill(), .Y = box_layout.children_sum()}, minimum = {.X = 0, .Y = ROW_HEIGHT}, child_axis = .Y, padding = {.X = gap, .Y = 4}})
	boxes.status_text, _ = box_layout.box_add(&box_tree, {size = {.X = box_layout.fill(), .Y = box_layout.px(i32(status_lines * LINE))}})
	boxes.status_notice, _ = box_layout.box_add(&box_tree, {size = {.X = box_layout.fill(), .Y = box_layout.px(i32(notice_lines * LINE))}})
	boxes.status_help, _ = box_layout.box_add(&box_tree, {size = {.X = box_layout.fill(), .Y = box_layout.px(i32(help_lines * LINE))}})
	_ = box_layout.box_close(&box_tree)
	boxes.action_bar, _ = box_layout.box_add(&box_tree, {size = {.X = box_layout.fill(), .Y = box_layout.px(interface.ACTION_BAR_ROW_HEIGHT)}})
	_ = box_layout.solve(&box_tree)
	_ = box_layout.states_record(&box_states, &box_tree)
	return
}

// draw_top_band draws the state label, and with a process attached the
// debug place field and its buttons.
draw_top_band :: proc "contextless" (frame: ^interface.Frame, boxes: ^Window_Boxes, state_label: string, state_label_color: graphics.Color) {
	top_band := area_of(boxes.top_band)
	interface.draw_rectangle(frame_table, top_band.x, top_band.y, top_band.width, top_band.height, tokens.surface_card)
	interface.draw_rectangle(frame_table, top_band.x, top_band.y + top_band.height - 1, top_band.width, 1, tokens.divider)
	state_label_area := area_of(boxes.state_label)
	text_left := state_label_area.x + int(tokens.gap)
	if shown.attached {
		interface.draw_rectangle(frame_table, state_label_area.x, state_label_area.y, state_label_area.width, state_label_area.height, tokens.surface_track)
		interface.draw_outline(frame_table, state_label_area.x, state_label_area.y, state_label_area.width, state_label_area.height, 1, state_label_color)
	}
	interface.draw_text(frame_table, text_left, state_label_area.y + (state_label_area.height - LINE) / 2, interface.text_fit(frame_table, {}, state_label, state_label_area.width - 2 * int(tokens.gap)), state_label_color)
	if !shown.attached {
		return
	}
	place_field := interface.identity("debugger_window debug place field")
	if interface.text_input(frame, area_of(boxes.field), place_field, place_text[:], &place_count, "the debug place").activated {
		place_act(.Break_At_Place)
	}
	for label, index in place_button_labels {
		if interface.button(frame, area_of(boxes.buttons[index]), interface.identity_in(place_field, label), label).activated {
			place_act(place_button_acts[index])
		}
	}
}

// draw_status draws the status band: what the last act did, or the
// sentence of a refusal, the notice of the window, and the help of the
// debug place field.
draw_status :: proc "contextless" (boxes: ^Window_Boxes, notice: string) {
	band := area_of(boxes.status)
	interface.draw_rectangle(frame_table, band.x, band.y, band.width, band.height, tokens.surface_card)
	interface.draw_rectangle(frame_table, band.x, band.y, band.width, 1, tokens.divider)
	if shown.status_count > 0 {
		area := area_of(boxes.status_text)
		interface.draw_text_wrapped(frame_table, area.x, area.y, area.width, string(shown.status_text[:shown.status_count]), shown.status_failed ? tokens.failed : tokens.text)
	}
	if notice != "" {
		area := area_of(boxes.status_notice)
		interface.draw_text_wrapped(frame_table, area.x, area.y, area.width, notice, window_note_count > 0 ? tokens.failed : tokens.text_dim)
	}
	if shown.attached {
		area := area_of(boxes.status_help)
		interface.draw_text_wrapped(frame_table, area.x, area.y, area.width, PLACE_HELP, tokens.text_dim)
	}
}

// draw_processes draws the processes that this window can debug, one name
// for each row. A click on a row, or Enter on the chosen one, attaches.
draw_processes :: proc "contextless" (frame: ^interface.Frame, area: interface.Area) {
	count_buffer: [32]u8
	count := shown.reached ? system.format(count_buffer[:], u64(shown.process_count), " processes") : ""
	inside := interface.card(frame, area, "PROCESSES", "debugger.processes", graphics.colors.process, count)
	if shown.process_count == 0 {
		lines(inside, 0, 0, inside.width, shown.reached ? "no process that this window can debug runs" : "the service debugger did not answer: the status band says why", tokens.text_dim)
		return
	}
	process_chosen = clamp(process_chosen, 0, shown.process_count - 1)
	// Each row is one line high: the card keeps the chosen row in sight.
	row_height := LINE + 2
	visible := max((inside.height - LINE) / row_height, 1)
	process_first = clamp(process_first, max(process_chosen - visible + 1, 0), process_chosen)
	process_row := interface.identity("debugger_window process row")
	y := 0
	shown_rows := 0
	for index in process_first ..< shown.process_count {
		if shown_rows >= visible {
			break
		}
		name := system.name_of(shown.process_rows[index].process[:])
		chosen := index == process_chosen
		if row_element(frame, interface.identity_with(process_row, index), {inside.x - 4, inside.y + y - 2, inside.width + 8, row_height}, chosen, "process ", name) {
			process_chosen = index
			process_attach(index)
		}
		write(inside, 0, y, interface.text_fit(frame_table, {}, name, inside.width), chosen ? tokens.text_on_chosen : tokens.text)
		y += row_height
		shown_rows += 1
	}
	rest_line(inside, y, process_first + shown_rows, shown.process_count, "processes")
}

// draw_threads draws the threads of the attached process in three columns:
// the number, the state and the place. A click on a row chooses the thread.
draw_threads :: proc "contextless" (frame: ^interface.Frame, area: interface.Area) {
	if !shown.attached {
		draw_processes(frame, area)
		return
	}
	count_buffer: [32]u8
	count := system.format(count_buffer[:], u64(shown.thread_count), " threads")
	inside := interface.card(frame, area, "THREADS", "debugger.threads", graphics.colors.process, count)
	columns := [3]box_layout.Table_Column{{width = 24}, {width = 72}, {weight = 1, least = 96}}
	places: [3]box_layout.Table_Column_Place
	_ = box_layout.table_columns(columns[:], places[:], {0, 0, i32(max(inside.width, 0)), 0}, 0)
	place_x, place_width := int(places[2].x), int(places[2].width)
	y := 0
	shown_rows := 0
	thread_row := interface.identity("debugger_window thread row")
	for &row, index in shown.thread_rows[:shown.thread_count] {
		buffer: [200]u8
		state := system.name_of(row.state[:])
		procedure := system.name_of(row.procedure[:])
		text := row.line != 0 ? system.format(buffer[:], procedure, ":", row.line) : procedure != "" ? system.format(buffer[:], procedure) : system.format(buffer[:], system.name_of(row.instruction[:]))
		height := line_count(text, place_width) * LINE
		if y + height > inside.height - LINE {
			break
		}
		chosen := index == shown.thread_chosen
		if row_element(frame, interface.identity_with(thread_row, index), {inside.x - 4, inside.y + y - 2, inside.width + 8, height + 2}, chosen, "thread ", u64(max(row.thread, 0))) {
			act_queue_add(.Choose_Thread, index)
		}
		number: [24]u8
		write(inside, int(places[0].x), y, system.format(number[:], row.thread), chosen ? tokens.text_on_chosen : tokens.text)
		write(inside, int(places[1].x), y, state, chosen ? tokens.text_on_chosen : state_color(state))
		interface.draw_text_wrapped(frame_table, inside.x + place_x, inside.y + y, place_width, text, chosen ? tokens.text_on_chosen : tokens.text)
		y += height + 2
		shown_rows += 1
	}
	rest_line(inside, y, shown_rows, shown.thread_count, "threads")
}

// draw_breakpoints draws the breakpoints and the watches: the number that
// removes each one, its kind, the bytes of a watch and the place that named
// it. A click on a row removes it.
draw_breakpoints :: proc "contextless" (frame: ^interface.Frame, area: interface.Area) {
	inside := interface.card(frame, area, "BREAKPOINTS", "debugger.breaks", graphics.colors.boot_program)
	if !shown.attached {
		lines(inside, 0, 0, inside.width, "no process is attached", tokens.text_dim)
		return
	}
	if shown.break_count == 0 {
		lines(inside, 0, 0, inside.width, "none: b, a click on a source line, or break at and watch with a debug place", tokens.text_dim)
		return
	}
	y := 0
	shown_rows := 0
	break_row := interface.identity("debugger_window breakpoint row")
	for &row in shown.break_rows[:shown.break_count] {
		buffer: [220]u8
		kind := system.name_of(row.kind[:])
		place := system.name_of(row.place[:])
		text := row.length != 0 ? system.format(buffer[:], kind, " ", u64(row.length), " bytes ", place) : system.format(buffer[:], kind, " ", place)
		text_x := 24
		height := line_count(text, inside.width - text_x) * LINE
		if y + height > inside.height - LINE {
			break
		}
		if row_element(frame, interface.identity_with(break_row, int(row.number)), {inside.x - 4, inside.y + y - 2, inside.width + 8, height + 2}, false, "breakpoint ", u64(max(row.number, 0))) {
			act_queue_add(.Remove_Breakpoint, int(row.number))
		}
		number: [24]u8
		write(inside, 0, y, system.format(number[:], row.number), graphics.colors.boot_program)
		interface.draw_text_wrapped(frame_table, inside.x + text_x, inside.y + y, inside.width - text_x, text, tokens.text)
		y += height + 2
		shown_rows += 1
	}
	rest_line(inside, y, shown_rows, shown.break_count, "breakpoints")
}

draw_source :: proc "contextless" (frame: ^interface.Frame, area: interface.Area) {
	inside := interface.card(frame, area, "SOURCE", "debugger.source", graphics.colors.resource)
	if shown.source_count == 0 {
		lines(inside, 0, 0, inside.width, !shown.attached ? "no process is attached" : thread_can_be_read(&shown) ? "the frame has no source line: its module has no debug object, or the service does not have the file" : "the thread runs: hold it (h) to read its line", tokens.text_dim)
		return
	}
	y := lines(inside, 0, 0, inside.width, system.name_of(shown.source_rows[0].path[:]), tokens.text_dim) + 4
	shown_rows := 0
	source_row := interface.identity("debugger_window source row")
	for &row, index in shown.source_rows[:shown.source_count] {
		text := system.name_of(row.text[:])
		text_x := 80
		height := line_count(text, inside.width - text_x) * LINE
		if y + height > inside.height - LINE {
			break
		}
		// A row with a line takes a click: a breakpoint at that line.
		if row.line != 0 && row_element(frame, interface.identity_with(source_row, index), {inside.x - 4, inside.y + y - 2, inside.width + 8, height + 2}, false, "source row ", u64(index)) {
			act_queue_add(.Break_At_Source_Row, index)
		}
		marked := system.name_of(row.mark[:]) != ""
		number: [24]u8
		write(inside, 0, y, system.name_of(row.mark[:]), graphics.colors.boot_program)
		write(inside, 24, y, system.format(number[:], row.line), tokens.text_dim)
		interface.draw_text_wrapped(frame_table, inside.x + text_x, inside.y + y, inside.width - text_x, text, marked ? tokens.text : tokens.text_dim)
		y += height + 2
		shown_rows += 1
	}
	rest_line(inside, y, shown_rows, shown.source_count, "lines")
}

// draw_memory draws the memory view: for each row its address with no
// leading zero, its 16 bytes and their printable characters, each column at
// a fixed place in the font of the cells.
draw_memory :: proc "contextless" (frame: ^interface.Frame, area: interface.Area) {
	count_buffer: [32]u8
	count := shown.memory_place_count > 0 && shown.memory_count > 0 ? system.format(count_buffer[:], u64(shown.memory_count), " rows") : ""
	inside := interface.card(frame, area, "MEMORY", "debugger.memory", graphics.colors.memory, count)
	if !shown.attached {
		lines(inside, 0, 0, inside.width, "no process is attached", tokens.text_dim)
		return
	}
	if shown.memory_place_count == 0 {
		lines(inside, 0, 0, inside.width, "type an address or a global in the debug place field, then memory", tokens.text_dim)
		return
	}
	if shown.memory_count == 0 {
		buffer: [PLACE_LIMIT + 64]u8
		lines(inside, 0, 0, inside.width, system.format(buffer[:], "the service read no byte at ", string(shown.memory_place[:shown.memory_place_count])), tokens.text_dim)
		return
	}
	shown_rows := 0
	for &row in shown.memory_rows[:shown.memory_count] {
		address := value_short(system.name_of(row.address[:]))
		// The kernel reads only below the end of the user half; a longer
		// address would pass the column of the bytes.
		if len(address) > MEMORY_ADDRESS_DIGITS {
			continue
		}
		y := shown_rows * LINE
		write(inside, 0, y, address, tokens.text_dim)
		write(inside, MEMORY_BYTES_X, y, system.name_of(row.bytes[:]), tokens.text)
		write(inside, MEMORY_TEXT_X, y, system.name_of(row.text[:]), graphics.colors.memory)
		shown_rows += 1
	}
	rest_line(inside, shown_rows * LINE, shown_rows, shown.memory_count, "rows")
}

draw_stack :: proc "contextless" (frame: ^interface.Frame, area: interface.Area) {
	inside := interface.card(frame, area, "STACK", "debugger.stack", graphics.colors.kernel)
	if shown.frame_count == 0 {
		lines(inside, 0, 0, inside.width, !shown.attached ? "no process is attached" : "the thread runs: it has no stack to read", tokens.text_dim)
		return
	}
	y := 0
	shown_rows := 0
	frame_row := interface.identity("debugger_window frame row")
	for &row, index in shown.frame_rows[:shown.frame_count] {
		buffer: [200]u8
		procedure := system.name_of(row.procedure[:])
		text := procedure == "" ? system.format(buffer[:], system.name_of(row.module[:]), " + ", row.offset) : row.line != 0 ? system.format(buffer[:], procedure, ":", row.line) : system.format(buffer[:], procedure)
		text_x := 24
		height := line_count(text, inside.width - text_x) * LINE
		if y + height > inside.height - LINE {
			break
		}
		chosen := index == shown.frame_chosen
		if row_element(frame, interface.identity_with(frame_row, index), {inside.x - 4, inside.y + y - 2, inside.width + 8, height + 2}, chosen, "frame ", u64(index)) {
			act_queue_add(.Choose_Frame, index)
		}
		number: [24]u8
		write(inside, 0, y, system.format(number[:], row.frame), chosen ? tokens.text_on_chosen : tokens.text_dim)
		interface.draw_text_wrapped(frame_table, inside.x + text_x, inside.y + y, inside.width - text_x, text, chosen ? tokens.text_on_chosen : tokens.text)
		y += height + 2
		shown_rows += 1
	}
	rest_line(inside, y, shown_rows, shown.frame_count, "frames")
}

draw_registers :: proc "contextless" (frame: ^interface.Frame, area: interface.Area) {
	inside := interface.card(frame, area, "REGISTERS", "debugger.registers", graphics.colors.machine)
	if shown.register_count == 0 {
		lines(inside, 0, 0, inside.width, !shown.attached ? "no process is attached" : "the thread runs: hold it (h) to read its registers", tokens.text_dim)
		return
	}
	// A column holds a name and a value of up to 16 digits after its "0x".
	// As many columns as the card holds: else the values of one column run
	// into the names of the next.
	REGISTER_COLUMN_WIDTH :: 72 + 16 * 8 + 8
	columns := clamp(inside.width / REGISTER_COLUMN_WIDTH, 1, 4)
	column_width := inside.width / columns
	rows_of_a_column := (inside.height - LINE) / LINE
	shown_rows := 0
	for &row, index in shown.register_rows[:shown.register_count] {
		column, line := index / max(rows_of_a_column, 1), index % max(rows_of_a_column, 1)
		if column >= columns {
			break
		}
		write(inside, column * column_width, line * LINE, system.name_of(row.name[:]), tokens.text_dim)
		// The value without its leading zeros keeps its column narrow. Its
		// "0x" stays, dim: a reader knows that the digits are hexadecimal.
		write(inside, column * column_width + 56, line * LINE, "0x", tokens.text_dim)
		write(inside, column * column_width + 72, line * LINE, value_short(system.name_of(row.value[:])), tokens.text)
		shown_rows += 1
	}
	rest_line(inside, inside.height - LINE, shown_rows, shown.register_count, "registers")
}

// value_short gives a hexadecimal value with no zero before its first
// digit that counts, and no "0x": "0x0000000000403ea2" is "403ea2".
value_short :: proc "contextless" (value: string) -> string {
	if len(value) < 3 || value[:2] != "0x" {
		return value
	}
	first := 2
	for first < len(value) - 1 && value[first] == '0' {
		first += 1
	}
	return value[first:]
}

// draw_variables draws the variables of the chosen frame as a table of
// three columns, the name, the type and the value, whose widths
// table_columns shares by their weights. Each cell takes the lines that its
// text needs, so no text is cut.
draw_variables :: proc "contextless" (frame: ^interface.Frame, area: interface.Area) {
	if shown.registers_shown {
		draw_registers(frame, area)
		return
	}
	inside := interface.card(frame, area, "VARIABLES", "debugger.locals", graphics.colors.machine)
	if shown.variable_count == 0 {
		lines(inside, 0, 0, inside.width, !shown.attached ? "no process is attached" : thread_can_be_read(&shown) ? "the frame has no variable that the debug object describes" : "the thread runs: it has no variable to read", tokens.text_dim)
		return
	}
	COLUMN_GAP :: 8
	columns := [3]box_layout.Table_Column{{weight = 3, least = 64}, {weight = 3, least = 64}, {weight = 4, least = 80}}
	places: [3]box_layout.Table_Column_Place
	_ = box_layout.table_columns(columns[:], places[:], {0, 0, i32(max(inside.width, 0)), i32(max(inside.height, 0))}, 1)
	headers := [3]string{"name", "type", "value"}
	for header, index in headers {
		write(inside, int(places[index].x), 0, header, tokens.text_dim)
		if index < len(headers) - 1 {
			divider := places[index].divider
			interface.draw_rectangle(frame_table, inside.x + int(divider.x), inside.y, int(divider.width), inside.height - LINE, tokens.divider)
		}
	}
	y := LINE + 4
	shown_rows := 0
	for &row in shown.variable_rows[:shown.variable_count] {
		cells := [3]string{system.name_of(row.name[:]), system.name_of(row.type[:]), system.name_of(row.value[:])}
		height := 0
		for cell, index in cells {
			height = max(height, line_count(cell, int(places[index].width) - COLUMN_GAP) * LINE)
		}
		if y + height > inside.height - LINE {
			break
		}
		colors := [3]graphics.Color{tokens.text, tokens.text_dim, tokens.text_strong}
		for cell, index in cells {
			interface.draw_text_wrapped(frame_table, inside.x + int(places[index].x), inside.y + y, int(places[index].width) - COLUMN_GAP, cell, colors[index])
		}
		y += height + 2
		shown_rows += 1
	}
	rest_line(inside, y, shown_rows, shown.variable_count, "variables")
}

// draw builds one frame from the input of the window. The elements put
// their acts in the queue; draw gives the keys that no element took.
draw :: proc "contextless" (window: ^display.Window, now: u64) -> Frame_Keys {
	frame_keys = {}
	frame := interface.window_frame_start(&window_memory, window)
	frame_table = frame.table
	tokens, _ = box_layout.tokens_for(graphics.appearance, .Standard)
	interface.background(&frame, {0, 0, window.width, window.height})
	// The keys of the open list of the action bar, and a press on it, go
	// to the bar before any element of the window.
	interface.action_bar_input_take(&frame, &bar)
	input := frame.input
	box_layout.states_frame_begin(&box_states, {pointer_x = i32(clamp(input.pointer_x, int(min(i32)), int(max(i32)))), pointer_y = i32(clamp(input.pointer_y, int(min(i32)), int(max(i32)))), pointer_present = input.pointer_known, primary_down = input.button_held, primary_pressed = input.pressed, primary_released = input.released, primary_press_count = input.pressed ? 1 : 0})
	room := i32(clamp(window.width - 2 * int(tokens.gap) - DIVIDER_THICKNESS, 0, box_layout.LENGTH_LIMIT))
	split_ratio, divider_held := divider_drag(room)
	state_label_buffer: [96]u8
	state_label, state_label_color := state_label_words(state_label_buffer[:])
	notice_buffer: [128]u8
	notice := notice_words(notice_buffer[:], now)
	boxes := layout_build(window, split_ratio, state_label, notice)
	draw_top_band(&frame, &boxes, state_label, state_label_color)
	draw_threads(&frame, area_of(boxes.threads))
	draw_breakpoints(&frame, area_of(boxes.breakpoints))
	divider := area_of(boxes.divider)
	interface.draw_rectangle(frame_table, divider.x + divider.width / 2 - 1, divider.y, 2, divider.height, divider_held ? tokens.focus_outline : tokens.divider)
	draw_source(&frame, area_of(boxes.source))
	draw_memory(&frame, area_of(boxes.memory))
	draw_stack(&frame, area_of(boxes.stack))
	draw_variables(&frame, area_of(boxes.variables))
	draw_status(&boxes, notice)
	// The bar comes last: its list opens over the cards.
	when_attached, when_detached := attached_items(), detached_items()
	bar_result := interface.action_bar(&frame, area_of(boxes.action_bar), shown.attached ? when_attached[:] : when_detached[:], &bar)
	// The input is cleared at the end of the frame: the keys that no
	// element took are kept first.
	for press in frame.input.keys[:frame.input.key_count] {
		if !press.taken && frame_keys.key_count < len(frame_keys.keys) {
			frame_keys.keys[frame_keys.key_count] = press
			frame_keys.key_count += 1
		}
	}
	interface.window_frame_end(&window_memory.drawing, &frame, window)
	if bar_result.ran {
		// A press on an item acts as its key, so the debug place field
		// gives up the focus: else h would type in the field and not hold
		// the thread.
		window_memory.drawing.state.focus = 0
		frame_keys.bar_key_given = interface.input_key_add(&window_memory.drawing.input, bar_result.run)
	}
	return frame_keys
}

// frame_build draws a frame and maps its keys to acts, and draws again
// when the action bar gave a key to the next frame. The acts wait in the
// queue: no act runs here.
frame_build :: proc "contextless" (window: ^display.Window, now: u64) {
	keys := draw(window, now)
	for press in keys.keys[:keys.key_count] {
		key_act(press)
	}
	if keys.bar_key_given {
		keys = draw(window, now)
		for press in keys.keys[:keys.key_count] {
			key_act(press)
		}
	}
}

// job_ask gives the worker the next job when none runs: the oldest act of
// the queue, else a read again when its time came. The work view starts
// as a copy of the shown view.
job_ask :: proc "contextless" (now: u64) -> bool {
	if !worker_started || interface.background_work_busy(&work) {
		return false
	}
	act, has_act := act_queue_take()
	if !has_act && now < next_read {
		return false
	}
	job_view = shown
	job_request = has_act ? Job_Request{kind = .Act, act = act} : Job_Request{kind = .Read_Again}
	if !interface.background_work_ask(&work, debugger_job, nil) {
		return false
	}
	job_asked_at, job_kind_asked = now, job_request.kind
	if has_act {
		job_act_asked = act.act
	} else {
		next_read = now + REFRESH_MILLISECONDS
	}
	return true
}

// loop_wake gives the time when the loop wakes with no event of the window
// and no end of a job: the next read again while no job runs; while a job
// runs, the time when the status band shows it as a wait, once; else none.
// A wake that changes nothing would spin the loop, so a time that passed
// gives no wake.
loop_wake :: proc "contextless" (now: u64, worker_started: bool, busy: bool, job_asked_at: u64, next_read: u64) -> u64 {
	if !worker_started {
		return system.WAIT_FOREVER
	}
	if !busy {
		return max(next_read, now)
	}
	if shown_as_wait := job_asked_at + REFRESH_MILLISECONDS; now < shown_as_wait {
		return shown_as_wait
	}
	return system.WAIT_FOREVER
}

// job_take copies the work view of a job that ended into the shown view.
// A debug place that the service took leaves the field, when the field
// still holds it.
job_take :: proc "contextless" () -> bool {
	if !interface.background_work_take(&work) {
		return false
	}
	shown = job_view
	if job_request.kind == .Act {
		window_note_count = 0
		act := &job_request.act
		if shown.place_taken && text_trimmed(string(place_text[:place_count])) == string(act.text[:act.text_count]) {
			place_count = 0
		}
	}
	shown.place_taken = false
	return true
}

@(export, link_name = "entry")
entry :: proc "c" (ctx: ^system.Context) -> ! {
	window, ok := display.open(ctx, WIDTH, HEIGHT, "debugger_window")
	if !ok {
		system.stop(.Failed)
	}
	// The limits are constants of this process: a refusal is a fault of
	// this source, and a full ring a fault of the compositor; the line says
	// which, and the window keeps its size. The interface package takes the
	// event Resized and makes the surface of the new size.
	if problem, sent := display.resizable_set(&window, {least_width = LEAST_WIDTH, least_height = LEAST_HEIGHT, largest_width = LARGEST_WIDTH, largest_height = LARGEST_HEIGHT}); problem != .None {
		system.log_fact(.Info, Window_Stays_Fixed{cause = value_kinds.text_field(display.SIZE_LIMITS_PROBLEM_SENTENCES[problem], STAYS_FIXED_CAUSE_FIELD_BYTES)})
	} else if !sent {
		system.log_fact(.Info, Window_Stays_Fixed{cause = value_kinds.text_field("the command ring of the window is full", STAYS_FIXED_CAUSE_FIELD_BYTES)})
	}
	// The job reads the grants; the window writes them before the first
	// ask, and never again.
	service.image_handle, service.image_size = ctx.handles[system.GRANT_IMAGE], ctx.values[system.GRANT_VALUE_IMAGE_SIZE]
	service.root_handle = ctx.handles[system.GRANT_ROOT]
	if interface.background_work_start(&work) == .Succeeded {
		worker_started = true
	} else {
		note_set("the worker thread of the window did not start: this window calls no service")
		system.log_fact(.Info, Worker_Not_Started{})
	}
	for {
		now := system.time()
		job_take()
		job_ask(now)
		frame_build(&window, now)
		// The loop wakes for an event of the window, the end of a job, the
		// next read again, and the time when a job that runs shows as a
		// wait.
		wake := loop_wake(now, worker_started, interface.background_work_busy(&work), job_asked_at, next_read)
		wait: system.Wait
		display.wait_events(&wait, &window)
		ready := worker_started && interface.background_work_wait(&wait, &work)
		system.wait_end(&wait, ready ? now : wake)
		interface.window_events(&window_memory.drawing, &window)
	}
}
