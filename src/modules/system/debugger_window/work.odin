package debugger_window

import "modus:contract/call_outcome"
import "modus:contract/errors"
import "modus:contract/isolated"
import "modus:contract/module"
import "modus:contract/ring"
import "modus:contract/value_kinds"
import "modus:interface"
import "modus:sentence"
import "modus:system"

// The side of the job: each call of the service runs here, on the worker
// thread of interface.Background_Work, never on the thread of the window
// (src/md/features/debugger_window.md, "No call on the thread of the
// window"). The job reads job_request and writes job_view; the window
// touches neither between the ask and the take. The record `service` is
// the job's alone: the window never reads it.

// What a job does: read the tables again, or run one act of the queue.
Job_Kind :: enum u8 {
	Read_Again,
	Act,
}

Job_Request :: struct {
	kind: Job_Kind,
	act:  Queued_Act,
}

// The connection to the service, and what the start of the first job
// found. Only the job reads and writes it, but for the two handles that
// the window writes before its first ask.
Service :: struct {
	image_handle:   system.Handle, // The grant Image.
	image_size:     u64,
	root_handle:    system.Handle, // The grant of the root ring.
	checked:        bool, // The boot image holds the service, and each record has the size of its description.
	broken:         bool, // The check failed: no later job tries again.
	file:           []u8, // The file of the service in the boot image: the description of its exports.
	export_indexes: [Export]u32,
	requests:       ring.Ring,
	connection:     system.Call_Connection,
	connected:      bool,
	lost:           bool, // A connection was lost: the next one says that the service answers again.
	connect_tag:    u32,
	// The last sentence of a refusal that the log has: a read again that
	// fails each period writes its line once.
	last_refusal:   [STATUS_BYTES]u8,
	last_count:     int,
}

service: Service
job_request: Job_Request
job_view: Debugger_View
work: interface.Background_Work

// The rows of an export whose rows a job reads again: they live in the
// memory of the module, never on the stack of the worker.
event_rows: [EVENT_ROWS]Event_Row
scratch_rows: [THREAD_ROWS]Thread_Row

// debugger_job runs one job on the worker: it reaches the service first
// when no connection is open, then reads or acts.
debugger_job :: proc "contextless" (parameter: rawptr) {
	view := &job_view
	view.place_taken = false
	if !service_reach(view) {
		return
	}
	switch job_request.kind {
	case .Read_Again:
		read_again(view)
	case .Act:
		act_run(view, &job_request.act)
	}
}

// read_again reads the tables of the attached process, or the list of the
// processes with none attached.
read_again :: proc "contextless" (view: ^Debugger_View) {
	if view.attached {
		tables_read(view)
	} else {
		processes_read(view)
	}
}

// service_reach checks the service once, then opens a connection when
// none is open. false: the service cannot be called now; the status line
// says why.
service_reach :: proc "contextless" (view: ^Debugger_View) -> bool {
	if service.broken {
		return false
	}
	if !service.checked {
		if problem := service_check(); problem != "" {
			service.broken = true
			view.reached = false
			status_set(view, true, problem)
			system.log_fact(.Info, Service_Not_Reached{problem = value_kinds.text_field(problem, SERVICE_PROBLEM_FIELD_BYTES)})
			return false
		}
		service.checked = true
	}
	if service.connected {
		return true
	}
	service.connect_tag += 1
	refused: ring.Record
	connection, outcome := system.service_connection(&service.requests, service.connect_tag, "debugger", &refused)
	if outcome != .Succeeded {
		view.reached = false
		buffer: [STATUS_BYTES]u8
		writer := sentence.Writer{buffer = buffer[:]}
		sentence.write_part(&writer, "the root service gave no connection to the service debugger: ")
		record := errors.completion_record(refused.values)
		if record.kind != i64(errors.Kind.None) {
			sentence.call_failure_text(&writer, outcome, &record, "", "")
		} else {
			sentence.write_part(&writer, sentence.kernel_outcome_text(outcome))
		}
		refusal_say(view, sentence.written(&writer))
		return false
	}
	service.connection, service.connected = connection, true
	view.reached = true
	if service.lost {
		service.lost = false
		status_set(view, false, "the service debugger answers again")
	}
	service.last_count = 0
	system.log_fact(.Info, Window_Ready{exports = u64(len(Export))})
	return true
}

