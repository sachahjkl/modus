#+build !freestanding
package build

import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:strings"
import "core:testing"
import "modus:contract/blake3"
import "modus:contract/errors"
import module "modus:contract/module"
import "modustool:foundation"

// The records of the Lua module of lexpkgs (pkgs/lua/lua.manifest).
@(private = "file")
Test_Lua_Run_Summary :: struct {
	status:                 u8, // A Run_Status: 0 ok, 1 syntax error, 2 runtime error.
	output_cut:             u8,
	diagnostic_cut:         u8,
	reserved:               [5]u8,
	output_bytes:           u64,
	diagnostic_bytes:       u64,
	heap_bytes_after_close: u64,
}
#assert(size_of(Test_Lua_Run_Summary) == 32)

// The status of a syntax error in Run_Status of lua.manifest.
@(private = "file")
TEST_LUA_RUN_STATUS_SYNTAX_ERROR :: 1

@(private = "file")
Test_Text :: struct {
	address: [^]u8,
	count:   u64,
}
#assert(size_of(Test_Text) == 16)

// The records of the SQLite module of lexpkgs (pkgs/sqlite/sqlite.manifest).
@(private = "file")
Test_Sqlite_Open_Options :: struct {
	fresh:          u8,
	read_only:      u8,
	reserved:       [2]u8,
	page_size:      u32,
	random_seed:    u64,
	database_bytes: u64,
	heap_bytes:     u32,
	reserved_2:     u32,
}
#assert(size_of(Test_Sqlite_Open_Options) == 32)

@(private = "file")
Test_Sqlite_Session_Info :: struct {
	version_number: i64,
	database_bytes: u64,
	dirty_pages:    u64,
	page_size:      u32,
	open:           u8,
	read_only:      u8,
	reserved:       [2]u8,
}
#assert(size_of(Test_Sqlite_Session_Info) == 32)

@(private = "file")
Test_Sqlite_Column_Row :: struct {
	column_index:   u32,
	declared_kind:  u8,
	name_length:    u8,
	name_truncated: u8,
	reserved:       u8,
	name:           [64]u8,
}
#assert(size_of(Test_Sqlite_Column_Row) == 72)

@(private = "file")
Test_Sqlite_Cell_Row :: struct {
	row_index:       u32,
	column_index:    u32,
	value_kind:      u8,
	reserved:        [7]u8,
	integer_or_bits: i64,
	payload_offset:  u32,
	payload_length:  u32,
}
#assert(size_of(Test_Sqlite_Cell_Row) == 32)

@(private = "file")
Test_Sqlite_Query_Summary :: struct {
	column_count:   u32,
	row_count:      u32,
	changes:        i64,
	dirty_pages:    u64,
	database_bytes: u64,
	has_rows:       u8,
	reserved:       [7]u8,
}
#assert(size_of(Test_Sqlite_Query_Summary) == 40)

@(private = "file")
test_place :: proc(memory: rawptr, count: int, capacity: int) -> module.Table_Place {
	return {address = u64(uintptr(memory)), count = u64(count), capacity = u64(capacity)}
}

// c_world_test_load maps a copy of a module on the host and gives the
// address of its memory, or 0.
@(private = "file")
c_world_test_load :: proc(file: []u8) -> (memory: []u8, ok: bool) {
	if module.validate(file) != .None {
		return nil, false
	}
	head, _ := module.header(file)
	reserved, mem_err := virtual.reserve_and_commit(uint(head.memory_size))
	if mem_err != nil {
		return nil, false
	}
	module.copy_segments(file, reserved)
	if module.rebase(file, reserved, uintptr(raw_data(reserved))) != .None {
		virtual.release(raw_data(reserved), uint(head.memory_size))
		return nil, false
	}
	for index in 1 ..< module.count(file, .Segments) {
		segment, _ := module.record(file, .Segments, index, module.Segment)
		if .Execute in segment.flags && !virtual.protect(&reserved[segment.memory_offset], uint(segment.memory_size), {.Read, .Execute}) {
			virtual.release(raw_data(reserved), uint(head.memory_size))
			return nil, false
		}
	}
	return reserved, true
}

