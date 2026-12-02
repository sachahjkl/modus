// The start list, the machine parts page, and the names of the two lists of
// the boot image: what the root service writes for a start policy, and
// what the default start policy reads (src/md/features/start_policy.md).
//
// **The start list** is a resource of the boot image: a header, then rows
// of a fixed size, read in their order. The tool writes it from its table
// of start lists and refuses a list that `list_read` refuses, so a released
// image holds two lists that this border takes. `list_read` is the one
// place where a word of a row becomes its member: it refuses the whole list
// at the first word that names no member.
//
// **The wiring rows** follow the start rows: each one joins a record output
// of a start row to a record input of an earlier start row, and the start
// policy applies it at the start of its writer row
// (src/md/features/module_outputs.md, "The wiring rows of a start list").
// A row is an output.Wiring that names its reader by its start row in place
// of a lent handle: the same record that the start policy gives the root
// service, and the same border, output.wiring_row_check.
//
// **The machine parts page** is one page that the root service writes once,
// before the start policy starts, and maps read-only in it: which parts of
// the machine are present. A part that the root service did not check is
// absent, never present by default.
//
// Both are at their fixed addresses (`MACHINE_PARTS_PAGE_ADDRESS`,
// `START_LIST_ADDRESS`), and the context of a start policy gives the size
// of the list at `VALUE_LIST_SIZE`.
//
// See [start list](term:start-list), [start row](term:start-row) and
// [machine parts page](term:machine-parts-page).
package start_list

import "base:intrinsics"
import "modus:contract/enum_word"
import "modus:contract/errors"
import "modus:contract/call_outcome"
import "modus:contract/fixed_addresses"
import "modus:contract/format_header"
import module "modus:contract/module"
import "modus:contract/memory_screen"
import op "modus:contract/operation"
import "modus:contract/output"
import "modus:contract/ring"
import "modus:contract/wide_grants"

// The names of the two lists in the resource table of the boot image.
START_LIST_RESOURCE :: "start_list"
RESCUE_LIST_RESOURCE :: "rescue_list"

// Where the root service maps the machine parts page and the list, in a
// start policy: the first page of the range, and the pages after it.
MACHINE_PARTS_PAGE_ADDRESS :: fixed_addresses.START_POLICY_PAGES_ADDRESS
START_LIST_ADDRESS :: fixed_addresses.START_POLICY_PAGES_ADDRESS + PAGE_SIZE
PAGE_SIZE :: 4096

// The value of the context of a start policy that holds the bytes of its
// list.
VALUE_LIST_SIZE :: 0

// The magic and the version of a list are the row Start_List of
// format_header: the bytes "STARTLST", then the version.
// The rows of one list at most: a list is read into a table of this size,
// in the memory of the start policy. A session that starts its services
// and its programs at once has more than a few dozen; each process slot but
// the root service and the start policy can hold a row.
ROW_CAPACITY :: 256
// The wiring rows of a list have no count: the header gives it, the reader
// of the list holds them in memory that it sizes from that count
// (list_wiring_count), and the header gives the pages that they cost the
// start policy, which its starter adds to its budget (wiring_pages_of_list,
// src/md/features/module_outputs.md, "The bounds of the wirings"). The
// rows of one writer are the list of its start: at most
// output.WIRING_LIST_ROW_LIMIT.

// The module of the machine of the operation sequences, which the root
// service starts by its own procedure.
OPERATION_FUZZING_NAME :: "operation_fuzzing"

// A procedure by which the root service starts a name of its own, with no
// wiring list: the root service switches on it, refuses a Start with a
// list of such a name, and the tool refuses a wiring row whose writer row
// names one. One table names them for the three.
Root_Procedure :: enum u8 {
	None              = 0, // The name starts with the grants of its start grant set, and takes a list.
	Input             = 1,
	// The holder of the role Display, whatever its module: the row names
	// the role, and the root service starts the module that holds it.
	Display           = 2,
	Settings          = 3,
	Unlock            = 4,
	Shortage          = 5,
	Operation_Fuzzing = 6,
}

@(rodata)
ROOT_PROCEDURE_NAMES := [Root_Procedure]string {
	.None              = "",
	.Input             = "input",
	.Display           = "display",
	.Settings          = "settings",
	.Unlock            = "unlock",
	.Shortage          = "shortage",
	.Operation_Fuzzing = OPERATION_FUZZING_NAME,
}

// root_procedure_of gives the procedure of the root service that starts a
// name, or None.
root_procedure_of :: proc "contextless" (name: string) -> Root_Procedure {
	if name == "" {
		return .None
	}
	for procedure in Root_Procedure {
		if ROOT_PROCEDURE_NAMES[procedure] == name {
			return procedure
		}
	}
	return .None
}
// The bytes of the name of a module in a row, with zero bytes after it: the
// size of the name of an entry of the boot image.
MODULE_NAME_SIZE :: 32
// The restarts of one row at most, in its restart window.
RESTART_LIMIT :: 16

// stop_restarts says if a stop of the process of a row starts the row again,
// while it has restarts left (src/md/features/start_policy.md, "The
// subtle points"). A process that stopped itself with `Done`
// finished its work, and one that stopped with `Refused` would get the same
// input again: neither restarts. Each other stop restarts. The outcome
// passed the border of `op.stop_of_words`, so it is not `None` only for a
// stop of the process itself.
//
// Example: `stop_restarts(.Done)` is false; `stop_restarts(.None)`, for a
// fault or a stop by a holder, is true.
stop_restarts :: proc "contextless" (outcome: op.Stop_Outcome) -> bool {
	switch outcome {
	case .Done, .Refused:
		return false
	case .None, .Failed, .Stopped_On_Request:
	}
	return true
}

// The restarts that one row took, for its restart bound
// (src/md/features/supervision.md, "The restart bound"). The zero value is
// a row that has not restarted yet.
Restart_Window :: struct {
	// The times of the restarts inside the window, in milliseconds of the
	// clock of the system, oldest first from first_index. A row with no
	// window keeps no time: only taken counts.
	times_milliseconds: [RESTART_LIMIT]u64,
	first_index:        u32,
	taken:              u32, // The restarts that still count against the bound.
}

