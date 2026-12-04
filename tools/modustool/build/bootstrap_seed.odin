// The bootstrap seed (src/md/features/bootstrap.md, "The seed, and who runs
// it"): the module hex0, whose source is a commented text of hexadecimal in
// src/bootstrap/hex0. The tool reads that text into the module file, then
// runs the module on its own source: the module must give its own bytes. A
// reader of the source checks each byte; the run checks that the code and
// the text agree.
package build

import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "modus:contract/blake3"
import "modus:contract/call_outcome"
import "modus:contract/errors"
import module "modus:contract/module"
import pr "modus:contract/plans_recipes"
import "modustool:foundation"

BOOTSTRAP_SEED_SOURCE :: "src/bootstrap/hex0/hex0.hex0"
BOOTSTRAP_SEED_NAME :: "hex0"
BOOTSTRAP_HEX1_SOURCE :: "src/bootstrap/hex1/hex1.hex0"
BOOTSTRAP_HEX2_SOURCE :: "src/bootstrap/hex2/hex2.hex1"
BOOTSTRAP_MODULE_HEADER_HEX2 :: "src/bootstrap/hex2/module-amd64.hex2"
BOOTSTRAP_M0_SOURCE :: "src/bootstrap/M0/M0.hex2"

// Plan value: host work buffer size when building bootstrap chain stages on
// the host (matches STAGE_WORK_BYTES_LEAST in recipes/stage_builder.odin).
BOOTSTRAP_HOST_WORK_BYTES :: 256 * 1024

// hex0_text_bytes is the reader of the tool for the text of hex0: each pair
// of hexadecimal digits outside a comment is one byte, a comment runs from
// '#' or ';' to the end of its line, and each other byte is no part of the
// file. A digit without its pair at the end is no byte. It is the rule of
// the seed, written a second time in another language, so that the file of
// the seed does not come from the seed alone.
hex0_text_bytes :: proc(text: []u8, allocator := context.allocator) -> []u8 {
	bytes := make([dynamic]u8, 0, len(text) / 2, allocator)
	in_comment := false
	high: u8
	have_high := false
	for character in text {
		if in_comment {
			in_comment = character != '\n'
			continue
		}
		digit: u8
		switch character {
		case '#', ';':
			in_comment = true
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
		} else {
			high = digit
		}
		have_high = !have_high
	}
	return bytes[:]
}

// Stage_Run is the answer of one call of a stage on the host: the call
// outcome (Succeeded for a stage with no error record), the error record on
// failure, the integer result, and the count of the output after the call.
Stage_Run :: struct {
	outcome: call_outcome.Call_Outcome,
	error:   errors.Error_Record,
	answer:  u64,
	count:   u64,
}

// SysV AMD64 pair returned in (rax, rdx) by an export that carries an error
// record (src/md/api/call_outcome.md, "Where the outcome is").
@(private = "file")
Stage_Error_Answer :: struct {
	outcome: u64,
	answer:  u64,
}

// stage_run_on_host loads a stage module in this tool, with the loader code
// of the system, and calls its one export once: source is lent to read,
// output to append from output_count, and work to change. The memory of the
// module is fresh for each call, so no call sees the state of another.
stage_run_on_host :: proc(stage: []u8, source: []u8, output: []u8, work: []u8 = nil, output_count: u64 = 0) -> (run: Stage_Run, problem: string) {
	when ODIN_ARCH != .amd64 {
		return {}, "a stage runs on an x86-64 host only"
	} else {
		export_index, is_stage := pr.stage_export(stage)
		if !is_stage {
			return {}, "the module is not of the stage form"
		}
		function, _ := module.function(stage, export_index)
		head, _ := module.header(stage)
		memory, memory_error := virtual.reserve_and_commit(uint(head.memory_size))
		if memory_error != nil {
			return {}, "the host gave no memory for the module"
		}
		defer virtual.release(raw_data(memory), uint(head.memory_size))
		module.copy_segments(stage, memory)
		if module.rebase(stage, memory, uintptr(raw_data(memory))) != .None {
			return {}, "the rebase of the module failed"
		}
		for index in 1 ..< module.count(stage, .Segments) {
			segment, _ := module.record(stage, .Segments, index, module.Segment)
			if .Execute in segment.flags && !virtual.protect(&memory[segment.memory_offset], uint(segment.memory_size), {.Read, .Execute}) {
				return {}, "the host refused to make the code executable"
			}
		}
		address, _ := module.export_address(stage, uintptr(raw_data(memory)), export_index)
		source_place := module.Table_Place{address = u64(uintptr(raw_data(source))), count = u64(len(source)), capacity = u64(len(source))}
		output_place := module.Table_Place{address = u64(uintptr(raw_data(output))), count = output_count, capacity = u64(len(output))}
		work_place := module.Table_Place{address = u64(uintptr(raw_data(work))), count = u64(len(work)), capacity = u64(len(work))}
		if function.error_record == 0 {
			entry := (proc "c" (source, output, work: ^module.Table_Place) -> u64)(rawptr(address))
			answer := entry(&source_place, &output_place, &work_place)
			return {outcome = .Succeeded, answer = answer, count = output_place.count}, ""
		}
		err: errors.Error_Record
		entry := (proc "c" (source, output, work: ^module.Table_Place, err: ^errors.Error_Record) -> Stage_Error_Answer)(rawptr(address))
		raw := entry(&source_place, &output_place, &work_place, &err)
		outcome, unreadable := call_outcome.outcome_of_word(raw.outcome)
		if unreadable.kind != 0 {
			err = unreadable
		}
		return {outcome = outcome, error = err, answer = outcome == .Succeeded ? raw.answer : 0, count = output_place.count}, ""
	}
}

