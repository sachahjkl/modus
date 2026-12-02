package lex_cli

import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"
import "modus:contract/blake3"
import "modus:contract/declaration_eval"
import "modus:contract/value_kinds"
import "modustool:foundation"

// The canonical output that the writer of the test gives: a header with
// the status Ok, then the value that write puts.
@(private = "file")
canonical_of :: proc(write: proc(writer: ^declaration_eval.Output_Writer)) -> []u8 {
	buffer := make([]u8, 64 * 1024, context.temp_allocator)
	writer := declaration_eval.output_writer_start(buffer, {status = .Ok})
	write(&writer)
	assert(!writer.overflow)
	return buffer[:writer.written]
}

@(private = "file")
form_of :: proc(output: []u8, form: Value_Form) -> (text: string, problem: string) {
	builder := strings.builder_make(context.temp_allocator)
	problem = lex_write_output(&builder, output, form)
	return strings.to_string(builder), problem
}

@(private = "file")
json_of_source :: proc(t: ^testing.T, source: string, location := #caller_location) -> (text: string, refusal: string) {
	output, evaluation_refusal := foundation.lex_evaluate_source("test.lex", source, ".", context.temp_allocator)
	if evaluation_refusal != "" {
		return "", evaluation_refusal
	}
	written, problem := form_of(output, .Json)
	testing.expect_value(t, problem, "", loc = location)
	return written, ""
}

@(test)
lex_json_empty_values :: proc(t: ^testing.T) {
	text, refusal := json_of_source(t, "{ list = [], record = {}, text = \"\" }")
	testing.expect_value(t, refusal, "")
	testing.expect_value(t, text, `{"list":[],"record":{},"text":""}`)
	text, refusal = json_of_source(t, "{}")
	testing.expect_value(t, text, "{}")
	text, refusal = json_of_source(t, "[]")
	testing.expect_value(t, text, "[]")
	text, refusal = json_of_source(t, "\"\"")
	testing.expect_value(t, text, `""`)
}

@(test)
lex_json_integer_bound :: proc(t: ^testing.T) {
	cases := [?]struct {
		value: i64,
		json:  string,
	}{
		{0, "0"},
		{1, "1"},
		{-1, "-1"},
		{JSON_EXACT_INTEGER_MOST, "9007199254740991"},
		{-JSON_EXACT_INTEGER_MOST, "-9007199254740991"},
		{JSON_EXACT_INTEGER_MOST + 1, `{"$integer":"9007199254740992"}`},
		{-JSON_EXACT_INTEGER_MOST - 1, `{"$integer":"-9007199254740992"}`},
		{max(i64), `{"$integer":"9223372036854775807"}`},
		{min(i64), `{"$integer":"-9223372036854775808"}`},
	}
	for entry in cases {
		@(static) value_of_case: i64
		value_of_case = entry.value
		output := canonical_of(proc(writer: ^declaration_eval.Output_Writer) {
			declaration_eval.output_write_integer(writer, value_of_case)
		})
		text, problem := form_of(output, .Json)
		testing.expect_value(t, problem, "")
		testing.expect_value(t, text, entry.json)
		// The tagged form reads back to the same integer.
		parsed, parse_error := json.parse_string(text, parse_integers = true, allocator = context.temp_allocator)
		testing.expect_value(t, parse_error, nil)
		#partial switch read in parsed {
		case json.Integer:
			testing.expect_value(t, i64(read), entry.value)
		case json.Object:
			digits, is_text := read["$integer"].(json.String)
			testing.expect(t, is_text)
			testing.expect_value(t, digits, fmt.tprintf("%d", entry.value))
		case:
			testing.fail_now(t, "an integer is neither a number nor a tagged integer")
		}
	}
	// The Lex source gives the same forms.
	text, refusal := json_of_source(t, "[9007199254740991, 9007199254740992, -9223372036854775807 - 1]")
	testing.expect_value(t, refusal, "")
	testing.expect_value(t, text, `[9007199254740991,{"$integer":"9007199254740992"},{"$integer":"-9223372036854775808"}]`)
}

