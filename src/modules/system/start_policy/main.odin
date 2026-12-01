// The default start policy, and the rescue start policy with the rescue
// list (src/md/features/start_policy.md). It reads the machine parts page
// and the list through their borders, starts each row in its order, sends
// Machine_Usable when each needed row runs, then starts a row again at its
// stop within its restart bound, or stops with Failed when a needed row is
// past it and the principal did not close it. A writer row starts with the
// wiring list of wiring_rows. Its one grant is Start_Policy: a root ring
// for Start, Stop, Machine_Usable, Row_Stop_Asker and Wire, and the machine
// parts page. The tool refuses its source past 400 lines and an import past
// its set. No window; one line for each row that does not start.
package start_policy

import "modus:contract/call_outcome"
import "modus:contract/ring"
import "modus:contract/root_ring"
import "modus:contract/start_list"
import "modus:contract/value_kinds"
import ws "modus:contract/wiring_service"
import "internal:start_policy/wiring_rows"
import "modus:system"

// Process stop notices wired from the root service core.
stops: system.Record_Input(ws.Process_Stop_Notice)

// The state of one row while the machine runs.
Row_State :: struct {
	row:      start_list.Start_Row,
	process:  system.Handle, // The process of the row, with the rights Read and Give. 0: it does not run.
	restarts: start_list.Restart_Window,
}

// The root ring, its memory for the lends, and the tag of the next command.
requests: ring.Ring
requests_memory: system.Handle
next_tag: u32 = 1

// The list, its rows, and the list page, which the first writer asks for.
list: start_list.List
states: [start_list.ROW_CAPACITY]Row_State
list_page: []u8

// Each stop before Machine_Usable writes its line first, and the root
// service then starts the rescue start policy. A list that is absent or
// refused is a refused input; each other stop is a failure.
@(export, link_name = "entry")
entry :: proc "c" (ctx: ^system.Context) -> ! {
	ring_status: call_outcome.Call_Outcome
	requests_memory = ctx.handles[system.GRANT_ROOT]
	requests, ring_status = system.ring_open(requests_memory, receive_handles = true)
	if ring_status != .Succeeded {
		system.log_fact(.Error, Root_Ring_Refused{status = ring_status})
		system.stop(.Failed)
	}
	// The root service maps the page and the list together: with no list,
	// it mapped neither, and a read of the page would fault.
	list_size := ctx.values[start_list.VALUE_LIST_SIZE]
	if list_size == 0 {
		system.log_fact(.Error, No_Start_List{})
		system.stop(.Refused)
	}
	parts, _, _, page_read := start_list.parts_page_read(rawptr(uintptr(start_list.MACHINE_PARTS_PAGE_ADDRESS)))
	if !page_read {
		system.log_fact(.Error, Machine_Parts_Page_Refused{})
		system.stop(.Failed)
	}
	list_start := ([^]u8)(uintptr(start_list.START_LIST_ADDRESS))
	wiring_place, _ := system.table_make(start_list.Wiring_Row, start_list.list_wiring_count(list_start[:list_size])) // A refused table refuses the list.
	problem, place, _ := start_list.list_read(list_start[:list_size], &list, wiring_place)
	if problem != .None {
		system.log_fact(.Error, Start_List_Refused{row = u64(place), list_problem = value_kinds.text_field(start_list.LIST_PROBLEM_TEXTS[problem], LIST_PROBLEM_FIELD_BYTES)})
		system.stop(.Refused)
	}
	count := list.row_count
	system.log_fact(.Info, Start_List_Read{rows = u64(count)})
	for &state, index in states[:count] {
		state = {row = list.rows[index]} // A row reads only the states of the rows before it.
		name := start_list.row_name(&state.row)
		if missing := state.row.needs - start_list.parts_for_rows(&list, parts); missing != {} && state.row.absent_rule == .Not_Started {
			system.log_fact(.Info, Row_Not_Started{row_process = value_kinds.module_name_field(name), missing_part = value_kinds.text_field(start_list.PART_NAMES[start_list.first_part(missing)], PART_FIELD_BYTES)})
			continue
		}
		if !row_start(index) && state.row.usable_mark == .Needed {
			system.log_fact(.Error, Machine_Not_Usable_Without{row_process = value_kinds.module_name_field(name)})
			system.stop(.Failed)
		}
	}
	if outcome, _ := command_call(.Machine_Usable, {}); outcome != .Succeeded {
		system.log_fact(.Error, Machine_Usable_Refused{outcome = outcome})
		system.stop(.Failed)
	}
	system.log_fact(.Info, Machine_Usable{})
	system.ready() // First state of work (src/md/features/module_budget_request.md).
	for {
		wait := system.wait_begin()
		started := false
		for index in 0 ..< count {
			started |= row_watch(index)
		}
		if started { // A start wait can consume a child stop event; re-scan first.
			continue
		}
		system.wait_end(&wait) // The stop of a process that it holds ends the wait.
	}
}

