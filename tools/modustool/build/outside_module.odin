// The build of a module whose source is outside the repository
// (docs/TOOLS.md, "A module from a source outside the repository"). The
// design is src/md/infrastructure/third_party_module.md.
//
// A developer has a folder with one Odin package and its module
// description, module.lex, in the form of the description of a module of
// the system. The command `module-build` reads it with the one reader of
// the module descriptions and runs the two steps of a module of the system
// on it (modules.odin, module_compile and module_convert): there is one
// build path. Three settings of the process
// say where the things of this build are: the folder of the outputs, the
// folder of the module files of the imports, and the folder of the source.
package build

import "core:fmt"
import "core:os"
import "core:strings"
import "modus:contract/blake3"
import debug_object "modus:contract/debug_object"
import module "modus:contract/module"
import "modus:disk_process"
import "modustool:foundation"

// The environment variable that names the folder of the system. The
// command `modustool` of flake.nix reads it too, to find the sources of
// this tool: it runs before the tool reads an argument.
SYSTEM_FOLDER_VARIABLE :: "MODUS_SYSTEM"

// The folder of the outputs, in the folder of the module, when the
// command names none. The compiler reads the sources of one folder and
// not of the folders under it: the outputs are no sources.
OUTSIDE_MODULE_OUTPUT_FOLDER :: "build"

MODULE_BUILD_USAGE :: "modustool: module-build <folder of the module> [--system <folder of the system>] [--out <folder of the outputs>]"

// Module_Target is the closed enum of compiler targets for a module
// (src/md/infrastructure/odin_core_target.md).
Module_Target :: foundation.Module_Target

// Compiler_Source_Library names which compiler-owned source tree holds a file:
// base: or core:. Any other path, including vendor:, is None.
Compiler_Source_Library :: enum u8 {
	None = 0,
	Base = 1,
	Core = 2,
}

// outside_module_description reads the module.lex of an outside folder
// through the reader of the module descriptions: one description, whose
// imports are modules of the system. A folder that still holds module.txt
// is refused with a sentence that names module.lex.
outside_module_description :: proc(folder: string) -> (description: foundation.Module_Description, problem: string) {
	read, refusal := foundation.module_descriptions_of_folder(folder)
	if refusal.refusal != .None {
		return {}, foundation.module_description_problem_sentence(refusal)
	}
	if len(read) != 1 {
		return {}, fmt.tprintf("%s/%s: the module description was not read: the folder of an outside module gives one module, and its value is a list of %d", folder, foundation.MODULE_DESCRIPTION_FILE_NAME, len(read))
	}
	return read[0], ""
}

// outside_source_path gives the path that a debug object keeps for a
// source of a module whose folder is outside the repository: the path
// from the folder that holds the folder of the module, so the name of
// that folder and no folder above it. is_outside is false for a path that
// is not under the folder.
outside_source_path :: proc(path, outside_folder: string) -> (recorded: string, is_outside: bool) {
	if outside_folder == "" || !strings.has_prefix(path, foundation.join(outside_folder, "/")) {
		return "", false
	}
	return path[strings.last_index_byte(outside_folder, '/') + 1:], true
}

// compiler_source_library_of_path classifies whether path belongs to the
// compiler-owned base/ or core/ source tree. When compiler_folder is empty,
// it checks the flake installation layout (/share/base/ and /share/core/).
// Other directories under compiler_folder, such as vendor/, return None.
compiler_source_library_of_path :: proc(path, compiler_folder: string) -> Compiler_Source_Library {
	if compiler_folder != "" {
		if strings.has_prefix(path, foundation.join(compiler_folder, "/base/")) {
			return .Base
		}
		if strings.has_prefix(path, foundation.join(compiler_folder, "/core/")) {
			return .Core
		}
		return .None
	}
	if strings.contains(path, "/share/base/") {
		return .Base
	}
	if strings.contains(path, "/share/core/") {
		return .Core
	}
	return .None
}