// restart_window_take decides one restart of a row with restart_count
// restarts in a window of restart_window_seconds, at the time
// now_milliseconds. With a window of 0 the count holds for the whole run
// and now_milliseconds is not read, so the caller passes 0 and reads no
// clock. With a window, a restart counts while its age is below the
// window; a time before a kept time (a clock that went back) counts as age
// 0, so no subtraction wraps. allowed: the row starts again, and the
// restart is counted. restarts_left: what the window still allows after
// this decision. A count past RESTART_LIMIT is refused, as the border of
// the list refuses it.
//
// Example: restart_count 5, window 60: a 6th restart within 60000 ms of
// the first is refused; at 60000 ms after the first it is allowed.
restart_window_take :: proc "contextless" (window: ^Restart_Window, restart_count: u32, restart_window_seconds: u32, now_milliseconds: u64) -> (allowed: bool, restarts_left: u32) {
	if restart_count > RESTART_LIMIT {
		return false, 0
	}
	if restart_window_seconds != 0 {
		window_milliseconds := u64(restart_window_seconds) * 1000
		for window.taken > 0 {
			oldest := window.times_milliseconds[window.first_index]
			if now_milliseconds <= oldest || now_milliseconds - oldest < window_milliseconds {
				break
			}
			window.first_index = (window.first_index + 1) % RESTART_LIMIT
			window.taken -= 1
		}
	}
	if window.taken >= restart_count {
		return false, 0
	}
	if restart_window_seconds != 0 {
		window.times_milliseconds[(window.first_index + window.taken) % RESTART_LIMIT] = now_milliseconds
	}
	window.taken += 1
	return true, restart_count - window.taken
}

// What the starter of a row does at a stop of its process.
Row_Stop_Step :: enum u8 {
	Silent        = 0, // A row with no restart that stays stopped: the line of the root service is its one line.
	Not_Restarted = 1, // The row stopped itself with Done or Refused.
	Past_Bound    = 2, // Past its restart bound, and the machine is usable without it: the row stays stopped.
	Escalate      = 3, // A needed row past its restart bound: the machine is no longer usable.
	Restarted     = 4,
	// A needed row past its restart bound whose last stop the principal
	// asked: the principal closed its window, so the row stays stopped and
	// the machine stays usable.
	Closed_By_Principal = 5,
}

// Who asked the stop of the process of a row, as the root service knows
// it (root_ring.Root_Command.Row_Stop_Asker). The word crosses the root
// ring: stop_asker_of_word is its border.
Stop_Asker :: enum u64 {
	// The process itself, a fault, the kernel, the root service, the stop
	// of a terminal that ends its writer, or a process with the right Stop.
	Not_A_Principal = 0,
	// The principal closed the window of the process, or the window of the
	// terminal that it writes in.
	Principal       = 1,
}

// stop_asker_of_word reads the word of a completion of Row_Stop_Asker: a
// word that names no member gives false.
stop_asker_of_word :: proc "contextless" (word: u64) -> (Stop_Asker, bool) {
	return enum_word.member_of_word(Stop_Asker, word)
}

// stop_asker_of_answer gives the asker that a completion of Row_Stop_Asker
// names. A refused command or a word that names no member is no close:
// the stop then escalates as each stop that the principal did not ask.
stop_asker_of_answer :: proc "contextless" (succeeded: bool, word: u64) -> Stop_Asker {
	asker, known := stop_asker_of_word(word)
	if !succeeded || !known {
		return .Not_A_Principal
	}
	return asker
}

// Plan value: a start policy asks again for a row that the root service
// refused because a process of its module, which runs once on the machine,
// stops, each 1000 ms of the clock of the system until it starts. The stop
// that it waits for is one that outlived the hang bound of the rescue, so
// the row is no row of a quick start; one Start each second costs the root
// service one command.
BUSY_ROW_RETRY_MILLISECONDS :: 1000

// row_start_waits says whether the refusal of the Start of a row is the
// refusal of a module that runs once while a process of its file stops
// (the outcome Callee_Busy with module.PROCESSES_STOPS_RECORD_VALUE): the
// row starts once that process ends, and the start policy asks again
// (src/md/features/start_policy.md, "A module that runs once on the
// machine"). Each other refusal is a row that did not start.
row_start_waits :: proc "contextless" (outcome: call_outcome.Call_Outcome, values: [7]u64) -> bool {
	record := errors.completion_record(values)
	return outcome == .Callee_Busy && record.unit == i64(errors.Unit.Processes) && record.value == module.PROCESSES_STOPS_RECORD_VALUE
}

// Waiting state of one start row whose Start or reader row waits for a
// stopping one-on-the-machine process. Zero value: not waiting.
Busy_Wait :: struct {
	waiting:       bool,
	logged:        bool,
	next_retry_at: u64,
}

// busy_wait_begin records a waiting refusal at time now: returns true once
// per waiting episode so the caller logs the refusal once, and schedules
// the next retry after BUSY_ROW_RETRY_MILLISECONDS.
busy_wait_begin :: proc "contextless" (wait: ^Busy_Wait, now: u64) -> (should_log: bool) {
	should_log = !wait.logged
	wait.waiting = true
	wait.logged = true
	wait.next_retry_at = now > max(u64) - BUSY_ROW_RETRY_MILLISECONDS ? max(u64) : now + BUSY_ROW_RETRY_MILLISECONDS
	return should_log
}

// busy_wait_clear ends a waiting episode after the row starts or stops
// waiting for a busy predecessor.
busy_wait_clear :: proc "contextless" (wait: ^Busy_Wait) {
	wait^ = {}
}

// busy_wait_record updates wait after a refusal: when waits is true, starts
// or continues a waiting episode and returns true once per episode; when
// waits is false, clears wait and returns true so the caller logs the error.
busy_wait_record :: proc "contextless" (wait: ^Busy_Wait, waits: bool, now: u64) -> (should_log: bool) {
	if !waits {
		busy_wait_clear(wait)
		return true
	}
	return busy_wait_begin(wait, now)
}

// busy_wait_due reports whether a waiting row is due to retry at time now.
busy_wait_due :: proc "contextless" (wait: Busy_Wait, now: u64) -> bool {
	return wait.waiting && now >= wait.next_retry_at
}

