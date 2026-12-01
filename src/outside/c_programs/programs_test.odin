#+build !freestanding
// The host tests of the test programs of the adapters: the codec over the
// configuration of zstd, the scripting language over the configuration of
// Lua, and the VFS of SQLite with the key-value store that uses it. Each
// call is one run over the memory that the test lends.
package c_programs

import "core:fmt"
import "core:hash"
import "core:slice"
import "core:strings"
import "core:sync"
import "core:testing"
import "core:thread"
import "modus:contract/errors"

// ---- The codec over the configuration of zstd ------------------------------------------------

// The members of the enum Codec_Refusal of c_programs.manifest: found of the
// error record of a frame that the codec refuses.
Codec_Refusal :: enum i64 {
	Truncated     = 2,
	Bad_Magic     = 3,
	Bad_Offset    = 4,
	Size_Mismatch = 5,
	Bad_Checksum  = 6,
}

CODEC_HEADER_SIZE :: 12

compress :: proc(loaded: Loaded_Module, content: []u8, frame: []u8, arena: []u8, used := 0) -> (answer: Call_Answer, count_after: int) {
	place := bytes_place(frame, used)
	answer = call(loaded, "call_codec_compress", word_of(bytes_place(content, len(content))), word_of(place), word_of(bytes_place(arena, len(arena))))
	return answer, int(place.count)
}

decompress :: proc(loaded: Loaded_Module, frame: []u8, content: []u8) -> (answer: Call_Answer, count_after: int) {
	place := bytes_place(content)
	answer = call(loaded, "call_codec_decompress", word_of(bytes_place(frame, len(frame))), word_of(place))
	return answer, int(place.count)
}

@(private = "file")
codec_inputs :: proc(generator: ^Generator) -> [][]u8 {
	inputs := make([dynamic][]u8, context.temp_allocator)
	single := make([]u8, 1, context.temp_allocator)
	single[0] = 7
	append(&inputs, []u8{}, single, transmute([]u8)string("abcde"), transmute([]u8)string("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"))
	random := make([]u8, 100_000, context.temp_allocator)
	for &byte in random {
		byte = u8(next_word(generator))
	}
	append(&inputs, random)
	text := strings.repeat("the store keeps each module by its hash; ", 4000, context.temp_allocator)
	append(&inputs, transmute([]u8)text)
	// Runs, and a repeat at a distance past the largest offset of a match.
	runs := make([]u8, 300_000, context.temp_allocator)
	for &byte, index in runs {
		byte = u8((index / 1000) % 7)
	}
	append(&inputs, runs)
	far := make([]u8, 140_000, context.temp_allocator)
	copy(far, random[:70_000])
	copy(far[70_000:], random[:70_000])
	append(&inputs, far)
	return inputs[:]
}

@(test)
codec_round_trips_and_checks_its_frames :: proc(t: ^testing.T) {
	loaded, ok := load_module(t)
	if !ok {
		return
	}
	defer unload_module(loaded)
	arena := make([]u8, 1 << 16)
	defer delete(arena)
	generator := Generator{0x5eed_0006}
	for input, index in codec_inputs(&generator) {
		crc := call(loaded, "call_codec_crc32", word_of(bytes_place(input, len(input))))
		expect_success(t, crc)
		testing.expect_value(t, u32(crc.value), hash.crc32(input))
		capacity := len(input) + len(input) / 128 + 64
		frame := make([]u8, capacity, context.temp_allocator)
		answer, frame_size := compress(loaded, input, frame, arena)
		if !testing.expectf(t, answer.outcome == .Succeeded, "input %d: the compression gives %v", index, answer.error) {
			continue
		}
		testing.expect_value(t, i64(frame_size), answer.value)
		output := make([]u8, len(input) + 1, context.temp_allocator)
		decompressed, output_size := decompress(loaded, frame[:frame_size], output)
		testing.expectf(t, decompressed.outcome == .Succeeded && output_size == len(input) && slice.equal(output[:len(input)], input), "input %d of %d bytes: the round trip gives %d bytes", index, len(input), output_size)
		fmt.printfln("c_programs: codec input %d: %d bytes to %d bytes", index, len(input), frame_size)
		// A capacity one byte too small is refused before any write.
		if len(input) > 0 {
			small, small_count := decompress(loaded, frame[:frame_size], output[:len(input) - 1])
			expect_refusal(t, small, .Budget_Or_Capacity_Exhausted, .Too_Small, 2)
			testing.expect_value(t, small.error.value, i64(len(input) - 1))
			testing.expect_value(t, small_count, 0)
		}
	}
	repetitive := codec_inputs(&generator)[5]
	frame := make([]u8, len(repetitive), context.temp_allocator)
	answer, size := compress(loaded, repetitive, frame, arena)
	testing.expectf(t, answer.outcome == .Succeeded && size * 20 < len(repetitive), "a repetitive text compresses to less than 5 percent: %d of %d", size, len(repetitive))
	// A frame goes after the bytes in use of its place.
	prefixed := make([]u8, 4096, context.temp_allocator)
	copy(prefixed, "head")
	answer, size = compress(loaded, transmute([]u8)string("abcde"), prefixed, arena, 4)
	expect_success(t, answer)
	testing.expect_value(t, size, 4 + int(answer.value))
	testing.expect_value(t, string(prefixed[:4]), "head")
	restored := make([]u8, 16, context.temp_allocator)
	_, restored_count := decompress(loaded, prefixed[4:size], restored)
	testing.expect_value(t, string(restored[:restored_count]), "abcde")
}

@(test)
codec_refuses_damaged_frames :: proc(t: ^testing.T) {
	loaded, ok := load_module(t)
	if !ok {
		return
	}
	defer unload_module(loaded)
	arena := make([]u8, 1 << 16)
	defer delete(arena)
	input := transmute([]u8)strings.repeat("modus keeps one store; abcdefghij 0123456789 ", 20, context.temp_allocator)
	frame := make([]u8, 2048, context.temp_allocator)
	answer, frame_size := compress(loaded, input, frame, arena)
	testing.expect(t, answer.outcome == .Succeeded && frame_size > CODEC_HEADER_SIZE)
	frame = frame[:frame_size]
	output := make([]u8, len(input) + 64, context.temp_allocator)
	// Each shorter prefix of the frame is refused.
	for length in 0 ..< len(frame) {
		result, count := decompress(loaded, frame[:length], output)
		testing.expectf(t, result.outcome == .Data_Damaged && count == 0, "a prefix of %d of %d bytes must be refused, not give %v", length, len(frame), result)
	}
	// Each change of one byte is refused: the checksum covers the content,
	// and the header and the sequences are checked before any write.
	damaged := slice.clone(frame, context.temp_allocator)
	canary := make([]u8, len(input) + 64, context.temp_allocator)
	for index in 0 ..< len(frame) {
		for flip in ([?]u8{0x01, 0x80, 0xff}) {
			copy(damaged, frame)
			damaged[index] ~= flip
			slice.fill(canary, 0x5a)
			result, count := decompress(loaded, damaged, canary[:len(input)])
			testing.expectf(t, result.outcome != .Succeeded && count == 0, "a change of byte %d by %x must be refused, not give %v", index, flip, result)
			if !slice.all_of(canary[len(input):], 0x5a) {
				testing.expectf(t, false, "a damaged frame wrote past the capacity")
				return
			}
		}
	}
	// The named refusals.
	bad_magic := slice.clone(frame, context.temp_allocator)
	bad_magic[0] = 'X'
	result, _ := decompress(loaded, bad_magic, output)
	expect_refusal(t, result, .Data_Damaged, .Damaged, 1)
	testing.expect_value(t, Codec_Refusal(result.error.found), Codec_Refusal.Bad_Magic)
	testing.expect_value(t, result.error.operation, 14)
	// A match at offset 0, and a match before the first byte.
	handmade := [?]u8{'M', 'C', 'Z', '1', 8, 0, 0, 0, 0, 0, 0, 0, 0x10, 'a', 0, 0, 0x00}
	result, _ = decompress(loaded, handmade[:], output)
	testing.expect_value(t, Codec_Refusal(result.error.found), Codec_Refusal.Bad_Offset)
	handmade[14] = 2
	result, _ = decompress(loaded, handmade[:], output)
	testing.expect_value(t, Codec_Refusal(result.error.found), Codec_Refusal.Bad_Offset)
	// Bytes that name no memory.
	no_memory := new(type_of(bytes_place(output)^), context.temp_allocator)
	no_memory^ = {address = 0, count = 20, capacity = 20}
	expect_refusal(t, call(loaded, "call_codec_decompress", word_of(no_memory), word_of(bytes_place(output))), .Argument_Refused, .Bad_Address, 1)
	expect_refusal(t, call(loaded, "call_codec_compress", word_of(no_memory), word_of(bytes_place(output)), word_of(bytes_place(arena, len(arena)))), .Argument_Refused, .Bad_Address, 1)
	expect_refusal(t, call(loaded, "call_codec_crc32", word_of(no_memory)), .Argument_Refused, .Bad_Address, 1)
	// A compression with no room, or with an arena that cannot pay its table,
	// is refused and writes nothing.
	for room in ([?]int{0, CODEC_HEADER_SIZE, 40}) {
		refused, count := compress(loaded, input, output[:room], arena)
		testing.expectf(t, expect_refusal(t, refused, .Budget_Or_Capacity_Exhausted, .Too_Small, 2), "a frame of %d bytes must be refused", room)
		testing.expect_value(t, count, 0)
	}
	small_arena := make([]u8, 1024, context.temp_allocator)
	refused, _ := compress(loaded, input, output, small_arena)
	expect_refusal(t, refused, .Budget_Or_Capacity_Exhausted, .Full, 3)
	testing.expect_value(t, refused.error.value, 1024)
	refused, _ = compress(loaded, input, output, nil)
	expect_refusal(t, refused, .Budget_Or_Capacity_Exhausted, .Full, 3)
}

// ---- The scripting language over the configuration of Lua -----------------------------------