// outside_module_source_has_a_place tells whether a source that the
// compiler read for an outside module is in one of the three places of
// such a source: the folder of the module or a folder under it, the
// source library of the system, or the compiler-owned base/ and core/
// libraries. Each path is absolute. compiler_folder is "" when the compiler
// did not say where its libraries are: the layout of the installation of
// the flake then names them.
outside_module_source_has_a_place :: proc(path, module_folder, library_folder, compiler_folder: string, target: Module_Target = .Freestanding) -> bool {
	if strings.has_prefix(path, foundation.join(module_folder, "/")) || strings.has_prefix(path, foundation.join(library_folder, "/")) {
		return true
	}
	switch compiler_source_library_of_path(path, compiler_folder) {
	case .None:
		return false
	case .Base:
		return true
	case .Core:
		switch target {
		case .Freestanding:
			return true
		case .Modus:
			return true
		case .Hex0:
			return false
		}
	}
	return false
}

// outside_module_sources_hold reads the list that the compiler wrote for
// an outside module, and refuses a source that is in none of the three
// places. A relative import that leaves the folder of the module, an
// import of a folder of the system that is not its library, and a source
// library of another name each put such a file in the list. It runs
// between the two steps: no module file is written from such a source.
outside_module_sources_hold :: proc(build: foundation.Module_Description) -> bool {
	source_files, _, listed := dependency_list_read(module_dependency_file(build.name))
	if !listed {
		fmt.eprintfln("modustool: module-build: the list of the sources of the compiler cannot be read: the places of the sources of %s are not checked", build.name)
		return false
	}
	root, root_error := os.get_working_directory(context.temp_allocator)
	if root_error != nil {
		fmt.eprintfln("modustool: module-build: cannot read the folder of the system: %v", root_error)
		return false
	}
	// The compiler names a file where it is after each link; the folder
	// as the tool names it is a second form of the same folder.
	library_by_name := foundation.join(root, "/", foundation.SOURCE_FOLDER_PUBLIC)
	library_by_link := library_by_name
	if resolved, resolve_error := os.get_absolute_path(foundation.SOURCE_FOLDER_PUBLIC, context.temp_allocator); resolve_error == nil {
		library_by_link = resolved
	}
	compiler_folder := odin_root()
	hold := true
	for listed_path in source_files {
		path := listed_path
		if !strings.has_prefix(path, "/") {
			path = foundation.join(root, "/", path)
		}
		if outside_module_source_has_a_place(path, build.source, library_by_link, compiler_folder, build.target) || outside_module_source_has_a_place(path, build.source, library_by_name, compiler_folder, build.target) {
			continue
		}
		fmt.eprintfln("modustool: module-build: %s: the source %s is refused: a source of a module is in the folder of the module (%s) or under it, in the source library %s (%s), or in the libraries of the compiler. Remove the import that names its package", build.name, path, build.source, foundation.SOURCE_LIBRARY_NAME, foundation.SOURCE_FOLDER_PUBLIC)
		hold = false
	}
	return hold
}

