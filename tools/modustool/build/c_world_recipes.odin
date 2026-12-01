// Reproducible recipe definitions and host builders for self-hosting chibicc
// (Stage 1 == Stage 2) and building the SQLite, Lua and zstd modules of
// lexpkgs (src/md/features/bootstrap.md; src/md/features/c_compiler.md).
package build

import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:slice"
import "core:strings"
import "modus:contract/blake3"
import "modus:contract/errors"
import module "modus:contract/module"

C_World_Recipe_Stage :: enum u8 {
	Chibicc_Stage1 = 1,
	Chibicc_Stage2 = 2,
	Sqlite_Core    = 3,
	Lua_Vm         = 4,
	Zstd_Codec     = 5,
}

// The C packages of lexpkgs that the tests of the C compiler build: the
// recipe of each is pkgs/<name>/<name>.recipe of the tree that
// LEXPKGS_SOURCE names.
C_World_Program :: enum u8 {
	Sqlite = 1,
	Lua    = 2,
	Zstd   = 3,
}

C_WORLD_PROGRAMS_DIR :: "src/outside/c_programs"

// Deterministic 16 KiB payload and level shared identically between host
// reference hashing and live modus zstd execution in bootstrap_probe.
C_WORLD_ZSTD_VECTOR_BYTES :: 16384
C_WORLD_ZSTD_VECTOR_LEVEL :: i64(3)
C_WORLD_ZSTD_VECTOR_PHRASE :: "modus bootstrap zstd vector "
// Plan value: 4 MiB arena covers zstd CCtx and DCtx working memory at level 3.
C_WORLD_ZSTD_HEAP_BYTES :: 4 << 20

C_World_Program_Spec :: struct {
	env_var: string, // The variable that names the patched root of the source.
	name:    string, // The name of the package in lexpkgs.
}

@(rodata)
C_WORLD_PROGRAM_SPECS := [C_World_Program]C_World_Program_Spec {
	.Sqlite = {env_var = "SQLITE_SOURCE", name = "sqlite"},
	.Lua    = {env_var = "LUA_SOURCE", name = "lua"},
	.Zstd   = {env_var = "ZSTD_SOURCE", name = "zstd"},
}

// c_world_recipe_path gives the path of the recipe of a program in the tree
// of lexpkgs, or "" with a line on the error stream when the environment
// names no tree.
c_world_recipe_path :: proc(program: C_World_Program, allocator := context.temp_allocator) -> string {
	lexpkgs := strings.trim_right(os.get_env(LEXPKGS_SOURCE_VARIABLE, context.temp_allocator), "/")
	if lexpkgs == "" {
		fmt.eprintfln("modustool: %s is not set in the environment (run inside `nix develop`)", LEXPKGS_SOURCE_VARIABLE)
		return ""
	}
	name := C_WORLD_PROGRAM_SPECS[program].name
	return strings.concatenate({lexpkgs, "/pkgs/", name, "/", name, ".recipe"}, allocator)
}

C_World_Recipe :: struct {
	stage:           C_World_Recipe_Stage,
	name:            string,
	compiler_stage:  string,
	entry_source:    string,
	cflags:          string,
	self_test_suite: string,
	target_triple:   string,
}

