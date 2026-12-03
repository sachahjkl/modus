package kernel

import "modus:contract/call_outcome"
import "modus:contract/enum_word"
import "modus:contract/errors"
import op "modus:contract/operation"
import "modus:contract/ring"

// Compact typed kernel error records and fault stack-trace capture.
// Under Kernel Diet (src/md/infrastructure/kernel_diet.md), the kernel emits
// compact typed error records without post-hoc lock-reacquiring forensics;
// human-readable diagnostic formatting runs in user space.

@(private = "file")
caller_lock :: proc "contextless" (process: ^Process) -> (at: u32, taken: bool) {
	at = index_of_process(process)
	return at, process_lock(at)
}

// read_user copies memory of the process that runs, if it can read it.
// Lock: the process lock: no unmap runs between user_range and the copy.
@(private = "file")
read_user :: proc "contextless" (process: ^Process, address: u64, destination: rawptr, size: u64) -> bool {
	at, taken := caller_lock(process)
	defer process_unlock(at, taken)
	if !user_range(process, address, size, false) {
		return false
	}
	user_copy_from_process(destination, address, size)
	return true
}

// diagnose_command produces a compact typed Error_Record for a failed kernel
// command without acquiring any lock.
diagnose_command :: proc "contextless" (process_index: u32, command: ring.Record, outcome: call_outcome.Call_Outcome) -> (record: errors.Error_Record) {
	kind_word := command.kind &~ op.COMMAND_NAMES_ERROR_DETAILS
	operation, known := enum_word.member_of_word(op.Operation, u64(kind_word))
	if !known || operation == .None {
		return errors.Error_Record {
			kind      = i64(errors.Kind.Unknown_Operation),
			operation = i64(command.kind),
			value     = i64(command.kind),
		}
	}
	if outcome == .Operation_Unsupported {
		return errors.Error_Record {
			kind      = i64(errors.Kind.Unsupported),
			operation = i64(operation),
		}
	}
	if command.kind & op.COMMAND_NAMES_ERROR_DETAILS != 0 {
		// Clear any caller-supplied details count so callers reading the
		// details table observe zero extra details cleanly.
		process := &processes[process_index]
		at, taken := caller_lock(process)
		place_address := command.values[len(command.values) - 1]
		if place_address != 0 && user_range(process, place_address, size_of(op.Error_Details_Place), true) {
			zero: u64 = 0
			user_copy_to_process(place_address + u64(offset_of(op.Error_Details_Place, count)), &zero, size_of(u64))
		}
		process_unlock(at, taken)
	}
	// Check pure contract parameter bounds (Count, Flags, Choice, Bounded)
	// with no locks and no kernel-table forensics.
	if outcome == .Argument_Refused {
		for index in 0 ..< len(command.values) {
			if !op.argument_is_read(operation, index, command.values) {
				continue
			}
			problem, limit := op.argument_value_problem(operation, index, command.values)
			if problem != .None {
				return errors.Error_Record {
					kind      = i64(problem),
					operation = i64(operation),
					argument  = i64(index + 1),
					value     = i64(command.values[index]),
					limit     = i64(limit),
				}
			}
		}
	}
	return errors.Error_Record {
		kind      = i64(errors.Kind.Refused),
		unit      = i64(errors.Unit.Kernel_Status),
		operation = i64(operation),
		found     = i64(outcome),
	}
}

// stack_trace writes the stack trace of a thread that faulted: frame 0 is
// the instruction; each next frame is the return address that the frame
// pointer names.
stack_trace :: proc "contextless" (process: ^Process, frame: ^Frame, report: ^op.Stop_Report) {
	add :: proc "contextless" (report: ^op.Stop_Report, address: u64) {
		item := &report.frames[report.frame_count]
		item.address = address
		report.frame_count += 1
	}
	report.frame_count = 0
	add(report, frame.rip)
	at := frame.rbp
	for report.frame_count < op.STOP_FRAME_CAPACITY {
		pair: [2]u64
		if at == 0 || at % 8 != 0 || !read_user(process, at, &pair, 16) {
			break
		}
		if pair[1] == 0 {
			break
		}
		add(report, pair[1])
		if pair[0] <= at {
			break
		}
		at = pair[0]
	}
}
