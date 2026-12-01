#+build !freestanding
// The host test of the C programs: it builds the thin libc and its test
// programs with the one C build of the tool (build.c_module_build), proves
// that the module imports nothing and holds no instruction that reaches the
// host, then loads a copy of the module for each test and calls its exports
// (src/md/features/c_compiler.md, "The C programs").
package c_programs

import "base:runtime"
import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:slice"
import "core:strings"
import "core:sync"
import "core:testing"
import "modus:contract/blake3"
import module "modus:contract/module"
import build "../../../tools/modustool/build"

C_PROGRAMS_FOLDER :: #directory
MANIFEST_TEXT :: #load("c_programs.manifest", string)

// The C files of the test module: the thin libc and the test programs.
C_SOURCES := [?]string {
	"thin_libc/modus_thin_libc.c",
	"thin_libc/modus_thin_libc_memory.c",
	"thin_libc/modus_thin_libc_math.c",
	"programs/store_vfs.c",
	"programs/script_output.c",
	"programs/codec.c",
	"programs/script.c",
	"programs/kv_store.c",
	"programs/entry.c",
}

// The flags of the test module: the flags of a C file of a module (the
// build of the tool, c_compile_flags), with every warning as an error, since
// the test programs are code of this repository.
C_WARNING_FLAGS := [?]string{"-Wall", "-Wextra", "-Werror", "-Wno-unused-parameter", "-Wno-unused-command-line-argument"}

C_INCLUDE_FOLDERS := [?]string{"thin_libc/include", "thin_libc", "programs"}

Built_Module :: struct {
	using build: build.C_Module_Build,
	digest:      blake3.Hash,
}

@(private = "file")
built_once: sync.Once
@(private = "file")
built_shared: Built_Module

folder_of_programs :: proc() -> string {
	return strings.trim_right(C_PROGRAMS_FOLDER, "/")
}

// The plan of the test module of this folder: each file of C_SOURCES with
// the flags of a module and the headers of this folder.
c_programs_plan :: proc(allocator := context.temp_allocator) -> build.C_Module_Plan {
	flags := make([dynamic]string, allocator)
	append(&flags, ..build.c_compile_flags[:])
	append(&flags, ..C_WARNING_FLAGS[:])
	for folder in C_INCLUDE_FOLDERS {
		append(&flags, "-I", strings.concatenate({folder_of_programs(), "/", folder}, allocator))
	}
	units := make([]build.C_Unit, len(C_SOURCES), allocator)
	for source, index in C_SOURCES {
		units[index] = {strings.concatenate({folder_of_programs(), "/", source}, allocator), flags[:]}
	}
	header_folders := make([]string, 1, allocator)
	header_folders[0] = folder_of_programs()
	return {"c_programs", units, MANIFEST_TEXT, header_folders}
}

// build_module builds a plan with the one C build of the tool.
build_module :: proc(plan: build.C_Module_Plan, result_allocator := context.allocator) -> Built_Module {
	temp_base, _ := os.temp_dir(context.temp_allocator)
	if temp_base == "" {
		temp_base = "/tmp"
	}
	built := build.c_module_build(plan, temp_base, result_allocator)
	return {build = built, digest = blake3.hash(built.file)}
}

// The module that each test loads is built once for the whole run, in memory
// that the run keeps.
shared_module :: proc() -> ^Built_Module {
	sync.once_do(&built_once, proc() {
		built_shared = build_module(c_programs_plan(), runtime.heap_allocator())
	})
	return &built_shared
}

delete_built_module :: proc(built: Built_Module) {
	delete(built.file)
	delete(built.problem)
	delete(built.undefined_symbols)
	for text in built.host_instruction_lines {
		delete(text)
	}
	delete(built.host_instruction_lines)
	for text in built.headers_outside {
		delete(text)
	}
	delete(built.headers_outside)
}

Loaded_Module :: struct {
	file:   []u8,
	memory: []u8,
}

// load_module maps a copy of the module for one test: each test has its own
// data, so tests that run at once share no state of the C part.
load_module :: proc(t: ^testing.T) -> (loaded: Loaded_Module, ok: bool) {
	return load_built_module(t, shared_module())
}

// load_built_module maps a copy of a built module.
load_built_module :: proc(t: ^testing.T, built: ^Built_Module) -> (loaded: Loaded_Module, ok: bool) {
	if !testing.expectf(t, built.problem == "", "the build of the module failed: %s", built.problem) {
		return
	}
	file := built.file
	if !testing.expect_value(t, module.validate(file), module.Error.None) {
		return
	}
	head, _ := module.header(file)
	memory, error := virtual.reserve_and_commit(uint(head.memory_size))
	if !testing.expect(t, error == .None, "the host gave no memory for the module") {
		return
	}
	module.copy_segments(file, memory)
	if !testing.expect_value(t, module.rebase(file, memory, uintptr(raw_data(memory))), module.Error.None) {
		virtual.release(raw_data(memory), len(memory))
		return
	}
	for index in 1 ..< module.count(file, .Segments) {
		segment, _ := module.record(file, .Segments, index, module.Segment)
		if .Execute in segment.flags {
			testing.expect(t, virtual.protect(raw_data(memory[segment.memory_offset:]), uint(segment.memory_size), {.Read, .Execute}))
		}
	}
	return Loaded_Module{file, memory}, true
}