@(test)
lex_json_integer_with_unit_keeps_its_unit :: proc(t: ^testing.T) {
	text, refusal := json_of_source(t, "[0 bytes, 64 MiB, 2048 pages, 3 blocks, 1 KiB, 120 ms, 5 s, 7 ns, 9 us]")
	testing.expect_value(t, refusal, "")
	testing.expect_value(t, text, `[{"$integer":"0","$unit":"bytes"},{"$integer":"64","$unit":"MiB"},{"$integer":"2048","$unit":"pages"},{"$integer":"3","$unit":"blocks"},{"$integer":"1","$unit":"KiB"},{"$integer":"120","$unit":"ms"},{"$integer":"5","$unit":"s"},{"$integer":"7","$unit":"ns"},{"$integer":"9","$unit":"us"}]`)
	// A unit that the contract does not name is refused by the reader.
	output := canonical_of(proc(writer: ^declaration_eval.Output_Writer) {
		declaration_eval.output_write_u8(writer, u8(declaration_eval.Value_Tag.Integer_Unit))
		declaration_eval.output_write_u8(writer, u8(value_kinds.Value_Kind.Size))
		declaration_eval.output_write_u8(writer, u8(max(value_kinds.Size_Unit)) + 1)
		declaration_eval.output_write_i64(writer, 1)
	})
	_, problem := form_of(output, .Json)
	testing.expect(t, problem != "")
}

@(test)
lex_json_text_escapes :: proc(t: ^testing.T) {
	builder := strings.builder_make(context.temp_allocator)
	original := "q\"b\\n\nr\rt\tz\x00o\x01u\x1f\x7f é 中 \u2028\u2029 $"
	// "<", ">" and "&" are escaped too, so that a page can hold the JSON.
	markup_builder := strings.builder_make(context.temp_allocator)
	write_text(&markup_builder, "<a&b>", .Json)
	testing.expect_value(t, strings.to_string(markup_builder), "\"\\u003ca\\u0026b\\u003e\"")
	write_text(&builder, original, .Json)
	written := strings.to_string(builder)
	testing.expect_value(t, written, "\"q\\\"b\\\\n\\nr\\u000dt\\u0009z\\u0000o\\u0001u\\u001f\\u007f é 中 \\u2028\\u2029 $\"")
	// A JSON reader gives back the same bytes.
	parsed, parse_error := json.parse_string(written, allocator = context.temp_allocator)
	testing.expect_value(t, parse_error, nil)
	read, is_text := parsed.(json.String)
	testing.expect(t, is_text)
	testing.expect_value(t, read, original)
	// The Lex notation escapes "$", which starts an interpolation.
	strings.builder_reset(&builder)
	write_text(&builder, "a\"b\\c$d", .Lex)
	testing.expect_value(t, strings.to_string(builder), `"a\"b\\c\$d"`)
	// A text of the evaluator goes through the same writer.
	text, refusal := json_of_source(t, `"quote \" backslash \\ é"`)
	testing.expect_value(t, refusal, "")
	testing.expect_value(t, text, `"quote \" backslash \\ é"`)
}

@(test)
lex_json_tagged_kinds :: proc(t: ^testing.T) {
	text, refusal := json_of_source(t, "{ member = .Read, hash = blake3:1111111111111111111111111111111111111111111111111111111111111111, grant = store(\"kernel\", .Write | .Read), one = store(\"x\", .Read), integer = \"5\" }")
	testing.expect_value(t, refusal, "")
	testing.expect_value(t, text, `{"grant":{"$store":{"name":"kernel","rights":["Read","Write"]}},"hash":{"$hash":"blake3:1111111111111111111111111111111111111111111111111111111111111111"},"integer":"5","member":{"$member":"Read"},"one":{"$store":{"name":"x","rights":["Read"]}}}`)

	output := canonical_of(proc(writer: ^declaration_eval.Output_Writer) {
		hash: blake3.Hash
		for &byte_value, index in hash {
			byte_value = u8(index)
		}
		declaration_eval.output_write_u8(writer, u8(declaration_eval.Value_Tag.List))
		declaration_eval.output_write_u32(writer, 5)
		declaration_eval.output_write_tree(writer, hash)
		declaration_eval.output_write_module_ref(writer, hash)
		declaration_eval.output_write_follow_ref(writer, hash, "gui")
		declaration_eval.output_write_u8(writer, u8(declaration_eval.Value_Tag.Recipe_Ref))
		declaration_eval.output_write_bytes(writer, hash[:])
		declaration_eval.output_write_bytes(writer, hash[:])
		declaration_eval.output_write_string(writer, "")
		declaration_eval.output_write_boolean(writer, false)
		declaration_eval.output_write_u8(writer, u8(declaration_eval.Value_Tag.Plan))
		declaration_eval.output_write_u8(writer, u8(declaration_eval.Value_Tag.Lexicon))
		declaration_eval.output_write_u8(writer, u8(declaration_eval.Value_Tag.Record))
		declaration_eval.output_write_u32(writer, 0)
	})
	_, validate_refusal := declaration_eval.output_validate(output)
	testing.expect_value(t, validate_refusal, declaration_eval.Output_Refusal.None)
	hex := "000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f"
	json_text, problem := form_of(output, .Json)
	testing.expect_value(t, problem, "")
	testing.expect_value(t, json_text, strings.concatenate({
		`[{"$tree":"blake3:`, hex, `"},{"$module":"blake3:`, hex, `"},{"$follow":{"name":"gui","publisher":"blake3:`, hex,
		`"}},{"$recipe":{"arguments":false,"builder":"blake3:`, hex, `","recipe":"blake3:`, hex, `"}},{"$plan":{"$lexicon":{}}}]`,
	}, context.temp_allocator))
	_, parse_error := json.parse_string(json_text, allocator = context.temp_allocator)
	testing.expect_value(t, parse_error, nil)
	lex_text, lex_problem := form_of(output, .Lex)
	testing.expect_value(t, lex_problem, "")
	testing.expect_value(t, lex_text, strings.concatenate({
		"[tree(blake3:", hex, "), module(blake3:", hex, "), follow(publisher = blake3:", hex, ", name = \"gui\"), recipe(blake3:", hex,
		", builder = blake3:", hex, ", arguments = false), plan lexicon {}]",
	}, context.temp_allocator))
}

