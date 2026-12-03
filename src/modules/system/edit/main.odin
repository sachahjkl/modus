// The editor of a text: a text object of its private store, or of any
// granted store opened with `edit(store, name)`, in a window, with the
// keys that most principals know from other systems and no modes
// (src/md/features/editor.md).
//
// The text has no save action. The editor commits a group of changes when
// the group ends: after a space, a tab or a line end, before a change of
// another kind (a deletion after typed characters), when the caret moves
// to another line, after a cut or a paste, and before an undo, a redo or
// a search. Each commit is a version of the object, so Ctrl+Z restores
// the version before the one shown, also after a restart; Ctrl+Y goes
// forward again along the restores that Ctrl+Z made. A stop of the
// process loses only the group in progress.
//
// **What it is for.** It edits the text that a principal writes in modus,
// and shows that undo needs no code of its own to keep the states: the
// store keeps each one.
//
// **Start**: `start("edit")` or `edit(store, name)` in the console. Keys:
// a character goes in at the caret, in place of the selection; the
// arrows, Home, End, Page Up and Page Down move the caret, Control with
// Left or Right moves by word, and Control with Home or End goes to the
// start or the end of the text; with Shift each of them selects; Ctrl+A
// selects all. Ctrl+H shows or hides the pane of the versions of the
// text. Backspace and Delete remove the selection or one character, and
// with Control one word. Enter keeps the indentation of the line; Tab over
// lines indents them and Shift+Tab outdents them; Ctrl+/ comments or
// uncomments them, Ctrl+D copies them, Alt+Up and Alt+Down move them.
// Escape ends the selection or closes the bar of the top band. Ctrl+C
// copies, Ctrl+X cuts, Ctrl+V pastes multi-line UTF-8 text through the
// compositor clipboard. Ctrl+F opens incremental search; Enter or F3 finds
// next, Shift+Enter or Shift+F3 finds previous, wrapping around the text;
// Alt+C keeps the case of the letters. Ctrl+R adds the replacement field:
// Enter replaces the active match, Ctrl+Enter each match. Ctrl+G goes to a
// line. Alt+Z wraps at words or at characters. Ctrl+Z is undo, Ctrl+Y or
// Ctrl+Shift+Z is redo. A press of the pointer places the caret, Shift
// with a press extends the selection, a double press selects a word, a
// triple press a line, a drag selects, and the wheel or the scroll bar
// scrolls. A drag of the divider resizes the pane of the versions.
//
// **Grants**, as the root service gives them:
//
// - **Store**: its private store, which holds the object "text" and its
//   versions.
//
// **What a reader sees**: a window that the principal resizes, laid out
// by the layout tree of modus:layout (src/md/features/box_layout.md). In
// the top band: the search field while search is open, and a state label
// that says whether the store keeps the text or a change waits for its
// commit.
// Under it the text in the font of the cells, a line that is longer than 80
// cells on more rows, the number of each line in a gutter at the left, the
// caret, the selection with its text in white on the chosen blue, and a
// scroll bar; with Ctrl+H, a pane of the versions at the right of a
// divider. At the bottom a status band: a problem of the store or of a key
// at the left, the line, the column and the bytes of the text at the
// right; then the action bar. The log has, at the start, one of:
//
// - `edit: a new store: an empty text`;
// - `edit: restored a text of N bytes, L lines` (with the count of the
//   invalid sequences that it replaced, when there are some);
// - `edit: no store: the text is not kept`;
// - `edit: the text in the store is damaged: ...`.
//
// Then `edit: undo: the text has N bytes, the caret at byte C, ...` and the
// same for redo, and `edit: the selection has N bytes, from byte A to byte
// B, over L lines` after a selection with Shift or the pointer.
package edit

import "modus:contract/enum_word"
import "modus:contract/errors"
import "modus:contract/fixed_addresses"
import "modus:contract/root_ring"
import "modus:contract/storage_status"
import store_contract "modus:contract/store"
import "modus:contract/text_encoding"
import "modus:contract/value_kinds"
import "modus:text_model"
import "modus:display"
import "modus:graphics"
import "modus:interface"
import "modus:line_editor"
import box_layout "modus:layout"
import "modus:storage"
import "modus:system"

// The window is built with the interface package (docs/INTERFACE.md).
window_memory: interface.Window_Memory(1024, 16384)

OBJECT_NAME :: "text" // The object of the private store that the editor edits.

// The padding of the pane of the text, on each side.
EDITOR_PADDING :: 8
// The line numbers end one cell before the text: 7 digits hold the
// lines of a text that the budget of the editor holds.
GUTTER_COLUMNS :: 8
GUTTER_WIDTH :: GUTTER_COLUMNS * graphics.CELL_WIDTH
// The cells of a display row: the rows keep this width whatever the width
// of the window (src/md/features/editor.md, "The refused forms").
ROW_COLUMNS :: 80
// One cell more than a row: the caret after a full row stays inside the
// pane.
TEXT_WIDTH :: (ROW_COLUMNS + 1) * graphics.CELL_WIDTH
// The pane of the text with no cut row: its padding, the gutter, a row of
// 80 cells and the scroll bar. The split pane keeps it this wide while the
// window has room for the pane of the versions too.
EDITOR_LEAST_WIDTH :: EDITOR_PADDING + GUTTER_WIDTH + TEXT_WIDTH + interface.SCROLL_BAR_THICKNESS
// The bands of the window: the top band, the status band and the action
// bar.
TOP_BAND_HEIGHT :: 32
STATUS_HEIGHT :: 24
STATE_LABEL_HEIGHT :: 20
SEARCH_BAR_HEIGHT :: 24
// The divider between the text and the versions, and the least width of
// the pane of the versions: the word "generation", a number and its bytes.
DIVIDER_THICKNESS :: 6
VERSIONS_LEAST_WIDTH :: 176
// The part of the workspace that the text takes when the pane of the
// versions first opens, in parts of 10 000.
VERSIONS_SPLIT_RATIO_START :: 7_000
VERSION_ROW_HEIGHT :: graphics.CELL_HEIGHT + 4
// Literals, so the tool reads the window of the budget; the assertions
// keep them the sizes of the layout. The window opens at WIDTH by HEIGHT,
// and the principal resizes it from LEAST_HEIGHT up to LARGEST_WIDTH by
// LARGEST_HEIGHT; it is never narrower than a row of the text, so no row is
// cut (src/md/features/window_resize.md).
WIDTH :: 752
#assert(WIDTH >= EDITOR_LEAST_WIDTH)
HEIGHT :: 560
LEAST_HEIGHT :: 320
#assert(LEAST_HEIGHT >= TOP_BAND_HEIGHT + 4 * graphics.CELL_HEIGHT + STATUS_HEIGHT + interface.ACTION_BAR_ROW_HEIGHT)
LARGEST_WIDTH :: 1280
LARGEST_HEIGHT :: 960
// The tool counts the module, its load, its stacks and its window at the largest scale.
MODULE_BUDGET :: system.Stated_Budget{window_width = LARGEST_WIDTH, window_height = LARGEST_HEIGHT, window_least_width = WIDTH, window_least_height = LEAST_HEIGHT}
CARET_WIDTH :: 2
// The bytes of one display row as the frame draws it: each cell is one
// character of at most 4 bytes, or a space of a tab.
ROW_BUFFER_SIZE :: 4 * ROW_COLUMNS
// The versions that one undo lists. An object with more is refused by the
// undo, with one line of the log: the list of the store gives the oldest
// first.
VERSION_ROWS_CAPACITY :: 1024

// The problem that the status line shows.
Window_Problem :: enum u8 {
	None               = 0,
	No_Store           = 1, // No store, or the text cannot be read: nothing is kept.
	Damaged            = 2, // The object is damaged: the next change writes a new text.
	Too_Long           = 3, // The budget of the editor cannot hold the object: nothing is kept.
	Not_Kept           = 4, // The store refused a commit: the changes after it are not kept.
	Full               = 5, // The budget of the editor holds no more bytes: a key or paste that adds one is refused.
	Selection_Too_Long = 6, // The budget of the editor cannot hold a copy of the selection: copy or cut is refused.
	Invalid_Target     = 7, // The target store or object path is invalid: nothing is kept.
	No_Such_Line       = 8, // The field of Ctrl+G names no line of the text: the caret did not move.
}

// The text of each problem. Each fits on one line of the status.
@(rodata)
window_problem_texts := [Window_Problem]string {
	.None               = "",
	.No_Store           = "No store: the text is not kept.",
	.Damaged            = "The text in the store is damaged: the next change writes a new text.",
	.Too_Long           = "The text in the store is larger than the memory of the editor: nothing is kept.",
	.Not_Kept           = "The store refused the text: the changes are not kept.",
	.Full               = "The memory of the editor is full: a key that adds a byte is refused.",
	.Selection_Too_Long = "The memory of the editor cannot hold a copy of the selection.",
	.Invalid_Target     = "The target object path is refused: nothing is kept.",
	.No_Such_Line       = "The caret did not move: the text has no line of that number.",
}

// The keys of the window, in its action bar (docs/INTERFACE.md, "4.4 The
// action bar"). A procedure, not a global array: an item is made by a
// call, and a freestanding process runs no call before its entry.
bar_items :: proc "contextless" () -> (items: [8]interface.Action_Bar_Item, count: int) {
	// A field of the top band shows the keys of that field: the keys of the
	// text do not reach the text while the field has them.
	switch field_focus {
	case .Text:
	case .Find:
		items[0] = interface.action_bar_item("Next", 4, "Enter")
		items[1] = interface.action_bar_item("Previous", 3, "Shift", "Enter")
		items[2] = interface.action_bar_item("Match case", 2, "Alt", "C")
		items[3] = interface.action_bar_item("Close", 1, "Esc")
		return items, 4
	case .Replace:
		items[0] = interface.action_bar_item("Replace", 4, "Enter")
		items[1] = interface.action_bar_item("Replace all", 3, "Ctrl", "Enter")
		items[2] = interface.action_bar_item("Match case", 2, "Alt", "C")
		items[3] = interface.action_bar_item("Close", 1, "Esc")
		return items, 4
	case .Line_Number:
		items[0] = interface.action_bar_item("Go", 2, "Enter")
		items[1] = interface.action_bar_item("Close", 1, "Esc")
		return items, 2
	}
	items[0] = interface.action_bar_item("Find", 6, "Ctrl", "F")
	items[1] = interface.action_bar_item("Replace", 5, "Ctrl", "R")
	items[2] = interface.action_bar_item("Go to line", 4, "Ctrl", "G")
	count = 3
	if syntax_language == .Lex {
		items[count] = interface.action_bar_item("Format", 3, "Ctrl", "Shift", "F")
		count += 1
	}
	items[count] = interface.action_bar_item("Undo", 2, "Ctrl", "Z")
	items[count + 1] = interface.action_bar_item("Redo", 1, "Ctrl", "Y")
	items[count + 2] = interface.action_bar_item("Versions", 0, "Ctrl", "H")
	count += 3
	return
}
bar: interface.Action_Bar_State

// Closed set of actions in the editor right-click menu and Ctrl+K palette.
Edit_Menu_Action :: enum u32 {
	None            = 0,
	Select_All      = 1,
	Find            = 2,
	Undo            = 3,
	Redo            = 4,
	Toggle_Versions = 5,
	Format_Lex      = 6,
	Go_Start        = 7,
	Go_End          = 8,
	Open_Palette    = 9,
	Replace         = 10,
	Go_To_Line      = 11,
	Duplicate_Lines = 12,
	Move_Lines_Up   = 13,
	Move_Lines_Down = 14,
	Toggle_Comment  = 15,
	Toggle_Wrap     = 16,
}

edit_ctx_menu: interface.Context_Menu_State
edit_palette: interface.Command_Palette_State

