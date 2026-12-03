// The debugger service: the commands of a debugger, as exports.
//
// A debugger stops a process where its author asks, shows its threads,
// its registers, its stack and its variables, and runs it one instruction
// at a time. This process is the one debugger of the system: the console,
// a window, and a developer on another machine through the service
// `remote` call the same exports, and each export gives a table of
// records, never text to parse.
//
// **What it is for.** `attach("clock")` asks the root service for the
// handle of the process with the right Debug, on behalf of the caller. The
// root service decides: the caller must act for the principal whose
// session runs the process, and each grant of the process must be a grant
// that the caller holds itself. Then `threads()`, `hold(1)`, `stack(1)`,
// `locals(1, 0)`, `value(1, 0, "pair.next^.first")`, `break_at("fault::three")`,
// `step(1)`, `continue_all()` and `detach()` act on that process.
//
// **How it works.** The service is the debugger of the process for the
// kernel: its main thread is the debug handler, so the breakpoints and the
// single steps of the process become fault records of this thread
// (docs/ARCHITECTURE.md, "The debugger of a process"). It reads the threads
// and the module records of the process with `Inspect`, the registers and
// the memory with `Thread_Control`, and the names, the lines, the types
// and the variables in the debug object of each module, which it takes
// from the debug image by the hash of the module. The module of a disk
// process is not in the boot image: at the attach, the service reads its
// debug object from the store `module_files`, through a connection that reads
// only and that the root service gives with the debug access
// (disk_debug_object.odin). It writes no byte in the process: a breakpoint
// is a debug register of a thread.
//
// **A disk process that faulted.** `stop_report("visitor")` needs no
// attach: the root service keeps the stop report of a disk process that
// stopped on a fault, and gives it with the same connection to the store.
// The export names each frame with the debug object of the module
// (stop_report.odin).
//
// **One process at a time.** The service debugs one process, for one
// caller. A second `attach` while it does is refused with `Full`
// (`Debugged_Processes`). The debugging ends at `detach()`, when the
// caller disconnects or stops, when the grant `debug` of the caller is
// revoked, and when the process stops: the kernel then gives the process
// back each thread that the debugger held.
//
// **The record.** `record("clock")` asks the root service to start a
// process held before its first instruction (Debug_Start), attaches to it,
// and asks the kernel to write each process input of it into an input
// history that this service makes and maps without Write; `record_start()`
// does the same for an attached process that did not run.
// `replay_status()`, `replay_checkpoint(0)`, `replay_step_back(1)` and
// `watch_back(4206608, 8)` read the history, `replay_start()` runs the
// module again from it, and `record_end()` or the end of the debugging
// ends the record. The history stays for its caller after the debugging,
// until the next record (replay_wiring.odin).
//
// **Start**: the root service starts it when a caller connects to
// `debugger` (`connect("debugger")` in the console, or the first command of
// the debugger there). It has no window.
//
// **Grants**, as the root service gives them:
//
// - **Serve**: its exports.
// - **Debugger**: the commands `Debug`, `Debug_Store` and `Debug_Start` of
//   the root ring, and no other.
// - **Inspect**: the thread report and the module report of a process.
// - **Debug_Image**: the debug objects.
// - **Image**: the name of each module, from its hash.
//
// **What a reader sees**: the log has "debugger: serves its exports", then
// one line for each attach, each stop of a thread at a breakpoint or a
// watch, and each end of a debugging.
//
// The design: (docs/TOOLS.md, "The debugger").
package debugger

import "base:intrinsics"
import debug_object "modus:contract/debug_object"
import "modus:contract/call_outcome"
import "modus:contract/errors"
import "modus:contract/isolated"
import module "modus:contract/module"
import op "modus:contract/operation"
import "modus:contract/ring"
import "internal:debugger/debugging"
import "modus:contract/root_ring"
import "modus:contract/value_kinds"
import "modus:system"

// The tool counts the module, its load and its thread. Post-ready allocations
// (disk debug objects up to 8 MiB, input histories, kernel point copies and
// baselines, and replay stand-in surface mappings) draw from debugger's
// default plan budget row (22 MiB).
MODULE_BUDGET :: system.Stated_Budget{processes = 1, threads = 1}