// row_start asks for the start of the row index, with the wiring list that
// wiring_rows decides. false: it did not start, with one line.
row_start :: proc "contextless" (index: int) -> bool {
	state := &states[index]
	row_process := value_kinds.module_name_field(start_list.row_name(&state.row))
	running: [start_list.ROW_CAPACITY]bool
	for &other, other_index in states[:list.row_count] {
		if other.process != 0 {
			other_state, _, _ := system.process_state(other.process)
			running[other_index] = other_state != .Stopped
		}
	}
	if list_page == nil && wiring_rows.row_has_wirings(&list, index) {
		// Only Succeeded names the page: a refusal holds an error record.
		outcome, values := command_call(.Wire, {0 = u64(root_ring.Wire_Step.List_Page)})
		if outcome != .Succeeded {
			system.log_fact(.Warning, Row_Start_Refused{outcome = outcome, row_process = row_process})
			return false
		}
		address, status := system.memory_map(system.Handle(values[0]))
		if status != .Succeeded {
			system.log_fact(.Warning, Row_Wiring_Refused{status = status, row_process = row_process})
			return false
		}
		list_page = ([^]u8)(address)[:wiring_rows.PAGE_BYTES]
		system.close(system.Handle(values[1])) // The root service gives a start policy no end to read: its wiring ring stays empty.
	}
	prepared := wiring_rows.row_list_prepare(&list, index, running[:list.row_count], list_page, reader_lend)
	if prepared.give_back {
		command_call(.Wire, {0 = u64(root_ring.Wire_Step.Apply)})
	}
	switch prepared.outcome {
	case .Reader_Not_Running:
		system.log_fact(.Warning, Row_Reader_Not_Running{reader_row = prepared.reader_row, row_process = row_process})
		return false
	case .Lend_Refused, .List_Not_Written:
		system.log_fact(.Warning, Row_Wiring_Refused{reader_row = u64(prepared.reader_row), status = prepared.status, row_process = row_process})
		return false
	case .No_List, .Listed:
	}
	wiring := prepared.outcome == .Listed ? root_ring.Start_Wiring_List.In_The_List_Page : .None
	packed := system.name_pack(start_list.row_name(&state.row))
	outcome, values := command_call(.Start, {packed[0], packed[1], packed[2], packed[3], u64(wiring), 0, root_ring.screen_of_memory_word(start_list.row_screen_of_memory(&list, &state.row))})
	if start_list.start_runs_already(outcome) { // The running process serves the row: no second one, and no handle to watch.
		system.log_fact(.Info, Row_Runs_Already{row_process = row_process})
		return true
	} else if outcome != .Succeeded {
		system.log_fact(.Warning, Row_Start_Refused{outcome = outcome, row_process = row_process})
		return false
	}
	state.process = system.Handle(values[0])
	return true
}

