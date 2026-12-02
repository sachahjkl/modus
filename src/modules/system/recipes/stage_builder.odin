// The stage builder (src/md/features/bootstrap.md, "The stage form"): a
// recipe whose builder is plans_recipes.stage_builder_hash() runs the module
// of its input "stage" in a call host with no grant and no clock, as the
// native C builder runs c_compiler. The other inputs, joined in the order of
// their names, are the text that the stage reads, and its output is one
// blob.
//
// Each build makes new memory objects for the module, the text and the
// output: a memory object of an earlier build would give the call host of
// one recipe the bytes of another.
package recipes_service

import "internal:recipes/recipes_core"
import "modus:contract/blake3"
import "modus:contract/builder"
import "modus:contract/call_outcome"
import "modus:contract/errors"
import "modus:contract/isolated"
import module "modus:contract/module"
import op "modus:contract/operation"
import pr "modus:contract/plans_recipes"
import "driver:storage_port"
import "modus:system"

// Plan value: the text of one stage, the sum of its inputs. The largest text
// of the chain is a source of a C compiler with its library, under 1 MiB;
// the bound is the bound of an object that put_memory takes, so a text that
// a principal put whole is a text that a stage reads.
STAGE_TEXT_BYTES_MOST :: recipes_core.PUT_MEMORY_BYTES_MOST

// Plan value: the first memory of the output, for each byte of the text, and
// at least 64 KiB. hex0 gives a third of its text, a compiler of the chain
// up to about four times its text. A stage that gives more says its count,
// and the service calls it a second time with memory of that count: the
// stage is a pure function, so the second call gives the same bytes.
STAGE_OUTPUT_BYTES_FOR_EACH_TEXT_BYTE :: 4
STAGE_OUTPUT_FIRST_BYTES_LEAST :: 64 * 1024

// Plan value: the caller-lent work buffer for scratch tables and bump arenas
// of a stage (src/md/features/bootstrap.md, "The stage form"). Sixteen times
// the text, at least 256 KiB (covers hex1's 2 KiB table and hex2's label
// list) and at most 16 MiB (fits within the budget of recipes).
STAGE_WORK_BYTES_FOR_EACH_TEXT_BYTE :: 16
STAGE_WORK_BYTES_LEAST :: u64(256 * 1024)
STAGE_WORK_BYTES_MOST :: u64(16 * 1024 * 1024)

// The memory of the stage build that runs. Its output is a view of the
// output memory, which stays mapped until the service kept it:
// stage_build_end ends it after the build.
Stage_Build :: struct {
	stage_memory:   system.Handle,
	text_memory:    system.Handle,
	work_memory:    system.Handle,
	output_memory:  system.Handle,
	output_address: rawptr,
}

stage_build: Stage_Build

// stage_build_end unmaps and closes the memory of the last stage build.
stage_build_end :: proc "contextless" () {
	if stage_build.output_address != nil {
		system.memory_unmap(stage_build.output_address)
	}
	for handle in ([?]system.Handle{stage_build.stage_memory, stage_build.text_memory, stage_build.work_memory, stage_build.output_memory}) {
		if handle != 0 {
			system.close(handle)
		}
	}
	stage_build = {}
}

// stage_object_size gives the bytes of an input object: a module of the boot
// image, or an object of the place of the objects.
@(private = "file")
stage_object_size :: proc "contextless" (hash: blake3.Hash) -> (size: u64, refusal: pr.Recipe_Refusal) {
	if bytes, in_image := boot_image_module_of_hash(hash); in_image {
		return u64(len(bytes)), .None
	}
	name := hash_hex(hash)
	bytes, status := service_state.store.size(service_state.store.user, string(name[:]))
	if status == .Absent {
		return 0, .Input_Absent
	}
	if status != .Ok {
		return 0, .Store_Failed
	}
	return bytes, .None
}

// stage_object_read reads an input object into memory of its size, and
// checks that its bytes are its hash: the place of the objects is written
// by many parties.
@(private = "file")
stage_object_read :: proc "contextless" (hash: blake3.Hash, into: []u8) -> pr.Recipe_Refusal {
	if bytes, in_image := boot_image_module_of_hash(hash); in_image {
		if len(bytes) != len(into) {
			return .Store_Damaged
		}
		copy(into, bytes)
		return .None
	}
	name := hash_hex(hash)
	count, status := storage_port.read_large(&service_state.store, string(name[:]), into)
	if status == .Absent {
		return .Input_Absent
	}
	if status != .Ok || count != len(into) {
		return .Store_Failed
	}
	if blake3.hash(into) != hash {
		return .Store_Damaged
	}
	return .None
}

