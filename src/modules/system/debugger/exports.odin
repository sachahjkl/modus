package debugger

import debug_object "modus:contract/debug_object"
import "modus:contract/call_outcome"
import "modus:contract/errors"
import "modus:contract/isolated"
import "modus:contract/input_history"
import op "modus:contract/operation"
import "modus:contract/value_kinds"
import "internal:debugger/debugging"
import "modus:system"

// The exports of the debugger service: each one gives a table of records.
// A caller that does not act for the principal gets a refusal; each export
// but `attach` needs a process that the same caller attached to.

// The process that the service debugs now: attach().
Attached :: struct {
	process:   [32]u8,
	slot:      i64, // The place of the process in the kernel.
	threads:   i64, // Its threads.
	modules:   i64, // Its module records.
	described: i64, // The modules that have a debug object: the others show addresses only.
}

// A process that the caller can debug: processes().
Process_Row :: struct {
	process: [32]u8,
}

// What a detach gave back to the process: detach().
Detached :: struct {
	process:     [32]u8,
	breakpoints: i64, // The breakpoints that the debugger had.
	threads:     i64, // The threads that the debugger held.
}

// One thread of the process: threads(), hold(), release(), continue_all(),
// step(), step_line().
Thread_Row :: struct {
	thread:      i64, // The number of the thread in its process.
	state:       [12]u8, // ready or waiting: it runs. held: the debugger stopped it. stopped: a breakpoint, a watch or a step stopped it.
	instruction: [20]u8, // The address of its next instruction, when its registers can be read.
	module:      [32]u8, // The module of the instruction.
	procedure:   [80]u8, // The procedure of the instruction, from the debug object.
	offset:      i64, // The offset of the instruction in the procedure, or in the module with no procedure.
	file:        [80]u8,
	line:        i64, // 0: no source line.
	pending:     i64, // `step` and `step_line`: 1 when the export reached its bound before the step ended or the line changed: call again, or wait for the stop of the thread. 0 else.
}

// One register of a held thread: registers().
Register_Row :: struct {
	name:  [8]u8,
	value: [20]u8, // In hexadecimal.
	about: [128]u8, // rip: its procedure and its line. rflags: the flags that are set.
}

// One frame of the stack of a held thread: stack().
Frame_Row :: struct {
	frame:          i64, // 0: the instruction of the thread. Each next one: a caller.
	module:         [32]u8,
	procedure:      [80]u8,
	offset:         i64, // The offset in the procedure of the instruction (frame 0) or of the return address.
	file:           [80]u8,
	line:           i64, // The line of the instruction, or of the call.
	frame_pointer:  [20]u8,
	return_address: [20]u8,
}

// One variable of a frame: locals().
Variable_Row :: struct {
	name:     [48]u8,
	role:     [12]u8, // parameter or local.
	type:     [48]u8,
	value:    [96]u8, // The value by its type, or "not readable".
	location: [28]u8, // Where the variable is at this instruction: "rbp - 16", "register rdi".
}

// One part of a value: value().
Value_Row :: struct {
	name:    [48]u8, // The field, "[n]" for an element, or the path for a value with no part.
	type:    [48]u8,
	value:   [96]u8,
	address: [20]u8, // Where the part is in the memory of the process; empty for a value in a register.
}

// The source line of a frame: source().
Source_Row :: struct {
	line: i64,
	mark: [4]u8, // "=>" on the line of the instruction.
	text: [80]u8, // The text of the line, or why the service does not have it.
	path: [80]u8, // The path of the file, from the root of the repository.
	hash: [68]u8, // The BLAKE3 hash of the file at the build, in hexadecimal: a reader shows the line only from a file with this hash.
}

// One breakpoint of the debugger: break_at(), watch(), breaks(), break_remove().
Break_Row :: struct {
	number:  i64, // Its place in the debug registers, from 0.
	kind:    [12]u8, // execute or write.
	address: [20]u8,
	length:  i64, // A watch: the bytes that it watches.
	place:   [160]u8, // The text that named it, whole.
}

// Sixteen bytes of the memory of the process: memory().
Memory_Row :: struct {
	address: [20]u8,
	bytes:   [48]u8, // In hexadecimal, a space between two bytes.
	text:    [20]u8, // The printable characters, "." for each other byte.
}

// One stop of a thread: events(), wait_stop().
Event_Row :: struct {
	thread:      i64,
	kind:        [20]u8, // "breakpoint N", "watch N", "step", "int3" or "int1".
	instruction: [20]u8, // Where the thread goes on.
	module:      [32]u8,
	procedure:   [80]u8,
	offset:      i64,
	file:        [80]u8,
	line:        i64,
}

// The record of the process: record(), record_start(), record_end(), replay_start(), replay_status().
Record_Row :: struct {
	state:       [12]u8, // recording, or ended.
	points:      i64, // The input points in the history: one record each.
	bytes:       i64, // The bytes of records that the kernel wrote.
	capacity:    i64, // The bytes of records that the history holds.
	end:         [20]u8, // Why the history ended, or empty while the kernel writes it.
	checkpoints: i64, // The checkpoints that the service keeps.
	divergence:  i64, // The input point where a replay found its first difference; 0: none.
	differed:    [12]u8, // What differed there: operation, instruction, arguments, record, kind, or end; empty: none.
	expected:    [20]u8, // The value of the history there, in hexadecimal.
	actual:      [20]u8, // The value of the replay there, in hexadecimal.
	recorded_at: [20]u8, // The instruction address of the record of the history at that point, in hexadecimal; empty when the history had no record there.
}

// One checkpoint of the record: replay_checkpoint().
Checkpoint_Row :: struct {
	checkpoint:  i64, // Its number, from 1.
	point:       i64, // The input point of the history where it is.
	offset:      i64, // The bytes of records of the history before it.
	instruction: [20]u8, // The instruction of the thread there.
	stack:       [20]u8, // The stack pointer of the thread there.
}

// The way back to an earlier input point: replay_step_back().
Step_Back_Row :: struct {
	checkpoint:  i64, // The checkpoint where a replay starts.
	start:       i64, // Its input point.
	target:      i64, // The input point that the step back reaches.
	points:      i64, // The input points that the replay runs from the checkpoint.
	offset:      i64, // The bytes of records of the history before the checkpoint.
	instruction: [20]u8, // The instruction of the thread at the checkpoint.
	stack:       [20]u8, // The stack pointer of the thread at the checkpoint.
}

// The last input of the history that wrote some bytes: watch_back().
Watch_Back_Row :: struct {
	point:       i64, // The input point of the record that wrote.
	offset:      i64, // The bytes of records of the history before that record.
	source:      [16]u8, // page delta: a point copy or a shared page changed; kernel entry: the kernel copied bytes into the process.
	address:     [20]u8, // The first byte of the range that the record wrote.
	written:     i64, // The bytes of the range that the record wrote.
	bytes:       [24]u8, // The values written from address, at most 8, in hexadecimal.
	instruction: [20]u8, // The instruction of the thread at the point.
	checkpoint:  i64, // The checkpoint where a replay to the write starts; 0: the first instruction.
	start:       i64, // The input point of that checkpoint.
	points:      i64, // The input points that the replay runs from there to the write.
}

@(rodata)
thread_states := [op.Process_State]string {
	.None    = "",
	.Created = "created",
	.Ready   = "ready",
	.Waiting = "waiting",
	.Stopped = "ended",
}

@(rodata)
register_names := [18]string{"rax", "rbx", "rcx", "rdx", "rsi", "rdi", "rbp", "rsp", "r8", "r9", "r10", "r11", "r12", "r13", "r14", "r15", "rip", "rflags"}

// The flags of rflags that a row names, by their bit.
Flag_Name :: struct {
	bit:  uint,
	name: string,
}

@(rodata)
flag_names := [9]Flag_Name{{0, "carry"}, {2, "parity"}, {4, "adjust"}, {6, "zero"}, {7, "sign"}, {8, "trap"}, {9, "interrupt"}, {10, "direction"}, {11, "overflow"}}

PROCESS_NAME_LIMIT :: 31 // The bytes of the name of a process in a command of the root ring.

// The bytes of one `memory`: memory of this process, not of its stack.
memory_bytes: [MEMORY_COUNT_LIMIT]u8

// thread_row_fill writes the row of one thread: its state, and its
// instruction with its place when its registers can be read.
thread_row_fill :: proc "contextless" (row: ^Thread_Row, item: ^op.Thread_Report) {
	row^ = {thread = i64(item.number)}
	number := u64(item.number)
	state := item.state <= max(op.Process_State) ? thread_states[item.state] : ""
	if number < THREAD_CAPACITY {
		if session.threads[number].waits {
			state = "stopped"
		} else if session.threads[number].held {
			state = "held"
		}
	}
	system.format(row.state[:], state)
	if !thread_stopped(number) {
		return
	}
	registers, status := system.thread_registers_read(session.process, number)
	if status != .Succeeded {
		return
	}
	hex_column(row.instruction[:], registers.rip)
	place_columns(place_of_address(registers.rip), row.module[:], row.procedure[:], &row.offset, row.file[:], &row.line)
}

// thread_rows writes the rows of the threads of the process: each one, or
// the one with the number `only`. It gives the count of rows.
thread_rows :: proc "contextless" (result: ^[]Thread_Row, only: i64 = -1, pending: i64 = 0) -> i64 {
	total := 0
	for &item in report_threads.threads[:min(report_threads.count, op.THREAD_REPORT_CAPACITY)] {
		if only >= 0 && i64(item.number) != only {
			continue
		}
		if total < len(result^) {
			thread_row_fill(&result[total], &item)
			result[total].pending = pending
		}
		total += 1
	}
	return i64(total)
}