// outside_module_build builds one module from a folder outside the
// repository, in a process whose working folder is the folder of the
// system. folder and out are absolute paths with their links resolved.
// It sets the settings of the build for the rest of the process.
outside_module_build :: proc(folder, out: string) -> bool {
	description_path := foundation.join(folder, "/", foundation.MODULE_DESCRIPTION_FILE_NAME)
	build, problem := outside_module_description(folder)
	if problem != "" {
		fmt.eprintfln("modustool: module-build: %s", problem)
		return false
	}
	// An outside module is loaded by the system as a module of the boot
	// image is: it links the assembly files of the system library, and the
	// link drops the procedures that the module does not call.
	if build.form == .Kernel || !foundation.module_links_the_system_library(build) {
		fmt.eprintfln("modustool: module-build: %s: the module was not built: an outside module is no kernel, and its placement is .Boot_Images or .Data_Disk, not .%v", description_path, build.placement)
		return false
	}
	for name in build.imports {
		of_the_system := false
		for row in foundation.module_descriptions() {
			if row.name == name && row.form != .Kernel {
				of_the_system = true
			}
		}
		if !of_the_system {
			fmt.eprintfln("modustool: module-build: %s: the import %s is not a module of the system", description_path, name)
			return false
		}
		if imported := foundation.join(foundation.MODULE_BUILD_FOLDER, "/", name, ".module"); !os.exists(imported) {
			fmt.eprintfln("modustool: module-build: %s: the import %s has no file %s in the folder of the system: build the system first, with `modustool build` in its folder", description_path, name, imported)
			return false
		}
	}
	foundation.module_build_folder = out
	foundation.module_import_folder = foundation.MODULE_BUILD_FOLDER
	outside_source_folder = folder
	debug_information = true
	if formula_folder_is_native(build.source) {
		toolchain, tc_problem := formula_toolchain_find()
		if tc_problem != "" {
			fmt.eprintfln("modustool: module-build: %s: %s", build.name, tc_problem)
			return false
		}
		if !os.is_dir(FORMULA_MODUS_TREE_FOLDER + "/library/modus") {
			formula_boot_prepare(toolchain) or_return
		}
		// Enforce outside-module source boundary before syncing or compiling.
		collected := formula_module_sources_collect(build.source) or_return
		root, root_error := os.get_working_directory(context.temp_allocator)
		if root_error != nil {
			fmt.eprintfln("modustool: module-build: cannot read the folder of the system: %v", root_error)
			return false
		}
		library_by_name := foundation.join(root, "/", foundation.SOURCE_FOLDER_PUBLIC)
		library_by_link := library_by_name
		if resolved, resolve_error := os.get_absolute_path(foundation.SOURCE_FOLDER_PUBLIC, context.temp_allocator); resolve_error == nil {
			library_by_link = resolved
		}
		for item in collected {
			path := item.path
			if !strings.has_prefix(path, "/") {
				path = foundation.join(root, "/", path)
			}
			if !outside_module_source_has_a_place(path, build.source, library_by_link, "", build.target) && !outside_module_source_has_a_place(path, build.source, library_by_name, "", build.target) {
				fmt.eprintfln("modustool: module-build: %s: the source %s is refused: a source of a module is in the folder of the module (%s) or under it, in the source library %s (%s), or in the libraries of the compiler. Remove the import that names its package", build.name, path, build.source, foundation.SOURCE_LIBRARY_NAME, foundation.SOURCE_FOLDER_PUBLIC)
				return false
			}
		}
		dest_dir := foundation.join(FORMULA_MODUS_TREE_FOLDER, "/outside/", build.name)
		foundation.reset_folder(dest_dir) or_return
		fm_files := foundation.files_with_suffix(build.source, ".fm") or_return
		for src_path in fm_files {
			if strings.has_suffix(src_path, "_test.fm") {
				continue
			}
			dst_path := foundation.join(dest_dir, src_path[strings.last_index_byte(src_path, '/'):])
			foundation.file_copy_as_new(dst_path, src_path) or_return
		}
		_, installed := formula_module_install(toolchain, build, release = true)
		if !installed {
			return false
		}
		return outside_module_report(build)
	}
	if !module_compile(build) || !outside_module_sources_hold(build) || !module_convert(build) {
		return false
	}
	return outside_module_report(build)
}