// busy_wait_wake folds a row's retry time into the earliest wait deadline.
busy_wait_wake :: proc "contextless" (earliest: u64, wait: Busy_Wait) -> u64 {
	if !wait.waiting {
		return earliest
	}
	return min(earliest, wait.next_retry_at)
}

// principal_close_cause_allowed says whether cause is a clean or holder stop
// after a principal close: any fault cause still escalates.
principal_close_cause_allowed :: proc "contextless" (cause: op.Stop_Cause) -> bool {
	switch cause {
	case .Holder, .Itself, .Last_Thread_Ended:
		return true
	case .None, .Handles_Closed, .Fault, .Not_Committed, .Cannot_Return, .Fault_Unanswered:
		return false
	}
	return false
}

// row_stop_step decides the stop of the process of a row with the stop
// cause and outcome: no restart after Done or Refused, then the restart
// bound of restart_window_take, then the mark of the row past the bound
// (src/md/features/supervision.md, "A holder that stops in a loop, and the
// escalation"). A row with no restart that stays stopped is Silent, unless
// it is needed; a needed row escalates past its bound, unless the root
// service says that the principal closed it and the stop cause is Holder,
// Itself or Last_Thread_Ended: any fault cause still escalates. It calls
// clock only for a row with a restart window, so a row with none never
// reads the time. restarts_left: what the window allows after a restart.
row_stop_step :: proc "contextless" (row: ^Start_Row, window: ^Restart_Window, asker: Stop_Asker, cause: op.Stop_Cause, outcome: op.Stop_Outcome, clock: proc "contextless" () -> u64) -> (step: Row_Stop_Step, restarts_left: u32) {
	if !stop_restarts(outcome) {
		return row.restart_count == 0 ? .Silent : .Not_Restarted, 0
	}
	now: u64
	if row.restart_window_seconds != 0 {
		now = clock()
	}
	allowed, left := restart_window_take(window, row.restart_count, row.restart_window_seconds, now)
	switch {
	case allowed:
		return .Restarted, left
	case row.usable_mark == .Needed && asker == .Principal && principal_close_cause_allowed(cause):
		return .Closed_By_Principal, 0
	case row.usable_mark == .Needed:
		return .Escalate, 0
	case row.restart_count == 0:
		return .Silent, 0
	}
	return .Past_Bound, 0
}

// A part of the machine that a row can need. The member is the bit of the
// part in a word of Machine_Parts.
Machine_Part :: enum u8 {
	Screen         = 0, // The framebuffer of the firmware, with its size.
	Data_Disk      = 1,
	Scratch_Disk   = 2, // The disk of the measures.
	Network_Device = 3,
	Sound_Device   = 4,
	Entropy_Device = 5,
	Tpm            = 6, // The TPM into which the boot program measured the system.
	// No member for the PS/2 controller: the input service reads its
	// absence at its status port, as the one reader of it, and stops with
	// its line (src/md/features/missing_hardware.md).
}
Machine_Parts :: bit_set[Machine_Part;u64]

// first_part gives the first part of a set, in the order of the members,
// for the line of a row that a missing part leaves out; Screen for an
// empty set, which names no missing part.
first_part :: proc "contextless" (parts: Machine_Parts) -> Machine_Part {
	for part in Machine_Part {
		if part in parts {
			return part
		}
	}
	return .Screen
}

// The words of the parts in a sentence of the log.
@(rodata)
PART_NAMES := [Machine_Part]string {
	.Screen         = "screen",
	.Data_Disk      = "data disk",
	.Scratch_Disk   = "disk of the measures",
	.Network_Device = "network device",
	.Sound_Device   = "sound device",
	.Entropy_Device = "entropy device",
	.Tpm            = "TPM",
}

// What the start policy does with a row when a part that the row needs is
// absent.
// The zero value is the rule of a row that names no rule: no start, the
// safe one. A word past the members is still refused at the border.
Absent_Part_Rule :: enum u32 {
	Not_Started    = 0, // No start, with one line.
	Started_Anyway = 1,
}

// Whether the machine is usable without the process of a row.
Usable_Mark :: enum u32 {
	Not_Needed = 0,
	Needed     = 1, // The start policy sends Machine_Usable only when this row runs, or did not start because its part is absent.
}

// The header of a list, then row_count records of Row_Record, then
// wiring_count records of Wiring_Row_Record.
List_Header :: struct {
	format:       format_header.Header, // The row Start_List of format_header.
	row_count:    u32,
	wiring_count: u32,
	// The pages that the wiring rows cost the budget of the start policy,
	// and the place of the rows in its memory: the tool writes them
	// (wiring_pages_of_list, list_table_pages), and the root service adds
	// them to the budget of the start policy. 0 with no wiring row.
	wiring_pages: u32,
}
#assert(size_of(List_Header) == 24)

// One wiring row as the list holds it. The writer is the start row
// writer_row, the end Child of the Start that applies the row; the reader
// is the end Started, and wiring.reader_handle names its start row from 1,
// which comes before writer_row. A start list lends no memory, so the row
// has no terms and no condition.
Wiring_Row_Record :: struct {
	writer_row: u32, // The start row of the writer, from 1.
	reserved:   u32, // 0.
	wiring:     output.Wiring, // terms_offset 0; terms_count 0, or START_LIST_TERMS_BYTES with terms.
	// The terms of the row, which the start policy writes after the lent
	// handles of the list of its start: the terms of an audit space of the
	// collector. Zero bytes with no terms.
	terms:      [START_LIST_TERMS_BYTES]u8,
}
#assert(size_of(Wiring_Row_Record) == 104)

// The bytes of the terms of a wiring row: the size of the terms of a space
// of the collector (wide_grants.Space_Terms).
START_LIST_TERMS_BYTES :: 32

// One wiring row after the border.
Wiring_Row :: struct {
	writer_row: int, // The index of the start row of the writer, from 0.
	reader_row: int, // The index of the start row of the reader, from 0: before writer_row.
	wiring:     output.Wiring, // As the list holds it: reader_handle is reader_row + 1.
	terms:      [START_LIST_TERMS_BYTES]u8, // wiring.terms_count says if the row has terms.
}