unload_module :: proc(loaded: Loaded_Module) {
	virtual.release(raw_data(loaded.memory), len(loaded.memory))
}

call :: proc(loaded: Loaded_Module, name: string, arguments: ..i64) -> i64 {
	index := module.export_find(loaded.file, name)
	fmt.assertf(index != 0, "the module has no export %s", name)
	address, found := module.export_address(loaded.file, uintptr(raw_data(loaded.memory)), index)
	fmt.assertf(found, "the export %s has no address", name)
	code := rawptr(address)
	switch len(arguments) {
	case 0:
		return (proc "c" () -> i64)(code)()
	case 1:
		return (proc "c" (_: i64) -> i64)(code)(arguments[0])
	case 2:
		return (proc "c" (_, _: i64) -> i64)(code)(arguments[0], arguments[1])
	case 3:
		return (proc "c" (_, _, _: i64) -> i64)(code)(arguments[0], arguments[1], arguments[2])
	case 4:
		return (proc "c" (_, _, _, _: i64) -> i64)(code)(arguments[0], arguments[1], arguments[2], arguments[3])
	case 5:
		return (proc "c" (_, _, _, _, _: i64) -> i64)(code)(arguments[0], arguments[1], arguments[2], arguments[3], arguments[4])
	case 6:
		return (proc "c" (_, _, _, _, _, _: i64) -> i64)(code)(arguments[0], arguments[1], arguments[2], arguments[3], arguments[4], arguments[5])
	}
	panic("an export of the module takes at most 6 integers")
}

address_of :: proc(pointer: rawptr) -> i64 {
	return i64(uintptr(pointer))
}

text_address :: proc(text: string) -> i64 {
	return address_of(rawptr(strings.clone_to_cstring(text, context.temp_allocator)))
}

// A generator of the test, with a fixed seed: each run tries the same inputs.
Generator :: struct {
	state: u64,
}

next_word :: proc(generator: ^Generator) -> u64 {
	generator.state ~= generator.state << 13
	generator.state ~= generator.state >> 7
	generator.state ~= generator.state << 17
	return generator.state
}

next_below :: proc(generator: ^Generator, bound: u64) -> u64 {
	return next_word(generator) % bound
}

// ---- The build ------------------------------------------------------------------------

@(test)
c_programs_build_freestanding_with_no_import_and_no_host_instruction :: proc(t: ^testing.T) {
	built := shared_module()
	if !testing.expectf(t, built.problem == "", "the build failed: %s", built.problem) {
		return
	}
	testing.expectf(t, built.undefined_symbols == "", "the object needs symbols that no file defines:\n%s", built.undefined_symbols)
	testing.expectf(t, len(built.host_instruction_lines) == 0, "the object holds instructions that reach the host: %v", built.host_instruction_lines)
	testing.expectf(t, len(built.headers_outside) == 0, "the compiler read headers outside the C programs: %v", built.headers_outside)
	testing.expect(t, built.instruction_count > 1000, "the disassembly must list the instructions of the object")
	testing.expect_value(t, module.validate(built.file), module.Error.None)
	// Record 0 of a table is the empty record: a count of 1 is no import.
	testing.expect_value(t, module.count(built.file, .Imports), u32(1))
	testing.expect(t, module.count(built.file, .Import_Slots) <= 1, "the module has no import slot")
	// Index 0 of the export table is reserved.
	testing.expect_value(t, int(module.count(built.file, .Exports)), strings.count(MANIFEST_TEXT, "\nexport ") + 1)
	testing.expect(t, module.count(built.file, .Rebases) > 0, "the tables of function pointers of the VFS need rebases")
	fmt.printfln("c_programs: module of %d bytes, %d instructions, %d exports, %d rebase words", len(built.file), built.instruction_count, module.count(built.file, .Exports) - 1, module.count(built.file, .Rebases))
}

@(test)
c_programs_build_is_deterministic :: proc(t: ^testing.T) {
	shared := shared_module()
	if !testing.expectf(t, shared.problem == "", "the build failed: %s", shared.problem) {
		return
	}
	again := build_module(c_programs_plan())
	defer delete_built_module(again)
	testing.expectf(t, again.problem == "", "the second build failed: %s", again.problem)
	testing.expect(t, again.digest == shared.digest, "two builds of one source must give the same bytes")
}

@(test)
c_programs_manifest_names_each_export_once :: proc(t: ^testing.T) {
	loaded, ok := load_module(t)
	if !ok {
		return
	}
	defer unload_module(loaded)
	// A name that the manifest does not hold finds no export.
	testing.expect_value(t, module.export_find(loaded.file, "malloc"), u32(0))
	testing.expect_value(t, module.export_find(loaded.file, "setjmp"), u32(0))
	testing.expect(t, module.export_find(loaded.file, "call_kv_open") != 0)
}