PROCESS_SLOTS_SEARCHED :: 256 // The process slots that an attach searches for the name.
THREAD_CAPACITY :: op.THREAD_REPORT_CAPACITY // The threads of one process.
BREAK_CAPACITY :: op.THREAD_BREAKPOINT_CAPACITY // The breakpoints of the debugger: the debug address registers of a thread.
EVENT_CAPACITY :: 32 // The stops that the service keeps until `events()` gives them.
TEXT_ARGUMENT_LIMIT :: 160 // The bytes of a text argument: a path, a place.
// The bytes of the place of a breakpoint: the text argument that named it,
// whole. An argument longer than the limit is refused before it comes
// here, so no place is cut.
PLACE_TEXT_SIZE :: TEXT_ARGUMENT_LIMIT
// The bytes of the path of a source file in a row. The longest path of the
// sources of the system has 80 bytes; a longer path, of a module from
// another repository, ends with the cut mark of the writer.
SOURCE_PATH_SIZE :: 80
// The bytes of the name of a procedure in a row, "package::procedure". A
// row of a described record has at most 256 bytes, and the row of a thread
// holds a path and a name: a name longer than this size ends with the cut
// mark too. The longest of the sources of the system has 99 bytes.
PROCEDURE_NAME_SIZE :: 80
#assert(SOURCE_PATH_SIZE <= TEXT_ARGUMENT_LIMIT) // A path that a row gives is a path that `source` and `break_at` take.
// Hang bounds of the exports that wait: each matches
// system.ANSWER_BOUND_MILLISECONDS (60 s), matching remote.CALL_LIMIT, so a
// loaded host never turns a live answer or step into a timeout while a hung
// debugged process or silent service still stops waiting cleanly.
ROOT_ANSWER_MILLISECONDS :: system.ANSWER_BOUND_MILLISECONDS // `attach` and `Debug_Start`: wait for the root service. A later answer is taken when it comes (root_completion_take).
STEP_WAIT_MILLISECONDS :: system.ANSWER_BOUND_MILLISECONDS // `step`: wait for one step record. A thread in a wait of the kernel steps only when its wait ends: its stop then comes as an event.
STEP_LINE_WAIT_MILLISECONDS :: system.ANSWER_BOUND_MILLISECONDS // `step_line` and `step_over`: whole export across its steps together.
WAIT_STOP_LIMIT_MILLISECONDS :: system.ANSWER_BOUND_MILLISECONDS // `wait_stop`: longest wait, whatever the caller asks.
// Plan value: the wait of processes() for its whole list. Strictly shorter
// than the answer bound that a caller gives its call (60 s), so the caller
// reads the sentence of this service, not the end of its own wait.
PROCESSES_LIST_MILLISECONDS :: system.ANSWER_BOUND_MILLISECONDS / 2
ROOT_REQUEST_CAPACITY :: 8 // The commands to the root service whose completion did not come yet.
STEP_LINE_INSTRUCTION_LIMIT :: 4096 // The instructions of one `step_line`.
MEMORY_COUNT_LIMIT :: op.THREAD_MEMORY_READ_LIMIT // The bytes of one `memory`.

FLAG_TRAP :: u64(1) << 8 // The trap flag: one instruction, then a Debug trap.
PUSH_FRAME_POINTER :: 0x55 // The first byte of a procedure that keeps the frame pointer: push rbp.

// One breakpoint of the debugger: the place `number` of the debug address
// registers of each thread of the process.
Break :: struct {
	kind:        op.Thread_Breakpoint_Kind, // None: the place is free.
	address:     u64,
	length:      u32, // A data breakpoint: 1, 2, 4 or 8.
	place:       [PLACE_TEXT_SIZE]u8, // The text that named it.
	place_count: int,
}

// What the service holds of one thread of the process.
Thread_Hold :: struct {
	held:     bool, // The service stopped it (`hold`): its stop count has one stop of the debugger.
	waits:    bool, // It waits for the answer of `record`: a breakpoint or a step stopped it.
	stepping: bool, // The service wrote the trap flag in its registers, for one step.
	record:   op.Fault_Record, // The record to answer.
}

// One stop of a thread, until `events()` gives it.
Event :: struct {
	thread:      u64,
	instruction: u64,
	kind:        [28]u8,
	kind_count:  int,
}

// The call that `step_over` runs to its end: the service put a breakpoint at
// the instruction after the call, and the thread runs to it. The breakpoint
// is one of the four of the session, and goes when the thread is there.
Step_Over :: struct {
	active: bool, // The breakpoint is in place.
	thread: u64, // The thread that made the call.
	place:  int, // The place of the breakpoint in `Session.breaks`.
	stack:  u64, // The stack address of the thread after the return: a return of a deeper call of the same procedure has a lower one.
}

// The process that the service debugs, and for whom.
Session :: struct {
	attached:       bool,
	process:        system.Handle, // The handle with the right Debug, from the root service.
	caller_ring:    system.Handle, // The call ring of the connection of the caller: only this caller acts on the process.
	name:           [32]u8,
	name_count:     int,
	hash:           [32]u8, // Module hash reported by the root service at attach.
	slot:           u64, // The process slot, for the reports of Inspect.
	process_serial: u64, // The serial of the process of the slot: another serial is another process.
	breaks:         [BREAK_CAPACITY]Break,
	threads:        [THREAD_CAPACITY]Thread_Hold, // By the number of the thread.
	events:         [EVENT_CAPACITY]Event,
	event_count:    int,
	events_lost:    u64, // The stops that found `events` full.
	step_over:      Step_Over, // The call that a `step_over` lets a thread run to the end of.
}

machine: system.Handle
requests_memory: system.Handle // The memory of the ring to the root service: a handle that the root service gives comes through it.
image: []u8
debug_names: system.Debug_Names
service: system.Service
requests: ring.Ring
request_count: u32

// One command Debug that this service sent to the root service, until its
// completion comes: the wait for a completion is state, so a completion
// that comes after the export stopped waiting is still taken.
Root_Request :: struct {
	tag:        u32, // The tag of the command. 0: the place is free.
	name:       [32]u8, // The process.
	name_count: int,
	ring:       system.Handle, // The call ring of the caller.
	end:        bool, // The command ends a debug access; else it asks for one.
	store:      bool, // The command Debug_Store: the connection to the store of the debug object of a disk process.
	kept:       bool, // With store: the connection is for the stop report that the root service kept, not for a debug access.
	start:      root_ring.Debug_Start_Step, // Not None: the command Debug_Start with this step (record, replay_start).
	list:       bool, // The command Debuggable: one name of the list of a caller, from list_place (processes).
	list_place: u64,
	abandoned:  bool, // No export waits for the completion.
	unsent:     bool, // The root ring was full: the loop of the entry sends it again.
}

root_requests: [ROOT_REQUEST_CAPACITY]Root_Request
session: Session
// The reports of the process of the session, read again at each export.
report_modules: op.Module_Report
report_threads: op.Thread_Table_Report

