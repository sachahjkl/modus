#+build !freestanding
// The host tests of the thin libc of the C programs: its output and its
// reading of numbers against the C library of the host, its heap under
// random work, its sort, its jumps, its memory streams and its math.
package c_programs

import "core:c/libc"
import "core:fmt"
import "core:slice"
import "core:strings"
import "core:testing"
import "modus:contract/errors"

DOUBLE_FORMATS := [?]string{"%.14g", "%.17g", "%g", "%e", "%.3e", "%f", "%.0f", "%.20f", "%10.3f", "%-12.4g|", "%+.2e", "%#.0f", "%#g", "%G", "%E", "%.0e", "%.1g", "%08.2f", "% f", "%.30g", "%.0g", "%#.3g", "%-+9.1f|", "%.400f", "%F"}

double_edges :: proc() -> []u64 {
	values := [?]f64{0, 1, 0.5, 0.1, 1e-300, 2.2250738585072014e-308, 1.7976931348623157e308, 123456789012345678, 9.5, 0.125, 2.5, 3.5, 1e21, 1e-5, 0.0001, 123.456, 999999.5, 1e15, 1e16, 0.05, 0.15, 0.25, 0.35, 1.5e-7, 9.999999999999999e22, 5e-5, 99.995, 0.000123456789}
	edges := make([dynamic]u64, context.temp_allocator)
	for value in values {
		append(&edges, transmute(u64)value, transmute(u64)value | (1 << 63))
	}
	// The least subnormal, the largest subnormal, the infinities and NaNs.
	append(&edges, 1, 0x000fffffffffffff, 0x7ff0000000000000, 0xfff0000000000000, 0x7ff8000000000000, 0xfff8000000000000, 0x8000000000000000)
	return edges[:]
}

// The bound of a text that an export copies with its zero
// (TEXT_BYTE_LIMIT of programs/entry.c).
TEXT_BYTE_LIMIT :: 4096

// format calls call_format_double or call_format_integer over the bytes of
// output, with used bytes in use, and gives the answer and the bytes in use
// after the call.
format :: proc(loaded: Loaded_Module, export: string, format_text: string, value: u64, output: []u8, used := 0) -> (answer: Call_Answer, count_after: int) {
	place := bytes_place(output, used)
	answer = call(loaded, export, text_word(format_text), value, word_of(place))
	return answer, int(place.count)
}

@(test)
thin_libc_formats_doubles_as_the_c_library_of_the_host :: proc(t: ^testing.T) {
	loaded, ok := load_module(t)
	if !ok {
		return
	}
	defer unload_module(loaded)
	generator := Generator{0x5eed_0001}
	values := make([dynamic]u64, context.temp_allocator)
	append(&values, ..double_edges())
	for _ in 0 ..< 1500 {
		bits := next_word(&generator)
		if (bits >> 52) & 0x7ff == 0x7ff {
			continue
		}
		append(&values, bits)
	}
	expected: [2048]u8
	found: [2048]u8
	mismatches := 0
	for format_text in DOUBLE_FORMATS {
		format_c := strings.clone_to_cstring(format_text, context.temp_allocator)
		for bits in values {
			value := transmute(f64)bits
			expected_count := libc.snprintf(raw_data(expected[:]), len(expected), format_c, value)
			answer, found_count := format(loaded, "call_format_double", format_text, bits, found[:])
			expected_text := string(cstring(raw_data(expected[:])))
			found_text := string(found[:found_count])
			// glibc writes no zero after the point of "%#g" when the rounding
			// carries into a new digit ("1.e+06"); C keeps the zeros of the
			// precision with "#", and the thin libc writes them.
			if format_text == "%#g" && strings.contains(expected_text, ".e") {
				fixed, _ := strings.replace(expected_text, ".e", ".00000e", 1, context.temp_allocator)
				testing.expectf(t, found_text == fixed, "format %%#g of %x: the thin libc gives %q, C asks %q", bits, found_text, fixed)
				continue
			}
			if answer.outcome != .Succeeded || i64(expected_count) != answer.value || expected_text != found_text {
				mismatches += 1
				if mismatches < 10 {
					testing.expectf(t, false, "format %s of %x: the host gives %q (%d), the thin libc %q (%d, %v)", format_text, bits, expected_text, expected_count, found_text, answer.value, answer.outcome)
				}
			}
		}
		free_all(context.temp_allocator)
	}
	testing.expect_value(t, mismatches, 0)
}

// The values of errno of glibc on x86-64, which the thin libc takes too.
ERRNO_INVALID_ARGUMENT :: 22

Integer_Format_Kind :: enum {
	Signed_Int,
	Unsigned_Int,
	Signed_Long_Long,
	Unsigned_Long_Long,
}

@(test)
thin_libc_formats_integers_as_the_c_library_of_the_host :: proc(t: ^testing.T) {
	loaded, ok := load_module(t)
	if !ok {
		return
	}
	defer unload_module(loaded)
	Integer_Format :: struct {
		text: string,
		kind: Integer_Format_Kind,
	}
	formats := [?]Integer_Format {
		{"%d", .Signed_Int}, {"%5d", .Signed_Int}, {"%-5d|", .Signed_Int}, {"%05d", .Signed_Int}, {"%+d", .Signed_Int}, {"% d", .Signed_Int},
		{"%.0d", .Signed_Int}, {"%.3d", .Signed_Int}, {"%hhd", .Signed_Int}, {"%hd", .Signed_Int}, {"%i", .Signed_Int}, {"%+.0i|", .Signed_Int},
		{"%u", .Unsigned_Int}, {"%x", .Unsigned_Int}, {"%X", .Unsigned_Int}, {"%#x", .Unsigned_Int}, {"%o", .Unsigned_Int}, {"%#o", .Unsigned_Int},
		{"%#.0o", .Unsigned_Int}, {"%hhu", .Unsigned_Int}, {"%hx", .Unsigned_Int}, {"%#08x", .Unsigned_Int},
		{"%lld", .Signed_Long_Long}, {"%ld", .Signed_Long_Long}, {"%+20lld|", .Signed_Long_Long}, {"%zd", .Signed_Long_Long},
		{"%llx", .Unsigned_Long_Long}, {"%#llX", .Unsigned_Long_Long}, {"%llu", .Unsigned_Long_Long}, {"%-24llo|", .Unsigned_Long_Long}, {"%jx", .Unsigned_Long_Long},
	}
	values := [?]i64{0, 1, -1, 7, -7, 42, 255, 256, -128, -129, 65535, 65536, 0x7fffffff, -0x80000000, 4294967295, 4294967296, max(i64), min(i64), 1234567890123}
	expected: [128]u8
	found: [128]u8
	for integer_format in formats {
		format_c := strings.clone_to_cstring(integer_format.text, context.temp_allocator)
		for value in values {
			expected_count: i32
			switch integer_format.kind {
			case .Signed_Int:
				expected_count = i32(libc.snprintf(raw_data(expected[:]), len(expected), format_c, i32(value)))
			case .Unsigned_Int:
				expected_count = i32(libc.snprintf(raw_data(expected[:]), len(expected), format_c, u32(value)))
			case .Signed_Long_Long:
				expected_count = i32(libc.snprintf(raw_data(expected[:]), len(expected), format_c, value))
			case .Unsigned_Long_Long:
				expected_count = i32(libc.snprintf(raw_data(expected[:]), len(expected), format_c, u64(value)))
			}
			answer, found_count := format(loaded, "call_format_integer", integer_format.text, u64(value), found[:])
			expected_text := string(cstring(raw_data(expected[:])))
			testing.expectf(t, answer.outcome == .Succeeded && i64(expected_count) == answer.value && expected_text == string(found[:found_count]), "format %s of %d: the host gives %q, the thin libc %q", integer_format.text, value, expected_text, string(found[:found_count]))
		}
	}
}