// attach makes the service the debugger of the process with this name, for the caller, and gives one row: the process, its slot, its threads, its module records and how many of them have a debug object.
//
// The service asks the root service for the handle of the process with the
// right Debug, on behalf of the caller. The root service gives it when the
// caller acts for the principal whose session runs the process, and when
// each grant of the process is a grant that the caller holds itself; a
// service is refused for each caller (docs/TOOLS.md, "Who can debug which
// process").
//
// For a disk process, the service also reads the debug object of its
// module from the store `module_files`, where it is beside the module file,
// through a connection that the root service gives with the debug access
// (docs/MODULE_CONTRACT.md, "The debug object of a disk process"). A read
// that fails is one line of the log, and `described` does not count the
// module.
//
// - **process**: the name of a process that runs, at most 31 bytes.
//
// **Errors**:
//
// - `No_Grant`, `Acts_For_Principal`: the caller does not act for the
//   principal.
// - `Full`, `Debugged_Processes`: the service debugs a process
//   already; `detach()` first.
// - the record of the root service: `No_Grant`, `Debug_Access` when a
//   start grant of the process refuses, with 1 + its number in `found`
//   (the sentence names it: "the grant Store of the process refuses it"); `Absent`,
//   `Processes` when no process has the name; `No_Answer` when the root
//   service did not answer; `Refused` with the status of the kernel.
// - `Absent`, `Processes`: the process stopped during the attach.
// - `Bad_Value`, `Processes`: two processes that run have this name
//   and this module.
// - `Too_Long`, `Bytes`: the name has no byte or more than 31.
//
// ```
// connect("debugger")
// debugger.attach("clock")
// ```
@(export, link_name = "attach")
attach :: proc "c" (process: ^string, result: ^[]Attached, error: ^errors.Error_Record) -> (outcome: call_outcome.Call_Outcome, value: i64) {
	caller := system.service_caller()
	if caller == nil || caller.grant & isolated.CALLER_ACTS_FOR_PRINCIPAL == 0 {
		return call_outcome.fail(error, .Grant_Or_Right_Missing, .No_Grant, .Acts_For_Principal)
	}
	buffer: [PROCESS_NAME_LIMIT]u8
	name, fits := text_copy(buffer[:], process)
	if !fits || name == "" {
		return call_outcome.fail(error, .Argument_Refused, .Too_Long, .Bytes, 1, i64(len(process^)), PROCESS_NAME_LIMIT)
	}
	// A session whose debug access ended holds nothing.
	if session.attached {
		if kind, _, _ := system.handle_state(session.process); kind != .Process {
			session_end("the debug access was revoked")
		}
	}
	if session.attached {
		return call_outcome.fail(error, .Callee_Busy, .Full, .Debugged_Processes, 0, 0, 1)
	}
	completion, answered := root_debug(name, caller.ring_memory)
	if !answered {
		// The request stays: when its completion comes, the handle is
		// closed and the root service is told (root_completion_take).
		return call_outcome.fail(error, .Callee_Unavailable, .No_Answer, .Milliseconds, 0, 0, ROOT_ANSWER_MILLISECONDS)
	}
	if completion.kind != u32(call_outcome.Call_Outcome.Succeeded) {
		return root_refusal_taken(error, completion), 0
	}
	// The handle is a number from another process: it must be a process
	// handle with Debug that came through the ring to the root service.
	handle := system.Handle(completion.values[0])
	if kind, rights, through := system.handle_state(handle, requests_memory); kind != .Process || .Debug not_in rights || !through {
		root_debug_end(name, caller.ring_memory)
		return party_answer_refused(error), 0
	}
	hash := transmute([32]u8)[4]u64{completion.values[1], completion.values[2], completion.values[3], completion.values[4]}
	slot, process_serial, matches := slot_find(name, hash)
	if matches != 1 {
		system.close(handle)
		root_debug_end(name, caller.ring_memory)
		if matches == 0 {
			return call_outcome.fail(error, .Nothing_Has_That_Name, .Absent, .Processes, 1)
		}
		system.log_fact(.Info, Attach_Ambiguous{matches = u64(matches), debugged_process = value_kinds.module_name_field(name)})
		return call_outcome.fail(error, .Argument_Refused, .Bad_Value, .Processes, 1, i64(matches), 1)
	}
	// The records of an earlier debugging are of no thread of this process.
	for {
		if _, more := record_next_ready(); !more {
			break
		}
	}
	if status := system.debug_attach(handle); status != .Succeeded {
		system.close(handle)
		root_debug_end(name, caller.ring_memory)
		return session_refused(error, status), 0
	}
	session = {
		attached       = true,
		process        = handle,
		caller_ring    = caller.ring_memory,
		slot           = slot,
		process_serial = process_serial,
	}
	session.name_count = copy(session.name[:], name)
	reports_read()
	// The module of a disk process has its debug object in the store
	// `module_files`, beside its module file, and not in the debug image.
	if disk_hash, from_disk := disk_module_of(); from_disk {
		disk_debug_object_read(name, caller.ring_memory, disk_hash, completion.values[5])
	}
	described := 0
	module_count := int(min(report_modules.count, op.PROCESS_MODULE_CAPACITY))
	for &record in report_modules.modules[:module_count] {
		if debug_object_for(record.hash) != nil {
			described += 1
		}
	}
	thread_count := min(report_threads.count, op.THREAD_REPORT_CAPACITY)
	system.log_fact(.Info, Attach_Done{threads = thread_count, modules = u64(module_count), described = u64(described), debugged_process = value_kinds.module_name_field(name), caller = value_kinds.module_name_field(system.name_of(caller.caller[:]))})
	if len(result^) > 0 {
		row := &result[0]
		row^ = {slot = i64(slot), threads = i64(thread_count), modules = i64(module_count), described = i64(described)}
		system.format(row.process[:], name)
	}
	return .Succeeded, 1
}

// processes gives one row for each process that the caller can debug: the name that `attach` takes.
//
// The service does not decide the list. It asks the root service, with
// the command Debuggable of the root ring, on behalf of the caller, and
// the root service applies the rule of `attach` to each process
// (docs/TOOLS.md, "Who can debug which process"): a process is in the
// list when the root service gives its debug access to this caller. A
// process that another caller debugs is in the list too: its attach says
// that it is taken. A name is listed once: `attach` takes the first
// process with it.
//
// **Errors**:
//
// - `No_Grant`, `Acts_For_Principal`: the caller does not act for the
//   principal.
// - the record of the root service: `No_Grant`, `Debug_Access` when the
//   grant debug of the caller was revoked.
// - `No_Answer`, `Milliseconds`: the root service did not give the whole
//   list in 30 000 ms.
// - `Refused`: the root service gave a place that does not move forward.
//
// ```
// debugger.processes()
// ```
@(export, link_name = "processes")
processes :: proc "c" (result: ^[]Process_Row, error: ^errors.Error_Record) -> (outcome: call_outcome.Call_Outcome, value: i64) {
	caller := system.service_caller()
	if caller == nil || caller.grant & isolated.CALLER_ACTS_FOR_PRINCIPAL == 0 {
		return call_outcome.fail(error, .Grant_Or_Right_Missing, .No_Grant, .Acts_For_Principal)
	}
	// One bound for the whole list: each command gives one name, and the
	// root service answers each in microseconds.
	limit := system.time() + PROCESSES_LIST_MILLISECONDS
	total: i64
	place: u64
	for {
		completion, answered := root_debuggable(caller.ring_memory, place, limit)
		if !answered {
			return call_outcome.fail(error, .Callee_Unavailable, .No_Answer, .Milliseconds, 0, 0, PROCESSES_LIST_MILLISECONDS)
		}
		if completion.kind != u32(call_outcome.Call_Outcome.Succeeded) {
			return root_refusal_taken(error, completion), 0
		}
		name_bytes, next, read := debuggable_answer_read(completion.values, place)
		switch read {
		case .End:
			return .Succeeded, total
		case .Place_Not_Forward:
			return party_answer_refused(error), 0
		case .Name:
		}
		place = next
		name := system.name_of(name_bytes[:])
		// The root service names each process once; a name that came twice
		// from it is shown once all the same.
		if !process_row_holds(result^[:min(total, i64(len(result^)))], name) {
			if total < i64(len(result^)) {
				result[total] = {}
				system.format(result[total].process[:], name)
			}
			total += 1
		}
	}
}

// What one completion of Debuggable gives the list.
Debuggable_Answer :: enum u8 {
	Name, // A name, and the place of the next one.
	End, // No process is left.
	// The place of the next name does not move forward: it comes from
	// another process, and the loop over the list would never end.
	Place_Not_Forward,
}

// debuggable_answer_read reads the completion of a Debuggable sent at a
// place: the end of the list is a name of zeros, and each other answer
// moves the place forward.
debuggable_answer_read :: proc "contextless" (values: [7]u64, place: u64) -> (name: system.Name, next: u64, read: Debuggable_Answer) {
	name = system.name_unpack({values[0], values[1], values[2], values[3]})
	if system.name_of(name[:]) == "" {
		return {}, place, .End
	}
	if values[4] <= place {
		return {}, place, .Place_Not_Forward
	}
	return name, values[4], .Name
}

// process_row_holds says if a row of the list has this name already.
process_row_holds :: proc "contextless" (rows: []Process_Row, name: string) -> bool {
	for &row in rows {
		if system.name_of(row.process[:]) == name {
			return true
		}
	}
	return false
}

// detach ends the debugging of the process, and gives one row: the process, the breakpoints that the debugger had and the threads that it held.
//
// The kernel removes the breakpoints of each thread, clears the trap flag
// that the debugger wrote, takes back the stops that the debugger made, and
// resumes each thread that waited for its answer: the process runs again.
// The root service forgets the debug access.
//
// **Errors**: `No_Grant`, `Acts_For_Principal`; `Absent`,
// `Debugged_Processes`, the caller attached to no process; `Absent`,
// `Processes`, the process stopped: the debugging ended with it.
//
// ```
// debugger.detach()
// ```
@(export, link_name = "detach")
detach :: proc "c" (result: ^[]Detached, error: ^errors.Error_Record) -> (outcome: call_outcome.Call_Outcome, value: i64) {
	if failure := session_of_caller(error, false); failure != .Succeeded {
		return failure, 0
	}
	breakpoints, held := 0, 0
	for item in session.breaks {
		if item.kind != .None {
			breakpoints += 1
		}
	}
	for hold in session.threads {
		if hold.held || hold.waits {
			held += 1
		}
	}
	status := system.debug_detach(session.process)
	if len(result^) > 0 {
		row := &result[0]
		row^ = {breakpoints = i64(breakpoints), threads = i64(held)}
		system.format(row.process[:], session_name())
	}
	session_end("the caller detached")
	if status != .Succeeded {
		// The session ended whatever the kernel said: the threads run, the
		// breakpoints are gone, and the row says what the session held.
		return call_outcome.outcome_passed_on(session_refused(error, status), true), 0
	}
	return .Succeeded, 1
}

// threads gives one row for each thread of the process: its number, its state, and for a thread that the debugger holds or that stopped, its instruction with its module, its procedure, its file and its line.
//
// The state is `ready` or `waiting` for a thread that runs, `held` for a
// thread that `hold` stopped, and `stopped` for a thread that a
// breakpoint, a watch or a step stopped. The registers of a thread that
// runs cannot be read: its row has no instruction.
//
// **Errors**: `No_Grant`, `Acts_For_Principal`; `Absent`,
// `Debugged_Processes`; `Absent`, `Processes`.
//
// ```
// debugger.threads()
// ```
@(export, link_name = "threads")
threads :: proc "c" (result: ^[]Thread_Row, error: ^errors.Error_Record) -> (outcome: call_outcome.Call_Outcome, value: i64) {
	if failure := session_of_caller(error); failure != .Succeeded {
		return failure, 0
	}
	return .Succeeded, thread_rows(result)
}

// hold stops one thread of the process, and gives its row: the thread runs no instruction until `release` or `continue_all`.
//
// - **thread**: the number of a thread, as `threads()` gives it.
//
// **Errors**: `No_Grant`, `Acts_For_Principal`; `Absent`,
// `Debugged_Processes`; `Refused`, with the status of the
// kernel; `Absent`, `Threads`, the process has no thread with this
// number; `Absent`, `Processes`.
//
// ```
// debugger.hold(0)
// ```
@(export, link_name = "hold")
hold :: proc "c" (thread: i64, result: ^[]Thread_Row, error: ^errors.Error_Record) -> (outcome: call_outcome.Call_Outcome, value: i64) {
	if failure := session_of_caller(error); failure != .Succeeded {
		return failure, 0
	}
	number, failure := thread_of_argument(thread, false, error)
	if failure != .Succeeded {
		return failure, 0
	}
	if !session.threads[number].held {
		if _, status := system.thread_control_stop(session.process, number); status != .Succeeded {
			return session_refused(error, status), 0
		}
		session.threads[number].held = true
	}
	return .Succeeded, thread_rows(result, thread)
}