inspect_call :: proc "contextless" (kind: op.Inspect_Kind, index: u64, record: rawptr, size: int) -> bool {
	_, status := system.call(.Inspect, u64(machine), u64(kind), index, u64(uintptr(record)), u64(size))
	return status == .Succeeded
}

session_name :: proc "contextless" () -> string {
	return string(session.name[:session.name_count])
}

// text_copy copies a text argument out of the call region: the caller can
// change the call region during the call. False: the text is longer than
// the buffer.
text_copy :: proc "contextless" (buffer: []u8, text: ^string) -> (copied: string, ok: bool) {
	source := text^
	if len(source) > len(buffer) {
		return "", false
	}
	count := copy(buffer, source)
	return string(buffer[:count]), true
}

// session_refused gives the result of an export whose kernel operation on
// the debugged process refused. The caller gave no handle of that process,
// so no change of its arguments makes the call run: the outcome is the one
// of an operation on an own object, preserving state, absence and
// unsupported outcomes of the debugged process.
session_refused :: proc "contextless" (error: ^errors.Error_Record, status: call_outcome.Call_Outcome) -> call_outcome.Call_Outcome {
	outcome := status == .Wrong_State || status == .Nothing_Has_That_Name || status == .Operation_Unsupported ? status : system.own_operation_outcome(status)
	if error != nil && error.kind != i64(errors.Kind.None) {
		return outcome
	}
	return refuse(error, outcome, .Refused, .Kernel_Status, 0, 0, 0, i64(status))
}

// party_answer_refused gives the result of an export whose party, the root
// service or the storage service, gave an answer that the service does not
// take: a handle that is not a process with Debug, or no object. The
// service undid its part, so nothing changed for the caller: the party
// failed, and the caller is not blamed.
party_answer_refused :: proc "contextless" (error: ^errors.Error_Record) -> call_outcome.Call_Outcome {
	return refuse(error, .Callee_Unavailable, .Refused)
}

// root_refusal_taken gives the call outcome of a refusal of the root
// service, which the export passes on, and writes its error record: the
// root service named both where it refused (call_outcome.completion_outcome
// reads them, and names an answer that this service cannot read).
root_refusal_taken :: proc "contextless" (error: ^errors.Error_Record, completion: ring.Record) -> call_outcome.Call_Outcome {
	outcome, record := call_outcome.completion_outcome(completion.kind, completion.values)
	if error != nil {
		error^ = record
	}
	return outcome
}

// refuse writes the error record of a refusal and gives its call outcome.
refuse :: proc "contextless" (error: ^errors.Error_Record, outcome: call_outcome.Call_Outcome, kind: errors.Kind, unit: errors.Unit = .None, argument: i64 = 0, value: i64 = 0, limit: i64 = 0, found: i64 = 0) -> call_outcome.Call_Outcome {
	if error != nil {
		error^ = errors.error_make(kind, unit, argument, value, limit, found)
	}
	return outcome
}

// root_request_send sends one command Debug to the root service and keeps
// it until its completion comes. With `end`, the command tells the root
// service that the debugging of the process ended for the caller: no
// export waits for its completion, and a command that the ring has no room
// for is sent again later. With `store`, the command is Debug_Store: the
// connection to the store of the debug object of a disk process; with
// `kept` too, the connection and the stop report that the root service
// kept of that process. tag is 0 when the table of the requests is full,
// or when a command that asks for an access or a connection was not sent.
root_request_send :: proc "contextless" (name: string, connection_ring: system.Handle, end: bool, store := false, kept := false, start := root_ring.Debug_Start_Step.None) -> (tag: u32) {
	if requests.head == nil {
		return 0
	}
	free: ^Root_Request
	for &item in root_requests {
		if item.tag == 0 {
			free = &item
			break
		}
	}
	if free == nil {
		system.log_fact(.Info, Root_Commands_Full{capacity = u64(ROOT_REQUEST_CAPACITY)})
		return 0
	}
	request_count += 1
	free^ = {tag = request_count, ring = connection_ring, end = end, store = store, kept = kept, start = start, abandoned = end}
	free.name_count = copy(free.name[:], name)
	if !root_request_put(free) {
		if !end {
			free^ = {}
			return 0
		}
		free.unsent = true
	}
	return free.tag
}

// root_request_put writes the command of a request in the root ring.
root_request_put :: proc "contextless" (request: ^Root_Request) -> bool {
	if request.list {
		return system.send(&requests.commands, ring.Record{kind = u32(root_ring.Root_Command.Debuggable), tag = request.tag, values = {4 = u64(request.ring), 5 = request.list_place}})
	}
	packed := system.name_pack(string(request.name[:request.name_count]))
	if request.start != .None {
		return system.send(&requests.commands, ring.Record{kind = u32(root_ring.Root_Command.Debug_Start), tag = request.tag, values = {0 = packed[0], 1 = packed[1], 2 = packed[2], 3 = packed[3], 4 = u64(request.ring), 5 = u64(request.start)}})
	}
	command := request.store ? root_ring.Root_Command.Debug_Store : root_ring.Root_Command.Debug
	return system.send(&requests.commands, ring.Record{kind = u32(command), tag = request.tag, values = {0 = packed[0], 1 = packed[1], 2 = packed[2], 3 = packed[3], 4 = u64(request.ring), 5 = u64(request.end), 6 = u64(request.kept)}})
}

