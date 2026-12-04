package build

import "modus:contract/blake3"
import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:time"
import "modustool:foundation"

// The parallel build of the modules, and the pool of processes that it
// shares with the boot volumes (boot_volumes.odin). Each step of a module runs in its own
// process of this tool (the command `module`): the compile step runs one compiler.
// The compiler uses its own threads too: its output does not depend on
// their count (docs/REPRODUCIBLE_BUILD.md, section 7). The tool runs at
// most `module_build_host_processes` processes at once, keeps the output of
// each one, prints it whole in the order of the module descriptions, and
// assembles the boot image in that order.
//
// A module whose inputs are the same as at its last build starts no
// process: the tool keeps its outputs (incremental_build.odin). A module
// whose sources are the same and whose import changed starts its
// conversion only.
//
// A module needs the files of its imports only at its conversion (their
// hashes go into its import table). So the modules are built in levels: a
// module with no import is in level 0, and a module is in the level after
// the highest level of its imports. Each level starts after the last one
// ended.
//
// The files of two processes never meet: each module writes only in its
// own folder, `<name>.module`, and `<name>.ll` in the folder of the
// repository before the move (the compiler writes the IR where it runs);
// the names of the module descriptions are distinct (checked below).

// The count of module processes at once. 0: the count of processors.
// `modustool build <host_processes>` and `repeat all <count> <host_processes>` set it.
module_build_host_processes := 0

// module_levels gives the level of each module of the table: 0 with no
// import, else one more than the highest level of its imports. The table
// lists each module after its imports.
module_levels :: proc() -> (levels: []int, ok: bool) {
	levels = make([]int, len(foundation.module_descriptions()), context.temp_allocator)
	for build, index in foundation.module_descriptions() {
		for earlier in foundation.module_descriptions()[:index] {
			if earlier.name == build.name {
				fmt.eprintfln("modustool: two modules of the table have the name %s", build.name)
				return nil, false
			}
		}
		for name in build.imports {
			found := false
			for earlier, earlier_index in foundation.module_descriptions()[:index] {
				if earlier.name == name {
					levels[index] = max(levels[index], levels[earlier_index] + 1)
					found = true
				}
			}
			if !found {
				fmt.eprintfln("modustool: the module %s imports %s, which is not before it in the table", build.name, name)
				return nil, false
			}
		}
		// A child gives its floor to the conversion of its parent, as an
		// import gives its hash.
		for name in build.children {
			found := false
			for earlier, earlier_index in foundation.module_descriptions()[:index] {
				if earlier.name == name {
					levels[index] = max(levels[index], levels[earlier_index] + 1)
					found = earlier.form == .Process
				}
			}
			if !found {
				fmt.eprintfln("modustool: the module %s starts %s before its first state of work, which is not a module with an entry before it in the table", build.name, name)
				return nil, false
			}
		}
	}
	return levels, true
}

// The names of the modules with a step that the line of the kept modules
// prints.
BUILT_MODULE_NAMES_MOST :: 12

// The last argument of the command `module`, for one step alone.
MODULE_STEP_COMPILE :: "compile"
MODULE_STEP_CONVERT :: "convert"

// module_step_host_processes_run runs one step (MODULE_STEP_COMPILE or
// MODULE_STEP_CONVERT) of each module of a list, each in its own process
// of the tool, and prints the output of each process in the order of the
// list. finished says, for each place of the list, that its process
// ended with success.
module_step_host_processes_run :: proc(tool_path: string, indexes: []int, step: string, host_processes: int) -> (finished: []bool, ok: bool) {
	// Each setting of the build that this process holds goes to the
	// module process as an argument: a setting that stays here gives a
	// module of another build, with no error.
	commands := make([][]string, len(indexes), context.temp_allocator)
	for index, place in indexes {
		command := make([]string, 7, context.temp_allocator)
		command[0] = tool_path
		command[1] = "module"
		command[2] = foundation.module_descriptions()[index].name
		command[3] = test_build_checks ? "with_checks" : "without_checks"
		command[4] = debug_information ? "with_debug_information" : "without_debug_information"
		command[5] = optimization_mode_argument(build_optimization_mode)
		command[6] = step
		commands[place] = command
	}
	outcomes := foundation.build_host_processes_run(commands, host_processes, context.temp_allocator)
	finished = make([]bool, len(indexes), context.temp_allocator)
	ok = true
	for index, place in indexes {
		outcome := outcomes[place]
		if len(outcome.output) > 0 {
			os.write(os.stdout, outcome.output)
		}
		delete(outcome.output)
		finished[place] = outcome.started && outcome.success
		if outcome.started && !outcome.success {
			fmt.eprintfln("modustool: the %s step of %s failed", step, foundation.module_descriptions()[index].name)
			ok = false
		}
	}
	return finished, ok
}