// release lets one thread run again, and gives its row: a thread that `hold` stopped, or that a breakpoint, a watch or a step stopped.
//
// A thread that stopped at an execute breakpoint runs the instruction of
// the breakpoint once, and the breakpoint stays.
//
// - **thread**: the number of a thread that is held or stopped.
//
// **Errors**: `No_Grant`, `Acts_For_Principal`; `Absent`,
// `Debugged_Processes`; `Refused`; `Absent`, `Threads`, no
// thread has this number; `Absent`, `Held_Threads`, the thread runs;
// `Absent`, `Processes`.
//
// ```
// debugger.release(0)
// ```
@(export, link_name = "release")
release :: proc "c" (thread: i64, result: ^[]Thread_Row, error: ^errors.Error_Record) -> (outcome: call_outcome.Call_Outcome, value: i64) {
	if failure := session_of_caller(error); failure != .Succeeded {
		return failure, 0
	}
	number, failure := thread_of_argument(thread, true, error)
	if failure != .Succeeded {
		return failure, 0
	}
	if status := thread_release(number); status != .Succeeded {
		return session_refused(error, status), 0
	}
	return .Succeeded, thread_rows(result, thread)
}

// continue_all lets each thread of the process run again, and gives one row for each thread.
//
// It first writes the breakpoints of the debugger in each thread: a
// thread that the process made after the last breakpoint was set has none
// until then.
//
// **Errors**: `No_Grant`, `Acts_For_Principal`; `Absent`,
// `Debugged_Processes`; `Refused`; `Absent`, `Processes`.
//
// ```
// debugger.continue_all()
// ```
@(export, link_name = "continue_all")
continue_all :: proc "c" (result: ^[]Thread_Row, error: ^errors.Error_Record) -> (outcome: call_outcome.Call_Outcome, value: i64) {
	if failure := session_of_caller(error); failure != .Succeeded {
		return failure, 0
	}
	breaks_apply()
	first_failure := call_outcome.Call_Outcome.Succeeded
	for number in 0 ..< u64(THREAD_CAPACITY) {
		if !thread_stopped(number) {
			continue
		}
		if status := thread_release(number); status != .Succeeded && first_failure == .Succeeded {
			first_failure = status
		}
	}
	if first_failure != .Succeeded {
		// The threads before the first refusal run again, and the others
		// stay held: the rows say which.
		return call_outcome.outcome_passed_on(session_refused(error, first_failure), true), 0
	}
	return .Succeeded, thread_rows(result)
}

// registers gives one row for each register of a held thread: the 16 general registers, `rip` with its procedure and its line, and `rflags` with the flags that are set.
//
// - **thread**: the number of a thread that is held or stopped.
//
// **Errors**: `No_Grant`, `Acts_For_Principal`; `Absent`,
// `Debugged_Processes`; `Refused`; `Absent`, `Threads` or
// `Held_Threads`; `Absent`, `Processes`.
//
// ```
// debugger.registers(0)
// ```
@(export, link_name = "registers")
registers :: proc "c" (thread: i64, result: ^[]Register_Row, error: ^errors.Error_Record) -> (outcome: call_outcome.Call_Outcome, value: i64) {
	if failure := session_of_caller(error); failure != .Succeeded {
		return failure, 0
	}
	number, failure := thread_of_argument(thread, true, error)
	if failure != .Succeeded {
		return failure, 0
	}
	image_of_thread, status := system.thread_registers_read(session.process, number)
	if status != .Succeeded {
		return session_refused(error, status), 0
	}
	words := (^[18]u64)(&image_of_thread)^
	for name, index in register_names {
		if index >= len(result^) {
			break
		}
		row := &result[index]
		row^ = {}
		system.format(row.name[:], name)
		hex_column(row.value[:], words[index])
		writer := system.Writer{buffer = row.about[:]}
		switch name {
		case "rip":
			found := place_of_address(words[index])
			if !system.place_write(&writer, found.object, found.offset, found.module, false) && found.has_module {
				system.write_part(&writer, found.module)
				system.write_part(&writer, " + 0x")
				system.write_hex(&writer, found.offset, 8)
			}
		case "rflags":
			for flag in flag_names {
				if words[index] & (u64(1) << flag.bit) == 0 {
					continue
				}
				if writer.count > 0 {
					system.write_part(&writer, " ")
				}
				system.write_part(&writer, flag.name)
			}
		}
		system.written(&writer)
	}
	return .Succeeded, i64(len(register_names))
}

// stack gives one row for each frame of the stack of a held thread: the frame number, the module, the procedure and its offset, the file and the line, the frame pointer and the return address.
//
// The frame 0 is the instruction of the thread. Each next frame is a
// caller: its line is the line of the call. The walk follows the frame
// pointers: the word at the frame pointer is the frame pointer of the
// caller, and the next word is the return address. It ends at a frame
// pointer that is 0, that is not a multiple of 8, that the process does
// not map, or that is not above the one before it, at a return address 0,
// and after 32 frames. At the first instruction of a procedure, the return
// address is read at the stack pointer: the procedure has no frame yet.
//
// - **thread**: the number of a thread that is held or stopped.
//
// **Errors**: `No_Grant`, `Acts_For_Principal`; `Absent`,
// `Debugged_Processes`; `Refused`; `Absent`, `Threads` or
// `Held_Threads`; `Absent`, `Processes`.
//
// ```
// debugger.stack(0)
// ```
@(export, link_name = "stack")
stack :: proc "c" (thread: i64, result: ^[]Frame_Row, error: ^errors.Error_Record) -> (outcome: call_outcome.Call_Outcome, value: i64) {
	if failure := session_of_caller(error); failure != .Succeeded {
		return failure, 0
	}
	number, failure := thread_of_argument(thread, true, error)
	if failure != .Succeeded {
		return failure, 0
	}
	walked, status := stack_read(number)
	if status != .Succeeded {
		return session_refused(error, status), 0
	}
	for index in 0 ..< walked.count {
		if index >= len(result^) {
			break
		}
		frame := walked.frames[index]
		row := &result[index]
		row^ = {frame = i64(index)}
		place_columns(place_of_address(debugging.frame_lookup_address(frame, index)), row.module[:], row.procedure[:], &row.offset, row.file[:], &row.line)
		if index > 0 {
			row.offset += 1 // The offset of the return address, not of the byte before it.
		}
		hex_column(row.frame_pointer[:], frame.frame_pointer)
		hex_column(row.return_address[:], frame.return_address)
	}
	return .Succeeded, i64(walked.count)
}

// The frame of a held thread that a caller named, with its place.
Frame_Place :: struct {
	walked: ^Stack,
	frame:  int,
	found:  Address_Place,
}

// frame_of_arguments checks the thread and the frame that a caller gave,
// walks the stack, and names the instruction of the frame. With
// `needs_object`, a frame in a module with no debug object is a failure.
frame_of_arguments :: proc "contextless" (thread: i64, frame: i64, needs_object: bool, error: ^errors.Error_Record) -> (place: Frame_Place, failure: call_outcome.Call_Outcome) {
	number: u64
	number, failure = thread_of_argument(thread, true, error)
	if failure != .Succeeded {
		return {}, failure
	}
	walked, status := stack_read(number)
	if status != .Succeeded {
		return {}, session_refused(error, status)
	}
	if frame < 0 || frame >= i64(walked.count) {
		return {}, refuse(error, .Nothing_Has_That_Name, .Absent, .Stack_Frames, 2)
	}
	place = {walked = walked, frame = int(frame)}
	place.found = place_of_address(debugging.frame_lookup_address(walked.frames[frame], int(frame)))
	if needs_object && place.found.object == nil {
		return {}, refuse(error, .Nothing_Has_That_Name, .Absent, .Debug_Objects, 2)
	}
	return place, .Succeeded
}

@(rodata)
location_register_names := [debug_object.REGISTER_COUNT]string{"rax", "rbx", "rcx", "rdx", "rsi", "rdi", "rbp", "rsp", "r8", "r9", "r10", "r11", "r12", "r13", "r14", "r15", "rip"}

// location_write writes a variable location: "rbp - 16", "rsp + 8",
// "register rdi", "not readable".
location_write :: proc "contextless" (writer: ^system.Writer, variable: debug_object.Variable_Description) {
	register: string = variable.register < debug_object.REGISTER_COUNT ? location_register_names[variable.register] : "?"
	switch variable.location {
	case .Not_Readable:
		system.write_part(writer, "not readable")
	case .Register:
		system.write_part(writer, "register ")
		system.write_part(writer, register)
	case .Frame_Pointer_Offset, .Stack_Pointer_Offset, .Register_Offset:
		system.write_part(writer, register)
		if variable.offset < 0 {
			system.write_part(writer, " - ")
			system.write_part(writer, u64(-i64(variable.offset)))
		} else {
			system.write_part(writer, " + ")
			system.write_part(writer, u64(variable.offset))
		}
	}
}

// variable_locate_in_frame gives where a variable of a frame is, and "" or
// why its value cannot be read there.
variable_locate_in_frame :: proc "contextless" (place: Frame_Place, variable: debug_object.Variable_Description) -> (located: debugging.Located, why: string) {
	// Before a procedure set its frame pointer, a location from the frame
	// pointer names the frame of the caller.
	if variable.location != .Not_Readable && variable.register == debug_object.FRAME_POINTER_REGISTER && !frame_has_its_pointer(place.walked, place.frame) {
		return {}, "not readable: the procedure did not set its frame pointer yet"
	}
	verdict: debugging.Location_Verdict
	located, verdict = debugging.variable_locate(variable, frame_registers(place.walked, place.frame))
	switch verdict {
	case .Readable:
		return located, ""
	case .Not_Readable:
		return {}, "not readable"
	case .Not_Readable_In_This_Frame:
		return {}, "not readable in this frame"
	}
	return {}, "not readable"
}

// locals gives one row for each parameter and each local variable that is visible at the instruction of a frame: its name, its role, its type, its value by its type or "not readable", and its location.
//
// The variables are those of the procedure that holds the instruction of
// the frame, from the debug object of its module. A variable whose
// location the debug object does not give at this instruction is "not
// readable". In the frame of a caller only the frame pointer is known: a
// variable in another register is "not readable in this frame". The
// debugger computes no location that the debug object does not give.
//
// - **thread**: the number of a thread that is held or stopped.
// - **frame**: the number of a frame, as `stack` gives it.
//
// **Errors**: `No_Grant`, `Acts_For_Principal`; `Absent`,
// `Debugged_Processes`; `Refused`; `Absent`, `Threads` or
// `Held_Threads`; `Absent`, `Debug_Objects`, the module of the
// frame has no debug object; `Absent`, `Stack_Frames`; `Absent`,
// `Processes`.
//
// ```
// debugger.locals(0, 0)
// ```
@(export, link_name = "locals")
locals :: proc "c" (thread: i64, frame: i64, result: ^[]Variable_Row, error: ^errors.Error_Record) -> (outcome: call_outcome.Call_Outcome, value: i64) {
	if failure := session_of_caller(error); failure != .Succeeded {
		return failure, 0
	}
	place, failure := frame_of_arguments(thread, frame, true, error)
	if failure != .Succeeded {
		return failure, 0
	}
	object := place.found.object
	values := value_context(object)
	first, count := debug_object.variable_range_of_offset(object, place.found.offset)
	total := 0
	for index in first ..< first + count {
		variable, valid, visible := debug_object.variable_at(object, index, place.found.offset)
		if !valid || !visible {
			continue
		}
		if total < len(result^) {
			row := &result[total]
			row^ = {}
			system.format(row.name[:], variable.name)
			role: string = variable.role == .Parameter ? "parameter" : "local"
			system.format(row.role[:], role)
			type_writer := system.Writer{buffer = row.type[:]}
			debugging.type_name_write(&type_writer, object, variable.type)
			system.written(&type_writer)
			location_writer := system.Writer{buffer = row.location[:]}
			location_write(&location_writer, variable)
			system.written(&location_writer)
			value_writer := system.Writer{buffer = row.value[:]}
			if located, why := variable_locate_in_frame(place, variable); why != "" {
				system.write_part(&value_writer, why)
			} else {
				debugging.value_write(&value_writer, &values, located)
			}
			system.written(&value_writer)
		}
		total += 1
	}
	return .Succeeded, i64(total)
}