// root_completion_take takes a completion that no export waits for. The
// completion of an end needs nothing. A completion that gives a debug
// access after its export stopped waiting: the handle is closed, and the
// root service is told that the access ended, so that no handle and no
// record of the root service stays; it is not told when a newer debugging
// or a newer request of the same caller for the same process exists.
root_completion_take :: proc "contextless" (record: ring.Record) {
	for &item in root_requests {
		if item.tag == 0 || item.tag != record.tag {
			continue
		}
		request := item
		item = {}
		// A name of a list holds no handle: a late one needs nothing.
		if request.list {
			return
		}
		// A connection to the store that came after the export stopped
		// waiting: its handles are closed, the page of a kept stop report
		// too. The root service ends the connection of an attach with the
		// debug access; the connection of a kept stop report is a part of
		// no access, so this service sends its end.
		if request.store {
			if record.kind == u32(call_outcome.Call_Outcome.Succeeded) && !request.end {
				answered := record.values
				count := request.kept ? 4 : 3
				for word in answered[:count] {
					handle := system.Handle(word)
					if kind, _, through := system.handle_state(handle, requests_memory); (kind == .Process || kind == .Memory) && through {
						system.close(handle)
					}
				}
				// A newer open of the same caller that waits replaces this
				// connection in the root service: an end now would end that
				// newer connection while it reads.
				newer_open := false
				for &other in root_requests {
					if other.tag != 0 && other.store && !other.end && other.ring == request.ring {
						newer_open = true
					}
				}
				if request.kept && !newer_open {
					root_request_send(string(request.name[:request.name_count]), request.ring, true, store = true, kept = true)
				}
			}
			return
		}
		// A held process that no export waits for any more stops: its
		// record or its replay never began. A release or an abandon needs
		// nothing.
		switch request.start {
		case .None:
		case .Start_Held, .Start_Replay:
			if record.kind == u32(call_outcome.Call_Outcome.Succeeded) {
				handle := system.Handle(record.values[0])
				if kind, _, through := system.handle_state(handle, requests_memory); kind == .Process && through {
					system.close(handle)
				}
				root_request_send(string(request.name[:request.name_count]), request.ring, true, start = .Abandon)
			}
			return
		case .Release, .Abandon:
			return
		}
		if request.end || record.kind != u32(call_outcome.Call_Outcome.Succeeded) {
			return
		}
		handle := system.Handle(record.values[0])
		if kind, _, through := system.handle_state(handle, requests_memory); kind == .Process && through {
			system.close(handle)
		}
		name := string(request.name[:request.name_count])
		// The same caller can have asked again for the same process since:
		// the root service keeps one record for the two handles, and an
		// end command ends each handle of the process in this service.
		// So, with a session or another request for that process and that
		// ring, only the late handle is closed: the kernel ends a
		// debugging at the close of the last handle with Debug, and the
		// session holds another one.
		in_use := session.attached && session.caller_ring == request.ring && session_name() == name
		for &other in root_requests {
			if other.tag != 0 && !other.end && !other.store && other.ring == request.ring && string(other.name[:other.name_count]) == name {
				in_use = true
			}
		}
		if in_use {
			system.log_fact(.Info, Late_Attach_Answer_While_Debugging{debugged_process = value_kinds.module_name_field(name)})
			return
		}
		system.log_fact(.Info, Late_Attach_Answer{debugged_process = value_kinds.module_name_field(name)})
		root_request_send(name, request.ring, true)
		return
	}
}

// root_completions_take reads each completion of the root ring. It gives
// the completion with the tag `wanted`, when it is there; each other one
// goes to root_completion_take.
root_completions_take :: proc "contextless" (wanted: u32) -> (completion: ring.Record, found: bool) {
	for _ in 0 ..< ring.CAPACITY {
		record, has_record := system.receive(&requests.completions)
		if !has_record {
			break
		}
		if wanted != 0 && record.tag == wanted {
			for &item in root_requests {
				if item.tag == wanted {
					item = {}
				}
			}
			return record, true
		}
		root_completion_take(record)
	}
	return {}, false
}

// root_requests_send_again sends each end that the root ring had no room
// for.
root_requests_send_again :: proc "contextless" () {
	for &item in root_requests {
		if item.tag != 0 && item.unsent && root_request_put(&item) {
			item.unsent = false
		}
	}
}

// root_debug asks the root service for the handle of a process with the
// right Debug, on behalf of the caller of the connection with a call ring,
// and waits for the answer at most ROOT_ANSWER_MILLISECONDS. answered is
// false when no completion came in that time: the request stays, and its
// completion is taken when it comes.
root_debug :: proc "contextless" (name: string, connection_ring: system.Handle) -> (completion: ring.Record, answered: bool) {
	tag := root_request_send(name, connection_ring, false)
	if tag == 0 {
		return {}, false
	}
	return root_answer_wait(tag, system.time() + ROOT_ANSWER_MILLISECONDS)
}

// root_answer_wait waits for the completion of the command with a tag,
// until the time `limit`. answered is false when no completion came in
// that time: the request stays, and its completion is taken when it comes
// (root_completion_take).
root_answer_wait :: proc "contextless" (tag: u32, limit: u64) -> (completion: ring.Record, answered: bool) {
	for {
		if record, found := root_completions_take(tag); found {
			return record, true
		}
		wait: system.Wait
		system.wait_records(&wait, &requests.completions)
		if system.wait_end(&wait, limit) >= limit {
			for &item in root_requests {
				if item.tag == tag {
					item.abandoned = true
				}
			}
			return {}, false
		}
	}
}

