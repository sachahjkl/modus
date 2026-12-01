#+build !freestanding
package build

import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"
import "modus:contract/blake3"
import "modustool:foundation"

// Verify edge-first refusals for Stage 3 source validation and the
// STAGE0_POSIX_SOURCE environment lookup.
@(test)
reference_stage3_source_refusals :: proc(t: ^testing.T) {
	// Refusal 1: empty and whitespace-only source paths must be refused.
	r_empty, _ := reference_stage3_source_dir_validate("")
	testing.expect_value(t, r_empty, Reference_Stage3_Refusal.Empty_Source_Path)
	r_space, _ := reference_stage3_source_dir_validate("   \t\n ")
	testing.expect_value(t, r_space, Reference_Stage3_Refusal.Empty_Source_Path)
	res_empty := reference_stage3_m2_planet_verify("")
	defer delete(res_empty.detail)
	testing.expect_value(t, res_empty.refusal, Reference_Stage3_Refusal.Empty_Source_Path)

	// Refusal 2: absent source directory must be refused.
	missing_dir := "/nonexistent/modus_stage0_posix_absent"
	r_missing, _ := reference_stage3_source_dir_validate(missing_dir)
	testing.expect_value(t, r_missing, Reference_Stage3_Refusal.Missing_Source_Directory)
	res_missing := reference_stage3_m2_planet_verify(missing_dir)
	defer delete(res_missing.detail)
	testing.expect_value(t, res_missing.refusal, Reference_Stage3_Refusal.Missing_Source_Directory)

	// Refusal 3: existing directory missing required upstream files must be refused.
	temp_base, _ := os.temp_dir(context.temp_allocator)
	if temp_base == "" {
		temp_base = "/tmp"
	}
	stub_dir := fmt.aprintf("%s/modus_reference_stage3_stub_%d", strings.trim_right(temp_base, "/"), os.get_pid())
	defer delete(stub_dir)
	_ = os.remove_all(stub_dir)
	testing.expect(t, os.make_directory_all(stub_dir) == nil)
	defer os.remove_all(stub_dir)

	r_incomplete, missing_file := reference_stage3_source_dir_validate(stub_dir)
	testing.expect_value(t, r_incomplete, Reference_Stage3_Refusal.Missing_Required_File)
	testing.expect(t, missing_file != "", "missing required file name must be reported")

	// Refusal 4: directory with all expected filenames present but damaged hex0-seed.
	for rel in REFERENCE_STAGE3_REQUIRED_FILES {
		full := foundation.join(stub_dir, "/", rel)
		slash := strings.last_index_byte(full, '/')
		if slash > 0 {
			testing.expect(t, foundation.make_folder(full[:slash]))
		}
		testing.expect(t, os.write_entire_file(full, []u8{'b', 'a', 'd'}) == nil)
	}
	res_bad_seed := reference_stage3_m2_planet_verify(stub_dir)
	defer delete(res_bad_seed.detail)
	testing.expect_value(t, res_bad_seed.refusal, Reference_Stage3_Refusal.Hex0_Seed_Mismatch)

	// Refusal 5: absent or missing-path environment variable must be refused.
	// Use dedicated test env names so parallel tests reading STAGE0_POSIX_SOURCE never race.
	test_unset_var := "MODUS_REFERENCE_STAGE3_TEST_UNSET"
	test_missing_var := "MODUS_REFERENCE_STAGE3_TEST_MISSING"
	_ = os.unset_env(test_unset_var)
	_, env_empty_ref := reference_stage3_source_from_env(env_var = test_unset_var)
	testing.expect_value(t, env_empty_ref, Reference_Stage3_Refusal.Empty_Source_Path)

	_ = os.set_env(test_missing_var, missing_dir)
	defer _ = os.unset_env(test_missing_var)
	_, env_bad_ref := reference_stage3_source_from_env(env_var = test_missing_var)
	testing.expect_value(t, env_bad_ref, Reference_Stage3_Refusal.Missing_Source_Directory)
}

