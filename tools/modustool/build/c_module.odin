// The one reader of a recipe of a C package and the one build of a C module
// with clang (src/md/features/c_compiler.md, "The C packages of lexpkgs").
// The recipe reader refuses each key that it does not know; the build
// compiles, links, checks and converts, and `modustool c-module` runs it.
package build

import "base:runtime"
import "core:encoding/base64"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import "core:sync"
import "modus:contract/call_outcome"
import module "modus:contract/module"
import "modustool:foundation"

// The keys of a recipe (the design of lexpkgs, src/md/c_packages.md, "The
// form of a C package").
C_Recipe_Key :: enum {
	Recipe,
	Version,
	License,
	Source,
	Source_Hash,
	Unpack,
	Root,
	Runtime,
	Patch,
	Force_Include,
	Compile,
	Adapter,
	Manifest,
	Include,
	Define,
	Flag,
	Test,
}

@(rodata)
C_RECIPE_KEY_WORDS := [C_Recipe_Key]string {
	.Recipe        = "recipe",
	.Version       = "version",
	.License       = "license",
	.Source        = "source",
	.Source_Hash   = "source_hash",
	.Unpack        = "unpack",
	.Root          = "root",
	.Runtime       = "runtime",
	.Patch         = "patch",
	.Force_Include = "force_include",
	.Compile       = "compile",
	.Adapter       = "adapter",
	.Manifest      = "manifest",
	.Include       = "include",
	.Define        = "define",
	.Flag          = "flag",
	.Test          = "test",
}

C_RECIPE_SINGLE_KEYS :: bit_set[C_Recipe_Key]{.Recipe, .Version, .License, .Source, .Source_Hash, .Unpack, .Root, .Runtime, .Manifest}
C_RECIPE_REQUIRED_KEYS :: bit_set[C_Recipe_Key]{.Recipe, .Version, .License, .Source, .Source_Hash, .Unpack, .Root, .Runtime, .Compile, .Adapter, .Manifest, .Test}
// The keys whose value is a path: in the folder of the package, or in the
// root of the source for compile and in the archive for root.
C_RECIPE_PATH_KEYS :: bit_set[C_Recipe_Key]{.Root, .Patch, .Force_Include, .Compile, .Adapter, .Manifest, .Include}

C_Recipe_Unpack :: enum {
	Tar_Gz,
	Zip,
}

@(rodata)
C_RECIPE_UNPACK_WORDS := [C_Recipe_Unpack]string {
	.Tar_Gz = "tar.gz",
	.Zip    = "zip",
}

// The C runtime that a recipe names. The thin libc of modus is the one
// runtime: it is the C runtime of the platform.
C_Recipe_Runtime :: enum {
	Thin_Libc,
}

@(rodata)
C_RECIPE_RUNTIME_WORDS := [C_Recipe_Runtime]string {
	.Thin_Libc = "thin_libc",
}

C_Recipe :: struct {
	name:           string,
	version:        string,
	license:        string,
	source:         string,
	source_hash:    string,
	unpack:         C_Recipe_Unpack,
	root:           string,
	runtime:        C_Recipe_Runtime,
	manifest:       string,
	patches:        []string,
	force_includes: []string,
	compiles:       []string,
	adapters:       []string,
	includes:       []string,
	defines:        []string,
	flags:          []string,
	tests:          []string,
}

// The folder of the thin libc in the repository of modus, and its C files
// that "runtime: thin_libc" adds to a module.
C_THIN_LIBC_FOLDER :: "src/outside/c_programs/thin_libc"
@(rodata)
C_THIN_LIBC_FILES := [?]string{"modus_thin_libc.c", "modus_thin_libc_memory.c", "modus_thin_libc_math.c"}

// The variable that names the tree of lexpkgs that pins.lex pins; the shell
// and the checks of the flake set it.
LEXPKGS_SOURCE_VARIABLE :: "LEXPKGS_SOURCE"

// The answer of an export that can fail, Modus_Answer in C: the call
// outcome in rax and the value in rdx (src/md/api/call_outcome.md).
C_Answer :: struct {
	outcome: call_outcome.Call_Outcome,
	value:   i64,
}
#assert(size_of(C_Answer) == 16)