edit_ctx_menu_open :: proc "contextless" (x, y, w, h: int) {
	interface.command_palette_close(&edit_palette)
	items: [14]interface.Context_Menu_Item
	n := 0
	items[n] = {id = u32(Edit_Menu_Action.Select_All), label = "Select all", shortcut = "Ctrl+A"}; n += 1
	items[n] = {id = u32(Edit_Menu_Action.Find), label = "Find", shortcut = "Ctrl+F"}; n += 1
	items[n] = {id = u32(Edit_Menu_Action.Replace), label = "Replace", shortcut = "Ctrl+R"}; n += 1
	items[n] = {id = u32(Edit_Menu_Action.Go_To_Line), label = "Go to line", shortcut = "Ctrl+G"}; n += 1
	if line_comment_prefix() != "" {
		items[n] = {id = u32(Edit_Menu_Action.Toggle_Comment), label = "Comment lines", shortcut = "Ctrl+/", separator_before = true}; n += 1
	}
	items[n] = {id = u32(Edit_Menu_Action.Duplicate_Lines), label = "Duplicate lines", shortcut = "Ctrl+D", separator_before = line_comment_prefix() == ""}; n += 1
	items[n] = {id = u32(Edit_Menu_Action.Move_Lines_Up), label = "Move lines up", shortcut = "Alt+Up"}; n += 1
	items[n] = {id = u32(Edit_Menu_Action.Move_Lines_Down), label = "Move lines down", shortcut = "Alt+Down"}; n += 1
	items[n] = {id = u32(Edit_Menu_Action.Undo), label = "Undo", shortcut = "Ctrl+Z", separator_before = true}; n += 1
	items[n] = {id = u32(Edit_Menu_Action.Redo), label = "Redo", shortcut = "Ctrl+Y"}; n += 1
	items[n] = {id = u32(Edit_Menu_Action.Toggle_Versions), label = versions_shown ? "Hide versions" : "Show versions", shortcut = "Ctrl+H", separator_before = true}; n += 1
	items[n] = {id = u32(Edit_Menu_Action.Toggle_Wrap), label = row_wrap == .Character ? "Wrap at words" : "Wrap at characters", shortcut = "Alt+Z"}; n += 1
	if syntax_language == .Lex {
		items[n] = {id = u32(Edit_Menu_Action.Format_Lex), label = "Format Lex", shortcut = "Ctrl+Shift+F"}; n += 1
	}
	items[n] = {id = u32(Edit_Menu_Action.Open_Palette), label = "Command palette", shortcut = "Ctrl+K", separator_before = true}; n += 1
	interface.context_menu_open_compact(&edit_ctx_menu, x, y, w, h, items[:n], "Edit")
}

edit_palette_open :: proc "contextless" (h: int) {
	interface.context_menu_close(&edit_ctx_menu)
	items: [16]interface.Command_Palette_Item
	n := 0
	items[n] = {id = u32(Edit_Menu_Action.Find), label = "Find in document", category = "Search", shortcut = "Ctrl+F"}; n += 1
	items[n] = {id = u32(Edit_Menu_Action.Replace), label = "Replace in document", category = "Search", shortcut = "Ctrl+R"}; n += 1
	items[n] = {id = u32(Edit_Menu_Action.Go_To_Line), label = "Go to line", category = "Navigate", shortcut = "Ctrl+G"}; n += 1
	if line_comment_prefix() != "" {
		items[n] = {id = u32(Edit_Menu_Action.Toggle_Comment), label = "Comment or uncomment lines", category = "Edit", shortcut = "Ctrl+/"}; n += 1
	}
	items[n] = {id = u32(Edit_Menu_Action.Duplicate_Lines), label = "Duplicate lines", category = "Edit", shortcut = "Ctrl+D"}; n += 1
	items[n] = {id = u32(Edit_Menu_Action.Move_Lines_Up), label = "Move lines up", category = "Edit", shortcut = "Alt+Up"}; n += 1
	items[n] = {id = u32(Edit_Menu_Action.Move_Lines_Down), label = "Move lines down", category = "Edit", shortcut = "Alt+Down"}; n += 1
	items[n] = {id = u32(Edit_Menu_Action.Toggle_Wrap), label = row_wrap == .Character ? "Wrap long lines at words" : "Wrap long lines at characters", category = "View", shortcut = "Alt+Z"}; n += 1
	items[n] = {id = u32(Edit_Menu_Action.Select_All), label = "Select all text", category = "Edit", shortcut = "Ctrl+A"}; n += 1
	items[n] = {id = u32(Edit_Menu_Action.Undo), label = "Undo change", category = "History", shortcut = "Ctrl+Z"}; n += 1
	items[n] = {id = u32(Edit_Menu_Action.Redo), label = "Redo change", category = "History", shortcut = "Ctrl+Y"}; n += 1
	items[n] = {id = u32(Edit_Menu_Action.Toggle_Versions), label = versions_shown ? "Hide versions pane" : "Show versions pane", category = "History", shortcut = "Ctrl+H"}; n += 1
	if syntax_language == .Lex {
		items[n] = {id = u32(Edit_Menu_Action.Format_Lex), label = "Format Lex document", category = "Format", shortcut = "Ctrl+Shift+F"}; n += 1
	}
	items[n] = {id = u32(Edit_Menu_Action.Go_Start), label = "Go to start of document", category = "Navigate", shortcut = "Ctrl+Home"}; n += 1
	items[n] = {id = u32(Edit_Menu_Action.Go_End), label = "Go to end of document", category = "Navigate", shortcut = "Ctrl+End"}; n += 1
	interface.command_palette_open(&edit_palette, "Editor commands", items[:n], h)
}

edit_menu_action_run :: proc "contextless" (action_word: u32, h: int) {
	action, ok := enum_word.member_of_word(Edit_Menu_Action, u64(action_word))
	if !ok {
		return
	}
	switch action {
	case .None:
	case .Select_All:
		key_run({character = 'a', modifiers = display.MODIFIER_CONTROL})
	case .Find:
		key_run({character = 'f', modifiers = display.MODIFIER_CONTROL})
	case .Undo:
		key_run({character = 'z', modifiers = display.MODIFIER_CONTROL})
	case .Redo:
		key_run({character = 'y', modifiers = display.MODIFIER_CONTROL})
	case .Toggle_Versions:
		key_run({character = 'h', modifiers = display.MODIFIER_CONTROL})
	case .Format_Lex:
		key_run({character = 'F', modifiers = display.MODIFIER_CONTROL | display.MODIFIER_SHIFT})
	case .Go_Start:
		key_run({code = display.KEY_HOME, modifiers = display.MODIFIER_CONTROL})
	case .Go_End:
		key_run({code = display.KEY_END, modifiers = display.MODIFIER_CONTROL})
	case .Open_Palette:
		edit_palette_open(h)
	case .Replace:
		key_run({character = 'r', modifiers = display.MODIFIER_CONTROL})
	case .Go_To_Line:
		key_run({character = 'g', modifiers = display.MODIFIER_CONTROL})
	case .Duplicate_Lines:
		key_run({character = 'd', modifiers = display.MODIFIER_CONTROL})
	case .Move_Lines_Up:
		key_run({code = display.KEY_UP, modifiers = display.MODIFIER_ALT})
	case .Move_Lines_Down:
		key_run({code = display.KEY_DOWN, modifiers = display.MODIFIER_ALT})
	case .Toggle_Comment:
		key_run({character = '/', modifiers = display.MODIFIER_CONTROL})
	case .Toggle_Wrap:
		key_run({character = 'z', modifiers = display.MODIFIER_ALT})
	}
}

text: text_model.Text
layout: text_model.Layout // Computed after each change of the text, never in a frame.
// Counts the layouts, so a value that a layout makes old (the column of the
// caret in the status band) is computed again only after a new one.
layout_serial: u64
row_wrap: text_model.Wrap // Where a long line goes on the next row: Alt+Z chooses.

// The field of the top band that takes the keys.
Field_Focus :: enum u8 {
	Text        = 0, // No field: the keys go to the text.
	Find        = 1, // The search field.
	Replace     = 2, // The replacement field, beside the search field.
	Line_Number = 3, // The field of Ctrl+G.
}
field_focus: Field_Focus
// Ctrl+R showed the replacement field beside the search field; it stays
// while the search bar is open.
replace_shown: bool
replacement: line_editor.Line
line_number: line_editor.Line
// The modifiers of the last key event: a press of the pointer carries
// none, and Shift with a press extends the selection.
modifiers_held: u32
// The presses of the pointer in a row at one place, 1 to 3, with the time
// and the place of the last one: a double press selects a word, a triple
// press a line.
press_count: int
press_time: u64
press_x, press_y: int
// The column of the caret in its line, for the status band: computed when
// the caret or the layout changes, never in each frame.
status_column: int
status_caret := -1
status_layout_serial: u64
syntax: text_model.Syntax_States // Precomputed per-row carry state, never in a frame.
syntax_language: text_model.Syntax_Language
walk: text_model.Version_Walk
search: text_model.Search
waiting_kind: text_model.Change_Kind // The kind of the changes that wait for a commit.
top_row: int // The first display row in the window.
// The display rows that the pane of the text shows, from the layout of the
// last frame: Page Up and Page Down move by it.
visible_rows := 1
// The places of the last frame that the pointer events read between two
// frames: the input acts on what the principal saw.
text_left, text_top: int
editor_view: interface.Area // The gutter and the text: a press here places the caret.

// The layout tree of each frame and the state of its boxes across frames.
// They are large: they live in the memory of the module, never on the
// stack (src/md/features/box_layout.md, "Constraints").
box_tree: box_layout.Box_Tree
box_states: box_layout.Box_States
tokens: box_layout.Element_Tokens // The tokens of the frame in progress.

// The pane of the versions: the rows that the last list gave, newest last,
// and whether a commit or a restore made them old.
versions_shown: bool
versions_stale: bool
version_count: int

client: storage.Client
keeping: bool // The store takes the changes.
problem_shown: Window_Problem

target_place: storage.Place = storage.ROOT
target_object_bytes: [store_contract.ENTRY_NAME_CAPACITY]u8
target_object_length: int
target_path_bytes: [root_ring.EDIT_TARGET_PATH_LIMIT]u8
target_path_length: int
target_title_bytes: [31]u8
target_title_length: int
target_has_custom: bool
target_invalid: bool

pointer_buttons_before: u32
pointer_dragging: bool // The left button went down in the text, and is still down.

// The arenas of the text (src/md/features/memory_without_a_bound.md):
// each holds one buffer that grows in place, paid by the budget of this
// process, so a text has the size that the budget holds, not a size of
// the source. A reservation costs its frame list only; the budget refuses
// a commit past it, and the editor says that the text is full.
TEXT_RESERVE_PAGES :: 4096 // The bytes of the text: 16 MiB.
ROWS_RESERVE_PAGES :: 4096 // The display rows: 2 Mi rows of 8 bytes.
SYNTAX_RESERVE_PAGES :: 512 // Per-row syntax carry bytes: 2 Mi rows of 1 byte.
MATCHES_RESERVE_PAGES :: 2048 // The places of the matches of a search: 2 Mi.
// A text from the store, its clean copy, a selection to copy and a paste.
TRANSFER_RESERVE_PAGES :: 8192

text_arena: system.Arena
rows_arena: system.Arena
syntax_arena: system.Arena
matches_arena: system.Arena
transfer_arena: system.Arena
version_rows: [VERSION_ROWS_CAPACITY]storage.Version
version_generations: [VERSION_ROWS_CAPACITY]i64

// arenas_start reserves the arenas and gives them to the text model. A
// reservation that the budget refuses leaves its zero arena, which refuses
// each growth: the text then keeps the buffers inside the model.
arenas_start :: proc "contextless" () {
	text_arena, _ = system.arena_create(TEXT_RESERVE_PAGES)
	rows_arena, _ = system.arena_create(ROWS_RESERVE_PAGES)
	syntax_arena, _ = system.arena_create(SYNTAX_RESERVE_PAGES)
	matches_arena, _ = system.arena_create(MATCHES_RESERVE_PAGES)
	transfer_arena, _ = system.arena_create(TRANSFER_RESERVE_PAGES)
	text_model.text_init_buffer(&text, nil, system.arena_grow, &text_arena)
	text_model.layout_init_buffer(&layout, nil, system.arena_grow, &rows_arena)
	text_model.syntax_init_buffer(&syntax, nil, system.arena_grow, &syntax_arena)
	text_model.search_init_buffer(&search, nil, system.arena_grow, &matches_arena)
}