// name_has_package says if a name has "::": the name of a global with its
// package.
name_has_package :: proc "contextless" (name: string) -> bool {
	for index in 0 ..< len(name) - 1 {
		if name[index] == ':' && name[index + 1] == ':' {
			return true
		}
	}
	return false
}

// A value that a path names, with the debug object of its type.
Named_Value :: struct {
	located: debugging.Located,
	object:  []u8,
}

// global_find gives the global with a name, in the first module of the
// process whose debug object has it.
global_find :: proc "contextless" (name: string) -> (value: Named_Value, found: bool) {
	for &record in report_modules.modules[:min(report_modules.count, op.PROCESS_MODULE_CAPACITY)] {
		object := debug_object_for(record.hash)
		if object == nil {
			continue
		}
		if global, has := debug_object.global_by_name(object, name); has {
			return {located = {type = global.type, in_memory = true, address = record.base + global.address}, object = object}, true
		}
	}
	return {}, false
}

// path_value gives the value that a path names: a variable of the frame,
// then a global; a name with a package is a global, and needs no thread.
// `argument` is the number of the path among the parameters of the export.
// A failure gives the result of the export.
path_value :: proc "contextless" (thread: i64, frame: i64, text: string, argument: i64, error: ^errors.Error_Record) -> (value: Named_Value, failure: call_outcome.Call_Outcome) {
	path, problem, at := debugging.path_parse(text)
	if problem != .None {
		return {}, refuse(error, .Argument_Refused, .Bad_Byte, .None, argument, i64(at), 0, at < len(text) ? i64(text[at]) : 0)
	}
	start: Named_Value
	found := false
	if !name_has_package(path.name) {
		place: Frame_Place
		place, failure = frame_of_arguments(thread, frame, false, error)
		if failure != .Succeeded {
			return {}, failure
		}
		if place.found.object != nil {
			if variable, has := debug_object.variable_by_name_at(place.found.object, place.found.offset, path.name); has {
				located, why := variable_locate_in_frame(place, variable)
				if why != "" {
					return {}, refuse(error, .Nothing_Has_That_Name, .Absent, .Readable_Variables, argument)
				}
				start = Named_Value{located = located, object = place.found.object}
				found = true
			}
		}
	}
	if !found {
		start, found = global_find(path.name)
	}
	if !found {
		return {}, refuse(error, .Nothing_Has_That_Name, .Absent, .Readable_Variables, argument)
	}
	values := value_context(start.object)
	located, resolve_problem, step := debugging.path_resolve(&values, start.located, &path)
	if resolve_problem != .None {
		// value: the step of the path, from 1; found: why (debugging.Resolve_Problem).
		return {}, refuse(error, .Argument_Refused, .Bad_Value, .None, argument, i64(step) + 1, i64(path.step_count), i64(resolve_problem))
	}
	return {located = located, object = start.object}, .Succeeded
}

// value gives one variable or one global by a path, as one row for each of its parts: the fields of a record, the elements of an array or of a slice, or one row for a value with no part; each row has the name, the type, the value by its type and the address.
//
// The path is a name, then steps: `.field`, `[number]` and `^`
// (`pair.next^.first`, `table[3]`, `debug_target::rounds`). The name is a
// variable that is visible at the instruction of the frame, else a global.
// A global is named with its package; a name with `::` needs no held
// thread, and `thread` and `frame` are not read. The field of a pointer to
// a record is the field of the record; `^` follows a pointer.
//
// A value by its type: an integer in decimal; a boolean; a float as its
// bits in hexadecimal, because the system has no code that writes a float
// in decimal; a pointer as an address, with the procedure or the global
// that holds it, and not followed; an enumeration by the name of its
// value; a record and an array in one line, bounded; a string by a second
// read of memory, at most 64 bytes; a slice as its count and its address.
// The table has at most 64 rows.
//
// - **thread**, **frame**: as for `locals`.
// - **path**: at most 160 bytes, and 8 steps.
//
// **Errors**: `No_Grant`, `Acts_For_Principal`; `Absent`,
// `Debugged_Processes`; `Refused`; `Absent`, `Threads` or
// `Held_Threads`; `Absent`, `Stack_Frames`; `Absent`,
// `Readable_Variables`, no variable and no global has the name, or
// the variable is not readable at this instruction; `Bad_Byte`, the
// text is not a path, with the offset of the byte; `Bad_Value`, a
// step names nothing: `value` is the step from 1 and `found` says why (1
// no such field, 2 not a record, 3 not an array, 4 an index past the end,
// 5 not a pointer, 6 a pointer of 0, 7 memory that the process does not
// map); `Absent`, `Processes`; `Too_Long`, `Bytes`.
//
// ```
// debugger.value(0, 0, "pair.next^.first")
// ```
@(export, link_name = "value")
value :: proc "c" (thread: i64, frame: i64, path: ^string, result: ^[]Value_Row, error: ^errors.Error_Record) -> (outcome: call_outcome.Call_Outcome, value: i64) {
	if failure := session_of_caller(error); failure != .Succeeded {
		return failure, 0
	}
	buffer: [TEXT_ARGUMENT_LIMIT]u8
	text, fits := text_copy(buffer[:], path)
	if !fits {
		return call_outcome.fail(error, .Argument_Refused, .Too_Long, .Bytes, 3, i64(len(path^)), TEXT_ARGUMENT_LIMIT)
	}
	named, failure := path_value(thread, frame, text, 3, error)
	if failure != .Succeeded {
		return failure, 0
	}
	values := value_context(named.object)
	total := 0
	for number in 0 ..< u32(debugging.VALUE_PART_LIMIT) {
		name_buffer: [16]u8
		part, name, has := debugging.value_part(&values, named.located, number, name_buffer[:])
		if !has {
			break
		}
		if total < len(result^) {
			row := &result[total]
			row^ = {}
			system.format(row.name[:], name == "" ? text : name)
			type_writer := system.Writer{buffer = row.type[:]}
			debugging.type_name_write(&type_writer, named.object, part.type)
			system.written(&type_writer)
			value_writer := system.Writer{buffer = row.value[:]}
			debugging.value_write(&value_writer, &values, part)
			system.written(&value_writer)
			if part.in_memory {
				hex_column(row.address[:], part.address)
			}
		}
		total += 1
	}
	return .Succeeded, i64(total)
}

// source gives the source line of the instruction of a frame, as one row: the line number, the mark `=>`, the path of the file and the hash of its content at the build.
//
// The system holds no source text: the row says so in `text`. A reader
// that has the sources shows the line only from a file whose BLAKE3 hash
// is `hash`; the command `modustool call` does so on the host, from the
// repository.
//
// - **thread**, **frame**: as for `locals`.
//
// **Errors**: `No_Grant`, `Acts_For_Principal`; `Absent`,
// `Debugged_Processes`; `Refused`; `Absent`, `Threads` or
// `Held_Threads`; `Absent`, `Debug_Objects`; `Absent`,
// `Stack_Frames`; `Absent`, `Source_Places`, the instruction has
// no source line; `Absent`, `Processes`.
//
// ```
// debugger.source(0, 0)
// ```
@(export, link_name = "source")
source :: proc "c" (thread: i64, frame: i64, result: ^[]Source_Row, error: ^errors.Error_Record) -> (outcome: call_outcome.Call_Outcome, value: i64) {
	if failure := session_of_caller(error); failure != .Succeeded {
		return failure, 0
	}
	place, failure := frame_of_arguments(thread, frame, true, error)
	if failure != .Succeeded {
		return failure, 0
	}
	line, has := debug_object.source_line_of(place.found.object, place.found.offset)
	if !has {
		return call_outcome.fail(error, .Nothing_Has_That_Name, .Absent, .Source_Places, 2)
	}
	if len(result^) > 0 {
		row := &result[0]
		row^ = {line = i64(line.line)}
		system.format(row.mark[:], "=>")
		system.format(row.text[:], "the source text is not on this machine")
		system.format(row.path[:], line.path)
		if line.content_hash_known {
			content_hash := line.content_hash
			system.format(row.hash[:], system.Hash{content_hash[:]})
		}
	}
	return .Succeeded, 1
}

// break_rows writes one row for each breakpoint of the debugger.
break_rows :: proc "contextless" (result: ^[]Break_Row) -> i64 {
	total := 0
	for &item, number in session.breaks {
		if item.kind == .None {
			continue
		}
		if total < len(result^) {
			row := &result[total]
			row^ = {number = i64(number), length = i64(item.length)}
			kind: string = item.kind == .Execute ? "execute" : "write"
			system.format(row.kind[:], kind)
			hex_column(row.address[:], item.address)
			system.format(row.place[:], string(item.place[:item.place_count]))
		}
		total += 1
	}
	return i64(total)
}

// break_set takes a free breakpoint, writes the breakpoints in each thread
// of the process, and gives the rows. A failure gives the result of the
// export.
break_set :: proc "contextless" (kind: op.Thread_Breakpoint_Kind, address: u64, length: u32, place: string, result: ^[]Break_Row, error: ^errors.Error_Record) -> (outcome: call_outcome.Call_Outcome, value: i64) {
	free := -1
	for item, number in session.breaks {
		if item.kind == .None {
			free = number
			break
		}
	}
	if free < 0 {
		return call_outcome.fail(error, .Budget_Or_Capacity_Exhausted, .Full, .Breakpoints, 0, 0, BREAK_CAPACITY)
	}
	item := &session.breaks[free]
	item^ = {kind = kind, address = address, length = length}
	item.place_count = len(system.format(item.place[:], place))
	if status := breaks_apply(); status != .Succeeded {
		// The rollback writes the breakpoints of before: when it holds,
		// nothing changed; when it fails too, some threads can keep the
		// new breakpoint, and the rows of break_list say which are set.
		item^ = {}
		return call_outcome.outcome_passed_on(session_refused(error, status), breaks_apply() != .Succeeded), 0
	}
	return .Succeeded, break_rows(result)
}