// stage_memory_make makes and maps a new memory object of at least size
// bytes, and at least one page.
@(private = "file")
stage_memory_make :: proc "contextless" (size: u64) -> (memory: system.Handle, bytes: []u8, refusal: pr.Recipe_Refusal) {
	pages := max((size + system.PAGE_SIZE - 1) / system.PAGE_SIZE, 1)
	status: call_outcome.Call_Outcome
	if memory, status = system.memory_create(pages); status != .Succeeded {
		return 0, nil, .Memory_Past_Bound
	}
	address, map_status := system.memory_map(memory, {.Write})
	if map_status != .Succeeded {
		system.close(memory)
		return 0, nil, .Memory_Past_Bound
	}
	return memory, ([^]u8)(address)[:pages * system.PAGE_SIZE], .None
}

// stage_builder_invoke runs one recipe of the stage builder: the checks of
// the recipe, the module and the text in memory, then the call of the
// stage in a call host. It gives a view of the output, or the cause of its
// refusal.
stage_builder_invoke :: proc "contextless" (sandbox: ^pr.Builder_Sandbox_Spec) -> (payload: []u8, refusal: pr.Recipe_Refusal) {
	stage_build_end()
	stage_index: int
	if stage_index, refusal = pr.stage_inputs_check(sandbox); refusal != .None {
		return nil, refusal
	}
	host_file := system.image_find(builder_image, "host")
	if len(host_file) == 0 {
		return nil, .Builder_Needs_Sandbox
	}

	// The module of the stage, checked before its text is read.
	stage_hash := sandbox.inputs[stage_index].hash
	stage_size: u64
	if stage_size, refusal = stage_object_size(stage_hash); refusal != .None {
		return nil, refusal
	}
	if stage_size == 0 || stage_size > recipes_core.OUTPUT_BYTES_MOST {
		return nil, .Not_A_Stage
	}
	stage_bytes: []u8
	if stage_build.stage_memory, stage_bytes, refusal = stage_memory_make(stage_size); refusal != .None {
		return nil, refusal
	}
	stage_file := stage_bytes[:stage_size]
	refusal = stage_object_read(stage_hash, stage_file)
	export, is_stage := pr.stage_export(stage_file)
	if refusal == .None && !is_stage {
		refusal = .Not_A_Stage
	}
	defer system.memory_unmap(raw_data(stage_bytes))
	if refusal != .None {
		return nil, refusal
	}

	// The text: the other inputs, in the order of their names.
	order: [pr.MAX_RECIPE_INPUTS]int
	order_count := 0
	for index in 0 ..< int(sandbox.input_count) {
		if index == stage_index {
			continue
		}
		at := order_count
		for at > 0 && stage_input_name(sandbox, index) < stage_input_name(sandbox, order[at - 1]) {
			order[at] = order[at - 1]
			at -= 1
		}
		order[at] = index
		order_count += 1
	}
	sizes: [pr.MAX_RECIPE_INPUTS]u64
	text_size := u64(0)
	for index in order[:order_count] {
		if sizes[index], refusal = stage_object_size(sandbox.inputs[index].hash); refusal != .None {
			return nil, refusal
		}
		if sizes[index] > STAGE_TEXT_BYTES_MOST - text_size {
			return nil, .Input_Too_Large
		}
		text_size += sizes[index]
	}
	text_bytes: []u8
	if stage_build.text_memory, text_bytes, refusal = stage_memory_make(text_size); refusal != .None {
		return nil, refusal
	}
	defer system.memory_unmap(raw_data(text_bytes))
	at := u64(0)
	for index in order[:order_count] {
		if refusal = stage_object_read(sandbox.inputs[index].hash, text_bytes[at:][:sizes[index]]); refusal != .None {
			return nil, refusal
		}
		at += sizes[index]
	}
	text := text_bytes[:text_size]

	// The call, then a second one when the first memory was too small.
	work_capacity := min(max(text_size * STAGE_WORK_BYTES_FOR_EACH_TEXT_BYTE, STAGE_WORK_BYTES_LEAST), STAGE_WORK_BYTES_MOST)
	capacity := min(max(text_size * STAGE_OUTPUT_BYTES_FOR_EACH_TEXT_BYTE, STAGE_OUTPUT_FIRST_BYTES_LEAST), recipes_core.OUTPUT_BYTES_MOST)
	for attempt in 0 ..< 2 {
		work_bytes: []u8
		if stage_build.work_memory, work_bytes, refusal = stage_memory_make(work_capacity); refusal != .None {
			return nil, refusal
		}
		system.memory_unmap(raw_data(work_bytes))
		output_bytes: []u8
		if stage_build.output_memory, output_bytes, refusal = stage_memory_make(capacity); refusal != .None {
			return nil, refusal
		}
		stage_build.output_address = raw_data(output_bytes)
		count: u64
		if count, refusal = stage_call(sandbox, host_file, stage_file, export, text, output_bytes, work_bytes); refusal != .None {
			return nil, refusal
		}
		if count <= u64(len(output_bytes)) {
			return output_bytes[:count], .None
		}
		system.memory_unmap(stage_build.output_address)
		system.close(stage_build.output_memory)
		system.close(stage_build.work_memory)
		stage_build.output_address, stage_build.output_memory, stage_build.work_memory = nil, 0, 0
		if attempt == 1 || count > recipes_core.OUTPUT_BYTES_MOST {
			return nil, .Output_Too_Large
		}
		capacity = count
	}
	return nil, .Output_Too_Large
}