// transfer_bytes gives count bytes of the transfer arena after its first
// `after` bytes, which stay. nil: the budget cannot pay them.
transfer_bytes :: proc "contextless" (after, count: int) -> []u8 {
	whole, status := system.arena_extend_to(&transfer_arena, u64(after + count))
	if status != .Succeeded {
		return nil
	}
	return whole[after:][:count]
}

// transfer_room is the room of a whole read: the transfer arena from its
// start.
transfer_room :: proc "contextless" (data: rawptr, minimum: int) -> (room: []u8, ok: bool) {
	system.arena_reset(&transfer_arena)
	room = transfer_bytes(0, minimum)
	return room, room != nil || minimum == 0
}

// object_read reads the whole object in the transfer arena, in pieces
// (storage.read_whole): a call region holds 64 KiB, a text more.
object_read :: proc "contextless" (error: ^errors.Error_Record) -> (bytes: []u8, outcome: storage.Whole_Read, status: storage_status.Status) {
	return storage.read_whole(&client, target_place, target_object_name(), transfer_room, nil, error)
}

// object_write writes the whole text in one commit (storage.write_whole).
object_write :: proc "contextless" (bytes: []u8, error: ^errors.Error_Record) -> (generation: i64, status: storage_status.Status) {
	return storage.write_whole(&client, target_place, target_object_name(), bytes, error)
}

// text_take_clean makes the text the bytes read, cleaned: each invalid
// sequence becomes the replacement character. ok false: the budget cannot
// hold the clean copy or the text, and the text did not change.
text_take_clean :: proc "contextless" (bytes: []u8) -> (count: int, replaced: int, ok: bool) {
	clean := transfer_bytes(len(bytes), text_model.text_clean_length(bytes))
	if clean == nil && len(bytes) > 0 {
		return 0, 0, false
	}
	problem: text_model.Edit_Problem
	count, replaced, problem = text_model.text_clean(bytes, clean)
	if problem != .None || text_model.text_replace_whole(&text, clean[:count]) != .None {
		return 0, 0, false
	}
	return count, replaced, true
}

target_object_name :: proc "contextless" () -> string {
	return string(target_object_bytes[:target_object_length])
}

// target_read reads an optional Edit_Target page mapped by the root
// service for edit(store, name), and returns the window title.
target_read :: proc "contextless" (ctx: ^system.Context) -> string {
	if .Edit_Target_Page not_in fixed_addresses.ranges_mapped(&ctx.values) {
		copy(target_object_bytes[:], OBJECT_NAME)
		target_object_length = len(OBJECT_NAME)
		return "edit"
	}
	page := (^root_ring.Edit_Target)(uintptr(fixed_addresses.EDIT_TARGET_PAGE_ADDRESS))
	_, path, ok := root_ring.edit_target_read(page)
	if !ok {
		target_invalid = true
		return "edit"
	}
	copy(target_path_bytes[:len(path)], path)
	target_path_length = len(path)
	target_has_custom = true
	syntax_language = text_model.syntax_language_of_path(path)
	writer := system.Writer{buffer = target_title_bytes[:]}
	system.write_part(&writer, "edit: ")
	room := len(target_title_bytes) - writer.count
	shown := path
	if len(shown) > room {
		shown = shown[:text_encoding.complete_characters(transmute([]u8)shown[:room])]
	}
	system.write_part(&writer, shown)
	target_title_length = writer.count
	return string(target_title_bytes[:target_title_length])
}

// store_open reads the text of the last run. A store that cannot give it
// whole is never written: the editor starts empty and keeps nothing, so
// a text that it could not read is not lost.
store_open :: proc "contextless" (ctx: ^system.Context) {
	if target_invalid {
		problem_shown = .Invalid_Target
		system.log_fact(.Info, Target_Invalid{})
		return
	}
	opened: bool
	if client, opened = storage.open(ctx); !opened {
		problem_shown = .No_Store
		system.log_fact(.Info, No_Store{})
		return
	}
	error: errors.Error_Record
	target_place = storage.ROOT
	if target_has_custom {
		path := string(target_path_bytes[:target_path_length])
		cursor := 0
		for {
			segment, next, is_last := root_ring.edit_path_next_segment(path, cursor)
			if is_last {
				copy(target_object_bytes[:len(segment)], segment)
				target_object_length = len(segment)
				break
			}
			next_place, open_status := storage.open_tree(&client, target_place, segment, &error)
			if open_status != .Ok {
				if target_place != storage.ROOT {
					_ = storage.close_tree(&client, target_place)
					target_place = storage.ROOT
				}
				problem_shown = .No_Store
				log_storage_failure(.Read_Text, open_status, &error)
				return
			}
			if target_place != storage.ROOT {
				_ = storage.close_tree(&client, target_place)
			}
			target_place = next_place
			cursor = next
		}
	}
	bytes, outcome, read_status := object_read(&error)
	switch {
	case read_status == .Damaged:
		// The versions of the object are still in the store: a change
		// writes a new text, and the damaged one stays a version.
		keeping, problem_shown = true, .Damaged
		system.log_fact(.Info, Stored_Text_Damaged{})
	case read_status != .Ok:
		problem_shown = .No_Store
		log_storage_failure(.Read_Text, read_status, &error)
	case outcome == .Absent:
		keeping = true
		system.log_fact(.Info, New_Store{})
	case outcome == .Too_Long:
		problem_shown = .Too_Long
		system.log_fact(.Info, Stored_Text_Too_Long{length = value_kinds.Size_In_Bytes(len(bytes))})
	case:
		count, replaced, taken := text_take_clean(bytes)
		system.arena_reset(&transfer_arena)
		if !taken {
			problem_shown = .Too_Long
			system.log_fact(.Info, Cleaned_Text_Too_Long{length = value_kinds.Size_In_Bytes(len(bytes))})
			return
		}
		text_model.selection_set(&text, 0, 0)
		keeping = true
		text_model.layout_compute(&layout, &text, ROW_COLUMNS, row_wrap)
		if replaced > 0 {
			system.log_fact(.Info, Text_Restored_With_Replacements{length = value_kinds.Size_In_Bytes(count), lines = u64(layout.line_count), replaced = u64(replaced)})
		} else {
			system.log_fact(.Info, Text_Restored{length = value_kinds.Size_In_Bytes(count), lines = u64(layout.line_count)})
		}
	}
}

// log_storage_failure writes one fact of a call of the storage service that
// failed: its error record, or that the service gave no answer.
log_storage_failure :: proc "contextless" (step: Storage_Step, call_status: storage_status.Status, error: ^errors.Error_Record) {
	if call_status == .Failed {
		fields := errors.error_record_fact_fields(error^)
		switch step {
		case .Read_Text:
			system.log_fact(.Info, Text_Read_Refused(fields))
		case .Write_Text:
			system.log_fact(.Info, Text_Write_Refused(fields))
		case .List_Versions:
			system.log_fact(.Info, Versions_List_Refused(fields))
		case .Read_Version:
			system.log_fact(.Info, Version_Read_Refused(fields))
		case .Restore_Version:
			system.log_fact(.Info, Version_Restore_Refused(fields))
		}
		return
	}
	switch step {
	case .Read_Text:
		system.log_fact(.Info, Text_Read_Unanswered{})
	case .Write_Text:
		system.log_fact(.Info, Text_Write_Unanswered{})
	case .List_Versions:
		system.log_fact(.Info, Versions_List_Unanswered{})
	case .Read_Version:
		system.log_fact(.Info, Version_Read_Unanswered{})
	case .Restore_Version:
		system.log_fact(.Info, Version_Restore_Unanswered{})
	}
}

// group_commit writes the text in one commit, when changes wait for one.
// A refusal of the store ends the keeping: each later commit would be
// refused too, and the status says that the changes are not kept.
group_commit :: proc "contextless" () {
	if waiting_kind == .None {
		return
	}
	waiting_kind = .None
	if !keeping {
		return
	}
	error: errors.Error_Record
	generation, write_status := object_write(text_model.text_bytes(&text), &error)
	if write_status != .Ok || generation < 0 {
		keeping, problem_shown = false, .Not_Kept
		log_storage_failure(.Write_Text, write_status, &error)
		return
	}
	versions_stale = true
	// One line for each group of changes: a reader of the object, a build,
	// knows from it that the store holds the text.
	system.log_fact(.Info, Text_Kept{length = value_kinds.Size_In_Bytes(len(text_model.text_bytes(&text))), generation = u64(generation)})
}

// line_of_caret gives the line that holds the caret.
line_of_caret :: proc "contextless" () -> i32 {
	return layout.rows[text_model.row_of(&layout, text.caret)].line
}

// scroll_to_caret moves the window over the rows so that the row of the
// caret is in it, and keeps the first row inside the text.
scroll_to_caret :: proc "contextless" () {
	row := text_model.row_of(&layout, text.caret)
	if row < top_row {
		top_row = row
	}
	if row >= top_row + visible_rows {
		top_row = row - visible_rows + 1
	}
	top_row = clamp(top_row, 0, max(layout.row_count - visible_rows, 0))
}

// layout_refresh computes the rows and per-row syntax carry of the text after it changed.
layout_refresh :: proc "contextless" () {
	text_model.layout_compute(&layout, &text, ROW_COLUMNS, row_wrap)
	layout_serial += 1
	text_model.syntax_compute(&syntax, &layout, &text, syntax_language)
	scroll_to_caret()
}

// change_begin commits the group in progress when a change of another
// kind comes.
change_begin :: proc "contextless" (kind: text_model.Change_Kind) {
	if text_model.group_ends_before(waiting_kind, kind) {
		group_commit()
	}
}

// change_end records a change that the text took: it waits for its
// commit, and the next undo goes back from the current version.
change_end :: proc "contextless" (kind: text_model.Change_Kind) {
	waiting_kind = kind
	text_model.walk_changed(&walk)
	if problem_shown == .Full || problem_shown == .Selection_Too_Long {
		problem_shown = .None
	}
	layout_refresh()
	if search.query_count > 0 {
		text_model.search_recompute(&search, &text, text.caret, false)
	}
}

insert_typed :: proc "contextless" (character: rune) {
	change_begin(.Insert)
	switch text_model.text_insert_character_with_indent(&text, character, indentation()) {
	case .None:
	case .Too_Long:
		problem_shown = .Full
		return
	case .Empty, .Not_Text:
		// A key with no character of a text: a control key that the
		// editor has no action for.
		return
	}
	change_end(.Insert)
	if text_model.character_ends_group(character) {
		group_commit()
	}
}

delete_key :: proc "contextless" (after: bool) {
	change_begin(.Delete)
	removed: bool
	if after {
		removed = text_model.text_delete_after(&text)
	} else {
		removed = text_model.text_delete_before(&text)
	}
	if removed {
		change_end(.Delete)
	}
}

// delete_word is Ctrl+Backspace and Ctrl+Delete: a deletion, as Backspace.
delete_word :: proc "contextless" (after: bool) {
	change_begin(.Delete)
	removed: bool
	if after {
		removed = text_model.text_delete_word_after(&text)
	} else {
		removed = text_model.text_delete_word_before(&text)
	}
	if removed {
		change_end(.Delete)
	}
}

// indentation gives the rule of the indentation of the document: two
// spaces in Lex, its canonical form, a tab elsewhere; in a source, a line
// end after an open bracket adds one unit.
indentation :: proc "contextless" () -> text_model.Indentation {
	switch syntax_language {
	case .Plain:
		return {unit = .Tab}
	case .Lex:
		return {unit = .Two_Spaces, after_open_bracket = true}
	case .C, .Odin:
		return {unit = .Tab, after_open_bracket = true}
	}
	return {unit = .Tab}
}

// line_comment_prefix gives the prefix of a line comment of the document,
// or "" for a text with no comments.
line_comment_prefix :: proc "contextless" () -> string {
	switch syntax_language {
	case .Plain:
		return ""
	case .C, .Lex, .Odin:
		return "//"
	}
	return ""
}