@(private = "file")
c_world_test_export :: proc(file: []u8, memory: []u8, name: string) -> (address: rawptr, found: bool) {
	index := module.export_find(file, name)
	if index == 0 {
		return nil, false
	}
	place, place_found := module.export_address(file, uintptr(raw_data(memory)), index)
	return rawptr(place), place_found
}

@(private = "file")
c_world_test_run_lua :: proc(lua_mod: []u8, script: string) -> (summary: Test_Lua_Run_Summary, output: string, diag: string, ok: bool) {
	memory, loaded := c_world_test_load(lua_mod)
	if !loaded {
		return {}, "", "the module does not load", false
	}
	defer virtual.release(raw_data(memory), uint(len(memory)))
	address, found := c_world_test_export(lua_mod, memory, "lua_run")
	if !found {
		return {}, "", "the module has no export lua_run", false
	}
	lua_run := (proc "c" (script: ^Test_Text, output: ^module.Table_Place, diagnostic: ^module.Table_Place, arena: ^module.Table_Place, summary: ^module.Table_Place, error: ^errors.Error_Record) -> C_Answer)(address)

	arena := make([]u8, 4 << 20)
	defer delete(arena)
	out_buf := make([]u8, 4096)
	defer delete(out_buf)
	diag_buf := make([]u8, 4096)
	defer delete(diag_buf)
	rows: [1]Test_Lua_Run_Summary

	text := Test_Text{raw_data(script), u64(len(script))}
	output_place := test_place(raw_data(out_buf), 0, len(out_buf))
	diagnostic_place := test_place(raw_data(diag_buf), 0, len(diag_buf))
	arena_place := test_place(raw_data(arena), len(arena), len(arena))
	summary_place := test_place(&rows[0], 0, len(rows))
	error: errors.Error_Record
	answer := lua_run(&text, &output_place, &diagnostic_place, &arena_place, &summary_place, &error)
	if answer.outcome != .Succeeded || summary_place.count != 1 {
		return {}, "", fmt.tprintf("lua_run failed: %v, kind %d", answer.outcome, error.kind), false
	}
	output = strings.clone(string(out_buf[:min(output_place.count, u64(len(out_buf)))]), context.temp_allocator)
	diag = strings.clone(string(diag_buf[:min(diagnostic_place.count, u64(len(diag_buf)))]), context.temp_allocator)
	return rows[0], output, diag, true
}