// root_debug_start sends one step of Debug_Start to the root service for
// the caller of the connection with a call ring, and waits for the answer
// as root_debug does. Abandon is sent with no wait.
root_debug_start :: proc "contextless" (name: string, connection_ring: system.Handle, step: root_ring.Debug_Start_Step) -> (completion: ring.Record, answered: bool) {
	if step == .Abandon {
		root_request_send(name, connection_ring, true, start = .Abandon)
		return {}, false
	}
	tag := root_request_send(name, connection_ring, false, start = step)
	if tag == 0 {
		return {}, false
	}
	return root_answer_wait(tag, system.time() + ROOT_ANSWER_MILLISECONDS)
}

// root_debuggable asks the root service for the next name of the list of
// the processes that the caller of the connection with a call ring can
// debug, from a place of the table of the root service, and waits for the
// answer until the time limit. answered is false when no completion came:
// the request stays, and its late completion needs nothing.
root_debuggable :: proc "contextless" (connection_ring: system.Handle, place: u64, limit: u64) -> (completion: ring.Record, answered: bool) {
	if requests.head == nil {
		return {}, false
	}
	free: ^Root_Request
	for &item in root_requests {
		if item.tag == 0 {
			free = &item
			break
		}
	}
	if free == nil {
		system.log_fact(.Info, Root_Commands_Full{capacity = u64(ROOT_REQUEST_CAPACITY)})
		return {}, false
	}
	request_count += 1
	free^ = {tag = request_count, ring = connection_ring, list = true, list_place = place}
	if !root_request_put(free) {
		free^ = {}
		return {}, false
	}
	return root_answer_wait(free.tag, limit)
}

// root_debug_end tells the root service that the debugging of a process
// ended for a caller. It does not wait for the answer.
root_debug_end :: proc "contextless" (name: string, connection_ring: system.Handle) {
	root_request_send(name, connection_ring, true)
}

// slot_find gives the slot of the process with a name whose module records
// hold the module with a hash: the process that the root service named.
// `matches` is the count of such processes: the service acts only on one.
// held_only counts only the processes that ran no instruction yet: a held
// start (Debug_Start).
slot_find :: proc "contextless" (name: string, hash: [32]u8, held_only := false) -> (slot: u64, process_serial: u64, matches: int) {
	_ = hash
	system_report: op.System_Report
	if !inspect_call(.System, 0, &system_report, size_of(system_report)) {
		return 0, 0, 0
	}
	for candidate in 1 ..< min(system_report.process_slots, PROCESS_SLOTS_SEARCHED) {
		process: op.Process_Report
		if !inspect_call(.Process, candidate, &process, size_of(process)) || process.state == .None || process.state == .Stopped || system.name_of(process.name[:]) != name {
			continue
		}
		// A held start has run no instruction: a process of the same name
		// that runs is another one.
		if held_only && process.state != .Created {
			continue
		}
		matches += 1
		if matches == 1 {
			slot, process_serial = candidate, process.process_serial
		}
	}
	return slot, process_serial, matches
}

// session_end forgets the process of the session, after the debugging
// ended. The records of the fault ring that nobody read are dropped: their
// threads run again, by the end of the debugging in the kernel.
session_end :: proc "contextless" (why: string) {
	if !session.attached {
		return
	}
	system.log_fact(.Info, Debugging_Ended{debugged_process = value_kinds.module_name_field(session_name()), why = value_kinds.text_field(why, SESSION_END_FIELD_BYTES)})
	system.close(session.process)
	// The root service forgets the debug access: another caller can then
	// ask for this process.
	root_debug_end(session_name(), session.caller_ring)
	disk_debug_object_forget()
	session = {}
	for {
		if _, more := record_next_ready(); !more {
			break
		}
	}
}

// session_of_caller checks that the caller of the export that runs is the
// caller that attached, and that the process and the debug access are
// still there; it reads the reports of the process again, and takes the
// records of the fault ring. A failure gives the result of the export.
// `needs_the_grant` is false for the detach: a caller that lost the grant
// to act for the principal can still end its debugging, so that no thread
// of the process stays stopped.
session_of_caller :: proc "contextless" (error: ^errors.Error_Record, needs_the_grant := true) -> (failure: call_outcome.Call_Outcome) {
	if session.attached {
		// The root service revokes the handle when the grant `debug` of
		// the caller is revoked, when another revocation takes the debug
		// access away, and when the caller disconnects or stops.
		if kind, _, _ := system.handle_state(session.process); kind != .Process {
			session_end("the debug access was revoked")
		}
	}
	caller := system.service_caller()
	if caller == nil || needs_the_grant && caller.grant & isolated.CALLER_ACTS_FOR_PRINCIPAL == 0 {
		return refuse(error, .Grant_Or_Right_Missing, .No_Grant, .Acts_For_Principal)
	}
	if !session.attached || session.caller_ring != caller.ring_memory {
		return refuse(error, .Nothing_Has_That_Name, .Absent, .Debugged_Processes)
	}
	process: op.Process_Report
	if !inspect_call(.Process, session.slot, &process, size_of(process)) || process.process_serial != session.process_serial || process.state == .None || process.state == .Stopped {
		session_end("the process stopped")
		return refuse(error, .Nothing_Has_That_Name, .Absent, .Processes)
	}
	reports_read()
	records_take()
	return .Succeeded
}