// End-to-end Linux x86-64 verification of Stage 3 using unpatched
// upstream stage0-posix 1.9.1 (STAGE0_POSIX_SOURCE): builds hex0 -> kaem-0 ->
// hex1 -> hex2-0 -> catm -> M0 -> cc_amd64 -> M2 -> blood-elf-0 -> M1-0 ->
// hex2-1 -> M1 -> hex2 -> kaem -> M2-Mesoplanet -> blood-elf -> get_machine ->
// M2-Planet with zero host C compiler, verifies upstream amd64.answers SHA-256
// hashes and Stage 3 M2-Planet self-rebuild fixed point, and compiles and runs
// a minimal C test program deterministically across two runs.
@(test)
reference_stage3_m2_planet_end_to_end_linux_amd64 :: proc(t: ^testing.T) {
	when ODIN_OS == .Linux && ODIN_ARCH == .amd64 {
		source_dir, env_ref := reference_stage3_source_from_env()
		if !testing.expectf(t, env_ref == .None, "%s must point to pinned stage0-posix 1.9.1 (refusal: %v)", STAGE0_POSIX_SOURCE_ENV, env_ref) {
			return
		}

		res := reference_stage3_m2_planet_verify(source_dir)
		defer delete(res.detail)
		defer delete(res.probe_stdout)

		if !testing.expectf(t, res.refusal == .None, "Stage 3 stage0-posix verify refused (%v): %s", res.refusal, res.detail) {
			return
		}
		testing.expect(t, res.m1_bytes > 0, "M1 binary must be non-empty")
		testing.expect(t, res.hex2_bytes > 0, "hex2 binary must be non-empty")
		testing.expect(t, res.m2_planet_bytes > 0, "M2-Planet binary must be non-empty")
		testing.expect(t, res.probe_elf_bytes > 0, "compiled C probe ELF must be non-empty")
		testing.expect_value(t, res.m2_planet_hash, res.m2_planet_stage2_hash)
		testing.expect_value(t, res.probe_elf_run1_hash, res.probe_elf_run2_hash)
		testing.expect_value(t, res.probe_exit_code, REFERENCE_STAGE3_PROBE_EXPECTED_EXIT)
		testing.expect_value(t, res.probe_stdout, REFERENCE_STAGE3_PROBE_EXPECTED_STDOUT)

		hex_of :: proc(h: blake3.Hash) -> string {
			b := strings.builder_make(context.temp_allocator)
			for v in h {
				fmt.sbprintf(&b, "%02x", v)
			}
			return strings.to_string(b)
		}
		fmt.printfln(
			"reference stage3 stage0-posix 1.9.1 verified in %d ms: M1=%dB(%s) hex2=%dB(%s) M2-Planet=%dB(%s) probe=%dB(%s) exit=%d",
			res.elapsed_milliseconds,
			res.m1_bytes, hex_of(res.m1_hash),
			res.hex2_bytes, hex_of(res.hex2_hash),
			res.m2_planet_bytes, hex_of(res.m2_planet_hash),
			res.probe_elf_bytes, hex_of(res.probe_elf_run1_hash),
			res.probe_exit_code,
		)
	}
}