@(test)
thin_libc_format_refuses_bad_texts_and_unknown_conversions :: proc(t: ^testing.T) {
	loaded, ok := load_module(t)
	if !ok {
		return
	}
	defer unload_module(loaded)
	buffer: [16]u8
	slice.fill(buffer[:], 0xaa)
	untouched :: proc(t: ^testing.T, buffer: []u8, count: int, location := #caller_location) {
		testing.expect_value(t, count, 0, location)
		testing.expect(t, slice.all_of(buffer, 0xaa), "a refused call writes no byte", loc = location)
	}
	// A text one byte past its bound is refused before it is read.
	answer, count := format(loaded, "call_format_integer", strings.repeat("a", TEXT_BYTE_LIMIT + 1, context.temp_allocator), 1, buffer[:])
	expect_refusal(t, answer, .Argument_Refused, .Too_Long, 1)
	testing.expect_value(t, answer.error.unit, i64(errors.Unit.Bytes))
	testing.expect_value(t, answer.error.value, TEXT_BYTE_LIMIT + 1)
	testing.expect_value(t, answer.error.limit, TEXT_BYTE_LIMIT)
	testing.expect_value(t, answer.error.operation, 2)
	untouched(t, buffer[:], count)
	// A byte 0 would end the text early: it is refused with its place.
	answer, count = format(loaded, "call_format_integer", "%d\x00%s", 1, buffer[:])
	expect_refusal(t, answer, .Argument_Refused, .Bad_Byte, 1)
	testing.expect_value(t, answer.error.value, 2)
	untouched(t, buffer[:], count)
	// A text or an output that names no memory.
	bad_text := new(Text_Place, context.temp_allocator)
	bad_text^ = {0, 5}
	place := bytes_place(buffer[:])
	answer = call(loaded, "call_format_integer", word_of(bad_text), 1, word_of(place))
	expect_refusal(t, answer, .Argument_Refused, .Bad_Address, 1)
	no_memory := new(type_of(place^), context.temp_allocator)
	no_memory^ = {address = 0, count = 0, capacity = 16}
	answer = call(loaded, "call_format_double", text_word("%g"), 0, word_of(no_memory))
	expect_refusal(t, answer, .Argument_Refused, .Bad_Address, 3)
	testing.expect_value(t, answer.error.operation, 1)
	testing.expect_value(t, no_memory.count, 0)
	// A format holds exactly one conversion of the kind of the value: found
	// names the byte that the border refuses.
	Refused_Format :: struct {
		export: string,
		text:   string,
		found:  i64,
	}
	refused_formats := [?]Refused_Format {
		{"call_format_integer", "%s", 1},
		{"call_format_integer", "%n", 1},
		{"call_format_integer", "%p", 1},
		{"call_format_integer", "%d %d", 3},
		{"call_format_integer", "%k", 1},
		{"call_format_integer", "%a", 1},
		{"call_format_integer", "%5", 2},
		{"call_format_integer", "%l", 2},
		{"call_format_integer", "%*d", 1},
		{"call_format_integer", "%f", 1},
		{"call_format_integer", "", 0},
		{"call_format_integer", "text", 4},
		{"call_format_integer", "%%", 2},
		{"call_format_double", "%d", 1},
		{"call_format_double", "%lld", 1},
		{"call_format_double", "%g%g", 2},
		{"call_format_double", "%s", 1},
	}
	for refused in refused_formats {
		answer, count = format(loaded, refused.export, refused.text, 1, buffer[:])
		testing.expectf(t, expect_refusal(t, answer, .Argument_Refused, .Bad_Value, 1), "the format %q must be refused", refused.text)
		testing.expectf(t, answer.error.found == refused.found, "the format %q is refused at byte %d, not %d", refused.text, answer.error.found, refused.found)
		testing.expect_value(t, count, 0)
	}
	testing.expect(t, slice.all_of(buffer[:], 0xaa), "a refused format writes no byte")
	// A precision past what the thin libc formats passes the border and is
	// refused by snprintf.
	answer, count = format(loaded, "call_format_integer", "%.99999999999d", 1, buffer[:])
	expect_refusal(t, answer, .Argument_Refused, .Bad_Value, 1)
	// The text and its percent sign around the one conversion are kept.
	answer, count = format(loaded, "call_format_integer", "%% %d%%", 5, buffer[:])
	expect_success(t, answer)
	testing.expect_value(t, string(buffer[:count]), "% 5%")
	// The bound itself is taken.
	longest := strings.concatenate({"%d", strings.repeat("a", TEXT_BYTE_LIMIT - 2, context.temp_allocator)}, context.temp_allocator)
	answer, count = format(loaded, "call_format_integer", longest, 1, make([]u8, TEXT_BYTE_LIMIT + 1, context.temp_allocator))
	expect_success(t, answer)
	testing.expect_value(t, answer.value, TEXT_BYTE_LIMIT - 1)
	testing.expect_value(t, count, TEXT_BYTE_LIMIT - 1)
	// The count is the count of the whole text; the place holds what fits and
	// its terminating zero, and no byte past the capacity changes.
	answer, count = format(loaded, "call_format_integer", "%d", 1234567, buffer[:5])
	expect_success(t, answer)
	testing.expect_value(t, answer.value, 7)
	testing.expect_value(t, count, 4)
	testing.expect_value(t, string(cstring(raw_data(buffer[:]))), "1234")
	testing.expect_value(t, buffer[5], 0xaa)
	// A capacity of 0 writes nothing.
	answer, count = format(loaded, "call_format_integer", "%d", 99, buffer[:0])
	testing.expect_value(t, answer.value, 2)
	testing.expect_value(t, count, 0)
	testing.expect_value(t, buffer[0], u8('1'))
	// A capacity of 1 holds the terminating zero only.
	answer, count = format(loaded, "call_format_integer", "%d", 99, buffer[:1])
	testing.expect_value(t, answer.value, 2)
	testing.expect_value(t, count, 0)
	testing.expect_value(t, buffer[0], 0)
	testing.expect_value(t, buffer[1], u8('2'))
	// The text goes after the bytes in use.
	copy(buffer[:], "ab")
	answer, count = format(loaded, "call_format_integer", "%d", 7, buffer[:], 2)
	testing.expect_value(t, count, 3)
	testing.expect_value(t, string(buffer[:3]), "ab7")
	// An output that overlaps the format is refused: the second place names it.
	shared := make([]u8, 16, context.temp_allocator)
	copy(shared, "%d")
	text := new(Text_Place, context.temp_allocator)
	text^ = {word_of(raw_data(shared)), 2}
	answer = call(loaded, "call_format_integer", word_of(text), 1, word_of(bytes_place(shared[1:])))
	expect_refusal(t, answer, .Argument_Refused, .Overlap, 3)
	testing.expect_value(t, answer.error.found, 1)
	testing.expect_value(t, string(shared[:2]), "%d")
}