// insert_problem_show says what a refused insert means for the principal:
// only a text that cannot grow has a sentence.
insert_problem_show :: proc "contextless" (problem: text_model.Edit_Problem) {
	switch problem {
	case .Too_Long:
		problem_shown = .Full
	case .None, .Empty, .Not_Text:
	}
}

// line_end_typed is Enter: a line end with the indentation of the line. It
// ends the group, as a typed line end does.
line_end_typed :: proc "contextless" () {
	change_begin(.Insert)
	problem := text_model.text_insert_line_end_with_indent(&text, indentation())
	if problem != .None {
		insert_problem_show(problem)
		return
	}
	change_end(.Insert)
	group_commit()
}

// tab_typed is Tab: over a selection of lines it indents them; else one
// unit in place of the selection, which ends the group as a typed tab does.
tab_typed :: proc "contextless" () {
	if text_model.selection_spans_lines(&text) {
		lines_command(.Indent)
		return
	}
	change_begin(.Insert)
	problem := text_model.text_insert_indent(&text, indentation().unit)
	if problem != .None {
		insert_problem_show(problem)
		return
	}
	change_end(.Insert)
	group_commit()
}

// The commands on the lines of the selection.
Lines_Command :: enum u8 {
	Indent         = 0,
	Outdent        = 1,
	Toggle_Comment = 2,
	Duplicate      = 3,
	Move_Up        = 4,
	Move_Down      = 5,
}

@(rodata)
lines_command_names := [Lines_Command]string {
	.Indent         = "indent",
	.Outdent        = "outdent",
	.Toggle_Comment = "comment",
	.Duplicate      = "duplicate",
	.Move_Up        = "move up",
	.Move_Down      = "move down",
}

// lines_command runs a command on the lines of the selection as a group
// of its own: the group in progress is committed before it, and the
// command after it, so Ctrl+Z restores the text before the command.
lines_command :: proc "contextless" (command: Lines_Command) {
	group_commit()
	problem := text_model.Edit_Problem.None
	changed := false
	switch command {
	case .Indent:
		problem = text_model.lines_indent(&text, indentation().unit)
		changed = problem == .None
	case .Outdent:
		changed = text_model.lines_outdent(&text, indentation().unit)
	case .Toggle_Comment:
		prefix := line_comment_prefix()
		if prefix == "" {
			return
		}
		problem = text_model.lines_toggle_comment(&text, prefix)
		changed = problem == .None
	case .Duplicate:
		problem = text_model.lines_duplicate(&text)
		changed = problem == .None
	case .Move_Up:
		changed = text_model.lines_move(&text, .Up)
	case .Move_Down:
		changed = text_model.lines_move(&text, .Down)
	}
	insert_problem_show(problem)
	if !changed {
		return
	}
	change_end(.Insert)
	group_commit()
	system.log_fact(.Info, Lines_Changed{command = value_kinds.text_field(lines_command_names[command], COMMAND_FIELD_BYTES), length = value_kinds.Size_In_Bytes(text_model.text_length(&text)), caret = u64(text.caret)})
}

// wrap_toggle is Alt+Z: the long lines go on the next rows at words, or
// at characters. The rows are computed again once, at the key.
wrap_toggle :: proc "contextless" () {
	row_wrap = row_wrap == .Character ? .Word : .Character
	layout_refresh()
}

// caret_column gives the column of the caret in its line for the status
// band, computed again only when the caret or the layout changed: its cost
// follows the line.
caret_column :: proc "contextless" () -> int {
	if text.caret != status_caret || layout_serial != status_layout_serial {
		status_column = text_model.column_in_line(&layout, &text, text.caret)
		status_caret, status_layout_serial = text.caret, layout_serial
	}
	return status_column
}

// move moves the caret. A move to another line ends the group.
move :: proc "contextless" (motion: text_model.Motion, extend: bool) {
	line_before := line_of_caret()
	text_model.caret_move(&text, &layout, motion, extend, visible_rows)
	if line_of_caret() != line_before {
		group_commit()
	}
	scroll_to_caret()
	if extend {
		selection_log()
	}
}

selection_log :: proc "contextless" () {
	first, last := text_model.selection(&text)
	if first == last {
		system.log_fact(.Info, Nothing_Selected{})
		return
	}
	first_line := layout.rows[text_model.row_of(&layout, first)].line
	last_line := layout.rows[text_model.row_of(&layout, last)].line
	system.log_fact(.Info, Selection_Made{selected = value_kinds.Size_In_Bytes(last - first), first = u64(first), last = u64(last), lines = u64(last_line - first_line + 1)})
}

// versions_list gives the generations of the versions of the text, the
// oldest first and the current one last.
versions_list :: proc "contextless" (action: string) -> (generations: []i64, ok: bool) {
	error: errors.Error_Record
	rows, total, list_status := storage.versions(&client, target_place, target_object_name(), version_rows[:], &error)
	if list_status != .Ok {
		log_storage_failure(.List_Versions, list_status, &error)
		return nil, false
	}
	if total > i64(len(rows)) {
		system.log_fact(.Info, Too_Many_Versions{versions = total, listed_versions = u64(VERSION_ROWS_CAPACITY), action = value_kinds.text_field(action, ACTION_FIELD_BYTES)})
		return nil, false
	}
	for row, index in rows {
		version_generations[index] = row.generation
	}
	return version_generations[:len(rows)], true
}

// version_restore makes a version the current text: the store makes it
// its current version in one commit, then the window reads it by ranges
// and shows it. A version can be larger than a call region, so the read
// comes after the restore. false: the store refused, and nothing changed;
// or the read after the restore failed, and the editor keeps nothing more,
// so it never writes over the version that the store made current.
version_restore :: proc "contextless" (generation: i64, action: string) -> bool {
	error: errors.Error_Record
	commit, restore_status := storage.restore(&client, target_place, target_object_name(), generation, &error)
	if restore_status != .Ok || commit < 0 {
		log_storage_failure(.Restore_Version, restore_status, &error)
		return false
	}
	bytes, outcome, read_status := object_read(&error)
	if outcome == .Refused || outcome == .Absent {
		keeping, problem_shown = false, .No_Store
		log_storage_failure(.Read_Version, read_status, &error)
		return false
	}
	count, replaced, taken := 0, 0, false
	if outcome == .Read {
		count, replaced, taken = text_take_clean(bytes)
	}
	system.arena_reset(&transfer_arena)
	if !taken {
		keeping, problem_shown = false, .Too_Long
		system.log_fact(.Info, Version_Too_Long{generation = generation, action = value_kinds.text_field(action, ACTION_FIELD_BYTES)})
		return false
	}
	layout_refresh()
	versions_stale = true
	if search.query_count > 0 {
		text_model.search_recompute(&search, &text, text.caret, false)
	}
	system.log_fact(.Info, Version_Restored{length = value_kinds.Size_In_Bytes(count), caret = u64(text.caret), generation = generation, action = value_kinds.text_field(action, ACTION_FIELD_BYTES), replaced_words = value_kinds.text_field(replaced > 0 ? REPLACED_WORDS : "", REPLACED_WORDS_FIELD_BYTES)})
	return true
}

undo :: proc "contextless" () {
	group_commit()
	if !keeping {
		system.log_fact(.Info, Undo_Without_Version{})
		return
	}
	generations, listed := versions_list("undo")
	if !listed {
		return
	}
	step, problem := text_model.walk_back(&walk, generations)
	if problem != .None {
		system.log_fact(.Info, Walk_Refused{action = value_kinds.text_field("undo", ACTION_FIELD_BYTES), walk_problem = value_kinds.text_field(text_model.walk_problem_texts[problem], WALK_PROBLEM_FIELD_BYTES)})
		return
	}
	if version_restore(step.to, "undo") {
		text_model.walk_went_back(&walk, step)
	}
}

redo :: proc "contextless" () {
	group_commit()
	step, problem := text_model.walk_forward(&walk)
	if problem != .None {
		system.log_fact(.Info, Walk_Refused{action = value_kinds.text_field("redo", ACTION_FIELD_BYTES), walk_problem = value_kinds.text_field(text_model.walk_problem_texts[problem], WALK_PROBLEM_FIELD_BYTES)})
		return
	}
	if !keeping {
		system.log_fact(.Info, Redo_Without_Version{})
		return
	}
	if version_restore(step.to, "redo") {
		text_model.walk_went_forward(&walk, step)
	}
}

// versions_toggle shows or hides the pane of the versions. Its rows are
// read before the next frame, not in it: a frame calls no service.
versions_toggle :: proc "contextless" () {
	versions_shown = !versions_shown
	versions_stale = versions_shown
}

// versions_refresh reads the versions of the text again for the pane, after
// a commit or a restore made the rows old. A text that is not kept has
// none.
versions_refresh :: proc "contextless" () {
	versions_stale = false
	version_count = 0
	if !keeping {
		return
	}
	if generations, listed := versions_list("list"); listed {
		version_count = len(generations)
	}
}

// find_open opens the search bar, with the replacement field when asked,
// and gives the keys to the search field: the query comes first, and Tab
// moves to the replacement. A bar that is open keeps its query.
find_open :: proc "contextless" (with_replace: bool) {
	if !search.active {
		group_commit()
		text_model.search_open(&search, &text)
		replace_shown = false
	}
	if with_replace {
		replace_shown = true
	}
	field_focus = .Find
}

// line_number_open opens the field of Ctrl+G in place of the search bar.
line_number_open :: proc "contextless" () {
	bar_close()
	group_commit()
	line_editor.line_clear(&line_number)
	field_focus = .Line_Number
}

// bar_close closes the bar of the top band and gives the keys back to the
// text. The last query stays for F3 and Shift+F3.
bar_close :: proc "contextless" () {
	text_model.search_close(&search)
	replace_shown = false
	field_focus = .Text
	if problem_shown == .No_Such_Line {
		problem_shown = .None
	}
}

// line_field_key runs one key in a field of one line: the moves of the
// caret, Backspace, Delete and the characters. A field of digits takes no
// other character. false: the key changed nothing.
line_field_key :: proc "contextless" (line: ^line_editor.Line, press: interface.Key_Press, digits_only: bool) -> bool {
	key := line_editor.Edit_Key.None
	switch press.code {
	case display.KEY_LEFT:
		key = .Left
	case display.KEY_RIGHT:
		key = .Right
	case display.KEY_HOME:
		key = .Home
	case display.KEY_END:
		key = .End
	case display.KEY_BACKSPACE:
		key = .Backspace
	case display.KEY_DELETE:
		key = .Delete
	case:
		if press.character == 0 || press.modifiers & (display.MODIFIER_CONTROL | display.MODIFIER_ALT) != 0 {
			return false
		}
		if digits_only && (press.character < '0' || press.character > '9') {
			return false
		}
		key = .Character
	}
	return line_editor.line_key(line, key, press.character)
}

// find_field_key runs one key in the search field.
find_field_key :: proc "contextless" (press: interface.Key_Press) {
	shift := press.modifiers & display.MODIFIER_SHIFT != 0
	switch press.code {
	case display.KEY_ENTER, display.KEY_F3:
		moved := shift ? text_model.search_previous(&search, &text) : text_model.search_next(&search, &text)
		if moved {
			scroll_to_caret()
		}
	case display.KEY_BACKSPACE:
		if text_model.search_query_delete_before(&search, &text) {
			scroll_to_caret()
		}
	case display.KEY_DELETE:
		if text_model.search_query_delete_after(&search, &text) {
			scroll_to_caret()
		}
	case display.KEY_LEFT:
		text_model.search_query_move(&search, .Left)
	case display.KEY_RIGHT:
		text_model.search_query_move(&search, .Right)
	case display.KEY_HOME:
		text_model.search_query_move(&search, .Start)
	case display.KEY_END:
		text_model.search_query_move(&search, .End)
	case:
		if press.character != 0 && text_model.search_query_insert_character(&search, &text, press.character) == .None {
			scroll_to_caret()
		}
	}
}