// first_different_offset gives the first offset where two byte sequences
// differ: the length of the shorter one when one is the start of the other.
first_different_offset :: proc(first, second: []u8) -> int {
	for index in 0 ..< min(len(first), len(second)) {
		if first[index] != second[index] {
			return index
		}
	}
	return min(len(first), len(second))
}

// Bootstrap_Seed is the seed that the tool read and checked.
Bootstrap_Seed :: struct {
	source:     []u8,
	file:       []u8,
	code_bytes: u64,
}

// bootstrap_seed_read reads the source of the seed, gives the module file
// that the reader of the tool makes of it, and checks that the module, run
// on its own source, gives its own bytes and nothing more.
bootstrap_seed_read :: proc(allocator := context.allocator) -> (seed: Bootstrap_Seed, ok: bool) {
	source, read_error := os.read_entire_file(BOOTSTRAP_SEED_SOURCE, allocator)
	if read_error != nil {
		fmt.eprintfln("modustool: cannot read %s: %v", BOOTSTRAP_SEED_SOURCE, read_error)
		return {}, false
	}
	file := hex0_text_bytes(source, allocator)
	if problem := bootstrap_seed_check(source, file); problem != "" {
		fmt.eprintfln("modustool: %s: %s", BOOTSTRAP_SEED_SOURCE, problem)
		return {}, false
	}
	for index in 1 ..< module.count(file, .Segments) {
		segment, _ := module.record(file, .Segments, index, module.Segment)
		if .Execute in segment.flags {
			seed.code_bytes += segment.file_size
		}
	}
	seed.source = source
	seed.file = file
	return seed, true
}

// bootstrap_seed_check says why a seed file does not give itself from its
// source, or "".
bootstrap_seed_check :: proc(source: []u8, file: []u8) -> string {
	if error := module.validate(file); error != .None {
		return fmt.tprintf("the module is not valid: %v", error)
	}
	// One byte of room past the file: a seed that writes more than its
	// file is caught, and not cut to the size of the file.
	output := make([]u8, len(file) + 1, context.temp_allocator)
	run, problem := stage_run_on_host(file, source, output)
	if problem != "" {
		return problem
	}
	if run.answer != u64(len(file)) || run.count != u64(len(file)) {
		return fmt.tprintf("the seed gives %d bytes of its source, and its file has %d", run.answer, len(file))
	}
	if at := first_different_offset(output[:len(file)], file); at < len(file) {
		return fmt.tprintf("the seed gives another byte than its file at the offset %d", at)
	}
	return ""
}

// bootstrap_seed_write writes the module file of the seed into the folder
// of the modules, after its check, and prints its measure.
bootstrap_seed_write :: proc() -> bool {
	seed := bootstrap_seed_read(context.temp_allocator) or_return
	path := foundation.module_path(BOOTSTRAP_SEED_NAME)
	if error := os.write_entire_file(path, seed.file); error != nil {
		fmt.eprintfln("modustool: cannot write %s: %v", path, error)
		return false
	}
	hash := blake3.hash(seed.file)
	fmt.printf("modustool: the seed hex0: %d bytes, %d of code, gives its own bytes; hash ", len(seed.file), seed.code_bytes)
	for value in hash {
		fmt.printf("%02x", value)
	}
	fmt.println()
	return true
}