// build_modules_in_parallel builds every module of the table, level after
// level. It prints the output of each process in the order of the table.
// After a failure, no new process starts; the processes that run end, and
// the tool names each module that failed.
//
// For each module the tool says what this build does (incremental_build.odin):
// kept, no process starts; converted, the conversion runs alone, because
// the file of an import changed and the linked file is the same; built,
// the compile step runs, then the conversion.
//
// The tool decides for a level after the level before it ended, because
// the file of an import is an input of the conversion. A module that is
// converted has a new hash, as a module that is built: the level after it
// then reads the new file, and converts each importer of it. So a change
// goes up the levels as a chain of conversions.
//
// In a level, the compile steps run first, all at once, then the
// conversions: each step has its own process and its own time in the
// measure of the build.
build_modules_in_parallel :: proc(module_filter: []bool = nil) -> bool {
	// Each build of each command passes here, in the process that starts
	// the module processes: the rule of the imports is read one time,
	// before the first compiler starts (library_imports_check.odin).
	if _, imports_hold := library_imports_hold(); !imports_hold {
		return false
	}
	// Each module with an entry in the boot image has its row in the table of the
	// start grant sets of the root service (start_grant_sets_check.odin).
	start_grant_sets_hold() or_return
	levels := module_levels() or_return
	modules_started := time.tick_now()
	// Before the first compiler starts: the hash of each source.
	build_inputs_prepare()
	target_count := module_filter_count(module_filter)
	kept_count := 0
	cached_count := 0
	converted_count := 0
	built_count := 0
	step_names := strings.builder_make(context.temp_allocator)
	host_processes := module_build_host_processes
	if host_processes <= 0 {
		host_processes = os.get_processor_core_count()
	}
	// The binary of this process, not its first argument: the compiler that
	// runs the tool gives only the name of the file there, and that name
	// finds the wrapper of the shell, which builds the tool again. Not the
	// path of its file either: a new build of the tool can replace that
	// file while this command runs (foundation, tool_executable_linux.odin).
	tool_path := foundation.tool_executable_path() or_return
	// The folder that every module process writes under exists before the
	// first process starts.
	foundation.make_folder(foundation.module_build_folder) or_return
	formula_toolchain: Formula_Toolchain
	formula_stamp_cache: Formula_Stamp_Cache
	has_formula_stamp_cache := false
	defer if has_formula_stamp_cache {
		formula_stamp_cache_destroy(&formula_stamp_cache)
	}
	formula_tree_prepared := false
	formula_built_count := 0
	formula_kept_count := 0
	formula_total_time: time.Duration
	formula_total_bytes := 0
	formula_odin_bytes := 0
	formula_compared := 0
	has_native_formula := false
	for desc, index in foundation.module_descriptions() {
		if module_filter_allows(module_filter, index) && formula_folder_is_native(desc.source) {
			has_native_formula = true
			break
		}
	}
	if len(build_formula_modules) > 0 || build_formula_kernel || has_native_formula {
		if len(build_formula_modules) > 0 {
			if problem := formula_modules_validate(build_formula_modules); problem != "" {
				fmt.eprintfln("modustool: %s", problem)
				return false
			}
		}
		problem: string
		formula_toolchain, problem = formula_toolchain_find()
		if problem != "" {
			flag := build_formula_kernel ? BUILD_FORMULA_KERNEL_FLAG : (len(build_formula_modules) > 0 ? BUILD_FORMULA_MODULES_FLAG : "native Formula module")
			fmt.eprintfln("modustool: %s: %s", flag, problem)
			return false
		}
		formula_stamp_cache = formula_stamp_cache_init(formula_toolchain, build_inputs.table, build_inputs.tool_identity)
		has_formula_stamp_cache = true
	}
	// The modules whose steps of this build are done, kept and cached ones too.
	done_count := 0
	highest := 0
	for level in levels {
		highest = max(highest, level)
	}
	for level_number in 0 ..= highest {
		// What the build does with each module of the level.
		checks_started := time.tick_now()
		formula_indexes := make([dynamic]int, context.temp_allocator)
		formula_keys := make([dynamic]blake3.Hash, context.temp_allocator)
		formula_keys_ok := make([dynamic]bool, context.temp_allocator)
		compile_indexes := make([dynamic]int, context.temp_allocator)
		convert_indexes := make([dynamic]int, context.temp_allocator)
		convert_steps := make([dynamic]Module_Step, context.temp_allocator)
		for level, index in levels {
			if level != level_number || !module_filter_allows(module_filter, index) {
				continue
			}
			desc := foundation.module_descriptions()[index]
			if formula_module_selected(desc.name) || formula_folder_is_native(desc.source) || (build_formula_kernel && desc.form == .Kernel && desc.name == "kernel") {
				if desc.form != .Kernel && has_formula_stamp_cache && build_inputs.usable {
					if !build_whole {
						kept, key, key_ok, reason := formula_module_stamp_is_kept(&formula_stamp_cache, desc, true, debug_information)
						if kept {
							kept_count += 1
							done_count += 1
							formula_kept_count += 1
							continue
						}
						built_count += 1
						append(&formula_indexes, index)
						append(&formula_keys, key)
						append(&formula_keys_ok, key_ok)
						if built_count + converted_count <= BUILT_MODULE_NAMES_MOST {
							fmt.sbprintf(&step_names, "%s%s (formula: %s)", built_count + converted_count > 1 ? ", " : "", desc.name, reason)
						}
						continue
					}
					key, key_ok := formula_module_stamp_key(&formula_stamp_cache, desc, true, debug_information)
					built_count += 1
					append(&formula_indexes, index)
					append(&formula_keys, key)
					append(&formula_keys_ok, key_ok)
					if built_count + converted_count <= BUILT_MODULE_NAMES_MOST {
						fmt.sbprintf(&step_names, "%s%s (formula: a whole build)", built_count + converted_count > 1 ? ", " : "", desc.name)
					}
					continue
				}
				built_count += 1
				append(&formula_indexes, index)
				append(&formula_keys, blake3.Hash{})
				append(&formula_keys_ok, false)
				if built_count + converted_count <= BUILT_MODULE_NAMES_MOST {
					fmt.sbprintf(&step_names, "%s%s (formula)", built_count + converted_count > 1 ? ", " : "", desc.name)
				}
				continue
			}
			step, reason := module_step_of_build(desc)
			switch step {
			case .Kept:
				kept_count += 1
				done_count += 1
				continue
			case .Converted:
				if module_cache_restore(desc) {
					cached_count += 1
					done_count += 1
					continue
				}
				converted_count += 1
			case .Built:
				if module_cache_restore(desc) {
					cached_count += 1
					done_count += 1
					continue
				}
				built_count += 1
				append(&compile_indexes, index)
			}
			append(&convert_indexes, index)
			append(&convert_steps, step)
			if built_count + converted_count <= BUILT_MODULE_NAMES_MOST {
				fmt.sbprintf(&step_names, "%s%s (%s: %s)", built_count + converted_count > 1 ? ", " : "", desc.name, step == .Built ? "built" : "converted", reason)
			}
		}
		build_measure.record_checks += time.tick_since(checks_started)
		formula_ok := true
		if len(formula_indexes) > 0 && !formula_tree_prepared {
			formula_boot_prepare(formula_toolchain) or_return
			formula_tree_prepared = true
		}
		formula_user_descs := make([dynamic]foundation.Module_Description, 0, len(formula_indexes), context.temp_allocator)
		formula_user_keys := make([dynamic]blake3.Hash, 0, len(formula_indexes), context.temp_allocator)
		formula_user_keys_ok := make([dynamic]bool, 0, len(formula_indexes), context.temp_allocator)
		for index, f_slot in formula_indexes {
			desc := foundation.module_descriptions()[index]
			if desc.form == .Kernel {
				kres, built := formula_kernel_install(formula_toolchain, desc)
				if !built {
					fmt.eprintfln("modustool: the Formula kernel build of %s failed", desc.name)
					formula_ok = false
					continue
				}
				done_count += 1
				formula_built_count += 1
				formula_total_time += kres.compile_time
				formula_total_bytes += len(kres.module_bytes)
				if kres.odin_bytes > 0 {
					formula_odin_bytes += kres.odin_bytes
					formula_compared += 1
				}
				continue
			}
			append(&formula_user_descs, desc)
			append(&formula_user_keys, formula_keys[f_slot])
			append(&formula_user_keys_ok, formula_keys_ok[f_slot])
		}
		if len(formula_user_descs) > 0 {
			level_started := time.tick_now()
			summaries, level_ok := formula_modules_install_level(
				formula_toolchain,
				formula_user_descs[:],
				workers = host_processes,
				release = true,
				verbose = len(build_formula_modules) > 0,
			)
			formula_total_time += time.tick_since(level_started)
			if !level_ok {
				formula_ok = false
			}
			stamp_writes_started := time.tick_now()
			for summary, slot in summaries {
				if !summary.ok {
					continue
				}
				done_count += 1
				formula_built_count += 1
				formula_total_bytes += summary.module_bytes
				if summary.odin_bytes > 0 {
					formula_odin_bytes += summary.odin_bytes
					formula_compared += 1
				}
				desc := formula_user_descs[slot]
				if has_formula_stamp_cache && formula_user_keys_ok[slot] {
					required := formula_module_required_outputs(desc.name, debug_information)
					if mod_hash, wrote := formula_build_stamp_write(formula_module_stamp_path(desc.name), formula_user_keys[slot], required); wrote {
						formula_stamp_cache_record_module_hash(&formula_stamp_cache, desc.name, mod_hash)
					}
				} else {
					_ = os.remove(formula_module_stamp_path(desc.name))
				}
			}
			build_measure.record_writes += time.tick_since(stamp_writes_started)
		}
		step_started := time.tick_now()
		_, compiled := module_step_host_processes_run(tool_path, compile_indexes[:], MODULE_STEP_COMPILE, host_processes)
		build_measure.module_compile_steps += time.tick_since(step_started)
		finished: []bool
		converted := false
		if compiled {
			step_started = time.tick_now()
			finished, converted = module_step_host_processes_run(tool_path, convert_indexes[:], MODULE_STEP_CONVERT, host_processes)
			build_measure.module_conversions += time.tick_since(step_started)
		}
		// The build record of each module whose conversion ended: the key
		// of each step, and the hash of each output. After a failure too:
		// the modules of the level that ended are not built again.
		writes_started := time.tick_now()
		for index, place in convert_indexes {
			if place >= len(finished) || !finished[place] {
				continue
			}
			done_count += 1
			if module_records_write(foundation.module_descriptions()[index], convert_steps[place]) {
				_ = module_cache_store(foundation.module_descriptions()[index], convert_steps[place])
			} else if build_inputs.usable {
				fmt.printfln("modustool: no build record for %s: the compiler gave no list of its files, or an input changed during the build; the next build builds it again", foundation.module_descriptions()[index].name)
			}
		}
		build_measure.record_writes += time.tick_since(writes_started)
		if !formula_ok || !compiled || !converted {
			fmt.eprintfln("modustool: %d of %d modules are not built, because a step of a module failed", target_count - done_count, target_count)
			return false
		}
	}
	if formula_built_count > 0 {
		kept_suffix := formula_kept_count > 0 ? fmt.tprintf(" (%d kept from cache)", formula_kept_count) : ""
		if formula_compared == formula_built_count {
			fmt.printfln(
				"modustool: formula modules summary: %d real modules compiled with Formula in %.1f ms (%d bytes vs Odin/LLVM %d bytes)%s",
				formula_built_count,
				time.duration_milliseconds(formula_total_time),
				formula_total_bytes,
				formula_odin_bytes,
				kept_suffix,
			)
		} else {
			fmt.printfln(
				"modustool: formula modules summary: %d real modules compiled with Formula in %.1f ms (%d bytes)%s",
				formula_built_count,
				time.duration_milliseconds(formula_total_time),
				formula_total_bytes,
				kept_suffix,
			)
		}
	}
	build_measure.modules_built += built_count
	build_measure.modules_converted += converted_count
	build_measure.modules_kept += kept_count
	build_measure.modules_cached += cached_count
	build_measure.modules += time.tick_since(modules_started)
	build_measure_floors()
	cached_part := cached_count > 0 ? fmt.tprintf(", %d cached", cached_count) : ""
	skipped_part := target_count < len(foundation.module_descriptions()) ? fmt.tprintf(" (%d not needed by this volume)", len(foundation.module_descriptions()) - target_count) : ""
	if built_count + converted_count == 0 {
		if cached_count > 0 {
			fmt.printfln("modustool: %d of %d modules kept%s%s: no compiler ran", kept_count, target_count, cached_part, skipped_part)
		} else {
			fmt.printfln("modustool: %d of %d modules kept%s: the inputs of each one are the same, and its outputs have their recorded hashes", kept_count, target_count, skipped_part)
		}
	} else if kept_count + cached_count + converted_count > 0 || !build_whole || target_count < len(foundation.module_descriptions()) {
		more := built_count + converted_count > BUILT_MODULE_NAMES_MOST ? fmt.tprintf(", and %d more", built_count + converted_count - BUILT_MODULE_NAMES_MOST) : ""
		fmt.printfln("modustool: %d of %d modules kept%s, %d converted, %d built%s: %s%s", kept_count, target_count, cached_part, converted_count, built_count, skipped_part, strings.to_string(step_names), more)
	}
	return true
}