// Verify edge-first refusals for Stage 4 source validation and the
// MES_SOURCE / NYACC_SOURCE environment lookup.
@(test)
reference_stage4_source_refusals :: proc(t: ^testing.T) {
	// Helper that creates a minimal directory containing every listed relative file.
	populate_stub :: proc(t: ^testing.T, root: string, files: []string) {
		testing.expect(t, foundation.make_folder(root))
		for rel in files {
			full := foundation.join(root, "/", rel)
			slash := strings.last_index_byte(full, '/')
			if slash > 0 {
				testing.expect(t, foundation.make_folder(full[:slash]))
			}
			testing.expect(t, os.write_entire_file(full, []u8{'s', 't', 'u', 'b'}) == nil)
		}
	}

	temp_base, _ := os.temp_dir(context.temp_allocator)
	if temp_base == "" {
		temp_base = "/tmp"
	}
	stub_root := fmt.aprintf("%s/modus_reference_stage4_stub_%d", strings.trim_right(temp_base, "/"), os.get_pid())
	defer delete(stub_root)
	_ = os.remove_all(stub_root)
	testing.expect(t, os.make_directory_all(stub_root) == nil)
	defer os.remove_all(stub_root)

	s0_stub := foundation.join(stub_root, "/stage0")
	mes_stub := foundation.join(stub_root, "/mes")
	nyacc_stub := foundation.join(stub_root, "/nyacc")
	empty_dir := foundation.join(stub_root, "/empty")
	testing.expect(t, os.make_directory_all(empty_dir) == nil)

	s3_req := REFERENCE_STAGE3_REQUIRED_FILES
	s4_extra := REFERENCE_STAGE4_STAGE0_EXTRA_FILES
	mes_req := REFERENCE_STAGE4_MES_REQUIRED_FILES
	nyacc_req := REFERENCE_STAGE4_NYACC_REQUIRED_FILES
	populate_stub(t, s0_stub, s3_req[:])
	populate_stub(t, s0_stub, s4_extra[:])
	populate_stub(t, mes_stub, mes_req[:])
	populate_stub(t, nyacc_stub, nyacc_req[:])

	// Refusal 1: empty and whitespace-only paths for each input source.
	r_empty_s0, _ := reference_stage4_sources_validate("", mes_stub, nyacc_stub)
	testing.expect_value(t, r_empty_s0, Reference_Stage4_Refusal.Empty_Source_Path)
	r_space_mes, _ := reference_stage4_sources_validate(s0_stub, "  \t\n ", nyacc_stub)
	testing.expect_value(t, r_space_mes, Reference_Stage4_Refusal.Empty_Source_Path)
	r_empty_nyacc, _ := reference_stage4_sources_validate(s0_stub, mes_stub, "")
	testing.expect_value(t, r_empty_nyacc, Reference_Stage4_Refusal.Empty_Source_Path)
	res_empty := reference_stage4_mes_verify("", mes_stub, nyacc_stub)
	defer delete(res_empty.detail)
	testing.expect_value(t, res_empty.refusal, Reference_Stage4_Refusal.Empty_Source_Path)

	// Refusal 2: nonexistent directory for each input source.
	missing_dir := "/nonexistent/modus_stage4_absent"
	r_miss_s0, _ := reference_stage4_sources_validate(missing_dir, mes_stub, nyacc_stub)
	testing.expect_value(t, r_miss_s0, Reference_Stage4_Refusal.Missing_Source_Directory)
	r_miss_mes, _ := reference_stage4_sources_validate(s0_stub, missing_dir, nyacc_stub)
	testing.expect_value(t, r_miss_mes, Reference_Stage4_Refusal.Missing_Source_Directory)
	r_miss_nyacc, _ := reference_stage4_sources_validate(s0_stub, mes_stub, missing_dir)
	testing.expect_value(t, r_miss_nyacc, Reference_Stage4_Refusal.Missing_Source_Directory)

	// Refusal 3: existing directories missing required upstream files.
	r_inc_s0, d_inc_s0 := reference_stage4_sources_validate(empty_dir, mes_stub, nyacc_stub)
	testing.expect_value(t, r_inc_s0, Reference_Stage4_Refusal.Missing_Required_File)
	testing.expect(t, d_inc_s0 != "")
	r_inc_mes, d_inc_mes := reference_stage4_sources_validate(s0_stub, empty_dir, nyacc_stub)
	testing.expect_value(t, r_inc_mes, Reference_Stage4_Refusal.Missing_Required_File)
	testing.expect(t, d_inc_mes != "")
	r_inc_nyacc, d_inc_nyacc := reference_stage4_sources_validate(s0_stub, mes_stub, empty_dir)
	testing.expect_value(t, r_inc_nyacc, Reference_Stage4_Refusal.Missing_Required_File)
	testing.expect(t, d_inc_nyacc != "")

	// Refusal 4: all stub files exist, but damaged hex0-seed refuses Stage 3 inside Stage 4.
	when ODIN_OS == .Linux && ODIN_ARCH == .amd64 {
		res_bad_seed := reference_stage4_mes_verify(s0_stub, mes_stub, nyacc_stub)
		defer delete(res_bad_seed.detail)
		testing.expect_value(t, res_bad_seed.refusal, Reference_Stage4_Refusal.Stage3_Bootstrap_Refused)
	}

	// Refusal 5: absent or missing-path environment variables must be refused.
	// Use dedicated test env names so parallel tests never race on shared variables.
	env_s0 := "MODUS_REFERENCE_STAGE4_TEST_S0"
	env_mes := "MODUS_REFERENCE_STAGE4_TEST_MES"
	env_nyacc := "MODUS_REFERENCE_STAGE4_TEST_NYACC"
	_ = os.unset_env(env_s0)
	_ = os.unset_env(env_mes)
	_ = os.unset_env(env_nyacc)
	defer _ = os.unset_env(env_s0)
	defer _ = os.unset_env(env_mes)
	defer _ = os.unset_env(env_nyacc)

	_, env_empty_ref, _ := reference_stage4_sources_from_env(stage0_env = env_s0, mes_env = env_mes, nyacc_env = env_nyacc)
	testing.expect_value(t, env_empty_ref, Reference_Stage4_Refusal.Empty_Source_Path)

	_ = os.set_env(env_s0, s0_stub)
	_ = os.set_env(env_mes, missing_dir)
	_ = os.set_env(env_nyacc, nyacc_stub)
	_, env_bad_ref, _ := reference_stage4_sources_from_env(stage0_env = env_s0, mes_env = env_mes, nyacc_env = env_nyacc)
	testing.expect_value(t, env_bad_ref, Reference_Stage4_Refusal.Missing_Source_Directory)
}