@(private = "file")
stage_input_name :: proc "contextless" (sandbox: ^pr.Builder_Sandbox_Spec, index: int) -> string {
	input := &sandbox.inputs[index]
	return string(input.name_bytes[:min(int(input.name_length), len(input.name_bytes))])
}

// stage_call starts a call host of the stage with no grant and no clock,
// calls its export once with the text, the output memory and a fresh zeroed
// work memory, and ends the call host. It gives the count of the output that
// the stage gave: the whole answer, also past the capacity.
@(private = "file")
stage_call :: proc "contextless" (sandbox: ^pr.Builder_Sandbox_Spec, host_file: []u8, stage_file: []u8, export: u32, text: []u8, output: []u8, work: []u8) -> (count: u64, refusal: pr.Recipe_Refusal) {
	values: [op.CONTEXT_VALUES]u64
	seed := builder.seed_values(sandbox.recipe_hash)
	for index in 0 ..< op.CONTEXT_VALUE_SEED_COUNT {
		values[op.CONTEXT_VALUE_SEED + index] = seed[index]
	}
	values[op.CONTEXT_VALUE_SEED_STRENGTH] = u64(op.Seed_Strength.None)
	added := system.Call_Host_Context{pages = c_builder_host_pages(), no_clock = true}
	load_error: module.Load_Error
	connection, start_status := system.call_host_start_from_memory(host_file, stage_build.stage_memory, stage_file, "stage", values, &load_error, added = &added)
	if start_status != .Succeeded {
		system.log_fact(.Warning, Builder_Not_Started{status = u64(start_status), stage = u64(load_error.stage)})
		return 0, .Builder_Failed
	}
	defer system.call_connection_end(&connection)
	arguments := [3]isolated.Argument {
		{table = {records = text, count = u64(len(text)), memory_handle = u64(stage_build.text_memory)}},
		{table = {records = output, count = 0, memory_handle = u64(stage_build.output_memory)}},
		{table = {records = work, count = u64(len(work)), memory_handle = u64(stage_build.work_memory)}},
	}
	error: errors.Error_Record
	deadline := system.time() + builder.BUILD_TIME_BOUND_MILLISECONDS
	_, outcome := system.call_isolated(&connection, stage_file, export, arguments[:], &error, keep_memory_objects = true, deadline = deadline)
	switch {
	case outcome == .Succeeded:
		return arguments[1].table.count, .None
	case outcome == .Deadline_Passed_During_The_Call:
		return 0, .Builder_Timed_Out
	}
	system.log_fact(.Info, Builder_Call_Ended{outcome = call_outcome.Call_Outcome_Word(outcome), result = 0, kind = error.kind})
	return 0, .Builder_Failed
}