// service_check maps the boot image, finds each export that the window
// calls, compares the size of each record of its rows with the description
// of the service, and opens the root ring. It gives the reason of a
// failure.
service_check :: proc "contextless" () -> (problem: string) {
	image: []u8
	if address, status := system.memory_map(service.image_handle, {}); status == .Succeeded {
		image = ([^]u8)(address)[:service.image_size]
	}
	service.file = system.image_find(image, "debugger")
	if service.file == nil {
		return "the boot image has no module debugger"
	}
	for export in Export {
		index := module.export_find(service.file, export_names[export])
		function, described := module.function(service.file, index)
		if index == 0 || !described {
			return "the service debugger has no export that this window calls"
		}
		record, has_record := module.record_type(service.file, function.result_detail)
		if !has_record || record.size != export_row_sizes[export] {
			return "a record of the service debugger has another size than in this window"
		}
		service.export_indexes[export] = index
	}
	if service.root_handle == 0 {
		return "this process has no ring to the root service"
	}
	status: call_outcome.Call_Outcome
	service.requests, status = system.ring_open(service.root_handle, receive_handles = true)
	if status != .Succeeded {
		return "the ring to the root service does not open"
	}
	return ""
}

// connection_lost ends a connection that a call left in doubt. The
// debugging of the window ended with it: the service forgets a caller
// whose connection ends, so the window shows no process attached.
connection_lost :: proc "contextless" (view: ^Debugger_View) {
	system.call_connection_end(&service.connection)
	service.connected, service.lost = false, true
	view.reached = false
	view.attached = false
	view_tables_clear(view)
	view.memory_place_count = 0
	view.process_count = 0
}

// refusal_say puts the sentence of a refusal on the status line, and on
// the log when it is new.
refusal_say :: proc "contextless" (view: ^Debugger_View, text: string) {
	status_set(view, true, text)
	if text != string(service.last_refusal[:service.last_count]) {
		service.last_count = copy(service.last_refusal[:], text)
		system.log_fact(.Info, Call_Refused{}, text)
	}
}

// call runs one export of the service with the answer bound, and copies
// the rows of its result. It gives the count of the rows. false: the
// service refused, or the call did not come back; the status line has the
// sentence of its error record.
call :: proc "contextless" (view: ^Debugger_View, export: Export, arguments: []isolated.Argument, rows: []u8) -> (count: int, ok: bool) {
	if !service.connected {
		return 0, false
	}
	error: errors.Error_Record
	deadline := system.answer_deadline(system.time())
	result, outcome := system.call_isolated(&service.connection, service.file, service.export_indexes[export], arguments, &error, false, rows, deadline)
	if outcome != .Succeeded {
		buffer: [STATUS_BYTES]u8
		writer := sentence.Writer{buffer = buffer[:]}
		sentence.export_error_text(&writer, service.file, service.export_indexes[export], "debugger", &error, outcome)
		if system.connection_to_renew(outcome) {
			connection_lost(view)
		}
		refusal_say(view, sentence.written(&writer))
		return 0, false
	}
	return int(result), true
}

// A status line kept across a read that can fail: a read again of the
// tables must not hide what the last act of the developer did. A lost
// connection is the one failure that the status line keeps: the window
// shows no process after it, and says why.
Status_Kept :: struct {
	text:   [STATUS_BYTES]u8,
	count:  int,
	failed: bool,
}

status_keep :: proc "contextless" (view: ^Debugger_View) -> (kept: Status_Kept) {
	copy(kept.text[:], view.status_text[:view.status_count])
	kept.count, kept.failed = view.status_count, view.status_failed
	return
}

status_restore :: proc "contextless" (view: ^Debugger_View, kept: ^Status_Kept) {
	if !service.connected {
		return
	}
	copy(view.status_text[:], kept.text[:kept.count])
	view.status_count, view.status_failed = kept.count, kept.failed
}

// processes_read reads the list of the processes that this window can
// debug.
processes_read :: proc "contextless" (view: ^Debugger_View) {
	count, ok := call(view, .Processes, nil, bytes_of(view.process_rows[:]))
	if !ok {
		view.process_count = 0
		return
	}
	view.process_count = clamp(count, 0, PROCESS_ROWS)
}