// outside_module_report prints what the build wrote: the module file with
// its hash, which is its identity, the debug object, the hash of each
// import, and the names of the exports.
outside_module_report :: proc(build: foundation.Module_Description) -> bool {
	file := foundation.read_file(foundation.module_path(build.name)) or_return
	object := foundation.read_file(debug_object_path(build.name)) or_return
	fmt.printfln("modustool: the module %s: %s, %d bytes, hash %s", build.name, foundation.module_path(build.name), len(file), hash_as_hexadecimal(blake3.hash(file)))
	fmt.printfln("modustool: the debug object of %s: %s, %d bytes", build.name, debug_object_path(build.name), len(object))
	for name, index in build.imports {
		imported, _ := module.record(file, .Imports, u32(index + 1), module.Import)
		fmt.printfln("modustool: the module %s imports %s, hash %s", build.name, name, hash_as_hexadecimal(imported.hash))
	}
	export_count := int(module.count(file, .Exports)) - 1
	if export_count <= 0 {
		fmt.printfln("modustool: the module %s has no export", build.name)
		return true
	}
	names := strings.builder_make(context.temp_allocator)
	for export_index in 1 ..< module.count(file, .Exports) {
		fmt.sbprintf(&names, "%s%s", export_index > 1 ? ", " : "", module_export_name(file, export_index))
	}
	fmt.printfln("modustool: the module %s has %d exports: %s", build.name, export_count, strings.to_string(names))
	return true
}

// The command module-build. It reads the two folders as the developer
// typed them, from the folder where the command runs, then moves the
// process to the folder of the system: each path of a source of the
// system in the tool is a path from that folder.
run_module_build :: proc(args: []string) -> int {
	folder_argument, out_argument := "", ""
	system_argument := os.get_env(SYSTEM_FOLDER_VARIABLE, context.temp_allocator)
	for index := 0; index < len(args); index += 1 {
		argument := args[index]
		switch {
		case argument == "--system" || argument == "--out":
			if index + 1 >= len(args) {
				fmt.eprintln(MODULE_BUILD_USAGE)
				return foundation.EXIT_USAGE
			}
			if argument == "--system" {
				system_argument = args[index + 1]
			} else {
				out_argument = args[index + 1]
			}
			index += 1
		case strings.has_prefix(argument, "--") || folder_argument != "":
			fmt.eprintln(MODULE_BUILD_USAGE)
			return foundation.EXIT_USAGE
		case:
			folder_argument = argument
		}
	}
	if folder_argument == "" {
		fmt.eprintln(MODULE_BUILD_USAGE)
		return foundation.EXIT_USAGE
	}
	// With each link resolved: the compiler names a source where it is
	// after each link, and the tool compares its paths with this one.
	folder, folder_error := os.get_absolute_path(folder_argument, context.temp_allocator)
	if folder_error != nil || !os.is_dir(folder) {
		fmt.eprintfln("modustool: module-build: %s is not a folder", folder_argument)
		return foundation.EXIT_USAGE
	}
	out_typed := out_argument
	if out_typed == "" {
		out_typed = foundation.join(folder, "/", OUTSIDE_MODULE_OUTPUT_FOLDER)
	}
	if !foundation.make_folder(out_typed) {
		return foundation.EXIT_FAILURE
	}
	out, out_error := os.get_absolute_path(out_typed, context.temp_allocator)
	if out_error != nil {
		fmt.eprintfln("modustool: module-build: cannot find the folder of the outputs %s: %v", out_typed, out_error)
		return foundation.EXIT_FAILURE
	}
	if system_argument != "" {
		if os.is_file(foundation.join(strings.trim_right(system_argument, "/"), "/", SDK_MANIFEST_FILE_NAME)) {
			module_name := ""
			if manifest_bytes, err := os.read_entire_file(foundation.join(folder, "/", SDK_LANGUAGE_NEUTRAL_MANIFEST_NAME), context.temp_allocator); err == nil {
				if parsed_manifest, man_problem := manifest_parse(string(manifest_bytes)); man_problem == "" {
					module_name = parsed_manifest.name
				}
			} else if described, description_problem := outside_module_description(folder); description_problem == "" {
				module_name = described.name
			}
			if module_name == "" {
				module_name = "module"
			}
			output_file := foundation.join(out, "/", module_name, ".module")
			if problem := sdk_build_outside_module(system_argument, folder, output_file); problem != "" {
				fmt.eprintfln("modustool: module-build: %s", problem)
				return foundation.EXIT_FAILURE
			}
			written, read_ok := foundation.read_file(output_file)
			if !read_ok {
				return foundation.EXIT_FAILURE
			}
			fmt.printfln("modustool: the module %s: %s, %d bytes, hash %s", module_name, output_file, len(written), hash_as_hexadecimal(blake3.hash(written)))
			return 0
		}
		if move_error := os.set_working_directory(system_argument); move_error != nil {
			fmt.eprintfln("modustool: module-build: cannot enter the folder of the system %s: %v", system_argument, move_error)
			return foundation.EXIT_USAGE
		}
	}
	if !os.is_dir(foundation.SOURCE_FOLDER_PUBLIC) || !os.exists(RUNTIME_MEMORY) {
		system_folder, _ := os.get_working_directory(context.temp_allocator)
		fmt.eprintfln("modustool: module-build: %s is not the folder of the system: it has no %s or no %s. Name the folder of the system with --system, or with the environment variable %s", system_folder, foundation.SOURCE_FOLDER_PUBLIC, RUNTIME_MEMORY, SYSTEM_FOLDER_VARIABLE)
		return foundation.EXIT_USAGE
	}
	return outside_module_build(folder, out) ? 0 : foundation.EXIT_FAILURE
}