// break_at sets an execute breakpoint at a procedure or at a source line, and gives one row for each breakpoint of the debugger.
//
// The place is the full name of a procedure (`fault::three`): the
// breakpoint is at its first instruction. Or it is a file and a line
// (`src/modules/demonstrations/fault/main.odin:15`): the breakpoint is at the lowest
// instruction of the first row of the line table with that file and that
// line. The debug objects of the modules of the process give both. A
// breakpoint is a debug register of each thread of the process, not a
// byte in the code: the debugger has four, for breakpoints and watches
// together.
//
// - **place**: at most 160 bytes.
//
// **Errors**: `No_Grant`, `Acts_For_Principal`; `Absent`,
// `Debugged_Processes`; `Refused`, the kernel refused the
// breakpoints; `Absent`, `Debug_Objects`, no module of the process
// has a debug object; `Absent`, `Source_Places`, no procedure and no
// line has this place; `Full`, `Breakpoints`, the four breakpoints
// are in use; `Absent`, `Processes`; `Too_Long`, `Bytes`.
//
// ```
// debugger.break_at("fault::three")
// debugger.break_at("src/modules/demonstrations/fault/main.odin:15")
// ```
@(export, link_name = "break_at")
break_at :: proc "c" (place: ^string, result: ^[]Break_Row, error: ^errors.Error_Record) -> (outcome: call_outcome.Call_Outcome, value: i64) {
	if failure := session_of_caller(error); failure != .Succeeded {
		return failure, 0
	}
	buffer: [TEXT_ARGUMENT_LIMIT]u8
	text, fits := text_copy(buffer[:], place)
	if !fits {
		return call_outcome.fail(error, .Argument_Refused, .Too_Long, .Bytes, 1, i64(len(place^)), TEXT_ARGUMENT_LIMIT)
	}
	kind, name, line, parsed := debugging.place_parse(text)
	if !parsed {
		return call_outcome.fail(error, .Nothing_Has_That_Name, .Absent, .Source_Places, 1)
	}
	described := 0
	for &record in report_modules.modules[:min(report_modules.count, op.PROCESS_MODULE_CAPACITY)] {
		object := debug_object_for(record.hash)
		if object == nil {
			continue
		}
		described += 1
		offset: u64
		has: bool
		if kind == .Procedure {
			offset, has = debugging.procedure_start_by_name(object, name)
		} else {
			offset, has = debugging.line_first_offset(object, name, line)
		}
		if has {
			return break_set(.Execute, record.base + offset, 0, text, result, error)
		}
	}
	if described == 0 {
		return call_outcome.fail(error, .Nothing_Has_That_Name, .Absent, .Debug_Objects, 1)
	}
	return call_outcome.fail(error, .Nothing_Has_That_Name, .Absent, .Source_Places, 1)
}

// address_of_text gives the address that a text names: an address in
// hexadecimal ("0x403010") or in decimal, or the path of a global with
// its package. A failure gives the result of the export.
address_of_text :: proc "contextless" (text: string, argument: i64, error: ^errors.Error_Record) -> (address: u64, failure: call_outcome.Call_Outcome) {
	if parsed, is_address := debugging.address_parse(text); is_address {
		return parsed, .Succeeded
	}
	named: Named_Value
	// A variable of a frame has no thread here: -1 names none.
	named, failure = path_value(-1, 0, text, argument, error)
	if failure != .Succeeded {
		return 0, failure
	}
	if !named.located.in_memory {
		return 0, refuse(error, .Argument_Refused, .Bad_Value, .None, argument)
	}
	return named.located.address, .Succeeded
}

// watch sets a data breakpoint on the bytes that the process writes, and gives one row for each breakpoint of the debugger.
//
// A thread that writes one of the bytes stops after the instruction of
// the write. An access that the kernel makes for the process is not seen.
//
// - **place**: an address in hexadecimal (`0x403010`) or in decimal, or
//   the path of a global with its package (`debug_target::rounds`).
// - **length**: 1, 2, 4 or 8 bytes; the address is a multiple of it.
//
// **Errors**: `No_Grant`, `Acts_For_Principal`; `Absent`,
// `Debugged_Processes`; `Refused`; `Absent`, `Readable_Variables`,
// no global has the name; `Bad_Byte` or `Bad_Value`, the path;
// `Full`, `Breakpoints`; `Bad_Value`, a length that is not 1,
// 2, 4 or 8; `Not_Multiple`, the address is not a multiple of the
// length; `Absent`, `Processes`; `Too_Long`, `Bytes`.
//
// ```
// debugger.watch("debug_target::rounds", 8)
// ```
@(export, link_name = "watch")
watch :: proc "c" (place: ^string, length: value_kinds.Size_In_Bytes, result: ^[]Break_Row, error: ^errors.Error_Record) -> (outcome: call_outcome.Call_Outcome, value: i64) {
	if failure := session_of_caller(error); failure != .Succeeded {
		return failure, 0
	}
	buffer: [TEXT_ARGUMENT_LIMIT]u8
	text, fits := text_copy(buffer[:], place)
	if !fits {
		return call_outcome.fail(error, .Argument_Refused, .Too_Long, .Bytes, 1, i64(len(place^)), TEXT_ARGUMENT_LIMIT)
	}
	if length != 1 && length != 2 && length != 4 && length != 8 {
		return call_outcome.fail(error, .Argument_Refused, .Bad_Value, .None, 2, i64(length), 8)
	}
	address, failure := address_of_text(text, 1, error)
	if failure != .Succeeded {
		return failure, 0
	}
	if address % u64(length) != 0 {
		return call_outcome.fail(error, .Argument_Refused, .Not_Multiple, .None, 1, i64(address), i64(length), i64(address % u64(length)))
	}
	return break_set(.Write, address, u32(length), text, result, error)
}

// breaks gives one row for each breakpoint of the debugger: its number, its kind (`execute` or `write`), its address, the bytes of a watch, and the text that named it.
//
// **Errors**: `No_Grant`, `Acts_For_Principal`; `Absent`,
// `Debugged_Processes`; `Absent`, `Processes`.
//
// ```
// debugger.breaks()
// ```
@(export, link_name = "breaks")
breaks :: proc "c" (result: ^[]Break_Row, error: ^errors.Error_Record) -> (outcome: call_outcome.Call_Outcome, value: i64) {
	if failure := session_of_caller(error); failure != .Succeeded {
		return failure, 0
	}
	return .Succeeded, break_rows(result)
}

// break_remove removes one breakpoint of the debugger from each thread of the process, and gives one row for each breakpoint that stays.
//
// - **number**: the number of a breakpoint, as `breaks()` gives it.
//
// **Errors**: `No_Grant`, `Acts_For_Principal`; `Absent`,
// `Debugged_Processes`; `Refused`; `Absent`, `Breakpoints`,
// the number names no breakpoint; `Absent`, `Processes`.
//
// ```
// debugger.break_remove(0)
// ```
@(export, link_name = "break_remove")
break_remove :: proc "c" (number: i64, result: ^[]Break_Row, error: ^errors.Error_Record) -> (outcome: call_outcome.Call_Outcome, value: i64) {
	if failure := session_of_caller(error); failure != .Succeeded {
		return failure, 0
	}
	if number < 0 || number >= BREAK_CAPACITY || session.breaks[number].kind == .None {
		return call_outcome.fail(error, .Nothing_Has_That_Name, .Absent, .Breakpoints, 1)
	}
	removed, step_over := session.breaks[number], session.step_over
	// The breakpoint of a step over a call: that step ends with it.
	if session.step_over.active && session.step_over.place == int(number) {
		session.step_over = {}
	}
	session.breaks[number] = {}
	if status := breaks_apply(); status != .Succeeded {
		// The breakpoint comes back: when its rollback holds, nothing
		// changed; when it fails too, some threads can lack the breakpoint,
		// which the rows of break_list still show.
		session.breaks[number], session.step_over = removed, step_over
		return call_outcome.outcome_passed_on(session_refused(error, status), breaks_apply() != .Succeeded), 0
	}
	return .Succeeded, break_rows(result)
}

// step_one runs one instruction of a thread that is held or stopped: it
// writes the trap flag in its registers, lets it run, and waits for its
// next stop until a deadline. `stepped` is false when the thread did not
// stop in time: a thread in a wait of the kernel runs its next instruction
// only when its wait ends; its stop then comes as an event.
step_one :: proc "contextless" (number: u64, deadline: u64) -> (stepped: bool, at_breakpoint: bool, status: call_outcome.Call_Outcome) {
	image_of_thread: op.Thread_Registers
	image_of_thread, status = system.thread_registers_read(session.process, number)
	if status != .Succeeded {
		return false, false, status
	}
	image_of_thread.rflags |= FLAG_TRAP
	status = system.thread_registers_write(session.process, number, image_of_thread)
	if status != .Succeeded {
		return false, false, status
	}
	session.threads[number].stepping = true
	status = thread_release(number)
	if status != .Succeeded {
		return false, false, status
	}
	for {
		record, came := system.fault_record_next(deadline)
		if !came {
			return false, false, .Succeeded
		}
		record_keep(record, record.thread == number)
		if record.thread == number {
			return true, record.kind == u64(op.Fault_Kind.Debug) && record.error_code & op.DEBUG_STATUS_BREAKPOINTS != 0, .Succeeded
		}
	}
}

// step runs one instruction of a thread that is held or stopped, and gives its row at its new instruction.
//
// The debugger writes the trap flag in the registers of the thread and
// lets it run: the processor stops it after one instruction. A thread
// that waits in the kernel runs its next instruction only when its wait
// ends: the export waits up to the 60 s hang bound, then gives the row of a
// thread that runs, with `pending` 1, and the stop comes later as an event. The
// end of a step that the export waited for is its result, and no event.
//
// - **thread**: the number of a thread that is held or stopped.
//
// **Errors**: `No_Grant`, `Acts_For_Principal`; `Absent`,
// `Debugged_Processes`; `Refused`; `Absent`, `Threads` or
// `Held_Threads`; `Absent`, `Processes`.
//
// ```
// debugger.step(0)
// ```
@(export, link_name = "step")
step :: proc "c" (thread: i64, result: ^[]Thread_Row, error: ^errors.Error_Record) -> (outcome: call_outcome.Call_Outcome, value: i64) {
	if failure := session_of_caller(error); failure != .Succeeded {
		return failure, 0
	}
	number, failure := thread_of_argument(thread, true, error)
	if failure != .Succeeded {
		return failure, 0
	}
	stepped, _, status := step_one(number, system.time() + STEP_WAIT_MILLISECONDS)
	if status != .Succeeded {
		return session_refused(error, status), 0
	}
	return .Succeeded, thread_rows(result, thread, i64(stepped ? 0 : 1))
}

// step_line runs a thread that is held or stopped until the source line of its instruction changes, and gives its row there.
//
// It runs one instruction at a time, until the instruction has a source
// line that is not the line of the start, in the same file or in another:
// it enters a procedure that the line calls. A breakpoint or a watch that
// the thread reaches before the line changes ends the export there: the
// row is the row of the thread at the breakpoint, with `pending` 0, and
// the stop is also an event. The whole export has two
// bounds: 4096 instructions, and the 60 s hang bound, because the debugged process
// chooses how long one of its instructions takes and the service serves
// each caller with one thread. At a bound the row has `pending` 1: the
// line did not change yet. When its state is `stopped`, call `step_line`
// again; when the thread runs (it waits in the kernel), its stop comes as
// an event.
//
// - **thread**: the number of a thread that is held or stopped.
//
// **Errors**: as for `step`.
//
// ```
// debugger.step_line(0)
// ```
@(export, link_name = "step_line")
step_line :: proc "c" (thread: i64, result: ^[]Thread_Row, error: ^errors.Error_Record) -> (outcome: call_outcome.Call_Outcome, value: i64) {
	if failure := session_of_caller(error); failure != .Succeeded {
		return failure, 0
	}
	number, failure := thread_of_argument(thread, true, error)
	if failure != .Succeeded {
		return failure, 0
	}
	image_of_thread, status := system.thread_registers_read(session.process, number)
	if status != .Succeeded {
		return session_refused(error, status), 0
	}
	start := place_of_address(image_of_thread.rip).place
	deadline := system.time() + STEP_LINE_WAIT_MILLISECONDS
	pending: i64 = 1
	stepped_once := false
	for _ in 0 ..< STEP_LINE_INSTRUCTION_LIMIT {
		if system.time() >= deadline {
			break
		}
		stepped, at_breakpoint: bool
		stepped, at_breakpoint, status = step_one(number, deadline)
		if status != .Succeeded {
			return step_refused(error, status, stepped_once), 0
		}
		if !stepped {
			break
		}
		stepped_once = true
		// A breakpoint or a watch that the thread reached: it stops
		// there, as it does with no step, and the stop is an event.
		if at_breakpoint {
			pending = 0
			break
		}
		image_of_thread, status = system.thread_registers_read(session.process, number)
		if status != .Succeeded {
			return step_refused(error, status, stepped_once), 0
		}
		now := place_of_address(image_of_thread.rip).place
		if now.line != 0 && (now.line != start.line || now.file != start.file) {
			pending = 0
			break
		}
	}
	return .Succeeded, thread_rows(result, thread, pending)
}

