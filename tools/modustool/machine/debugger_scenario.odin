package machine

import "modustool:foundation"
import "modustool:build"

// The debugger of a process (docs/ARCHITECTURE.md, "The debugger of a
// process"): one machine. The process debugged starts children of its own
// module and is their debugger: the process that creates a process has the
// right Debug on the handle that the creation gave.
//
// On the first child: the attach; the refusals (a write of breakpoints on
// a thread that is not held, a handle with no Debug, a breakpoint at an
// address of the kernel, a write of breakpoints by a process on its own
// thread); an execute breakpoint at a procedure, the registers at the
// stop, the memory of the child and the reads that the kernel refuses, a
// single step, a data breakpoint, and the end of the child with its own
// code.
//
// Then the end of the debugging gives the process back: a detach while a
// thread is held; a second debugger that ends while the child waits at
// its breakpoint, that closes its handle, whose handle is revoked, and
// that ends after a single step with its trap flag still in the thread.
//
// Then: a breakpoint of one thread does not stop another thread; a stop
// of the child on its own thread stays after a detach; a data breakpoint
// on a buffer that the kernel copies, and one that a load of the stack
// selector holds before a syscall; a full ring of the debugger, with the
// one line of the kernel for it.
//
// Then the record and the replay of a process with a shared writer
// (src/md/features/record_and_replay.md): replay_probe records a child that
// reads a page that replay_probe writes, replays the history with no
// writer, and replays a copy with one changed byte to its first divergence.
//
// Each line of a case has a fixed text: the addresses and the statuses
// are in the lines "debugged: detail:" and "replay_probe: detail:", which
// no step waits for.

TEST_OUTPUT_DEBUGGER :: foundation.BUILD_FOLDER + "/test_output_debugger.txt"