// The proof of the build of an outside module in `modustool check`
// (docs/TOOLS.md, "A module from a source outside the repository"). Each
// example is a module of the system: the tool copies its sources and its
// module.lex with no change to a folder outside the sources, and starts
// itself as a second process in the folder of the copy. So the check
// passes the path that a developer types.
Outside_Module_Example :: struct {
	name:        string, // The module of the system whose sources are copied; the folder of the copy has this name.
	source:      string,
	description: string, // The text of the module.lex of the copy. "": the module.lex of the source, copied as it is.
}

THIRD_PARTY_EXAMPLE_FOLDER :: foundation.BUILD_FOLDER + "/third_party_example"

// A module with an entry and no import, and a module with an import: the second
// needs the file of its import from the folder of the system while its
// own file goes to the folder of the copy.
OUTSIDE_MODULE_EXAMPLES :: [?]Outside_Module_Example {
	{name = "tally", source = foundation.DEMONSTRATION_MODULE_SOURCES + "tally"},
	{name = "agenda", source = foundation.DEMONSTRATION_MODULE_SOURCES + "agenda"},
}

outside_module_examples_check :: proc() -> bool {
	// The binary of this process, not the wrapper of the shell, which builds
	// the tool again.
	tool_path := foundation.tool_executable_path() or_return
	system_folder, folder_error := os.get_working_directory(context.temp_allocator)
	if folder_error != nil {
		fmt.eprintfln("modustool: test failed: cannot read the folder of the system: %v", folder_error)
		return false
	}
	examples := OUTSIDE_MODULE_EXAMPLES
	for example in examples {
		outside_module_example_check(tool_path, system_folder, example) or_return
	}
	return true
}