// The members of the enum Script_Status of c_programs.manifest, and the row
// of call_script_run.
Script_Status :: enum u8 {
	Done            = 0,
	Syntax_Error    = 1,
	Runtime_Error   = 2,
	Out_Of_Memory   = 3,
	Step_Limit      = 4,
	Output_Overflow = 5,
}

Script_Summary :: struct {
	status:                 Script_Status,
	heap_fault:             Heap_Fault,
	_:                      [6]u8,
	output_bytes:           u64,
	diagnostic_bytes:       u64,
	heap_bytes_after_close: u64,
}
#assert(size_of(Script_Summary) == 32)

Script_Result :: struct {
	summary:    Script_Summary,
	output:     string,
	diagnostic: string,
	answer:     Call_Answer,
}

@(private = "file")
run_script :: proc(loaded: Loaded_Module, arena: []u8, source: string, output_capacity := 4096) -> (result: Script_Result) {
	output := make([]u8, output_capacity, context.temp_allocator)
	diagnostic := make([]u8, 512, context.temp_allocator)
	summary: [1]Script_Summary
	output_place := bytes_place(output)
	diagnostic_place := bytes_place(diagnostic)
	// The source is lent without a terminating zero: the language reads its
	// count of bytes only.
	source_bytes := slice.clone(transmute([]u8)source, context.temp_allocator)
	result.answer = call(loaded, "call_script_run", text_word(string(source_bytes)), word_of(output_place), word_of(diagnostic_place), word_of(bytes_place(arena, len(arena))), word_of(rows_place(summary[:])))
	result.summary = summary[0]
	result.output = string(output[:output_place.count])
	result.diagnostic = string(diagnostic[:diagnostic_place.count])
	return
}

@(test)
script_runs_programs_with_the_numbers_of_lua :: proc(t: ^testing.T) {
	loaded, ok := load_module(t)
	if !ok {
		return
	}
	defer unload_module(loaded)
	arena := make([]u8, 1 << 20)
	defer delete(arena)
	Case :: struct {
		source: string,
		output: string,
	}
	cases := [?]Case {
		{"print(1+2)", "3\n"},
		{"", ""},
		{"-- a comment\nprint(1)", "1\n"},
		{"print(7//2, 7%3, -7//2, -7%3, 7/2)", "3\t1\t-4\t2\t3.5\n"},
		{"print(7.5//2, -7.5%2, 5.25 % -2)", "3.0\t0.5\t-0.75\n"},
		{"print(0.1+0.2, 1e100, 1/3, 3.0, -0.0, 1e15)", "0.3\t1e+100\t0.33333333333333\t3.0\t-0.0\t1e+15\n"},
		{"print(1/0, -1/0)", "inf\t-inf\n"},
		{"print(9223372036854775807 + 1, -9223372036854775807 - 2)", "-9223372036854775808\t9223372036854775807\n"},
		{"print(9223372036854775808, 0x10, 0xff, 1e2, .5, 3.)", "9.2233720368548e+18\t16\t255\t100.0\t0.5\t3.0\n"},
		{"local m = -9223372036854775807 - 1 print(m // -1, m % -1, 0x7fffffffffffffff + 1, 0xffffffffffffffff)", "-9223372036854775808\t0\t-9223372036854775808\t-1\n"},
		{"local s = 0 local i = 1 while i <= 100 do s = s + i i = i + 1 end print(s)", "5050\n"},
		{"local a = 0 local b = 1 local n = 0 while n < 90 do local c = a + b a = b b = c n = n + 1 end print(a)", "2880067194370816120\n"},
		{"local s = \"a\" .. 1 .. 2.5 print(s, \"x\" .. \"y\" .. \"z\")", "a12.5\txyz\n"},
		{"print(nil or 5, false and 1, 1 and 2, nil and nil, false or nil)", "5\tfalse\t2\tnil\tnil\n"},
		{"print(1 < 2, 2 <= 1, 1 == 1.0, \"a\" == \"a\", 1 ~= 2, \"abc\" < \"abd\", not nil)", "true\tfalse\ttrue\ttrue\ttrue\ttrue\ttrue\n"},
		{"if 1 > 2 then print(1) else print(2) end if nil then print(3) end print(4)", "2\n4\n"},
		{"local x = 1 if true then local x = 2 print(x) end print(x)", "2\n1\n"},
		{"local s = \"\" local i = 0 while i < 200 do s = s .. \"ab\" i = i + 1 end print(s == s, 0 == 0.0)", "true\ttrue\n"},
	}
	for test_case in cases {
		result := run_script(loaded, arena, test_case.source)
		testing.expectf(t, result.answer.outcome == .Succeeded && result.summary.status == .Done && result.output == test_case.output, "%q gives %v %v %q %q, not %q", test_case.source, result.answer.outcome, result.summary.status, result.output, result.diagnostic, test_case.output)
		testing.expect_value(t, result.answer.value, i64(len(result.output)))
		testing.expect_value(t, result.summary.output_bytes, u64(len(result.output)))
		testing.expect_value(t, result.summary.heap_bytes_after_close, 0)
		testing.expect_value(t, result.summary.heap_fault, Heap_Fault.None)
	}
}

@(test)
script_refuses_bad_programs_with_their_line :: proc(t: ^testing.T) {
	loaded, ok := load_module(t)
	if !ok {
		return
	}
	defer unload_module(loaded)
	arena := make([]u8, 1 << 20)
	defer delete(arena)
	Case :: struct {
		source:     string,
		status:     Script_Status,
		diagnostic: string,
	}
	deep := strings.concatenate({"print(", strings.repeat("(1+", 300, context.temp_allocator), "1", strings.repeat(")", 300, context.temp_allocator), ")"}, context.temp_allocator)
	cases := [?]Case {
		{"print(1//0)", .Runtime_Error, "line 1: attempt to perform 'n//0'\n"},
		{"\n\nprint(1%0)", .Runtime_Error, "line 3: attempt to perform 'n%0'\n"},
		{"error(\"boom\")", .Runtime_Error, "line 1: boom\n"},
		{"error(42)", .Runtime_Error, "line 1: 42\n"},
		{"print(", .Syntax_Error, "line 1: unexpected token\n"},
		{"x = 1", .Syntax_Error, "line 1: unknown variable\n"},
		{"local 5 = 3", .Syntax_Error, "line 1: name expected\n"},
		{"print(\"abc)", .Syntax_Error, "line 1: unfinished string\n"},
		{"print(1 +)", .Syntax_Error, "line 1: unexpected token\n"},
		{"print(1 $ 2)", .Syntax_Error, "line 1: unexpected symbol\n"},
		{"print(2^3)", .Syntax_Error, "line 1: unexpected symbol\n"},
		{"print(1e)", .Syntax_Error, "line 1: malformed number\n"},
		{"end", .Syntax_Error, "line 1: statement expected\n"},
		{"while true do", .Syntax_Error, "line 1: 'end' expected\n"},
		{"print(1 < \"a\")", .Runtime_Error, "line 1: attempt to compare two values of different kinds\n"},
		{"print(\"a\" + 1)", .Runtime_Error, "line 1: attempt to perform arithmetic on a non-number value\n"},
		{"print(nil .. \"a\")", .Runtime_Error, "line 1: attempt to concatenate a value that is no string\n"},
		{"print(-nil)", .Runtime_Error, "line 1: attempt to perform arithmetic on a non-number value\n"},
		{"while true do end", .Step_Limit, "line 1: step limit reached\n"},
		{deep, .Runtime_Error, "line 1: stack overflow\n"},
	}
	for test_case in cases {
		result := run_script(loaded, arena, test_case.source)
		// The status of a script is a field of its row, not a failure of the call.
		testing.expectf(t, result.answer.outcome == .Succeeded && result.summary.status == test_case.status && result.diagnostic == test_case.diagnostic, "%q gives %v %q, not %v %q", test_case.source[:min(len(test_case.source), 40)], result.summary.status, result.diagnostic, test_case.status, test_case.diagnostic)
		testing.expect_value(t, result.summary.heap_bytes_after_close, 0)
		testing.expect_value(t, result.summary.heap_fault, Heap_Fault.None)
	}
	// The output that does not fit is cut at its capacity and recorded.
	result := run_script(loaded, arena, "print(\"hello\")", 4)
	testing.expect_value(t, result.summary.status, Script_Status.Output_Overflow)
	testing.expect_value(t, result.output, "hell")
	// A program that takes the whole heap ends with Out_Of_Memory, and its
	// memory comes back.
	small_arena := make([]u8, 96 * 1024, context.temp_allocator)
	result = run_script(loaded, small_arena, "local s = \"abcdefgh\" while true do s = s .. s end")
	testing.expect_value(t, result.summary.status, Script_Status.Out_Of_Memory)
	testing.expect_value(t, result.summary.heap_bytes_after_close, 0)
	testing.expect_value(t, result.summary.heap_fault, Heap_Fault.None)
	tiny_arena := make([]u8, 1024, context.temp_allocator)
	testing.expect_value(t, run_script(loaded, tiny_arena, "print(1)").summary.status, Script_Status.Out_Of_Memory)
	// The border: no arena, an arena of one byte, a script that names no
	// memory, a summary with no room.
	expect_refusal(t, run_script(loaded, nil, "print(1)").answer, .Budget_Or_Capacity_Exhausted, .Full, 4)
	expect_refusal(t, run_script(loaded, tiny_arena[:1], "print(1)").answer, .Budget_Or_Capacity_Exhausted, .Full, 4)
	bad_script := new(Text_Place, context.temp_allocator)
	bad_script^ = {0, 3}
	output := make([]u8, 16, context.temp_allocator)
	summary: [1]Script_Summary
	answer := call(loaded, "call_script_run", word_of(bad_script), word_of(bytes_place(output)), word_of(bytes_place(output)), word_of(bytes_place(arena, len(arena))), word_of(rows_place(summary[:])))
	expect_refusal(t, answer, .Argument_Refused, .Bad_Address, 1)
	testing.expect_value(t, answer.error.operation, 16)
	diagnostic := make([]u8, 16, context.temp_allocator)
	answer = call(loaded, "call_script_run", text_word("print(1)"), word_of(bytes_place(output)), word_of(bytes_place(diagnostic)), word_of(bytes_place(arena, len(arena))), word_of(rows_place(summary[:0])))
	expect_refusal(t, answer, .Budget_Or_Capacity_Exhausted, .Too_Small, 5)
	testing.expect_value(t, answer.error.unit, i64(errors.Unit.Records))
	// An output and a diagnostic in the same bytes overlap.
	answer = call(loaded, "call_script_run", text_word("print(1)"), word_of(bytes_place(output)), word_of(bytes_place(output)), word_of(bytes_place(arena, len(arena))), word_of(rows_place(summary[:])))
	expect_refusal(t, answer, .Argument_Refused, .Overlap, 3)
	testing.expect_value(t, answer.error.found, 2)
}