double_texts :: proc(generator: ^Generator) -> []string {
	texts := make([dynamic]string, context.temp_allocator)
	fixed := [?]string {
		"", " ", "+", "-", ".", "e5", "1e", "1e+", "1e-x", "0x", "0x.p1", "0xg", "inf", "-Infinity", "INFINITY", "infinit", "nan", "-NaN", "nan(123)", "nan(", "nan()",
		"1.5e309", "-1.5e309", "1e-400", "4.9406564584124654e-324", "2.4703282292062327e-324", "2.4703282292062328e-324", "2.2250738585072011e-308",
		"2.2250738585072014e-308", "1.7976931348623157e308", "1.7976931348623158e308", "1.7976931348623159e308", "  -0.0", "1e100000", "1e-100000",
		"0x1p-1074", "0x1p-1075", "0x1.8p-1075", "0x1.fffffffffffff8p1023", "0x1.fffffffffffff7p1023", "0x1p1024", "9007199254740993", "9007199254740995",
		"0x1.00000000000008p0", "0x1.000000000000081p0", "0x1.0000000000000800000000001p0", "1_000", "42.", ".5", "0.", "00012", "-.75e2",
		"123456789012345678901234567890", "0.000000000000000000000000000001", "1e23", "8.98846567431158e307", "3.14159265358979323846264338327950288",
		"0x.8p1", "0X1P+2", "0x1p", "0x1p+", "1e+5x", "\t\n 7", "0.1", "0.3", "1.0000000000000002", "0.30000000000000004", "0x0p0", "-0x0.0p99999",
		"0x123456789abcdef0123p-80", "0x0.0000000000001p-1022", "0x1.fffffffffffffp-1023", "0x1.ffffffffffffep-1023",
	}
	append(&texts, ..fixed[:])
	append(&texts, strings.concatenate({"1", strings.repeat("0", 1000, context.temp_allocator)}, context.temp_allocator))
	append(&texts, strings.concatenate({"0.", strings.repeat("0", 400, context.temp_allocator), "1"}, context.temp_allocator))
	append(&texts, strings.concatenate({strings.repeat("9", 900, context.temp_allocator), "e-600"}, context.temp_allocator))
	buffer: [128]u8
	for _ in 0 ..< 2000 {
		bits := next_word(generator)
		value := transmute(f64)bits
		switch next_below(generator, 5) {
		case 0:
			libc.snprintf(raw_data(buffer[:]), len(buffer), "%.17g", value)
		case 1:
			libc.snprintf(raw_data(buffer[:]), len(buffer), "%.25e", value)
		case 2:
			libc.snprintf(raw_data(buffer[:]), len(buffer), "%a", value)
		case 3:
			// The exact middle of two neighbour doubles: a tie that rounds to
			// even, and the same tie with one more digit, which rounds up.
			if (bits >> 52) & 0x7ff >= 0x7fe {
				continue
			}
			low := transmute(f64)(bits & ~u64(1 << 63))
			middle := strings.builder_make(context.temp_allocator)
			libc.snprintf(raw_data(buffer[:]), len(buffer), "%a", low)
			// low has 53 bits; low + half an ulp needs one more bit, which
			// the hexadecimal form of %a shows when written with one more digit.
			text := string(cstring(raw_data(buffer[:])))
			p := strings.index_byte(text, 'p')
			if p < 0 {
				continue
			}
			mantissa := text[:p]
			if strings.index_byte(mantissa, '.') < 0 {
				mantissa = strings.concatenate({mantissa, "."}, context.temp_allocator)
			}
			fraction_digits := len(mantissa) - strings.index_byte(mantissa, '.') - 1
			strings.write_string(&middle, mantissa)
			strings.write_string(&middle, strings.repeat("0", 13 - fraction_digits, context.temp_allocator))
			strings.write_string(&middle, "8")
			if next_below(generator, 2) == 0 {
				strings.write_string(&middle, "0000001")
			}
			strings.write_string(&middle, text[p:])
			append(&texts, strings.to_string(middle))
			continue
		case 4:
			digits := next_below(generator, 30) + 1
			builder := strings.builder_make(context.temp_allocator)
			for _ in 0 ..< digits {
				strings.write_byte(&builder, u8('0' + next_below(generator, 10)))
			}
			fmt.sbprintf(&builder, "e%d", i64(next_below(generator, 700)) - 350)
			append(&texts, strings.to_string(builder))
			continue
		}
		append(&texts, strings.clone(string(cstring(raw_data(buffer[:]))), context.temp_allocator))
	}
	return texts[:]
}

// One row of a parse export (record Parse_Result of c_programs.manifest).
Parse_Result :: struct {
	value:        u64,
	end:          u64,
	error_number: i64,
}
#assert(size_of(Parse_Result) == 24)

parse :: proc(loaded: Loaded_Module, export: string, text: string, base: Maybe(i64) = nil) -> (row: Parse_Result, answer: Call_Answer) {
	rows: [1]Parse_Result
	place := rows_place(rows[:])
	if given, has_base := base.?; has_base {
		answer = call(loaded, export, text_word(text), u64(given), word_of(place))
	} else {
		answer = call(loaded, export, text_word(text), word_of(place))
	}
	if answer.outcome == .Succeeded {
		fmt.assertf(place.count == 1, "a parse appends one row, not %d", place.count)
	}
	return rows[0], answer
}

@(test)
thin_libc_reads_doubles_as_the_c_library_of_the_host :: proc(t: ^testing.T) {
	loaded, ok := load_module(t)
	if !ok {
		return
	}
	defer unload_module(loaded)
	generator := Generator{0x5eed_0002}
	mismatches := 0
	for text in double_texts(&generator) {
		text_c := strings.clone_to_cstring(text, context.temp_allocator)
		end: [^]u8
		libc.errno()^ = 0
		expected := libc.strtod(text_c, &end)
		expected_errno := libc.errno()^
		expected_end := u64(uintptr(rawptr(end)) - uintptr(rawptr(text_c)))
		row, answer := parse(loaded, "call_parse_double", text)
		expected_bits := transmute(u64)expected
		same_bits := row.value == expected_bits || (expected != expected && (row.value >> 52) & 0x7ff == 0x7ff && row.value & 0xfffffffffffff != 0 && row.value >> 63 == expected_bits >> 63)
		if answer.outcome != .Succeeded || !same_bits || row.end != expected_end || row.error_number != i64(expected_errno) {
			mismatches += 1
			if mismatches < 12 {
				testing.expectf(t, false, "strtod of %q: the host gives %x, end %d, errno %d; the thin libc %x, end %d, errno %d (%v)", text, expected_bits, expected_end, expected_errno, row.value, row.end, row.error_number, answer.outcome)
			}
		}
	}
	testing.expect_value(t, mismatches, 0)
}

@(test)
thin_libc_reads_integers_as_the_c_library_of_the_host :: proc(t: ^testing.T) {
	loaded, ok := load_module(t)
	if !ok {
		return
	}
	defer unload_module(loaded)
	texts := [?]string{"0", "-0", "123", "-123", " +42", "0x1f", "0X1F", "0x", "0xg", "077", "08", "1z", "z", "", "  ", "-", "+-1", "9223372036854775807", "9223372036854775808", "-9223372036854775808", "-9223372036854775809", "18446744073709551615", "18446744073709551616", "-18446744073709551615", "-18446744073709551616", "-1", "zz", "ZZ", "1010", "0b101", "99999999999999999999999999", "\t\v\f\r\n 5", "-0x8000000000000000", "-0x8000000000000001"}
	bases := [?]i64{0, 2, 8, 10, 16, 36, 1, 37, -1}
	for text in texts {
		text_c := strings.clone_to_cstring(text, context.temp_allocator)
		for base in bases {
			end: [^]u8
			libc.errno()^ = 0
			expected_signed := libc.strtoll(text_c, &end, i32(base))
			expected_signed_errno := libc.errno()^
			expected_signed_end := u64(uintptr(rawptr(end)) - uintptr(rawptr(text_c)))
			libc.errno()^ = 0
			expected_unsigned := libc.strtoull(text_c, &end, i32(base))
			expected_unsigned_errno := libc.errno()^
			expected_unsigned_end := u64(uintptr(rawptr(end)) - uintptr(rawptr(text_c)))
			// glibc leaves the end unwritten for a base that it refuses; the
			// thin libc puts it at the text.
			if expected_signed_errno == ERRNO_INVALID_ARGUMENT {
				expected_signed_end = 0
			}
			if expected_unsigned_errno == ERRNO_INVALID_ARGUMENT {
				expected_unsigned_end = 0
			}
			signed, signed_answer := parse(loaded, "call_parse_integer", text, base)
			testing.expectf(t, signed_answer.outcome == .Succeeded && i64(signed.value) == i64(expected_signed) && signed.end == expected_signed_end && signed.error_number == i64(expected_signed_errno), "strtoll(%q, %d): the host gives %d end %d errno %d; the thin libc %d end %d errno %d", text, base, expected_signed, expected_signed_end, expected_signed_errno, i64(signed.value), signed.end, signed.error_number)
			unsigned, unsigned_answer := parse(loaded, "call_parse_unsigned", text, base)
			testing.expectf(t, unsigned_answer.outcome == .Succeeded && unsigned.value == u64(expected_unsigned) && unsigned.end == expected_unsigned_end && unsigned.error_number == i64(expected_unsigned_errno), "strtoull(%q, %d): the host gives %d end %d errno %d; the thin libc %d end %d errno %d", text, base, expected_unsigned, expected_unsigned_end, expected_unsigned_errno, unsigned.value, unsigned.end, unsigned.error_number)
		}
	}
}