@(private = "file")
c_world_test_run_sqlite :: proc(sqlite_mod: []u8) -> (version: i64, query_sum: i64, integrity: string, ok: bool) {
	memory, loaded := c_world_test_load(sqlite_mod)
	if !loaded {
		return 0, 0, "the module does not load", false
	}
	defer virtual.release(raw_data(memory), uint(len(memory)))
	ver_addr := c_world_test_export(sqlite_mod, memory, "sqlite_version_number") or_return
	open_addr := c_world_test_export(sqlite_mod, memory, "sqlite_session_open") or_return
	exec_addr := c_world_test_export(sqlite_mod, memory, "sqlite_session_execute") or_return
	close_addr := c_world_test_export(sqlite_mod, memory, "sqlite_session_close") or_return

	Execute :: proc "c" (sql: ^Test_Text, database: ^module.Table_Place, columns: ^module.Table_Place, cells: ^module.Table_Place, payload: ^module.Table_Place, diag: ^module.Table_Place, summary: ^module.Table_Place, err: ^errors.Error_Record) -> C_Answer
	version_fn := (proc "c" () -> i64)(ver_addr)
	open_fn := (proc "c" (options: ^Test_Sqlite_Open_Options, database: ^module.Table_Place, info: ^module.Table_Place, err: ^errors.Error_Record) -> C_Answer)(open_addr)
	exec_fn := Execute(exec_addr)
	close_fn := (proc "c" (database: ^module.Table_Place, err: ^errors.Error_Record) -> C_Answer)(close_addr)

	version = version_fn()
	if version != 3054001 {
		return version, 0, "wrong version", false
	}

	db_buf := make([]u8, 256 * 1024)
	defer delete(db_buf)
	db_place := test_place(raw_data(db_buf), len(db_buf), len(db_buf))
	info_rows: [2]Test_Sqlite_Session_Info
	info_place := test_place(&info_rows[0], 0, len(info_rows))
	opts := Test_Sqlite_Open_Options{fresh = 1, page_size = 4096, random_seed = 42, heap_bytes = 2 * 1024 * 1024}
	err_rec: errors.Error_Record
	open_ans := open_fn(&opts, &db_place, &info_place, &err_rec)
	if open_ans.outcome != .Succeeded {
		return version, 0, fmt.tprintf("open failed outcome=%v kind=%d arg=%d val=%d lim=%d found=%d", open_ans.outcome, err_rec.kind, err_rec.argument, err_rec.value, err_rec.limit, err_rec.found), false
	}

	cols: [16]Test_Sqlite_Column_Row
	cells: [64]Test_Sqlite_Cell_Row
	payload_buf := make([]u8, 4096)
	defer delete(payload_buf)
	diag_buf := make([]u8, 1024)
	defer delete(diag_buf)
	summaries: [4]Test_Sqlite_Query_Summary

	run_sql :: proc(exec_fn: Execute, text: string, db_place: ^module.Table_Place, cols: []Test_Sqlite_Column_Row, cells: []Test_Sqlite_Cell_Row, payload_buf: []u8, diag_buf: []u8, summaries: []Test_Sqlite_Query_Summary) -> (ans: C_Answer, cell_count: u64, payload_len: u64) {
		sql := Test_Text{raw_data(text), u64(len(text))}
		col_p := test_place(raw_data(cols), 0, len(cols))
		cell_p := test_place(raw_data(cells), 0, len(cells))
		pay_p := test_place(raw_data(payload_buf), 0, len(payload_buf))
		diag_p := test_place(raw_data(diag_buf), 0, len(diag_buf))
		sum_p := test_place(raw_data(summaries), 0, len(summaries))
		err_r: errors.Error_Record
		ans = exec_fn(&sql, db_place, &col_p, &cell_p, &pay_p, &diag_p, &sum_p, &err_r)
		return ans, cell_p.count, pay_p.count
	}

	ddl_ans, _, _ := run_sql(exec_fn, "CREATE TABLE items(k INTEGER PRIMARY KEY, v INTEGER); INSERT INTO items VALUES(1, 10),(2, 32);", &db_place, cols[:], cells[:], payload_buf, diag_buf, summaries[:])
	if ddl_ans.outcome != .Succeeded {
		return version, 0, "ddl/insert failed", false
	}

	sel_ans, sel_cells, _ := run_sql(exec_fn, "SELECT SUM(v) FROM items;", &db_place, cols[:], cells[:], payload_buf, diag_buf, summaries[:])
	if sel_ans.outcome != .Succeeded || sel_cells != 1 {
		return version, 0, "select failed", false
	}
	query_sum = cells[0].integer_or_bits

	ic_ans, ic_cells, _ := run_sql(exec_fn, "PRAGMA integrity_check;", &db_place, cols[:], cells[:], payload_buf, diag_buf, summaries[:])
	if ic_ans.outcome != .Succeeded || ic_cells != 1 {
		return version, query_sum, "integrity_check failed", false
	}
	ic_off := int(cells[0].payload_offset)
	ic_len := int(cells[0].payload_length)
	if ic_off + ic_len <= len(payload_buf) {
		integrity = strings.clone(string(payload_buf[ic_off:ic_off + ic_len]), context.temp_allocator)
	}

	close_ans := close_fn(&db_place, &err_rec)
	if close_ans.outcome != .Succeeded {
		return version, query_sum, "close failed", false
	}
	return version, query_sum, integrity, true
}