@(rodata)
C_WORLD_RECIPES := [?]C_World_Recipe {
	{
		stage           = .Chibicc_Stage1,
		name            = "chibicc_stage1",
		compiler_stage  = "host_c_compiler",
		entry_source    = "main.c",
		cflags          = "-std=c11 -O0 -ffreestanding -fno-pic",
		self_test_suite = "chibicc_unit_tests",
		target_triple   = "x86_64-modus-freestanding",
	},
	{
		stage           = .Chibicc_Stage2,
		name            = "chibicc_stage2",
		compiler_stage  = "chibicc_stage1",
		entry_source    = "main.c",
		cflags          = "-std=c11 -O0 -ffreestanding -fno-pic",
		self_test_suite = "chibicc_stage_hash_equal",
		target_triple   = "x86_64-modus-freestanding",
	},
	{
		stage           = .Sqlite_Core,
		name            = "sqlite3",
		compiler_stage  = "chibicc_stage2",
		entry_source    = "sqlite3.c",
		cflags          = "-DSQLITE_OS_OTHER=1 -DSQLITE_THREADSAFE=0 -DSQLITE_OMIT_LOAD_EXTENSION=1",
		self_test_suite = "sqlite3_in_memory_sql_test",
		target_triple   = "x86_64-modus-freestanding",
	},
	{
		stage           = .Lua_Vm,
		name            = "lua54",
		compiler_stage  = "chibicc_stage2",
		entry_source    = "onelua.c",
		cflags          = "-DLUA_USE_C89 -DLUA_32BITS=0 -ffreestanding",
		self_test_suite = "lua_language_suite",
		target_triple   = "x86_64-modus-freestanding",
	},
	{
		stage           = .Zstd_Codec,
		name            = "zstd",
		compiler_stage  = "chibicc_stage2",
		entry_source    = "zstd_single_file.c",
		cflags          = "-DZSTD_DISABLE_ASM=1 -DZSTD_MULTITHREAD=0 -ffreestanding",
		self_test_suite = "zstd_roundtrip_vectors",
		target_triple   = "x86_64-modus-freestanding",
	},
}

// c_world_recipe_hash computes the deterministic BLAKE3 recipe identity hash
// over all build inputs so the object cache keys each stage unambiguously.
c_world_recipe_hash :: proc(r: C_World_Recipe) -> [32]u8 {
	buf: [512]u8
	pos := 0
	parts := [?]string{r.name, "|", r.compiler_stage, "|", r.entry_source, "|", r.cflags, "|", r.target_triple}
	for p in parts {
		n := min(len(p), len(buf) - pos)
		copy(buf[pos:pos + n], p[:n])
		pos += n
	}
	return blake3.derive_key("modus c world recipe v1", buf[:pos])
}

// chibicc_stages_fixed_point verifies Stage 1 == Stage 2 reproducibility: two
// consecutive compiler outputs built from the same source tree must have the
// exact same 32-byte BLAKE3 hash.
chibicc_stages_fixed_point :: proc(stage1_bytes, stage2_bytes: []u8) -> bool {
	if len(stage1_bytes) == 0 || len(stage1_bytes) != len(stage2_bytes) {
		return false
	}
	return blake3.hash(stage1_bytes) == blake3.hash(stage2_bytes)
}

// c_world_zstd_vector_fill writes the deterministic 16 KiB test vector used by
// both host reference hashing and live modus zstd verification.
c_world_zstd_vector_fill :: proc "contextless" (dst: []u8) {
	phrase := C_WORLD_ZSTD_VECTOR_PHRASE
	for i in 0 ..< len(dst) {
		dst[i] = phrase[i % len(phrase)] ~ u8((i / len(phrase)) & 0x1F)
	}
}

// c_world_build_recipe_module builds the module of the recipe of a program
// from lexpkgs with clang (c_module_of_recipe) in work_dir.
c_world_build_recipe_module :: proc(program: C_World_Program, work_dir: string, allocator := context.allocator) -> (bytes: []u8, ok: bool) {
	if work_dir == "" {
		return nil, false
	}
	spec := C_WORLD_PROGRAM_SPECS[program]
	source_root := os.get_env(spec.env_var, context.temp_allocator)
	if source_root == "" {
		fmt.eprintfln("modustool: %s: %s is not set in the environment (run inside `nix develop`)", spec.name, spec.env_var)
		return nil, false
	}
	recipe_path := c_world_recipe_path(program)
	if recipe_path == "" {
		return nil, false
	}
	file, problem := c_module_of_recipe(recipe_path, source_root, work_dir, allocator)
	if problem != "" {
		fmt.eprintfln("modustool: %s: %s", spec.name, problem)
		return nil, false
	}
	return file, true
}

// The exports of the zstd module of lexpkgs that the reference frame calls.
C_World_Zstd_Exports :: struct {
	compress:       proc "c" (content: ^module.Table_Place, frame: ^module.Table_Place, level: i64, arena: ^module.Table_Place, error: ^errors.Error_Record) -> C_Answer,
	decompress:     proc "c" (frame: ^module.Table_Place, content: ^module.Table_Place, arena: ^module.Table_Place, error: ^errors.Error_Record) -> C_Answer,
	compress_bound: proc "c" (count: i64, error: ^errors.Error_Record) -> C_Answer,
}