// ---- The store: the VFS of SQLite and the key-value store ------------------------------------

SQLITE_OK :: 0
SQLITE_BUSY :: 5
SQLITE_FULL :: 13
SQLITE_CANTOPEN :: 14
SQLITE_IOERR_READ :: 10 | (1 << 8)
SQLITE_IOERR_SHORT_READ :: 10 | (2 << 8)
SQLITE_IOERR_WRITE :: 10 | (3 << 8)
SQLITE_IOERR_TRUNCATE :: 10 | (6 << 8)
SQLITE_IOERR_UNLOCK :: 10 | (8 << 8)
SQLITE_IOERR_DELETE :: 10 | (10 << 8)
SQLITE_IOERR_ACCESS :: 10 | (13 << 8)
SQLITE_IOERR_LOCK :: 10 | (15 << 8)
SQLITE_IOERR_DELETE_NOENT :: 10 | (23 << 8)
SQLITE_OPEN_READONLY :: 0x1
SQLITE_OPEN_READWRITE :: 0x2
SQLITE_OPEN_CREATE :: 0x4
SQLITE_OPEN_EXCLUSIVE :: 0x10
SQLITE_OPEN_MAIN_DB :: 0x100

Lock_Level :: enum i32 {
	None      = 0,
	Shared    = 1,
	Reserved  = 2,
	Pending   = 3,
	Exclusive = 4,
}

Kv_Status :: enum i64 {
	Ok          = 0,
	Not_Found   = 1,
	Busy        = -1,
	Io_Error    = -2,
	Full        = -3,
	Corrupt     = -4,
	Misuse      = -5,
	No_Memory   = -6,
	Interrupted = -7,
}

// The enums and the rows of call_store_run (c_programs.manifest).
Store_Operation :: enum u8 {
	Vfs_Open          = 1,
	Vfs_Delete        = 2,
	Vfs_Access        = 3,
	Vfs_Full_Pathname = 4,
	Vfs_Randomness    = 5,
	Vfs_Current_Time  = 6,
	File_Read         = 7,
	File_Write        = 8,
	File_Truncate     = 9,
	File_Size         = 10,
	File_Lock         = 11,
	File_Unlock       = 12,
	File_Reserved     = 13,
	File_Close        = 14,
	Kv_Open           = 15,
	Kv_Begin          = 16,
	Kv_Put            = 17,
	Kv_Get            = 18,
	Kv_Sum            = 19,
	Kv_Commit         = 20,
	Kv_Rollback       = 21,
	Kv_Check          = 22,
	Kv_Close          = 23,
	Kv_Abandon        = 24,
	Heap_Report       = 25,
}

Handle_Problem :: enum u8 {
	None         = 0,
	Not_Open     = 1,
	Already_Open = 2,
}

STORE_NAME_BYTES :: 64

Store_Slot :: struct {
	name:              [STORE_NAME_BYTES]u8,
	offset:            u64,
	capacity:          i64,
	size:              i64,
	exists:            u8,
	writer_lock_level: u8,
	_:                 [2]u8,
	open_count:        u32,
	shared_count:      u32,
	_:                 u32,
	writer:            u64,
}
#assert(size_of(Store_Slot) == 112)

Store_Step :: struct {
	operation:    Store_Operation,
	name_absent:  u8,
	file:         u8,
	store:        u8,
	word:         i32,
	first:        i64,
	second:       i64,
	input_offset: u64,
	name:         [STORE_NAME_BYTES]u8,
}
#assert(size_of(Store_Step) == 96)

Store_Outcome :: struct {
	code:           i64,
	value:          i64,
	second:         i64,
	handle_problem: Handle_Problem,
	_:              [7]u8,
}
#assert(size_of(Store_Outcome) == 32)

// The disk of a store: its slots and its data, which stay from one run to
// the next, and the arena of the heap of each run.
Store_Fixture :: struct {
	loaded: Loaded_Module,
	slots:  []Store_Slot,
	data:   []u8,
	arena:  []u8,
	seed:   i64,
}

@(private = "file")
store_fixture :: proc(loaded: Loaded_Module, capacities: []i64, seed: i64 = 1, arena_bytes := 1 << 20) -> Store_Fixture {
	fixture := Store_Fixture{loaded = loaded, seed = seed}
	fixture.slots = make([]Store_Slot, len(capacities), context.temp_allocator)
	total: i64
	for capacity, index in capacities {
		fixture.slots[index] = {offset = u64(total), capacity = capacity}
		total += capacity
	}
	fixture.data = make([]u8, total, context.temp_allocator)
	fixture.arena = make([]u8, arena_bytes, context.temp_allocator)
	return fixture
}

// A program of steps, the input bytes of its writes, and the place of the
// bytes of each step in the output.
Store_Program :: struct {
	steps:        [dynamic]Store_Step,
	input:        [dynamic]u8,
	output_start: [dynamic]int,
	output_bytes: int,
}

@(private = "file")
program_make :: proc() -> Store_Program {
	return {make([dynamic]Store_Step, context.temp_allocator), make([dynamic]u8, context.temp_allocator), make([dynamic]int, context.temp_allocator), 0}
}

@(private = "file")
name_field :: proc(name: string) -> (field: [STORE_NAME_BYTES]u8) {
	copy(field[:], name)
	return
}

@(private = "file")
add :: proc(program: ^Store_Program, step: Store_Step) -> int {
	append(&program.steps, step)
	append(&program.output_start, program.output_bytes)
	appends := step.operation == .File_Read || step.operation == .Vfs_Randomness || step.operation == .Vfs_Full_Pathname
	if appends && step.second > 0 {
		program.output_bytes += int(step.second)
	}
	return len(program.steps) - 1
}

@(private = "file")
open :: proc(program: ^Store_Program, file: u8, name: string, flags: i32) -> int {
	return add(program, {operation = .Vfs_Open, file = file, word = flags, name = name_field(name)})
}

@(private = "file")
open_temporary :: proc(program: ^Store_Program, file: u8, flags: i32) -> int {
	return add(program, {operation = .Vfs_Open, file = file, word = flags, name_absent = 1})
}

@(private = "file")
write :: proc(program: ^Store_Program, file: u8, offset: i64, bytes: []u8) -> int {
	input_offset := len(program.input)
	append(&program.input, ..bytes)
	return add(program, {operation = .File_Write, file = file, first = offset, second = i64(len(bytes)), input_offset = u64(input_offset)})
}

// write_amount writes amount bytes of the input from its start: the amount
// can be one that the VFS refuses.
@(private = "file")
write_amount :: proc(program: ^Store_Program, file: u8, offset: i64, amount: i64) -> int {
	if amount > i64(len(program.input)) {
		resize(&program.input, int(amount))
	}
	return add(program, {operation = .File_Write, file = file, first = offset, second = amount})
}

@(private = "file")
file_step :: proc(program: ^Store_Program, operation: Store_Operation, file: u8, first: i64 = 0, second: i64 = 0, word: i32 = 0) -> int {
	return add(program, {operation = operation, file = file, first = first, second = second, word = word})
}

@(private = "file")
name_step :: proc(program: ^Store_Program, operation: Store_Operation, name: string, word: i32 = 0, second: i64 = 0) -> int {
	return add(program, {operation = operation, name = name_field(name), word = word, second = second})
}

@(private = "file")
kv_step :: proc(program: ^Store_Program, operation: Store_Operation, store: u8, first: i64 = 0, second: i64 = 0) -> int {
	return add(program, {operation = operation, store = store, first = first, second = second})
}

@(private = "file")
kv_open_step :: proc(program: ^Store_Program, store: u8, name := "main.db") -> int {
	return add(program, {operation = .Kv_Open, store = store, name = name_field(name)})
}

Store_Result :: struct {
	answer:   Call_Answer,
	outcomes: []Store_Outcome,
	output:   []u8,
	starts:   []int,
}

// store_run runs a program over the disk of a fixture in one call.
@(private = "file")
store_run :: proc(fixture: Store_Fixture, program: Store_Program, output_room := -1, outcome_room := -1) -> (result: Store_Result) {
	output := make([]u8, output_room < 0 ? program.output_bytes : output_room, context.temp_allocator)
	outcomes := make([]Store_Outcome, outcome_room < 0 ? len(program.steps) : outcome_room, context.temp_allocator)
	output_place := bytes_place(output)
	outcomes_place := rows_place(outcomes)
	result.answer = call(fixture.loaded, "call_store_run", u64(fixture.seed), word_of(rows_place(fixture.slots, len(fixture.slots))), word_of(bytes_place(fixture.data, len(fixture.data))), word_of(rows_place(program.steps[:], len(program.steps))), word_of(bytes_place(program.input[:], len(program.input))), word_of(output_place), word_of(bytes_place(fixture.arena, len(fixture.arena))), word_of(outcomes_place))
	result.outcomes = outcomes[:outcomes_place.count]
	result.output = output[:output_place.count]
	result.starts = program.output_start[:]
	return
}