@(test)
chibicc_compiles_upstream_c_libraries_and_refuses_bad_inputs :: proc(t: ^testing.T) {
	// Adversarial refusals first: invalid compiler module and empty assembly text.
	temp_root, _ := os.temp_dir(context.temp_allocator)
	refusal_work := fmt.tprintf("%s/modus_chibicc_refusal_%d", strings.trim_right(temp_root, "/"), os.get_pid())
	defer os.remove_all(refusal_work)
	_, bad_comp_rep, bad_comp_ok := c_world_build_recipe_with_chibicc(nil, .Lua, refusal_work)
	testing.expect(t, !bad_comp_ok, "nil compiler module must be refused")
	testing.expect(t, len(bad_comp_rep.diagnostic) > 0)

	_, _, empty_asm_ok := c_world_assemble_with_manifest("empty", "", {})
	testing.expect(t, !empty_asm_ok, "empty assembly text must be refused")

	chibicc_folder := os.get_env(foundation.CHIBICC.variable, context.temp_allocator)
	if chibicc_folder == "" {
		return
	}
	temp_base, _ := os.temp_dir(context.temp_allocator)
	work := fmt.aprintf("%s/modus_chibicc_libs_test_%d", strings.trim_right(temp_base, "/"), os.get_pid())
	defer delete(work)
	_ = os.remove_all(work)
	defer os.remove_all(work)

	// Build self-hosted Stage 1 chibicc so upstream C libraries are compiled
	// by chibicc itself (not host clang).
	program, prog_ok := c_self_host_program(chibicc_folder)
	if !testing.expect(t, prog_ok, "must load chibicc program") {
		return
	}
	stage_zero, s0_ok := c_self_host_stage_zero(work)
	if !testing.expect(t, s0_ok, "must build chibicc stage 0") {
		return
	}
	defer delete(stage_zero)
	texts_zero, tz_ok := c_stage_build(stage_zero, .Zero, program, foundation.join(work, "/s0_texts"))
	if !testing.expect(t, tz_ok, "stage 0 must compile chibicc") {
		return
	}
	stage_one, s1_ok := c_program_assemble(texts_zero, program)
	if !testing.expect(t, s1_ok, "assembler must assemble stage 1 chibicc") {
		return
	}
	defer delete(stage_one)

	// 1. Lua 5.4.7 compiled with self-hosted Stage 1 chibicc + modus assembler.
	if os.get_env("LUA_SOURCE", context.temp_allocator) != "" {
		lua_mod, lua_rep, lua_ok := c_world_build_recipe_with_chibicc(stage_one, .Lua, work)
		testing.expectf(t, lua_ok, "chibicc must compile Lua 5.4.7 (unit=%s): %s", lua_rep.failing_unit, lua_rep.diagnostic)
		if lua_ok {
			defer delete(lua_mod)
			fmt.printfln("chibicc built lua 5.4.7: %d units, %d B asm, %d B module, hash %s", lua_rep.unit_count, lua_rep.assembly_bytes, lua_rep.module_size, hash_as_hexadecimal(lua_rep.module_hash))
			summary, out, diag, ran := c_world_test_run_lua(lua_mod, `
local function fib(n) if n < 2 then return n end return fib(n-1) + fib(n-2) end
local ok, err = pcall(function() error("boom") end)
local root = math.floor(math.sqrt(144) + 0.5)
print(fib(10), ok, root, utf8.len("modus"))
`)
			testing.expectf(t, ran && summary.status == 0, "the Lua of chibicc failed (status %d, diagnostic %q)", summary.status, diag)
			testing.expect_value(t, out, "55\tfalse\t12\t5\n")
			testing.expect_value(t, summary.heap_bytes_after_close, u64(0))
			// A syntax error is a status of the run, and the heap is empty after it.
			bad_summary, _, bad_diag, bad_ran := c_world_test_run_lua(lua_mod, "function broken( end")
			testing.expectf(t, bad_ran && bad_summary.status == TEST_LUA_RUN_STATUS_SYNTAX_ERROR, "the Lua of chibicc must give the status of a syntax error: %d %q", bad_summary.status, bad_diag)
			testing.expect_value(t, bad_summary.heap_bytes_after_close, u64(0))
			testing.expect(t, len(bad_diag) > 0, "a syntax error writes its diagnostic")
		}
	}

	// 2. zstd 1.5.7 compiled with self-hosted Stage 1 chibicc + modus assembler.
	if os.get_env("ZSTD_SOURCE", context.temp_allocator) != "" {
		zstd_mod, zstd_rep, zstd_ok := c_world_build_recipe_with_chibicc(stage_one, .Zstd, work)
		testing.expectf(t, zstd_ok, "chibicc must compile zstd 1.5.7 (unit=%s): %s", zstd_rep.failing_unit, zstd_rep.diagnostic)
		if zstd_ok {
			defer delete(zstd_mod)
			fmt.printfln("chibicc built zstd 1.5.7: %d units, %d B asm, %d B module, hash %s", zstd_rep.unit_count, zstd_rep.assembly_bytes, zstd_rep.module_size, hash_as_hexadecimal(zstd_rep.module_hash))
			comp_sz, frame_hash, ref_ok := c_world_zstd_reference_frame(zstd_mod)
			testing.expect(t, ref_ok, "chibicc-built zstd must compress and decompress losslessly with zero leak")
			// Compare compressed frame hash against host clang-built zstd!
			clang_zstd, cz_ok := c_world_build_recipe_module(.Zstd, work)
			if testing.expect(t, cz_ok, "clang reference zstd builds") {
				defer delete(clang_zstd)
				clang_sz, clang_hash, cref_ok := c_world_zstd_reference_frame(clang_zstd)
				testing.expect(t, cref_ok)
				testing.expect_value(t, comp_sz, clang_sz)
				testing.expect_value(t, frame_hash, clang_hash)
			}
		}
	}

	// 3. SQLite 3.54.1 compiled with self-hosted Stage 1 chibicc + modus assembler.
	if os.get_env("SQLITE_SOURCE", context.temp_allocator) != "" {
		sqlite_mod, sqlite_rep, sqlite_ok := c_world_build_recipe_with_chibicc(stage_one, .Sqlite, work)
		testing.expectf(t, sqlite_ok, "chibicc must compile SQLite 3.54.1 (unit=%s): %s", sqlite_rep.failing_unit, sqlite_rep.diagnostic)
		if sqlite_ok {
			defer delete(sqlite_mod)
			fmt.printfln("chibicc built sqlite 3.54.1: %d units, %d B asm, %d B module, hash %s", sqlite_rep.unit_count, sqlite_rep.assembly_bytes, sqlite_rep.module_size, hash_as_hexadecimal(sqlite_rep.module_hash))
			testing.expect_value(t, module.validate(sqlite_mod), module.Error.None)
			testing.expect(t, sqlite_rep.module_hash != blake3.Hash{})
			ver, qsum, ic, sq_ok := c_world_test_run_sqlite(sqlite_mod)
			testing.expectf(t, sq_ok, "chibicc-built SQLite must execute SQL and PRAGMA integrity_check (ver=%d, sum=%d, ic=%q)", ver, qsum, ic)
			testing.expect_value(t, ver, i64(3054001))
			testing.expect_value(t, qsum, i64(42))
			testing.expect_value(t, ic, "ok")
		}
	}
}