c_recipe_key_of_word :: proc(word: string) -> (key: C_Recipe_Key, known: bool) {
	for candidate in C_Recipe_Key {
		if C_RECIPE_KEY_WORDS[candidate] == word {
			return candidate, true
		}
	}
	return {}, false
}

// c_recipe_parse reads the text of the recipe of the package name. It gives
// the first fault with its line, and refuses a key that it does not know, a
// key that is missing, a single key written twice, and a path that leaves
// its folder. The texts of the recipe are slices of text.
c_recipe_parse :: proc(name: string, text: string, allocator := context.temp_allocator) -> (recipe: C_Recipe, problem: string) {
	context.allocator = allocator
	counts: [C_Recipe_Key]int
	patches := make([dynamic]string)
	force_includes := make([dynamic]string)
	compiles := make([dynamic]string)
	adapters := make([dynamic]string)
	includes := make([dynamic]string)
	defines := make([dynamic]string)
	flags := make([dynamic]string)
	tests := make([dynamic]string)
	for line, index in strings.split_lines(text) {
		trimmed := strings.trim_space(line)
		if trimmed == "" || strings.has_prefix(trimmed, "#") {
			continue
		}
		colon := strings.index(trimmed, ": ")
		if colon <= 0 {
			return {}, fmt.aprintf("line %d: the line has no key", index + 1)
		}
		key, known := c_recipe_key_of_word(trimmed[:colon])
		if !known {
			return {}, fmt.aprintf("line %d: the key %q is unknown", index + 1, trimmed[:colon])
		}
		// The line is trimmed, so a value after ": " is never empty.
		value := strings.trim_space(trimmed[colon + 2:])
		counts[key] += 1
		if key in C_RECIPE_SINGLE_KEYS && counts[key] > 1 {
			return {}, fmt.aprintf("line %d: the key %s is written twice", index + 1, C_RECIPE_KEY_WORDS[key])
		}
		if key in C_RECIPE_PATH_KEYS {
			if path_problem := c_recipe_relative_path_problem(value); path_problem != "" {
				return {}, fmt.aprintf("line %d: the path %q %s", index + 1, value, path_problem)
			}
		}
		switch key {
		case .Recipe:
			if value != name {
				return {}, fmt.aprintf("line %d: the recipe %q is in the file of %q", index + 1, value, name)
			}
			recipe.name = value
		case .Version:
			recipe.version = value
		case .License:
			recipe.license = value
		case .Source:
			if !strings.has_prefix(value, "https://") {
				return {}, fmt.aprintf("line %d: the source %q is not fetched over https", index + 1, value)
			}
			recipe.source = value
		case .Source_Hash:
			if !strings.has_prefix(value, "sha256-") || len(value) != len("sha256-") + 44 {
				return {}, fmt.aprintf("line %d: the hash %q is not the SRI form of a SHA-256", index + 1, value)
			}
			digest, decode_error := base64.decode(value[len("sha256-"):], allocator = context.temp_allocator)
			if decode_error != nil || len(digest) != 32 {
				return {}, fmt.aprintf("line %d: the hash %q is not 32 bytes of base64", index + 1, value)
			}
			recipe.source_hash = value
		case .Unpack:
			found := false
			for form in C_Recipe_Unpack {
				if C_RECIPE_UNPACK_WORDS[form] == value {
					recipe.unpack = form
					found = true
				}
			}
			if !found {
				return {}, fmt.aprintf("line %d: the form %q is not tar.gz or zip", index + 1, value)
			}
		case .Root:
			recipe.root = value
		case .Runtime:
			found := false
			for candidate in C_Recipe_Runtime {
				if C_RECIPE_RUNTIME_WORDS[candidate] == value {
					recipe.runtime = candidate
					found = true
				}
			}
			if !found {
				return {}, fmt.aprintf("line %d: the runtime %q is not thin_libc", index + 1, value)
			}
		case .Manifest:
			recipe.manifest = value
		case .Patch:
			append(&patches, value)
		case .Force_Include:
			append(&force_includes, value)
		case .Compile:
			append(&compiles, value)
		case .Adapter:
			append(&adapters, value)
		case .Include:
			append(&includes, value)
		case .Define:
			if strings.index_byte(value, '=') <= 0 {
				return {}, fmt.aprintf("line %d: the definition %q is not NAME=VALUE", index + 1, value)
			}
			append(&defines, value)
		case .Flag:
			append(&flags, value)
		case .Test:
			append(&tests, value)
		}
	}
	for key in C_RECIPE_REQUIRED_KEYS {
		if counts[key] == 0 {
			return {}, fmt.aprintf("the key %s is missing", C_RECIPE_KEY_WORDS[key])
		}
	}
	recipe.patches = patches[:]
	recipe.force_includes = force_includes[:]
	recipe.compiles = compiles[:]
	recipe.adapters = adapters[:]
	recipe.includes = includes[:]
	recipe.defines = defines[:]
	recipe.flags = flags[:]
	recipe.tests = tests[:]
	return recipe, ""
}