@(test)
thin_libc_parse_refuses_bad_texts_bases_and_full_tables :: proc(t: ^testing.T) {
	loaded, ok := load_module(t)
	if !ok {
		return
	}
	defer unload_module(loaded)
	_, answer := parse(loaded, "call_parse_double", strings.repeat("1", TEXT_BYTE_LIMIT + 1, context.temp_allocator))
	expect_refusal(t, answer, .Argument_Refused, .Too_Long, 1)
	testing.expect_value(t, answer.error.operation, 3)
	_, answer = parse(loaded, "call_parse_integer", "12\x003", 10)
	expect_refusal(t, answer, .Argument_Refused, .Bad_Byte, 1)
	testing.expect_value(t, answer.error.value, 2)
	// The base is an int of C: one past each end of it is refused.
	for base in ([?]i64{i64(max(i32)) + 1, i64(min(i32)) - 1, max(i64), min(i64)}) {
		_, answer = parse(loaded, "call_parse_unsigned", "1", base)
		testing.expectf(t, expect_refusal(t, answer, .Argument_Refused, .Bad_Value, 2), "the base %d must be refused", base)
	}
	// A table with no free row is refused, and its count stays.
	full: [1]Parse_Result
	place := rows_place(full[:], 1)
	answer = call(loaded, "call_parse_double", text_word("1.5"), word_of(place))
	expect_refusal(t, answer, .Budget_Or_Capacity_Exhausted, .Too_Small, 2)
	testing.expect_value(t, answer.error.unit, i64(errors.Unit.Records))
	testing.expect_value(t, place.count, 1)
	testing.expect_value(t, full[0], Parse_Result{})
	// The longest text of the bound reads whole.
	row: Parse_Result
	row, answer = parse(loaded, "call_parse_double", strings.repeat("0", TEXT_BYTE_LIMIT, context.temp_allocator))
	expect_success(t, answer)
	testing.expect_value(t, row.end, TEXT_BYTE_LIMIT)
}

// ---- The heap: a run of steps ------------------------------------------------------

// The enums and the rows of call_heap_run (c_programs.manifest).
Heap_Operation :: enum u8 {
	Init       = 1,
	Allocate   = 2,
	Release    = 3,
	Release_At = 4,
	Resize     = 5,
	Verify     = 6,
	Check      = 7,
	Write_Word = 8,
	Copy_Word  = 9,
}

Heap_Step_Status :: enum u8 {
	Done          = 0,
	Refused       = 1,
	Content_Lost  = 2,
	Outside_Arena = 3,
}

Heap_Fault :: enum u8 {
	None                 = 0,
	Not_Initialized      = 1,
	Damaged_Header       = 2,
	Block_Past_Top       = 3,
	Free_List_Disorder   = 4,
	Adjacent_Free_Blocks = 5,
	Live_Count_Mismatch  = 6,
	Free_Block_At_Top    = 7,
}

Heap_Step :: struct {
	operation:  Heap_Operation,
	pattern:    u8,
	from_block: u8,
	_:          u8,
	block:      u32,
	offset:     i64,
	size:       i64,
	word:       u64,
	source:     i64,
}
#assert(size_of(Heap_Step) == 40)

Heap_Block :: struct {
	offset:  u64,
	size:    u64,
	pattern: u8,
	in_use:  u8,
	_:       [6]u8,
}
#assert(size_of(Heap_Block) == 24)

Heap_Outcome :: struct {
	status:           Heap_Step_Status,
	fault:            Heap_Fault,
	has_free_blocks:  u8,
	_:                [5]u8,
	block_offset:     u64,
	start:            u64,
	capacity:         u64,
	top:              u64,
	live_bytes:       u64,
	peak_bytes:       u64,
	refused_requests: u64,
	refused_releases: u64,
}
#assert(size_of(Heap_Outcome) == 72)

heap_run :: proc(loaded: Loaded_Module, arena: []u8, steps: []Heap_Step, blocks: []Heap_Block, outcome_room := -1) -> (outcomes: []Heap_Outcome, answer: Call_Answer) {
	all := make([]Heap_Outcome, outcome_room < 0 ? len(steps) : outcome_room, context.temp_allocator)
	place := rows_place(all)
	answer = call(loaded, "call_heap_run", word_of(bytes_place(arena, len(arena))), word_of(rows_place(steps, len(steps))), word_of(rows_place(blocks, len(blocks))), word_of(place))
	return all[:place.count], answer
}

// aligned_arena gives bytes of size whose first byte is on 16 bytes, as the
// tests of the starts of a heap need.
aligned_arena :: proc(size: int) -> []u8 {
	storage := make([]u8, size + 16, context.temp_allocator)
	start := (16 - int(uintptr(raw_data(storage)) % 16)) % 16
	return storage[start:][:size]
}

@(test)
thin_libc_heap_run_refuses_bad_steps_at_its_border :: proc(t: ^testing.T) {
	loaded, ok := load_module(t)
	if !ok {
		return
	}
	defer unload_module(loaded)
	arena := aligned_arena(4096)
	blocks := make([]Heap_Block, 2, context.temp_allocator)
	good := Heap_Step{operation = .Init, size = 4096}
	Bad_Step :: struct {
		step:     Heap_Step,
		kind:     errors.Kind,
		argument: i64,
	}
	bad := [?]Bad_Step {
		{{operation = Heap_Operation(0)}, .Bad_Value, 2},
		{{operation = Heap_Operation(10)}, .Bad_Value, 2},
		{{operation = Heap_Operation(255)}, .Bad_Value, 2},
		{{operation = .Allocate, block = 2, size = 8}, .Out_Of_Range, 3},
		{{operation = .Release_At, from_block = 1, block = max(u32)}, .Out_Of_Range, 3},
		{{operation = .Release_At, from_block = 2}, .Bad_Value, 2},
		{{operation = .Init, offset = 1, size = 4096}, .Out_Of_Range, 1},
		{{operation = .Init, offset = 4097}, .Out_Of_Range, 1},
		{{operation = .Init, offset = -1, size = 8}, .Out_Of_Range, 1},
		{{operation = .Init, size = -1}, .Out_Of_Range, 1},
		{{operation = .Allocate, block = 0, size = -1}, .Out_Of_Range, 2},
		{{operation = .Allocate, block = 0, size = min(i64)}, .Out_Of_Range, 2},
		{{operation = .Resize, block = 0, size = -1}, .Out_Of_Range, 2},
		{{operation = .Resize, block = 0, size = min(i64)}, .Out_Of_Range, 2},
	}
	for case_of in bad {
		// The bad step comes second: the first does not run either.
		steps := [?]Heap_Step{good, case_of.step}
		outcomes, answer := heap_run(loaded, arena, steps[:], blocks)
		testing.expectf(t, expect_refusal(t, answer, .Argument_Refused, case_of.kind, case_of.argument), "the step %v must be refused", case_of.step)
		testing.expect_value(t, answer.error.found, 2)
		testing.expect_value(t, answer.error.operation, 12)
		testing.expect_value(t, len(outcomes), 0)
		testing.expect(t, slice.all_of(arena, 0), "a refused run writes no byte of the arena")
	}
	// A table of outcomes one row too small.
	steps := [?]Heap_Step{good, {operation = .Check}}
	outcomes, answer := heap_run(loaded, arena, steps[:], blocks, 1)
	expect_refusal(t, answer, .Budget_Or_Capacity_Exhausted, .Too_Small, 4)
	testing.expect_value(t, answer.error.value, 1)
	testing.expect_value(t, answer.error.limit, 2)
	testing.expect_value(t, len(outcomes), 0)
	// An arena that names no memory.
	no_memory := new(type_of(bytes_place(arena)^), context.temp_allocator)
	no_memory^ = {address = 0, count = 4096, capacity = 4096}
	answer = call(loaded, "call_heap_run", word_of(no_memory), word_of(rows_place(steps[:], 2)), word_of(rows_place(blocks, 2)), word_of(rows_place(make([]Heap_Outcome, 2, context.temp_allocator))))
	expect_refusal(t, answer, .Argument_Refused, .Bad_Address, 1)
	// Places that overlap where the run writes one, and steps past their capacity.
	outcome_rows := make([]Heap_Outcome, 2, context.temp_allocator)
	in_arena := ([^]Heap_Outcome)(raw_data(arena))[:2]
	answer = call(loaded, "call_heap_run", word_of(bytes_place(arena, len(arena))), word_of(rows_place(steps[:], 2)), word_of(rows_place(blocks, 2)), word_of(rows_place(in_arena)))
	expect_refusal(t, answer, .Argument_Refused, .Overlap, 4)
	testing.expect_value(t, answer.error.found, 1)
	answer = call(loaded, "call_heap_run", word_of(bytes_place(arena, len(arena))), word_of(rows_place(steps[:], 2)), word_of(rows_place(blocks, 2)), word_of(rows_place(blocks[1:], 0)))
	expect_refusal(t, answer, .Argument_Refused, .Overlap, 4)
	testing.expect_value(t, answer.error.found, 3)
	too_many := rows_place(steps[:], 2)
	too_many.count = 3
	answer = call(loaded, "call_heap_run", word_of(bytes_place(arena, len(arena))), word_of(too_many), word_of(rows_place(blocks, 2)), word_of(rows_place(outcome_rows)))
	expect_refusal(t, answer, .Argument_Refused, .Bad_Address, 2)
	// An append place past its capacity is refused too.
	past := rows_place(outcome_rows, 2)
	past.count = 3
	answer = call(loaded, "call_heap_run", word_of(bytes_place(arena, len(arena))), word_of(rows_place(steps[:], 2)), word_of(rows_place(blocks, 2)), word_of(past))
	expect_refusal(t, answer, .Argument_Refused, .Bad_Address, 4)
	testing.expect_value(t, past.count, 3)
	testing.expect(t, slice.all_of(arena, 0), "a refused run writes no byte of the arena")
	// No step: nothing to do.
	outcomes, answer = heap_run(loaded, arena, nil, blocks)
	expect_success(t, answer)
	testing.expect_value(t, answer.value, 0)
}