// The bytes that the step at index appended to the output.
@(private = "file")
output_of :: proc(result: Store_Result, index: int, count: int) -> []u8 {
	return result.output[result.starts[index]:][:count]
}

@(private = "file")
expect_codes :: proc(t: ^testing.T, result: Store_Result, indexes: []int, code: i64, location := #caller_location) {
	for index in indexes {
		testing.expectf(t, result.outcomes[index].code == code, "step %d (%v) gives %d, not %d", index, result.outcomes[index], result.outcomes[index].code, code, loc = location)
	}
}

@(test)
store_run_refuses_bad_slots_and_bad_steps_at_its_border :: proc(t: ^testing.T) {
	loaded, ok := load_module(t)
	if !ok {
		return
	}
	defer unload_module(loaded)
	capacities := [?]i64{2048, 2048}
	empty := program_make()
	Bad_Slots :: struct {
		change:   proc(fixture: ^Store_Fixture),
		kind:     errors.Kind,
		argument: i64,
		found:    i64,
	}
	bad := [?]Bad_Slots {
		{proc(fixture: ^Store_Fixture) {fixture.slots = fixture.slots[:0]}, .Empty, 2, 0},
		{proc(fixture: ^Store_Fixture) {fixture.slots[1].capacity = 0}, .Bad_Value, 2, 2},
		{proc(fixture: ^Store_Fixture) {fixture.slots[1].capacity = -2048}, .Bad_Value, 2, 2},
		{proc(fixture: ^Store_Fixture) {fixture.data = fixture.data[:4095]}, .Out_Of_Range, 3, 2},
		{proc(fixture: ^Store_Fixture) {fixture.slots[0].capacity = max(i64)}, .Out_Of_Range, 3, 1},
		{proc(fixture: ^Store_Fixture) {fixture.slots[1].offset = max(u64)}, .Out_Of_Range, 3, 2},
		{proc(fixture: ^Store_Fixture) {fixture.slots[1].offset = 2049}, .Out_Of_Range, 3, 2},
		{proc(fixture: ^Store_Fixture) {fixture.slots[1].offset = 2047; fixture.slots[1].capacity = 2049}, .Overlap, 2, 2},
		{proc(fixture: ^Store_Fixture) {fixture.slots[0].size = 2049}, .Bad_Value, 2, 1},
		{proc(fixture: ^Store_Fixture) {fixture.slots[0].size = -1}, .Bad_Value, 2, 1},
		{proc(fixture: ^Store_Fixture) {fixture.slots[1].exists = 2}, .Bad_Value, 2, 2},
		{proc(fixture: ^Store_Fixture) {fixture.slots[0].exists = 1; fixture.slots[0].name = name_field(strings.repeat("n", 64, context.temp_allocator))}, .Too_Long, 2, 1},
	}
	for case_of, index in bad {
		fixture := store_fixture(loaded, capacities[:])
		case_of.change(&fixture)
		before := slice.clone(fixture.slots, context.temp_allocator)
		result := store_run(fixture, empty)
		testing.expectf(t, expect_refusal(t, result.answer, .Argument_Refused, case_of.kind, case_of.argument), "the slots of case %d must be refused", index)
		testing.expect_value(t, result.answer.error.found, case_of.found)
		testing.expect_value(t, result.answer.error.operation, 17)
		testing.expect(t, slice.equal(before, fixture.slots), "a refused run changes no slot")
	}
	// Data that names no memory.
	fixture := store_fixture(loaded, capacities[:])
	no_memory := new(type_of(bytes_place(fixture.data)^), context.temp_allocator)
	no_memory^ = {address = 0, count = 4096, capacity = 4096}
	outcomes: [1]Store_Outcome
	answer := call(loaded, "call_store_run", 1, word_of(rows_place(fixture.slots, 2)), word_of(no_memory), word_of(rows_place(empty.steps[:])), word_of(bytes_place(nil)), word_of(bytes_place(nil)), word_of(bytes_place(nil)), word_of(rows_place(outcomes[:])))
	expect_refusal(t, answer, .Argument_Refused, .Bad_Address, 3)

	// Steps that the border refuses: the step comes second, and the first,
	// a write, changes no byte.
	Bad_Step :: struct {
		step:     Store_Step,
		kind:     errors.Kind,
		argument: i64,
	}
	bad_steps := [?]Bad_Step {
		{{operation = Store_Operation(0)}, .Bad_Value, 4},
		{{operation = Store_Operation(26)}, .Bad_Value, 4},
		{{operation = Store_Operation(255)}, .Bad_Value, 4},
		{{operation = .Kv_Open, name_absent = 1}, .Bad_Value, 4},
		{{operation = .Vfs_Open, name_absent = 2}, .Bad_Value, 4},
		{{operation = .File_Write, second = 2}, .Out_Of_Range, 5},
		{{operation = .File_Write, second = 1, input_offset = max(u64)}, .Out_Of_Range, 5},
		{{operation = .File_Read, second = i64(max(i32)) + 1}, .Bad_Value, 4},
		{{operation = .Vfs_Randomness, second = i64(min(i32)) - 1}, .Bad_Value, 4},
	}
	for case_of in bad_steps {
		fixture = store_fixture(loaded, capacities[:])
		program := program_make()
		open(&program, 0, "main.db", SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE)
		add(&program, case_of.step)
		program.input = make([dynamic]u8, 1, context.temp_allocator)
		result := store_run(fixture, program, output_room = 1 << 20)
		testing.expectf(t, expect_refusal(t, result.answer, .Argument_Refused, case_of.kind, case_of.argument), "the step %v must be refused", case_of.step)
		testing.expect_value(t, result.answer.error.found, 2)
		testing.expect_value(t, len(result.outcomes), 0)
		testing.expect_value(t, fixture.slots[0].exists, 0)
	}
	// An output or a table of outcomes too small for the steps.
	fixture = store_fixture(loaded, capacities[:])
	program := program_make()
	open(&program, 0, "main.db", SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE)
	file_step(&program, .File_Read, 0, 0, 10)
	result := store_run(fixture, program, output_room = 9)
	expect_refusal(t, result.answer, .Budget_Or_Capacity_Exhausted, .Too_Small, 6)
	testing.expect_value(t, result.answer.error.value, 9)
	testing.expect_value(t, result.answer.error.limit, 10)
	result = store_run(fixture, program, outcome_room = 1)
	expect_refusal(t, result.answer, .Budget_Or_Capacity_Exhausted, .Too_Small, 8)
	testing.expect_value(t, fixture.slots[0].exists, 0)
	// Places that overlap where the run writes one: the slots inside the
	// data, where a write of a file would change the offset of a slot; the
	// arena over the slots; the outcomes over the arena.
	{
		fixture = store_fixture(loaded, capacities[:])
		inside := ([^]Store_Slot)(raw_data(fixture.data))[:2]
		inside[0] = {capacity = 2048}
		inside[1] = {offset = 2048, capacity = 2048}
		program = program_make()
		open(&program, 0, "main.db", SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE)
		write(&program, 0, 64, transmute([]u8)string("\xff\xff\xff\xff\xff\xff\xff\x7f"))
		data_over_slots := fixture
		data_over_slots.slots = inside
		result = store_run(data_over_slots, program)
		expect_refusal(t, result.answer, .Argument_Refused, .Overlap, 3)
		testing.expect_value(t, result.answer.error.found, 2)
		testing.expect_value(t, inside[1].offset, 2048)
		arena_over_slots := fixture
		arena_over_slots.arena = slice.reinterpret([]u8, fixture.slots)
		result = store_run(arena_over_slots, program)
		expect_refusal(t, result.answer, .Argument_Refused, .Overlap, 7)
		testing.expect_value(t, result.answer.error.found, 2)
		outcomes_over_arena := make([]Store_Outcome, 4, context.temp_allocator)
		answer = call(loaded, "call_store_run", 1, word_of(rows_place(fixture.slots, 2)), word_of(bytes_place(fixture.data, len(fixture.data))), word_of(rows_place(program.steps[:], 2)), word_of(bytes_place(program.input[:], len(program.input))), word_of(bytes_place(nil)), word_of(bytes_place(slice.reinterpret([]u8, outcomes_over_arena), 0)), word_of(rows_place(outcomes_over_arena[1:])))
		expect_refusal(t, answer, .Argument_Refused, .Overlap, 8)
		testing.expect_value(t, answer.error.found, 7)
		// Slots that hold more rows than their capacity.
		over := rows_place(fixture.slots, 2)
		over.count = 3
		answer = call(loaded, "call_store_run", 1, word_of(over), word_of(bytes_place(fixture.data, len(fixture.data))), word_of(rows_place(empty.steps[:])), word_of(bytes_place(nil)), word_of(bytes_place(nil)), word_of(bytes_place(nil)), word_of(rows_place(outcomes[:])))
		expect_refusal(t, answer, .Argument_Refused, .Bad_Address, 2)
		testing.expect_value(t, fixture.slots[0].exists, 0)
	}
	// No bound on the count of slots: nine slots of one byte past two.
	many := [?]i64{2048, 2048, 1, 1, 1, 1, 1, 1, 1}
	result = store_run(store_fixture(loaded, many[:]), empty)
	expect_success(t, result.answer)
	testing.expect_value(t, result.answer.value, 0)
}