// A path of a recipe stays in its folder: no absolute path, no "..".
@(private = "file")
c_recipe_relative_path_problem :: proc(path: string) -> string {
	if strings.has_prefix(path, "/") {
		return "is absolute"
	}
	for part in strings.split(path, "/", context.temp_allocator) {
		if part == ".." {
			return "leaves its folder"
		}
	}
	return ""
}

// The folders of the build of the module of one recipe.
C_Package_Folders :: struct {
	package_folder:   string, // <catalog>/pkgs/<name>: the files of the package.
	glue:             string, // <catalog>/glue: the glue that each package shares.
	contract_headers: string, // The headers that `modustool c-headers` writes.
	thin_libc:        string, // The thin libc of modus.
	source_root:      string, // The patched root of the source of the recipe.
}

// One C file of a module and the flags of its compile.
C_Unit :: struct {
	source: string,
	flags:  []string,
}

// What becomes one module: its C files, its manifest, and the folders whose
// headers its files may read.
C_Module_Plan :: struct {
	name:           string,
	units:          []C_Unit,
	manifest_text:  string,
	header_folders: []string,
}

// c_recipe_module_plan gives the plan of the module of a recipe: the files of
// the source with the flags of a module, of the recipe and the forced
// headers; the adapters with the same flags and no forced header; the thin
// libc with the flags of a module only. It refuses a file of the package or
// of the source that does not exist.
c_recipe_module_plan :: proc(recipe: C_Recipe, folders: C_Package_Folders, allocator := context.temp_allocator) -> (plan: C_Module_Plan, problem: string) {
	context.allocator = allocator
	package_paths := make([dynamic]string)
	append(&package_paths, recipe.manifest)
	append(&package_paths, ..recipe.adapters)
	append(&package_paths, ..recipe.force_includes)
	append(&package_paths, ..recipe.includes)
	append(&package_paths, ..recipe.patches)
	for path in package_paths {
		if !os.exists(c_package_path(folders, path)) {
			return {}, fmt.aprintf("the file %q of the package %s does not exist", path, recipe.name)
		}
	}
	for path in recipe.compiles {
		if !os.exists(strings.concatenate({folders.source_root, "/", path})) {
			return {}, fmt.aprintf("the file %q of the source of %s does not exist", path, recipe.name)
		}
	}
	manifest_path := c_package_path(folders, recipe.manifest)
	manifest_text, read_error := os.read_entire_file(manifest_path, allocator)
	if read_error != nil {
		return {}, fmt.aprintf("cannot read the manifest %s: %v", manifest_path, read_error)
	}

	thin_libc_include := strings.concatenate({folders.thin_libc, "/include"})
	common := make([dynamic]string)
	append(&common, ..c_compile_flags[:])
	append(&common, ..recipe.flags)
	for definition in recipe.defines {
		append(&common, strings.concatenate({"-D", definition}))
	}
	for folder in recipe.includes {
		append(&common, "-I", c_package_path(folders, folder))
	}
	// The folders of the package and of modus come before the root of the
	// source, so a header of the thin libc wins over a header of the same
	// name there.
	append(&common, "-I", folders.package_folder, "-I", folders.glue, "-I", folders.contract_headers, "-I", thin_libc_include, "-I", folders.thin_libc, "-I", folders.source_root)
	source_flags := make([dynamic]string)
	append(&source_flags, ..common[:])
	for header in recipe.force_includes {
		append(&source_flags, "-include", c_package_path(folders, header))
	}
	runtime_flags := make([dynamic]string)
	append(&runtime_flags, ..c_compile_flags[:])
	append(&runtime_flags, "-I", thin_libc_include, "-I", folders.thin_libc)

	units := make([dynamic]C_Unit)
	for path in recipe.compiles {
		append(&units, C_Unit{strings.concatenate({folders.source_root, "/", path}), source_flags[:]})
	}
	for path in recipe.adapters {
		append(&units, C_Unit{c_package_path(folders, path), common[:]})
	}
	switch recipe.runtime {
	case .Thin_Libc:
		for file in C_THIN_LIBC_FILES {
			append(&units, C_Unit{strings.concatenate({folders.thin_libc, "/", file}), runtime_flags[:]})
		}
	}
	header_folders := make([]string, 5)
	header_folders[0] = folders.package_folder
	header_folders[1] = folders.glue
	header_folders[2] = folders.contract_headers
	header_folders[3] = folders.thin_libc
	header_folders[4] = folders.source_root
	return {recipe.name, units[:], string(manifest_text), header_folders}, ""
}