@(test)
lex_json_refuses_what_has_no_form :: proc(t: ^testing.T) {
	_, refusal := json_of_source(t, "{ f = (x) => x }")
	testing.expect(t, strings.contains(refusal, "has no written form"), refusal)
	// A field name that is not a Lex name would meet a tag: refused.
	output := canonical_of(proc(writer: ^declaration_eval.Output_Writer) {
		declaration_eval.output_write_u8(writer, u8(declaration_eval.Value_Tag.Record))
		declaration_eval.output_write_u32(writer, 1)
		declaration_eval.output_write_string(writer, "$hash")
		declaration_eval.output_write_boolean(writer, true)
	})
	_, problem := form_of(output, .Json)
	testing.expect_value(t, problem, "the record field \"$hash\" is not a Lex name")
	// An unknown tag, a cut value and bytes past the value are refused.
	unknown_tag := canonical_of(proc(writer: ^declaration_eval.Output_Writer) {
		declaration_eval.output_write_u8(writer, 0xEE)
	})
	_, problem = form_of(unknown_tag, .Json)
	testing.expect(t, problem != "")
	cut := canonical_of(proc(writer: ^declaration_eval.Output_Writer) {
		declaration_eval.output_write_u8(writer, u8(declaration_eval.Value_Tag.Integer))
		declaration_eval.output_write_u8(writer, 1)
	})
	_, problem = form_of(cut, .Json)
	testing.expect(t, problem != "")
	trailing := canonical_of(proc(writer: ^declaration_eval.Output_Writer) {
		declaration_eval.output_write_boolean(writer, true)
		declaration_eval.output_write_boolean(writer, true)
	})
	_, problem = form_of(trailing, .Json)
	testing.expect_value(t, problem, "the canonical output has bytes after its value")
	bad_boolean := canonical_of(proc(writer: ^declaration_eval.Output_Writer) {
		declaration_eval.output_write_u8(writer, u8(declaration_eval.Value_Tag.Boolean))
		declaration_eval.output_write_u8(writer, 2)
	})
	_, problem = form_of(bad_boolean, .Json)
	testing.expect(t, problem != "")
	// A refusal is not a value.
	refusal_buffer: [64]u8
	written, _ := declaration_eval.output_write_refusal(refusal_buffer[:], .Type_Error, 0, 1, 1, "")
	_, problem = form_of(refusal_buffer[:written], .Json)
	testing.expect_value(t, problem, "the canonical output holds a refusal, not a value")
}