// A list after its border: its start rows, then its wiring rows.
List :: struct {
	rows:         [ROW_CAPACITY]Start_Row,
	row_count:    int,
	wirings:      []Wiring_Row, // In memory of the reader, of list_wiring_count rows at least.
	wiring_count: int,
	// The parts of the machine parts page, which list_parts_take keeps: a
	// start carries a screen of memory only on a machine with no screen.
	page_parts:   Machine_Parts,
	wiring_pages: u64, // What the header says that the wiring rows cost the start policy.
}

// list_wiring_count gives the wiring rows that the header of a list counts,
// so that its reader sizes their place before list_read: at most the rows
// that the bytes can hold, so a header that counts more makes the reader
// pay for no more than the list. 0 for bytes that hold no header;
// list_read checks the rest.
list_wiring_count :: proc "contextless" (bytes: []u8) -> (count: int) {
	if len(bytes) < size_of(List_Header) {
		return 0
	}
	header: List_Header
	intrinsics.mem_copy_non_overlapping(&header, raw_data(bytes), size_of(List_Header))
	rows_bytes := min(int(header.row_count), ROW_CAPACITY) * size_of(Row_Record)
	after_rows := max(len(bytes) - size_of(List_Header) - rows_bytes, 0)
	return min(int(header.wiring_count), after_rows / size_of(Wiring_Row_Record))
}

// list_starter_facts gives what the starter of the start policy reads in a
// list, with no table: the audits of its wiring rows (rows with the terms of
// an audit space) and the pages that its header says that its wirings cost.
// ok is false for bytes that are no whole list of this version; the start
// policy then refuses the list through list_read.
list_starter_facts :: proc "contextless" (bytes: []u8) -> (audits: int, wiring_pages: u64, ok: bool) {
	if len(bytes) < size_of(List_Header) {
		return 0, 0, false
	}
	header: List_Header
	intrinsics.mem_copy_non_overlapping(&header, raw_data(bytes), size_of(List_Header))
	if !format_header.accepted(format_header.header_check(header.format, .Start_List)) || header.row_count > ROW_CAPACITY || len(bytes) != list_size(int(header.row_count), int(header.wiring_count)) {
		return 0, 0, false
	}
	wirings_start := size_of(List_Header) + int(header.row_count) * size_of(Row_Record)
	for index in 0 ..< int(header.wiring_count) {
		record: Wiring_Row_Record
		intrinsics.mem_copy_non_overlapping(&record, raw_data(bytes[wirings_start + index * size_of(Wiring_Row_Record):]), size_of(Wiring_Row_Record))
		if record.wiring.terms_count == START_LIST_TERMS_BYTES {
			audits += 1
		}
	}
	return audits, u64(header.wiring_pages), true
}

// list_table_pages gives the pages of the place of count wiring rows in the
// memory of their reader.
list_table_pages :: proc "contextless" (count: int) -> u64 {
	return u64(count * size_of(Wiring_Row) + ring.PAGE_SIZE - 1) / ring.PAGE_SIZE
}

// One row as the list holds it: each field a word, which list_read reads.
Row_Record :: struct {
	module_name:   [MODULE_NAME_SIZE]u8, // Zero bytes after the name.
	needs:         u64, // A word of Machine_Parts.
	absent_rule:   u32, // A word of Absent_Part_Rule.
	usable_mark:   u32, // A word of Usable_Mark.
	restart_count: u32, // At most RESTART_LIMIT, and not 0 with a window.
	// Seconds of the clock of the system. 0: the whole run of the machine,
	// so a row that names no window never reads the clock.
	restart_window_seconds: u32,
	// The row of the holder of Display only: the size of a screen of memory
	// on a machine with no screen (src/md/features/screen_of_memory.md).
	// 0 x 0: no screen of memory.
	screen_of_memory_width:  u32,
	screen_of_memory_height: u32,
}
#assert(size_of(Row_Record) == 64)

// One row after the border: its words are members.
Start_Row :: struct {
	module_name:            [MODULE_NAME_SIZE]u8,
	name_length:            int,
	needs:                  Machine_Parts,
	absent_rule:            Absent_Part_Rule,
	usable_mark:            Usable_Mark,
	restart_count:          u32,
	restart_window_seconds: u32, // 0: the whole run.
	// The size of a screen of memory of the row display; 0 x 0: none.
	screen_of_memory_width:  u32,
	screen_of_memory_height: u32,
}

// row_name gives the name of the module of a row.
row_name :: proc "contextless" (row: ^Start_Row) -> string {
	return string(row.module_name[:row.name_length])
}

// What list_read refuses, with the row that it names when the fault is in
// a row.
List_Problem :: enum u8 {
	None                = 0,
	Too_Short           = 1, // Fewer bytes than the header, or than the rows that it counts.
	Wrong_Magic         = 2,
	Wrong_Version       = 3,
	No_Row              = 4,
	Too_Many_Rows       = 5, // Past ROW_CAPACITY.
	Bytes_After_Rows    = 6, // More bytes than the header and the rows.
	Bad_Name            = 7, // No byte, a byte that is not a-z, 0-9 or _, or a byte after the zero bytes.
	Unknown_Part        = 8, // A bit of needs that names no Machine_Part.
	Unknown_Rule        = 9,
	Unknown_Mark        = 10,
	Reserved_Not_Zero   = 11,
	Restarts_Past_Limit = 12,
	Name_Twice          = 13, // Two rows of one module: one start of each name.
	// The wiring rows: place is the wiring row from 0.
	Too_Many_Wirings     = 14, // More wiring rows than the place that the reader gave them.
	Wiring_Row_Unknown   = 15, // A writer row of 0 or past the start rows.
	Wiring_Refused       = 16, // output.wiring_row_check refuses the wiring: its error record says the field.
	End_Not_Held         = 17, // A writer that is not Child, or a reader that is not Started: an end that the grant Start_Policy does not give.
	Wiring_Loops         = 18, // The reader row is the writer row: one process at both ends.
	Writer_Before_Reader = 19, // The reader row comes after the writer row: the writer would run before its reader.
	Log_Wired_Twice      = 20, // Two wiring rows wire the record output log of one writer row.
	Writer_Restarts      = 21, // The writer row of a wiring row has restarts: a restart applies its rows again, which a reader of one wiring refuses or not by its speed.
	// A start row again: place is the start row from 0.
	Window_Without_Restarts = 22, // A restart window on a row with no restart: a bound of nothing.
	Screen_Size_Not_Display = 23, // A size of a screen of memory on a row that is not the row display.
	Screen_Size_Refused     = 24, // A size of a screen of memory with one side 0, or outside the bounds of memory_screen.
	// A wiring row again.
	Bad_Terms               = 25, // Terms of another size, an offset of terms, terms that name no space Audit that keeps (wide_grants.server_audit_terms_valid), or bytes of terms in a row with no terms.
	// The header again.
	Bad_Wiring_Pages        = 26, // Wiring pages with no wiring row, or wiring rows with no page.
}