@(rodata)
scenario_debugger := [?]Step {
	{kind = .Wait, text = "kernel: ok"},
	{kind = .Wait, text = "display: console" + WINDOW_TAKEN, any_order = true},
	{kind = .Front, text = "console"},
	{kind = .Type, text = "start(\"debugged\")"},
	{kind = .Wait, text = "debugged: attach: the debugger is the debug handler of the child: as it must"},
	{kind = .Wait, text = "debugged: a write of breakpoints on a thread that is not held: refused with Wrong_State: as it must"},
	{kind = .Wait, text = "debugged: a handle with no Debug: attach and Stop refused with Grant_Or_Right_Missing: as it must"},
	{kind = .Wait, text = "debugged: a breakpoint at an address of the kernel: refused with the breakpoint address in the error record: as it must"},
	{kind = .Wait, text = "debugged: an execute breakpoint at a procedure of the child: the fault record names breakpoint 0 and the address: as it must"},
	{kind = .Wait, text = "debugged: the registers at the stop: the instruction address is the breakpoint: as it must"},
	{kind = .Wait, text = "debugged: Read_Memory of a value of the child: the bytes of the child, not of the debugger: as it must"},
	{kind = .Wait, text = "debugged: Read_Memory at an address of the kernel: refused with Argument_Refused: as it must"},
	{kind = .Wait, text = "debugged: Read_Memory of a page that the child does not map: refused with Argument_Refused: as it must"},
	{kind = .Wait, text = "debugged: Read_Memory through a thread handle with Inspect only: refused with Grant_Or_Right_Missing: as it must"},
	{kind = .Wait, text = "debugged: a write of breakpoints on a thread of the caller, with no Debug handle: refused with Argument_Refused: as it must"},
	{kind = .Wait, text = "debugged: a single step: one instruction ran, and the record names the step: as it must"},
	{kind = .Wait, text = "debugged: a data breakpoint on a word that the child writes: the fault record names breakpoint 1: as it must"},
	{kind = .Wait, text = "debugged: the breakpoints removed: the child resumed and stopped itself at its end: as it must"},
	{kind = .Wait, text = "debugged: a detach while a thread is held: the child runs again: as it must"},
	{kind = .Wait, text = "debugged: the debugger ended while the child was held at a breakpoint: the child runs again: as it must"},
	{kind = .Wait, text = "debugged: the debugger closed its handle while the child was held at a breakpoint: the child runs again: as it must"},
	{kind = .Wait, text = "debugged: the handle of the debugger was revoked while the child was held at a breakpoint: the child runs again: as it must"},
	{kind = .Wait, text = "debugged: a single step, then the end of the debugger: the child ran to its own end: as it must"},
	{kind = .Wait, text = "debugged: a breakpoint of one thread: that thread stops, and another thread of the child runs through the same procedure: as it must"},
	{kind = .Wait, text = "debugged: a stop of the child on its own thread, then a stop and a detach of the debugger: the thread is still held by the stop of the child: as it must"},
	{kind = .Wait, text = "the kernel copied this line from a watched buffer"},
	{kind = .Wait, text = "debugged: a data breakpoint on a buffer that the kernel copies: the operation succeeded, no record came for the copy, and the read of the child came: as it must"},
	{kind = .Wait, text = "debugged: a data breakpoint that a load of the stack selector holds before a syscall: the kernel entry returned: as it must"},
	{kind = .Wait, text = "kernel: process debugged child: the ring of its debugger is full (1 times): the debugger does not see the fault"},
	{kind = .Wait, text = "debugged: a full ring of the debugger: the breakpoint is lost for the debugger, the child goes on, and a record comes again when the ring has room: as it must"},
	{kind = .Wait, text = "debugged: ok, 24 cases: a debugger holds, reads and steps one process, and its end gives the process back"},
	// The record and the replay of a process with a shared writer: the
	// record of a reader while replay_probe writes their shared page, the
	// replay of the history with no writer, and the first divergence of a
	// history with one changed byte.
	{kind = .Front, text = "console"},
	{kind = .Type, text = "start(\"replay_probe\")"},
	{kind = .Wait, text = "replay_probe: the record holds the shared mapping, a delta of the shared page for each round, the cycle counter and cpuid, and ends with the stop of the reader: as it must"},
	{kind = .Wait, text = "replay_probe: the replay with no writer reached the end of the history with 0 divergences: as it must"},
	{kind = .Wait, text = "replay_probe: a changed byte of the shared page in the history: the replay stopped at the first entry after it that carries the sum: as it must"},
	{kind = .Wait, text = "replay_probe: the console recorded a typed line and replayed alone to the end of its history with 0 divergences: as it must"},
	{kind = .Wait, text = "replay_probe: ok, 4 cases: a record with a shared writer, its replay with no writer, the first divergence, and the console"},
	{kind = .Front, text = "console"},
	{kind = .Type, text = "shutdown()"},
	{kind = .Wait, text = "kernel: the machine stops with code 0"},
}

// The commands of the debugger (docs/TOOLS.md, "The debugger"): a second
// machine. The console starts the process debug_target, which has no grant
// of the root service and values that this scenario knows, and debugs it
// through the service `debugger`:
//
// - the attach; a breakpoint by a procedure name, then the frames of the
//   stack; a second breakpoint, and a local variable of the caller;
// - one step, which moves one instruction, and one line;
// - a breakpoint by a file and a line;
// - a field of a record inside a record, an element of an array, the name
//   of an enumeration value, a text, each by a path;
// - a watch on a global, which stops at the write;
// - the detach: the process writes its line again, so it runs.
//
// Then who can debug which process: a process with a private store, a
// service and a device service are refused; a process with a right of the
// machine, which the console holds, is given. A revocation of a grant of
// the console ends a debugging that the rule no longer gives: the machine,
// while the console debugs that process, then the attach is refused; the
// grant to act for the principal, while a thread is held, and the process
// runs again.
//
// Then the same exports from the host, through the service `remote`: the
// attach, a breakpoint by a file and a line, the stop, the source line
// with the text that the tool reads in the repository, the refusal of a
// second process while one is debugged, the detach, and the refusal of a
// process with a grant that `remote` does not hold.
//
// Each row is drawn through `columns` or `where`, so that the widths of
// its columns depend only on values that the scenario knows. A wait for a
// stop is a wait for the line of the stop in the log, then `events()` or
// `wait_stop`, which gives the stop that waits: no step waits a time. The
// machine ends by a quit of QEMU: the console lost the machine by then.