// tables_read reads the threads again, then the stack, the variables and
// the source line of the chosen thread and frame, and the memory view. A
// thread that runs has none of the three first; the memory of a process
// is read with no held thread.
tables_read :: proc "contextless" (view: ^Debugger_View) {
	view.frame_count, view.variable_count, view.source_count = 0, 0, 0
	if !view.attached {
		view_tables_clear(view)
		return
	}
	// The stops since the last read: the service keeps them until a
	// caller takes them, and the rows of the threads show their result.
	call(view, .Events, nil, bytes_of(event_rows[:]))
	count, ok := call(view, .Threads, nil, bytes_of(view.thread_rows[:]))
	if !ok {
		view.thread_count = 0
		return
	}
	view.thread_count = min(count, THREAD_ROWS)
	view.thread_chosen = min(view.thread_chosen, max(view.thread_count - 1, 0))
	view.break_count, view.register_count = 0, 0
	if breaks, read := call(view, .Breaks, nil, bytes_of(view.break_rows[:])); read {
		view.break_count = min(breaks, BREAK_ROWS)
	}
	kept := status_keep(view)
	memory_read(view)
	status_restore(view, &kept)
	if !thread_can_be_read(view) {
		return
	}
	thread := [1]isolated.Argument{{integer = u64(thread_number(view))}}
	if view.registers_shown {
		if registers, read := call(view, .Registers, thread[:], bytes_of(view.register_rows[:])); read {
			view.register_count = min(registers, REGISTER_ROWS)
		}
	}
	thread = {{integer = u64(thread_number(view))}}
	if frames, read := call(view, .Stack, thread[:], bytes_of(view.frame_rows[:])); read {
		view.frame_count = min(frames, FRAME_ROWS)
	}
	view.frame_chosen = min(view.frame_chosen, max(view.frame_count - 1, 0))
	place := [2]isolated.Argument{{integer = u64(thread_number(view))}, {integer = u64(view.frame_chosen)}}
	// A frame with no debug object has no variable and no line: the two
	// exports fail, and the cards say that they have nothing.
	kept = status_keep(view)
	if variables, read := call(view, .Locals, place[:], bytes_of(view.variable_rows[:])); read {
		view.variable_count = min(variables, VARIABLE_ROWS)
	}
	place = {{integer = u64(thread_number(view))}, {integer = u64(view.frame_chosen)}}
	if lines, read := call(view, .Source, place[:], bytes_of(view.source_rows[:])); read {
		view.source_count = min(lines, SOURCE_ROWS)
	}
	status_restore(view, &kept)
}

// memory_read reads the rows of the memory view at its place. A view with
// no place reads nothing.
memory_read :: proc "contextless" (view: ^Debugger_View) -> bool {
	view.memory_count = 0
	if !view.attached || view.memory_place_count == 0 {
		return false
	}
	place := string(view.memory_place[:view.memory_place_count])
	arguments := [2]isolated.Argument{{text = transmute([]u8)place}, {integer = MEMORY_BYTES}}
	count, ok := call(view, .Memory, arguments[:], bytes_of(view.memory_rows[:]))
	if !ok {
		return false
	}
	view.memory_count = clamp(count, 0, MEMORY_ROWS)
	return true
}

// act_run runs one act of the queue on the view of the moment.
act_run :: proc "contextless" (view: ^Debugger_View, act: ^Queued_Act) {
	text := string(act.text[:act.text_count])
	switch act.act {
	case .Attach:
		attach(view, text)
	case .Detach:
		detach(view)
	case .Hold:
		thread_act(view, .Hold, "held")
	case .Release:
		thread_act(view, .Release, "let run")
	case .Continue_All:
		thread_act(view, .Continue_All, "let each thread run")
	case .Step:
		thread_act(view, .Step, "one instruction of")
	case .Step_Line:
		thread_act(view, .Step_Line, "one line of")
	case .Step_Over:
		thread_act(view, .Step_Over, "one line, over each call, of")
	case .Thread_Before:
		thread_choose(view, view.thread_chosen - 1)
	case .Thread_After:
		thread_choose(view, view.thread_chosen + 1)
	case .Choose_Thread:
		thread_choose(view, act.index)
	case .Frame_Before:
		frame_choose(view, view.frame_chosen - 1)
	case .Frame_After:
		frame_choose(view, view.frame_chosen + 1)
	case .Choose_Frame:
		frame_choose(view, act.index)
	case .Break_At_Frame_Line:
		break_at_the_line(view)
	case .Break_At_Source_Row:
		break_at_source_row(view, act.index)
	case .Break_At_Place:
		place_break_at(view, text)
	case .Watch_Place:
		place_watch(view, text)
	case .Memory_Place:
		place_memory(view, text)
	case .Remove_Breakpoint:
		break_remove(view, i64(act.index))
	case .Registers_Toggle:
		view.registers_shown = !view.registers_shown
		tables_read(view)
		system.log_fact(.Info, Variables_Card_Shown{rows = u64(view.registers_shown ? view.register_count : view.variable_count), card = value_kinds.text_field(view.registers_shown ? "the registers" : "the variables", CARD_WORDS_FIELD_BYTES)})
	}
}