@(rodata)
LIST_PROBLEM_TEXTS := [List_Problem]string {
	.None                = "no fault",
	.Too_Short           = "it is shorter than its header and its rows",
	.Wrong_Magic         = "it does not start with the bytes STARTLST",
	.Wrong_Version       = "its version is not the version of this format",
	.No_Row              = "it has no row",
	.Too_Many_Rows       = "it has more rows than a list holds",
	.Bytes_After_Rows    = "it has bytes after its rows",
	.Bad_Name            = "a row has a module name that is not a name",
	.Unknown_Part        = "a row needs a part that names no part of the machine",
	.Unknown_Rule        = "a row has a rule for an absent part that names no rule",
	.Unknown_Mark        = "a row has a mark that is neither needed nor not needed",
	.Reserved_Not_Zero   = "a reserved word is not 0",
	.Restarts_Past_Limit = "a row has more restarts than a row holds",
	.Name_Twice          = "two rows name one module",
	.Too_Many_Wirings     = "it has more wiring rows than a list holds",
	.Wiring_Row_Unknown   = "a wiring row names no start row as its writer",
	.Wiring_Refused       = "a wiring row is refused by its border",
	.End_Not_Held         = "a wiring row names an end that no start policy holds",
	.Wiring_Loops         = "a wiring row has one start row at both ends",
	.Writer_Before_Reader = "a wiring row has its writer before its reader",
	.Log_Wired_Twice      = "two wiring rows wire the log of one row",
	.Writer_Restarts      = "a wiring row has a writer row with restarts",
	// A start row again.
	.Window_Without_Restarts = "a row has a restart window and no restart",
	.Screen_Size_Not_Display = "a row that is not the row display has a size of a screen of memory",
	.Screen_Size_Refused     = "a row has a size of a screen of memory outside 320 x 240 to 7680 x 4320",
	.Bad_Terms               = "a wiring row has terms of another size, terms that name no audit of what leaves a server, or bytes of terms with no terms",
	// The header again.
	.Bad_Wiring_Pages        = "its header gives pages of wirings with no wiring row, or wiring rows with no page",
}

// parts_of_word is the border of a word of Machine_Parts: a bit that names
// no member refuses the whole word.
parts_of_word :: proc "contextless" (word: u64) -> (parts: Machine_Parts, ok: bool) {
	known: u64
	for part in Machine_Part {
		known |= u64(1) << u64(part)
	}
	if word & ~known != 0 {
		return {}, false
	}
	return transmute(Machine_Parts)word, true
}

// name_valid says if the bytes of a name field are 1 to 31 bytes of a-z,
// 0-9 and _, then zero bytes only. It gives the length of the name.
name_valid :: proc "contextless" (field: ^[MODULE_NAME_SIZE]u8) -> (length: int, ok: bool) {
	for length < MODULE_NAME_SIZE && field[length] != 0 {
		character := field[length]
		if !(character >= 'a' && character <= 'z' || character >= '0' && character <= '9' || character == '_') {
			return 0, false
		}
		length += 1
	}
	if length == 0 || length == MODULE_NAME_SIZE {
		return 0, false
	}
	for index in length ..< MODULE_NAME_SIZE {
		if field[index] != 0 {
			return 0, false
		}
	}
	return length, true
}

// row_of_record is the border of one row: each word becomes its member, or
// the row is refused with the problem of its first wrong field.
row_of_record :: proc "contextless" (record: ^Row_Record) -> (row: Start_Row, problem: List_Problem) {
	length, named := name_valid(&record.module_name)
	if !named {
		return {}, .Bad_Name
	}
	needs, parts_known := parts_of_word(record.needs)
	if !parts_known {
		return {}, .Unknown_Part
	}
	rule, rule_known := enum_word.member_of_word(Absent_Part_Rule, u64(record.absent_rule))
	if !rule_known {
		return {}, .Unknown_Rule
	}
	mark, mark_known := enum_word.member_of_word(Usable_Mark, u64(record.usable_mark))
	if !mark_known {
		return {}, .Unknown_Mark
	}
	if record.restart_count > RESTART_LIMIT {
		return {}, .Restarts_Past_Limit
	}
	if record.restart_window_seconds != 0 && record.restart_count == 0 {
		return {}, .Window_Without_Restarts
	}
	width, height := record.screen_of_memory_width, record.screen_of_memory_height
	if width != 0 || height != 0 {
		if root_procedure_of(string(record.module_name[:length])) != .Display {
			return {}, .Screen_Size_Not_Display
		}
		if !memory_screen.size_in_bounds(u64(width), u64(height)) {
			return {}, .Screen_Size_Refused
		}
	}
	row = {module_name = record.module_name, name_length = length, needs = needs, absent_rule = rule, usable_mark = mark, restart_count = record.restart_count, restart_window_seconds = record.restart_window_seconds, screen_of_memory_width = width, screen_of_memory_height = height}
	return row, .None
}

// list_read is the border of a list: it copies each record out of bytes
// before it reads it, and gives the start rows and the wiring rows, or the
// problem and the place of the first row that it refuses: a start row for
// the problems of a start row, a wiring row for those of a wiring row. A
// wiring row that output.wiring_row_check refuses gives its error record
// too. A refused list gives no row: a start policy never starts half of a
// list.
// list_audit_count gives the wiring rows of a list that carry the terms of
// an audit space: the audits that the collector of the start policy keeps,
// whose memory its starter pays (src/md/features/wide_grants.md, "The
// starter pays for the audits"). A list that its border refuses has none.
list_audit_count :: proc "contextless" (list: ^List) -> (count: int) {
	for wiring in list.wirings[:list.wiring_count] {
		if wiring.wiring.terms_count == START_LIST_TERMS_BYTES {
			count += 1
		}
	}
	return count
}