TEST_OUTPUT_DEBUGGER_COMMANDS :: foundation.BUILD_FOLDER + "/test_output_debugger_commands.txt"

// The source file of the module debug_target, as its debug object names it.
DEBUG_TARGET_SOURCE_FILE :: foundation.TEST_MODULE_SOURCES + "debug_target/main.odin"

// The line of the second statement of the procedure add_step of that
// file, a volatile store. The compiler gives
// the load of the first statement and the store one row of the line table,
// with this line. A change of that file above the procedure changes it.
DEBUG_TARGET_LINE_OF_THE_STORE :: "82"
// The line of count_rounds that calls add_step, and the line after it: the
// place of a step over a call. A change of that file above them changes
// them.
DEBUG_TARGET_LINE_OF_THE_CALL :: "101"
DEBUG_TARGET_LINE_AFTER_THE_CALL :: "102"
DEBUG_TARGET_TEXT_OF_THE_STORE :: "\tintrinsics.volatile_store(sum, before + step)"

DEBUG_TARGET_RUNS :: "debug_target: 64 more rounds ran, so the process is not held: as it must"

// The element names that the scenario presses in the window of the
// debugger (src/modules/system/debugger_window/main.odin): the debug place field
// is named by its placeholder, a button by its label, a row by its card and
// its number.
DEBUGGER_WINDOW_PLACE_FIELD :: "the debug place"
// The sentence of a refused debug access names the start grant that
// refuses, by its name (src/library/modus/contract/start_grant): the name goes between the
// two parts.
DEBUG_ACCESS_REFUSED_BY_THE_GRANT :: "debugger.attach: the caller has no grant for this: the debug access to this process: the grant "
REFUSES_THE_DEBUG_ACCESS :: " of the process refuses it"

