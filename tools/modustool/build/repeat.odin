package build

import "modus:contract/blake3"
import module "modus:contract/module"
import "core:encoding/hex"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"
import "modustool:foundation"
import "modustool:resources"

// One source must give one module: the identity of a module is the hash of
// its content, so a build must be deterministic. Two commands check it:
// `check` builds everything a second time and compares; `repeat` builds
// again and again with no machine. Each compares the outputs of a build,
// not only the module: a difference in the LLVM IR or in the object is the
// early sign: once, each object differed while each module was the same.
// When an output differs, each distinct content stays in
// DIFFERENT_BUILDS_FOLDER with the name of the file, and the tool prints
// where the first difference is.

// No build resets this folder (a build resets the folder of the objects).
// Each `check` and each `repeat` empties it first.
DIFFERENT_BUILDS_FOLDER :: foundation.BUILD_FOLDER + "/different_builds"

// One file that a build writes, and what it is.
Build_Output :: struct {
	kind: string, // "module", "LLVM IR", "object", "debug object", "boot program"
	path: string,
}

// The outputs of one module: the module, and for an Odin module its LLVM IR,
// object and debug object.
module_build_outputs :: proc(build: foundation.Module_Description) -> []Build_Output {
	if build.target == .Hex0 {
		out := make([]Build_Output, 1, context.temp_allocator)
		out[0] = {kind = "module", path = fmt.aprintf("%s/%s.module", foundation.MODULE_BUILD_FOLDER, build.name)}
		return out
	}
	if formula_folder_is_native(build.source) || formula_module_selected(build.name) {
		out := make([]Build_Output, 2, context.temp_allocator)
		out[0] = {kind = "module", path = fmt.aprintf("%s/%s.module", foundation.MODULE_BUILD_FOLDER, build.name)}
		out[1] = {kind = "debug object", path = fmt.aprintf("%s/%s.debug", foundation.MODULE_BUILD_FOLDER, build.name)}
		return out
	}
	folder := fmt.aprintf("%s/%s", foundation.MODULE_BUILD_FOLDER, build.name)
	out := make([]Build_Output, 4, context.temp_allocator)
	out[0] = {kind = "module", path = fmt.aprintf("%s/%s.module", foundation.MODULE_BUILD_FOLDER, build.name)}
	out[1] = {kind = "LLVM IR", path = fmt.aprintf("%s/%s.ll", folder, build.name)}
	out[2] = {kind = "object", path = fmt.aprintf("%s/objects/%s.o", folder, build.name)}
	out[3] = {kind = "debug object", path = fmt.aprintf("%s/%s.debug", foundation.MODULE_BUILD_FOLDER, build.name)}
	return out
}

// The outputs of the boot program: the program, and the object that Odin made.
BOOT_PROGRAM_OUTPUTS :: [2]Build_Output{{kind = "boot program", path = BOOT_PROGRAM}, {kind = "object", path = BOOT_PROGRAM_OBJECT}}

boot_program_build_outputs :: proc() -> []Build_Output {
	if build_formula_boot || formula_folder_is_native(foundation.SOURCE_FOLDER_BOOT) {
		out := make([]Build_Output, 1, context.temp_allocator)
		out[0] = {kind = "boot program", path = BOOT_PROGRAM}
		return out
	}
	out := make([]Build_Output, len(BOOT_PROGRAM_OUTPUTS), context.temp_allocator)
	all := BOOT_PROGRAM_OUTPUTS
	copy(out, all[:])
	return out
}

// One output over several builds: each distinct content, in the order of its
// first build, and the count of builds that gave it.
Distinct_Results :: struct {
	owner:          string, // The module, or "boot".
	output:         Build_Output,
	contents:       [dynamic][]u8,
	builds_of_each: [dynamic]int,
}