// outside_module_example_build copies the sources of an example to its
// folder outside the sources, writes its module.lex, and builds it
// as a developer does: the tool, started in that folder, with the folder
// of the system as an argument. It gives the folder.
outside_module_example_build :: proc(tool_path, system_folder: string, example: Outside_Module_Example) -> (folder: string, ok: bool) {
	folder = foundation.join(THIRD_PARTY_EXAMPLE_FOLDER, "/", example.name)
	foundation.reset_folder(folder) or_return
	source_suffix := formula_folder_is_native(example.source) ? ".fm" : ".odin"
	sources := foundation.files_with_suffix(example.source, source_suffix) or_return
	assembly := foundation.files_with_suffix(example.source, ".asm") or_return
	if len(sources) == 0 {
		fmt.eprintfln("modustool: test failed: %s has no source file", example.source)
		return "", false
	}
	for list in ([2][]string{sources, assembly}) {
		for source in list {
			copied_file := foundation.join(folder, source[strings.last_index_byte(source, '/'):])
			if copy_error := os.copy_file(copied_file, source); copy_error != nil {
				fmt.eprintfln("modustool: test failed: cannot copy %s to %s: %v", source, copied_file, copy_error)
				return "", false
			}
		}
	}
	description_path := foundation.join(folder, "/", foundation.MODULE_DESCRIPTION_FILE_NAME)
	description := example.description
	if description == "" {
		source_description := foundation.read_file(foundation.join(example.source, "/", foundation.MODULE_DESCRIPTION_FILE_NAME)) or_return
		description = string(source_description)
	}
	if write_error := os.write_entire_file(description_path, description); write_error != nil {
		fmt.eprintfln("modustool: test failed: cannot write %s: %v", description_path, write_error)
		return "", false
	}
	// As a developer types it: in the folder of the module, with the
	// folder of the system as an argument.
	command := [?]string{tool_path, "module-build", ".", "--system", system_folder}
	state, standard_output, standard_error, start_error := os.process_exec({working_dir = folder, command = command[:]}, context.temp_allocator)
	os.write(os.stdout, standard_output)
	os.write(os.stderr, standard_error)
	if start_error != nil || !state.exited || !state.success {
		fmt.eprintfln("modustool: test failed: `module-build . --system %s` in %s did not build the module %s", system_folder, folder, example.name)
		return "", false
	}
	return folder, true
}

