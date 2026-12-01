package plans_recipes

// The stage builder (src/md/features/bootstrap.md, "The stage form"): a
// recipe of it runs one stage of the bootstrap chain. Its input "stage" is
// the module of the stage, and its other inputs, joined in the order of
// their names, are the text that the stage reads. The service recipes runs
// the module in a call host with no grant and no clock, and keeps the output
// of the stage as one blob.

import "modus:contract/blake3"
import module "modus:contract/module"
import "modus:contract/object_cache"

STAGE_BUILDER_DOMAIN :: "modus builder stage v1"

// The name of the input that holds the module of the stage.
STAGE_INPUT_NAME :: "stage"

// stage_builder_hash gives the builder hash of the stage builder. It is no
// module: the service runs the module of the input "stage", so a stage that
// an earlier recipe built is an input as any other, and a realisation names
// it.
stage_builder_hash :: proc "contextless" () -> blake3.Hash {
	return blake3.derive_key(STAGE_BUILDER_DOMAIN, nil)
}

// stage_inputs_check checks a recipe of the stage builder before any start:
// the sandbox of a builder, no argument, a Blob output, an input "stage"
// that is a Blob, and each other input a Blob. It gives the index of the
// input "stage". A recipe of another builder is refused with
// Builder_Needs_Sandbox.
stage_inputs_check :: proc "contextless" (sandbox: ^Builder_Sandbox_Spec) -> (stage: int, refusal: Recipe_Refusal) {
	if sandbox == nil {
		return -1, .Builder_Failed
	}
	if sandbox.builder_hash != stage_builder_hash() {
		return -1, .Builder_Needs_Sandbox
	}
	if sandbox.allow_network || sandbox.allow_root_ring || !sandbox.inputs_read_only || !sandbox.output_store_empty || sandbox.arguments_length != 0 {
		return -1, .Sandbox_Violation
	}
	// A sandbox made by hand can hold a word that names no kind.
	if kind, kind_ok := object_cache.cache_object_kind_of_word(u64(sandbox.output_kind)); !kind_ok || kind != .Blob {
		return -1, .Bad_Output_Kind
	}
	if sandbox.input_count > MAX_RECIPE_INPUTS {
		return -1, .Too_Many_Inputs
	}
	stage = -1
	for index in 0 ..< int(sandbox.input_count) {
		input := &sandbox.inputs[index]
		kind, kind_ok := object_cache.cache_object_kind_of_word(u64(input.kind))
		if string(input.name_bytes[:min(int(input.name_length), len(input.name_bytes))]) == STAGE_INPUT_NAME {
			if !kind_ok || kind != .Blob {
				return -1, .Not_A_Stage
			}
			stage = index
		} else if !kind_ok || kind != .Blob {
			return -1, .Bad_Input_Kind
		}
	}
	if stage < 0 {
		return -1, .Not_A_Stage
	}
	return stage, .None
}

// stage_export gives the one export of a module of the stage form: a valid
// module with no entry and no import, whose one export is
// (source: Bytes Read, output: Bytes Append, work: Bytes Change) -> Integer,
// each parameter required. The export can give an error record: a stage
// that can refuse its text or its work size gives its call outcome with it.
// ok is false for each other file.
stage_export :: proc "contextless" (file: []u8) -> (export: u32, ok: bool) {
	if module.validate(file) != .None {
		return 0, false
	}
	head, _ := module.header(file)
	if head.entry_export != 0 || module.count(file, .Imports) > 1 || module.count(file, .Exports) != 2 {
		return 0, false
	}
	function := module.function(file, 1) or_return
	if function.parameter_count != 3 {
		return 0, false
	}
	result, result_ok := module.function_result_type(function)
	if !result_ok || result != .Integer {
		return 0, false
	}
	directions := [3]module.Direction{.Read, .Append, .Change}
	for index in 0 ..< 3 {
		type, type_ok := module.function_parameter_type(function, index)
		direction, direction_ok := module.function_parameter_direction(function, index)
		need, need_ok := module.parameter_need_of_word(function.parameter_needs[index])
		if !type_ok || type != .Bytes || !direction_ok || direction != directions[index] || !need_ok || need != .Required {
			return 0, false
		}
	}
	return 1, true
}