@(test)
vfs_refuses_bad_opens_and_keeps_slots :: proc(t: ^testing.T) {
	loaded, ok := load_module(t)
	if !ok {
		return
	}
	defer unload_module(loaded)
	slots := [?]i64{32768, 16384, 16384}
	fixture := store_fixture(loaded, slots[:])
	program := program_make()
	Open_Case :: struct {
		name:  string,
		flags: i32,
	}
	refused_cases := [?]Open_Case {
		{"main.db", SQLITE_OPEN_READWRITE},
		{"main.db", 0},
		{"main.db", SQLITE_OPEN_READONLY | SQLITE_OPEN_READWRITE},
		{"main.db", SQLITE_OPEN_READONLY | SQLITE_OPEN_CREATE},
		{"", SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE},
		{strings.repeat("n", 64, context.temp_allocator), SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE},
	}
	refused := make([dynamic]int, context.temp_allocator)
	for open_case in refused_cases {
		append(&refused, open(&program, 0, open_case.name, open_case.flags))
	}
	append(&refused, open_temporary(&program, 0, SQLITE_OPEN_READONLY))
	// A step on a file that the run did not open does nothing.
	not_open := file_step(&program, .File_Size, 0)
	longest := open(&program, 1, strings.repeat("n", 63, context.temp_allocator), SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE)
	already_open := open(&program, 1, "other", SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE)
	main_file := open(&program, 2, "main.db", SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_MAIN_DB)
	exclusive := open(&program, 3, "main.db", SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_EXCLUSIVE)
	third := open(&program, 4, "third", SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE)
	// Each slot is taken: a fourth name finds no room.
	fourth := open(&program, 5, "fourth", SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE)
	// The first file took the first slot: the largest.
	data := make([]u8, 32768, context.temp_allocator)
	whole := write(&program, 1, 0, data)
	too_much := write_amount(&program, 2, 0, 16385)
	closes := [?]int{file_step(&program, .File_Close, 1), file_step(&program, .File_Close, 2), file_step(&program, .File_Close, 4)}
	// A closed file still exists and keeps its slot until it is deleted.
	still_full := open(&program, 5, "fourth", SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE)
	deleted := name_step(&program, .Vfs_Delete, "third")
	// A temporary file has a name of its own and goes at its close.
	temporary := open_temporary(&program, 6, SQLITE_OPEN_READWRITE)
	temporary_write := write(&program, 6, 0, transmute([]u8)string("x"))
	exists_open := name_step(&program, .Vfs_Access, "modus-temporary-0")
	temporary_close := file_step(&program, .File_Close, 6)
	exists_closed := name_step(&program, .Vfs_Access, "modus-temporary-0")

	result := store_run(fixture, program)
	if !expect_success(t, result.answer) {
		return
	}
	for index in refused {
		testing.expectf(t, result.outcomes[index].code == SQLITE_CANTOPEN, "the open of step %d gives %d", index, result.outcomes[index].code)
		// A failed open leaves no methods, so SQLite calls no xClose.
		testing.expect_value(t, result.outcomes[index].value, 0)
	}
	testing.expect_value(t, result.outcomes[not_open].handle_problem, Handle_Problem.Not_Open)
	testing.expect_value(t, result.outcomes[longest], Store_Outcome{code = SQLITE_OK, value = 1})
	testing.expect_value(t, result.outcomes[already_open].handle_problem, Handle_Problem.Already_Open)
	testing.expect_value(t, result.outcomes[main_file].code, SQLITE_OK)
	testing.expect_value(t, result.outcomes[exclusive].code, SQLITE_CANTOPEN)
	testing.expect_value(t, result.outcomes[third].code, SQLITE_OK)
	testing.expect_value(t, result.outcomes[fourth].code, SQLITE_CANTOPEN)
	testing.expect_value(t, result.outcomes[whole].code, SQLITE_OK)
	testing.expect_value(t, result.outcomes[too_much].code, SQLITE_FULL)
	expect_codes(t, result, closes[:], SQLITE_OK)
	testing.expect_value(t, result.outcomes[still_full].code, SQLITE_CANTOPEN)
	testing.expect_value(t, result.outcomes[deleted].code, SQLITE_OK)
	testing.expect_value(t, result.outcomes[temporary].code, SQLITE_OK)
	testing.expect_value(t, result.outcomes[temporary_write].code, SQLITE_OK)
	testing.expect_value(t, result.outcomes[exists_open].value, 1)
	testing.expect_value(t, result.outcomes[temporary_close].code, SQLITE_OK)
	testing.expect_value(t, result.outcomes[exists_closed].value, 0)
	// The slots keep the files after the run, and no file stays open.
	testing.expect_value(t, string(cstring(raw_data(fixture.slots[0].name[:]))), strings.repeat("n", 63, context.temp_allocator))
	testing.expect_value(t, fixture.slots[0].size, 32768)
	testing.expect_value(t, string(cstring(raw_data(fixture.slots[1].name[:]))), "main.db")
	testing.expect_value(t, fixture.slots[2].exists, 0)
	// A new run sees the files of the last one.
	again := program_make()
	size := file_step(&again, .File_Size, 0)
	reopened := open(&again, 0, strings.repeat("n", 63, context.temp_allocator), SQLITE_OPEN_READWRITE)
	reopened_size := file_step(&again, .File_Size, 0)
	result = store_run(fixture, again)
	expect_success(t, result.answer)
	testing.expect_value(t, result.outcomes[size].handle_problem, Handle_Problem.Not_Open)
	testing.expect_value(t, result.outcomes[reopened].code, SQLITE_OK)
	testing.expect_value(t, result.outcomes[reopened_size].value, 32768)
}

@(test)
vfs_reads_writes_and_truncates_within_the_slot :: proc(t: ^testing.T) {
	loaded, ok := load_module(t)
	if !ok {
		return
	}
	defer unload_module(loaded)
	slots := [?]i64{4096, 4096}
	fixture := store_fixture(loaded, slots[:])
	program := program_make()
	opened := open(&program, 0, "main.db", SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE)
	empty_size := file_step(&program, .File_Size, 0)
	pattern := make([]u8, 100, context.temp_allocator)
	for &byte, index in pattern {
		byte = u8(index + 1)
	}
	write(&program, 0, 0, pattern)
	read_all := file_step(&program, .File_Read, 0, 0, 100)
	// A read past the end gives zeros and SQLITE_IOERR_SHORT_READ.
	read_end := file_step(&program, .File_Read, 0, 95, 10)
	read_past := file_step(&program, .File_Read, 0, 5000, 50)
	// A write after the end leaves a hole that reads as zeros.
	write(&program, 0, 1000, pattern[:10])
	hole_size := file_step(&program, .File_Size, 0)
	read_hole := file_step(&program, .File_Read, 0, 100, 200)
	// The edges of the capacity: up to it, and one byte past it.
	to_capacity := write(&program, 0, 4086, pattern[:10])
	past_capacity := write(&program, 0, 4086, pattern[:11])
	full := [?]int{past_capacity, write(&program, 0, 4096, pattern[:1]), write(&program, 0, max(i64), pattern[:1])}
	bad_writes := [?]int{write(&program, 0, -1, pattern[:1]), write_amount(&program, 0, 0, -1)}
	bad_reads := [?]int{file_step(&program, .File_Read, 0, 0, -1), file_step(&program, .File_Read, 0, -1, 1)}
	full_size := file_step(&program, .File_Size, 0)
	// A truncate that shrinks, then grows: the old bytes read as zeros.
	shrink := file_step(&program, .File_Truncate, 0, 50)
	shrunk_size := file_step(&program, .File_Size, 0)
	file_step(&program, .File_Truncate, 0, 200)
	read_grown := file_step(&program, .File_Read, 0, 0, 200)
	truncate_full := file_step(&program, .File_Truncate, 0, 4097)
	truncate_negative := file_step(&program, .File_Truncate, 0, -1)
	truncated_size := file_step(&program, .File_Size, 0)
	// A file opened to read refuses each change.
	reader := open(&program, 1, "main.db", SQLITE_OPEN_READONLY)
	reader_write := write(&program, 1, 0, pattern[:1])
	reader_truncate := file_step(&program, .File_Truncate, 1, 0)
	reader_size := file_step(&program, .File_Size, 1)
	closes := [?]int{file_step(&program, .File_Close, 1), file_step(&program, .File_Close, 0)}

	result := store_run(fixture, program)
	if !expect_success(t, result.answer) {
		return
	}
	o := result.outcomes
	testing.expect_value(t, o[opened].code, SQLITE_OK)
	testing.expect_value(t, o[empty_size].value, 0)
	testing.expect_value(t, o[read_all].code, SQLITE_OK)
	testing.expect(t, slice.equal(output_of(result, read_all, 100), pattern))
	testing.expect_value(t, o[read_end].code, SQLITE_IOERR_SHORT_READ)
	testing.expect(t, slice.equal(output_of(result, read_end, 5), pattern[95:]))
	testing.expect(t, slice.all_of(output_of(result, read_end, 10)[5:], 0))
	testing.expect_value(t, o[read_past].code, SQLITE_IOERR_SHORT_READ)
	testing.expect(t, slice.all_of(output_of(result, read_past, 50), 0))
	testing.expect_value(t, o[hole_size].value, 1010)
	testing.expect_value(t, o[read_hole].code, SQLITE_OK)
	testing.expect(t, slice.all_of(output_of(result, read_hole, 200), 0))
	testing.expect_value(t, o[to_capacity].code, SQLITE_OK)
	expect_codes(t, result, full[:], SQLITE_FULL)
	expect_codes(t, result, bad_writes[:], SQLITE_IOERR_WRITE)
	expect_codes(t, result, bad_reads[:], SQLITE_IOERR_READ)
	testing.expect_value(t, o[full_size].value, 4096)
	testing.expect_value(t, o[shrink].code, SQLITE_OK)
	testing.expect_value(t, o[shrunk_size].value, 50)
	testing.expect_value(t, o[read_grown].code, SQLITE_OK)
	testing.expect(t, slice.equal(output_of(result, read_grown, 50), pattern[:50]))
	testing.expect(t, slice.all_of(output_of(result, read_grown, 200)[50:], 0))
	testing.expect_value(t, o[truncate_full].code, SQLITE_FULL)
	testing.expect_value(t, o[truncate_negative].code, SQLITE_IOERR_TRUNCATE)
	testing.expect_value(t, o[truncated_size].value, 200)
	testing.expect_value(t, o[reader].code, SQLITE_OK)
	testing.expect_value(t, o[reader_write].code, SQLITE_IOERR_WRITE)
	testing.expect_value(t, o[reader_truncate].code, SQLITE_IOERR_TRUNCATE)
	testing.expect_value(t, o[reader_size].value, 200)
	expect_codes(t, result, closes[:], SQLITE_OK)
	// The neighbour slot is untouched by each write of the first.
	testing.expect(t, slice.all_of(fixture.data[4096:], 0))
	testing.expect_value(t, len(result.output), program.output_bytes)
}