// reports_read reads the module records and the threads of the process of
// the session. A report of another process in the slot is dropped.
reports_read :: proc "contextless" () {
	report_modules = {process_serial = session.process_serial}
	if session.hash != {} {
		module_size := u64(op.MODULE_BASE - op.PROCESS_BASE)
		if entry := system.image_entry_of(image, session.hash); entry != nil {
			if head, err := module.header(image[entry.offset:][:entry.size]); err == .None && head.memory_size > 0 {
				module_size = head.memory_size
			}
		}
		report_modules.count = 1
		report_modules.modules[0] = {
			base   = op.PROCESS_BASE,
			size   = module_size,
			hash   = session.hash,
			writer = u64(op.Module_Writer.Starter),
		}
	}
	if !inspect_call(.Threads, session.slot, &report_threads, size_of(report_threads)) || report_threads.process_serial != session.process_serial {
		report_threads = {}
	}
	// A thread that ended holds nothing.
	for &hold, number in session.threads {
		if (hold.held || hold.waits) && thread_report(u64(number)) == nil {
			hold = {}
		}
	}
}

// thread_report gives the report of the thread with a number, or nil.
thread_report :: proc "contextless" (number: u64) -> ^op.Thread_Report {
	for &item in report_threads.threads[:min(report_threads.count, op.THREAD_REPORT_CAPACITY)] {
		if u64(item.number) == number {
			return &item
		}
	}
	return nil
}

// any_thread gives the number of a live thread of the process: the read of
// its memory names the process through one of its threads.
any_thread :: proc "contextless" () -> (number: u64, ok: bool) {
	if report_threads.count == 0 {
		return 0, false
	}
	return u64(report_threads.threads[0].number), true
}

// record_next_ready gives the next record of the fault ring of this
// thread, the debug handler, with no wait.
record_next_ready :: proc "contextless" () -> (record: op.Fault_Record, ok: bool) {
	own := system.thread_record()
	written := intrinsics.atomic_load(&own.fault_written)
	read := intrinsics.atomic_load(&own.fault_read)
	if written == read {
		return {}, false
	}
	record = own.fault_records[read % op.FAULT_RECORD_CAPACITY]
	// The place is free again for the kernel after this store.
	intrinsics.atomic_store(&own.fault_read, read + 1)
	return record, true
}

// records_take takes each record that waits in the fault ring: its thread
// waits for the answer of the debugger, and the stop is an event.
records_take :: proc "contextless" () {
	for _ in 0 ..< op.FAULT_RECORD_CAPACITY {
		record, ok := record_next_ready()
		if !ok {
			break
		}
		record_keep(record)
	}
}

// record_keep notes that the thread of a record waits for its answer, and
// keeps the stop as an event, with one line of the log. `awaited_step`:
// the export `step` or `step_line` waits for this record; the end of its
// step is its result, not an event. The trap flag that the service wrote for a
// step leaves the thread at its next stop, of any kind: the thread goes on
// freely at its next answer.
record_keep :: proc "contextless" (record: op.Fault_Record, awaited_step := false, awaited_break := -1) {
	if record.thread >= THREAD_CAPACITY {
		return
	}
	hold := &session.threads[record.thread]
	hold.waits = true
	hold.record = record
	if hold.stepping {
		hold.stepping = false
		if registers, status := system.thread_registers_read(session.process, record.thread); status == .Succeeded {
			registers.rflags &~= FLAG_TRAP
			system.thread_registers_write(session.process, record.thread, registers)
		}
	}
	// The breakpoint of a step over a call, alone: the export waits for it,
	// and its stop is the result of the export.
	if awaited_break >= 0 && record.kind == u64(op.Fault_Kind.Debug) && record.error_code & op.DEBUG_STATUS_BREAKPOINTS == u64(1) << u64(awaited_break) {
		return
	}
	if awaited_step && record.kind == u64(op.Fault_Kind.Debug) && record.error_code & op.DEBUG_STATUS_BREAKPOINTS == 0 {
		return
	}
	if session.event_count == EVENT_CAPACITY {
		session.events_lost += 1
		return
	}
	event := &session.events[session.event_count]
	session.event_count += 1
	event^ = {thread = record.thread, instruction = record.instruction}
	writer := system.Writer{buffer = event.kind[:]}
	switch {
	case record.kind == u64(op.Fault_Kind.Breakpoint):
		system.write_part(&writer, "int3")
	case record.error_code & op.DEBUG_STATUS_STEP != 0:
		system.write_part(&writer, "step")
	case record.error_code & op.DEBUG_STATUS_BREAKPOINTS != 0:
		for number in 0 ..< u64(BREAK_CAPACITY) {
			if record.error_code & (u64(1) << number) == 0 {
				continue
			}
			if writer.count > 0 {
				system.write_part(&writer, ", ")
			}
			what: string = session.breaks[number].kind == .Execute ? "breakpoint " : "watch "
			system.write_part(&writer, what)
			system.write_part(&writer, number)
		}
	case:
		system.write_part(&writer, "int1")
	}
	event.kind_count = len(system.written(&writer))
	// One line of the log for each event: a reader of the log, and a
	// caller that waits with no call, see it.
	system.log_fact(.Info, Thread_Stopped{thread = record.thread, debugged_process = value_kinds.module_name_field(session_name()), stop_kind = value_kinds.text_field(string(event.kind[:event.kind_count]), STOP_KIND_FIELD_BYTES)})
}

// thread_stopped says if the registers of a thread can be read: the
// service holds it, or it waits for an answer.
thread_stopped :: proc "contextless" (number: u64) -> bool {
	return number < THREAD_CAPACITY && (session.threads[number].held || session.threads[number].waits)
}