// c_package_path gives the path of a file that a recipe names in its package.
c_package_path :: proc(folders: C_Package_Folders, path: string, allocator := context.temp_allocator) -> string {
	return strings.concatenate({folders.package_folder, "/", path}, allocator)
}

// The result of the build of a C module. The build fails with problem; the
// three checks fill their lists, and c_module_build_problem turns each one
// into a refusal.
C_Module_Build :: struct {
	file:                   []u8,
	problem:                string, // "" when each step passed.
	undefined_symbols:      string,
	host_instruction_lines: []string,
	headers_outside:        []string,
	instruction_count:      int,
}

// Instructions that reach the host or the privileged machine. A C module
// runs none of them: it reaches the machine through its exports only. int3
// is allowed only as the padding that the linker puts before the start of a
// function, which no jump reaches.
@(rodata)
C_HOST_INSTRUCTIONS := [?]string{"syscall", "sysenter", "sysexit", "sysret", "int", "into", "in", "out", "ins", "outs", "hlt", "cli", "sti", "cpuid", "rdtsc", "rdtscp", "rdrand", "rdseed", "rdpid", "lgdt", "lidt", "wrmsr", "rdmsr", "invlpg", "swapgs", "iretq"}

// Plan value: the compiles that run at once. A program of many files
// compiles on each core, and tests that build at once do not start hundreds
// of compilers.
C_COMPILES_AT_ONCE :: 16

@(private = "file")
c_build_folder_count: int

@(private = "file")
C_Running_Compile :: struct {
	process:    os.Process,
	source:     string,
	diagnostic: string,
}

// c_module_build compiles, links, checks and converts the C of a plan in a
// folder of its own under work_folder. The file and the texts of the result
// go to result_allocator.
c_module_build :: proc(plan: C_Module_Plan, work_folder: string, result_allocator := context.allocator) -> C_Module_Build {
	inner := c_module_build_in_temporary_memory(plan, work_folder)
	return C_Module_Build {
		file = slice.clone(inner.file, result_allocator),
		problem = strings.clone(inner.problem, result_allocator),
		undefined_symbols = strings.clone(inner.undefined_symbols, result_allocator),
		host_instruction_lines = c_clone_texts(inner.host_instruction_lines, result_allocator),
		headers_outside = c_clone_texts(inner.headers_outside, result_allocator),
		instruction_count = inner.instruction_count,
	}
}

@(private = "file")
c_clone_texts :: proc(texts: []string, allocator: runtime.Allocator) -> []string {
	result := make([]string, len(texts), allocator)
	for text, index in texts {
		result[index] = strings.clone(text, allocator)
	}
	return result
}

// c_module_build_problem gives the first refusal of a build: its problem,
// then a symbol that the module does not define, an instruction that
// reaches the host, a header that the plan does not allow, and a module
// that its check refuses.
c_module_build_problem :: proc(built: C_Module_Build) -> string {
	if built.problem != "" {
		return built.problem
	}
	if built.undefined_symbols != "" {
		return fmt.tprintf("the object needs symbols that no part defines:\n%s", built.undefined_symbols)
	}
	if len(built.host_instruction_lines) > 0 {
		return fmt.tprintf("the object holds %d instructions that reach the host, the first: %s", len(built.host_instruction_lines), built.host_instruction_lines[0])
	}
	if len(built.headers_outside) > 0 {
		return fmt.tprintf("the compile read %d headers outside the folders of the plan, the first: %s", len(built.headers_outside), built.headers_outside[0])
	}
	if check := module.validate(built.file); check != .None {
		return fmt.tprintf("the check of the module refused it: %v", check)
	}
	return ""
}