// bootstrap_seed_source_description reads the export description of the
// bootstrap seed directly from its module file so the reference site renders
// hex0 without an Odin package to parse.
bootstrap_seed_source_description :: proc(about: string) -> (description: Source_Description, ok: bool) {
	seed := bootstrap_seed_read(context.temp_allocator) or_return
	export_index, is_stage := pr.stage_export(seed.file)
	if !is_stage {
		return {}, false
	}
	function, fn_ok := module.function(seed.file, export_index)
	if !fn_ok {
		return {}, false
	}
	count := int(function.parameter_count)
	parameters := make([]module.Type, count, context.temp_allocator)
	names := make([]string, count, context.temp_allocator)
	directions := make([]module.Direction, count, context.temp_allocator)
	details := make([]u32, count, context.temp_allocator)
	needs := make([]module.Parameter_Need, count, context.temp_allocator)
	for index in 0 ..< count {
		parameters[index], _ = module.function_parameter_type(function, index)
		names[index] = module.string_at(seed.file, function.parameter_names[index], u32(function.parameter_name_counts[index]))
		directions[index], _ = module.function_parameter_direction(function, index)
		details[index] = function.parameter_details[index]
		needs[index], _ = module.parameter_need_of_word(function.parameter_needs[index])
	}
	result_type, _ := module.function_result_type(function)
	exports := make([]Export_Description, 1, context.temp_allocator)
	exports[0] = {
		name       = module.string_at(seed.file, function.name_offset, function.name_count),
		parameters = parameters,
		names      = names,
		result     = result_type,
		about      = about,
		details    = details,
		directions = directions,
		needs      = needs,
	}
	return {
		about    = about,
		exports  = exports,
		category = .Service,
	}, true
}
@(private = "file")
upstream_ensure_dir :: proc(work: string) -> bool {
	if os.is_dir(work) {
		return true
	}
	if err := os.make_directory_all(work); err != nil && !os.is_dir(work) {
		fmt.eprintfln("modustool: cannot create %s: %v", work, err)
		return false
	}
	return true
}

// upstream_hex0_run is the reference run of a text of hexadecimal: the
// upstream hex0-seed of stage0-posix (STAGE0_POSIX_SOURCE) runs on this host
// on the text AMD64/<name>, in the folder work, and gives what it wrote.
upstream_hex0_run :: proc(source_folder: string, name: string, work: string, allocator := context.allocator) -> (output: []u8, ok: bool) {
	seed, read_error := os.read_entire_file(foundation.join(source_folder, "/bootstrap-seeds/POSIX/AMD64/hex0-seed"), context.temp_allocator)
	if read_error != nil {
		fmt.eprintfln("modustool: the upstream hex0-seed is missing in %s: %v", source_folder, read_error)
		return nil, false
	}
	upstream_ensure_dir(work) or_return
	upstream := foundation.join(work, "/hex0-seed")
	if !os.exists(upstream) {
		if os.write_entire_file(upstream, seed) != nil || os.chmod(upstream, {.Read_User, .Write_User, .Execute_User}) != nil {
			fmt.eprintfln("modustool: cannot write %s", upstream)
			return nil, false
		}
	}
	output_path := foundation.join(work, "/", name, ".out")
	child, start_error := os.process_start({command = {upstream, foundation.join(source_folder, "/AMD64/", name), output_path}})
	if start_error != nil {
		fmt.eprintfln("modustool: the upstream hex0-seed did not start: %v", start_error)
		return nil, false
	}
	state, wait_error := os.process_wait(child)
	if wait_error != nil || !state.exited || state.exit_code != 0 {
		fmt.eprintfln("modustool: the upstream hex0-seed failed on %s", name)
		return nil, false
	}
	bytes, output_error := os.read_entire_file(output_path, allocator)
	if output_error != nil {
		fmt.eprintfln("modustool: cannot read %s: %v", output_path, output_error)
		return nil, false
	}
	return bytes, true
}