@(test)
thin_libc_heap_refuses_bad_arenas_and_bad_releases :: proc(t: ^testing.T) {
	loaded, ok := load_module(t)
	if !ok {
		return
	}
	defer unload_module(loaded)
	arena := aligned_arena(4096 + 16)
	blocks := make([]Heap_Block, 8, context.temp_allocator)
	steps := make([dynamic]Heap_Step, context.temp_allocator)
	add :: proc(steps: ^[dynamic]Heap_Step, step: Heap_Step) -> int {
		append(steps, step)
		return len(steps) - 1
	}
	// A heap that was never made is refused.
	never_check := add(&steps, {operation = .Check})
	never_allocate := add(&steps, {operation = .Allocate, block = 7, size = 8})
	// Edges of an arena: too small, one past too small. The smallest heap
	// holds one block of 32 bytes and a map of 16 bytes.
	too_small := make([dynamic]int, context.temp_allocator)
	for size in ([?]i64{0, 1, 16, 31, 32, 47}) {
		append(&too_small, add(&steps, {operation = .Init, size = size}))
	}
	smallest := add(&steps, {operation = .Init, size = 48})
	// One byte past an aligned start: the heap starts 15 bytes later.
	unaligned_small := add(&steps, {operation = .Init, offset = 1, size = 62})
	unaligned := add(&steps, {operation = .Init, offset = 1, size = 63})
	// The one block of the smallest size, then nothing.
	first := add(&steps, {operation = .Allocate, block = 0, size = 0})
	second := add(&steps, {operation = .Allocate, block = 1, size = 1})
	// 4096 bytes: 32 bytes of map, 4064 bytes of blocks.
	whole_arena := add(&steps, {operation = .Init, size = 4096})
	refused_sizes := make([dynamic]int, context.temp_allocator)
	for size in ([?]i64{4097, max(i64), 4064 - 15}) {
		append(&refused_sizes, add(&steps, {operation = .Allocate, block = 0, size = size}))
	}
	whole := add(&steps, {operation = .Allocate, block = 0, size = 4064 - 16})
	whole_release := add(&steps, {operation = .Release, block = 0})
	a := add(&steps, {operation = .Allocate, block = 1, size = 100, pattern = 1})
	b := add(&steps, {operation = .Allocate, block = 2, size = 100, pattern = 2})
	// a + 16 holds the header that an older block left there: the map of the
	// starts refuses it all the same.
	copied := add(&steps, {operation = .Copy_Word, from_block = 1, block = 1, offset = 8, source = -8})
	Release_Place :: struct {
		from_block: u8,
		block:      u32,
		offset:     i64,
	}
	places := [?]Release_Place{{1, 1, 1}, {1, 1, 16}, {1, 1, -16}, {1, 2, 112}, {1, 2, 96}, {0, 0, 0}, {0, 0, 4096 + 8}, {0, 0, -1 << 20}, {0, 0, max(i64) - 15}}
	bad_releases := make([dynamic]int, context.temp_allocator)
	for place in places {
		append(&bad_releases, add(&steps, {operation = .Release_At, from_block = place.from_block, block = place.block, offset = place.offset}))
	}
	after_bad := add(&steps, {operation = .Check})
	// The release of a block that was never in use names the pointer 0: no release.
	release_none := add(&steps, {operation = .Release, block = 5})
	release_a := add(&steps, {operation = .Release, block = 1})
	// A second release of one block is refused, as a resize of it is.
	release_a_again := add(&steps, {operation = .Release, block = 1})
	resize_a := add(&steps, {operation = .Resize, block = 1, size = 10})
	after_twice := add(&steps, {operation = .Check})
	release_b := add(&steps, {operation = .Release, block = 2})
	// A damaged header is found by the check, and its block is not released.
	c := add(&steps, {operation = .Allocate, block = 3, size = 64})
	damage := add(&steps, {operation = .Write_Word, from_block = 1, block = 3, offset = -8, word = 0x1234})
	damaged_check := add(&steps, {operation = .Check})
	release_c := add(&steps, {operation = .Release, block = 3})
	// A word outside the arena is not written.
	outside := add(&steps, {operation = .Write_Word, offset = 4096 + 16 - 7, word = 1})
	inside := add(&steps, {operation = .Write_Word, offset = 4096 + 16 - 8, word = 0})

	outcomes, answer := heap_run(loaded, arena, steps[:], blocks)
	if !expect_success(t, answer) {
		return
	}
	testing.expect_value(t, answer.value, i64(len(steps)))
	testing.expect_value(t, len(outcomes), len(steps))
	testing.expect_value(t, outcomes[never_check].fault, Heap_Fault.Not_Initialized)
	testing.expect_value(t, outcomes[never_allocate].status, Heap_Step_Status.Refused)
	for index in too_small {
		testing.expectf(t, outcomes[index].status == .Refused, "an arena of %d bytes holds no block", steps[index].size)
	}
	testing.expect_value(t, outcomes[smallest].status, Heap_Step_Status.Done)
	testing.expect_value(t, outcomes[unaligned_small].status, Heap_Step_Status.Refused)
	testing.expect_value(t, outcomes[unaligned].status, Heap_Step_Status.Done)
	testing.expect_value(t, outcomes[unaligned].start, 16)
	testing.expect_value(t, outcomes[unaligned].capacity, 32)
	testing.expect_value(t, outcomes[first].status, Heap_Step_Status.Done)
	testing.expect(t, outcomes[first].block_offset != 0, "a request of 0 bytes gives a block")
	testing.expect_value(t, outcomes[second].status, Heap_Step_Status.Refused)
	testing.expect_value(t, outcomes[second].refused_requests, 1)
	testing.expect_value(t, outcomes[whole_arena].capacity, 4064)
	for index in refused_sizes {
		testing.expectf(t, outcomes[index].status == .Refused, "a request of %d bytes must be refused", steps[index].size)
	}
	testing.expect_value(t, outcomes[whole].status, Heap_Step_Status.Done)
	testing.expect_value(t, outcomes[whole_release].status, Heap_Step_Status.Done)
	testing.expect_value(t, outcomes[whole_release].top, 0)
	testing.expect(t, outcomes[a].status == .Done && outcomes[b].status == .Done)
	testing.expect(t, outcomes[a].block_offset % 16 == 0 && outcomes[b].block_offset % 16 == 0)
	testing.expect_value(t, outcomes[copied].status, Heap_Step_Status.Done)
	// Releases that name no block in use: refused, counted, nothing changes.
	before := outcomes[copied]
	for index, place_index in bad_releases {
		testing.expectf(t, outcomes[index].status == .Refused, "the release at %v must be refused", places[place_index])
	}
	testing.expect_value(t, outcomes[after_bad].refused_releases, before.refused_releases + u64(len(places)))
	testing.expect_value(t, outcomes[after_bad].live_bytes, before.live_bytes)
	testing.expect_value(t, outcomes[after_bad].top, before.top)
	testing.expect_value(t, outcomes[after_bad].fault, Heap_Fault.None)
	testing.expect_value(t, outcomes[release_none].status, Heap_Step_Status.Done)
	testing.expect_value(t, outcomes[release_a].status, Heap_Step_Status.Done)
	testing.expect_value(t, outcomes[release_a_again].status, Heap_Step_Status.Refused)
	testing.expect_value(t, outcomes[resize_a].status, Heap_Step_Status.Refused)
	testing.expect_value(t, outcomes[after_twice].fault, Heap_Fault.None)
	testing.expect_value(t, outcomes[release_b].status, Heap_Step_Status.Done)
	testing.expect_value(t, outcomes[release_b].top, 0)
	testing.expect_value(t, outcomes[release_b].live_bytes, 0)
	testing.expect_value(t, outcomes[release_b].has_free_blocks, 0)
	testing.expect_value(t, outcomes[c].status, Heap_Step_Status.Done)
	testing.expect_value(t, outcomes[damage].status, Heap_Step_Status.Done)
	testing.expect_value(t, outcomes[damaged_check].fault, Heap_Fault.Damaged_Header)
	testing.expect_value(t, outcomes[release_c].status, Heap_Step_Status.Refused)
	testing.expect_value(t, outcomes[outside].status, Heap_Step_Status.Outside_Arena)
	testing.expect_value(t, outcomes[inside].status, Heap_Step_Status.Done)
	// The blocks of the caller hold the last state of each block.
	testing.expect_value(t, blocks[1].in_use, 0)
	testing.expect_value(t, blocks[3].in_use, 1)
	testing.expect_value(t, blocks[3].size, 64)
}