// list_read reads a list through its border into list, its wiring rows
// into wirings, which holds list_wiring_count rows at least.
list_read :: proc "contextless" (bytes: []u8, list: ^List, wirings: []Wiring_Row) -> (problem: List_Problem, place: int, refusal: errors.Error_Record) {
	list^ = {wirings = wirings}
	problem, place, refusal = list_read_rows(bytes, list, true)
	if problem != .None {
		list^ = {wirings = wirings}
	}
	return
}

// list_rows_read reads the start rows of a list through the border of its
// header and of its rows into list, and leaves its wiring rows: the root
// service reserves the floor of the start of each row, and reads no
// wiring. The start policy reads the whole list (list_read), and refuses a
// list that this read takes for a fault of a wiring row.
list_rows_read :: proc "contextless" (bytes: []u8, list: ^List) -> (problem: List_Problem, place: int) {
	list^ = {}
	problem, place, _ = list_read_rows(bytes, list, false)
	if problem != .None {
		list^ = {}
	}
	return
}

@(private = "file")
list_read_rows :: proc "contextless" (bytes: []u8, list: ^List, with_wirings: bool) -> (problem: List_Problem, place: int, refusal: errors.Error_Record) {
	if len(bytes) < size_of(List_Header) {
		return .Too_Short, 0, {}
	}
	header: List_Header
	intrinsics.mem_copy_non_overlapping(&header, raw_data(bytes), size_of(List_Header))
	header_refusal := format_header.header_check(header.format, .Start_List).refusal
	switch {
	case header_refusal == .Other_Magic || header_refusal == .Truncated:
		return .Wrong_Magic, 0, {}
	case header_refusal == .Other_Version:
		return .Wrong_Version, 0, {}
	case header.row_count == 0:
		return .No_Row, 0, {}
	case header.row_count > ROW_CAPACITY:
		return .Too_Many_Rows, 0, {}
	case (header.wiring_count == 0) != (header.wiring_pages == 0):
		// Rows cost pages, and pages need rows.
		return .Bad_Wiring_Pages, 0, {}
	}
	row_count := int(header.row_count)
	wiring_count := int(header.wiring_count)
	whole := list_size(row_count, wiring_count)
	if len(bytes) < whole {
		return .Too_Short, 0, {}
	}
	if len(bytes) > whole {
		return .Bytes_After_Rows, 0, {}
	}
	// The bytes hold the rows: the place of the reader must too.
	if with_wirings && wiring_count > len(list.wirings) {
		return .Too_Many_Wirings, 0, {}
	}
	for index in 0 ..< row_count {
		record: Row_Record
		intrinsics.mem_copy_non_overlapping(&record, raw_data(bytes[size_of(List_Header) + index * size_of(Row_Record):]), size_of(Row_Record))
		row, row_problem := row_of_record(&record)
		if row_problem != .None {
			return row_problem, index, {}
		}
		for earlier in 0 ..< index {
			if row_name(&list.rows[earlier]) == row_name(&row) {
				return .Name_Twice, index, {}
			}
		}
		list.rows[index] = row
	}
	list.row_count = row_count
	if !with_wirings {
		return .None, 0, {}
	}
	wirings_start := size_of(List_Header) + row_count * size_of(Row_Record)
	for index in 0 ..< wiring_count {
		record: Wiring_Row_Record
		intrinsics.mem_copy_non_overlapping(&record, raw_data(bytes[wirings_start + index * size_of(Wiring_Row_Record):]), size_of(Wiring_Row_Record))
		wiring_row, wiring_problem, wiring_refusal := wiring_row_of_record(&record, index, row_count)
		if wiring_problem != .None {
			return wiring_problem, index, wiring_refusal
		}
		// One wiring list names the log of its child once: the wiring rows
		// of one writer row are the list of its start.
		for earlier in 0 ..< index {
			before := &list.wirings[earlier]
			if before.writer_row == wiring_row.writer_row && before.wiring.writer_stream == u32(output.Writer_Stream.Log) && wiring_row.wiring.writer_stream == u32(output.Writer_Stream.Log) {
				return .Log_Wired_Twice, index, {}
			}
		}
		// A restart of the writer applies its rows again while the ring
		// before it may still hold its reader: a record input of one
		// wiring is then refused or not by the speed of that reader.
		if list.rows[wiring_row.writer_row].restart_count > 0 {
			return .Writer_Restarts, index, {}
		}
		list.wirings[index] = wiring_row
	}
	list.wiring_count = wiring_count
	list.wiring_pages = u64(header.wiring_pages)
	return .None, 0, {}
}