@(private = "file")
outside_module_example_check :: proc(tool_path, system_folder: string, example: Outside_Module_Example) -> bool {
	folder := outside_module_example_build(tool_path, system_folder, example) or_return
	source_suffix := formula_folder_is_native(example.source) ? ".fm" : ".odin"
	sources := foundation.files_with_suffix(example.source, source_suffix) or_return
	out := foundation.join(folder, "/", OUTSIDE_MODULE_OUTPUT_FOLDER)
	built := foundation.read_file(foundation.join(out, "/", example.name, ".module")) or_return
	if load_error := module.validate(built); load_error != .None {
		fmt.eprintfln("modustool: test failed: the loader refuses the module %s that was built from %s: %v", example.name, folder, load_error)
		return false
	}
	// The module of the system from the same sources: the same exports
	// with the same call forms, and the same line of documentation.
	of_the_system := foundation.read_file(foundation.module_path(example.name)) or_return
	export_count := module.count(built, .Exports)
	if export_count != module.count(of_the_system, .Exports) {
		fmt.eprintfln("modustool: test failed: the module %s that was built from %s has %d exports, the module of the system has %d", example.name, folder, int(export_count) - 1, int(module.count(of_the_system, .Exports)) - 1)
		return false
	}
	for export_index in 1 ..< export_count {
		built_form, built_readable := call_form_of_export(built, export_index)
		system_form, system_readable := call_form_of_export(of_the_system, export_index)
		if !built_readable || !system_readable || module_export_name(built, export_index) != module_export_name(of_the_system, export_index) || call_forms_difference(built_form, system_form) != "" {
			fmt.eprintfln("modustool: test failed: export %d of the module %s that was built from %s is not the export %s of the module of the system", export_index, example.name, folder, module_export_name(of_the_system, export_index))
			return false
		}
	}
	built_about, _ := module.documentation(built)
	system_about, _ := module.documentation(of_the_system)
	if built_about != system_about {
		fmt.eprintfln("modustool: test failed: the module %s that was built from %s has another line of documentation than the module of the system", example.name, folder)
		return false
	}
	// The import table names the file of each import of the build of the
	// system, in the order of its module description.
	imports: []string
	for row in foundation.module_descriptions() {
		if row.name == example.name {
			imports = row.imports
		}
	}
	if int(module.count(built, .Imports)) != len(imports) + 1 {
		fmt.eprintfln("modustool: test failed: the module %s that was built from %s has %d imports, its module description has %d", example.name, folder, int(module.count(built, .Imports)) - 1, len(imports))
		return false
	}
	for name, index in imports {
		imported, _ := module.record(built, .Imports, u32(index + 1), module.Import)
		import_file := foundation.read_file(foundation.module_path(name)) or_return
		if imported.hash != blake3.hash(import_file) {
			fmt.eprintfln("modustool: test failed: import %d of the module %s that was built from %s does not name the hash of %s", index + 1, example.name, folder, foundation.module_path(name))
			return false
		}
	}
	// The debug object: no path of the host, and the sources of the copy
	// by the name of its folder.
	object := foundation.read_file(foundation.join(out, "/", example.name, ".debug")) or_return
	parts, fault := debug_object.tables(object)
	if fault != .None {
		fmt.eprintfln("modustool: test failed: the debug object of the module %s that was built from %s is refused: %s", example.name, folder, debug_object.fault_sentences[fault])
		return false
	}
	named_sources := 0
	for file in parts.files[min(1, len(parts.files)):] {
		path := debug_object.text_of(parts.strings, file.path_offset, file.path_count)
		if strings.has_prefix(path, "/") {
			fmt.eprintfln("modustool: test failed: the debug object of the module %s that was built from %s names the source %s by a path of the host", example.name, folder, path)
			return false
		}
		if strings.has_prefix(path, foundation.join(example.name, "/")) {
			named_sources += 1
		}
	}
	if named_sources == 0 {
		fmt.eprintfln("modustool: test failed: the debug object of the module %s that was built from %s names no source as %s/<file>", example.name, folder, example.name)
		return false
	}
	// A fact, not a condition: the path of a package can change the order
	// of its procedures, so the two files can differ with the same
	// procedures (src/md/infrastructure/third_party_module.md).
	built_hash := blake3.hash(built)
	system_hash := blake3.hash(of_the_system)
	foundation.test_passed_print(
		"the module %s, built by `module-build` from a copy of the %d source files of %s in %s: the loader accepts it, its %d exports have the names and the call forms of the module of the system, its import table names the hash of each of its %d imports, and its debug object names %d of its sources from the folder %s; its hash is %s, the hash of the module of the system is %s: %s",
		example.name,
		len(sources),
		example.source,
		folder,
		int(export_count) - 1,
		len(imports),
		named_sources,
		example.name,
		hash_as_hexadecimal(built_hash),
		hash_as_hexadecimal(system_hash),
		built_hash == system_hash ? "the same bytes" : "not the same bytes; the path of a package can change the order of its procedures",
	)
	return true
}

// The name of the outside module that the test of the disk processes starts
// in a machine: the sources of the module visitor, copied outside the
// sources and built by `module-build` under this name, which is no module
// of the boot image.
OUTSIDE_DISK_MODULE :: "outsider"

// The name of a second module from the same copy, built with one more
// setting: it writes to the address 0 after its start, and the test reads
// its stop report. Its folder is the folder of the copy, so its debug
// object names its sources from the folder `outsider` too.
OUTSIDE_FAULT_MODULE :: "outsider_fault"