@(private = "file")
c_run_tool :: proc(command: []string, working_folder: string) -> (ok: bool, output: string) {
	state, standard_output, standard_error, error := os.process_exec({command = command, working_dir = working_folder}, context.allocator)
	if error != nil {
		return false, fmt.aprintf("cannot start %s: %v", command[0], error)
	}
	if state.success {
		return true, string(standard_output)
	}
	return false, strings.concatenate({string(standard_output), string(standard_error)})
}

@(private = "file")
c_module_build_in_temporary_memory :: proc(plan: C_Module_Plan, work_folder: string) -> (built: C_Module_Build) {
	context.allocator = context.temp_allocator
	if work_folder == "" {
		built.problem = "the build has no work folder"
		return
	}
	relative_work := fmt.aprintf("%s/c_module_%s_%d_%d", strings.trim_right(work_folder, "/"), plan.name, os.get_pid(), sync.atomic_add(&c_build_folder_count, 1))
	_ = os.remove_all(relative_work)
	if os.make_directory_all(relative_work) != nil {
		built.problem = fmt.aprintf("cannot make %s", relative_work)
		return
	}
	// Each tool runs inside the work folder, so a path of a file in it must
	// not be relative to the folder of the tool.
	work, absolute_error := filepath.abs(relative_work, context.allocator)
	if absolute_error != nil {
		built.problem = fmt.aprintf("cannot read the path %s", relative_work)
		return
	}
	defer _ = os.remove_all(work)

	// Each compile writes its object, the list of the headers that it read
	// (-MD), and its diagnostics to a file of the work folder.
	objects := make([dynamic]string)
	dependencies := make([dynamic]string)
	running := make([dynamic]C_Running_Compile)
	finish_oldest :: proc(running: ^[dynamic]C_Running_Compile, built: ^C_Module_Build) {
		oldest := running[0]
		ordered_remove(running, 0)
		state, error := os.process_wait(oldest.process)
		if built.problem == "" && (error != nil || !state.success) {
			diagnostic, _ := os.read_entire_file(oldest.diagnostic, context.allocator)
			built.problem = fmt.aprintf("clang refused %s:\n%s", oldest.source, string(diagnostic))
		}
	}
	for unit, index in plan.units {
		object := fmt.aprintf("%s/object_%d.o", work, index)
		dependency := fmt.aprintf("%s/object_%d.d", work, index)
		diagnostic := fmt.aprintf("%s/object_%d.txt", work, index)
		command := make([dynamic]string)
		append(&command, "clang")
		append(&command, ..unit.flags)
		append(&command, "-MD", "-MF", dependency, "-c", "-o", object, unit.source)
		diagnostic_file, create_error := os.create(diagnostic)
		if create_error != nil {
			built.problem = fmt.aprintf("cannot make %s", diagnostic)
			break
		}
		process, start_error := os.process_start({command = command[:], working_dir = work, stdout = diagnostic_file, stderr = diagnostic_file})
		os.close(diagnostic_file)
		if start_error != nil {
			built.problem = fmt.aprintf("cannot start clang: %v", start_error)
			break
		}
		append(&running, C_Running_Compile{process, unit.source, diagnostic})
		append(&objects, object)
		append(&dependencies, dependency)
		if len(running) >= C_COMPILES_AT_ONCE {
			finish_oldest(&running, &built)
		}
	}
	for len(running) > 0 {
		finish_oldest(&running, &built)
	}
	if built.problem != "" {
		return
	}

	// The headers that the compiler read: the folders of the plan only, never
	// a header of a C library of the host.
	headers_outside := make([dynamic]string)
	for dependency in dependencies {
		text, read_error := os.read_entire_file(dependency, context.allocator)
		if read_error != nil {
			built.problem = fmt.aprintf("cannot read %s", dependency)
			return
		}
		joined, _ := strings.replace_all(string(text), "\\\n", " ")
		for path, path_index in strings.fields(joined) {
			if path_index == 0 || path == "" {
				continue
			}
			inside := false
			for folder in plan.header_folders {
				inside ||= strings.has_prefix(path, folder)
			}
			if !inside {
				append(&headers_outside, path)
			}
		}
	}
	built.headers_outside = headers_outside[:]

	combined := fmt.aprintf("%s/combined.o", work)
	link_command := make([dynamic]string)
	append(&link_command, "ld.lld", "-r", "-o", combined)
	append(&link_command, ..objects[:])
	ok, output := c_run_tool(link_command[:], work)
	if !ok {
		built.problem = fmt.aprintf("ld.lld -r failed:\n%s", output)
		return
	}
	ok, output = c_run_tool({"llvm-nm", "-u", combined}, work)
	if !ok {
		built.problem = fmt.aprintf("llvm-nm failed:\n%s", output)
		return
	}
	built.undefined_symbols = strings.trim_space(output)

	ok, output = c_run_tool({"llvm-objdump", "-d", "--no-show-raw-insn", combined}, work)
	if !ok {
		built.problem = fmt.aprintf("llvm-objdump failed:\n%s", output)
		return
	}
	host_lines := make([dynamic]string)
	padding := make([dynamic]string)
	for line in strings.split_lines(output) {
		// An instruction line is "<address>: <tab><mnemonic><tab><operands>";
		// a line of a symbol is "<address> <name>:"; an empty line ends a
		// function.
		parts := strings.split(line, "\t")
		if len(parts) < 2 || !strings.has_suffix(strings.trim_space(parts[0]), ":") {
			clear(&padding)
			continue
		}
		mnemonic := strings.trim_space(parts[1])
		if space := strings.index_byte(mnemonic, ' '); space >= 0 {
			mnemonic = mnemonic[:space]
		}
		if mnemonic == "" {
			continue
		}
		built.instruction_count += 1
		if mnemonic == "int3" {
			append(&padding, line)
			continue
		}
		// An int3 that an instruction follows in the same function is no padding.
		append(&host_lines, ..padding[:])
		clear(&padding)
		for host in C_HOST_INSTRUCTIONS {
			if mnemonic == host || mnemonic == strings.concatenate({host, "b"}) || mnemonic == strings.concatenate({host, "l"}) || mnemonic == strings.concatenate({host, "w"}) {
				append(&host_lines, line)
			}
		}
	}
	built.host_instruction_lines = host_lines[:]

	elf, read_error := os.read_entire_file(combined, context.allocator)
	if read_error != nil {
		built.problem = fmt.aprintf("cannot read %s", combined)
		return
	}
	manifest, manifest_problem := manifest_parse(plan.manifest_text)
	if manifest_problem != "" {
		built.problem = fmt.aprintf("the manifest is refused: %s", manifest_problem)
		return
	}
	file, converted := convert_elf_with_manifest(elf, manifest, nil)
	if !converted {
		built.problem = "the converter refused the object"
		return
	}
	built.file = file
	return
}