// record_build_output reads the output after a build and adds it to the
// results. A new distinct content is kept as a file:
// DIFFERENT_BUILDS_FOLDER/<owner>/<file name>.variant_1 (the first
// content), .variant_2, ... The tool prints where it differs from the first
// content.
record_build_output :: proc(results: ^Distinct_Results, build_number: int) -> bool {
	bytes, err := os.read_entire_file(results.output.path, context.allocator)
	if err != nil {
		fmt.eprintfln("modustool: cannot read %s: %v", results.output.path, err)
		return false
	}
	for content, index in results.contents {
		if slice.equal(content, bytes) {
			results.builds_of_each[index] += 1
			delete(bytes)
			return true
		}
	}
	append(&results.contents, bytes)
	append(&results.builds_of_each, 1)
	variant := len(results.contents)
	if variant == 1 {
		return true
	}
	if variant == 2 {
		keep_variant_file(results, 1)
	}
	kept := keep_variant_file(results, variant)
	fmt.printfln(
		"modustool: the %s of %s of build %d is distinct result %d (kept as %s, the first as .variant_1): %s",
		results.output.kind,
		results.owner,
		build_number,
		variant,
		kept,
		first_difference(results.output.kind, results.contents[0], bytes),
	)
	return true
}

keep_variant_file :: proc(results: ^Distinct_Results, variant: int) -> string {
	folder := fmt.tprintf("%s/%s", DIFFERENT_BUILDS_FOLDER, results.owner)
	if !foundation.make_folder(folder) {
		return "(not kept)"
	}
	kept := fmt.tprintf("%s/%s.variant_%d", folder, results.output.path[strings.last_index(results.output.path, "/") + 1:], variant)
	if err := os.write_entire_file(kept, results.contents[variant - 1]); err != nil {
		fmt.eprintfln("modustool: cannot write %s: %v", kept, err)
	}
	return kept
}

// first_difference says where two contents of one output first differ: the
// line of an LLVM IR file (with the two lines), the part of a module file,
// the byte of another file.
first_difference :: proc(kind: string, first, other: []u8) -> string {
	at := 0
	for at < min(len(first), len(other)) && first[at] == other[at] {
		at += 1
	}
	switch kind {
	case "LLVM IR":
		line_start := at
		for line_start > 0 && first[line_start - 1] != '\n' {
			line_start -= 1
		}
		line_number := 1 + slice.count(first[:line_start], '\n')
		return fmt.tprintf("line %d is\n    first: %s\n    this:  %s", line_number, line_at(first, line_start), line_at(other, line_start))
	case "module":
		return fmt.tprintf("byte %d, in %s", at, part_of(first, u64(at)))
	}
	return fmt.tprintf("byte %d of %d and %d bytes", at, len(first), len(other))
}

// line_at gives the line that starts at a byte, at most 240 bytes of it.
line_at :: proc(text: []u8, start: int) -> string {
	if start >= len(text) {
		return "(the end of the file)"
	}
	end := start
	for end < len(text) && text[end] != '\n' && end - start < 240 {
		end += 1
	}
	return string(text[start:end])
}

// summary_of_results gives "1 distinct in 30 builds", or the count of
// builds of each distinct result: "3 distinct in 30 builds: 27, 2, 1".
summary_of_results :: proc(results: Distinct_Results) -> string {
	total := 0
	for count in results.builds_of_each {
		total += count
	}
	text := strings.builder_make(context.temp_allocator)
	fmt.sbprintf(&text, "%d distinct in %d builds", len(results.contents), total)
	if len(results.contents) > 1 {
		for count, index in results.builds_of_each {
			fmt.sbprintf(&text, "%s%d", index == 0 ? ": " : ", ", count)
		}
	}
	return strings.to_string(text)
}

free_results :: proc(results: ^Distinct_Results) {
	for content in results.contents {
		delete(content)
	}
	delete(results.contents)
	delete(results.builds_of_each)
}