@(test)
thin_libc_heap_refuses_blocks_outside_the_arena_and_damaged_free_links :: proc(t: ^testing.T) {
	loaded, ok := load_module(t)
	if !ok {
		return
	}
	defer unload_module(loaded)
	arena := aligned_arena(4096)
	// Rows of blocks that the caller wrote: past the arena, across its end,
	// one byte past it, and the last bytes inside it.
	blocks := [?]Heap_Block{{offset = 1 << 40, size = 8, in_use = 1}, {offset = 4000, size = 200, in_use = 1}, {offset = 4089, size = 8, in_use = 1}, {offset = 4088, size = 8, in_use = 1}}
	steps := [?]Heap_Step{{operation = .Verify, block = 0}, {operation = .Verify, block = 1}, {operation = .Verify, block = 2}, {operation = .Verify, block = 3}}
	outcomes, answer := heap_run(loaded, arena, steps[:], blocks[:])
	if !expect_success(t, answer) {
		return
	}
	testing.expect_value(t, outcomes[0].status, Heap_Step_Status.Outside_Arena)
	testing.expect_value(t, outcomes[1].status, Heap_Step_Status.Outside_Arena)
	testing.expect_value(t, outcomes[2].status, Heap_Step_Status.Outside_Arena)
	testing.expect_value(t, outcomes[3].status, Heap_Step_Status.Done)

	// A free block keeps its link in its payload: a write there after the
	// release must not lead the heap out of its blocks.
	links := make([]Heap_Block, 4, context.temp_allocator)
	damaged := [?]Heap_Step {
		{operation = .Init, size = 4096},
		{operation = .Allocate, block = 0, size = 32},
		{operation = .Allocate, block = 1, size = 32},
		{operation = .Allocate, block = 2, size = 32},
		{operation = .Release, block = 0},
		{operation = .Check},
		{operation = .Write_Word, from_block = 1, block = 0, offset = 0, word = 0x1234},
		{operation = .Allocate, block = 3, size = 64},
		{operation = .Release, block = 1},
		{operation = .Check},
	}
	outcomes, answer = heap_run(loaded, arena, damaged[:], links)
	if !expect_success(t, answer) {
		return
	}
	testing.expect_value(t, outcomes[5].fault, Heap_Fault.None)
	testing.expect_value(t, outcomes[6].status, Heap_Step_Status.Done)
	testing.expect_value(t, outcomes[7].status, Heap_Step_Status.Refused)
	testing.expect_value(t, outcomes[8].status, Heap_Step_Status.Refused)
	testing.expect_value(t, outcomes[8].live_bytes, outcomes[6].live_bytes)
	testing.expect_value(t, outcomes[9].fault, Heap_Fault.Free_List_Disorder)

	// A self-cycle (C -> C) and a two-node cycle (B -> C -> B) in the free list
	// must stop the walk and report Free_List_Disorder instead of looping forever.
	// Block stride for 32-byte payloads is 48 bytes (16-byte header + 32-byte payload).
	self_blocks := make([]Heap_Block, 6, context.temp_allocator)
	self_cycle := [?]Heap_Step {
		{operation = .Init, size = 4096},
		{operation = .Allocate, block = 0, size = 32},
		{operation = .Allocate, block = 1, size = 32},
		{operation = .Allocate, block = 2, size = 32},
		{operation = .Allocate, block = 3, size = 32},
		{operation = .Release, block = 0},
		{operation = .Release, block = 2},
		// Block 0 payload[0] holds &block2; copy it into block 2 payload[0] (offset 96): 0 -> 2 -> 2.
		{operation = .Copy_Word, from_block = 1, block = 0, offset = 96, source = 0},
		// Releasing block 1 would coalesce with next = block 2: must refuse before mutating live_bytes.
		{operation = .Release, block = 1},
		{operation = .Allocate, block = 4, size = 64},
		{operation = .Check},
	}
	outcomes, answer = heap_run(loaded, arena, self_cycle[:], self_blocks)
	if !expect_success(t, answer) {
		return
	}
	testing.expect_value(t, outcomes[7].status, Heap_Step_Status.Done)
	testing.expect_value(t, outcomes[8].status, Heap_Step_Status.Refused)
	testing.expect_value(t, outcomes[8].live_bytes, outcomes[7].live_bytes)
	testing.expect_value(t, outcomes[9].status, Heap_Step_Status.Refused)
	testing.expect_value(t, outcomes[10].fault, Heap_Fault.Free_List_Disorder)

	two_blocks := make([]Heap_Block, 7, context.temp_allocator)
	two_cycle := [?]Heap_Step {
		{operation = .Init, size = 4096},
		{operation = .Allocate, block = 0, size = 32},
		{operation = .Allocate, block = 1, size = 32},
		{operation = .Allocate, block = 2, size = 32},
		{operation = .Allocate, block = 3, size = 32},
		{operation = .Allocate, block = 4, size = 32},
		{operation = .Allocate, block = 5, size = 32},
		{operation = .Release, block = 0},
		{operation = .Release, block = 2},
		{operation = .Release, block = 4},
		// Free list is 0 -> 2 -> 4 -> NULL; copy 0's link (&block2) into block 4 (offset 192): 0 -> 2 -> 4 -> 2.
		{operation = .Copy_Word, from_block = 1, block = 0, offset = 192, source = 0},
		{operation = .Allocate, block = 6, size = 64},
		{operation = .Release, block = 5},
		{operation = .Check},
	}
	outcomes, answer = heap_run(loaded, arena, two_cycle[:], two_blocks)
	if !expect_success(t, answer) {
		return
	}
	testing.expect_value(t, outcomes[10].status, Heap_Step_Status.Done)
	testing.expect_value(t, outcomes[11].status, Heap_Step_Status.Refused)
	testing.expect_value(t, outcomes[12].status, Heap_Step_Status.Refused)
	testing.expect_value(t, outcomes[12].live_bytes, outcomes[10].live_bytes)
	testing.expect_value(t, outcomes[13].fault, Heap_Fault.Free_List_Disorder)
}