// c_world_zstd_reference_frame loads a built zstd module on the host,
// compresses the deterministic 16 KiB test vector at level 3, checks the
// round trip, and gives the size and the BLAKE3 hash of the frame that the
// machine test compares with the frame that modus makes.
c_world_zstd_reference_frame :: proc(zstd_module: []u8) -> (compressed_size: int, frame_hash: blake3.Hash, ok: bool) {
	when ODIN_ARCH != .amd64 {
		return 0, {}, false
	} else {
		if module.validate(zstd_module) != .None {
			return 0, {}, false
		}
		head, _ := module.header(zstd_module)
		memory, mem_err := virtual.reserve_and_commit(uint(head.memory_size))
		if mem_err != nil {
			return 0, {}, false
		}
		defer virtual.release(raw_data(memory), uint(head.memory_size))
		module.copy_segments(zstd_module, memory)
		if module.rebase(zstd_module, memory, uintptr(raw_data(memory))) != .None {
			return 0, {}, false
		}
		for index in 1 ..< module.count(zstd_module, .Segments) {
			segment, _ := module.record(zstd_module, .Segments, index, module.Segment)
			if .Execute in segment.flags && !virtual.protect(&memory[segment.memory_offset], uint(segment.memory_size), {.Read, .Execute}) {
				return 0, {}, false
			}
		}

		find_fn :: proc(file: []u8, base: uintptr, name: string) -> (addr: uintptr, found: bool) {
			idx := module.export_find(file, name)
			if idx == 0 {
				return 0, false
			}
			return module.export_address(file, base, idx)
		}
		base := uintptr(raw_data(memory))
		compress_address := find_fn(zstd_module, base, "zstd_compress") or_return
		decompress_address := find_fn(zstd_module, base, "zstd_decompress") or_return
		bound_address := find_fn(zstd_module, base, "zstd_compress_bound") or_return
		exports := C_World_Zstd_Exports{}
		exports.compress = type_of(exports.compress)(rawptr(compress_address))
		exports.decompress = type_of(exports.decompress)(rawptr(decompress_address))
		exports.compress_bound = type_of(exports.compress_bound)(rawptr(bound_address))

		arena := make([]u8, C_WORLD_ZSTD_HEAP_BYTES)
		defer delete(arena)
		payload := make([]u8, C_WORLD_ZSTD_VECTOR_BYTES)
		defer delete(payload)
		c_world_zstd_vector_fill(payload)

		error: errors.Error_Record
		bound := exports.compress_bound(C_WORLD_ZSTD_VECTOR_BYTES, &error)
		if bound.outcome != .Succeeded || bound.value <= 0 {
			return 0, {}, false
		}
		compressed := make([]u8, int(bound.value))
		defer delete(compressed)
		content_place := c_world_place(payload, len(payload))
		frame_place := c_world_place(compressed, 0)
		arena_place := c_world_place(arena, len(arena))
		written := exports.compress(&content_place, &frame_place, C_WORLD_ZSTD_VECTOR_LEVEL, &arena_place, &error)
		if written.outcome != .Succeeded || written.value <= 0 || frame_place.count != u64(written.value) || int(written.value) > len(compressed) {
			return 0, {}, false
		}
		restored := make([]u8, C_WORLD_ZSTD_VECTOR_BYTES)
		defer delete(restored)
		frame_read := c_world_place(compressed[:written.value], int(written.value))
		restored_place := c_world_place(restored, 0)
		arena_place = c_world_place(arena, len(arena))
		decompressed := exports.decompress(&frame_read, &restored_place, &arena_place, &error)
		if decompressed.outcome != .Succeeded || decompressed.value != C_WORLD_ZSTD_VECTOR_BYTES || !slice.equal(restored, payload) {
			return 0, {}, false
		}
		return int(written.value), blake3.hash(compressed[:written.value]), true
	}
}

// c_world_place gives the place of bytes with count bytes in use.
c_world_place :: proc(bytes: []u8, count: int) -> module.Table_Place {
	return {address = u64(uintptr(raw_data(bytes))), count = u64(count), capacity = u64(len(bytes))}
}