// The parsed arguments of the command `module`.
Module_Command_Options :: struct {
	name:              string,
	checks:            bool,
	debug_information: bool,
	optimization:      Optimization_Mode,
	step:              string, // "", MODULE_STEP_COMPILE or MODULE_STEP_CONVERT.
}

// module_arguments_parse reads the arguments of `modustool module`.
module_arguments_parse :: proc(args: []string) -> (options: Module_Command_Options, ok: bool) {
	if len(args) != 4 && len(args) != 5 {
		return {}, false
	}
	if args[0] == "" || (args[1] != "with_checks" && args[1] != "without_checks") || (args[2] != "with_debug_information" && args[2] != "without_debug_information") {
		return {}, false
	}
	optimization, mode_ok := optimization_mode_of_argument(args[3])
	if !mode_ok {
		return {}, false
	}
	step := ""
	if len(args) == 5 {
		if args[4] != MODULE_STEP_COMPILE && args[4] != MODULE_STEP_CONVERT {
			return {}, false
		}
		step = args[4]
	}
	return {
		name              = args[0],
		checks            = args[1] == "with_checks",
		debug_information = args[2] == "with_debug_information",
		optimization      = optimization,
		step              = step,
	}, true
}

// The command module: build one module of the table in this process, or
// run one of its two steps. The parallel build runs each step in its own
// process; a developer runs the command with no step to build one module.
run_module :: proc(args: []string) -> int {
	options, ok := module_arguments_parse(args)
	if !ok {
		fmt.eprintln("modustool: module <name> with_checks|without_checks with_debug_information|without_debug_information speed|none [compile|convert]")
		return foundation.EXIT_USAGE
	}
	test_build_checks = options.checks
	// A module with no debug information goes to a folder of its own: the
	// modules of the build stay as they are.
	debug_information = options.debug_information
	build_optimization_mode = options.optimization
	foundation.module_build_folder = debug_information ? foundation.MODULE_BUILD_FOLDER : MODULE_BUILD_FOLDER_WITHOUT_DEBUG_INFORMATION
	// A developer who builds one module passes no parallel build: the rule
	// of the imports is read here. A step of the parallel build has a
	// parent that read it.
	if options.step == "" {
		if _, imports_hold := library_imports_hold(); !imports_hold {
			return foundation.EXIT_FAILURE
		}
	}
	for build in foundation.module_descriptions() {
		if build.name != options.name {
			continue
		}
		built: bool
		switch options.step {
		case "":
			built = build_module(build)
		case MODULE_STEP_COMPILE:
			built = module_compile(build)
		case MODULE_STEP_CONVERT:
			built = module_convert(build)
		}
		return built ? 0 : foundation.EXIT_FAILURE
	}
	fmt.eprintfln("modustool: module: no module %s", options.name)
	return foundation.EXIT_USAGE
}

// parse_module_build_host_processes reads the count of processes of the
// parallel build from an argument of a command.
parse_module_build_host_processes :: proc(text: string) -> bool {
	count, parsed := strconv.parse_int(text)
	if !parsed || count < 1 {
		fmt.eprintfln("modustool: %s is not a count of processes (1 or more)", text)
		return false
	}
	module_build_host_processes = count
	return true
}