// step_refused gives the result of step_line or step_over when a kernel
// operation refused in the middle of the steps. After one step the thread
// is where the last step left it, which its row does not show: the caller
// reads the thread again (thread_rows).
step_refused :: proc "contextless" (error: ^errors.Error_Record, status: call_outcome.Call_Outcome, stepped_once: bool) -> call_outcome.Call_Outcome {
	return call_outcome.outcome_passed_on(session_refused(error, status), stepped_once)
}

// The bytes of the longest call instruction: a call was made when the stack
// holds, 8 bytes lower, the address of an instruction at most this far after
// the one that ran.
CALL_INSTRUCTION_SIZE_LIMIT :: 7

// call_return_of says if the instruction that a step ran was a call, from
// the registers before and after it: the stack address is 8 bytes lower,
// and the 8 bytes there are the address of the instruction after the call.
// It gives that address.
call_return_of :: proc "contextless" (before, after: op.Thread_Registers) -> (return_address: u64, called: bool) {
	if after.rsp + 8 != before.rsp {
		return 0, false
	}
	bytes: [8]u8
	if !process_memory_read(nil, after.rsp, bytes[:]) {
		return 0, false
	}
	return_address = transmute(u64)bytes
	return return_address, return_address > before.rip && return_address <= before.rip + CALL_INSTRUCTION_SIZE_LIMIT
}

// step_over_end removes the breakpoint of a step over a call.
step_over_end :: proc "contextless" () -> (status: call_outcome.Call_Outcome) {
	if !session.step_over.active {
		return .Succeeded
	}
	session.breaks[session.step_over.place] = {}
	session.step_over = {}
	return breaks_apply()
}

// call_run_to_return lets a thread that just entered a call run until the
// call returns, or until a deadline. It puts a breakpoint at the
// instruction after the call, in a free place of the breakpoints of the
// session.
//
// - `returned`: the thread is at the instruction after the call.
// - `stopped_inside`: the thread stopped before that: at a breakpoint or a
//   watch of the caller, or by a fault. Its stop is an event.
// - neither: no breakpoint was free (the thread is at the first instruction
//   of the call), or the call did not return before the deadline: the
//   thread runs, and its breakpoint stays for the next `step_over`.
call_run_to_return :: proc "contextless" (number: u64, return_address: u64, stack_after_return: u64, deadline: u64) -> (returned: bool, stopped_inside: bool, status: call_outcome.Call_Outcome) {
	if !session.step_over.active {
		place := -1
		for item, index in session.breaks {
			if item.kind == .None {
				place = index
				break
			}
		}
		if place < 0 {
			return false, false, .Succeeded
		}
		text := "the return of a call, for step_over"
		session.breaks[place] = {kind = .Execute, address = return_address, place_count = len(text)}
		copy(session.breaks[place].place[:], text)
		session.step_over = {active = true, thread = number, place = place, stack = stack_after_return}
		if status = breaks_apply(); status != .Succeeded {
			step_over_end()
			return false, false, status
		}
	}
	for {
		if status = thread_release(number); status != .Succeeded {
			return false, false, status
		}
		for {
			record, came := system.fault_record_next(deadline)
			if !came {
				return false, false, .Succeeded
			}
			record_keep(record, false, record.thread == number ? session.step_over.place : -1)
			if record.thread == number {
				break
			}
		}
		registers, read := system.thread_registers_read(session.process, number)
		if read != .Succeeded {
			return false, false, read
		}
		if registers.rip != session.breaks[session.step_over.place].address {
			// Another stop, inside the call: the thread stays there.
			status = step_over_end()
			return false, true, status
		}
		if registers.rsp == session.step_over.stack {
			// One line of the log: a reader sees that the thread ran through
			// the call, and did not stop in it.
			system.log_fact(.Info, Step_Over_Ran_To_End{thread = number, debugged_process = value_kinds.module_name_field(session_name())})
			status = step_over_end()
			return true, false, status
		}
		// The return of a deeper call of the same procedure: the thread
		// passes the breakpoint by one step, then runs again.
		session.breaks[session.step_over.place].kind = .None
		if status = breaks_apply(); status != .Succeeded {
			return false, false, status
		}
		stepped: bool
		stepped, _, status = step_one(number, deadline)
		session.breaks[session.step_over.place].kind = .Execute
		if applied := breaks_apply(); status == .Succeeded {
			status = applied
		}
		if status != .Succeeded || !stepped {
			return false, false, status
		}
	}
}

// step_over runs a thread to the next line of its procedure, and gives its row there: a call of the line runs to its end.
//
// It is `step_line`, with one difference. When an instruction of the line
// calls a procedure, the debugger puts a breakpoint at the instruction
// after the call and lets the thread run to it: the thread does not stop
// inside the call. The breakpoint takes one of the four places of the
// breakpoints of the process, and leaves it when the thread is back. With
// no free place, the thread stops at the first line of the call, as with
// `step_line`.
//
// A call that does not return within 2000 ms leaves the thread running,
// with `pending` 1 and the breakpoint in place: the stop at the return
// comes as an event, and the next `step_over` of the thread goes on from
// there. A breakpoint, a watch or a fault inside the call stops the thread
// there, as with no step, and the stop is an event.
//
// - **thread**: the number of a thread that is held or stopped.
//
// **Errors**: as for `step`.
//
// ```
// debugger.step_over(0)
// ```
@(export, link_name = "step_over")
step_over :: proc "c" (thread: i64, result: ^[]Thread_Row, error: ^errors.Error_Record) -> (outcome: call_outcome.Call_Outcome, value: i64) {
	if failure := session_of_caller(error); failure != .Succeeded {
		return failure, 0
	}
	number, failure := thread_of_argument(thread, true, error)
	if failure != .Succeeded {
		return failure, 0
	}
	// The call of an earlier step over, of this thread: it is back at the
	// instruction after the call, and its breakpoint goes. Of another
	// thread, or at another instruction: that step ends here.
	if session.step_over.active {
		if status := step_over_end(); status != .Succeeded {
			return session_refused(error, status), 0
		}
	}
	registers, status := system.thread_registers_read(session.process, number)
	if status != .Succeeded {
		return session_refused(error, status), 0
	}
	start := place_of_address(registers.rip).place
	deadline := system.time() + STEP_LINE_WAIT_MILLISECONDS
	pending: i64 = 1
	stepped_once := false
	for _ in 0 ..< STEP_LINE_INSTRUCTION_LIMIT {
		if system.time() >= deadline {
			break
		}
		before := registers
		stepped, at_breakpoint: bool
		stepped, at_breakpoint, status = step_one(number, deadline)
		if status != .Succeeded {
			return step_refused(error, status, stepped_once), 0
		}
		if !stepped {
			break
		}
		stepped_once = true
		if at_breakpoint {
			pending = 0
			break
		}
		registers, status = system.thread_registers_read(session.process, number)
		if status != .Succeeded {
			return step_refused(error, status, stepped_once), 0
		}
		if return_address, called := call_return_of(before, registers); called {
			returned, stopped_inside: bool
			returned, stopped_inside, status = call_run_to_return(number, return_address, before.rsp, deadline)
			if status != .Succeeded {
				return step_refused(error, status, stepped_once), 0
			}
			if stopped_inside {
				pending = 0
				break
			}
			if !returned && session.step_over.active {
				// The call runs past the deadline.
				break
			}
			registers, status = system.thread_registers_read(session.process, number)
			if status != .Succeeded {
				return step_refused(error, status, stepped_once), 0
			}
		}
		now := place_of_address(registers.rip).place
		if now.line != 0 && (now.line != start.line || now.file != start.file) {
			pending = 0
			break
		}
	}
	return .Succeeded, thread_rows(result, thread, pending)
}

// memory gives the bytes of the process from an address, sixteen in each row: the address, the bytes in hexadecimal, and their printable characters.
//
// The kernel reads only the pages that the process maps, can read and
// that have a frame: the table ends before the first page that is not so.
// The read changes nothing of the process.
//
// - **place**: an address in hexadecimal (`0x403010`) or in decimal, or
//   the path of a global with its package.
// - **count**: 1 to 4096 bytes.
//
// **Errors**: `No_Grant`, `Acts_For_Principal`; `Absent`,
// `Debugged_Processes`; `Absent`, `Readable_Variables`; `Bad_Byte`
// or `Bad_Value`, the path; `Bad_Value`, a count that is not 1
// to 4096; `Bad_Address`, the process does not map the first byte;
// `Absent`, `Processes`; `Too_Long`, `Bytes`.
//
// ```
// debugger.memory("debug_target::table", 64)
// ```
@(export, link_name = "memory")
memory :: proc "c" (place: ^string, count: value_kinds.Size_In_Bytes, result: ^[]Memory_Row, error: ^errors.Error_Record) -> (outcome: call_outcome.Call_Outcome, value: i64) {
	if failure := session_of_caller(error); failure != .Succeeded {
		return failure, 0
	}
	buffer: [TEXT_ARGUMENT_LIMIT]u8
	text, fits := text_copy(buffer[:], place)
	if !fits {
		return call_outcome.fail(error, .Argument_Refused, .Too_Long, .Bytes, 1, i64(len(place^)), TEXT_ARGUMENT_LIMIT)
	}
	if count < 1 || count > MEMORY_COUNT_LIMIT {
		return call_outcome.fail(error, .Argument_Refused, .Bad_Value, .None, 2, i64(count), MEMORY_COUNT_LIMIT)
	}
	address, failure := address_of_text(text, 1, error)
	if failure != .Succeeded {
		return failure, 0
	}
	thread, has_thread := any_thread()
	copied: u64
	status := call_outcome.Call_Outcome.Wrong_State
	if has_thread {
		copied, status = system.thread_memory_read(session.process, thread, address, memory_bytes[:int(count)])
	}
	if status != .Succeeded || copied == 0 {
		return call_outcome.fail(error, .Argument_Refused, .Bad_Address, .None, 1, i64(address), i64(count))
	}
	digits := system.HEX_DIGITS
	total := 0
	for start := 0; start < int(copied); start += 16 {
		if total < len(result^) {
			row := &result[total]
			row^ = {}
			hex_column(row.address[:], address + u64(start))
			for index in 0 ..< min(16, int(copied) - start) {
				b := memory_bytes[start + index]
				row.bytes[index * 3] = digits[b >> 4]
				row.bytes[index * 3 + 1] = digits[b & 15]
				if index < 15 && start + index + 1 < int(copied) {
					row.bytes[index * 3 + 2] = ' '
				}
				row.text[index] = b >= 0x20 && b <= 0x7E ? b : '.'
			}
		}
		total += 1
	}
	return .Succeeded, i64(total)
}