// wiring_row_of_record is the border of one wiring row, index from 0, in a
// list of row_count start rows. It refuses, in this order: a reserved word
// that is not 0; a writer row of 0 or past the start rows; what
// output.wiring_row_check refuses, with its error record, the start rows
// as the lent handles and no byte for terms or a condition; a paired row;
// an end that the
// grant Start_Policy does not give; a reader row that is the writer row;
// and a reader row after the writer row.
@(private = "file")
wiring_row_of_record :: proc "contextless" (record: ^Wiring_Row_Record, index: int, row_count: int) -> (row: Wiring_Row, problem: List_Problem, refusal: errors.Error_Record) {
	if record.reserved != 0 {
		return {}, .Reserved_Not_Zero, {}
	}
	if record.writer_row == 0 || int(record.writer_row) > row_count {
		return {}, .Wiring_Row_Unknown, {}
	}
	// The terms are in the row: the start policy gives them their place.
	// The row holds no offset, and no byte of terms when it has none.
	has_terms := record.wiring.terms_count == START_LIST_TERMS_BYTES
	if record.wiring.terms_offset != 0 || (record.wiring.terms_count != 0 && !has_terms) || (!has_terms && record.terms != ([START_LIST_TERMS_BYTES]u8{})) {
		return {}, .Bad_Terms, {}
	}
	// Terms name a space Audit that keeps what leaves a server, and nothing
	// else: a kind, a forwarding, a bound or a size out of range is refused
	// here, not by the collector at the start of the machine.
	#assert(size_of(wide_grants.Space_Terms) == START_LIST_TERMS_BYTES)
	if has_terms && !wide_grants.server_audit_terms_valid(transmute(wide_grants.Space_Terms)record.terms) {
		return {}, .Bad_Terms, {}
	}
	// A list of 0 bytes: a condition needs bytes that a start list does not
	// lend, so the border refuses it. The terms are checked above, so the
	// generic check reads the row without them.
	plain := record.wiring
	plain.terms_count = 0
	checked, row_refusal, checked_ok := output.wiring_row_check(plain, u32(index + 1), .Start, u32(row_count), 0, 0)
	if !checked_ok {
		return {}, .Wiring_Refused, row_refusal
	}
	// A pair needs terms that ask to forward, which a start list cannot
	// carry, and the start policy sends the rows of one writer at a time,
	// so a number of a row of this list names no row of what it sends.
	if checked.paired_row != 0 {
		return {}, .Wiring_Refused, errors.error_make(.Bad_Value, .Wiring_Rows, i64(output.Wiring_Field.Paired_Row), i64(checked.paired_row), 0, i64(index + 1))
	}
	if checked.writer_end != .Child || checked.reader_end != .Started {
		return {}, .End_Not_Held, {}
	}
	if checked.reader_handle == record.writer_row {
		return {}, .Wiring_Loops, {}
	}
	if checked.reader_handle > record.writer_row {
		return {}, .Writer_Before_Reader, {}
	}
	return {writer_row = int(record.writer_row) - 1, reader_row = int(checked.reader_handle) - 1, wiring = record.wiring, terms = record.terms}, .None, {}
}

// list_size gives the bytes of a list of row_count start rows and
// wiring_count wiring rows.
list_size :: proc "contextless" (row_count: int, wiring_count: int = 0) -> int {
	return size_of(List_Header) + row_count * size_of(Row_Record) + wiring_count * size_of(Wiring_Row_Record)
}

// row_make gives the row of a module, for a writer of a list. ok is false
// for a name that list_read refuses.
row_make :: proc "contextless" (name: string, needs: Machine_Parts, absent_rule: Absent_Part_Rule, usable_mark: Usable_Mark, restart_count: u32 = 0, restart_window_seconds: u32 = 0, screen_of_memory_width: u32 = 0, screen_of_memory_height: u32 = 0) -> (row: Start_Row, ok: bool) {
	if len(name) == 0 || len(name) >= MODULE_NAME_SIZE {
		return {}, false
	}
	intrinsics.mem_copy_non_overlapping(&row.module_name[0], raw_data(name), len(name))
	length, named := name_valid(&row.module_name)
	if !named {
		return {}, false
	}
	row.name_length, row.needs, row.absent_rule, row.usable_mark, row.restart_count = length, needs, absent_rule, usable_mark, restart_count
	row.restart_window_seconds = restart_window_seconds
	row.screen_of_memory_width, row.screen_of_memory_height = screen_of_memory_width, screen_of_memory_height
	return row, true
}

// list_write writes the records of rows and of wirings into bytes, which
// holds list_size(len(rows), len(wirings)) bytes or more. ok is false when
// it does not, or for more rows than a list holds. It writes the words;
// list_read is the check.
list_write :: proc "contextless" (rows: []Start_Row, wirings: []Wiring_Row_Record, bytes: []u8, wiring_pages: u32 = 0) -> (size: int, ok: bool) {
	if len(rows) > ROW_CAPACITY || u64(len(wirings)) > u64(max(u32)) || len(bytes) < list_size(len(rows), len(wirings)) {
		return 0, false
	}
	header := List_Header{format = format_header.header_of(.Start_List), row_count = u32(len(rows)), wiring_count = u32(len(wirings)), wiring_pages = wiring_pages}
	intrinsics.mem_copy_non_overlapping(raw_data(bytes), &header, size_of(List_Header))
	for &row, index in rows {
		record := Row_Record {
			module_name            = row.module_name,
			needs                  = transmute(u64)row.needs,
			absent_rule            = u32(row.absent_rule),
			usable_mark            = u32(row.usable_mark),
			restart_count          = row.restart_count,
			restart_window_seconds = row.restart_window_seconds,
			screen_of_memory_width  = row.screen_of_memory_width,
			screen_of_memory_height = row.screen_of_memory_height,
		}
		intrinsics.mem_copy_non_overlapping(raw_data(bytes[size_of(List_Header) + index * size_of(Row_Record):]), &record, size_of(Row_Record))
	}
	wirings_start := size_of(List_Header) + len(rows) * size_of(Row_Record)
	for &record, index in wirings {
		intrinsics.mem_copy_non_overlapping(raw_data(bytes[wirings_start + index * size_of(Wiring_Row_Record):]), &record, size_of(Wiring_Row_Record))
	}
	return list_size(len(rows), len(wirings)), true
}

// The page tables that the start policy makes when it maps its list page:
// a table of each of the three levels under the first one, at most. The
// sides of a wiring map its ring, and their budgets pay those tables; the
// start policy maps no ring.
LIST_PAGE_TABLE_PAGES :: 3

// The pages that each list with a wiring row costs the budget of its start
// policy, whatever its rows: the list page and its page tables, the wiring
// ring that the root service gives the start policy with it, and one
// wiring page.
WIRING_PAGES_OF_THE_ASKER :: output.WIRING_LIST_PAGES_MOST + LIST_PAGE_TABLE_PAGES + output.WIRING_RING_PAGES + 1

// wiring_pages_of_row gives the pages of one wiring row: its ring of
// capacity compartments (0: the default) for a record of record_size
// bytes, its end page, and its description file at its largest. 0: no
// ring has this record size.
wiring_pages_of_row :: proc "contextless" (capacity: u32, record_size: u32) -> u64 {
	compartment := output.compartment_size(record_size)
	if compartment == 0 {
		return 0
	}
	ring_capacity := capacity == 0 ? output.WIRING_CAPACITY_DEFAULT : capacity
	return ring.compartment_pages(ring_capacity, compartment) + 1 + output.DESCRIPTION_FILE_BYTES_MOST / ring.PAGE_SIZE
}