// End-to-end Linux x86-64 verification of Stage 4 using unpatched
// upstream stage0-posix 1.9.1, mes-0.28, and nyacc-1.00.2-lb1 with zero host
// C compilers and zero host binaries in PATH: runs Stage 3 from the 229-byte
// hex0-seed, builds bin/mes-m2 twice in separate workspaces proving exact
// SHA-256 and byte-for-byte determinism, verifies Scheme evaluation in mes-m2,
// compiles a minimal C probe twice through mes-m2 + mescc.scm + nyacc -> M1 ->
// hex2, and executes the resulting x86-64 ELF checking stdout and exit code.
@(test)
reference_stage4_mes_end_to_end_linux_amd64 :: proc(t: ^testing.T) {
	when ODIN_OS == .Linux && ODIN_ARCH == .amd64 {
		sources, env_ref, env_detail := reference_stage4_sources_from_env()
		if !testing.expectf(
			t,
			env_ref == .None,
			"Stage 4 env vars (%s, %s, %s) must point to pinned upstream trees (refusal: %v, detail: %s)",
			STAGE0_POSIX_SOURCE_ENV,
			MES_SOURCE_ENV,
			NYACC_SOURCE_ENV,
			env_ref,
			env_detail,
		) {
			return
		}

		res := reference_stage4_mes_verify(sources.stage0_posix_dir, sources.mes_dir, sources.nyacc_dir)
		defer delete(res.detail)
		defer delete(res.mes_m2_sha256)
		defer delete(res.scheme_version_stdout)
		defer delete(res.scheme_eval_stdout)
		defer delete(res.probe_stdout)

		if !testing.expectf(t, res.refusal == .None, "Stage 4 mes verify refused (%v): %s", res.refusal, res.detail) {
			return
		}
		testing.expect_value(t, res.mes_m2_bytes, REFERENCE_MES_M2_BYTES)
		testing.expect_value(t, res.mes_m2_sha256, REFERENCE_MES_M2_SHA256)
		testing.expect_value(t, res.mes_m2_run1_hash, res.mes_m2_run2_hash)
		testing.expect(t, strings.has_prefix(res.scheme_version_stdout, REFERENCE_STAGE4_SCHEME_VERSION_PREFIX), "mes-m2 --version must identify GNU Mes 0.28")
		testing.expect_value(t, res.scheme_eval_stdout, REFERENCE_STAGE4_SCHEME_EXPECTED_STDOUT)
		testing.expect(t, res.probe_elf_bytes > 0, "mescc compiled C probe ELF must be non-empty")
		testing.expect_value(t, res.probe_elf_run1_hash, res.probe_elf_run2_hash)
		testing.expect_value(t, res.probe_exit_code, REFERENCE_STAGE4_PROBE_EXPECTED_EXIT)
		testing.expect_value(t, res.probe_stdout, REFERENCE_STAGE4_PROBE_EXPECTED_STDOUT)

		hex_of :: proc(h: blake3.Hash) -> string {
			b := strings.builder_make(context.temp_allocator)
			for v in h {
				fmt.sbprintf(&b, "%02x", v)
			}
			return strings.to_string(b)
		}
		fmt.printfln(
			"reference stage4 mes-0.28 verified in %d ms (stage3=%d ms, mes_build=%d ms, scheme=%d ms, mescc=%d ms): mes-m2=%dB(sha256=%s blake3=%s) probe=%dB(blake3=%s) exit=%d",
			res.elapsed_milliseconds,
			res.stage3_elapsed_ms,
			res.mes_build_elapsed_ms,
			res.scheme_eval_elapsed_ms,
			res.mescc_compile_elapsed_ms,
			res.mes_m2_bytes, res.mes_m2_sha256, hex_of(res.mes_m2_run1_hash),
			res.probe_elf_bytes, hex_of(res.probe_elf_run1_hash),
			res.probe_exit_code,
		)
	}
}