// event_rows writes one row for each stop that the service kept, and
// forgets the stops that it gave.
event_rows :: proc "contextless" (result: ^[]Event_Row) -> i64 {
	given := min(session.event_count, len(result^))
	for index in 0 ..< given {
		event := &session.events[index]
		row := &result[index]
		row^ = {thread = i64(event.thread)}
		system.format(row.kind[:], string(event.kind[:event.kind_count]))
		hex_column(row.instruction[:], event.instruction)
		place_columns(place_of_address(event.instruction), row.module[:], row.procedure[:], &row.offset, row.file[:], &row.line)
	}
	total := session.event_count
	// The stops that the table had no room for stay for the next call.
	for index in given ..< session.event_count {
		session.events[index - given] = session.events[index]
	}
	session.event_count -= given
	if session.events_lost != 0 {
		system.log_fact(.Info, Events_Lost{stops = session.events_lost, debugged_process = value_kinds.module_name_field(session_name())})
		session.events_lost = 0
	}
	return i64(total)
}

// events gives one row for each stop of a thread since the last call: the thread, the kind (`breakpoint N`, `watch N`, `step`, `int3` or `int1`), and the instruction where the thread goes on, with its module, its procedure, its file and its line.
//
// The end of a step that `step` or `step_line` waited for is the result of
// that export, and not an event; a step that ended after its export
// stopped waiting is an event of the kind `step`.
//
// A thread that stopped waits for the debugger: `release`, `step` or
// `continue_all` lets it run. After an execute breakpoint the instruction
// is the one of the breakpoint, which did not run; after a watch and after
// a step it is the next one. The service keeps 32 stops.
//
// **Errors**: `No_Grant`, `Acts_For_Principal`; `Absent`,
// `Debugged_Processes`; `Absent`, `Processes`.
//
// ```
// debugger.events()
// ```
@(export, link_name = "events")
events :: proc "c" (result: ^[]Event_Row, error: ^errors.Error_Record) -> (outcome: call_outcome.Call_Outcome, value: i64) {
	if failure := session_of_caller(error); failure != .Succeeded {
		return failure, 0
	}
	return .Succeeded, event_rows(result)
}

// wait_stop waits until a thread of the process stops, at most the given milliseconds and 3000, and gives the rows of `events`.
//
// A caller learns of a stop with this export, with no loop of `events()`:
// the call returns at once when a stop waits already, at the next stop,
// or with no row when the time ends. The service serves no other call
// while it waits, and the service `remote` ends a call and its connection
// after 60 s: so the wait is 60 000 ms at most, whatever the caller
// gives. A caller that waits longer calls again, or reads `events()` after
// the line of the stop in the log.
//
// - **milliseconds**: the longest wait; 0 or less does not wait; more than
//   60 000 is 60 000.
//
// **Errors**: as for `events`.
//
// ```
// debugger.wait_stop(3000)
// ```
@(export, link_name = "wait_stop")
wait_stop :: proc "c" (milliseconds: value_kinds.Time_In_Milliseconds, result: ^[]Event_Row, error: ^errors.Error_Record) -> (outcome: call_outcome.Call_Outcome, value: i64) {
	if failure := session_of_caller(error); failure != .Succeeded {
		return failure, 0
	}
	if session.event_count == 0 && milliseconds > 0 {
		deadline := system.time() + u64(min(milliseconds, WAIT_STOP_LIMIT_MILLISECONDS))
		if record, came := system.fault_record_next(deadline); came {
			record_keep(record)
			records_take()
		}
	}
	return .Succeeded, event_rows(result)
}

// record_start asks the kernel to record the process into an input history, and gives the row of the record.
//
// The service makes the history, 16 pages of its own memory, and the
// kernel writes into it each process input of the process: the
// completions of its kernel entries, the trapped reads of the cycle
// counter and of `cpuid`, and the changes of its point copies
// (src/md/features/record_and_replay.md). The record needs the right
// Debug on the process, which the attach gave. The kernel records only a
// process that did not run yet, so an attach to a process that runs gets
// the refusal: `record("clock")` starts a process recorded from its first
// instruction. The kernel refuses a process that holds a device. An
// earlier history goes, with its checkpoints.
//
// **Errors**: `No_Grant`, `Acts_For_Principal`; `Absent`,
// `Debugged_Processes`; the record of the kernel: `State`,
// `Processes` for a process that ran already, that the kernel cannot
// record, or that another recorder records; `Refused` with the status of
// the kernel for the history; `Absent`, `Processes`; `Full`,
// `Input_Histories`, a record of the process runs already.
//
// ```
// debugger.record_start()
// ```
@(export, link_name = "record_start")
record_start :: proc "c" (result: ^[]Record_Row, error: ^errors.Error_Record) -> (outcome: call_outcome.Call_Outcome, value: i64) {
	if failure := session_of_caller(error); failure != .Succeeded {
		return failure, 0
	}
	record_state_refresh()
	if record_session.state == .Recording {
		return call_outcome.fail(error, .Wrong_State, .State, .Input_Histories, 0, 0, 1)
	}
	if failure := record_begin(error); failure != .Succeeded {
		return failure, 0
	}
	return record_rows(result, error)
}

// record_end ends the record of the process, and gives the row of the record with its end.
//
// The kernel writes the end record into the input history and stops
// writing it. The history and its checkpoints stay until the next record,
// after the end of the debugging too, so `replay_status`,
// `replay_step_back` and `replay_start` still read it.
//
// **Errors**: `No_Grant`, `Acts_For_Principal`; `Absent`,
// `Debugged_Processes`; the record of the kernel; `Absent`,
// `Processes`; `Absent`, `Input_Histories`, no record runs:
// none started, or the kernel ended it already.
//
// ```
// debugger.record_end()
// ```
@(export, link_name = "record_end")
record_end :: proc "c" (result: ^[]Record_Row, error: ^errors.Error_Record) -> (outcome: call_outcome.Call_Outcome, value: i64) {
	if failure := session_of_caller(error); failure != .Succeeded {
		return failure, 0
	}
	record_state_refresh()
	if record_session.state != .Recording {
		return call_outcome.fail(error, .Nothing_Has_That_Name, .Absent, .Input_Histories)
	}
	if status := system.process_record_end(session.process, error); status != .Succeeded {
		return session_refused(error, status), 0
	}
	record_session.state = .Ended
	return record_rows(result, error)
}

// record starts a process held before its first instruction, makes the service its debugger, records it from that instruction, then lets it run, and gives the row of the record.
//
// It is `attach`, `record_start` and the start of the process in one
// step: the root service starts the module for the caller as `start`
// does, holds it before its first instruction, and gives the service the
// debug access under the rule of `attach`. So the kernel records each
// process input from the first instruction
// (src/md/features/record_and_replay.md, "The frequent tasks"). Memory
// that the process and another process both write is recorded too: the
// other process writes only while the process is at an input point.
//
// - **process**: the name of a module of the boot image, at most 31 bytes.
//
// **Errors**:
//
// - `No_Grant`, `Acts_For_Principal`.
// - `Full`, `Debugged_Processes`: the service debugs a process
//   already; `detach()` first.
// - the record of the root service: those of `attach` and of
//   `start`; `Full`, `Debugged_Processes` when the caller has a held
//   process already. Or the record of the kernel: `State`, `Processes`
//   for a process that the kernel cannot record; `Refused` with the
//   status of the kernel.
// - `Absent`, `Processes`: the process stopped before it ran.
// - `Bad_Value`, `Processes`: two held processes have this name
//   and this module.
// - `Too_Long`, `Bytes`.
//
// ```
// connect("debugger")
// debugger.record("clock")
// ```
@(export, link_name = "record")
record :: proc "c" (process: ^string, result: ^[]Record_Row, error: ^errors.Error_Record) -> (outcome: call_outcome.Call_Outcome, value: i64) {
	caller := system.service_caller()
	if caller == nil || caller.grant & isolated.CALLER_ACTS_FOR_PRINCIPAL == 0 {
		return call_outcome.fail(error, .Grant_Or_Right_Missing, .No_Grant, .Acts_For_Principal)
	}
	buffer: [PROCESS_NAME_LIMIT]u8
	name, fits := text_copy(buffer[:], process)
	if !fits || name == "" {
		return call_outcome.fail(error, .Argument_Refused, .Too_Long, .Bytes, 1, i64(len(process^)), PROCESS_NAME_LIMIT)
	}
	// A session whose debug access ended holds nothing.
	if session.attached {
		if kind, _, _ := system.handle_state(session.process); kind != .Process {
			session_end("the debug access was revoked")
		}
	}
	if session.attached {
		return call_outcome.fail(error, .Callee_Busy, .Full, .Debugged_Processes, 0, 0, 1)
	}
	completion, answered := root_debug_start(name, caller.ring_memory, .Start_Held)
	if !answered {
		// The request stays: when its completion comes, the held process
		// stops (root_completion_take).
		return call_outcome.fail(error, .Callee_Unavailable, .No_Answer, .Milliseconds, 0, 0, ROOT_ANSWER_MILLISECONDS)
	}
	if completion.kind != u32(call_outcome.Call_Outcome.Succeeded) {
		return root_refusal_taken(error, completion), 0
	}
	if failure := held_session_begin(name, caller, completion.values, error); failure != .Succeeded {
		return failure, 0
	}
	if failure := record_begin(error); failure != .Succeeded {
		// A start that asked for a record does not run unrecorded.
		root_debug_start(name, caller.ring_memory, .Abandon)
		session_end("the record did not start")
		return failure, 0
	}
	released, released_answered := root_debug_start(name, caller.ring_memory, .Release)
	if !released_answered {
		return call_outcome.fail(error, .Callee_Unavailable, .No_Answer, .Milliseconds, 0, 0, ROOT_ANSWER_MILLISECONDS)
	}
	if released.kind != u32(call_outcome.Call_Outcome.Succeeded) {
		return root_refusal_taken(error, released), 0
	}
	return record_rows(result, error)
}

// replay_start runs the recorded module again from the input history of the caller, and gives the row of the record: the replay reaches the same instructions with the same values, or stops at the first difference.
//
// The root service starts the module of the history again with no start
// grant, held before its first instruction; the kernel writes the context
// of the record into it, answers each kernel entry, each read of the cycle
// counter and each `cpuid` from the history, and stops it at the first
// difference (src/md/features/record_and_replay.md, "The replay"). The
// row is `replaying` while it runs, then `replayed`, with why it ended
// and the input point of a divergence. A replay sends nothing to any
// process: a process that maps memory that it received from another
// process diverges at that map.
//
// **Errors**: `No_Grant`, `Acts_For_Principal`; the record of
// the root service or of the kernel; `Absent`, `Processes`, the
// replay stopped before it ran; `Absent`, `Input_Histories`, the
// caller has no history; `Full`, `Input_Histories`, the record or
// a replay runs; `Bad_Value`, `Input_Histories`, the module of
// the boot image is not the module of the history; `Damaged`,
// `Input_Histories`.
//
// ```
// debugger.replay_start()
// ```
@(export, link_name = "replay_start")
replay_start :: proc "c" (result: ^[]Record_Row, error: ^errors.Error_Record) -> (outcome: call_outcome.Call_Outcome, value: i64) {
	if failure := record_of_caller(error); failure != .Succeeded {
		return failure, 0
	}
	switch record_session.state {
	case .None:
		return call_outcome.fail(error, .Nothing_Has_That_Name, .Absent, .Input_Histories)
	case .Recording, .Replaying:
		return call_outcome.fail(error, .Wrong_State, .State, .Input_Histories, 0, 0, 1)
	case .Ended, .Replayed:
	}
	if failure := replay_begin(system.service_caller(), error); failure != .Succeeded {
		return failure, 0
	}
	return record_rows(result, error)
}

