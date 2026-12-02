#+build !freestanding
package build

import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:strings"
import "core:testing"
import module "modus:contract/module"
import "modustool:foundation"

// The C sources of the matrix of the classes of arguments.
@(private = "file")
C_ABI_TEST_FOLDER :: foundation.SOURCE_FOLDER_OUTSIDE + "/chibicc/abi_test"

// Computed: chibicc never frees, and the 1890 functions of the matrix and
// the tokens of their macros take more than the 256 MiB of a source of
// chibicc. The host commits a page at its first write only.
@(private = "file")
C_ABI_MATRIX_ARENA_BYTES :: 1 << 30

@(private = "file")
C_ABI_EXPORTS :: [?]string{"abi_matrix_count", "abi_matrix_callees", "abi_matrix_run", "abi_pair"}

// The record Matrix_Run of abi_matrix.c.
@(private = "file")
C_Abi_Matrix_Run :: struct {
	callees: [^]rawptr,
	results: [^]u64,
}

// One build of the matrix, loaded on the host.
@(private = "file")
C_Abi_Build :: struct {
	memory:  []u8,
	count:   proc "c" (unused: i64) -> i64,
	callees: proc "c" (table_address: i64) -> i64,
	run:     proc "c" (record_address: i64) -> i64,
	pair:    proc "c" (unused: i64) -> i64,
}

// c_abi_load copies a module into fresh memory, rebases it, makes its code
// executable, and finds the four exports of the matrix.
@(private = "file")
c_abi_load :: proc(file: []u8) -> (build: C_Abi_Build, ok: bool) {
	when ODIN_ARCH != .amd64 {
		return {}, false
	} else {
		if module.validate(file) != .None {
			return {}, false
		}
		head, _ := module.header(file)
		memory, memory_error := virtual.reserve_and_commit(uint(head.memory_size))
		if memory_error != nil {
			return {}, false
		}
		build.memory = memory
		module.copy_segments(file, memory)
		if module.rebase(file, memory, uintptr(raw_data(memory))) != .None {
			return build, false
		}
		for index in 1 ..< module.count(file, .Segments) {
			segment, _ := module.record(file, .Segments, index, module.Segment)
			if .Execute in segment.flags && !virtual.protect(&memory[segment.memory_offset], uint(segment.memory_size), {.Read, .Execute}) {
				return build, false
			}
		}
		addresses: [len(C_ABI_EXPORTS)]rawptr
		for name, index in C_ABI_EXPORTS {
			address, found := module.export_address(file, uintptr(raw_data(memory)), module.export_find(file, name))
			if !found {
				return build, false
			}
			addresses[index] = rawptr(address)
		}
		build.count = (proc "c" (unused: i64) -> i64)(addresses[0])
		build.callees = (proc "c" (table_address: i64) -> i64)(addresses[1])
		build.run = (proc "c" (record_address: i64) -> i64)(addresses[2])
		build.pair = (proc "c" (unused: i64) -> i64)(addresses[3])
		return build, true
	}
}

// c_abi_clang_build compiles the matrix with clang and the flags of a
// module, and converts it into a module file.
@(private = "file")
c_abi_clang_build :: proc(work: string) -> (file: []u8, ok: bool) {
	folder := foundation.join(work, "/clang")
	objects := foundation.join(folder, "/objects")
	foundation.reset_folder(objects) or_return
	command := make([dynamic]string, context.temp_allocator)
	append(&command, "clang")
	append(&command, ..c_compile_flags[:])
	// The flags of a module hide each symbol; the version script of the link
	// keeps only the four exports, so the matrix makes its functions visible.
	append(&command, "-fvisibility=default")
	append(&command, foundation.join("-I", C_ABI_TEST_FOLDER), "-c", "-o", foundation.join(objects, "/abi_matrix.o"), C_ABI_TEST_FOLDER + "/abi_matrix.c")
	foundation.run(command[:]) or_return
	foundation.run({"nasm", "-f", "elf64", "-o", foundation.join(objects, "/memory.asm.o"), RUNTIME_MEMORY}) or_return
	linked := foundation.join(folder, "/linked.elf")
	export_names := C_ABI_EXPORTS
	module_objects_link(folder, objects, export_names[:], linked) or_return
	elf := foundation.read_file(linked) or_return
	exports := make([]Export_Description, len(C_ABI_EXPORTS), context.temp_allocator)
	for name, index in C_ABI_EXPORTS {
		exports[index] = {
			name       = name,
			parameters = []module.Type{.Integer},
			names      = []string{"word"},
			result     = .Integer,
			about      = "A procedure of the matrix of the classes of arguments.",
			text       = "A procedure of the matrix of the classes of arguments.",
		}
	}
	description := Source_Description {
		about   = "The matrix of the classes of arguments, built by clang.",
		text    = "The matrix of the classes of arguments, built by clang.",
		exports = exports,
	}
	return convert("abi_matrix_clang", elf, description, nil)
}