// The command repeat: build one module, or every module and the boot
// program, again and again with no machine, and count the distinct results
// of each output.
run_repeat :: proc(args: []string) -> int {
	count, parsed := 0, false
	if len(args) == 2 || (len(args) == 3 && args[0] == "all") {
		count, parsed = strconv.parse_int(args[1])
	}
	if len(args) == 3 && parsed {
		parsed = parse_module_build_host_processes(args[2])
	}
	if !parsed || count < 2 {
		fmt.eprintln("modustool: repeat <module> <count>, or repeat all <count> [host_processes], with a count of 2 or more")
		return foundation.EXIT_USAGE
	}
	// Each build of this command is a whole build: it counts the results
	// of the compiler, not the outputs that a build record keeps.
	build_whole = true
	build_optimization_mode = .Speed
	build_cache_folder_set("")
	if args[0] == "all" {
		return repeat_all(count)
	}
	build: foundation.Module_Description
	for item in foundation.module_descriptions() {
		if item.name == args[0] {
			build = item
		}
	}
	if build.name == "" {
		fmt.eprintfln("modustool: repeat: no module %s", args[0])
		return foundation.EXIT_USAGE
	}
	if !foundation.reset_folder(DIFFERENT_BUILDS_FOLDER) {
		return foundation.EXIT_FAILURE
	}
	outputs := module_build_outputs(build)
	results := make([]Distinct_Results, len(outputs))
	defer delete(results)
	for output, index in outputs {
		results[index] = {owner = build.name, output = output}
	}
	for number in 1 ..= count {
		if !build_module(build) {
			return foundation.EXIT_FAILURE
		}
		for &result in results {
			if !record_build_output(&result, number) {
				return foundation.EXIT_FAILURE
			}
		}
		free_all(context.temp_allocator)
	}
	same := true
	for &result in results {
		fmt.printfln("modustool: repeat: %s of %s: %s", result.output.kind, build.name, summary_of_results(result))
		same = same && len(result.contents) == 1
		free_results(&result)
	}
	return same ? 0 : foundation.EXIT_FAILURE
}

// repeat_all builds every module and the boot program count times, in the
// order of `build`, and prints one row for each: the distinct modules (or
// boot programs), LLVM IR files, objects and debug objects.
repeat_all :: proc(count: int) -> int {
	build_whole = true
	build_optimization_mode = .Speed
	build_cache_folder_set("")
	if !foundation.reset_folder(DIFFERENT_BUILDS_FOLDER) {
		return foundation.EXIT_FAILURE
	}
	all := make([dynamic]Distinct_Results)
	defer delete(all)
	for build in foundation.module_descriptions() {
		for output in module_build_outputs(build) {
			append(&all, Distinct_Results{owner = build.name, output = output})
		}
	}
	for output in boot_program_build_outputs() {
		append(&all, Distinct_Results{owner = "boot", output = output})
	}
	for number in 1 ..= count {
		if !build_modules() || !main_boot_volume_build() {
			return foundation.EXIT_FAILURE
		}
		for &result in all {
			if !record_build_output(&result, number) {
				return foundation.EXIT_FAILURE
			}
		}
		fmt.printfln("modustool: repeat: build %d of %d done", number, count)
		free_all(context.temp_allocator)
	}
	fmt.printfln("modustool: repeat: %d builds of each of %d modules and of the boot program", count, len(foundation.module_descriptions()))
	fmt.printfln("%-20s %8s %16s %12s %17s %23s", "module", "builds", "distinct files", "distinct IR", "distinct objects", "distinct debug objects")
	same := true
	for index := 0; index < len(all); {
		owner := all[index].owner
		// The columns: the module or the boot program, the LLVM IR, the
		// object, the debug object.
		row := [4]string{"-", "-", "-", "-"}
		for index < len(all) && all[index].owner == owner {
			column := 0
			switch all[index].output.kind {
			case "LLVM IR":
				column = 1
			case "object":
				column = 2
			case "debug object":
				column = 3
			}
			row[column] = fmt.tprintf("%d", len(all[index].contents))
			same = same && len(all[index].contents) == 1
			if len(all[index].contents) > 1 {
				fmt.printfln("modustool: repeat: %s of %s: %s", all[index].output.kind, owner, summary_of_results(all[index]))
			}
			free_results(&all[index])
			index += 1
		}
		fmt.printfln("%-20s %8s %16s %12s %17s %23s", owner, fmt.tprintf("%d", count), row[0], row[1], row[2], row[3])
	}
	return same ? 0 : foundation.EXIT_FAILURE
}