// replace_run replaces the active match, or each match, as one group of
// changes of its own: Ctrl+Z restores the text before it.
replace_run :: proc "contextless" (each: bool) {
	group_commit()
	bytes := transmute([]u8)line_editor.line_text(&replacement)
	problem: text_model.Edit_Problem
	replaced := 0
	if each {
		replaced, _, problem = text_model.search_replace_all(&search, &text, bytes)
	} else {
		problem = text_model.search_replace_active(&search, &text, bytes)
	}
	if problem != .None {
		insert_problem_show(problem)
		return
	}
	change_end(.Insert)
	group_commit()
	if each {
		system.log_fact(.Info, Matches_Replaced{matches = u64(replaced), length = value_kinds.Size_In_Bytes(text_model.text_length(&text))})
	}
}

// line_number_go puts the caret at the start of the line that the field
// names, and closes the field. A number that names no line moves nothing,
// and the status band says why.
line_number_go :: proc "contextless" () {
	digits := line_editor.line_text(&line_number)
	if len(digits) == 0 {
		return
	}
	// The number stops growing past the lines of the text: a long run of
	// digits never overflows.
	number := 0
	for index in 0 ..< len(digits) {
		if digits[index] < '0' || digits[index] > '9' {
			problem_shown = .No_Such_Line
			return
		}
		number = number * 10 + int(digits[index] - '0')
		if number > layout.line_count {
			break
		}
	}
	place, found := text_model.place_of_line(&layout, number - 1)
	if !found {
		problem_shown = .No_Such_Line
		return
	}
	line_before := line_of_caret()
	text_model.selection_set(&text, place, place)
	if line_of_caret() != line_before {
		group_commit()
	}
	bar_close()
	scroll_to_caret()
	system.log_fact(.Info, Line_Reached{line = u64(number)})
}

// field_key_run runs one key while a field of the top band has the keys.
// taken false: the field has no use for the key, and it goes to the text
// (Ctrl+Z, Ctrl+D).
field_key_run :: proc "contextless" (press: interface.Key_Press) -> (taken: bool) {
	control := press.modifiers & display.MODIFIER_CONTROL != 0
	alt := press.modifiers & display.MODIFIER_ALT != 0
	searching := field_focus == .Find || field_focus == .Replace
	if alt && !control {
		if searching && (press.character == 'c' || press.character == 'C') {
			text_model.search_match_case_set(&search, &text, !search.match_case)
			scroll_to_caret()
			return true
		}
		return false
	}
	if control {
		switch press.character {
		case 'f', 'F':
			find_open(false)
			return true
		case 'r', 'R':
			find_open(true)
			return true
		case 'g', 'G':
			line_number_open()
			return true
		case 'a', 'A':
			// The fields have no selection: Ctrl+A selects nothing in them
			// and nothing in the text behind them.
			return true
		}
		if press.code == display.KEY_ENTER && field_focus == .Replace {
			replace_run(true)
			return true
		}
		return false
	}
	switch press.code {
	case display.KEY_ESCAPE:
		bar_close()
		return true
	case display.KEY_TAB:
		if replace_shown {
			field_focus = field_focus == .Find ? .Replace : .Find
		}
		return true
	}
	switch field_focus {
	case .Text:
		return false
	case .Find:
		find_field_key(press)
	case .Replace:
		switch press.code {
		case display.KEY_ENTER:
			replace_run(false)
		case display.KEY_F3:
			find_field_key(press)
		case:
			line_field_key(&replacement, press, false)
		}
	case .Line_Number:
		if press.code == display.KEY_ENTER {
			line_number_go()
		} else if line_field_key(&line_number, press, true) && problem_shown == .No_Such_Line {
			problem_shown = .None
		}
	}
	return true
}

// key_run runs one key: a typed key, or the key of an item of the action
// bar that a press ran.
key_run :: proc "contextless" (press: interface.Key_Press) {
	if field_focus != .Text && field_key_run(press) {
		return
	}
	shift := press.modifiers & display.MODIFIER_SHIFT != 0
	if press.modifiers & display.MODIFIER_CONTROL != 0 {
		switch press.code {
		case display.KEY_HOME:
			move(.Text_Start, shift)
			return
		case display.KEY_END:
			move(.Text_End, shift)
			return
		case display.KEY_LEFT:
			move(.Word_Left, shift)
			return
		case display.KEY_RIGHT:
			move(.Word_Right, shift)
			return
		case display.KEY_BACKSPACE:
			delete_word(false)
			return
		case display.KEY_DELETE:
			delete_word(true)
			return
		}
		// The character of a letter depends on the layout of the
		// keyboard: the editor compares the character, not the code.
		switch press.character {
		case 'a', 'A':
			text_model.text_select_all(&text)
			scroll_to_caret()
			selection_log()
		case 'f', 'F':
			if shift && syntax_language == .Lex {
				format_lex_document()
			} else {
				find_open(false)
			}
		case 'r', 'R':
			find_open(true)
		case 'g', 'G':
			line_number_open()
		case 'z', 'Z':
			if shift {
				redo()
			} else {
				undo()
			}
		case 'y', 'Y':
			redo()
		case 'h', 'H':
			versions_toggle()
		case 'd', 'D':
			lines_command(.Duplicate)
		case '/':
			lines_command(.Toggle_Comment)
		}
		return
	}
	// The left Alt key changes no character: a key with it is a command,
	// never a character of the text.
	if press.modifiers & display.MODIFIER_ALT != 0 {
		switch press.code {
		case display.KEY_UP:
			lines_command(.Move_Up)
			return
		case display.KEY_DOWN:
			lines_command(.Move_Down)
			return
		}
		switch press.character {
		case 'z', 'Z':
			wrap_toggle()
		}
		return
	}
	switch press.code {
	case display.KEY_LEFT:
		move(.Left, shift)
	case display.KEY_RIGHT:
		move(.Right, shift)
	case display.KEY_UP:
		move(.Up, shift)
	case display.KEY_DOWN:
		move(.Down, shift)
	case display.KEY_HOME:
		move(.Line_Start, shift)
	case display.KEY_END:
		move(.Line_End, shift)
	case display.KEY_PAGE_UP:
		move(.Page_Up, shift)
	case display.KEY_PAGE_DOWN:
		move(.Page_Down, shift)
	case display.KEY_F3:
		moved := shift ? text_model.search_previous(&search, &text) : text_model.search_next(&search, &text)
		if moved {
			scroll_to_caret()
		}
	case display.KEY_BACKSPACE:
		delete_key(false)
	case display.KEY_DELETE:
		delete_key(true)
	case display.KEY_ENTER:
		line_end_typed()
	case display.KEY_TAB:
		if shift {
			lines_command(.Outdent)
		} else {
			tab_typed()
		}
	case display.KEY_ESCAPE:
		text.anchor = text.caret
	case:
		if press.character != 0 {
			insert_typed(press.character)
		}
	}
}

// format_lex_document formats the open Lex document canonically in place
// using transfer_arena and commits the formatted result atomically.
format_lex_document :: proc "contextless" () {
	length := text_model.text_length(&text)
	if length <= 0 {
		return
	}
	src_room := transfer_bytes(0, length)
	if src_room == nil {
		problem_shown = .Full
		return
	}
	defer system.arena_reset(&transfer_arena)
	for i in 0 ..< length {
		src_room[i] = text_model.byte_at(&text, i)
	}
	out_cap := max(length * 2 + 256, 4096)
	out_room := transfer_bytes(length, out_cap)
	if out_room == nil {
		problem_shown = .Full
		return
	}
	written, fmt_err := edit_format_lex_buffer(string(src_room[:length]), out_room)
	if fmt_err != .None {
		return
	}
	group_commit()
	if text_model.text_replace_whole(&text, out_room[:written]) == .None {
		change_end(.Insert)
		group_commit()
	} else {
		problem_shown = .Full
	}
}

// copy_event answers Copy_Asked (Ctrl+C or Ctrl+X) from the compositor.
// On Cut, the selection is deleted and committed only after copy_send
// succeeds, so a refused copy never loses text.
copy_event :: proc "contextless" (window: ^display.Window, action: display.Copy_Action) {
	// A field of the top band gives its whole text: a field has no
	// selection.
	switch field_focus {
	case .Text:
	case .Find:
		if search.query_count == 0 {
			display.copy_decline(window)
			return
		}
		problem, _ := display.copy_send(window, text_model.search_query_bytes(&search))
		if action == .Cut && problem == .None {
			_ = text_model.search_query_set(&search, &text, nil)
		}
		return
	case .Replace, .Line_Number:
		line := field_focus == .Replace ? &replacement : &line_number
		if line.count == 0 {
			display.copy_decline(window)
			return
		}
		problem, _ := display.copy_send(window, transmute([]u8)line_editor.line_text(line))
		if action == .Cut && problem == .None {
			line_editor.line_clear(line)
		}
		return
	}
	copied := transfer_bytes(0, text_model.selection_count(&text))
	count, copy_problem := text_model.selection_copy(&text, copied)
	if copied == nil && text_model.selection_count(&text) > 0 {
		copy_problem = .Too_Long
	}
	defer system.arena_reset(&transfer_arena)
	switch copy_problem {
	case .Empty, .Not_Text:
		display.copy_decline(window)
		return
	case .Too_Long:
		display.copy_decline(window)
		problem_shown = .Selection_Too_Long
		return
	case .None:
	}
	send_problem, _ := display.copy_send(window, copied[:count])
	if send_problem != .None {
		return
	}
	if problem_shown == .Selection_Too_Long {
		problem_shown = .None
	}
	if action == .Cut {
		group_commit()
		if text_model.selection_delete(&text) {
			change_end(.Delete)
			group_commit()
			system.log_fact(.Info, Selection_Cut{length = value_kinds.Size_In_Bytes(count)})
		}
	}
}

// paste_event answers Pasted (Ctrl+V) from the compositor. In search mode
// only single-line text is taken; in the document multi-line text (LF and
// tab) is taken and committed atomically.
paste_event :: proc "contextless" (window: ^display.Window, event: display.Event) {
	// The room of a paste is the bytes of its content, in the transfer
	// arena; a budget that cannot hold them gives a room of none, and the
	// paste is refused whole.
	room := transfer_bytes(0, max(event.byte_count, 0))
	defer system.arena_reset(&transfer_arena)
	if field_focus != .Text {
		pasted, paste_problem := display.paste_read(window, event, room, .Single_Line)
		if paste_problem != .None {
			return
		}
		switch field_focus {
		case .Text:
		case .Find:
			if text_model.search_query_insert(&search, &text, room[:pasted]) == .None {
				scroll_to_caret()
			}
		case .Replace:
			_ = line_editor.line_paste(&replacement, string(room[:pasted]))
		case .Line_Number:
			// The field holds digits only: a paste with another character
			// is refused whole.
			for index in 0 ..< pasted {
				if room[index] < '0' || room[index] > '9' {
					return
				}
			}
			_ = line_editor.line_paste(&line_number, string(room[:pasted]))
		}
		return
	}
	pasted, paste_problem := display.paste_read(window, event, room, .Multi_Line)
	if paste_problem != .None {
		if paste_problem == .Too_Large {
			problem_shown = .Full
		}
		return
	}
	group_commit()
	switch text_model.text_insert(&text, room[:pasted]) {
	case .None:
		change_end(.Insert)
		group_commit()
		system.log_fact(.Info, Text_Pasted{length = value_kinds.Size_In_Bytes(pasted)})
	case .Too_Long:
		problem_shown = .Full
	case .Empty, .Not_Text:
	}
}

// place_of_pointer gives the place of the text nearest to a point of the
// surface: the boundary between two cells nearest to it, on the row under
// it. A point above or below the rows in the window gives the row next to
// them, so a drag past an edge scrolls.
place_of_pointer :: proc "contextless" (x, y: int) -> int {
	row_in_window := y < text_top ? -1 : (y - text_top) / graphics.CELL_HEIGHT
	row := clamp(top_row + row_in_window, 0, layout.row_count - 1)
	column := x < text_left ? 0 : (x - text_left + graphics.CELL_WIDTH / 2) / graphics.CELL_WIDTH
	return text_model.place_at_column(&layout, &text, row, column)
}