// reader_lend lends the process of a reader row through the root ring.
reader_lend :: proc "contextless" (reader_row: int) -> (u32, call_outcome.Call_Outcome) {
	given, status := system.give(requests_memory, states[reader_row].process, {.Read})
	return u32(given), status
}

// row_watch takes the step of start_list.row_stop_step at a stop, with the
// asker of the stop, which it reads before the close of the handle, as the
// answer ends the mark of the root service. Only a stop by the row itself
// has an outcome.
row_watch :: proc "contextless" (index: int) -> (started: bool) {
	state := &states[index]
	if state.process == 0 {
		return false
	}
	process_state, cause, outcome := system.process_state(state.process)
	if process_state != .Stopped {
		return false
	}
	asker_outcome, asker_values := command_call(.Row_Stop_Asker, {4 = u64(state.process)})
	asker := start_list.stop_asker_of_answer(asker_outcome == .Succeeded, asker_values[0])
	system.close(state.process)
	state.process = 0
	row_process := value_kinds.module_name_field(start_list.row_name(&state.row))
	step, left := start_list.row_stop_step(&state.row, &state.restarts, asker, outcome, system.time)
	switch step {
	case .Silent:
	case .Not_Restarted:
		if cause == .Itself {
			system.log_fact(.Info, Row_Stopped_Not_Restarted{cause = cause, outcome = outcome, row_process = row_process})
		} else {
			system.log_fact(.Info, Row_Stopped_Not_Restarted_Without_Outcome{cause = cause, row_process = row_process})
		}
	case .Past_Bound:
		if cause == .Itself {
			system.log_fact(.Warning, Row_Stopped_Past_Restarts{restarts = state.row.restart_count, cause = cause, outcome = outcome, row_process = row_process})
		} else {
			system.log_fact(.Warning, Row_Stopped_Past_Restarts_Without_Outcome{restarts = state.row.restart_count, cause = cause, row_process = row_process})
		}
	case .Closed_By_Principal:
		system.log_fact(.Info, Needed_Row_Closed_By_Principal{restarts = state.row.restart_count, row_process = row_process})
	case .Escalate:
		system.log_fact(.Error, Needed_Row_Past_Restarts{restarts = state.row.restart_count, restart_window_seconds = state.row.restart_window_seconds, row_process = row_process})
		system.stop(.Failed)
	case .Restarted:
		if cause == .Itself {
			system.log_fact(.Info, Row_Restarted{restarts_left = left, cause = cause, outcome = outcome, row_process = row_process})
		} else {
			system.log_fact(.Info, Row_Restarted_Without_Outcome{restarts_left = left, cause = cause, row_process = row_process})
		}
		row_start(index)
		return true
	}
	return false
}

// command_call sends one command of the root ring and waits for its
// completion: with one command in flight, the ring has room for it. A
// completion of another tag is a fault of the root service: one line. The
// outcome is the outcome that the root service named.
command_call :: proc "contextless" (command: root_ring.Root_Command, arguments: [7]u64) -> (outcome: call_outcome.Call_Outcome, values: [7]u64) {
	tag := next_tag
	next_tag += 1
	if !system.send(&requests.commands, ring.Record{kind = u32(command), tag = tag, values = arguments}) {
		return .Callee_Busy, {}
	}
	for {
		wait := system.wait_begin()
		if answer, received := system.receive(&requests.completions); received {
			if answer.tag != tag {
				system.log_fact(.Warning, Completion_Tag_Refused{tag = u64(answer.tag)})
				continue
			}
			read, _ := call_outcome.completion_outcome(answer.kind, answer.values)
			if read == .Answer_Unreadable {
				system.log_fact(.Warning, Completion_Status_Refused{outcome_word = u64(answer.kind)})
			}
			return read, answer.values
		}
		system.wait_records(&wait, &requests.completions)
		system.wait_end(&wait)
	}
}