// Verify edge-first refusals for Stage 5 source validation and the
// environment lookup.
@(test)
reference_stage5_source_refusals :: proc(t: ^testing.T) {
	temp_base, _ := os.temp_dir(context.temp_allocator)
	if temp_base == "" {
		temp_base = "/tmp"
	}
	stub_root := fmt.aprintf("%s/modus_reference_stage5_stub_%d", strings.trim_right(temp_base, "/"), os.get_pid())
	defer delete(stub_root)
	_ = os.remove_all(stub_root)
	testing.expect(t, os.make_directory_all(stub_root) == nil)
	defer os.remove_all(stub_root)

	populate_stub :: proc(t: ^testing.T, root: string, files: []string) {
		testing.expect(t, foundation.make_folder(root))
		for rel in files {
			full := foundation.join(root, "/", rel)
			slash := strings.last_index_byte(full, '/')
			if slash > 0 {
				testing.expect(t, foundation.make_folder(full[:slash]))
			}
			testing.expect(t, os.write_entire_file(full, []u8{'x'}) == nil)
		}
	}

	s0_stub := foundation.join(stub_root, "/stage0")
	mes_stub := foundation.join(stub_root, "/mes")
	nyacc_stub := foundation.join(stub_root, "/nyacc")
	tcc_stub := foundation.join(stub_root, "/tcc")
	empty_dir := foundation.join(stub_root, "/empty")
	testing.expect(t, os.make_directory_all(empty_dir) == nil)

	s3_req := REFERENCE_STAGE3_REQUIRED_FILES
	s4_extra := REFERENCE_STAGE4_STAGE0_EXTRA_FILES
	mes_req := REFERENCE_STAGE4_MES_REQUIRED_FILES
	mes_x86_req := REFERENCE_STAGE5_MES_X86_REQUIRED_FILES
	nyacc_req := REFERENCE_STAGE4_NYACC_REQUIRED_FILES
	tcc_req := REFERENCE_STAGE5_TCC_REQUIRED_FILES
	populate_stub(t, s0_stub, s3_req[:])
	populate_stub(t, s0_stub, s4_extra[:])
	populate_stub(t, mes_stub, mes_req[:])
	populate_stub(t, mes_stub, mes_x86_req[:])
	populate_stub(t, nyacc_stub, nyacc_req[:])
	populate_stub(t, tcc_stub, tcc_req[:])

	// Refusal 1: empty and whitespace-only paths for each input source.
	r_empty_s0, _ := reference_stage5_source_validate("", mes_stub, nyacc_stub, tcc_stub)
	testing.expect_value(t, r_empty_s0, Reference_Stage5_Refusal.Empty_Source_Path)
	r_space_mes, _ := reference_stage5_source_validate(s0_stub, "  \t\n ", nyacc_stub, tcc_stub)
	testing.expect_value(t, r_space_mes, Reference_Stage5_Refusal.Empty_Source_Path)
	r_empty_nyacc, _ := reference_stage5_source_validate(s0_stub, mes_stub, "", tcc_stub)
	testing.expect_value(t, r_empty_nyacc, Reference_Stage5_Refusal.Empty_Source_Path)
	r_space_tcc, _ := reference_stage5_source_validate(s0_stub, mes_stub, nyacc_stub, "   ")
	testing.expect_value(t, r_space_tcc, Reference_Stage5_Refusal.Empty_Source_Path)

	res_empty := reference_stage5_tcc_verify(s0_stub, mes_stub, nyacc_stub, "")
	defer delete(res_empty.detail)
	testing.expect_value(t, res_empty.refusal, Reference_Stage5_Refusal.Empty_Source_Path)

	smoke_empty := reference_stage5_tcc_smoke_verify(s0_stub, mes_stub, nyacc_stub, "")
	defer delete(smoke_empty.detail)
	testing.expect_value(t, smoke_empty.refusal, Reference_Stage5_Refusal.Empty_Source_Path)

	// Refusal 2: nonexistent directory for each input source.
	missing_dir := "/nonexistent/modus_stage5_absent"
	r_miss_s0, _ := reference_stage5_source_validate(missing_dir, mes_stub, nyacc_stub, tcc_stub)
	testing.expect_value(t, r_miss_s0, Reference_Stage5_Refusal.Missing_Source_Directory)
	r_miss_mes, _ := reference_stage5_source_validate(s0_stub, missing_dir, nyacc_stub, tcc_stub)
	testing.expect_value(t, r_miss_mes, Reference_Stage5_Refusal.Missing_Source_Directory)
	r_miss_nyacc, _ := reference_stage5_source_validate(s0_stub, mes_stub, missing_dir, tcc_stub)
	testing.expect_value(t, r_miss_nyacc, Reference_Stage5_Refusal.Missing_Source_Directory)
	r_miss_tcc, _ := reference_stage5_source_validate(s0_stub, mes_stub, nyacc_stub, missing_dir)
	testing.expect_value(t, r_miss_tcc, Reference_Stage5_Refusal.Missing_Source_Directory)

	// Refusal 3: existing directories missing required upstream files.
	r_inc_s0, d_inc_s0 := reference_stage5_source_validate(empty_dir, mes_stub, nyacc_stub, tcc_stub)
	testing.expect_value(t, r_inc_s0, Reference_Stage5_Refusal.Missing_Required_File)
	testing.expect(t, d_inc_s0 != "")
	r_inc_mes, d_inc_mes := reference_stage5_source_validate(s0_stub, empty_dir, nyacc_stub, tcc_stub)
	testing.expect_value(t, r_inc_mes, Reference_Stage5_Refusal.Missing_Required_File)
	testing.expect(t, d_inc_mes != "")
	r_inc_nyacc, d_inc_nyacc := reference_stage5_source_validate(s0_stub, mes_stub, empty_dir, tcc_stub)
	testing.expect_value(t, r_inc_nyacc, Reference_Stage5_Refusal.Missing_Required_File)
	testing.expect(t, d_inc_nyacc != "")
	r_inc_tcc, d_inc_tcc := reference_stage5_source_validate(s0_stub, mes_stub, nyacc_stub, empty_dir)
	testing.expect_value(t, r_inc_tcc, Reference_Stage5_Refusal.Missing_Required_File)
	testing.expect(t, d_inc_tcc != "")

	// Refusal 4: all stub files exist, but damaged hex0-seed refuses Stage 3 inside Stage 5.
	when ODIN_OS == .Linux && ODIN_ARCH == .amd64 {
		res_bad_seed := reference_stage5_tcc_smoke_verify(s0_stub, mes_stub, nyacc_stub, tcc_stub)
		defer delete(res_bad_seed.detail)
		testing.expect_value(t, res_bad_seed.refusal, Reference_Stage5_Refusal.Stage3_Bootstrap_Refused)
	}

	// Refusal 5: absent or missing-path environment variables must be refused.
	// Use dedicated test env names so parallel tests never race on shared variables.
	env_s0 := "MODUS_REFERENCE_STAGE5_TEST_S0"
	env_mes := "MODUS_REFERENCE_STAGE5_TEST_MES"
	env_nyacc := "MODUS_REFERENCE_STAGE5_TEST_NYACC"
	env_tcc := "MODUS_REFERENCE_STAGE5_TEST_TCC"
	_ = os.unset_env(env_s0)
	_ = os.unset_env(env_mes)
	_ = os.unset_env(env_nyacc)
	_ = os.unset_env(env_tcc)
	defer _ = os.unset_env(env_s0)
	defer _ = os.unset_env(env_mes)
	defer _ = os.unset_env(env_nyacc)
	defer _ = os.unset_env(env_tcc)

	_, env_empty_ref, _ := reference_stage5_source_from_env(stage0_env = env_s0, mes_env = env_mes, nyacc_env = env_nyacc, tcc_env = env_tcc)
	testing.expect_value(t, env_empty_ref, Reference_Stage5_Refusal.Empty_Source_Path)

	_ = os.set_env(env_s0, s0_stub)
	_ = os.set_env(env_mes, mes_stub)
	_ = os.set_env(env_nyacc, nyacc_stub)
	_ = os.set_env(env_tcc, missing_dir)
	_, env_bad_ref, _ := reference_stage5_source_from_env(stage0_env = env_s0, mes_env = env_mes, nyacc_env = env_nyacc, tcc_env = env_tcc)
	testing.expect_value(t, env_bad_ref, Reference_Stage5_Refusal.Missing_Source_Directory)
}

