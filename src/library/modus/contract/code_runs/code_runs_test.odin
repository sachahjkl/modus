#+build !freestanding
#+build !modus
package code_runs

import "core:testing"

@(private = "file")
test_run :: proc(start: u16, length: u8, kind: Code_Kind) -> Code_Run {
	return {start = start, length = length, kind = u8(kind)}
}

@(test)
code_kind_of_refuses_a_byte_that_names_no_kind :: proc(t: ^testing.T) {
	refused_bytes := [?]u8{u8(max(Code_Kind)) + 1, 200, max(u8)}
	for value in refused_bytes {
		_, ok := code_kind_of(value)
		testing.expectf(t, !ok, "the byte %d names no kind, and it is taken", value)
	}
	for member in Code_Kind {
		kind, ok := code_kind_of(u8(member))
		testing.expect(t, ok)
		testing.expect_value(t, kind, member)
	}
}

@(test)
code_runs_checked_against_their_row :: proc(t: ^testing.T) {
	Case :: struct {
		runs:   [3]Code_Run,
		count:  int,
		length: int,
		kept:   bool,
	}
	past_the_last_kind := Code_Run{start = 0, length = 1, kind = u8(max(Code_Kind)) + 1}
	largest_byte := Code_Run{start = 0, length = 1, kind = max(u8)}
	none := test_run(0, 0, .None)
	cases := [?]Case {
		{{past_the_last_kind, none, none}, 1, 8, false},
		{{largest_byte, none, none}, 1, 8, false},
		{{test_run(0, 3, .Function), test_run(3, 1, .Operator), {start = 4, length = 1, kind = u8(max(Code_Kind)) + 1}}, 3, 8, false},
		{{test_run(0, 1, .None), none, none}, 1, 8, false},
		{{test_run(0, 3, .Function), test_run(3, 1, .Operator), test_run(5, 4, .Number)}, 3, 8, false},
		{{test_run(0, 3, .Function), test_run(2, 1, .Operator), none}, 2, 8, false},
		{{test_run(4, 1, .Operator), test_run(0, 3, .Function), none}, 2, 8, false},
		{{test_run(0, 0, .Function), none, none}, 1, 8, false},
		{{test_run(255, 1, .Words), none, none}, 1, 256, true},
		{{none, none, none}, 0, 0, true},
		{{test_run(0, 3, .Function), test_run(3, 1, .Operator), test_run(5, 2, .Number)}, 3, 8, true},
	}
	for &item, index in cases {
		runs: Code_Runs
		copy(runs.runs[:], item.runs[:])
		runs.count = item.count
		kept := code_runs_check(&runs, item.length)
		testing.expectf(t, kept == item.kept, "case %d: kept %v", index, kept)
		testing.expectf(t, kept ? runs.count == item.count : runs.count == 0, "case %d: %d runs", index, runs.count)
	}
	many: Code_Runs
	for &run, index in many.runs {
		run = test_run(u16(index), 1, .Operator)
	}
	many.count = 1000
	testing.expect(t, code_runs_check(&many, 256) && many.count == CODE_RUN_LIMIT)
}

@(test)
code_runs_read_from_the_text_region :: proc(t: ^testing.T) {
	runs := [2]Code_Run{test_run(0, 7, .Module), test_run(7, 1, .Operator)}
	bytes := transmute([8]u8)runs
	read, ok := code_runs_read(bytes[:3], bytes[3:])
	testing.expect(t, ok && read.count == 2 && read.runs[0] == runs[0] && read.runs[1] == runs[1])
	read, ok = code_runs_read(bytes[:3], nil)
	testing.expect(t, !ok && read.count == 0)
	too_many: [256 + 4]u8
	read, ok = code_runs_read(too_many[:], nil)
	testing.expect(t, !ok && read.count == 0)
}

@(test)
code_runs_kind_of_each_byte :: proc(t: ^testing.T) {
	runs: Code_Runs
	runs.runs[0] = test_run(2, 7, .Module)
	runs.runs[1] = test_run(9, 1, .Operator)
	runs.runs[2] = test_run(12, 2, .Number)
	runs.runs[3] = {start = 14, length = 1, kind = u8(max(Code_Kind)) + 1}
	runs.count = 4
	expected := [?]Code_Kind{.None, .None, .Module, .Module, .Module, .Module, .Module, .Module, .Module, .Operator, .None, .None, .Number, .Number, .None}
	cursor := 0
	for kind, place in expected {
		testing.expectf(t, code_runs_kind_at(&runs, place, &cursor) == kind, "the byte %d", place)
	}
}