@(test)
vfs_locks_as_sqlite_describes_them :: proc(t: ^testing.T) {
	loaded, ok := load_module(t)
	if !ok {
		return
	}
	defer unload_module(loaded)
	slots := [?]i64{4096}
	fixture := store_fixture(loaded, slots[:])
	program := program_make()
	flags := i32(SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE)
	A, B, C :: u8(0), u8(1), u8(2)
	open(&program, A, "main.db", flags)
	open(&program, B, "main.db", flags)
	open(&program, C, "main.db", flags)
	Expected :: struct {
		index: int,
		code:  i64,
		value: i64,
	}
	checks := make([dynamic]Expected, context.temp_allocator)
	lock :: proc(program: ^Store_Program, checks: ^[dynamic]Expected, file: u8, level: Lock_Level, code: i64) {
		append(checks, Expected{file_step(program, .File_Lock, file, word = i32(level)), code, 0})
	}
	unlock :: proc(program: ^Store_Program, checks: ^[dynamic]Expected, file: u8, level: Lock_Level, code: i64) {
		append(checks, Expected{file_step(program, .File_Unlock, file, word = i32(level)), code, 0})
	}
	reserved :: proc(program: ^Store_Program, checks: ^[dynamic]Expected, file: u8, value: i64) {
		append(checks, Expected{file_step(program, .File_Reserved, file), SQLITE_OK, value})
	}
	// RESERVED and EXCLUSIVE need SHARED first; PENDING is never asked.
	lock(&program, &checks, A, .Reserved, SQLITE_IOERR_LOCK)
	lock(&program, &checks, A, .Exclusive, SQLITE_IOERR_LOCK)
	lock(&program, &checks, A, .Pending, SQLITE_IOERR_LOCK)
	// A word that names no level is refused.
	for word in ([?]i32{5, -1, max(i32)}) {
		append(&checks, Expected{file_step(&program, .File_Lock, A, word = word), SQLITE_IOERR_LOCK, 0})
		append(&checks, Expected{file_step(&program, .File_Unlock, A, word = word), SQLITE_IOERR_UNLOCK, 0})
	}
	lock(&program, &checks, A, .Shared, SQLITE_OK)
	lock(&program, &checks, B, .Shared, SQLITE_OK)
	reserved(&program, &checks, B, 0)
	lock(&program, &checks, A, .Reserved, SQLITE_OK)
	reserved(&program, &checks, B, 1)
	lock(&program, &checks, B, .Reserved, SQLITE_BUSY)
	// A writer waits for the readers: PENDING keeps new readers out.
	lock(&program, &checks, A, .Exclusive, SQLITE_BUSY)
	lock(&program, &checks, C, .Shared, SQLITE_BUSY)
	unlock(&program, &checks, B, .None, SQLITE_OK)
	lock(&program, &checks, A, .Exclusive, SQLITE_OK)
	lock(&program, &checks, C, .Shared, SQLITE_BUSY)
	// An unlock goes to SHARED or NONE only.
	unlock(&program, &checks, A, .Reserved, SQLITE_IOERR_UNLOCK)
	unlock(&program, &checks, A, .Exclusive, SQLITE_IOERR_UNLOCK)
	unlock(&program, &checks, A, .Shared, SQLITE_OK)
	reserved(&program, &checks, C, 0)
	lock(&program, &checks, C, .Shared, SQLITE_OK)
	lock(&program, &checks, C, .Reserved, SQLITE_OK)
	// A close releases each lock of the file.
	append(&checks, Expected{file_step(&program, .File_Close, C), SQLITE_OK, 0})
	reserved(&program, &checks, A, 0)
	lock(&program, &checks, A, .Reserved, SQLITE_OK)
	lock(&program, &checks, A, .Exclusive, SQLITE_OK)
	// A run that ends with a lock held leaves no lock for the next run.
	result := store_run(fixture, program)
	if !expect_success(t, result.answer) {
		return
	}
	for check in checks {
		outcome := result.outcomes[check.index]
		testing.expectf(t, outcome.code == check.code && outcome.value == check.value && outcome.handle_problem == .None, "step %d (%v of file %d, word %d) gives %v, not %d %d", check.index, program.steps[check.index].operation, program.steps[check.index].file, program.steps[check.index].word, outcome, check.code, check.value)
	}
	testing.expect_value(t, fixture.slots[0].writer, 1)
	next := program_make()
	open(&next, A, "main.db", flags)
	next_reserved := file_step(&next, .File_Reserved, A)
	next_shared := file_step(&next, .File_Lock, A, word = i32(Lock_Level.Shared))
	next_exclusive := file_step(&next, .File_Lock, A, word = i32(Lock_Level.Exclusive))
	result = store_run(fixture, next)
	expect_success(t, result.answer)
	testing.expect_value(t, result.outcomes[next_reserved].value, 0)
	testing.expect_value(t, result.outcomes[next_shared].code, SQLITE_OK)
	testing.expect_value(t, result.outcomes[next_exclusive].code, SQLITE_OK)
}

@(test)
vfs_names_access_randomness_and_time :: proc(t: ^testing.T) {
	loaded, ok := load_module(t)
	if !ok {
		return
	}
	defer unload_module(loaded)
	slots := [?]i64{4096, 4096}
	fixture := store_fixture(loaded, slots[:], 42)
	program := program_make()
	open(&program, 0, "main.db", SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE)
	// An empty file exists for READWRITE, not for EXISTS: no hot journal.
	empty_exists := name_step(&program, .Vfs_Access, "main.db", 0)
	empty_read_write := name_step(&program, .Vfs_Access, "main.db", 1)
	bad_access := [?]int{name_step(&program, .Vfs_Access, "main.db", 3), name_step(&program, .Vfs_Access, "main.db", -1), add(&program, {operation = .Vfs_Access, name_absent = 1})}
	write(&program, 0, 0, transmute([]u8)string("x"))
	written_exists := name_step(&program, .Vfs_Access, "main.db", 0)
	other_read := name_step(&program, .Vfs_Access, "other", 2)
	// A file that is open is not deleted; a name that names nothing is refused.
	delete_open := name_step(&program, .Vfs_Delete, "main.db")
	delete_other := name_step(&program, .Vfs_Delete, "other")
	delete_absent := add(&program, {operation = .Vfs_Delete, name_absent = 1})
	file_step(&program, .File_Close, 0)
	delete_closed := name_step(&program, .Vfs_Delete, "main.db")
	deleted_exists := name_step(&program, .Vfs_Access, "main.db", 1)
	// A full path is the name itself, and the room for it is checked.
	path := name_step(&program, .Vfs_Full_Pathname, "main.db", second = 8)
	short_paths := [?]int{name_step(&program, .Vfs_Full_Pathname, "main.db", second = 7), name_step(&program, .Vfs_Full_Pathname, "main.db", second = 0), name_step(&program, .Vfs_Full_Pathname, strings.repeat("p", 64, context.temp_allocator), second = 128), add(&program, {operation = .Vfs_Full_Pathname, name_absent = 1, second = 8})}
	// The bytes of randomness come from the seed: one seed, one sequence.
	random := add(&program, {operation = .Vfs_Randomness, second = 64})
	no_random := [?]int{add(&program, {operation = .Vfs_Randomness, second = 0}), add(&program, {operation = .Vfs_Randomness, second = -5})}
	// A program reads no clock: its time is the start of the epoch.
	time := add(&program, {operation = .Vfs_Current_Time})

	result := store_run(fixture, program)
	if !expect_success(t, result.answer) {
		return
	}
	o := result.outcomes
	testing.expect_value(t, o[empty_exists], Store_Outcome{code = SQLITE_OK, value = 0})
	testing.expect_value(t, o[empty_read_write], Store_Outcome{code = SQLITE_OK, value = 1})
	expect_codes(t, result, bad_access[:], SQLITE_IOERR_ACCESS)
	testing.expect_value(t, o[written_exists].value, 1)
	testing.expect_value(t, o[other_read], Store_Outcome{code = SQLITE_OK, value = 0})
	testing.expect_value(t, o[delete_open].code, SQLITE_IOERR_DELETE)
	testing.expect_value(t, o[delete_other].code, SQLITE_IOERR_DELETE_NOENT)
	testing.expect_value(t, o[delete_absent].code, SQLITE_IOERR_DELETE)
	testing.expect_value(t, o[delete_closed].code, SQLITE_OK)
	testing.expect_value(t, o[deleted_exists].value, 0)
	testing.expect_value(t, o[path], Store_Outcome{code = SQLITE_OK, value = 7})
	testing.expect_value(t, string(output_of(result, path, 8)), "main.db\x00")
	expect_codes(t, result, short_paths[:], SQLITE_CANTOPEN)
	testing.expect_value(t, o[random].code, 64)
	first := slice.clone(output_of(result, random, 64), context.temp_allocator)
	for index in no_random {
		testing.expect_value(t, o[index].code, 0)
	}
	testing.expect_value(t, o[time].value, 210866760000000)
	// Each step takes the count of its bytes, whatever its result: the bytes
	// that it did not write are zero.
	testing.expect_value(t, len(result.output), program.output_bytes)
	testing.expect(t, slice.all_of(output_of(result, short_paths[3], 8), 0))
	random_only := program_make()
	again := add(&random_only, {operation = .Vfs_Randomness, second = 64})
	same_seed := store_run(store_fixture(loaded, slots[:], 42), random_only)
	testing.expect(t, slice.equal(output_of(same_seed, again, 64), first))
	other_seed := store_run(store_fixture(loaded, slots[:], 43), random_only)
	testing.expect(t, !slice.equal(output_of(other_seed, again, 64), first))
}