// outputs_same_after_second_build builds the modules and the boot program a
// second time and compares each output with the output of the first build:
// the module, its LLVM IR and its object, the pointer theme files (the
// resources of the boot image), the boot program and its object. The hash
// of a module is the identity of its source, not of one build.
outputs_same_after_second_build :: proc() -> bool {
	// The second build is a whole build: a module that a build record keeps
	// is the same bytes with no proof. The first build must be whole too:
	// the commands that call this procedure set build_whole before it.
	build_whole = true
	build_optimization_mode = .Speed
	build_cache_folder_set("")
	foundation.reset_folder(DIFFERENT_BUILDS_FOLDER) or_return
	all := make([dynamic]Distinct_Results)
	defer {
		for &result in all {
			free_results(&result)
		}
		delete(all)
	}
	for build in foundation.module_descriptions() {
		for output in module_build_outputs(build) {
			append(&all, Distinct_Results{owner = build.name, output = output})
		}
	}
	theme_paths := foundation.files_with_suffix(resources.POINTER_BUILD_FOLDER, ".pointers") or_return
	for path in theme_paths {
		append(&all, Distinct_Results{owner = "pointers", output = {kind = "pointer theme file", path = path}})
	}
	// The build of `test` made the boot program of the main boot volume.
	for output in boot_program_build_outputs() {
		append(&all, Distinct_Results{owner = "boot", output = output})
	}
	for &result in all {
		record_build_output(&result, 1) or_return
	}
	build_modules() or_return
	main_boot_volume_build() or_return
	different := 0
	for &result in all {
		record_build_output(&result, 2) or_return
		if len(result.contents) > 1 {
			fmt.eprintfln("modustool: test failed: the %s %s is not the same bytes after a second build (both are kept in %s/%s)", result.output.kind, result.output.path, DIFFERENT_BUILDS_FOLDER, result.owner)
			different += 1
		}
	}
	if different != 0 {
		return false
	}
	same_bytes_line := fmt.tprintf("%d modules, their LLVM IR, their objects and their debug objects, %d pointer theme files, and the boot program and its object are the same bytes after a second build", len(foundation.module_descriptions()), len(theme_paths))
	foundation.test_passed_print("%s", same_bytes_line)
	// The command `site` quotes this line.
	if err := os.write_entire_file(REPRODUCIBLE_BUILD_RECORD, strings.concatenate({same_bytes_line, "\n"}, context.temp_allocator)); err != nil {
		fmt.eprintfln("modustool: cannot write %s: %v", REPRODUCIBLE_BUILD_RECORD, err)
		return false
	}
	return modules_same_without_debug_information()
}

// repro_hashes_text computes the sorted BLAKE3 hash manifest of every module
// output (module, LLVM IR, object, debug object), every pointer theme file,
// and the main boot program outputs in build/.
repro_hashes_text :: proc(allocator := context.temp_allocator) -> (text: string, theme_count: int, ok: bool) {
	all := make([dynamic]Distinct_Results, context.temp_allocator)
	for mod in foundation.module_descriptions() {
		for output in module_build_outputs(mod) {
			append(&all, Distinct_Results{owner = mod.name, output = output})
		}
	}
	theme_paths := foundation.files_with_suffix(resources.POINTER_BUILD_FOLDER, ".pointers") or_return
	slice.sort(theme_paths)
	for path in theme_paths {
		append(&all, Distinct_Results{owner = "pointers", output = {kind = "pointer theme file", path = path}})
	}
	for output in boot_program_build_outputs() {
		append(&all, Distinct_Results{owner = "boot", output = output})
	}
	b := strings.builder_make(allocator)
	for entry in all {
		data, read_err := os.read_entire_file(entry.output.path, context.temp_allocator)
		if read_err != nil {
			fmt.eprintfln("modustool: cannot read %s %s for reproducibility hash: %v", entry.output.kind, entry.output.path, read_err)
			return "", 0, false
		}
		digest := blake3.hash(data)
		hex_bytes := hex.encode(digest[:], context.temp_allocator)
		fmt.sbprintfln(&b, "%s\t%s\t%s\t%s", string(hex_bytes), entry.output.kind, entry.owner, entry.output.path)
	}
	return strings.to_string(b), len(theme_paths), true
}