@(test)
thin_libc_heap_keeps_contents_under_random_work :: proc(t: ^testing.T) {
	loaded, ok := load_module(t)
	if !ok {
		return
	}
	defer unload_module(loaded)
	STEP_COUNT :: 20000
	arena := make([]u8, 1 << 20)
	defer delete(arena)
	steps := make([dynamic]Heap_Step)
	defer delete(steps)
	append(&steps, Heap_Step{operation = .Init, size = i64(len(arena))})
	// Each allocation takes a new block, so a block that the heap refused is
	// never confused with an older one.
	blocks := make([]Heap_Block, STEP_COUNT)
	defer delete(blocks)
	live := make([dynamic]u32)
	defer delete(live)
	next_block: u32
	generator := Generator{0x5eed_0003}
	for step in 0 ..< STEP_COUNT {
		choice := next_below(&generator, 10)
		if choice < 5 || len(live) == 0 {
			append(&steps, Heap_Step{operation = .Allocate, block = next_block, size = i64(next_below(&generator, 3000)), pattern = u8(next_word(&generator))})
			append(&live, next_block)
			next_block += 1
		} else {
			index := int(next_below(&generator, u64(len(live))))
			block := live[index]
			append(&steps, Heap_Step{operation = .Verify, block = block})
			if choice < 8 {
				append(&steps, Heap_Step{operation = .Release, block = block})
				unordered_remove(&live, index)
			} else {
				append(&steps, Heap_Step{operation = .Resize, block = block, size = i64(next_below(&generator, 6000)), pattern = u8(next_word(&generator))})
			}
		}
		if step % 97 == 0 {
			append(&steps, Heap_Step{operation = .Check})
		}
	}
	for block in live {
		append(&steps, Heap_Step{operation = .Release, block = block})
	}
	append(&steps, Heap_Step{operation = .Check})
	outcomes, answer := heap_run(loaded, arena, steps[:], blocks)
	if !expect_success(t, answer) {
		return
	}
	refused := 0
	for outcome, index in outcomes {
		switch outcome.status {
		case .Done:
		case .Refused:
			refused += 1
			// Only a request of new memory may be refused.
			if steps[index].operation != .Allocate && steps[index].operation != .Resize {
				testing.expectf(t, false, "step %d: a %v was refused", index, steps[index].operation)
				return
			}
		case .Content_Lost, .Outside_Arena:
			testing.expectf(t, false, "step %d: a %v gives %v", index, steps[index].operation, outcome.status)
			return
		}
		if outcome.fault != .None {
			testing.expectf(t, false, "step %d: the check of the heap gives %v", index, outcome.fault)
			return
		}
	}
	last := outcomes[len(outcomes) - 1]
	testing.expect_value(t, last.live_bytes, 0)
	testing.expect_value(t, last.top, 0)
	testing.expect_value(t, last.refused_releases, 0)
	fmt.printfln("c_programs: heap of 1 MiB, %d steps, peak %d bytes, %d refused requests", len(steps), last.peak_bytes, refused)
}

@(test)
thin_libc_sorts_as_the_reference :: proc(t: ^testing.T) {
	loaded, ok := load_module(t)
	if !ok {
		return
	}
	defer unload_module(loaded)
	generator := Generator{0x5eed_0004}
	for count in ([?]int{0, 1, 2, 3, 10, 1000, 4097}) {
		for shape in 0 ..< 4 {
			values := make([]i64, count, context.temp_allocator)
			for &value, index in values {
				switch shape {
				case 0:
					value = i64(next_word(&generator))
				case 1:
					value = i64(next_below(&generator, 4)) - 2
				case 2:
					value = i64(index)
				case 3:
					value = i64(count - index)
				}
			}
			if count > 1 {
				values[count / 2] = min(i64)
				values[0] = max(i64)
			}
			expected := slice.clone(values, context.temp_allocator)
			slice.sort(expected)
			answer := call(loaded, "call_sort_integers", word_of(rows_place(values, count)))
			expect_success(t, answer)
			testing.expect_value(t, answer.value, i64(count))
			testing.expectf(t, slice.equal(values, expected), "qsort of %d values of shape %d", count, shape)
		}
	}
	// Rows that name no memory.
	no_memory := new(type_of(rows_place([]i64{})^), context.temp_allocator)
	no_memory^ = {address = 0, count = 3, capacity = 3}
	expect_refusal(t, call(loaded, "call_sort_integers", word_of(no_memory)), .Argument_Refused, .Bad_Address, 1)
	// A place that holds more rows than its capacity is refused.
	three := [?]i64{3, 2, 1}
	over := rows_place(three[:], 3)
	over.count = 4
	answer := call(loaded, "call_sort_integers", word_of(over))
	expect_refusal(t, answer, .Argument_Refused, .Bad_Address, 1)
	testing.expect_value(t, answer.error.limit, 3)
	testing.expect_value(t, three, [3]i64{3, 2, 1})
	// A place whose rows wrap the address space is refused.
	wrap := new(type_of(no_memory^), context.temp_allocator)
	wrap^ = {address = max(u64) - 7, count = 2, capacity = 2}
	expect_refusal(t, call(loaded, "call_sort_integers", word_of(wrap)), .Argument_Refused, .Bad_Address, 1)
}

// The deepest jump that the export takes (JUMP_DEPTH_LIMIT of programs/entry.c).
JUMP_DEPTH_LIMIT :: 5000

@(test)
thin_libc_jumps_back_through_frames :: proc(t: ^testing.T) {
	loaded, ok := load_module(t)
	if !ok {
		return
	}
	defer unload_module(loaded)
	// A depth or a value past its bound is refused before any frame.
	for depth in ([?]i64{-1, JUMP_DEPTH_LIMIT + 1, max(i64), min(i64)}) {
		answer := call(loaded, "call_jump", u64(depth), 5)
		testing.expectf(t, expect_refusal(t, answer, .Argument_Refused, .Bad_Value, 1), "the depth %d must be refused", depth)
		testing.expect_value(t, answer.error.limit, JUMP_DEPTH_LIMIT)
	}
	for value in ([?]i64{i64(max(i32)) + 1, i64(min(i32)) - 1}) {
		expect_refusal(t, call(loaded, "call_jump", 3, u64(value)), .Argument_Refused, .Bad_Value, 2)
	}
	for depth in ([?]u64{0, 1, 2, 17, 500, JUMP_DEPTH_LIMIT}) {
		answer := call(loaded, "call_jump", depth, 5)
		testing.expectf(t, answer.outcome == .Succeeded && answer.value == 5000, "longjmp from %d frames down gives %v", depth, answer)
	}
	// longjmp with 0 makes setjmp give 1, as C asks.
	testing.expect_value(t, call(loaded, "call_jump", 3, 0).value, 1000)
	testing.expect_value(t, call(loaded, "call_jump", 3, transmute(u64)i64(-2)).value, -2000)
	// The module still runs after the jumps: its stack and its registers are whole.
	testing.expect_value(t, call(loaded, "call_jump", 1, 9).value, 9000)
}

// The rows of the stream exports (c_programs.manifest).
Stream_Write_Summary :: struct {
	written: u64,
	error:   u8,
	_:       [7]u8,
}
#assert(size_of(Stream_Write_Summary) == 16)

Stream_Read_Summary :: struct {
	byte_sum:   u64,
	line_count: u64,
}
#assert(size_of(Stream_Read_Summary) == 16)

// The most repeats of a stream write (STREAM_REPEAT_LIMIT of programs/entry.c).
STREAM_REPEAT_LIMIT :: 4096

stream_write :: proc(loaded: Loaded_Module, text: string, repeat: i64, buffer: []u8) -> (summary: Stream_Write_Summary, answer: Call_Answer) {
	rows: [1]Stream_Write_Summary
	answer = call(loaded, "call_stream_write", text_word(text), u64(repeat), word_of(bytes_place(buffer)), word_of(rows_place(rows[:])))
	return rows[0], answer
}

stream_read :: proc(loaded: Loaded_Module, text: string) -> (summary: Stream_Read_Summary, answer: Call_Answer) {
	rows: [1]Stream_Read_Summary
	answer = call(loaded, "call_stream_read_lines", word_of(bytes_place(transmute([]u8)text, len(text))), word_of(rows_place(rows[:])))
	return rows[0], answer
}