// c_package_folders gives the folders of the build of the recipe at
// recipe_path, which is <catalog>/pkgs/<name>/<name>.recipe: the glue of the
// catalog is <catalog>/glue. It writes the contract headers into
// work_folder. The tool runs from the root of the repository, where the
// thin libc is.
c_package_folders :: proc(recipe_path: string, source_root: string, work_folder: string, allocator := context.temp_allocator) -> (name: string, folders: C_Package_Folders, problem: string) {
	context.allocator = allocator
	// The absolute path of a path that does not exist cannot be read.
	if !os.is_file(recipe_path) {
		return "", {}, fmt.aprintf("the recipe %s does not exist", recipe_path)
	}
	absolute, absolute_error := filepath.abs(recipe_path, allocator)
	if absolute_error != nil {
		return "", {}, fmt.aprintf("cannot read the path %s", recipe_path)
	}
	package_folder := filepath.dir(absolute)
	pkgs_folder := filepath.dir(package_folder)
	name = strings.trim_suffix(filepath.base(absolute), ".recipe")
	if !strings.has_suffix(absolute, ".recipe") || filepath.base(package_folder) != name || filepath.base(pkgs_folder) != "pkgs" {
		return "", {}, fmt.aprintf("the recipe %s is not at pkgs/<name>/<name>.recipe of a catalog", recipe_path)
	}
	catalog := filepath.dir(pkgs_folder)
	glue := strings.concatenate({catalog, "/glue"})
	if !os.is_dir(glue) {
		return "", {}, fmt.aprintf("the catalog %s has no folder glue", catalog)
	}
	if !os.is_dir(source_root) {
		return "", {}, fmt.aprintf("the source root %s is not a folder", source_root)
	}
	thin_libc, thin_libc_error := filepath.abs(C_THIN_LIBC_FOLDER, allocator)
	if thin_libc_error != nil || !os.is_dir(thin_libc) {
		return "", {}, fmt.aprintf("the thin libc %s is not here: run the tool from the root of the repository", C_THIN_LIBC_FOLDER)
	}
	source_absolute, _ := filepath.abs(strings.trim_right(source_root, "/"), allocator)
	if work_folder == "" {
		return "", {}, "the build has no work folder"
	}
	headers_folder := strings.concatenate({strings.trim_right(work_folder, "/"), "/contract_headers"})
	if headers_problem := c_headers_generate(headers_folder); headers_problem != "" {
		return "", {}, headers_problem
	}
	contract_headers, headers_error := filepath.abs(headers_folder, allocator)
	if headers_error != nil {
		return "", {}, fmt.aprintf("cannot read the path %s", headers_folder)
	}
	return name, {package_folder = package_folder, glue = glue, contract_headers = contract_headers, thin_libc = thin_libc, source_root = source_absolute}, ""
}