@(private = "file")
reference_sum :: proc(reference: map[i64]i64, low, high: i64) -> (sum: i64, count: i64) {
	for key, value in reference {
		if key >= low && key <= high {
			sum = i64(u64(sum) + u64(value))
			count += 1
		}
	}
	return
}

@(test)
kv_store_keeps_records_through_commits_and_rollbacks :: proc(t: ^testing.T) {
	loaded, ok := load_module(t)
	if !ok {
		return
	}
	defer unload_module(loaded)
	slots := [?]i64{256 * 1024, 128 * 1024}
	fixture := store_fixture(loaded, slots[:])
	program := program_make()
	Expected :: struct {
		index:  int,
		status: Kv_Status,
		value:  i64,
		second: i64,
	}
	checks := make([dynamic]Expected, context.temp_allocator)
	expect :: proc(checks: ^[dynamic]Expected, index: int, status: Kv_Status, value: i64 = 0, second: i64 = 0) {
		append(checks, Expected{index, status, value, second})
	}
	expect(&checks, kv_open_step(&program, 0), .Ok)
	reference := make(map[i64]i64, context.temp_allocator)
	generator := Generator{0x5eed_0007}
	// Puts outside a transaction are refused.
	expect(&checks, kv_step(&program, .Kv_Put, 0, 1, 1), .Misuse)
	expect(&checks, kv_step(&program, .Kv_Commit, 0, -1), .Misuse)
	expect(&checks, kv_step(&program, .Kv_Rollback, 0), .Misuse)
	for round in 0 ..< 6 {
		expect(&checks, kv_step(&program, .Kv_Begin, 0), .Ok)
		expect(&checks, kv_step(&program, .Kv_Begin, 0), .Misuse)
		pending := make(map[i64]i64, context.temp_allocator)
		for _ in 0 ..< 600 {
			key := i64(next_below(&generator, 5000)) - 2500
			if round == 0 && len(pending) == 0 {
				key = min(i64)
			}
			value := i64(next_word(&generator))
			expect(&checks, kv_step(&program, .Kv_Put, 0, key, value), .Ok)
			pending[key] = value
		}
		if round % 3 == 2 {
			expect(&checks, kv_step(&program, .Kv_Rollback, 0), .Ok)
		} else {
			expect(&checks, kv_step(&program, .Kv_Commit, 0, -1), .Ok)
			for key, value in pending {
				reference[key] = value
			}
		}
		expect(&checks, kv_step(&program, .Kv_Check, 0), .Ok, i64(len(reference)))
	}
	for key, value in reference {
		expect(&checks, kv_step(&program, .Kv_Get, 0, key), .Ok, value)
	}
	expect(&checks, kv_step(&program, .Kv_Get, 0, 999_999), .Not_Found)
	for range in ([?][2]i64{{-2500, 2500}, {0, 0}, {-100, 100}, {min(i64), max(i64)}, {2400, 9999}}) {
		sum, count := reference_sum(reference, range[0], range[1])
		expect(&checks, kv_step(&program, .Kv_Sum, 0, range[0], range[1]), .Ok, sum, count)
	}
	expect(&checks, kv_step(&program, .Kv_Sum, 0, 5, 4), .Misuse)
	// The journal is gone after each commit and each rollback.
	journal := name_step(&program, .Vfs_Access, "main.db-journal", 0)
	expect(&checks, kv_step(&program, .Kv_Close, 0), .Ok)
	heap := add(&program, {operation = .Heap_Report})
	// A store that the run did not open does nothing.
	not_open := kv_step(&program, .Kv_Begin, 0)

	result := store_run(fixture, program)
	if !expect_success(t, result.answer) {
		return
	}
	for check in checks {
		outcome := result.outcomes[check.index]
		testing.expectf(t, Kv_Status(outcome.code) == check.status && outcome.value == check.value && outcome.second == check.second, "step %d (%v) gives %v, not %v", check.index, program.steps[check.index].operation, outcome, check)
	}
	testing.expect_value(t, result.outcomes[journal].value, 0)
	testing.expect_value(t, result.outcomes[heap].value, 0)
	testing.expect_value(t, Heap_Fault(result.outcomes[heap].second), Heap_Fault.None)
	testing.expect_value(t, result.outcomes[not_open].handle_problem, Handle_Problem.Not_Open)

	// The records stay in the store: a new run reads them back.
	again := program_make()
	reopened := kv_open_step(&again, 0)
	records := kv_step(&again, .Kv_Check, 0)
	whole := kv_step(&again, .Kv_Sum, 0, min(i64), max(i64))
	closed := kv_step(&again, .Kv_Close, 0)
	result = store_run(fixture, again)
	expect_success(t, result.answer)
	expected_sum, expected_count := reference_sum(reference, min(i64), max(i64))
	testing.expect_value(t, Kv_Status(result.outcomes[reopened].code), Kv_Status.Ok)
	testing.expect_value(t, result.outcomes[records].value, i64(len(reference)))
	testing.expect_value(t, result.outcomes[whole], Store_Outcome{code = 0, value = expected_sum, second = expected_count})
	testing.expect_value(t, Kv_Status(result.outcomes[closed].code), Kv_Status.Ok)
	fmt.printfln("c_programs: key-value store of %d records in %d bytes of database", len(reference), fixture.slots[0].size)
}

@(test)
kv_store_plays_back_the_journal_of_a_stopped_commit :: proc(t: ^testing.T) {
	loaded, ok := load_module(t)
	if !ok {
		return
	}
	defer unload_module(loaded)
	slots := [?]i64{256 * 1024, 128 * 1024}
	for limit in ([?]i64{0, 1, 3, 10, 40}) {
		fixture := store_fixture(loaded, slots[:])
		first := program_make()
		kv_open_step(&first, 0)
		kv_step(&first, .Kv_Begin, 0)
		for key in i64(0) ..< 1000 {
			kv_step(&first, .Kv_Put, 0, key, key * 3)
		}
		committed := kv_step(&first, .Kv_Commit, 0, -1)
		kv_step(&first, .Kv_Close, 0)
		result := store_run(fixture, first)
		expect_success(t, result.answer)
		testing.expect_value(t, Kv_Status(result.outcomes[committed].code), Kv_Status.Ok)
		before := slice.clone(fixture.data[:256 * 1024], context.temp_allocator)

		// A second transaction changes most pages, then the machine stops in
		// the middle of its commit.
		second := program_make()
		kv_open_step(&second, 0)
		kv_step(&second, .Kv_Begin, 0)
		for key in i64(0) ..< 3000 {
			kv_step(&second, .Kv_Put, 0, key * 7 % 3001, -key)
		}
		stopped := kv_step(&second, .Kv_Commit, 0, limit)
		kv_step(&second, .Kv_Abandon, 0)
		hot := name_step(&second, .Vfs_Access, "main.db-journal", 0)
		result = store_run(fixture, second)
		expect_success(t, result.answer)
		testing.expect_value(t, Kv_Status(result.outcomes[stopped].code), Kv_Status.Interrupted)
		testing.expect_value(t, result.outcomes[hot].value, 1)

		// The next run finds the hot journal and puts the old pages back.
		third := program_make()
		recovered := kv_open_step(&third, 0)
		records := kv_step(&third, .Kv_Check, 0)
		sum := kv_step(&third, .Kv_Sum, 0, 0, 999)
		gone := name_step(&third, .Vfs_Access, "main.db-journal", 0)
		closed := kv_step(&third, .Kv_Close, 0)
		heap := add(&third, {operation = .Heap_Report})
		result = store_run(fixture, third)
		expect_success(t, result.answer)
		testing.expectf(t, Kv_Status(result.outcomes[recovered].code) == .Ok, "the open after a commit stopped after %d pages gives %v", limit, Kv_Status(result.outcomes[recovered].code))
		testing.expect_value(t, result.outcomes[records], Store_Outcome{code = 0, value = 1000})
		testing.expect_value(t, result.outcomes[sum], Store_Outcome{code = 0, value = 3 * 999 * 1000 / 2, second = 1000})
		testing.expect_value(t, result.outcomes[gone].value, 0)
		testing.expect_value(t, Kv_Status(result.outcomes[closed].code), Kv_Status.Ok)
		testing.expect_value(t, result.outcomes[heap].value, 0)
		testing.expectf(t, slice.equal(fixture.data[:len(before)], before), "after a stop after %d pages, the database holds the bytes of the last commit", limit)
	}
}