// bootstrap_stage_build runs stage on source on the host with a fresh zeroed
// work buffer, resizing the output buffer once if the first estimate was too
// small, and returns the exact output bytes.
bootstrap_stage_build :: proc(stage: []u8, source: []u8, work_bytes: int = 0, allocator := context.allocator) -> (output: []u8, ok: bool) {
	actual_work := work_bytes > 0 ? work_bytes : max(len(source) * 16, BOOTSTRAP_HOST_WORK_BYTES)
	capacity := max(len(source) * 2, 4096)
	for attempt in 0 ..< 2 {
		buf := make([]u8, capacity, allocator)
		work := make([]u8, actual_work, context.temp_allocator)
		run, problem := stage_run_on_host(stage, source, buf, work)
		if problem != "" || run.outcome != .Succeeded {
			fmt.eprintfln("modustool: bootstrap stage failed: problem=%q outcome=%v error=%v", problem, run.outcome, run.error)
			return nil, false
		}
		if run.answer <= u64(len(buf)) {
			return buf[:run.answer], true
		}
		if attempt == 1 {
			return nil, false
		}
		capacity = int(run.answer)
	}
	return nil, false
}

// upstream_hex1_run runs the upstream hex1 built by hex0-seed on AMD64/<name>
// and returns its exact output bytes.
upstream_hex1_run :: proc(source_folder: string, name: string, work: string, allocator := context.allocator) -> (output: []u8, ok: bool) {
	upstream_ensure_dir(work) or_return
	hex1_path := foundation.join(work, "/hex1")
	if !os.exists(hex1_path) {
		hex1_bin := upstream_hex0_run(source_folder, "hex1_AMD64.hex0", work, context.temp_allocator) or_return
		if os.write_entire_file(hex1_path, hex1_bin) != nil || os.chmod(hex1_path, {.Read_User, .Write_User, .Execute_User}) != nil {
			fmt.eprintfln("modustool: cannot write %s", hex1_path)
			return nil, false
		}
	}
	output_path := foundation.join(work, "/", name, ".hex1.out")
	child, start_error := os.process_start({command = {hex1_path, foundation.join(source_folder, "/AMD64/", name), output_path}})
	if start_error != nil {
		fmt.eprintfln("modustool: the upstream hex1 did not start: %v", start_error)
		return nil, false
	}
	state, wait_error := os.process_wait(child)
	if wait_error != nil || !state.exited || state.exit_code != 0 {
		fmt.eprintfln("modustool: the upstream hex1 failed on %s", name)
		return nil, false
	}
	bytes, output_error := os.read_entire_file(output_path, allocator)
	if output_error != nil {
		fmt.eprintfln("modustool: cannot read %s: %v", output_path, output_error)
		return nil, false
	}
	return bytes, true
}

// upstream_hex2_run runs the upstream hex2 built by upstream hex1 on the
// concatenation of AMD64/ELF-amd64.hex2 and AMD64/<name>, returning its exact
// output bytes.
upstream_hex2_run :: proc(source_folder: string, name: string, work: string, allocator := context.allocator) -> (output: []u8, ok: bool) {
	upstream_ensure_dir(work) or_return
	hex2_path := foundation.join(work, "/hex2")
	if !os.exists(hex2_path) {
		hex2_bin := upstream_hex1_run(source_folder, "hex2_AMD64.hex1", work, context.temp_allocator) or_return
		if os.write_entire_file(hex2_path, hex2_bin) != nil || os.chmod(hex2_path, {.Read_User, .Write_User, .Execute_User}) != nil {
			fmt.eprintfln("modustool: cannot write %s", hex2_path)
			return nil, false
		}
	}
	elf_header := foundation.read_file(foundation.join(source_folder, "/AMD64/ELF-amd64.hex2")) or_return
	body := foundation.read_file(foundation.join(source_folder, "/AMD64/", name)) or_return
	joined := make([]u8, len(elf_header) + len(body), context.temp_allocator)
	copy(joined, elf_header)
	copy(joined[len(elf_header):], body)
	joined_path := foundation.join(work, "/", name, ".joined.hex2")
	if os.write_entire_file(joined_path, joined) != nil {
		fmt.eprintfln("modustool: cannot write %s", joined_path)
		return nil, false
	}
	output_path := foundation.join(work, "/", name, ".hex2.out")
	child, start_error := os.process_start({command = {hex2_path, joined_path, output_path}})
	if start_error != nil {
		fmt.eprintfln("modustool: the upstream hex2 did not start: %v", start_error)
		return nil, false
	}
	state, wait_error := os.process_wait(child)
	if wait_error != nil || !state.exited || state.exit_code != 0 {
		fmt.eprintfln("modustool: the upstream hex2 failed on %s", name)
		return nil, false
	}
	bytes, output_error := os.read_entire_file(output_path, allocator)
	if output_error != nil {
		fmt.eprintfln("modustool: cannot read %s: %v", output_path, output_error)
		return nil, false
	}
	return bytes, true
}