// c_recipe_read reads and parses the recipe of a package.
c_recipe_read :: proc(name: string, recipe_path: string, allocator := context.temp_allocator) -> (recipe: C_Recipe, problem: string) {
	text, read_error := os.read_entire_file(recipe_path, allocator)
	if read_error != nil {
		return {}, fmt.aprintf("cannot read the recipe %s: %v", recipe_path, read_error, allocator = allocator)
	}
	recipe, problem = c_recipe_parse(name, string(text), allocator)
	if problem != "" {
		return {}, fmt.aprintf("%s: %s", recipe_path, problem, allocator = allocator)
	}
	return recipe, ""
}

// c_module_of_recipe reads the recipe at recipe_path, builds its module over
// the source at source_root in work_folder, and gives the module file or the
// first refusal.
c_module_of_recipe :: proc(recipe_path: string, source_root: string, work_folder: string, allocator := context.allocator) -> (file: []u8, problem: string) {
	name, folders, folders_problem := c_package_folders(recipe_path, source_root, work_folder)
	if folders_problem != "" {
		return nil, folders_problem
	}
	recipe, recipe_problem := c_recipe_read(name, recipe_path)
	if recipe_problem != "" {
		return nil, recipe_problem
	}
	plan, plan_problem := c_recipe_module_plan(recipe, folders)
	if plan_problem != "" {
		return nil, plan_problem
	}
	built := c_module_build(plan, work_folder, context.temp_allocator)
	if build_problem := c_module_build_problem(built); build_problem != "" {
		return nil, fmt.tprintf("the module of %s: %s", name, build_problem)
	}
	return slice.clone(built.file, allocator), ""
}

C_MODULE_USAGE :: "usage: modustool c-module <recipe> <source root> <out>"

// run_c_module implements `modustool c-module <recipe> <source root> <out>`.
run_c_module :: proc(args: []string) -> int {
	if len(args) != 3 {
		fmt.eprintln(C_MODULE_USAGE)
		return foundation.EXIT_USAGE
	}
	for argument in args {
		if argument == "" || strings.has_prefix(argument, "-") {
			fmt.eprintln(C_MODULE_USAGE)
			return foundation.EXIT_USAGE
		}
	}
	work := foundation.join(foundation.BUILD_FOLDER, "/c_module")
	if !foundation.make_folder(work) {
		fmt.eprintfln("modustool: c-module: cannot make %s", work)
		return foundation.EXIT_FAILURE
	}
	file, problem := c_module_of_recipe(args[0], args[1], work)
	if problem != "" {
		fmt.eprintfln("modustool: c-module: %s", problem)
		return foundation.EXIT_FAILURE
	}
	defer delete(file)
	if write_error := os.write_entire_file(args[2], file); write_error != nil {
		fmt.eprintfln("modustool: c-module: cannot write %s: %v", args[2], write_error)
		return foundation.EXIT_FAILURE
	}
	fmt.printfln("modustool: c-module: wrote %s, %d bytes", args[2], len(file))
	return 0
}