attach :: proc "contextless" (view: ^Debugger_View, name: string) {
	if name == "" || view.attached {
		return
	}
	rows: [1]Attached
	arguments := [1]isolated.Argument{{text = transmute([]u8)name}}
	count, ok := call(view, .Attach, arguments[:], bytes_of(rows[:]))
	if !ok || count != 1 {
		return
	}
	view.attached, view.attached_row = true, rows[0]
	view.thread_chosen, view.frame_chosen = 0, 0
	view.memory_place_count = 0
	status_set(view, false, "attached to ", system.name_of(view.attached_row.process[:]), ": ", view.attached_row.threads, " threads, ", view.attached_row.described, " of ", view.attached_row.modules, " modules with a debug object")
	tables_read(view)
	// The line comes after the first read: the window shows the threads
	// when a reader of the log sees it.
	system.log_fact(.Info, Attached_To{debugged_process = process_field(view.attached_row.process[:])})
}

detach :: proc "contextless" (view: ^Debugger_View) {
	rows: [1]Detached
	detached := false
	if _, ok := call(view, .Detach, nil, bytes_of(rows[:])); ok {
		status_set(view, false, "detached from ", system.name_of(rows[0].process[:]))
		detached = true
	}
	view.attached = false
	view.memory_place_count = 0
	view_tables_clear(view)
	kept := status_keep(view)
	processes_read(view)
	status_restore(view, &kept)
	if detached {
		system.log_fact(.Info, Detached_From{debugged_process = process_field(rows[0].process[:])})
	}
}

// thread_act runs one export on the chosen thread, then reads the tables
// again.
thread_act :: proc "contextless" (view: ^Debugger_View, export: Export, words: string) {
	if view.thread_count == 0 {
		return
	}
	number := thread_number(view)
	arguments := [1]isolated.Argument{{integer = u64(number)}}
	count, ok := call(view, export, export == .Continue_All ? nil : arguments[:], bytes_of(scratch_rows[:]))
	if !ok {
		tables_read(view)
		return
	}
	pending: string = count > 0 && scratch_rows[0].pending != 0 ? PENDING_WORDS : ""
	if export == .Continue_All {
		status_set(view, false, words)
	} else {
		status_set(view, false, words, " the thread ", number, pending)
	}
	tables_read(view)
	if export == .Continue_All {
		system.log_fact(.Info, Act_On_Each_Thread{act = value_kinds.text_field(words, ACT_WORDS_FIELD_BYTES)})
	} else {
		system.log_fact(.Info, Act_On_Thread{thread = number, act = value_kinds.text_field(words, ACT_WORDS_FIELD_BYTES), pending = value_kinds.text_field(pending, PENDING_WORDS_FIELD_BYTES)})
	}
}

// thread_choose chooses a thread by its place in the rows: a click on its
// row, or up and down.
thread_choose :: proc "contextless" (view: ^Debugger_View, index: int) {
	if view.thread_count == 0 {
		return
	}
	view.thread_chosen, view.frame_chosen = clamp(index, 0, view.thread_count - 1), 0
	tables_read(view)
	system.log_fact(.Info, Thread_Chosen{thread = thread_number(view)})
}

// frame_choose chooses a frame of the chosen thread: a click on its row,
// or page up and page down. One line of the log: a reader knows which
// frame the cards show.
frame_choose :: proc "contextless" (view: ^Debugger_View, index: int) {
	view.frame_chosen = clamp(index, 0, max(view.frame_count - 1, 0))
	tables_read(view)
	if view.frame_chosen < view.frame_count {
		row := &view.frame_rows[view.frame_chosen]
		system.log_fact(.Info, Frame_Chosen{frame = row.frame, thread = thread_number(view), variables = u64(view.variable_count), source_lines = u64(view.source_count), procedure = value_kinds.text_field(system.name_of(row.procedure[:]), PROCEDURE_FIELD_BYTES)})
	}
}