// inside_text says whether a point is on the gutter or the text of the last
// frame. The scroll bar and the divider are outside it: a press on them is
// theirs.
inside_text :: proc "contextless" (x, y: int) -> bool {
	return x >= editor_view.x && x < editor_view.x + editor_view.width && y >= editor_view.y && y < editor_view.y + editor_view.height
}

// pointer_event places the caret and selects. The wheel goes to the scroll
// bar of the frame, which moves the view over the text.
pointer_event :: proc "contextless" (event: display.Event) {
	left := event.buttons & display.BUTTON_LEFT != 0
	pressed := left && pointer_buttons_before & display.BUTTON_LEFT == 0
	pointer_buttons_before = event.buttons
	switch {
	// A press that the action bar takes (its list is open, or the press is
	// on it) is not a press in the text.
	case pressed && inside_text(event.x, event.y) && !interface.action_bar_takes_pointer(&bar, event.x, event.y):
		if field_focus != .Text {
			bar_close()
		}
		// A press near the last one, soon after it, counts in a row: the
		// pointer events carry no count of their own.
		now := system.time()
		near := abs(event.x - press_x) <= interface.DOUBLE_CLICK_SLOP && abs(event.y - press_y) <= interface.DOUBLE_CLICK_SLOP
		soon := now >= press_time && now - press_time <= interface.DOUBLE_CLICK_MILLISECONDS
		press_count = press_count > 0 && near && soon ? press_count % 3 + 1 : 1
		press_time, press_x, press_y = now, event.x, event.y
		place := place_of_pointer(event.x, event.y)
		line_before := line_of_caret()
		switch press_count {
		case 2:
			first, last := text_model.word_range_at(&text, place)
			text_model.selection_set(&text, first, last)
		case 3:
			first, last := text_model.line_range_at(&text, place)
			text_model.selection_set(&text, first, last)
		case:
			anchor := modifiers_held & display.MODIFIER_SHIFT != 0 ? text.anchor : place
			text_model.selection_set(&text, anchor, place)
		}
		// A drag after a double or a triple press would lose the word or
		// the line that it selected: only a single press drags.
		pointer_dragging = press_count == 1
		if line_of_caret() != line_before {
			group_commit()
		}
		// A single press logs its selection at the release of the drag.
		if !pointer_dragging {
			scroll_to_caret()
			selection_log()
		}
	case left && pointer_dragging:
		line_before := line_of_caret()
		text_model.selection_set(&text, text.anchor, place_of_pointer(event.x, event.y))
		if line_of_caret() != line_before {
			group_commit()
		}
		scroll_to_caret()
	case !left && pointer_dragging:
		pointer_dragging = false
		if text_model.selection_count(&text) > 0 {
			selection_log()
		}
	}
}

// The visual style of one text run inside a display row.
Run_Style :: enum u8 {
	Normal   = 0,
	Selected = 1, // Active selection or active search match: white on chosen blue.
	Match    = 2, // Other visible search match: strong text on track with warning underline.
}

// row_draw draws the text of one display row, and any selection or search
// match highlights under it: O(log match_count) lookup per visible row,
// never scanning the full text in a frame.
row_draw :: proc "contextless" (table: ^interface.Draw_Table, row: int, y: int, first, last: int) {
	start := int(layout.rows[row].start)
	end := text_model.row_bytes_end(&layout, &text, row)
	// Search match rectangles on this row (when search bar is open).
	match_first := search.match_count
	if search.active && search.match_count > 0 && search.query_count > 0 {
		match_first = text_model.search_first_match_overlapping(&search, start)
		for index := match_first; index < search.match_count; index += 1 {
			m_start := int(search.matches[index])
			if m_start >= end {
				break
			}
			m_end := m_start + search.query_count
			hl_from, hl_to := max(m_start, start), min(m_end, end)
			if hl_from < hl_to {
				left := text_left + text_model.column_of(&layout, &text, row, hl_from) * graphics.CELL_WIDTH
				right := text_left + text_model.column_of(&layout, &text, row, hl_to) * graphics.CELL_WIDTH
				if index == search.active_match {
					interface.draw_rectangle(table, left, y, right - left, graphics.CELL_HEIGHT, tokens.surface_chosen)
				} else {
					interface.draw_rectangle(table, left, y, right - left, graphics.CELL_HEIGHT, tokens.surface_track)
					interface.draw_rectangle(table, left, y + graphics.CELL_HEIGHT - 2, right - left, 2, tokens.warning)
				}
			}
		}
	}
	from, to := max(first, start), min(last, end)
	if from < to {
		left := text_left + text_model.column_of(&layout, &text, row, from) * graphics.CELL_WIDTH
		right := text_left + text_model.column_of(&layout, &text, row, to) * graphics.CELL_WIDTH
		interface.draw_rectangle(table, left, y, right - left, graphics.CELL_HEIGHT, tokens.surface_chosen)
	}
	// A selected line end: one cell after the text of its row.
	if end < text_model.text_length(&text) && text_model.byte_at(&text, end) == text_model.LINE_END && first <= end && last > end {
		left := text_left + text_model.column_of(&layout, &text, row, end) * graphics.CELL_WIDTH
		interface.draw_rectangle(table, left, y, graphics.CELL_WIDTH, graphics.CELL_HEIGHT, tokens.surface_chosen)
	}
	// Classify this visible display row over its enclosing logical line span
	// so tokens split across wrap boundaries keep their syntax colors.
	row_classes: [ROW_BUFFER_SIZE]graphics.Code_Class
	row_len := min(end - start, ROW_BUFFER_SIZE)
	if syntax_language != .Plain && row_len > 0 {
		text_model.syntax_highlight_layout_row(syntax_language, &syntax, &layout, &text, row, row_classes[:row_len])
	}
	buffer: [ROW_BUFFER_SIZE]u8
	count, column, run_column := 0, 0, 0
	run_style := Run_Style.Normal
	run_class := graphics.Code_Class.None
	match_cursor := match_first
	place := start
	for place < end {
		style := Run_Style.Normal
		if place >= first && place < last {
			style = .Selected
		} else if search.active && search.query_count > 0 {
			for match_cursor < search.match_count && int(search.matches[match_cursor]) + search.query_count <= place {
				match_cursor += 1
			}
			if match_cursor < search.match_count {
				m_start := int(search.matches[match_cursor])
				if place >= m_start && place < m_start + search.query_count {
					style = match_cursor == search.active_match ? .Selected : .Match
				}
			}
		}
		code_class := graphics.Code_Class.None
		if style == .Normal && syntax_language != .Plain {
			rel := place - start
			if rel >= 0 && rel < row_len {
				code_class = row_classes[rel]
			}
		}
		if (style != run_style || code_class != run_class) && count > 0 {
			run_draw(table, run_column, y, string(buffer[:count]), run_style, run_class)
			count = 0
		}
		if count == 0 {
			run_column, run_style, run_class = column, style, code_class
		}
		value := text_model.byte_at(&text, place)
		if value == text_model.TAB {
			width := text_model.TAB_WIDTH - column % text_model.TAB_WIDTH
			for _ in 0 ..< width {
				buffer[count] = ' '
				count += 1
			}
			column += width
			place += 1
		} else {
			length := text_model.character_length(&text, place)
			for offset in 0 ..< length {
				buffer[count] = text_model.byte_at(&text, place + offset)
				count += 1
			}
			column += 1
			place += length
		}
	}
	if count > 0 {
		run_draw(table, run_column, y, string(buffer[:count]), run_style, run_class)
	}
}

run_draw :: proc "contextless" (table: ^interface.Draw_Table, column: int, y: int, run: string, style: Run_Style, code_class: graphics.Code_Class) {
	color: graphics.Color
	switch style {
	case .Normal:
		color = code_class == .None ? tokens.text : graphics.code_class_color(code_class, graphics.appearance)
	case .Selected:
		color = tokens.text_on_chosen
	case .Match:
		color = tokens.text_strong
	}
	interface.draw_text(table, text_left + column * graphics.CELL_WIDTH, y, run, color)
}

// field_draw draws a field of one line in an area of the top band: its
// text with its caret on the left, or a dim placeholder while it is empty,
// and a note at the right, with room between them. The line under the
// field is the focus outline while the field has the keys.
field_draw :: proc "contextless" (table: ^interface.Draw_Table, area: interface.Area, bytes: []u8, caret: int, placeholder: string, note: string, note_color: graphics.Color, focused: bool) {
	gap := int(tokens.gap)
	interface.draw_rectangle(table, area.x, area.y, area.width, area.height, tokens.surface_track)
	interface.draw_rectangle(table, area.x, area.y + area.height - 2, area.width, 2, focused ? tokens.focus_outline : tokens.border)
	text_y := area.y + (area.height - graphics.CELL_HEIGHT) / 2
	if note != "" {
		interface.draw_text_right(table, area.x + area.width - gap, text_y, note, note_color)
	}
	field_left := area.x + gap
	right_reserve := len(note) > 0 ? interface.text_measured_width(table, {}, note) + 3 * gap : 2 * gap
	visible_cells := max((area.width - gap - right_reserve) / graphics.CELL_WIDTH, 1)
	if len(bytes) == 0 {
		if focused {
			interface.draw_rectangle(table, field_left, text_y, CARET_WIDTH, graphics.CELL_HEIGHT, tokens.text_strong)
		}
		interface.draw_text(table, field_left + gap, text_y, interface.text_fit(table, {}, placeholder, max(visible_cells * graphics.CELL_WIDTH - gap, 0)), tokens.text_dim)
		return
	}
	// The part of the text that the field shows moves with the caret, so
	// the caret stays in view and never passes the room of the note.
	caret_cells := text_encoding.character_count(bytes[:caret])
	skip_cells := caret_cells >= visible_cells ? caret_cells - visible_cells + 1 : 0
	byte_start := 0
	for skipped := 0; skipped < skip_cells && byte_start < len(bytes); skipped += 1 {
		_, length, _ := text_encoding.character_decode(bytes, byte_start)
		byte_start += max(length, 1)
	}
	byte_end := byte_start
	shown_cells := 0
	for byte_end < len(bytes) && shown_cells < visible_cells {
		_, length, _ := text_encoding.character_decode(bytes, byte_end)
		byte_end += max(length, 1)
		shown_cells += 1
	}
	interface.draw_text(table, field_left, text_y, string(bytes[byte_start:byte_end]), tokens.text_strong)
	if focused {
		caret_x := field_left + (caret_cells - skip_cells) * graphics.CELL_WIDTH
		interface.draw_rectangle(table, caret_x, text_y, CARET_WIDTH, graphics.CELL_HEIGHT, tokens.text_strong)
	}
}

// search_note gives the note of the search field: the index of the active
// match and the count ("2 of 5", or "no match") with a typed query, and
// whether the search keeps the case of the letters.
search_note :: proc "contextless" (buffer: []u8) -> (note: string, color: graphics.Color) {
	writer := system.Writer{buffer = buffer}
	color = tokens.text_dim
	if search.query_count > 0 {
		if search.match_count == 0 {
			system.write_part(&writer, "no match")
			color = tokens.failed
		} else {
			system.write_number(&writer, u64(search.active_match + 1))
			system.write_part(&writer, " of ")
			system.write_number(&writer, u64(search.match_count))
		}
	}
	if search.match_case {
		system.write_part(&writer, writer.count > 0 ? ", match case" : "match case")
	}
	return system.written(&writer), color
}

