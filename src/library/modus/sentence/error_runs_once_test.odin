#+build !freestanding
#+build !modus
package sentence

import "modus:contract/errors"
import module "modus:contract/module"
import "core:testing"

// The two records of the rule of a module that runs once on the machine:
// the start while a process of its file runs says that another runs it, and
// the start while that process stops says to start again after the stop.
// An Exists of the processes with the value 0, and the Busy of the one
// start of unlock, keep their own sentences.
@(test)
the_records_of_a_module_that_runs_once :: proc(t: ^testing.T) {
	cases := [?]struct {
		record: errors.Error_Record,
		text:   string,
	}{
		{errors.error_make(.Exists, .Processes, 1, module.PROCESSES_RUNS_RECORD_VALUE), "Start: the argument name: one process of this module runs on the machine already, and the module runs once on the machine; stop that process to start another"},
		{errors.error_make(.Busy, .Processes, 1, module.PROCESSES_STOPS_RECORD_VALUE), "Start: a process of this module stops, and the module runs once on the machine; the call can be made again after its stop"},
	}
	for item in cases {
		buffer: [256]u8
		writer := Writer{buffer = buffer[:]}
		record := item.record
		error_text(&writer, &record, "Start", "name")
		testing.expect_value(t, written(&writer), item.text)
	}
	for record in ([2]errors.Error_Record{errors.error_make(.Exists, .Processes, 1), errors.error_make(.Busy, .Processes, 1, 1, 1)}) {
		buffer: [256]u8
		writer := Writer{buffer = buffer[:]}
		record := record
		error_text(&writer, &record, "Start", "name")
		testing.expectf(t, written(&writer) != "" && !contains_runs_once(written(&writer)), "%v gives the sentence of the rule: %s", record, written(&writer))
	}
}

@(private = "file")
contains_runs_once :: proc(text: string) -> bool {
	marker :: "runs once on the machine"
	for start in 0 ..= len(text) - len(marker) {
		if text[start:][:len(marker)] == marker {
			return true
		}
	}
	return false
}