// End-to-end Linux x86-64 verification of Stage 5 using unpatched
// upstream stage0-posix 1.9.1, mes-0.28, nyacc-1.00.2-lb1, and
// tcc-0.9.26-1147-gee75a10c with zero host C compilers and zero host PATH:
//   - Default mode (toolUnitTests on 4-vCPU CI): runs reference_stage5_tcc_smoke_verify
//     (Stage 3 + Stage 4 mes-m2 + x86-mes crt1.o/libmescc.a + deterministic
//     mescc --arch=x86 -m 32 compilation of unpatched TinyCC i386-link.c twice).
//   - Full mode (MODUS_REFERENCE_STAGE5_FULL=1): runs reference_stage5_tcc_verify
//     (full tcc-mes build, libc rebuild, tcc-boot0..6 byte-for-byte fixed point,
//     deterministic C99 probe execution, and tcc-x86_64 ELF64 object emission).
@(test)
reference_stage5_tcc_end_to_end_linux_amd64 :: proc(t: ^testing.T) {
	when ODIN_OS == .Linux && ODIN_ARCH == .amd64 {
		sources, env_ref, env_detail := reference_stage5_source_from_env()
		if !testing.expectf(
			t,
			env_ref == .None,
			"Stage 5 env vars (%s, %s, %s, %s) must point to pinned upstream trees (refusal: %v, detail: %s)",
			STAGE0_POSIX_SOURCE_ENV,
			MES_SOURCE_ENV,
			NYACC_SOURCE_ENV,
			TCC_SOURCE_ENV,
			env_ref,
			env_detail,
		) {
			return
		}

		hex_of :: proc(h: blake3.Hash) -> string {
			b := strings.builder_make(context.temp_allocator)
			for v in h {
				fmt.sbprintf(&b, "%02x", v)
			}
			return strings.to_string(b)
		}

		full_flag := os.get_env(REFERENCE_STAGE5_FULL_ENV, context.temp_allocator)
		if full_flag == "1" {
			res := reference_stage5_tcc_verify(sources.stage0_posix_dir, sources.mes_dir, sources.nyacc_dir, sources.tcc_dir)
			defer delete(res.detail)
			defer delete(res.tcc_mes_sha256)
			defer delete(res.tcc_mes_version_stdout)
			defer delete(res.tcc_boot_sha256)
			defer delete(res.probe_stdout)

			if !testing.expectf(t, res.refusal == .None, "Stage 5 full tcc verify refused (%v): %s", res.refusal, res.detail) {
				return
			}
			testing.expect_value(t, res.tcc_mes_bytes, REFERENCE_TCC_MES_BYTES)
			testing.expect_value(t, res.tcc_mes_sha256, REFERENCE_TCC_MES_SHA256)
			testing.expect(t, strings.has_prefix(res.tcc_mes_version_stdout, REFERENCE_TCC_VERSION_PREFIX), "tcc-mes -version must identify TinyCC 0.9.26")
			testing.expect_value(t, res.tcc_boot_bytes, REFERENCE_TCC_BOOT_BYTES)
			testing.expect_value(t, res.tcc_boot_sha256, REFERENCE_TCC_BOOT_SHA256)
			testing.expect_value(t, res.tcc_boot5_hash, res.tcc_boot6_hash)
			testing.expect(t, res.probe_elf_bytes > 0, "tcc-boot5 compiled C99 probe ELF must be non-empty")
			testing.expect_value(t, res.probe_elf_run1_hash, res.probe_elf_run2_hash)
			testing.expect_value(t, res.probe_exit_code, REFERENCE_STAGE5_PROBE_EXPECTED_EXIT)
			testing.expect_value(t, res.probe_stdout, REFERENCE_STAGE5_PROBE_EXPECTED_STDOUT)
			testing.expect(t, res.x86_64_obj_bytes > 64, "tcc-x86_64 must emit valid ELF64 EM_X86_64 object")

			fmt.printfln(
				"reference stage5 tcc-0.9.26 FULL verified in %d ms (stage3=%d ms, mes=%d ms, libs=%d ms, tcc_mes=%d ms, self_host=%d ms, probe=%d ms): tcc-mes=%dB(sha256=%s blake3=%s) tcc-boot5==6=%dB(sha256=%s blake3=%s) probe=%dB(blake3=%s) exit=%d obj64=%dB(blake3=%s)",
				res.elapsed_milliseconds,
				res.stage3_elapsed_ms,
				res.mes_build_elapsed_ms,
				res.mescc_libs_elapsed_ms,
				res.tcc_mes_elapsed_ms,
				res.tcc_self_host_elapsed_ms,
				res.probe_elapsed_ms,
				res.tcc_mes_bytes, res.tcc_mes_sha256, hex_of(res.tcc_mes_hash),
				res.tcc_boot_bytes, res.tcc_boot_sha256, hex_of(res.tcc_boot5_hash),
				res.probe_elf_bytes, hex_of(res.probe_elf_run1_hash), res.probe_exit_code,
				res.x86_64_obj_bytes, hex_of(res.x86_64_obj_hash),
			)
			return
		}

		smoke := reference_stage5_tcc_smoke_verify(sources.stage0_posix_dir, sources.mes_dir, sources.nyacc_dir, sources.tcc_dir)
		defer delete(smoke.detail)
		if !testing.expectf(t, smoke.refusal == .None, "Stage 5 smoke tcc verify refused (%v): %s", smoke.refusal, smoke.detail) {
			return
		}
		testing.expect(t, smoke.tcc_unit_bytes > 0, "compiled TinyCC i386-link.s must be non-empty")
		testing.expect_value(t, smoke.tcc_unit_run1_hash, smoke.tcc_unit_run2_hash)
		fmt.printfln(
			"reference stage5 tcc-0.9.26 smoke verified in %d ms (stage3=%d ms, mes=%d ms, mescc_tcc=%d ms): crt1=%s libmescc=%s i386-link.s=%dB(blake3=%s)",
			smoke.elapsed_milliseconds,
			smoke.stage3_elapsed_ms,
			smoke.mes_build_elapsed_ms,
			smoke.mescc_tcc_elapsed_ms,
			hex_of(smoke.crt1_hash),
			hex_of(smoke.libmescc_hash),
			smoke.tcc_unit_bytes,
			hex_of(smoke.tcc_unit_run1_hash),
		)
	}
}