// break_at_place puts a breakpoint at a debug place, as `break_at` takes
// it: a procedure name, or a file and a line. The service parses it; the
// window computes no address. It gives false when the service refused.
break_at_place :: proc "contextless" (view: ^Debugger_View, place: string) -> bool {
	rows: [BREAK_ROWS]Break_Row
	arguments := [1]isolated.Argument{{text = transmute([]u8)place}}
	_, ok := call(view, .Break_At, arguments[:], bytes_of(rows[:]))
	if ok {
		status_set(view, false, "a breakpoint at ", place)
	}
	tables_read(view)
	if ok {
		system.log_fact(.Info, Breakpoint_Placed{}, place)
	}
	return ok
}

// break_at_line puts a breakpoint at a source line: the place is the path
// of its file and its line.
break_at_line :: proc "contextless" (view: ^Debugger_View, file: string, line: i64) {
	buffer: [PLACE_LIMIT]u8
	place := system.format(buffer[:], file, ":", line)
	break_at_place(view, place)
}

// break_at_the_line puts a breakpoint at the source line of the chosen
// frame. A frame with no line has no such place.
break_at_the_line :: proc "contextless" (view: ^Debugger_View) {
	if view.frame_chosen >= view.frame_count || view.frame_rows[view.frame_chosen].line == 0 {
		status_set(view, true, "the chosen frame has no source line: choose a frame with one (page up, page down)")
		return
	}
	row := &view.frame_rows[view.frame_chosen]
	break_at_line(view, system.name_of(row.file[:]), row.line)
}

// break_at_source_row puts a breakpoint at the line of a row of the source.
break_at_source_row :: proc "contextless" (view: ^Debugger_View, index: int) {
	if index < 0 || index >= view.source_count || view.source_rows[index].line == 0 {
		return
	}
	break_at_line(view, system.name_of(view.source_rows[index].path[:]), view.source_rows[index].line)
}

// break_remove removes the breakpoint with a number.
break_remove :: proc "contextless" (view: ^Debugger_View, number: i64) {
	rows: [BREAK_ROWS]Break_Row
	arguments := [1]isolated.Argument{{integer = u64(number)}}
	_, ok := call(view, .Break_Remove, arguments[:], bytes_of(rows[:]))
	if ok {
		status_set(view, false, "removed the breakpoint ", number)
	}
	tables_read(view)
	if ok {
		system.log_fact(.Info, Breakpoint_Removed{breakpoint = number})
	}
}

// place_typed says on the status line that the debug place field was
// empty, for an act that needs a place.
place_typed :: proc "contextless" (view: ^Debugger_View, place: string, what: string) -> bool {
	if place == "" {
		status_set(view, true, "type a debug place first: ", what)
		return false
	}
	return true
}

// place_break_at puts a breakpoint at the debug place. A breakpoint that
// the service took empties the field: its text is in the card of the
// breakpoints now.
place_break_at :: proc "contextless" (view: ^Debugger_View, place: string) {
	if place_typed(view, place, "a procedure, or a file and a line") && break_at_place(view, place) {
		view.place_taken = true
	}
}

// place_watch puts a watch at the debug place.
place_watch :: proc "contextless" (view: ^Debugger_View, text: string) {
	if !place_typed(view, text, "an address or a global") {
		return
	}
	place, length := watch_place_and_length(text)
	rows: [BREAK_ROWS]Break_Row
	arguments := [2]isolated.Argument{{text = transmute([]u8)place}, {integer = u64(length)}}
	_, ok := call(view, .Watch, arguments[:], bytes_of(rows[:]))
	if ok {
		status_set(view, false, "a watch of ", length, " bytes at ", place)
		view.place_taken = true
	}
	tables_read(view)
	if ok {
		system.log_fact(.Info, Watch_Placed{watch_length = value_kinds.Size_In_Bytes(length)}, place)
	}
}

// place_memory shows the memory at the debug place. The field keeps its
// text: the developer reads near it with one edit.
place_memory :: proc "contextless" (view: ^Debugger_View, place: string) {
	if !place_typed(view, place, "an address or a global") {
		return
	}
	view.memory_place_count = copy(view.memory_place[:], place)
	if memory_read(view) {
		shown_place := string(view.memory_place[:view.memory_place_count])
		status_set(view, false, "the memory at ", shown_place, ": ", u64(view.memory_count), " rows of 16 bytes")
		system.log_fact(.Info, Memory_Shown{rows = u64(view.memory_count)}, shown_place)
	}
}