// search_bar_draw draws the fields of the bar of the top band that is
// open: the search field and the replacement field beside it, or the
// field of a line number.
search_bar_draw :: proc "contextless" (table: ^interface.Draw_Table, boxes: Window_Boxes) {
	switch field_focus {
	case .Text:
	case .Find, .Replace:
		note_buffer: [48]u8
		note, note_color := search_note(note_buffer[:])
		query := text_model.search_query_bytes(&search)
		field_draw(table, area_of(boxes.search_field), query, search.query_caret, "find", note, note_color, field_focus == .Find)
		if replace_shown {
			field_draw(table, area_of(boxes.replace_field), replacement.bytes[:replacement.count], replacement.caret, "replace with", "", {}, field_focus == .Replace)
		}
	case .Line_Number:
		note_buffer: [48]u8
		note := system.format(note_buffer[:], "1 to ", u64(layout.line_count))
		field_draw(table, area_of(boxes.line_field), line_number.bytes[:line_number.count], line_number.caret, "line number", note, tokens.text_dim, true)
	}
}

// The boxes of the window whose rectangles a frame reads after the solve.
Window_Boxes :: struct {
	top_band, search_field, replace_field, line_field, state_label, editor, gutter, text_view, scroll_bar, divider, versions, status, status_problem, status_position, action_bar: box_layout.Box_Index,
}

// The identity of the divider: its state keeps the split ratio across
// frames, and its input gives the drag.
DIVIDER_LABEL :: "edit divider"

// area_of gives the rectangle of a box of the solved tree, as an area of
// the interface package. A box that the tree refused has no area.
area_of :: proc "contextless" (index: box_layout.Box_Index) -> interface.Area {
	box := box_layout.box_of(&box_tree, index)
	if box == nil {
		return {}
	}
	return {int(box.rect.x), int(box.rect.y), int(box.rect.width), int(box.rect.height)}
}

// The sizes of a band that takes the whole width and a height in pixels.
band :: proc "contextless" (height: i32) -> [box_layout.Axis]box_layout.Size {
	return {.X = box_layout.fill(), .Y = box_layout.px(height)}
}

// state_words gives the words of the state label: whether the store holds
// the text as the window shows it, or a change waits for the end of its
// group. A text that the store does not keep has no state label: the
// status band says why.
state_words :: proc "contextless" () -> (words: string, color: graphics.Color) {
	if !keeping {
		return "", {}
	}
	if waiting_kind != .None {
		return "a change waits", tokens.warning
	}
	return "kept", tokens.expected
}

// layout_build makes the layout tree of the window at its size, and solves
// it. The workspace is split by the ratio of the divider when the pane of
// the versions is shown.
layout_build :: proc "contextless" (window: ^display.Window, table: ^interface.Draw_Table, split_ratio: i32, state_label_words, position, problem: string) -> (boxes: Window_Boxes) {
	width := i32(clamp(window.width, 0, box_layout.LENGTH_LIMIT))
	height := i32(clamp(window.height, 0, box_layout.LENGTH_LIMIT))
	_ = box_layout.tree_begin(&box_tree, width, height, {label = "edit", child_axis = .Y})
	// The top band: the fields of the open bar share the room, and the
	// state label sits at the right.
	boxes.top_band, _ = box_layout.box_open(&box_tree, {size = band(TOP_BAND_HEIGHT), child_axis = .X, cross_align = .Center, padding = {.X = tokens.gap, .Y = 0}, gap = tokens.gap})
	field_size := [box_layout.Axis]box_layout.Size{.X = box_layout.fill(), .Y = box_layout.px(SEARCH_BAR_HEIGHT)}
	switch field_focus {
	case .Text:
		// An empty box that takes the room, so the state label stays at
		// the right.
		boxes.search_field, _ = box_layout.box_add(&box_tree, {size = {.X = box_layout.fill(), .Y = box_layout.px(0)}})
	case .Find, .Replace:
		boxes.search_field, _ = box_layout.box_add(&box_tree, {size = field_size})
		if replace_shown {
			boxes.replace_field, _ = box_layout.box_add(&box_tree, {size = field_size})
		}
	case .Line_Number:
		boxes.line_field, _ = box_layout.box_add(&box_tree, {size = field_size})
	}
	if state_label_words != "" {
		boxes.state_label, _ = box_layout.box_add(&box_tree, {size = {.X = box_layout.text_size(tokens.gap), .Y = box_layout.px(STATE_LABEL_HEIGHT)}, text_width = i32(interface.text_measured_width(table, {}, state_label_words))})
	}
	_ = box_layout.box_close(&box_tree)
	// The workspace takes the height that the bands leave.
	_, _ = box_layout.box_open(&box_tree, {size = {.X = box_layout.fill(), .Y = box_layout.fill()}, child_axis = .X, overflow = {.X = .Clip, .Y = .Clip}})
	editor_width := width
	versions_width: i32
	if versions_shown {
		pane, _ := box_layout.split_pane({0, 0, width, 0}, .X, split_ratio, min(DIVIDER_THICKNESS, width))
		room := pane.first.width + pane.second.width
		// The text keeps a whole row while the window has room for both
		// panes; past that, the pane of the versions keeps its least width.
		editor_width = clamp(max(pane.first.width, min(EDITOR_LEAST_WIDTH, room - VERSIONS_LEAST_WIDTH)), 0, max(room - VERSIONS_LEAST_WIDTH, 0))
		versions_width = room - editor_width
	}
	boxes.editor, _ = box_layout.box_open(&box_tree, {size = {.X = box_layout.px(editor_width), .Y = box_layout.fill()}, child_axis = .X, padding = {.X = 0, .Y = EDITOR_PADDING}, overflow = {.X = .Clip, .Y = .Clip}})
	boxes.gutter, _ = box_layout.box_add(&box_tree, {size = {.X = box_layout.px(EDITOR_PADDING + GUTTER_WIDTH), .Y = box_layout.fill()}})
	boxes.text_view, _ = box_layout.box_add(&box_tree, {size = {.X = box_layout.fill(), .Y = box_layout.fill()}})
	boxes.scroll_bar, _ = box_layout.box_add(&box_tree, {size = {.X = box_layout.px(interface.SCROLL_BAR_THICKNESS), .Y = box_layout.fill()}})
	_ = box_layout.box_close(&box_tree)
	if versions_shown {
		boxes.divider, _ = box_layout.box_add(&box_tree, {identity = box_layout.identity_of(DIVIDER_LABEL), size = {.X = box_layout.px(DIVIDER_THICKNESS), .Y = box_layout.fill()}})
		boxes.versions, _ = box_layout.box_add(&box_tree, {size = {.X = box_layout.px(versions_width), .Y = box_layout.fill()}})
	}
	_ = box_layout.box_close(&box_tree)
	// The status band: the problem takes the room, on the lines that it
	// needs, so no text is cut; the place of the caret sits at the right.
	position_width := i32(interface.text_measured_width(table, {}, position))
	problem_lines := 1
	if problem != "" {
		problem_room := int(width) - 4 * int(tokens.gap) - int(position_width)
		problem_lines = clamp(interface.text_wrapped_line_count(table, {}, problem, problem_room), 1, 4)
	}
	boxes.status, _ = box_layout.box_open(&box_tree, {size = {.X = box_layout.fill(), .Y = box_layout.children_sum()}, minimum = {.X = 0, .Y = STATUS_HEIGHT}, child_axis = .X, cross_align = .Center, padding = {.X = tokens.gap, .Y = 4}, gap = 2 * tokens.gap})
	boxes.status_problem, _ = box_layout.box_add(&box_tree, {size = {.X = box_layout.fill(), .Y = box_layout.px(i32(problem_lines) * graphics.CELL_HEIGHT)}})
	boxes.status_position, _ = box_layout.box_add(&box_tree, {size = {.X = box_layout.text_size(), .Y = box_layout.px(graphics.CELL_HEIGHT)}, text_width = position_width})
	_ = box_layout.box_close(&box_tree)
	boxes.action_bar, _ = box_layout.box_add(&box_tree, {size = band(interface.ACTION_BAR_ROW_HEIGHT)})
	_ = box_layout.solve(&box_tree)
	_ = box_layout.states_record(&box_states, &box_tree)
	return
}

// The split ratio when the press on the divider began: a drag moves the
// ratio by its distance from there, so a frame that is late loses no move.
divider_ratio_at_press: i32

// divider_drag gives the split ratio of this frame, which the state of the
// divider keeps across frames, moved by a drag of the divider since its
// press, and whether the divider holds the press.
divider_drag :: proc "contextless" (window: ^display.Window) -> (ratio: i32, held: bool) {
	identity := box_layout.identity_of(DIVIDER_LABEL)
	input, input_status := box_layout.box_input(&box_states, identity)
	state, status := box_layout.state_of(&box_states, identity)
	if status != .Done || input_status != .Done {
		return VERSIONS_SPLIT_RATIO_START, false
	}
	if state.split_ratio == 0 {
		state.split_ratio = VERSIONS_SPLIT_RATIO_START
	}
	if input.held && box_states.input.primary_pressed {
		divider_ratio_at_press = state.split_ratio
	}
	if input.dragging {
		room := i32(clamp(window.width - DIVIDER_THICKNESS, 0, box_layout.LENGTH_LIMIT))
		state.split_ratio = box_layout.split_ratio_dragged(divider_ratio_at_press, input.drag_x, room)
	}
	return state.split_ratio, input.held
}

// versions_draw draws the pane of the versions: the newest first, the
// current version on the chosen color, each with its generation and its
// bytes, and as many as the pane holds.
versions_draw :: proc "contextless" (table: ^interface.Draw_Table, area: interface.Area) {
	gap := int(tokens.gap)
	interface.draw_rectangle(table, area.x, area.y, area.width, area.height, tokens.surface_card)
	interface.draw_clip_push(table, area.x, area.y, area.width, area.height)
	defer interface.draw_clip_pop(table)
	left := area.x + gap
	room := area.width - 2 * gap
	y := area.y + gap
	interface.draw_text(table, left, y, interface.text_fit(table, interface.FONT_INTERFACE_BOLD, "VERSIONS", room), tokens.text_dim, interface.FONT_INTERFACE_BOLD)
	y += graphics.LINE_HEIGHT + gap
	if version_count == 0 {
		interface.draw_text_wrapped(table, left, y, room, keeping ? "no version yet: the first commit makes one" : "the text is not kept: it has no version", tokens.text_dim)
		return
	}
	for index := version_count - 1; index >= 0 && y + VERSION_ROW_HEIGHT <= area.y + area.height; index -= 1 {
		row := &version_rows[index]
		current := row.current == 1
		text_color := current ? tokens.text_on_chosen : tokens.text
		if current {
			interface.draw_rectangle(table, area.x + gap / 2, y, area.width - gap, VERSION_ROW_HEIGHT, tokens.surface_chosen)
		}
		row_y := y + (VERSION_ROW_HEIGHT - graphics.CELL_HEIGHT) / 2
		bytes_buffer: [32]u8
		bytes := system.format(bytes_buffer[:], u64(max(row.bytes, 0)), " bytes")
		bytes_width := interface.text_measured_width(table, {}, bytes)
		interface.draw_text_right(table, left + room, row_y, bytes, current ? tokens.text_on_chosen : tokens.text_dim)
		generation_buffer: [32]u8
		generation := system.format(generation_buffer[:], "generation ", row.generation)
		interface.draw_text(table, left, row_y, interface.text_fit(table, {}, generation, room - bytes_width - gap), text_color)
		y += VERSION_ROW_HEIGHT
	}
}