// bootstrap_join_sources concatenates parts in order into one source slice for
// multi-input stages (such as module-amd64.hex2 + M0.hex2).
bootstrap_join_sources :: proc(parts: [][]u8, allocator := context.temp_allocator) -> []u8 {
	total := 0
	for part in parts {
		total += len(part)
	}
	joined := make([]u8, total, allocator)
	pos := 0
	for part in parts {
		copy(joined[pos:], part)
		pos += len(part)
	}
	return joined
}

// upstream_m0_run runs the upstream M0 built by upstream hex2 on AMD64/<name>
// and returns its exact hex2 output bytes.
upstream_m0_run :: proc(source_folder: string, name: string, work: string, allocator := context.allocator) -> (output: []u8, ok: bool) {
	upstream_ensure_dir(work) or_return
	m0_path := foundation.join(work, "/M0")
	if !os.exists(m0_path) {
		m0_bin := upstream_hex2_run(source_folder, "M0_AMD64.hex2", work, context.temp_allocator) or_return
		if os.write_entire_file(m0_path, m0_bin) != nil || os.chmod(m0_path, {.Read_User, .Write_User, .Execute_User}) != nil {
			fmt.eprintfln("modustool: cannot write %s", m0_path)
			return nil, false
		}
	}
	output_path := foundation.join(work, "/", name, ".m0.out")
	child, start_error := os.process_start({command = {m0_path, foundation.join(source_folder, "/AMD64/", name), output_path}})
	if start_error != nil {
		fmt.eprintfln("modustool: the upstream M0 did not start: %v", start_error)
		return nil, false
	}
	state, wait_error := os.process_wait(child)
	if wait_error != nil || !state.exited || state.exit_code != 0 {
		fmt.eprintfln("modustool: the upstream M0 failed on %s", name)
		return nil, false
	}
	bytes, output_error := os.read_entire_file(output_path, allocator)
	if output_error != nil {
		fmt.eprintfln("modustool: cannot read %s: %v", output_path, output_error)
		return nil, false
	}
	return bytes, true
}

// upstream_hex2_run_bytes runs the upstream hex2 on the concatenation of
// AMD64/ELF-amd64.hex2 and body_bytes, returning its exact ELF output bytes.
upstream_hex2_run_bytes :: proc(source_folder: string, label: string, body_bytes: []u8, work: string, allocator := context.allocator) -> (output: []u8, ok: bool) {
	upstream_ensure_dir(work) or_return
	hex2_path := foundation.join(work, "/hex2")
	if !os.exists(hex2_path) {
		hex2_bin := upstream_hex1_run(source_folder, "hex2_AMD64.hex1", work, context.temp_allocator) or_return
		if os.write_entire_file(hex2_path, hex2_bin) != nil || os.chmod(hex2_path, {.Read_User, .Write_User, .Execute_User}) != nil {
			fmt.eprintfln("modustool: cannot write %s", hex2_path)
			return nil, false
		}
	}
	elf_header := foundation.read_file(foundation.join(source_folder, "/AMD64/ELF-amd64.hex2")) or_return
	joined := bootstrap_join_sources({elf_header, body_bytes}, context.temp_allocator)
	joined_path := foundation.join(work, "/", label, ".joined.hex2")
	if os.write_entire_file(joined_path, joined) != nil {
		fmt.eprintfln("modustool: cannot write %s", joined_path)
		return nil, false
	}
	output_path := foundation.join(work, "/", label, ".elf.out")
	child, start_error := os.process_start({command = {hex2_path, joined_path, output_path}})
	if start_error != nil {
		fmt.eprintfln("modustool: the upstream hex2 did not start: %v", start_error)
		return nil, false
	}
	state, wait_error := os.process_wait(child)
	if wait_error != nil || !state.exited || state.exit_code != 0 {
		fmt.eprintfln("modustool: the upstream hex2 failed on %s", label)
		return nil, false
	}
	bytes, output_error := os.read_entire_file(output_path, allocator)
	if output_error != nil {
		fmt.eprintfln("modustool: cannot read %s: %v", output_path, output_error)
		return nil, false
	}
	return bytes, true
}