// wiring_pages_of_list gives the pages of the wirings of a list: 0 with no
// row, else the pages of the asker and the pages of each row, whose record
// sizes are record_sizes in the order of the wiring rows. ok is false when
// the counts differ, or a row has a size that no ring takes.
wiring_pages_of_list :: proc "contextless" (list: ^List, record_sizes: []u32) -> (pages: u64, ok: bool) {
	if len(record_sizes) != list.wiring_count {
		return 0, false
	}
	if list.wiring_count == 0 {
		return 0, true
	}
	pages = WIRING_PAGES_OF_THE_ASKER + list_table_pages(list.wiring_count)
	for &wiring_row, index in list.wirings[:list.wiring_count] {
		row_pages := wiring_pages_of_row(wiring_row.wiring.capacity, record_sizes[index])
		if row_pages == 0 {
			return 0, false
		}
		pages += row_pages
	}
	return pages, true
}

// screen_of_memory_of_list gives the size of the screen of memory that the
// row display of a list gives, or 0 x 0.
screen_of_memory_of_list :: proc "contextless" (list: ^List) -> (width, height: u32) {
	for &row in list.rows[:list.row_count] {
		if root_procedure_of(row_name(&row)) == .Display {
			return row.screen_of_memory_width, row.screen_of_memory_height
		}
	}
	return 0, 0
}

// parts_for_rows keeps the parts of the machine parts page in the list,
// for row_screen_of_memory, and gives the parts that its rows see: they, and the part Screen on a machine with no
// screen when the row display gives a screen of memory. The page still
// says "no screen"; the screen of memory is a screen for each row that
// needs one (src/md/features/screen_of_memory.md, "The start row gives the
// size").
parts_for_rows :: proc "contextless" (list: ^List, parts: Machine_Parts) -> Machine_Parts {
	list.page_parts = parts
	if .Screen in parts {
		return parts
	}
	if width, height := screen_of_memory_of_list(list); width != 0 && height != 0 {
		return parts + {.Screen}
	}
	return parts
}

// row_screen_of_memory gives the size that the start of a row carries: the
// size of the row display on a machine with no screen (the parts of the
// page that parts_for_rows kept), else 0 x 0.
row_screen_of_memory :: proc "contextless" (list: ^List, row: ^Start_Row) -> (width, height: u32) {
	if .Screen in list.page_parts || root_procedure_of(row_name(row)) != .Display {
		return 0, 0
	}
	return row.screen_of_memory_width, row.screen_of_memory_height
}

// wiring_pages_of_records gives the pages of wiring rows before they are a
// list, as wiring_pages_of_list gives them after: the writer of a list
// writes them in its header.
wiring_pages_of_records :: proc "contextless" (records: []Wiring_Row_Record, record_sizes: []u32) -> (pages: u64, ok: bool) {
	if len(record_sizes) != len(records) {
		return 0, false
	}
	if len(records) == 0 {
		return 0, true
	}
	pages = WIRING_PAGES_OF_THE_ASKER + list_table_pages(len(records))
	for &record, index in records {
		row_pages := wiring_pages_of_row(record.wiring.capacity, record_sizes[index])
		if row_pages == 0 {
			return 0, false
		}
		pages += row_pages
	}
	return pages, true
}

// list_has_usable_row says if a list has a row with the mark Needed: with
// none, the start policy would send Machine_Usable with no principal able
// to reach the machine, so the tool refuses such a rescue list.
list_has_usable_row :: proc "contextless" (rows: []Start_Row) -> bool {
	for &row in rows {
		if row.usable_mark == .Needed {
			return true
		}
	}
	return false
}

// Whether the root service wrote the machine parts page. A page of zero
// bytes is a page that nobody wrote, not a machine with no part.
Parts_Page_State :: enum u32 {
	Not_Written = 0,
	Written     = 1,
}

// The machine parts page. The root service writes it once, before the
// start policy starts. It lives in memory between two modules of one boot
// image, so it has no format header (src/md/data/format_headers.md).
Machine_Parts_Page :: struct {
	state:         u32, // The word of a Parts_Page_State.
	reserved:      u32, // 0.
	present:       u64, // A word of Machine_Parts: the parts that the root service found.
	screen_width:  u32, // Pixels. 0 with no screen.
	screen_height: u32,
}
#assert(size_of(Machine_Parts_Page) <= PAGE_SIZE)

// parts_page_read is the border of the machine parts page: it copies the
// page, then reads the copy. A page that is not Written, a state word that
// names no state, a reserved word that is not 0, a bit that names no part,
// or a size that disagrees with the screen bit is refused whole.
parts_page_read :: proc "contextless" (page: rawptr) -> (parts: Machine_Parts, screen_width, screen_height: u32, ok: bool) {
	copied: Machine_Parts_Page
	intrinsics.mem_copy_non_overlapping(&copied, page, size_of(Machine_Parts_Page))
	state, state_known := enum_word.member_of_word(Parts_Page_State, u64(copied.state))
	if !state_known || copied.reserved != 0 {
		return {}, 0, 0, false
	}
	switch state {
	case .Not_Written:
		return {}, 0, 0, false
	case .Written:
	}
	known_parts, parts_known := parts_of_word(copied.present)
	if !parts_known {
		return {}, 0, 0, false
	}
	parts = known_parts
	sized := copied.screen_width != 0 && copied.screen_height != 0
	unsized := copied.screen_width == 0 && copied.screen_height == 0
	if .Screen in parts && !sized || .Screen not_in parts && !unsized {
		return {}, 0, 0, false
	}
	return parts, copied.screen_width, copied.screen_height, true
}

// parts_page_write is for the root service: the page of these parts.
parts_page_write :: proc "contextless" (page: ^Machine_Parts_Page, parts: Machine_Parts, screen_width, screen_height: u32) {
	page^ = {state = u32(Parts_Page_State.Written), present = transmute(u64)parts, screen_width = screen_width, screen_height = screen_height}
}