// repro_hashes_write writes the BLAKE3 reproducibility manifest of the
// current build to path, so a separate sandbox build can compare against it
// without rebuilding the first pass.
repro_hashes_write :: proc(path: string) -> bool {
	if path == "" {
		fmt.eprintln("modustool: repro_hashes_write requires a non-empty path")
		return false
	}
	text, _, ok := repro_hashes_text()
	if !ok {
		return false
	}
	if err := os.write_entire_file(path, transmute([]u8)text); err != nil {
		fmt.eprintfln("modustool: cannot write %s: %v", path, err)
		return false
	}
	return true
}

// Repro_Hash_Entry is one parsed line of a repro_hashes manifest.
Repro_Hash_Entry :: struct {
	hash:  string,
	kind:  string,
	owner: string,
	path:  string,
}

@(private = "file")
repro_hash_hex_valid :: proc(text: string) -> bool {
	if len(text) != 64 {
		return false
	}
	for c in transmute([]u8)text {
		if !((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f')) {
			return false
		}
	}
	return true
}

@(private = "file")
repro_hashes_parse :: proc(text: string, allocator := context.temp_allocator) -> (entries: map[string]Repro_Hash_Entry, theme_count: int, ok: bool) {
	entries = make(map[string]Repro_Hash_Entry, allocator = allocator)
	rest := text
	count := 0
	for line in strings.split_lines_iterator(&rest) {
		if line == "" {
			continue
		}
		fields := strings.split(line, "\t", context.temp_allocator)
		if len(fields) != 4 || !repro_hash_hex_valid(fields[0]) || fields[1] == "" || fields[2] == "" || fields[3] == "" {
			return nil, 0, false
		}
		if fields[3] in entries {
			return nil, 0, false
		}
		entries[fields[3]] = {hash = fields[0], kind = fields[1], owner = fields[2], path = fields[3]}
		if fields[1] == "pointer theme file" {
			theme_count += 1
		}
		count += 1
	}
	return entries, theme_count, count > 0
}

// repro_hashes_compare compares two reproducibility hash manifests and
// returns any mismatches. Refuses empty, malformed, duplicate, missing, or
// extra entries.
repro_hashes_compare :: proc(expected_text, actual_text: string, allocator := context.temp_allocator) -> (problems: []string, theme_count: int, ok: bool) {
	list := make([dynamic]string, allocator)
	expected, exp_themes, exp_ok := repro_hashes_parse(expected_text, context.temp_allocator)
	if !exp_ok {
		append(&list, "expected reproducibility manifest is empty or malformed")
		return list[:], 0, false
	}
	actual, _, act_ok := repro_hashes_parse(actual_text, context.temp_allocator)
	if !act_ok {
		append(&list, "actual reproducibility manifest is empty or malformed")
		return list[:], 0, false
	}
	for path, exp in expected {
		act, found := actual[path]
		if !found {
			append(&list, fmt.aprintf("missing %s %s in second build", exp.kind, path, allocator = allocator))
			continue
		}
		if act.hash != exp.hash {
			append(&list, fmt.aprintf("the %s %s differs between independent builds: expected %s, got %s", exp.kind, path, exp.hash, act.hash, allocator = allocator))
		}
	}
	for path, act in actual {
		if path not_in expected {
			append(&list, fmt.aprintf("unexpected extra %s %s in second build", act.kind, path, allocator = allocator))
		}
	}
	return list[:], exp_themes, len(list) == 0
}

// outputs_match_repro_hashes compares the current build's outputs against a
// prior independent build's reproducibility hash manifest (such as the one
// produced by systemBuild in a separate Nix sandbox), writes the record that
// `site` quotes, and checks `modules_same_without_debug_information`.
outputs_match_repro_hashes :: proc(expected_path: string) -> bool {
	if expected_path == "" {
		fmt.eprintln("modustool: outputs_match_repro_hashes requires a manifest path")
		return false
	}
	expected_bytes, read_err := os.read_entire_file(expected_path, context.temp_allocator)
	if read_err != nil {
		fmt.eprintfln("modustool: cannot read reproducibility manifest %s: %v", expected_path, read_err)
		return false
	}
	actual_text, theme_count, ok := repro_hashes_text()
	if !ok {
		return false
	}
	problems, _, matched := repro_hashes_compare(string(expected_bytes), actual_text)
	if !matched {
		for problem in problems {
			fmt.eprintfln("modustool: test failed: %s", problem)
		}
		return false
	}
	same_bytes_line := fmt.tprintf("%d modules, their LLVM IR, their objects and their debug objects, %d pointer theme files, and the boot program and its object are the same bytes after a second build", len(foundation.module_descriptions()), theme_count)
	foundation.test_passed_print("%s", same_bytes_line)
	if err := os.write_entire_file(REPRODUCIBLE_BUILD_RECORD, strings.concatenate({same_bytes_line, "\n"}, context.temp_allocator)); err != nil {
		fmt.eprintfln("modustool: cannot write %s: %v", REPRODUCIBLE_BUILD_RECORD, err)
		return false
	}
	return modules_same_without_debug_information()
}

// modules_same_without_debug_information builds every module a third time,
// with no debug information, in a folder of its own, and compares each
// module with the module of the build. The identity of a module is the hash
// of its bytes: its debug object is a separate object, so the compiler
// option that writes the line program must change no byte of the module
// (docs/MODULE_CONTRACT.md, "Debug information").
modules_same_without_debug_information :: proc() -> bool {
	build_whole = true
	build_optimization_mode = .Speed
	build_cache_folder_set("")
	debug_information = false
	foundation.module_build_folder = MODULE_BUILD_FOLDER_WITHOUT_DEBUG_INFORMATION
	built := build_modules_in_parallel()
	debug_information = true
	foundation.module_build_folder = foundation.MODULE_BUILD_FOLDER
	if !built {
		return false
	}
	different := 0
	for build in foundation.module_descriptions() {
		with := foundation.read_file(foundation.join(foundation.MODULE_BUILD_FOLDER, "/", build.name, ".module")) or_return
		without := foundation.read_file(foundation.join(MODULE_BUILD_FOLDER_WITHOUT_DEBUG_INFORMATION, "/", build.name, ".module")) or_return
		if !slice.equal(with, without) {
			fmt.eprintfln("modustool: test failed: the module %s is not the same bytes without debug information: %s", build.name, first_difference("module", with, without))
			different += 1
		}
	}
	if different != 0 {
		return false
	}
	foundation.test_passed_print("%d modules are the same bytes with and without debug information: the debug objects change no module", len(foundation.module_descriptions()))
	return true
}

// part_of names the part of a module file that holds a byte: the header,
// the table directory, a table, or a segment.
part_of :: proc(file: []u8, at: u64) -> string {
	head, error := module.header(file)
	if error != .None {
		return "a file with no valid header"
	}
	if at < size_of(module.Header) {
		return "the header"
	}
	if at < u64(head.header_size) + u64(head.table_count) * size_of(module.Table_Entry) && at >= u64(head.header_size) {
		return "the table directory"
	}
	for kind in module.Table_Kind {
		entry := module.table(file, kind)
		if entry.count != 0 && at >= entry.offset && at < entry.offset + u64(entry.count) * u64(entry.record_size) {
			return fmt.tprintf("the table %v, record %d", kind, (at - entry.offset) / u64(max(entry.record_size, 1)))
		}
	}
	for index in 1 ..< module.count(file, .Segments) {
		segment, _ := module.record(file, .Segments, index, module.Segment)
		if at >= segment.file_offset && at < segment.file_offset + segment.file_size {
			return fmt.tprintf("segment %d (flags %v), memory offset %x", index, segment.flags, segment.memory_offset + (at - segment.file_offset))
		}
	}
	return "no table and no segment"
}

// `modustool check` writes here the line of its comparison of two builds.
REPRODUCIBLE_BUILD_RECORD :: foundation.BUILD_FOLDER + "/reproducible_build.txt"