// thread_of_argument checks the number of a thread that a caller gave: a
// live thread of the process. With `stopped`, also a thread whose
// registers can be read. A failure gives the result of the export.
thread_of_argument :: proc "contextless" (thread: i64, stopped: bool, error: ^errors.Error_Record) -> (number: u64, failure: call_outcome.Call_Outcome) {
	if thread < 0 || thread >= THREAD_CAPACITY || thread_report(u64(thread)) == nil {
		return 0, refuse(error, .Nothing_Has_That_Name, .Absent, .Threads, 1)
	}
	if stopped && !thread_stopped(u64(thread)) {
		return 0, refuse(error, .Nothing_Has_That_Name, .Absent, .Held_Threads, 1)
	}
	return u64(thread), .Succeeded
}

// thread_release lets a thread run: the answer of its record, and the end
// of the stop of the debugger. It gives the first outcome that is not Succeeded.
thread_release :: proc "contextless" (number: u64) -> (status: call_outcome.Call_Outcome) {
	hold := &session.threads[number]
	status = .Succeeded
	if hold.waits {
		status = system.debug_fault_answer(session.process, hold.record)
		hold.waits = false
	}
	if hold.held {
		_, resumed := system.thread_control_resume(session.process, number)
		hold.held = false
		if status == .Succeeded {
			status = resumed
		}
	}
	return status
}

// breaks_apply writes the breakpoints of the debugger in each thread of
// the process: the debug registers belong to a thread, and a thread that
// the process made later has none until this write. A thread that runs is
// held for the write, then released.
breaks_apply :: proc "contextless" () -> (status: call_outcome.Call_Outcome) {
	written: op.Thread_Breakpoints
	for item, number in session.breaks {
		if item.kind != .None {
			written.breakpoints[number] = {address = item.address, kind = item.kind, length = item.length}
		}
	}
	status = .Succeeded
	for &item in report_threads.threads[:min(report_threads.count, op.THREAD_REPORT_CAPACITY)] {
		number := u64(item.number)
		if number >= THREAD_CAPACITY {
			continue
		}
		stopped := thread_stopped(number)
		if !stopped {
			if _, held := system.thread_control_stop(session.process, number); held != .Succeeded {
				status = held
				continue
			}
		}
		if wrote := system.thread_breakpoints_write(session.process, number, written); wrote != .Succeeded {
			status = wrote
		}
		if !stopped {
			system.thread_control_resume(session.process, number)
		}
	}
	return status
}

// A place of the process: the module that holds an address, and what the
// debug object of that module says of it.
Address_Place :: struct {
	has_module: bool, // A module record holds the address.
	module:     string, // The name of the module in the boot image, the name of a disk process for its module, or "".
	base:       u64, // Where the module is mapped.
	offset:     u64, // The address less the base.
	object:     []u8, // The debug object of the module, or nil.
	place:      debug_object.Place, // The procedure and the line. Empty with no debug object.
}

// module_of_address gives the module record that holds an address.
module_of_address :: proc "contextless" (address: u64) -> ^op.Module_Record {
	for &record in report_modules.modules[:min(report_modules.count, op.PROCESS_MODULE_CAPACITY)] {
		if record.size != 0 && address >= record.base && address - record.base < record.size {
			return &record
		}
	}
	return nil
}

// module_name gives the name of a module of the process: its name in the
// boot image, or, for the module of a disk process, which the boot image
// does not hold, the name of the process.
module_name :: proc "contextless" (hash: [32]u8) -> string {
	if entry := system.image_entry_of(image, hash); entry != nil {
		return system.name_of(entry.name[:])
	}
	if session.attached && disk_debug_object.module_hash == hash {
		return session_name()
	}
	return ""
}

// place_of_address names an address of the process. `looked` is the
// address whose procedure and line are taken: the byte before a return
// address.
place_of_address :: proc "contextless" (looked: u64) -> (found: Address_Place) {
	record := module_of_address(looked)
	if record == nil {
		return
	}
	found.has_module = true
	found.module = module_name(record.hash)
	found.base = record.base
	found.offset = looked - record.base
	found.object = debug_object_for(record.hash)
	if found.object != nil {
		found.place = debug_object.place_of(found.object, found.offset)
	}
	return
}

// place_columns writes the columns of a place in a row: the module, the
// procedure, the offset in the procedure (or in the module when no
// procedure holds the address), the file and the line.
place_columns :: proc "contextless" (found: Address_Place, module, procedure: []u8, offset: ^i64, file: []u8, line: ^i64) {
	system.format(module, found.module)
	if found.place.procedure != "" {
		system.format(procedure, found.place.procedure)
		offset^ = i64(found.place.offset_in_procedure)
	} else {
		offset^ = i64(found.offset)
	}
	system.format(file, found.place.file)
	line^ = i64(found.place.line)
}

// hex_column writes an address in a column: "0x" and 16 digits.
hex_column :: proc "contextless" (column: []u8, address: u64) {
	system.format(column, "0x", system.Hex(address))
}

// The memory of the process, for the package debugging.
process_memory_read :: proc "contextless" (state: rawptr, address: u64, into: []u8) -> bool {
	thread, has_thread := any_thread()
	if !has_thread {
		return false
	}
	done := 0
	for done < len(into) {
		part := into[done:][:min(len(into) - done, op.THREAD_MEMORY_READ_LIMIT)]
		count, status := system.thread_memory_read(session.process, thread, address + u64(done), part)
		if status != .Succeeded || count != u64(len(part)) {
			return false
		}
		done += len(part)
	}
	return true
}

memory_reader :: proc "contextless" () -> debugging.Memory_Reader {
	return {read = process_memory_read}
}