@(test)
kv_store_refuses_a_second_writer_a_full_store_and_a_damaged_file :: proc(t: ^testing.T) {
	loaded, ok := load_module(t)
	if !ok {
		return
	}
	defer unload_module(loaded)
	slots := [?]i64{8 * 512, 64 * 1024}
	fixture := store_fixture(loaded, slots[:])
	FIRST, SECOND :: u8(0), u8(1)
	program := program_make()
	Expected :: struct {
		index:  int,
		status: Kv_Status,
	}
	checks := make([dynamic]Expected, context.temp_allocator)
	append(&checks, Expected{kv_open_step(&program, FIRST), .Ok}, Expected{kv_open_step(&program, SECOND), .Ok})
	append(&checks, Expected{kv_open_step(&program, SECOND), .Ok})
	already := len(program.steps) - 1
	append(&checks, Expected{kv_step(&program, .Kv_Begin, FIRST), .Ok})
	// One writer at a time: the second waits for the first.
	append(&checks, Expected{kv_step(&program, .Kv_Begin, SECOND), .Busy})
	for key in i64(0) ..< 400 {
		kv_step(&program, .Kv_Put, FIRST, key, key)
	}
	// The commit waits for the reader of the second store to leave.
	append(&checks, Expected{kv_step(&program, .Kv_Commit, FIRST, -1), .Busy})
	append(&checks, Expected{kv_step(&program, .Kv_Close, SECOND), .Ok})
	// The database slot holds 8 pages: the commit of more is refused, and the
	// rollback keeps the records of before.
	append(&checks, Expected{kv_step(&program, .Kv_Commit, FIRST, -1), .Full})
	append(&checks, Expected{kv_step(&program, .Kv_Rollback, FIRST), .Ok})
	no_records := kv_step(&program, .Kv_Check, FIRST)
	append(&checks, Expected{kv_step(&program, .Kv_Close, FIRST), .Ok})
	append(&checks, Expected{kv_open_step(&program, SECOND), .Ok})
	append(&checks, Expected{kv_step(&program, .Kv_Begin, SECOND), .Ok})
	append(&checks, Expected{kv_step(&program, .Kv_Put, SECOND, 5, 50), .Ok})
	append(&checks, Expected{kv_step(&program, .Kv_Commit, SECOND, -1), .Ok})
	append(&checks, Expected{kv_step(&program, .Kv_Close, SECOND), .Ok})
	result := store_run(fixture, program)
	if !expect_success(t, result.answer) {
		return
	}
	for check in checks {
		if check.index == already {
			testing.expect_value(t, result.outcomes[check.index].handle_problem, Handle_Problem.Already_Open)
			continue
		}
		testing.expectf(t, Kv_Status(result.outcomes[check.index].code) == check.status, "step %d (%v) gives %v, not %v", check.index, program.steps[check.index].operation, Kv_Status(result.outcomes[check.index].code), check.status)
	}
	testing.expect_value(t, result.outcomes[no_records], Store_Outcome{code = 0, value = 0})

	// A damaged magic, a size that is no count of pages, and a root past the
	// end: each open is refused, and its memory comes back.
	open_and_report :: proc(fixture: Store_Fixture, name := "main.db") -> (status: Kv_Status, live_bytes: i64) {
		program := program_make()
		opened := kv_open_step(&program, 0, name)
		heap := add(&program, {operation = .Heap_Report})
		result := store_run(fixture, program)
		return Kv_Status(result.outcomes[opened].code), result.outcomes[heap].value
	}
	header := fixture.data[:512]
	saved := slice.clone(header, context.temp_allocator)
	header[0] ~= 0xff
	status, live := open_and_report(fixture)
	testing.expect_value(t, status, Kv_Status.Corrupt)
	testing.expect_value(t, live, 0)
	copy(header, saved)
	header[8] = 0xff
	status, live = open_and_report(fixture)
	testing.expect_value(t, status, Kv_Status.Corrupt)
	testing.expect_value(t, live, 0)
	copy(header, saved)
	fixture.slots[0].size -= 1
	status, live = open_and_report(fixture)
	testing.expect_value(t, status, Kv_Status.Corrupt)
	testing.expect_value(t, live, 0)
	fixture.slots[0].size += 1
	// A leaf whose keys lose their order is found by the check.
	add_nine := program_make()
	kv_open_step(&add_nine, 0)
	kv_step(&add_nine, .Kv_Begin, 0)
	kv_step(&add_nine, .Kv_Put, 0, 9, 90)
	nine := kv_step(&add_nine, .Kv_Commit, 0, -1)
	kv_step(&add_nine, .Kv_Close, 0)
	result = store_run(fixture, add_nine)
	testing.expect_value(t, Kv_Status(result.outcomes[nine].code), Kv_Status.Ok)
	leaf := fixture.data[512:1024]
	// Keys 5 and 9: change the first key to 10, after 9.
	leaf[8] = 10
	check_program := program_make()
	opened := kv_open_step(&check_program, 0)
	checked := kv_step(&check_program, .Kv_Check, 0)
	closed := kv_step(&check_program, .Kv_Close, 0)
	result = store_run(fixture, check_program)
	testing.expect_value(t, Kv_Status(result.outcomes[opened].code), Kv_Status.Ok)
	testing.expect_value(t, Kv_Status(result.outcomes[checked].code), Kv_Status.Corrupt)
	testing.expect_value(t, Kv_Status(result.outcomes[closed].code), Kv_Status.Ok)
	// Names that the store refuses.
	status, live = open_and_report(fixture, "")
	testing.expect_value(t, status, Kv_Status.Misuse)
	status, live = open_and_report(fixture, strings.repeat("n", 56, context.temp_allocator))
	testing.expect_value(t, status, Kv_Status.Misuse)
	testing.expect_value(t, live, 0)
	// An arena that holds no heap: the store cannot be paid.
	no_arena := fixture
	no_arena.arena = nil
	status, _ = open_and_report(no_arena)
	testing.expect_value(t, status, Kv_Status.No_Memory)
}

@(test)
store_run_takes_the_last_handles_and_appends_after_the_rows_in_use :: proc(t: ^testing.T) {
	loaded, ok := load_module(t)
	if !ok {
		return
	}
	defer unload_module(loaded)
	slots := [?]i64{64 * 1024, 64 * 1024, 64 * 1024}
	fixture := store_fixture(loaded, slots[:])
	program := program_make()
	// The handles are one byte: 255 is the last of each kind.
	opened := open(&program, 255, "plain", SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE)
	written := write(&program, 255, 0, transmute([]u8)string("last"))
	size := file_step(&program, .File_Size, 255)
	closed := file_step(&program, .File_Close, 255)
	store_opened := kv_open_step(&program, 255)
	kv_step(&program, .Kv_Begin, 255)
	kv_step(&program, .Kv_Put, 255, 1, 2)
	committed := kv_step(&program, .Kv_Commit, 255, -1)
	got := kv_step(&program, .Kv_Get, 255, 1)
	store_closed := kv_step(&program, .Kv_Close, 255)
	// The outcomes go after the two rows that the place holds already.
	outcomes := make([]Store_Outcome, 2 + len(program.steps), context.temp_allocator)
	outcomes[0] = {code = 77}
	outcomes[1] = {code = 78}
	place := rows_place(outcomes, 2)
	answer := call(loaded, "call_store_run", 1, word_of(rows_place(fixture.slots, 3)), word_of(bytes_place(fixture.data, len(fixture.data))), word_of(rows_place(program.steps[:], len(program.steps))), word_of(bytes_place(program.input[:], len(program.input))), word_of(bytes_place(nil)), word_of(bytes_place(fixture.arena, len(fixture.arena))), word_of(place))
	if !expect_success(t, answer) {
		return
	}
	testing.expect_value(t, place.count, u64(len(outcomes)))
	testing.expect_value(t, outcomes[0].code, 77)
	testing.expect_value(t, outcomes[1].code, 78)
	o := outcomes[2:]
	testing.expect_value(t, o[opened], Store_Outcome{code = SQLITE_OK, value = 1})
	testing.expect_value(t, o[written].code, SQLITE_OK)
	testing.expect_value(t, o[size].value, 4)
	testing.expect_value(t, o[closed].code, SQLITE_OK)
	testing.expect_value(t, Kv_Status(o[store_opened].code), Kv_Status.Ok)
	testing.expect_value(t, Kv_Status(o[committed].code), Kv_Status.Ok)
	testing.expect_value(t, o[got].value, 2)
	testing.expect_value(t, Kv_Status(o[store_closed].code), Kv_Status.Ok)
	// A table of outcomes with no room for the steps after its rows is refused.
	full := rows_place(outcomes, len(outcomes) - 1)
	answer = call(loaded, "call_store_run", 1, word_of(rows_place(fixture.slots, 3)), word_of(bytes_place(fixture.data, len(fixture.data))), word_of(rows_place(program.steps[:], len(program.steps))), word_of(bytes_place(program.input[:], len(program.input))), word_of(bytes_place(nil)), word_of(bytes_place(fixture.arena, len(fixture.arena))), word_of(full))
	expect_refusal(t, answer, .Budget_Or_Capacity_Exhausted, .Too_Small, 8)
	testing.expect_value(t, full.count, u64(len(outcomes) - 1))
}

// The test where a second thread changes the slots while a run reads and
// writes the files: opt-in, since it measures nothing but runs for a while
// (odin test -define:C_PROGRAMS_MUTATION_TEST=true).
C_PROGRAMS_MUTATION_TEST :: #config(C_PROGRAMS_MUTATION_TEST, false)

@(test)
store_run_survives_slots_that_change_during_the_run :: proc(t: ^testing.T) {
	when !C_PROGRAMS_MUTATION_TEST {
		return
	}
	loaded, ok := load_module(t)
	if !ok {
		return
	}
	defer unload_module(loaded)
	slots := [?]i64{4096, 4096}
	fixture := store_fixture(loaded, slots[:])
	program := program_make()
	open(&program, 0, "main.db", SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE)
	block := make([]u8, 512, context.temp_allocator)
	for round in 0 ..< 2000 {
		write(&program, 0, i64(round % 8) * 512, block)
		file_step(&program, .File_Read, 0, i64(round % 8) * 512, 512)
		file_step(&program, .File_Truncate, 0, i64(round % 4096))
		file_step(&program, .File_Size, 0)
	}
	Mutation :: struct {
		slot: ^Store_Slot,
		stop: bool,
	}
	mutation := Mutation{slot = &fixture.slots[0]}
	worker := thread.create_and_start_with_data(&mutation, proc(data: rawptr) {
		mutation := (^Mutation)(data)
		values := [?]u64{0, 1 << 40, max(u64), 4000, 4096}
		sizes := [?]i64{0, -1, max(i64), 4096, 5000}
		for index := 0; !sync.atomic_load(&mutation.stop); index += 1 {
			sync.atomic_store(&mutation.slot.offset, values[index % len(values)])
			sync.atomic_store(&mutation.slot.size, sizes[index % len(sizes)])
			sync.atomic_store(&mutation.slot.capacity, i64(4096 + index % 3 - 1))
		}
	})
	for _ in 0 ..< 20 {
		result := store_run(fixture, program)
		// The run ends: each call either refuses at its border or runs each
		// step, whose file codes are those of the VFS.
		if result.answer.outcome == .Succeeded {
			testing.expect_value(t, len(result.outcomes), len(program.steps))
		}
	}
	sync.atomic_store(&mutation.stop, true)
	thread.join(worker)
	thread.destroy(worker)
}