// draw builds one frame: the layout tree at the size of the window, then
// the rows in the pane of the text only, from the layout of the text that
// the last change computed.
draw :: proc "contextless" (window: ^display.Window) -> interface.Action_Bar_Result {
	frame := interface.window_frame_start(&window_memory, window)
	interface.action_bar_input_take(&frame, &bar)
	table := frame.table
	tokens, _ = box_layout.tokens_for(graphics.appearance, .Standard)
	input := frame.input
	box_layout.states_frame_begin(&box_states, {pointer_x = i32(clamp(input.pointer_x, int(min(i32)), int(max(i32)))), pointer_y = i32(clamp(input.pointer_y, int(min(i32)), int(max(i32)))), pointer_present = input.pointer_known, primary_down = input.button_held, primary_pressed = input.pressed, primary_released = input.released, primary_press_count = input.pressed ? 1 : 0})
	split_ratio: i32 = VERSIONS_SPLIT_RATIO_START
	divider_held := false
	if versions_shown {
		split_ratio, divider_held = divider_drag(window)
	}
	problem := window_problem_texts[problem_shown]
	state_label_words, state_label_color := state_words()
	caret_row := text_model.row_of(&layout, text.caret)
	caret_line := layout.rows[caret_row].line
	position_buffer: [96]u8
	// The bytes of the text, or of the selection of the bytes of the text:
	// one fact, never twice.
	selected := text_model.selection_count(&text)
	position: string
	if selected > 0 {
		position = system.format(position_buffer[:], "line ", u64(caret_line) + 1, ", column ", u64(caret_column()) + 1, ", ", u64(selected), " of ", u64(text_model.text_length(&text)), " bytes selected")
	} else {
		position = system.format(position_buffer[:], "line ", u64(caret_line) + 1, ", column ", u64(caret_column()) + 1, ", ", u64(text_model.text_length(&text)), " bytes")
	}
	boxes := layout_build(window, table, split_ratio, state_label_words, position, problem)

	// The surfaces: the bands on the card surface, the text on the
	// background, a line between each part.
	top_band, status, editor := area_of(boxes.top_band), area_of(boxes.status), area_of(boxes.editor)
	interface.draw_rectangle(table, 0, 0, window.width, window.height, tokens.surface_background)
	interface.draw_rectangle(table, top_band.x, top_band.y, top_band.width, top_band.height, tokens.surface_card)
	interface.draw_rectangle(table, top_band.x, top_band.y + top_band.height - 1, top_band.width, 1, tokens.divider)
	interface.draw_rectangle(table, status.x, status.y, status.width, status.height, tokens.surface_card)
	interface.draw_rectangle(table, status.x, status.y, status.width, 1, tokens.divider)

	// The scroll bar first: the wheel and a press on the bar move the view
	// that this frame draws, not the next one.
	text_view := area_of(boxes.text_view)
	gutter := area_of(boxes.gutter)
	text_left, text_top = text_view.x, text_view.y
	editor_view = {gutter.x, gutter.y, gutter.width + text_view.width, text_view.height}
	rows_now := max(text_view.height / graphics.CELL_HEIGHT, 1)
	if rows_now != visible_rows {
		visible_rows = rows_now
		scroll_to_caret()
	}
	top_row = clamp(top_row, 0, max(layout.row_count - visible_rows, 0))
	scrolled := interface.scroll_bar(&frame, area_of(boxes.scroll_bar), interface.identity("edit scroll bar"), .Vertical, {total = layout.row_count, visible = visible_rows, first = top_row}, {}, "", editor_view)
	if scrolled.changed {
		top_row = scrolled.first
	}

	interface.draw_clip_push(table, editor.x, editor.y, editor.width, editor.height)
	first, last := text_model.selection(&text)
	end_row := min(top_row + visible_rows, layout.row_count)
	for row in top_row ..< end_row {
		y := text_top + (row - top_row) * graphics.CELL_HEIGHT
		on_caret_line := layout.rows[row].line == caret_line
		// The line of the caret is on the card surface while nothing is
		// selected: a selection shows its own place.
		if on_caret_line && first == last {
			interface.draw_rectangle(table, text_left, y, text_view.width, graphics.CELL_HEIGHT, tokens.surface_card)
		}
		if text_model.row_first_of_line(&layout, row) {
			number: [12]u8
			interface.draw_text_right(table, text_left - graphics.CELL_WIDTH, y, system.format(number[:], u64(layout.rows[row].line) + 1), on_caret_line ? tokens.text_strong : tokens.text_dim)
		}
		row_draw(table, row, y, first, last)
	}
	if field_focus == .Text && caret_row >= top_row && caret_row < end_row {
		caret_column := text_model.column_of(&layout, &text, caret_row, text.caret)
		interface.draw_rectangle(table, text_left + caret_column * graphics.CELL_WIDTH, text_top + (caret_row - top_row) * graphics.CELL_HEIGHT, CARET_WIDTH, graphics.CELL_HEIGHT, tokens.text_strong)
	}
	interface.draw_clip_pop(table)

	if versions_shown {
		divider := area_of(boxes.divider)
		interface.draw_rectangle(table, divider.x, divider.y, divider.width, divider.height, divider_held ? tokens.surface_pointer_over : tokens.surface_track)
		interface.draw_rectangle(table, divider.x + divider.width / 2, divider.y, 1, divider.height, tokens.border)
		versions_draw(table, area_of(boxes.versions))
	}

	search_bar_draw(table, boxes)
	if state_label_words != "" {
		state_label := area_of(boxes.state_label)
		interface.draw_rectangle(table, state_label.x, state_label.y, state_label.width, state_label.height, tokens.surface_track)
		interface.draw_outline(table, state_label.x, state_label.y, state_label.width, state_label.height, 1, state_label_color)
		interface.draw_text(table, state_label.x + int(tokens.gap), state_label.y + (state_label.height - graphics.CELL_HEIGHT) / 2, state_label_words, state_label_color)
	}
	if problem != "" {
		problem_area := area_of(boxes.status_problem)
		interface.draw_text_wrapped(table, problem_area.x, problem_area.y, problem_area.width, problem, tokens.failed)
	}
	position_area := area_of(boxes.status_position)
	interface.draw_text(table, position_area.x, position_area.y, position, tokens.text_dim)

	items, item_count := bar_items()
	bar_result := interface.action_bar(&frame, area_of(boxes.action_bar), items[:item_count], &bar, {})
	if edit_ctx_menu.open {
		interface.context_menu_draw(table, &edit_ctx_menu)
	}
	if edit_palette.open {
		interface.command_palette_draw(table, &edit_palette, window.width, window.height)
	}
	interface.window_frame_end(&window_memory.drawing, &frame, window)
	return bar_result
}

// The entry of edit: it reads the text of its store, then edits it until
// the principal closes the window.
//
// With no window it stops with `Failed`. With no store it runs, and keeps
// nothing. Then one loop waits for the events of the window and draws
// after each of them: a key, a press of the pointer, a drag, a turn of
// the wheel, a resize, and the clipboard events Copy_Asked (Ctrl+C,
// Ctrl+X) and Pasted (Ctrl+V).
@(export, link_name = "entry")
entry :: proc "c" (ctx: ^system.Context) -> ! {
	title := target_read(ctx)
	window, ok := display.open(ctx, WIDTH, HEIGHT, title)
	if !ok {
		system.stop(.Failed)
	}
	// The limits are constants of this process: a refusal is a fault of
	// this source, and a full ring a fault of the compositor; the line says
	// which, and the window keeps its size.
	if problem, sent := display.resizable_set(&window, {least_width = WIDTH, least_height = LEAST_HEIGHT, largest_width = LARGEST_WIDTH, largest_height = LARGEST_HEIGHT}); problem != .None {
		system.log_fact(.Info, Window_Stays_Fixed{cause = value_kinds.text_field(display.SIZE_LIMITS_PROBLEM_SENTENCES[problem], STAYS_FIXED_CAUSE_FIELD_BYTES)})
	} else if !sent {
		system.log_fact(.Info, Window_Stays_Fixed{cause = value_kinds.text_field("the command ring of the window is full", STAYS_FIXED_CAUSE_FIELD_BYTES)})
	}
	arenas_start()
	store_open(ctx)
	layout_refresh()
	first_picture := true
	for {
		// The rows of the pane of the versions are read before the frame:
		// a frame calls no service.
		if versions_shown && versions_stale {
			versions_refresh()
		}
		bar_result := draw(&window)
		if first_picture {
			first_picture = false
			system.log_fact(.Info, Window_Ready{})
		}
		// A press on an item of the action bar runs its key, as the key
		// does; the next turn draws what it changed.
		if bar_result.ran {
			key_run(bar_result.run)
			continue
		}
		// After the events of the last turn: a close is answered when no
		// group of changes waits for its commit
		// (src/md/features/window_close.md).
		display.unkept_changes_set(&window, waiting_kind != .None && keeping)
		wait: system.Wait
		display.wait_events(&wait, &window)
		system.wait_end(&wait)
		for event in display.next_event(&window) {
			switch event.kind {
			case .Pointer:
				// The places of the text are in the coordinates of the
				// layout, which the window scrolls when it does not fit.
				// An event over a bar with no drag of the text is the bar's.
				place, in_layout, _ := interface.window_scroll_event(&window_memory.drawing, &window, event, .Every_Event)
				left_pressed := (event.buttons & display.BUTTON_LEFT != 0) && (pointer_buttons_before & display.BUTTON_LEFT == 0)
				right_pressed := (event.buttons & display.BUTTON_RIGHT != 0) && (pointer_buttons_before & display.BUTTON_RIGHT == 0)
				if in_layout && right_pressed {
					edit_ctx_menu_open(place.x, place.y, window.width, window.height)
					window_memory.drawing.input.pressed = false
					window_memory.drawing.input.wheel -= event.wheel
					pointer_buttons_before = event.buttons
					continue
				}
				if edit_palette.open {
					res := interface.command_palette_pointer(&edit_palette, place.x, place.y, left_pressed, event.wheel, window.width, window.height)
					if res.triggered {
						edit_menu_action_run(res.triggered_id, window.height)
					}
					window_memory.drawing.input.pressed = false
					window_memory.drawing.input.wheel -= event.wheel
					pointer_buttons_before = event.buttons
					continue
				}
				if edit_ctx_menu.open {
					res := interface.context_menu_pointer(&edit_ctx_menu, place.x, place.y, left_pressed)
					if res.triggered {
						edit_menu_action_run(res.triggered_id, window.height)
					}
					window_memory.drawing.input.pressed = false
					window_memory.drawing.input.wheel -= event.wheel
					pointer_buttons_before = event.buttons
					continue
				}
				if in_layout {
					pointer_event(place)
				} else {
					pointer_buttons_before = event.buttons
				}
			case .Key:
				// A release of Shift carries the modifiers without it, so
				// the last key event says whether Shift is held.
				modifiers_held = event.modifiers
				if !event.pressed {
					continue
				}
				if interface.is_command_palette_shortcut(event.code, event.character, event.modifiers) {
					if edit_palette.open {
						interface.command_palette_close(&edit_palette)
					} else {
						edit_palette_open(window.height)
					}
					continue
				}
				if edit_palette.open {
					consumed, act := interface.command_palette_handle_key(&edit_palette, event.code, event.character, true, event.modifiers, window.height)
					if act != 0 {
						edit_menu_action_run(act, window.height)
					}
					if consumed {
						continue
					}
				}
				if edit_ctx_menu.open {
					consumed, act := interface.context_menu_handle_key(&edit_ctx_menu, event.code, event.character, true, event.modifiers)
					if act != 0 {
						edit_menu_action_run(act, window.height)
					}
					if consumed {
						continue
					}
				}
				// The open list of the action bar takes its keys first.
				press := interface.Key_Press{code = event.code, character = event.character, modifiers = event.modifiers}
				outcome := interface.action_bar_key(&bar, press)
				if outcome.ran {
					key_run(outcome.run)
				}
				if !outcome.taken {
					key_run(press)
				}
			case .Copy_Asked:
				copy_event(&window, event.copy_action)
			case .Pasted:
				paste_event(&window, event)
			case .Resized:
				// The surface of the new size has no picture known: the next
				// frame draws it whole, laid out at the new size. A refused
				// surface keeps the old one, whose pictures stay known.
				if display.surface_resize(&window, event.width, event.height) == .Succeeded {
					interface.draw_whole_window_next(&window_memory.drawing)
				}
			case .Presentation, .Surface_Answer:
				// A new appearance or a new surface: each pixel changes.
				interface.draw_whole_window_next(&window_memory.drawing)
			case .Close_Asked:
				// The principal closed the window: the group in progress is
				// committed now, and the next turn answers the close.
				group_commit()
			case .None, .Go_To, .Capture_Size, .Capture_Frame, .Capture_Disconnect, .Capture_Opened, .Work_Area, .Pointer_Delta, .Pointer_Lock_Changed:
			// next_event never gives None, and this window does nothing for the other events.
			}
		}
	}
}