// replay_status gives the row of the record: its state, its input points, its bytes, why it ended, and its checkpoints.
//
// A record that the kernel ended by itself shows `ended`, with its
// reason: the process stopped, the history is full, the bound of one
// stint, or a revocation. While the process runs, the row is the history
// at one moment. A replay shows `replaying`, then `replayed` with why
// it ended and the input point of a divergence. The history stays after
// the process and the debugging end, until the next record: no attach is
// needed to read it.
//
// **Errors**: `No_Grant`, `Acts_For_Principal`; `Absent`,
// `Input_Histories`, the caller has no history; `Damaged`,
// `Input_Histories`, the header of the history is not valid.
//
// ```
// debugger.replay_status()
// ```
@(export, link_name = "replay_status")
replay_status :: proc "c" (result: ^[]Record_Row, error: ^errors.Error_Record) -> (outcome: call_outcome.Call_Outcome, value: i64) {
	if failure := record_of_caller(error); failure != .Succeeded {
		return failure, 0
	}
	return record_rows(result, error)
}

// replay_checkpoint keeps a checkpoint of a held thread at the last input point of the history, and gives one row for each checkpoint.
//
// The checkpoint keeps the input point, the bytes of the history before
// it, and the instruction and the stack pointer of the thread. It copies
// no memory yet: a replay from it runs the module again from its start
// to that point. The service keeps 32 checkpoints; a newer one takes the
// place of the oldest.
//
// - **thread**: the number of a thread that is held or stopped.
//
// **Errors**: `No_Grant`, `Acts_For_Principal`; `Absent`,
// `Debugged_Processes`; `Refused`, with the status of the
// kernel; `Absent`, `Threads` or `Held_Threads`; `Absent`,
// `Processes`; `Absent`, `Input_Histories`, no record
// runs; `Damaged`, `Input_Histories`; `Exists`, `Checkpoints`,
// a checkpoint is at this input point already: the thread ran no
// kernel entry since.
//
// ```
// debugger.replay_checkpoint(0)
// ```
@(export, link_name = "replay_checkpoint")
replay_checkpoint :: proc "c" (thread: i64, result: ^[]Checkpoint_Row, error: ^errors.Error_Record) -> (outcome: call_outcome.Call_Outcome, value: i64) {
	if failure := session_of_caller(error); failure != .Succeeded {
		return failure, 0
	}
	record_state_refresh()
	if record_session.state != .Recording || record_session.caller_ring != session.caller_ring {
		return call_outcome.fail(error, .Nothing_Has_That_Name, .Absent, .Input_Histories)
	}
	number, failure := thread_of_argument(thread, true, error)
	if failure != .Succeeded {
		return failure, 0
	}
	registers, status := system.thread_registers_read(session.process, number)
	if status != .Succeeded {
		return session_refused(error, status), 0
	}
	header, _, ok := history_header_read()
	if !ok {
		return call_outcome.fail(error, .Data_Damaged, .Damaged, .Input_Histories)
	}
	checkpoint := input_history.Replay_Checkpoint {
		id                  = record_session.checkpoints.last_id + 1,
		position            = {point_number = header.point_count},
		history_byte_offset = header.written_bytes,
		instruction_address = registers.rip,
		stack_pointer       = registers.rsp,
	}
	if !input_history.checkpoint_ring_push(&record_session.checkpoints, checkpoint) {
		return call_outcome.fail(error, .Name_Already_Taken, .Exists, .Checkpoints, 0, i64(header.point_count))
	}
	return .Succeeded, checkpoint_rows(result)
}

// replay_step_back gives the way back by some input points: the nearest checkpoint at or before the target point, and the input points that a replay runs from it.
//
// The replay is deterministic, so an earlier state is the state that a
// replay from the checkpoint reaches again after these points
// (src/md/features/record_and_replay.md, "The debugger: step back, and a
// watch back"). The row is that plan; the debugger runs no replay yet.
//
// - **points**: the input points to go back, from 1 to the points of the
//   history.
//
// **Errors**: `No_Grant`, `Acts_For_Principal`; `Absent`,
// `Input_Histories`, the caller has no history; `Damaged`,
// `Input_Histories`; `Out_Of_Range`, `Input_Histories`, 0
// points, or more than the history holds; `Absent`, `Checkpoints`,
// no checkpoint is at or before the target point.
//
// ```
// debugger.replay_step_back(1)
// ```
@(export, link_name = "replay_step_back")
replay_step_back :: proc "c" (points: i64, result: ^[]Step_Back_Row, error: ^errors.Error_Record) -> (outcome: call_outcome.Call_Outcome, value: i64) {
	if failure := record_of_caller(error); failure != .Succeeded {
		return failure, 0
	}
	header, _, ok := history_header_read()
	if !ok {
		return call_outcome.fail(error, .Data_Damaged, .Damaged, .Input_Histories)
	}
	if points <= 0 || u64(points) > header.point_count {
		return call_outcome.fail(error, .Argument_Refused, .Out_Of_Range, .Input_Histories, 1, points, i64(header.point_count))
	}
	target := input_history.Replay_Position{point_number = header.point_count - u64(points)}
	plan := input_history.step_back_to_position_plan(&record_session.checkpoints, target)
	switch plan.status {
	case .Ok:
	case .No_Prior_Checkpoint, .Invalid_Request:
		return call_outcome.fail(error, .Nothing_Has_That_Name, .Absent, .Checkpoints, 1, i64(target.point_number))
	case .At_Start:
		return call_outcome.fail(error, .Argument_Refused, .Out_Of_Range, .Input_Histories, 1, points, i64(header.point_count))
	}
	if len(result^) > 0 {
		row := &result[0]
		row^ = {
			checkpoint = i64(plan.checkpoint.id),
			start      = i64(plan.start_position.point_number),
			target     = i64(plan.target_position.point_number),
			points     = i64(plan.replay_points_to_advance),
			offset     = i64(plan.history_start_offset),
		}
		hex_column(row.instruction[:], plan.checkpoint.instruction_address)
		hex_column(row.stack[:], plan.checkpoint.stack_pointer)
	}
	return .Succeeded, 1
}

// watch_back gives the last input of the history that wrote a byte of a range, and the checkpoint where a replay to that write starts.
//
// The history holds each byte that entered the process from outside: the
// changed ranges of its point copies and of its shared pages, and the bytes
// that a kernel entry copied into its memory. The service reads it and
// finds the last input point, before the given point, whose record wrote a
// byte of the range (src/md/features/record_and_replay.md, "The debugger:
// step back, and a watch back"). A write by an instruction of the process
// is not an input and is not in the history: only a replay with a watch
// finds it, and the debugger runs no replay to a point yet.
//
// - **address**: the first byte of the range, in user memory.
// - **size**: 1 to 4096 bytes.
// - **before_point**: the input point before which the service looks; 0
//   for the whole history.
//
// **Errors**: `No_Grant`, `Acts_For_Principal`; `Bad_Value`,
// `Bytes`, a size that is not 1 to 4096; `Bad_Address`, `Bytes`,
// an address of 0, or a range past user memory; `Absent`,
// `Input_Histories`, the caller has no history; `Damaged`,
// `Input_Histories`, the header or a record of the history is not
// valid; `Out_Of_Range`, `Input_Histories`, a point that is
// negative or past the history; `Absent`, `Recorded_Writes`, no
// input before the point wrote a byte of the range.
//
// ```
// debugger.watch_back(4206608, 8, 0)
// ```
@(export, link_name = "watch_back")
watch_back :: proc "c" (address: i64, size: value_kinds.Size_In_Bytes, before_point: i64, result: ^[]Watch_Back_Row, error: ^errors.Error_Record) -> (outcome: call_outcome.Call_Outcome, value: i64) {
	if failure := record_of_caller(error); failure != .Succeeded {
		return failure, 0
	}
	if size < 1 || u64(size) > input_history.WATCH_BACK_SIZE_LIMIT {
		return call_outcome.fail(error, .Argument_Refused, .Bad_Value, .Bytes, 2, i64(size), i64(input_history.WATCH_BACK_SIZE_LIMIT))
	}
	if address <= 0 || u64(address) >= op.USER_END || u64(size) > op.USER_END - u64(address) {
		return call_outcome.fail(error, .Argument_Refused, .Bad_Address, .Bytes, 1, address, i64(size))
	}
	header, _, ok := history_header_read()
	if !ok {
		return call_outcome.fail(error, .Data_Damaged, .Damaged, .Input_Histories)
	}
	if before_point < 0 || u64(before_point) > header.point_count {
		return call_outcome.fail(error, .Argument_Refused, .Out_Of_Range, .Input_Histories, 3, before_point, i64(min(header.point_count, u64(max(i64)))))
	}
	match, refusal := input_history.history_find_last_write(record_session.bytes, u64(address), u64(size), u64(before_point))
	switch refusal {
	case .None:
	case .Bad_Size:
		return call_outcome.fail(error, .Argument_Refused, .Bad_Value, .Bytes, 2, i64(size), i64(input_history.WATCH_BACK_SIZE_LIMIT))
	case .Bad_Address:
		return call_outcome.fail(error, .Argument_Refused, .Bad_Address, .Bytes, 1, address, i64(size))
	case .Damaged_History:
		return call_outcome.fail(error, .Data_Damaged, .Damaged, .Input_Histories)
	case .No_Write:
		return call_outcome.fail(error, .Nothing_Has_That_Name, .Absent, .Recorded_Writes, 1, address, i64(size), before_point)
	}
	if len(result^) == 0 {
		return .Succeeded, 1
	}
	row := &result[0]
	row^ = {
		point   = i64(min(match.point_number, u64(max(i64)))),
		offset  = i64(min(match.history_byte_offset, u64(max(i64)))),
		written = i64(match.written_count),
	}
	switch match.kind {
	case .Page_Delta:
		system.format(row.source[:], "page delta")
	case .Kernel_Completion:
		system.format(row.source[:], "kernel entry")
	case .None, .Cycle_Counter, .Processor_Identification, .History_End, .Shared_Mapping:
	}
	hex_column(row.address[:], match.written_address)
	hex_column(row.instruction[:], match.instruction_address)
	digits := system.HEX_DIGITS
	for index in 0 ..< int(min(match.shown_count, input_history.WATCH_BACK_SHOWN_BYTES)) {
		value := match.shown_bytes[index]
		row.bytes[index * 3] = digits[value >> 4]
		row.bytes[index * 3 + 1] = digits[value & 15]
		if index + 1 < int(match.shown_count) {
			row.bytes[index * 3 + 2] = ' '
		}
	}
	// A checkpoint at the point of the write holds the state after it, so
	// the replay starts from an earlier one, or from the first instruction.
	plan := input_history.checkpoint_plan_for_target(&record_session.checkpoints, match.point_number)
	row.points = row.point
	switch plan.status {
	case .Ok:
		row.checkpoint = i64(plan.checkpoint.id)
		row.start = i64(plan.start_position.point_number)
		row.points = i64(plan.replay_points_to_advance)
	case .No_Prior_Checkpoint, .Invalid_Request, .At_Start:
	}
	return .Succeeded, 1
}

// The step that describes the records reads a size as a number, not as a
// name. These lines keep each number equal to the size that the process
// uses when it fills the field.
#assert(size_of(Thread_Row{}.procedure) == PROCEDURE_NAME_SIZE)
#assert(size_of(Thread_Row{}.file) == SOURCE_PATH_SIZE)
#assert(size_of(Break_Row{}.place) == PLACE_TEXT_SIZE)