// The module.lex of each of the two builds of the copy.
OUTSIDE_DISK_MODULE_DESCRIPTION :: `{ name = "` + OUTSIDE_DISK_MODULE + `", about = "The module visitor, built outside the sources", form = .Process, defines = { BUILT_OUTSIDE = true } }
`
OUTSIDE_FAULT_MODULE_DESCRIPTION :: `{ name = "` + OUTSIDE_FAULT_MODULE + `", about = "The module visitor, built outside the sources, which writes to the address 0 after its start", form = .Process, defines = { BUILT_OUTSIDE = true, FAULTS_AFTER_THE_START = true } }
`
// outside_module_for_a_disk builds that module as a developer does, and
// gives its file and its debug object. With `faults`, it builds the module
// OUTSIDE_FAULT_MODULE from the same folder. The folder is written again
// at each build: the bytes that a build gave are read before the next one.
outside_module_for_a_disk :: proc(faults := false) -> (file: []u8, debug_file: []u8, ok: bool) {
	tool_path := foundation.tool_executable_path() or_return
	system_folder, folder_error := os.get_working_directory(context.temp_allocator)
	if folder_error != nil {
		fmt.eprintfln("modustool: test failed: cannot read the folder of the system: %v", folder_error)
		return nil, nil, false
	}
	module_name := faults ? OUTSIDE_FAULT_MODULE : OUTSIDE_DISK_MODULE
	description := faults ? OUTSIDE_FAULT_MODULE_DESCRIPTION : OUTSIDE_DISK_MODULE_DESCRIPTION
	example := Outside_Module_Example{name = OUTSIDE_DISK_MODULE, source = foundation.TEST_MODULE_SOURCES + foundation.DISK_MODULE_NAME, description = description}
	folder := outside_module_example_build(tool_path, system_folder, example) or_return
	out := foundation.join(folder, "/", OUTSIDE_MODULE_OUTPUT_FOLDER, "/", module_name)
	file = foundation.read_file(foundation.join(out, ".module")) or_return
	debug_file = foundation.read_file(foundation.join(out, ".debug")) or_return
	return file, debug_file, true
}

// The command module-disk: it writes a data disk whose store `module_files`
// holds module files, each under the name of its file, and the debug
// object of each one that has the file `<name>.debug` beside it, under the
// hash of the module. A machine with that disk starts each one with
// `start_from_disk` and its hash, which the command prints; the debugger
// names its procedures and its lines. It writes no disk over a file that
// exists: a data disk holds the stores of a principal.
run_module_disk :: proc(args: []string) -> int {
	if len(args) < 2 {
		fmt.eprintln("modustool: module-disk <disk file to write> <module file> [<module file> ...]")
		return foundation.EXIT_USAGE
	}
	disk := args[0]
	if os.exists(disk) {
		fmt.eprintfln("modustool: module-disk: %s exists, and a data disk holds the stores of a principal: remove it, or name another file", disk)
		return foundation.EXIT_USAGE
	}
	files := make([dynamic]Module_File, context.temp_allocator)
	for path in args[1:] {
		bytes, read := foundation.read_file(path)
		if !read {
			return foundation.EXIT_FAILURE
		}
		if load_error := module.validate(bytes); load_error != .None {
			fmt.eprintfln("modustool: module-disk: %s is not a module file that the loader takes: %v", path, load_error)
			return foundation.EXIT_FAILURE
		}
		name := path
		if slash := strings.last_index_byte(name, '/'); slash >= 0 {
			name = name[slash + 1:]
		}
		name = strings.trim_suffix(name, ".module")
		append(&files, Module_File{name = name, bytes = bytes})
		// The debug object that module-build wrote beside the module file
		// goes beside it in the store, named by the hash of the module.
		debug_path := foundation.join(strings.trim_suffix(path, ".module"), ".debug")
		if !os.exists(debug_path) {
			fmt.printfln("modustool: module-disk: %s has no debug object beside it: the debugger names no procedure of %s", path, name)
			continue
		}
		object, object_read := foundation.read_file(debug_path)
		if !object_read {
			return foundation.EXIT_FAILURE
		}
		debug_file, accepted := module_debug_object_file(name, bytes, object)
		if !accepted {
			return foundation.EXIT_FAILURE
		}
		append(&files, debug_file)
	}
	if !module_disk_write(disk, files[:]) {
		return foundation.EXIT_FAILURE
	}
	for file in files {
		if disk_process.debug_object_name_is(file.name) {
			continue
		}
		digits: [disk_process.HASH_DIGITS]u8
		disk_process.hash_write(&digits, blake3.hash(file.bytes))
		fmt.printfln("modustool: in the console of a machine with this disk: start_from_disk(\"%s\", \"%s\")", file.name, string(digits[:]))
	}
	return 0
}
