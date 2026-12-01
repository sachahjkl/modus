#+build !freestanding
#+build !modus
package plans_recipes

import "core:os"
import "core:slice"
import "core:testing"
import "modus:contract/blake3"
import module "modus:contract/module"
import "modus:contract/object_cache"

// stage_test_seed gives the module file of the bootstrap seed from its text:
// the pairs of digits outside a comment. The tests run from the root of the
// repository.
@(private = "file")
stage_test_seed :: proc(t: ^testing.T) -> (file: []u8, ok: bool) {
	text, error := os.read_entire_file("src/bootstrap/hex0/hex0.hex0", context.temp_allocator)
	if !testing.expect(t, error == nil, "the text of the seed is missing") {
		return nil, false
	}
	bytes := make([dynamic]u8, context.temp_allocator)
	comment, have_high := false, false
	high: u8
	for character in text {
		if comment {
			comment = character != '\n'
			continue
		}
		digit: u8
		switch character {
		case '#', ';':
			comment = true
			continue
		case '0' ..= '9':
			digit = character - '0'
		case 'A' ..= 'F':
			digit = character - 'A' + 10
		case 'a' ..= 'f':
			digit = character - 'a' + 10
		case:
			continue
		}
		if have_high {
			append(&bytes, high << 4 | digit)
		}
		high = digit
		have_high = !have_high
	}
	return bytes[:], true
}

@(private = "file")
stage_test_sandbox :: proc() -> (sandbox: Builder_Sandbox_Spec) {
	sandbox.builder_hash = stage_builder_hash()
	sandbox.output_kind = .Blob
	sandbox.inputs_read_only = true
	sandbox.output_store_empty = true
	stage_test_input(&sandbox, "source", .Blob)
	stage_test_input(&sandbox, STAGE_INPUT_NAME, .Blob)
	return
}

@(private = "file")
stage_test_input :: proc(sandbox: ^Builder_Sandbox_Spec, name: string, kind: object_cache.Cache_Object_Kind) {
	input := &sandbox.inputs[sandbox.input_count]
	copy(input.name_bytes[:], name)
	input.name_length = u8(len(name))
	input.kind = kind
	input.hash = blake3.hash(transmute([]u8)name)
	sandbox.input_count += 1
}

@(test)
stage_builder_hash_is_its_own :: proc(t: ^testing.T) {
	testing.expect(t, stage_builder_hash() != inputs_tree_builder_hash())
	testing.expect(t, stage_builder_hash() != guest_builder_hash())
	testing.expect(t, stage_builder_hash() == blake3.derive_key(STAGE_BUILDER_DOMAIN, nil))
}

// Each input that a recipe of the stage builder must not have is refused,
// edges first; the recipe that it takes is last.
@(test)
stage_inputs_check_refuses_each_wrong_recipe :: proc(t: ^testing.T) {
	stage, refusal := stage_inputs_check(nil)
	testing.expect_value(t, refusal, Recipe_Refusal.Builder_Failed)

	sandbox := stage_test_sandbox()
	sandbox.builder_hash = inputs_tree_builder_hash()
	_, refusal = stage_inputs_check(&sandbox)
	testing.expect_value(t, refusal, Recipe_Refusal.Builder_Needs_Sandbox)

	sandbox = stage_test_sandbox()
	sandbox.allow_network = true
	_, refusal = stage_inputs_check(&sandbox)
	testing.expect_value(t, refusal, Recipe_Refusal.Sandbox_Violation)
	sandbox = stage_test_sandbox()
	sandbox.inputs_read_only = false
	_, refusal = stage_inputs_check(&sandbox)
	testing.expect_value(t, refusal, Recipe_Refusal.Sandbox_Violation)
	sandbox = stage_test_sandbox()
	sandbox.arguments_length = 1
	_, refusal = stage_inputs_check(&sandbox)
	testing.expect_value(t, refusal, Recipe_Refusal.Sandbox_Violation)

	sandbox = stage_test_sandbox()
	sandbox.output_kind = .Tree
	_, refusal = stage_inputs_check(&sandbox)
	testing.expect_value(t, refusal, Recipe_Refusal.Bad_Output_Kind)
	for word in ([?]u8{0, 3, 255}) {
		sandbox = stage_test_sandbox()
		(^u8)(&sandbox.output_kind)^ = word
		_, refusal = stage_inputs_check(&sandbox)
		testing.expectf(t, refusal == .Bad_Output_Kind, "the output kind word %d is taken", word)
	}

	sandbox = stage_test_sandbox()
	sandbox.input_count = MAX_RECIPE_INPUTS + 1
	_, refusal = stage_inputs_check(&sandbox)
	testing.expect_value(t, refusal, Recipe_Refusal.Too_Many_Inputs)

	// No input stage, and an input stage that is a tree.
	sandbox = {}
	sandbox.builder_hash = stage_builder_hash()
	sandbox.output_kind = .Blob
	sandbox.inputs_read_only = true
	sandbox.output_store_empty = true
	_, refusal = stage_inputs_check(&sandbox)
	testing.expect_value(t, refusal, Recipe_Refusal.Not_A_Stage)
	stage_test_input(&sandbox, "source", .Blob)
	_, refusal = stage_inputs_check(&sandbox)
	testing.expect_value(t, refusal, Recipe_Refusal.Not_A_Stage)
	stage_test_input(&sandbox, STAGE_INPUT_NAME, .Tree)
	_, refusal = stage_inputs_check(&sandbox)
	testing.expect_value(t, refusal, Recipe_Refusal.Not_A_Stage)

	// A text that is a tree, or whose kind word names no kind.
	sandbox = stage_test_sandbox()
	stage_test_input(&sandbox, "tree", .Tree)
	_, refusal = stage_inputs_check(&sandbox)
	testing.expect_value(t, refusal, Recipe_Refusal.Bad_Input_Kind)
	sandbox = stage_test_sandbox()
	(^u8)(&sandbox.inputs[0].kind)^ = 0
	_, refusal = stage_inputs_check(&sandbox)
	testing.expect_value(t, refusal, Recipe_Refusal.Bad_Input_Kind)

	// A stage with no text, then the recipe of the form: the index of the
	// input stage.
	sandbox = {}
	sandbox.builder_hash = stage_builder_hash()
	sandbox.output_kind = .Blob
	sandbox.inputs_read_only = true
	sandbox.output_store_empty = true
	stage_test_input(&sandbox, STAGE_INPUT_NAME, .Blob)
	stage, refusal = stage_inputs_check(&sandbox)
	testing.expect_value(t, refusal, Recipe_Refusal.None)
	testing.expect_value(t, stage, 0)
	sandbox = stage_test_sandbox()
	stage, refusal = stage_inputs_check(&sandbox)
	testing.expect_value(t, refusal, Recipe_Refusal.None)
	testing.expect_value(t, stage, 1)
}