// global_at gives the global of a debug object that holds an offset of its
// module. The cost is one pass over the global table.
global_at :: proc "contextless" (object: []u8, offset: u64) -> (global: debug_object.Global_Description, found: bool) {
	for index in 0 ..< debug_object.global_count(object) {
		candidate, has := debug_object.global_by_index(object, index)
		if !has || candidate.address > offset {
			break
		}
		type, has_type := debug_object.type_by_index(object, candidate.type)
		if has_type && offset - candidate.address < u64(max(type.size, 1)) {
			return candidate, true
		}
	}
	return {}, false
}

// address_name_write names an address for the text of a pointer: the
// procedure that holds it, or the global, with the offset in it.
address_name_write :: proc "contextless" (state: rawptr, writer: ^system.Writer, address: u64) {
	found := place_of_address(address)
	if found.object == nil {
		if found.has_module && found.module != "" {
			system.write_part(writer, found.module)
			system.write_part(writer, " + 0x")
			system.write_hex(writer, found.offset, 8)
		}
		return
	}
	name := found.place.procedure
	inside := found.place.offset_in_procedure
	if name == "" {
		global, has := global_at(found.object, found.offset)
		if !has {
			return
		}
		name, inside = global.name, found.offset - global.address
	}
	system.write_part(writer, name)
	if inside != 0 {
		system.write_part(writer, " + ")
		system.write_part(writer, inside)
	}
}

value_context :: proc "contextless" (object: []u8) -> debugging.Value_Context {
	return {object = object, reader = memory_reader(), namer = {write = address_name_write}}
}

// The frames of the stack of one held thread, with its registers.
Stack :: struct {
	registers: op.Thread_Registers,
	frames:    [debugging.FRAME_CAPACITY]debugging.Frame,
	count:     int,
	entry:     debugging.Entry_Place, // Where the instruction of the frame 0 is in its procedure.
}

thread_stack: Stack

// stack_read reads the registers of a held thread and walks its frames.
stack_read :: proc "contextless" (thread: u64) -> (walked: ^Stack, status: call_outcome.Call_Outcome) {
	walked = &thread_stack
	walked^ = {}
	walked.registers, status = system.thread_registers_read(session.process, thread)
	if status != .Succeeded {
		return nil, status
	}
	// Before the two first instructions of a procedure, the frame pointer
	// is still the one of the caller.
	found := place_of_address(walked.registers.rip)
	if found.place.procedure != "" {
		switch found.place.offset_in_procedure {
		case 0:
			walked.entry = .At_First_Instruction
		case 1:
			first: [1]u8
			if process_memory_read(nil, walked.registers.rip - 1, first[:]) && first[0] == PUSH_FRAME_POINTER {
				walked.entry = .After_Frame_Pointer_Push
			}
		}
	}
	walked.count = debugging.frames_walk(memory_reader(), walked.registers.rip, walked.registers.rbp, walked.registers.rsp, walked.entry, walked.frames[:])
	return walked, .Succeeded
}

// frame_registers gives the registers of one frame of a stack, for the
// variable locations.
frame_registers :: proc "contextless" (walked: ^Stack, frame: int) -> (registers: debugging.Frame_Registers) {
	registers.registers = (^[debug_object.REGISTER_COUNT]u64)(&walked.registers)^
	registers.innermost = frame == 0
	registers.frame_pointer = walked.frames[frame].frame_pointer
	return registers
}

// frame_has_its_pointer says if the frame pointer of a frame is the one of
// its procedure: not in the frame 0 before the procedure set it.
frame_has_its_pointer :: proc "contextless" (walked: ^Stack, frame: int) -> bool {
	return frame != 0 || walked.entry == .In_Body
}

// The entry of the debugger service. It takes the machine handle, maps the
// boot image, takes the debug image, and opens its ring to the root
// service and its service ring; with no service ring it writes "debugger:
// no service ring" and stops with `Refused`. Then it writes "debugger:
// serves its exports", and waits for calls and runs them for ever, in this
// thread, which is also the debug handler of the process that it debugs.
@(export, link_name = "entry")
entry :: proc "c" (ctx: ^system.Context) -> ! {
	machine = ctx.handles[system.GRANT_MACHINE]
	if address, status := system.memory_map(ctx.handles[system.GRANT_IMAGE], {}); status == .Succeeded {
		image = ([^]u8)(address)[:ctx.values[system.GRANT_VALUE_IMAGE_SIZE]]
	}
	debug_names = system.debug_names_of(ctx)
	requests_memory = ctx.handles[system.GRANT_ROOT]
	requests, _ = system.ring_open(requests_memory, receive_handles = true)
	opened: bool
	service, opened = system.service_open(ctx)
	if !opened {
		system.log_fact(.Info, No_Service_Ring{})
		system.stop(.Refused)
	}
	system.log_fact(.Info, Serving{})
	own := system.thread_record()
	for {
		// The stops of the debugged process wake this thread as the calls
		// do: a stop is taken, and written on the log, when it comes.
		wait: system.Wait
		system.service_wait(&wait, &service)
		if requests.head != nil {
			system.wait_records(&wait, &requests.completions)
		}
		written := intrinsics.atomic_load(&own.fault_written)
		if written == intrinsics.atomic_load(&own.fault_read) {
			system.wait_word(&wait, &own.fault_written, written)
			system.wait_end(&wait)
		}
		// The completions that no export waited for, and the ends that
		// the root ring had no room for.
		if requests.head != nil {
			root_completions_take(0)
			root_requests_send_again()
		}
		if session.attached {
			records_take()
		} else {
			// No process is debugged: a record is of a debugging that ended.
			for _ in 0 ..< op.FAULT_RECORD_CAPACITY {
				if _, more := record_next_ready(); !more {
					break
				}
			}
		}
		system.service_run(&service)
	}
}