@(rodata)
scenario_debugger_commands := [?]Step {
	{kind = .Wait, text = "kernel: ok"},
	{kind = .Wait, text = "display: console" + WINDOW_TAKEN, any_order = true},
	{kind = .Front, text = "console"},
	{kind = .Type, text = "start(\"debug_target\")"},
	{kind = .Wait, text = "root: started debug_target"},
	{kind = .Wait, text = DEBUG_TARGET_RUNS},

	// The attach: the module of the process has its debug object.
	{kind = .Type, text = "columns(debug(\"debug_target\"), process, described)"},
	{kind = .Wait, text = "[console] debug_target          1"},

	// A breakpoint by a procedure name: the main thread stops at the first
	// instruction of its next round, and its caller is the next frame.
	{kind = .Type, text = "columns(break_at(\"debug_target::count_rounds\"), number, kind, place)"},
	// The thread can stop before or after the console draws the row of the
	// command that let it run. The row is looked for first, with no move of
	// the place in the log; then the stop is waited for from the same place.
	{kind = .Wait, text = "[console]      0  execute  debug_target::count_rounds", any_order = true},
	{kind = .Wait, text = "debugger: the thread 0 of debug_target stopped: breakpoint 0"},
	{kind = .Type, text = "columns(events(), thread, kind, procedure, offset)"},
	{kind = .Wait, text = "[console]      0  breakpoint 0  debug_target::count_rounds       0"},
	{kind = .Type, text = "columns(stack(0), frame, procedure)"},
	{kind = .Wait, text = "[console]     0  debug_target::count_rounds"},
	{kind = .Wait, text = "[console]     1  debug_target::run_rounds"},

	// A second breakpoint: the first call of add_step of that round. The
	// chain of the known procedures, and a local variable of the caller,
	// which is in memory at its frame pointer.
	{kind = .Type, text = "columns(where(break_at(\"debug_target::add_step\"), number = 1), number, kind, place)"},
	{kind = .Wait, text = "[console]      1  execute  debug_target::add_step"},
	{kind = .Type, text = "columns(resume(0), thread)"},
	{kind = .Wait, text = "[console]      0", any_order = true},
	{kind = .Wait, text = "debugger: the thread 0 of debug_target stopped: breakpoint 1"},
	{kind = .Type, text = "columns(wait_stop(3000), thread, kind, procedure, offset)"},
	{kind = .Wait, text = "[console]      0  breakpoint 1  debug_target::add_step       0"},
	{kind = .Type, text = "columns(stack(0), frame, procedure)"},
	{kind = .Wait, text = "[console]     0  debug_target::add_step"},
	{kind = .Wait, text = "[console]     1  debug_target::count_rounds"},
	{kind = .Wait, text = "[console]     2  debug_target::run_rounds"},
	{kind = .Type, text = "columns(where(locals(0, 1), name = \"total\"), name, role, value, type)"},
	{kind = .Wait, text = "[console] total  local  0      u64"},

	// One step: the first instruction of the procedure, one byte. Then one
	// line: from the line of the procedure to the line of its first
	// statement.
	{kind = .Type, text = "columns(step(0), thread, state, procedure, offset)"},
	{kind = .Wait, text = "[console]      0  stopped  debug_target::add_step       1"},
	{kind = .Type, text = "columns(step_line(0), procedure, line, pending)"},
	// The compiler gives the load and the store one row of the line table,
	// with the line of the store: the next line after the first one is it.
	{kind = .Wait, text = "[console] debug_target::add_step    " + DEBUG_TARGET_LINE_OF_THE_STORE + "        0"},

	// A breakpoint by a file and a line, in the place of the second one.
	{kind = .Type, text = "columns(break_remove(1), number, place)"},
	{kind = .Wait, text = "[console]      0  debug_target::count_rounds"},
	{kind = .Type, text = "columns(where(break_at(\"" + DEBUG_TARGET_SOURCE_FILE + ":" + DEBUG_TARGET_LINE_OF_THE_STORE + "\"), number = 1), number, kind)"},
	{kind = .Wait, text = "[console]      1  execute"},
	{kind = .Type, text = "columns(resume(0), thread)"},
	{kind = .Wait, text = "[console]      0", any_order = true},
	{kind = .Wait, text = "debugger: the thread 0 of debug_target stopped: breakpoint 1"},
	// The ends of the step and of the line above are no events: one row.
	{kind = .Type, text = "columns(events(), kind, procedure, line)"},
	{kind = .Wait, text = "[console] breakpoint 1  debug_target::add_step    " + DEBUG_TARGET_LINE_OF_THE_STORE},

	// The values, each by a path from a global: the fields of a record
	// inside a record, an element of an array, the name of an enumeration
	// value, a text.
	{kind = .Type, text = "columns(value(0, 0, \"debug_target::shape.size\"), name, value, type)"},
	{kind = .Wait, text = "[console] x     30     i64"},
	{kind = .Wait, text = "[console] y     40     i64"},
	{kind = .Type, text = "columns(value(0, 0, \"debug_target::table[2]\"), name, value)"},
	{kind = .Wait, text = "[console] debug_target::table[2]  30"},
	{kind = .Type, text = "columns(value(0, 0, \"debug_target::shape.phase\"), name, value)"},
	{kind = .Wait, text = "[console] debug_target::shape.phase  Counting"},
	{kind = .Type, text = "columns(value(0, 0, \"debug_target::title\"), name, value)"},
	{kind = .Wait, text = "[console] debug_target::title  \"debug target\""},

	// A step over a call. With one breakpoint, at the line of count_rounds
	// that calls add_step, the thread stops before the call. One step_over
	// runs the call to its end: the service says so, and the thread is at
	// the next line of count_rounds, not in add_step. The breakpoint that
	// the step put at the return is gone: the table has one row.
	{kind = .Type, text = "columns(break_remove(1), number, place)"},
	{kind = .Wait, text = "[console]      0  debug_target::count_rounds"},
	{kind = .Type, text = "break_remove(0)"},
	{kind = .Wait, text = "[console] 0 rows of Break_Row"},
	{kind = .Type, text = "columns(break_at(\"" + DEBUG_TARGET_SOURCE_FILE + ":" + DEBUG_TARGET_LINE_OF_THE_CALL + "\"), number, kind)"},
	{kind = .Wait, text = "[console]      0  execute"},
	{kind = .Type, text = "columns(resume(0), thread)"},
	{kind = .Wait, text = "[console]      0", any_order = true},
	{kind = .Wait, text = "debugger: the thread 0 of debug_target stopped: breakpoint 0"},
	{kind = .Type, text = "columns(events(), kind, procedure, line)"},
	{kind = .Wait, text = "[console] breakpoint 0  debug_target::count_rounds   " + DEBUG_TARGET_LINE_OF_THE_CALL},
	{kind = .Type, text = "columns(step_over(0), procedure, line, pending)"},
	{kind = .Wait, text = "debugger: the thread 0 of debug_target ran a call to its end, for step_over"},
	{kind = .Wait, text = "[console] debug_target::count_rounds   " + DEBUG_TARGET_LINE_AFTER_THE_CALL + "        0"},
	{kind = .Type, text = "columns(breaks(), number, kind)"},
	{kind = .Wait, text = "[console] 1 row of Break_Row"},

	// A watch on a global, with no other breakpoint: the thread stops after
	// the instruction that writes it, in the one procedure that does.
	{kind = .Type, text = "break_remove(0)"},
	{kind = .Wait, text = "[console] 0 rows of Break_Row"},
	{kind = .Type, text = "columns(watch(\"debug_target::rounds\", 8), number, kind, length, place)"},
	{kind = .Wait, text = "[console]      0  write       8  debug_target::rounds"},
	{kind = .Type, text = "columns(resume(0), thread)"},
	{kind = .Wait, text = "[console]      0", any_order = true},
	{kind = .Wait, text = "debugger: the thread 0 of debug_target stopped: watch 0"},
	{kind = .Type, text = "columns(events(), thread, kind, procedure)"},
	{kind = .Wait, text = "[console]      0  watch 0  debug_target::record_round"},

	// The detach: one breakpoint leaves, the held thread runs, and the
	// process writes its line again.
	{kind = .Type, text = "columns(detach(), process, breakpoints)"},
	{kind = .Wait, text = "[console] debug_target            1"},
	{kind = .Wait, text = DEBUG_TARGET_RUNS},

	// The window of the debugger: the same exports, through a connection of
	// its own. It attaches by a click on a row of its list of the processes
	// that it can debug, holds the main thread, runs one
	// line of it over each call, puts a breakpoint, a watch and a memory
	// view at a typed debug place, takes a click on a row of the source, of
	// the stack and of the breakpoints, and detaches. Each act is one line
	// of the log of the window.
	{kind = .Launch, text = "debugger_window"},
	{kind = .Wait, text = "debugger_window: ok, connected to the service debugger", any_order = true},
	{kind = .Wait, text = "display: debugger_window" + WINDOW_TAKEN, any_order = true},
	{kind = .Front, text = "debugger_window"},
	{kind = .Click_Element, text = "debugger_window", element = "process debug_target"},
	{kind = .Wait, text = "debugger_window: attached to debug_target"},
	{kind = .Key, text = "h"},
	{kind = .Wait, text = "debugger_window: held the thread 0"},
	// The thread waits in the kernel: its first frame is the instruction of
	// the system library, which has no line. The frame of its caller has
	// the line and the variables of the process.
	{kind = .Key, text = "pgdn"},
	{kind = .Wait, text = "debugger_window: the frame 1 of the thread 0: "},
	{kind = .Shot, text = "debugger_window"},
	// A breakpoint at the line of that frame, by one key: the place is the
	// file and the line of the frame. The registers take the card of the
	// variables, and give it back. The key of its number removes the
	// breakpoint.
	{kind = .Key, text = "b"},
	{kind = .Wait, text = "debugger_window: a breakpoint at " + DEBUG_TARGET_SOURCE_FILE + ":"},
	{kind = .Key, text = "g"},
	{kind = .Wait, text = "debugger_window: the card of the variables shows the registers: "},
	{kind = .Shot, text = "debugger_window_registers"},
	{kind = .Key, text = "g"},
	{kind = .Wait, text = "debugger_window: the card of the variables shows the variables: 2 rows"},
	{kind = .Key, text = "0"},
	{kind = .Wait, text = "debugger_window: removed the breakpoint 0"},
	{kind = .Key, text = "o"},
	{kind = .Wait, text = "debugger_window: one line, over each call, of the thread 0"},
	// The debug place field: a breakpoint at a procedure, a watch of a
	// global and the memory of a global, each typed in the field and taken
	// by a press on its button. A break and a watch empty the field; the
	// press on the field gives it the focus again.
	{kind = .Click_Element, text = "debugger_window", element = DEBUGGER_WINDOW_PLACE_FIELD},
	{kind = .Keys, text = "debug_target::add_step"},
	{kind = .Click_Element, text = "debugger_window", element = "Break at"},
	{kind = .Wait, text = "debugger_window: a breakpoint at debug_target::add_step"},
	{kind = .Click_Element, text = "debugger_window", element = DEBUGGER_WINDOW_PLACE_FIELD},
	{kind = .Keys, text = "debug_target::rounds"},
	{kind = .Click_Element, text = "debugger_window", element = "Watch"},
	{kind = .Wait, text = "debugger_window: a watch of 8 bytes at debug_target::rounds"},
	{kind = .Click_Element, text = "debugger_window", element = DEBUGGER_WINDOW_PLACE_FIELD},
	{kind = .Keys, text = "debug_target::table"},
	{kind = .Click_Element, text = "debugger_window", element = "Memory"},
	// The count of the rows depends on the place of the global in its
	// page: the line is waited for up to the count.
	{kind = .Wait, text = "debugger_window: the memory at debug_target::table: "},
	{kind = .Shot, text = "debugger_window_memory"},
	// A click on a row does what a key does. The source row of the chosen
	// frame (the caller, from the key pgdn above): a breakpoint at its
	// line. The first row of the stack: the frame 0. The first row of the
	// breakpoints: the breakpoint 0, at add_step, leaves.
	{kind = .Click_Element, text = "debugger_window", element = "source row 0"},
	{kind = .Wait, text = "debugger_window: a breakpoint at " + DEBUG_TARGET_SOURCE_FILE + ":"},
	{kind = .Click_Element, text = "debugger_window", element = "frame 0"},
	{kind = .Wait, text = "debugger_window: the frame 0 of the thread 0: "},
	{kind = .Click_Element, text = "debugger_window", element = "breakpoint 0"},
	{kind = .Wait, text = "debugger_window: removed the breakpoint 0"},
	// The action bar of the window: its items do not fit in one row, and
	// the rest are behind its button "more". A press on the button opens
	// the list over the cards; detach has the lowest priority, so it is
	// in the list. A press on its row runs its key, d, as the key does.
	{kind = .Click_Element, text = "debugger_window", element = "more"},
	{kind = .Wait, text = "interface: debugger_window: the element Detach at "},
	{kind = .Shot, text = "action_bar_more"},
	{kind = .Click_Element, text = "debugger_window", element = "Detach"},
	{kind = .Wait, text = "debugger_window: detached from debug_target"},
	{kind = .Wait, text = DEBUG_TARGET_RUNS},
	{kind = .Close, text = "debugger_window"},
	{kind = .Front, text = "console"},

	// Who can debug which process. A private store belongs to its process:
	// the grant Store refuses, though the console holds a grant Store too.
	{kind = .Type, text = "start(\"notes\")"},
	{kind = .Wait, text = "display: notes" + WINDOW_TAKEN, any_order = true},
	{kind = .Front, text = "console"},
	{kind = .Type, text = "debug(\"notes\")"},
	{kind = .Wait, text = DEBUG_ACCESS_REFUSED_BY_THE_GRANT + "Store" + REFUSES_THE_DEBUG_ACCESS},
	// A service: refused for each caller. A device service: a grant that
	// no caller holds.
	{kind = .Type, text = "debug(\"storage\")"},
	{kind = .Wait, text = DEBUG_ACCESS_REFUSED_BY_THE_GRANT + "Serve" + REFUSES_THE_DEBUG_ACCESS},
	{kind = .Type, text = "debug(\"block\")"},
	{kind = .Wait, text = DEBUG_ACCESS_REFUSED_BY_THE_GRANT + "System_Part" + REFUSES_THE_DEBUG_ACCESS},
	// The list of the processes that the console can debug is the rule of
	// the attach: notes runs and is not in it; debug_target is.
	{kind = .Type, text = "columns(where(debugger.processes(), process = \"notes\"), process)"},
	{kind = .Wait, text = "[console] 0 rows of Process_Row"},
	{kind = .Type, text = "columns(where(debugger.processes(), process = \"debug_target\"), process)"},
	{kind = .Wait, text = "[console] debug_target"},

	// A revocation ends a debugging that the rule no longer gives.
	// time_page holds the machine with Inspect, and so does the console:
	// the access is given. The grant machine of the console is revoked
	// while it debugs time_page, with a thread held: the root service ends
	// the debugging, and a new attach is refused by the grant Inspect.
	{kind = .Type, text = "start(\"time_page\")"},
	{kind = .Wait, text = "display: time_page" + WINDOW_TAKEN, any_order = true},
	{kind = .Front, text = "console"},
	{kind = .Type, text = "columns(debug(\"time_page\"), process, described)"},
	// Three modules with a debug object: time_page, drawing, and
	// text_rendering.
	{kind = .Wait, text = "[console] time_page          3"},
	{kind = .Type, text = "columns(hold(0), thread, state)"},
	{kind = .Wait, text = "[console]      0  held"},
	{kind = .Type, text = "revoke(\"console\", \"machine\")"},
	{kind = .Wait, text = "root: revoked the grant machine of console, holdings ended: "},
	{kind = .Wait, text = "root: ended the debugging of time_page for console: the rule no longer gives the debug access, after a revocation"},
	{kind = .Type, text = "debug(\"time_page\")"},
	{kind = .Wait, text = DEBUG_ACCESS_REFUSED_BY_THE_GRANT + "Inspect" + REFUSES_THE_DEBUG_ACCESS},

	// The grant to act for the principal is revoked while the console
	// holds a thread of debug_target: the root service ends the debugging,
	// the held thread runs again (the process writes its line), and the
	// service has no session left for the console.
	{kind = .Type, text = "columns(debug(\"debug_target\"), process, described)"},
	{kind = .Wait, text = "[console] debug_target          1"},
	{kind = .Type, text = "columns(hold(0), thread, state)"},
	{kind = .Wait, text = "[console]      0  held"},
	// The key of the client of the peer, for the calls from the host at
	// the end: the console allows it while it still acts for principal 0.
	{kind = .Type, text = "remote_allow(\"{client key}\")"},
	{kind = .Wait, text = "root: principal 0 allowed the client key "},
	{kind = .Type, text = "revoke(\"console\", \"acts_for_principal\")"},
	{kind = .Wait, text = "root: revoked the grant acts_for_principal of console, connections changed: "},
	{kind = .Wait, text = "root: ended the debugging of debug_target for console: the rule no longer gives the debug access, after a revocation"},
	{kind = .Wait, text = DEBUG_TARGET_RUNS},
	// The detach needs no grant; the session ended already.
	{kind = .Type, text = "detach()"},
	{kind = .Wait, text = "debugger.detach: the call names none of the processes that the debugger service debugs for this caller"},
	{kind = .Type, text = "debug(\"debug_target\")"},
	{kind = .Wait, text = "debugger.attach: the caller has no grant for this: to act for the principal"},

	// From the host, through the service remote: the same exports.
	// debug_target has no grant; notes has a private store.
	{kind = .Launch, text = "remote"},
	// The service prints its key while the root service starts it: the key
	// can come before the line of the start.
	{kind = .Wait, text = "root: started remote", any_order = true},
	{kind = .Remote_Key, text = "remote: the public key of this service: "},
	{kind = .Wait, text = "remote: listening on the UDP port 7100, for the host 10.0.2.2 only", any_order = true},
	// No session of this caller yet: the service names nothing, and the
	// outcome says so.
	{kind = .Call, text = "debugger.detach()", outcome = .Failed, expected = "error: debugger.detach: the call names none of the processes that the debugger service debugs for this caller\n  outcome    Nothing_Has_That_Name"},
	{kind = .Call, text = "debugger.attach(\"debug_target\")", expected = "1 rows of Attached"},
	// The debug access is for the principal of the row of the key of the
	// client, which allowed it.
	{kind = .Wait, text = "root: gave debugger the right to debug debug_target for remote, for principal 0", any_order = true},
	{kind = .Call, text = "debugger.break_at(\"" + DEBUG_TARGET_SOURCE_FILE + ":" + DEBUG_TARGET_LINE_OF_THE_STORE + "\")", expected = "1 rows of Break_Row"},
	{kind = .Wait, text = "debugger: the thread 0 of debug_target stopped: breakpoint 0"},
	{kind = .Call, text = "debugger.events()", expected = "breakpoint 0"},
	// The machine has no source text: the tool reads the line in the
	// repository, because the file has the hash of the build.
	{kind = .Call, text = "debugger.source(0, 0)", expected = "source: " + DEBUG_TARGET_SOURCE_FILE + ":" + DEBUG_TARGET_LINE_OF_THE_STORE + ": " + DEBUG_TARGET_TEXT_OF_THE_STORE},
	{kind = .Call, text = "debugger.attach(\"notes\")", outcome = .Failed, expected = "error: debugger.attach: the receiver has no free place: the table has its 1 processes that the debugger service debugs for this caller\n  outcome    Callee_Busy"},
	{kind = .Call, text = "debugger.detach()", expected = "1 rows of Detached"},
	{kind = .Wait, text = DEBUG_TARGET_RUNS},
	{kind = .Call, text = "debugger.attach(\"notes\")", outcome = .Failed, expected = "error: " + DEBUG_ACCESS_REFUSED_BY_THE_GRANT + "Store" + REFUSES_THE_DEBUG_ACCESS},
	// The list for the host, then for a caller whose grant debug was
	// revoked: the root service names no process to it. The grant debug
	// exists while the caller debugs a process, so the host attaches
	// first; the process that it debugs stays in its list.
	{kind = .Call, text = "debugger.attach(\"debug_target\")", expected = "1 rows of Attached"},
	{kind = .Call, text = "debugger.processes()", expected = "debug_target"},
	{kind = .Front, text = "console"},
	{kind = .Type, text = "revoke(\"remote\", \"debug\")"},
	{kind = .Wait, text = "root: revoked the grant debug of remote"},
	{kind = .Call, text = "debugger.processes()", outcome = .Failed, expected = "error: debugger.processes: the caller has no grant for this: the debug access"},

	// The window of the debugger never waits for the service. It reads its
	// list of the processes each period; the service stops between two
	// reads. The next call gives the sentence of its error record, and the
	// window draws on: it opens a new connection, the root service starts
	// the service again on demand, the list comes back, and a click on a
	// row attaches.
	{kind = .Launch, text = "debugger_window"},
	{kind = .Wait, text = "debugger_window: ok, connected to the service debugger", any_order = true},
	{kind = .Wait, text = "display: debugger_window" + WINDOW_TAKEN, any_order = true},
	{kind = .Front, text = "console"},
	{kind = .Type, text = "stop(\"debugger\")"},
	{kind = .Wait, text = "debugger_window: debugger.processes: "},
	{kind = .Wait, text = "debugger_window: ok, connected to the service debugger"},
	{kind = .Front, text = "debugger_window"},
	{kind = .Click_Element, text = "debugger_window", element = "process debug_target"},
	{kind = .Wait, text = "debugger_window: attached to debug_target"},

	// The console lost the machine: QEMU ends the machine.
	{kind = .Quit},
}

// debugger_tests_run runs the two machines of the debugger: the contract
// of the kernel, then the commands. The second one runs also when the
// first one fails: each one has its own verdict.
debugger_tests_run :: proc(part: ^Test_Part_Run) -> bool {
	kernel_contract := machine_test(part, scenario_debugger[:], {volume = build.BOOT_VOLUME, output = TEST_OUTPUT_DEBUGGER, exit_status = build.MACHINE_STOP_OK})
	commands := machine_test(part, scenario_debugger_commands[:], {volume = build.BOOT_VOLUME, output = TEST_OUTPUT_DEBUGGER_COMMANDS, exit_status = QEMU_QUIT_STATUS})
	return kernel_contract && commands
}

// A binary of the tool runs the test part debugger only when it holds this file
// (test_parts.odin, test_part_scenario_register).
@(init)
debugger_test_part_register :: proc "contextless" () {
	test_part_scenario_register("debugger", debugger_tests_run)
}