// A module that is not of the stage form is refused: each field of the
// description of its export that the form fixes, changed alone.
@(test)
stage_export_refuses_each_other_form :: proc(t: ^testing.T) {
	seed, ok := stage_test_seed(t)
	if !ok {
		return
	}
	export, is_stage := stage_export(seed)
	testing.expect(t, is_stage, "the seed is not of the stage form")
	testing.expect_value(t, export, 1)
	testing.expect(t, !is_stage_of(nil), "no file is a stage")
	testing.expect(t, !is_stage_of(seed[:47]), "a part of a header is a stage")

	functions := module.table(seed, .Functions)
	record := functions.offset + u64(functions.record_size)
	Change :: struct {
		offset: u64,
		value:  u8,
		why:    string,
	}
	changes := [?]Change {
		{0, 'X', "another magic"},
		{u64(offset_of(module.Header, entry_export)), 1, "an entry"},
		{record + u64(offset_of(module.Function, parameter_count)), 2, "two parameters"},
		{record + u64(offset_of(module.Function, parameter_count)), 4, "four parameters"},
		{record + u64(offset_of(module.Function, result)), u8(module.Type.Text), "a Text result"},
		{record + u64(offset_of(module.Function, result)), 99, "a result that names no type"},
		{record + u64(offset_of(module.Function, parameters)), u8(module.Type.Text), "a Text source"},
		{record + u64(offset_of(module.Function, parameters)) + 1, u8(module.Type.Table), "a Table output"},
		{record + u64(offset_of(module.Function, parameters)) + 2, u8(module.Type.Text), "a Text work"},
		{record + u64(offset_of(module.Function, parameter_directions)), u8(module.Direction.Change), "a source that changes"},
		{record + u64(offset_of(module.Function, parameter_directions)) + 1, u8(module.Direction.Read), "an output that reads"},
		{record + u64(offset_of(module.Function, parameter_directions)) + 2, u8(module.Direction.Read), "a work that reads"},
		{record + u64(offset_of(module.Function, parameter_directions)) + 2, 9, "a direction that names none"},
	}
	for change in changes {
		damaged := slice.clone(seed, context.temp_allocator)
		damaged[change.offset] = change.value
		testing.expectf(t, !is_stage_of(damaged), "a module with %s is a stage", change.why)
	}
	// Two exports, read from the count of the table Exports.
	exports := module.table(seed, .Exports)
	directory := u64(size_of(module.Header)) + u64(module.Table_Kind.Exports) * size_of(module.Table_Entry)
	damaged := slice.clone(seed, context.temp_allocator)
	damaged[directory + u64(offset_of(module.Table_Entry, count))] = 3
	testing.expect(t, exports.count == 2 && !is_stage_of(damaged), "a module with two exports is a stage")
}

@(private = "file")
is_stage_of :: proc(file: []u8) -> bool {
	_, ok := stage_export(file)
	return ok
}