@(test)
lex_json_depth_at_the_bound :: proc(t: ^testing.T) {
	@(static) list_levels: int
	for levels in ([?]int{declaration_eval.OUTPUT_DEPTH_LIMIT - 1, declaration_eval.OUTPUT_DEPTH_LIMIT}) {
		list_levels = levels
		output := canonical_of(proc(writer: ^declaration_eval.Output_Writer) {
			for _ in 0 ..< list_levels {
				declaration_eval.output_write_u8(writer, u8(declaration_eval.Value_Tag.List))
				declaration_eval.output_write_u32(writer, 1)
			}
			declaration_eval.output_write_integer(writer, 7)
		})
		text, problem := form_of(output, .Json)
		if levels < declaration_eval.OUTPUT_DEPTH_LIMIT {
			testing.expect_value(t, problem, "")
			testing.expect_value(t, text, strings.concatenate({strings.repeat("[", levels, context.temp_allocator), "7", strings.repeat("]", levels, context.temp_allocator)}, context.temp_allocator))
			_, parse_error := json.parse_string(text, allocator = context.temp_allocator)
			testing.expect_value(t, parse_error, nil)
		} else {
			testing.expect_value(t, problem, "the value nests deeper than 64 levels")
		}
	}
}

@(test)
lex_json_round_trip_of_a_record :: proc(t: ^testing.T) {
	text, refusal := json_of_source(t, "{ name = \"a \\\"b\\\" é\", count = 3, flags = [true, false], inner = { z = 1, a = [] } }")
	testing.expect_value(t, refusal, "")
	parsed, parse_error := json.parse_string(text, parse_integers = true, allocator = context.temp_allocator)
	testing.expect_value(t, parse_error, nil)
	root := parsed.(json.Object)
	testing.expect_value(t, root["name"].(json.String), "a \"b\" é")
	testing.expect_value(t, root["count"].(json.Integer), 3)
	testing.expect_value(t, len(root["flags"].(json.Array)), 2)
	testing.expect_value(t, root["flags"].(json.Array)[1].(json.Boolean), false)
	// The fields come in the byte order of their names.
	testing.expect_value(t, text, `{"count":3,"flags":[true,false],"inner":{"a":[],"z":1},"name":"a \"b\" é"}`)
}

@(test)
lex_eval_imports_from_the_folder_only :: proc(t: ^testing.T) {
	dir := "build/test_lex_cli_eval"
	testing.expect(t, foundation.reset_folder(dir))
	defer _ = os.remove_all(dir)
	main_path := foundation.join(dir, "/main.lex")
	testing.expect(t, os.write_entire_file(foundation.join(dir, "/part.lex"), transmute([]u8)string("{ b = 2, a = 1 }\n")) == nil)
	testing.expect(t, os.write_entire_file(main_path, transmute([]u8)string("{ part = import(\"part.lex\") }\n")) == nil)
	text, problem := lex_eval_text(main_path, .Json, context.temp_allocator)
	testing.expect_value(t, problem, "")
	testing.expect_value(t, text, "{\"part\":{\"a\":1,\"b\":2}}\n")
	text, problem = lex_eval_text(main_path, .Lex, context.temp_allocator)
	testing.expect_value(t, text, "{ part = { a = 1, b = 2 } }\n")

	escape_path := foundation.join(dir, "/escape.lex")
	testing.expect(t, os.write_entire_file(escape_path, transmute([]u8)string("import(\"../part.lex\")\n")) == nil)
	_, problem = lex_eval_text(escape_path, .Json, context.temp_allocator)
	testing.expect(t, problem != "", "an import out of the folder is refused")
	missing_path := foundation.join(dir, "/missing.lex")
	testing.expect(t, os.write_entire_file(missing_path, transmute([]u8)string("import(\"absent.lex\")\n")) == nil)
	_, problem = lex_eval_text(missing_path, .Json, context.temp_allocator)
	testing.expect(t, strings.contains(problem, "not in the folder"), problem)
	here_path := foundation.join(dir, "/here.lex")
	testing.expect(t, os.write_entire_file(here_path, transmute([]u8)string("{ source = here() }\n")) == nil)
	_, problem = lex_eval_text(here_path, .Json, context.temp_allocator)
	testing.expect(t, problem != "", "here() has no value on the host")
	_, problem = lex_eval_text(foundation.join(dir, "/absent.lex"), .Json, context.temp_allocator)
	testing.expect(t, strings.contains(problem, "was not read"), problem)
}

@(test)
lex_eval_usage_refusals :: proc(t: ^testing.T) {
	testing.expect_value(t, run_lex_cli({"eval"}), foundation.EXIT_USAGE)
	testing.expect_value(t, run_lex_cli({"eval", "--json"}), foundation.EXIT_USAGE)
	testing.expect_value(t, run_lex_cli({"eval", "--yaml", "a.lex"}), foundation.EXIT_USAGE)
	// One file and one field path: a third word is refused.
	testing.expect_value(t, run_lex_cli({"eval", "a.lex", "outputs", "b.lex"}), foundation.EXIT_USAGE)
}