@(test)
thin_libc_memory_streams_hold_their_bounds :: proc(t: ^testing.T) {
	loaded, ok := load_module(t)
	if !ok {
		return
	}
	defer unload_module(loaded)
	buffer: [16]u8
	slice.fill(buffer[:], 0xaa)
	// The border: a repeat past its bound, a summary with no room, a text past
	// its bound. Nothing is written.
	for repeat in ([?]i64{-1, STREAM_REPEAT_LIMIT + 1, min(i64)}) {
		_, answer := stream_write(loaded, "abc", repeat, buffer[:10])
		testing.expectf(t, expect_refusal(t, answer, .Argument_Refused, .Bad_Value, 2), "the repeat %d must be refused", repeat)
	}
	no_room: [0]Stream_Write_Summary
	answer := call(loaded, "call_stream_write", text_word("abc"), 1, word_of(bytes_place(buffer[:10])), word_of(rows_place(no_room[:])))
	expect_refusal(t, answer, .Budget_Or_Capacity_Exhausted, .Too_Small, 4)
	_, answer = stream_write(loaded, strings.repeat("x", TEXT_BYTE_LIMIT + 1, context.temp_allocator), 1, buffer[:10])
	expect_refusal(t, answer, .Argument_Refused, .Too_Long, 1)
	testing.expect(t, slice.all_of(buffer[:], 0xaa), "a refused write changes no byte")

	summary: Stream_Write_Summary
	summary, answer = stream_write(loaded, "abc", 3, buffer[:10])
	expect_success(t, answer)
	testing.expect_value(t, summary, Stream_Write_Summary{written = 9})
	testing.expect_value(t, string(buffer[:9]), "abcabcabc")
	// A write past the capacity writes what fits and sets the error.
	summary, answer = stream_write(loaded, "abc", 4, buffer[:10])
	testing.expect_value(t, summary, Stream_Write_Summary{written = 10, error = 1})
	testing.expect_value(t, answer.value, 10)
	testing.expect_value(t, string(buffer[:10]), "abcabcabca")
	testing.expect_value(t, buffer[10], 0xaa)
	summary, _ = stream_write(loaded, "abc", 1, buffer[:0])
	testing.expect_value(t, summary, Stream_Write_Summary{written = 0, error = 1})
	summary, _ = stream_write(loaded, "", 5, buffer[:10])
	testing.expect_value(t, summary, Stream_Write_Summary{})
	summary, answer = stream_write(loaded, "ab", STREAM_REPEAT_LIMIT, make([]u8, 2 * STREAM_REPEAT_LIMIT, context.temp_allocator))
	testing.expect_value(t, summary, Stream_Write_Summary{written = 2 * STREAM_REPEAT_LIMIT})

	text := "hello\nworld\n\na line of more than fifteen bytes\nlast"
	sum: u64
	for byte in transmute([]u8)text {
		sum += u64(byte)
	}
	read: Stream_Read_Summary
	read, answer = stream_read(loaded, text)
	expect_success(t, answer)
	testing.expect_value(t, read, Stream_Read_Summary{byte_sum = sum, line_count = 4})
	testing.expect_value(t, answer.value, i64(sum))
	read, answer = stream_read(loaded, "")
	expect_success(t, answer)
	testing.expect_value(t, read, Stream_Read_Summary{})
	// Bytes that name no memory are refused.
	no_memory := new(type_of(bytes_place(buffer[:])^), context.temp_allocator)
	no_memory^ = {address = 0, count = 5, capacity = 5}
	rows: [1]Stream_Read_Summary
	expect_refusal(t, call(loaded, "call_stream_read_lines", word_of(no_memory), word_of(rows_place(rows[:]))), .Argument_Refused, .Bad_Address, 1)
	// A program has no path: each name is refused.
	for name in ([?]string{"source.c", "", "/etc/passwd", "include/stddef.h"}) {
		answer = call(loaded, "call_open_by_name", text_word(name))
		testing.expectf(t, answer.outcome == .Succeeded && answer.value == 1, "fopen(%q) must be refused with ENOENT", name)
	}
	expect_refusal(t, call(loaded, "call_open_by_name", text_word(strings.repeat("n", TEXT_BYTE_LIMIT + 1, context.temp_allocator))), .Argument_Refused, .Too_Long, 1)
}

// The members of the enum Math_Operation of c_programs.manifest.
Math_Operation :: enum u64 {
	Floor          = 1,
	Ceil           = 2,
	Trunc          = 3,
	Fabs           = 4,
	Fmod           = 5,
	Sqrt           = 6,
	Ldexp          = 7,
	Frexp_Fraction = 8,
	Frexp_Exponent = 9,
	Exp            = 10,
	Log            = 11,
	Log2           = 12,
	Log10          = 13,
	Pow            = 14,
	Sin            = 15,
	Cos            = 16,
	Tan            = 17,
	Asin           = 18,
	Acos           = 19,
	Atan           = 20,
	Atan2          = 21,
}

// math_bits gives the result of call_math, which takes each operation of the enum.
math_bits :: proc(loaded: Loaded_Module, operation: Math_Operation, left_bits: u64, right_bits: u64) -> u64 {
	answer := call(loaded, "call_math", u64(operation), left_bits, right_bits)
	fmt.assertf(answer.outcome == .Succeeded, "call_math %v refused: %v", operation, answer.error)
	return u64(answer.value)
}

@(test)
thin_libc_math_matches_the_c_library_of_the_host :: proc(t: ^testing.T) {
	loaded, ok := load_module(t)
	if !ok {
		return
	}
	defer unload_module(loaded)
	generator := Generator{0x5eed_0005}
	values := make([dynamic]u64, context.temp_allocator)
	append(&values, ..double_edges())
	for _ in 0 ..< 3000 {
		append(&values, next_word(&generator))
	}
	same :: proc(expected: f64, found_bits: u64) -> bool {
		if expected != expected {
			return (found_bits >> 52) & 0x7ff == 0x7ff && found_bits & 0xfffffffffffff != 0
		}
		return transmute(u64)expected == found_bits
	}
	Check :: struct {
		operation: Math_Operation,
		right:     i64,
		expected:  f64,
	}
	for bits, index in values {
		value := transmute(f64)bits
		other_bits := values[(index * 7 + 3) % len(values)]
		other := transmute(f64)other_bits
		exponent := i64(next_below(&generator, 2300)) - 1150
		frexp_exponent: i32
		frexp_fraction := libc.frexp(value, &frexp_exponent)
		checks := [?]Check {
			{.Floor, 0, libc.floor(value)},
			{.Ceil, 0, libc.ceil(value)},
			{.Trunc, 0, libc.trunc(value)},
			{.Fabs, 0, libc.fabs(value)},
			{.Fmod, i64(other_bits), libc.fmod(value, other)},
			{.Sqrt, 0, libc.sqrt(value)},
			{.Ldexp, exponent, libc.ldexp(value, i32(exponent))},
			{.Frexp_Fraction, 0, frexp_fraction},
		}
		for check in checks {
			found := math_bits(loaded, check.operation, bits, u64(check.right))
			testing.expectf(t, same(check.expected, found), "%v of %x (%x): the host gives %x, the thin libc %x", check.operation, bits, check.right, transmute(u64)check.expected, found)
		}
		if value == value && value - value == 0 {
			testing.expect_value(t, i64(math_bits(loaded, .Frexp_Exponent, bits, 0)), i64(frexp_exponent))
		}
	}
	// fmod with a large ratio and with subnormals is exact.
	pairs := [?][2]f64{{1e300, 3}, {-1e300, 3}, {5e-324, 3e-324}, {1.7976931348623157e308, 4.9e-324}, {7, -2}, {-7, 2}, {0, 1}, {1, 1e-300}}
	for pair in pairs {
		found := math_bits(loaded, .Fmod, transmute(u64)pair[0], transmute(u64)pair[1])
		testing.expectf(t, same(libc.fmod(pair[0], pair[1]), found), "fmod(%v, %v)", pair[0], pair[1])
	}
	// A word that names no operation is refused at the border.
	for word in ([?]u64{0, 22, 255, max(u64)}) {
		answer := call(loaded, "call_math", word, 0, 0)
		testing.expectf(t, expect_refusal(t, answer, .Argument_Refused, .Bad_Value, 1), "the operation %d must be refused", word)
		testing.expect_value(t, u64(answer.error.value), word)
		testing.expect_value(t, answer.error.operation, 6)
	}
	// The exponent of ldexp is an int of C.
	expect_refusal(t, call(loaded, "call_math", u64(Math_Operation.Ldexp), transmute(u64)f64(1), u64(i64(max(i32)) + 1)), .Argument_Refused, .Bad_Value, 3)
}