// c_abi_chibicc_build compiles the matrix with chibicc built by clang, and
// assembles it with the assembler of modus.
@(private = "file")
c_abi_chibicc_build :: proc(work: string, program: C_Program) -> (file: []u8, diagnostic: string, ok: bool) {
	stage_zero := c_self_host_stage_zero(work) or_return
	defer delete(stage_zero)
	pair := foundation.read_file(C_ABI_TEST_FOLDER + "/pair.c") or_return
	matrix_source := foundation.read_file(C_ABI_TEST_FOLDER + "/abi_matrix.c") or_return
	headers := make([dynamic]C_Readable_File, context.temp_allocator)
	append(&headers, ..program.headers)
	append(&headers, C_Readable_File{name = "abi_test/pair.c", bytes = raw_data(pair), size = u64(len(pair))})
	export_names := make([]cstring, len(C_ABI_EXPORTS), context.temp_allocator)
	for name, index in C_ABI_EXPORTS {
		export_names[index] = strings.clone_to_cstring(name, context.temp_allocator)
	}
	matrix_program := C_Program {
		headers      = headers[:],
		export_names = export_names,
	}
	text, compile_diagnostic, compiled := c_stage_compile(stage_zero, matrix_program, {name = "abi_test/abi_matrix.c", bytes = matrix_source}, arena_bytes = C_ABI_MATRIX_ARENA_BYTES)
	if !compiled {
		return nil, compile_diagnostic, false
	}
	defer delete(text)
	file, ok = c_program_assemble({text}, matrix_program)
	return file, "", ok
}

// clang and chibicc build the same matrix of calls: structs and unions of
// 1 to 24 bytes, INTEGER, SSE, mixed and MEMORY, after 0 to 8 fillers so
// that they cross the end of the general and of the XMM registers, as one
// argument, as two, and as the result. Each build calls its own callees and
// those of the other build; the four pairs give the same hash for each
// call. The fourth kind passes a result straight to a call with stack
// arguments, which finds a result returned from the dead frame of the
// callee. pair.c gives 46 in each build.
@(test)
chibicc_and_clang_agree_on_the_class_of_each_argument :: proc(t: ^testing.T) {
	folder := os.get_env(foundation.CHIBICC.variable, context.temp_allocator)
	if !testing.expectf(t, folder != "", "%s is set: run the tests in the development shell or in the check of the flake", foundation.CHIBICC.variable) {
		return
	}
	temp_base, _ := os.temp_dir(context.temp_allocator)
	work := fmt.tprintf("%s/modus_c_abi_matrix_test_%d", strings.trim_right(temp_base, "/"), os.get_pid())
	_ = os.remove_all(work)
	if !testing.expect(t, os.make_directory_all(work) == nil, "the test makes its folder") {
		return
	}
	defer os.remove_all(work)
	program, program_ok := c_self_host_program(folder)
	if !testing.expect(t, program_ok, "the folder of chibicc holds its program") {
		return
	}

	clang_file, clang_ok := c_abi_clang_build(work)
	if !testing.expect(t, clang_ok, "clang, nasm, ld.lld and the conversion build the matrix") {
		return
	}
	defer delete(clang_file)
	chibicc_file, diagnostic, chibicc_ok := c_abi_chibicc_build(work, program)
	if !testing.expectf(t, chibicc_ok, "chibicc and the assembler of modus build the matrix: %s", diagnostic) {
		return
	}
	defer delete(chibicc_file)

	builds: [2]C_Abi_Build
	build_names := [2]string{"clang", "chibicc"}
	for file, index in ([2][]u8{clang_file, chibicc_file}) {
		loaded, load_ok := c_abi_load(file)
		builds[index] = loaded
		if !testing.expectf(t, load_ok, "the build of %s loads and has the exports of the matrix", build_names[index]) {
			for build in builds {
				if build.memory != nil {
					virtual.release(raw_data(build.memory), uint(len(build.memory)))
				}
			}
			return
		}
	}
	defer for build in builds {
		virtual.release(raw_data(build.memory), uint(len(build.memory)))
	}

	for build, index in builds {
		testing.expectf(t, build.pair(0) == 46, "pair.c gives 46 in the build of %s", build_names[index])
	}
	count := builds[0].count(0)
	testing.expect_value(t, builds[1].count(0), count)
	// 35 struct types, 9 counts of fillers, 4 kinds of call.
	if !testing.expect_value(t, count, 35 * 9 * 4) {
		return
	}
	tables: [2][]rawptr
	for build, index in builds {
		tables[index] = make([]rawptr, int(count), context.temp_allocator)
		testing.expect_value(t, build.callees(i64(uintptr(raw_data(tables[index])))), count)
	}
	// results[caller][callee]
	results: [2][2][]u64
	for caller in 0 ..< 2 {
		for callee in 0 ..< 2 {
			results[caller][callee] = make([]u64, int(count), context.temp_allocator)
			record := C_Abi_Matrix_Run {
				callees = raw_data(tables[callee]),
				results = raw_data(results[caller][callee]),
			}
			testing.expect_value(t, builds[caller].run(i64(uintptr(&record))), count)
		}
	}
	reference := results[0][0]
	failures := 0
	for caller in 0 ..< 2 {
		for callee in 0 ..< 2 {
			for index in 0 ..< int(count) {
				if results[caller][callee][index] != reference[index] {
					failures += 1
					if failures <= 20 {
						testing.expectf(t, false, "call %d (struct type %d, %d fillers, kind %d): caller %s, callee %s gives %x, clang gives %x", index, index / 36, (index / 4) % 9, index % 4, build_names[caller], build_names[callee], results[caller][callee][index], reference[index])
					}
				}
			}
		}
	}
	testing.expect_value(t, failures, 0)
	fmt.printfln("c_abi_matrix: %d calls for each of the 4 pairs of caller and callee, %d differ from clang", count, failures)
}
