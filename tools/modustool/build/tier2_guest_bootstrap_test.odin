#+build !freestanding
package build

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"
import "modus:contract/blake3"
import gb "modus:contract/guest_builder"
import pr "modus:contract/plans_recipes"
import "modustool:foundation"

// Execute a native x86-64 Linux ELF binary with stdin_bytes piped in, capturing stdout.
@(private = "file")
tier2_test_run_elf_with_stdin :: proc(elf_path: string, stdin_bytes: []u8) -> (stdout_bytes: []u8, ok: bool) {
	in_path := strings.concatenate({elf_path, ".in"}, context.temp_allocator)
	out_path := strings.concatenate({elf_path, ".out"}, context.temp_allocator)
	if os.write_entire_file(in_path, stdin_bytes) != nil {
		return nil, false
	}
	defer _ = os.remove(in_path)
	defer _ = os.remove(out_path)

	in_fd, in_err := os.open(in_path, {.Read})
	if in_err != nil {
		return nil, false
	}
	defer os.close(in_fd)
	out_fd, out_err := os.open(out_path, {.Read, .Write, .Create, .Trunc}, os.Permissions_Default_File)
	if out_err != nil {
		return nil, false
	}
	defer os.close(out_fd)

	child, start_err := os.process_start({
		command = {elf_path},
		stdin   = in_fd,
		stdout  = out_fd,
		stderr  = os.stderr,
	})
	if start_err != nil {
		return nil, false
	}
	state, wait_err := os.process_wait(child)
	if wait_err != nil || !state.success {
		return nil, false
	}
	data, read_err := os.read_entire_file(out_path, context.allocator)
	if read_err != nil {
		return nil, false
	}
	return data, true
}

// Verify the 262-byte auditable x86-64 Linux ELF hex0 seed actually executes
// on Linux x86-64, self-assembles `hex0_x86_64.hex0` to the exact same 262
// bytes (`blake3(seed) == blake3(stage1)`), and Stage 1 hex0 assembles the
// 191-byte `catm` ELF which executes and copies arbitrary bytes losslessly.
@(test)
tier2_hex0_seed_executes_self_hosts_and_assembles_catm :: proc(t: ^testing.T) {
	// Refusals first: empty hex0 source and odd trailing nibble must be refused.
	_, empty_ok := tier2_hex0_assemble_reference("")
	testing.expect(t, !empty_ok, "empty hex0 source must be refused")
	_, comment_only_ok := tier2_hex0_assemble_reference("# only comment\n; another\n")
	testing.expect(t, !comment_only_ok, "comment-only hex0 source must be refused")
	_, odd_ok := tier2_hex0_assemble_reference("7F 4")
	testing.expect(t, !odd_ok, "odd trailing hex nibble must be refused")

	seed, seed_ok := tier2_hex0_assemble_reference(TIER2_HEX0_X86_64_SOURCE)
	if !testing.expect(t, seed_ok, "reference decoder must assemble TIER2_HEX0_X86_64_SOURCE") {
		return
	}
	defer delete(seed)
	testing.expect_value(t, len(seed), TIER2_HEX0_SEED_BYTES)
	testing.expect(t, len(seed) <= BOOTSTRAP_HEX0_SEED_MAX_BYTES, "hex0 seed must stay within human audit bound")
	testing.expect(t, strings.has_prefix(string(seed), "\x7fELF"), "hex0 seed must be a valid ELF64 binary")

	catm_ref, catm_ref_ok := tier2_hex0_assemble_reference(TIER2_CATM_X86_64_SOURCE)
	if !testing.expect(t, catm_ref_ok, "reference decoder must assemble TIER2_CATM_X86_64_SOURCE") {
		return
	}
	defer delete(catm_ref)
	testing.expect_value(t, len(catm_ref), TIER2_CATM_ELF_BYTES)

	when ODIN_OS == .Linux && ODIN_ARCH == .amd64 {
		temp_base, _ := os.temp_dir(context.temp_allocator)
		work := fmt.aprintf("%s/modus_tier2_hex0_test_%d", strings.trim_right(temp_base, "/"), os.get_pid())
		defer delete(work)
		_ = os.remove_all(work)
		testing.expect(t, os.make_directory_all(work) == nil)
		defer os.remove_all(work)

		hex0_seed_path := foundation.join(work, "/hex0_seed")
		testing.expect(t, os.write_entire_file(hex0_seed_path, seed) == nil)
		testing.expect(t, os.chmod(hex0_seed_path, {.Read_User, .Write_User, .Execute_User}) == nil)

		// Stage 1: execute the 262-byte ELF hex0 seed on its own annotated source!
		stage1_hex0, s1_ok := tier2_test_run_elf_with_stdin(hex0_seed_path, transmute([]u8)string(TIER2_HEX0_X86_64_SOURCE))
		if !testing.expect(t, s1_ok, "262-byte x86-64 ELF hex0 seed must execute cleanly on Linux") {
			return
		}
		defer delete(stage1_hex0)
		testing.expect_value(t, len(stage1_hex0), len(seed))
		testing.expect(t, slice.equal(stage1_hex0, seed), "hex0 self-assembly must reproduce exact seed bytes")
		testing.expect_value(t, blake3.hash(stage1_hex0), blake3.hash(seed))

		// Stage 2: execute Stage 1 hex0 to assemble the 191-byte catm ELF!
		hex0_s1_path := foundation.join(work, "/hex0_stage1")
		testing.expect(t, os.write_entire_file(hex0_s1_path, stage1_hex0) == nil)
		testing.expect(t, os.chmod(hex0_s1_path, {.Read_User, .Write_User, .Execute_User}) == nil)

		stage2_catm, s2_ok := tier2_test_run_elf_with_stdin(hex0_s1_path, transmute([]u8)string(TIER2_CATM_X86_64_SOURCE))
		if !testing.expect(t, s2_ok, "Stage 1 hex0 must assemble catm_x86_64.hex0") {
			return
		}
		defer delete(stage2_catm)
		testing.expect_value(t, len(stage2_catm), len(catm_ref))
		testing.expect(t, slice.equal(stage2_catm, catm_ref), "Stage 2 catm ELF must match reference assembly")

		// Execute the hex0-assembled catm binary on a multi-kilobyte payload!
		catm_path := foundation.join(work, "/catm")
		testing.expect(t, os.write_entire_file(catm_path, stage2_catm) == nil)
		testing.expect(t, os.chmod(catm_path, {.Read_User, .Write_User, .Execute_User}) == nil)

		payload := make([]u8, 4097)
		defer delete(payload)
		for i in 0 ..< len(payload) {
			payload[i] = u8((i * 37 + 13) & 0xFF)
		}
		echoed, catm_ok := tier2_test_run_elf_with_stdin(catm_path, payload)
		if !testing.expect(t, catm_ok, "hex0-assembled 191-byte catm ELF must execute cleanly") {
			return
		}
		defer delete(echoed)
		testing.expect(t, slice.equal(echoed, payload), "catm must copy multi-chunk payload identically")
	}
}

// Verify multi-stage Tier 2 guest_builder bundle packaging, cryptographic
// Stage 1 -> Stage 2 chaining, strict sandbox invariants, and multi-unit
// c_builder chibicc recipe encoding.
@(test)
tier2_guest_bootstrap_bundle_and_chibicc_c_builder_recipes :: proc(t: ^testing.T) {
	// Refusal: empty kernel or archive must be refused.
	_, bad_k := tier2_guest_bootstrap_make(nil, []u8{1})
	testing.expect(t, !bad_k, "empty kernel must be refused")
	_, bad_a := tier2_guest_bootstrap_make([]u8{1}, nil)
	testing.expect(t, !bad_a, "empty archive must be refused")

	kernel := []u8{'k', 'e', 'r', 'n', 'e', 'l', '-', 'v', '1'}
	archive := []u8{'0', '7', '0', '7', '0', '1', 'c', 'p', 'i', 'o'}
	bundle1, ok1 := tier2_guest_bootstrap_make(kernel, archive)
	bundle2, ok2 := tier2_guest_bootstrap_make(kernel, archive)
	if !testing.expect(t, ok1 && ok2, "tier2_guest_bootstrap_make must succeed deterministically") {
		return
	}
	testing.expect_value(t, bundle1.hex0_hash, bundle2.hex0_hash)
	testing.expect_value(t, bundle1.stage1_hex0.recipe_hash, bundle2.stage1_hex0.recipe_hash)
	testing.expect_value(t, bundle1.stage1_hex0.expected_output, bundle2.stage1_hex0.expected_output)
	testing.expect_value(t, bundle1.stage2_catm.recipe_hash, bundle2.stage2_catm.recipe_hash)
	testing.expect_value(t, bundle1.stage2_catm.expected_output, bundle2.stage2_catm.expected_output)
	testing.expect(t, bundle1.stage1_hex0.recipe_hash != bundle1.stage2_catm.recipe_hash)

	// Decode Stage 2's stored recipe object and confirm its `hex0_stage1` input
	// hash is cryptographically bound to Stage 1's expected MODTREE1 output hash
	// and its Guest_Build_Spec enforces zero network, frozen clock 0, read-only inputs.
	s2_rec_name := pr.recipe_object_name(bundle1.stage2_catm.recipe_hash)
	s2_name_text := pr.private_object_name_text(&s2_rec_name)
	found_s2 := false
	for obj in bundle1.objects {
		if obj.name != s2_name_text {
			continue
		}
		found_s2 = true
		spec := new(pr.Recipe_Spec, context.temp_allocator)
		decoded_hash, dec_ref := pr.recipe_object_decode(obj.bytes, spec)
		testing.expect_value(t, dec_ref, pr.Recipe_Refusal.None)
		testing.expect_value(t, decoded_hash, bundle1.stage2_catm.recipe_hash)
		testing.expect_value(t, spec.source_date_unix, u64(0))
		found_stage1_link := false
		for i in 0 ..< spec.input_count {
			in_name := string(spec.inputs[i].name_bytes[:spec.inputs[i].name_length])
			if in_name == "hex0_stage1" {
				found_stage1_link = true
				testing.expect_value(t, spec.inputs[i].hash, bundle1.stage1_hex0.expected_output)
			}
		}
		testing.expect(t, found_stage1_link, "Stage 2 recipe must link hex0_stage1 input to Stage 1 output tree")

		guest_spec, gb_ref := gb.decode_build_spec(spec.arguments[:spec.arguments_length])
		testing.expect_value(t, gb_ref, gb.Guest_Builder_Refusal.None)
		testing.expect(t, !guest_spec.allow_network)
		testing.expect(t, !guest_spec.allow_real_clock)
		testing.expect(t, !guest_spec.allow_writable_inputs)
		testing.expect_value(t, guest_spec.frozen_epoch_seconds, u64(0))
	}
	testing.expect(t, found_s2, "Stage 2 recipe object must be stored in bundle")

	// Verify readiness table covers all 8 stages and honestly separates
	// executable guest stages (Stages 1 to 5) from downstream gated stages.
	testing.expect_value(t, len(TIER2_BOOTSTRAP_STAGES), 8)
	testing.expect_value(t, TIER2_BOOTSTRAP_STAGES[0].readiness, Tier2_Stage_Readiness.Executable_In_Guest)
	testing.expect_value(t, TIER2_BOOTSTRAP_STAGES[1].readiness, Tier2_Stage_Readiness.Executable_In_Guest)
	testing.expect_value(t, TIER2_BOOTSTRAP_STAGES[2].readiness, Tier2_Stage_Readiness.Executable_In_Guest)
	testing.expect_value(t, TIER2_BOOTSTRAP_STAGES[3].readiness, Tier2_Stage_Readiness.Executable_In_Guest)
	testing.expect_value(t, TIER2_BOOTSTRAP_STAGES[4].readiness, Tier2_Stage_Readiness.Executable_In_Guest)
	testing.expect_value(t, TIER2_BOOTSTRAP_STAGES[5].readiness, Tier2_Stage_Readiness.Gated_Multi_Hour_Guest_Budget)
	testing.expect_value(t, TIER2_BOOTSTRAP_STAGES[7].readiness, Tier2_Stage_Readiness.Gated_Multi_Hour_Guest_Budget)

	// Verify real multi-unit c_builder recipe construction for chibicc Stage 1 & Stage 2.
	chibicc_folder := os.get_env(foundation.CHIBICC.variable, context.temp_allocator)
	if chibicc_folder != "" {
		prog, prog_ok := c_self_host_program(chibicc_folder)
		if testing.expect(t, prog_ok) {
			c_builder_h := blake3.hash(transmute([]u8)string("c_builder"))
			src_tree_h := blake3.hash(transmute([]u8)string("chibicc_tree"))
			cc0_h := blake3.hash(transmute([]u8)string("chibicc_stage0"))
			cc1_h := blake3.hash(transmute([]u8)string("chibicc_stage1"))
			asm_h := blake3.hash(transmute([]u8)string("assemble"))
			host_h := blake3.hash(transmute([]u8)string("host"))

			// Refusal: zero builder hash must be refused.
			bad_spec := new(pr.Recipe_Spec, context.temp_allocator)
			_, zero_ok := bootstrap_chibicc_c_builder_recipe_make(bad_spec, {}, src_tree_h, cc0_h, asm_h, host_h, prog)
			testing.expect(t, !zero_ok, "zero c_builder hash must be refused")

			s1_spec := new(pr.Recipe_Spec, context.temp_allocator)
			s2_spec := new(pr.Recipe_Spec, context.temp_allocator)
			rh1, ok_r1 := bootstrap_chibicc_c_builder_recipe_make(s1_spec, c_builder_h, src_tree_h, cc0_h, asm_h, host_h, prog)
			rh2, ok_r2 := bootstrap_chibicc_c_builder_recipe_make(s2_spec, c_builder_h, src_tree_h, cc1_h, asm_h, host_h, prog)
			testing.expect(t, ok_r1 && ok_r2, "chibicc Stage 1 and Stage 2 c_builder recipes must validate")
			testing.expect(t, rh1 != rh2, "Stage 1 and Stage 2 recipes differ by compiler input hash")
			testing.expect_value(t, s1_spec.input_count, u32(4))
			testing.expect_value(t, s1_spec.arguments_length, s2_spec.arguments_length)
		}
	}
}

// Verify edge-first refusals for Stage 3 source validation, STAGE0_POSIX_SOURCE
// environment lookup, and guest_builder Stage 3 recipe construction, followed
// by deterministic Stage 3 Recipe_Spec + Guest_Build_Spec verification.
@(test)
tier2_stage3_refusals_and_guest_recipe_spec :: proc(t: ^testing.T) {
	// Refusal 1: empty and whitespace-only source paths must be refused.
	r_empty, _ := tier2_stage3_source_dir_validate("")
	testing.expect_value(t, r_empty, Tier2_Stage3_Refusal.Empty_Source_Path)
	r_space, _ := tier2_stage3_source_dir_validate("   \t\n ")
	testing.expect_value(t, r_space, Tier2_Stage3_Refusal.Empty_Source_Path)
	res_empty := tier2_stage3_m2_planet_verify("")
	defer delete(res_empty.detail)
	testing.expect_value(t, res_empty.refusal, Tier2_Stage3_Refusal.Empty_Source_Path)

	// Refusal 2: absent source directory must be refused.
	missing_dir := "/nonexistent/modus_stage0_posix_absent"
	r_missing, _ := tier2_stage3_source_dir_validate(missing_dir)
	testing.expect_value(t, r_missing, Tier2_Stage3_Refusal.Missing_Source_Directory)
	res_missing := tier2_stage3_m2_planet_verify(missing_dir)
	defer delete(res_missing.detail)
	testing.expect_value(t, res_missing.refusal, Tier2_Stage3_Refusal.Missing_Source_Directory)

	// Refusal 3: existing directory missing required upstream files must be refused.
	temp_base, _ := os.temp_dir(context.temp_allocator)
	if temp_base == "" {
		temp_base = "/tmp"
	}
	stub_dir := fmt.aprintf("%s/modus_tier2_stage3_stub_%d", strings.trim_right(temp_base, "/"), os.get_pid())
	defer delete(stub_dir)
	_ = os.remove_all(stub_dir)
	testing.expect(t, os.make_directory_all(stub_dir) == nil)
	defer os.remove_all(stub_dir)

	r_incomplete, missing_file := tier2_stage3_source_dir_validate(stub_dir)
	testing.expect_value(t, r_incomplete, Tier2_Stage3_Refusal.Missing_Required_File)
	testing.expect(t, missing_file != "", "missing required file name must be reported")

	// Refusal 4: directory with all expected filenames present but damaged hex0-seed.
	for rel in TIER2_STAGE3_REQUIRED_FILES {
		full := foundation.join(stub_dir, "/", rel)
		slash := strings.last_index_byte(full, '/')
		if slash > 0 {
			testing.expect(t, foundation.make_folder(full[:slash]))
		}
		testing.expect(t, os.write_entire_file(full, []u8{'b', 'a', 'd'}) == nil)
	}
	res_bad_seed := tier2_stage3_m2_planet_verify(stub_dir)
	defer delete(res_bad_seed.detail)
	testing.expect_value(t, res_bad_seed.refusal, Tier2_Stage3_Refusal.Hex0_Seed_Mismatch)

	// Refusal 5: absent or missing-path environment variable must be refused.
	// Use dedicated test env names so parallel tests reading STAGE0_POSIX_SOURCE never race.
	test_unset_var := "MODUS_TIER2_STAGE3_TEST_UNSET"
	test_missing_var := "MODUS_TIER2_STAGE3_TEST_MISSING"
	_ = os.unset_env(test_unset_var)
	_, env_empty_ref := tier2_stage3_source_from_env(env_var = test_unset_var)
	testing.expect_value(t, env_empty_ref, Tier2_Stage3_Refusal.Empty_Source_Path)

	_ = os.set_env(test_missing_var, missing_dir)
	defer _ = os.unset_env(test_missing_var)
	_, env_bad_ref := tier2_stage3_source_from_env(env_var = test_missing_var)
	testing.expect_value(t, env_bad_ref, Tier2_Stage3_Refusal.Missing_Source_Directory)

	// Refusal 6: tier2_stage3_guest_recipe_make refuses empty kernel/archive or zero hashes.
	kernel := []u8{'k', 'e', 'r', 'n', 'e', 'l', '-', 's', '3'}
	archive := []u8{'0', '7', '0', '7', '0', '1', 'c', 'p', 'i', 'o'}
	catm_tree := blake3.hash(transmute([]u8)string("stage2_catm_tree"))
	stage0_tree := blake3.hash(transmute([]u8)string("stage0_posix_1_9_1_tree"))

	_, ok_no_k := tier2_stage3_guest_recipe_make(nil, archive, catm_tree, stage0_tree)
	testing.expect(t, !ok_no_k, "empty kernel must be refused")
	_, ok_no_a := tier2_stage3_guest_recipe_make(kernel, nil, catm_tree, stage0_tree)
	testing.expect(t, !ok_no_a, "empty archive must be refused")
	_, ok_zero_catm := tier2_stage3_guest_recipe_make(kernel, archive, {}, stage0_tree)
	testing.expect(t, !ok_zero_catm, "zero Stage 2 catm output hash must be refused")
	_, ok_zero_src := tier2_stage3_guest_recipe_make(kernel, archive, catm_tree, {})
	testing.expect(t, !ok_zero_src, "zero stage0-posix source tree hash must be refused")

	// Success case last: deterministic Stage 3 guest_builder recipe packaging.
	rec1, ok1 := tier2_stage3_guest_recipe_make(kernel, archive, catm_tree, stage0_tree)
	rec2, ok2 := tier2_stage3_guest_recipe_make(kernel, archive, catm_tree, stage0_tree)
	if !testing.expect(t, ok1 && ok2, "Stage 3 guest_builder recipe must validate deterministically") {
		return
	}
	testing.expect_value(t, rec1.recipe_hash, rec2.recipe_hash)
	testing.expect(t, slice.equal(rec1.recipe_object, rec2.recipe_object), "Stage 3 recipe object encoding must be deterministic")

	decoded_spec := new(pr.Recipe_Spec, context.temp_allocator)
	decoded_hash, dec_ref := pr.recipe_object_decode(rec1.recipe_object, decoded_spec)
	testing.expect_value(t, dec_ref, pr.Recipe_Refusal.None)
	testing.expect_value(t, decoded_hash, rec1.recipe_hash)
	testing.expect_value(t, decoded_spec.source_date_unix, u64(0))
	testing.expect_value(t, decoded_spec.input_count, u32(2))
	testing.expect_value(t, string(decoded_spec.inputs[0].name_bytes[:decoded_spec.inputs[0].name_length]), "stage0_catm")
	testing.expect_value(t, decoded_spec.inputs[0].hash, catm_tree)
	testing.expect_value(t, string(decoded_spec.inputs[1].name_bytes[:decoded_spec.inputs[1].name_length]), "stage0_posix")
	testing.expect_value(t, decoded_spec.inputs[1].hash, stage0_tree)

	decoded_guest, gb_ref := gb.decode_build_spec(decoded_spec.arguments[:decoded_spec.arguments_length])
	testing.expect_value(t, gb_ref, gb.Guest_Builder_Refusal.None)
	testing.expect(t, !decoded_guest.allow_network)
	testing.expect(t, !decoded_guest.allow_real_clock)
	testing.expect(t, !decoded_guest.allow_writable_inputs)
	testing.expect_value(t, decoded_guest.frozen_epoch_seconds, u64(0))
	testing.expect_value(t, decoded_guest.input_count, u32(0))
	testing.expect_value(t, string(decoded_guest.command[:decoded_guest.command_length]), TIER2_STAGE3_M2_PLANET_COMMAND)
}

// End-to-end Linux x86-64 verification of Tier 2 Stage 3 using unpatched
// upstream stage0-posix 1.9.1 (STAGE0_POSIX_SOURCE): builds hex0 -> kaem-0 ->
// hex1 -> hex2-0 -> catm -> M0 -> cc_amd64 -> M2 -> blood-elf-0 -> M1-0 ->
// hex2-1 -> M1 -> hex2 -> kaem -> M2-Mesoplanet -> blood-elf -> get_machine ->
// M2-Planet with zero host C compiler, verifies upstream amd64.answers SHA-256
// hashes and Stage 3 M2-Planet self-rebuild fixed point, and compiles and runs
// a minimal C test program deterministically across two runs.
@(test)
tier2_stage3_m2_planet_end_to_end_linux_amd64 :: proc(t: ^testing.T) {
	when ODIN_OS == .Linux && ODIN_ARCH == .amd64 {
		source_dir, env_ref := tier2_stage3_source_from_env()
		if !testing.expectf(t, env_ref == .None, "%s must point to pinned stage0-posix 1.9.1 (refusal: %v)", STAGE0_POSIX_SOURCE_ENV, env_ref) {
			return
		}

		res := tier2_stage3_m2_planet_verify(source_dir)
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
		testing.expect_value(t, res.probe_exit_code, TIER2_STAGE3_PROBE_EXPECTED_EXIT)
		testing.expect_value(t, res.probe_stdout, TIER2_STAGE3_PROBE_EXPECTED_STDOUT)

		hex_of :: proc(h: blake3.Hash) -> string {
			b := strings.builder_make(context.temp_allocator)
			for v in h {
				fmt.sbprintf(&b, "%02x", v)
			}
			return strings.to_string(b)
		}
		fmt.printfln(
			"tier2 stage3 stage0-posix 1.9.1 verified in %d ms: M1=%dB(%s) hex2=%dB(%s) M2-Planet=%dB(%s) probe=%dB(%s) exit=%d",
			res.elapsed_milliseconds,
			res.m1_bytes, hex_of(res.m1_hash),
			res.hex2_bytes, hex_of(res.hex2_hash),
			res.m2_planet_bytes, hex_of(res.m2_planet_hash),
			res.probe_elf_bytes, hex_of(res.probe_elf_run1_hash),
			res.probe_exit_code,
		)
	}
}

// Verify edge-first refusals for Stage 4 source validation, MES_SOURCE /
// NYACC_SOURCE environment lookup, and guest_builder Stage 4 recipe
// construction, followed by deterministic Stage 4 Recipe_Spec + Guest_Build_Spec
// verification.
@(test)
tier2_stage4_refusals_and_guest_recipe_spec :: proc(t: ^testing.T) {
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
	stub_root := fmt.aprintf("%s/modus_tier2_stage4_stub_%d", strings.trim_right(temp_base, "/"), os.get_pid())
	defer delete(stub_root)
	_ = os.remove_all(stub_root)
	testing.expect(t, os.make_directory_all(stub_root) == nil)
	defer os.remove_all(stub_root)

	s0_stub := foundation.join(stub_root, "/stage0")
	mes_stub := foundation.join(stub_root, "/mes")
	nyacc_stub := foundation.join(stub_root, "/nyacc")
	empty_dir := foundation.join(stub_root, "/empty")
	testing.expect(t, os.make_directory_all(empty_dir) == nil)

	s3_req := TIER2_STAGE3_REQUIRED_FILES
	s4_extra := TIER2_STAGE4_STAGE0_EXTRA_FILES
	mes_req := TIER2_STAGE4_MES_REQUIRED_FILES
	nyacc_req := TIER2_STAGE4_NYACC_REQUIRED_FILES
	populate_stub(t, s0_stub, s3_req[:])
	populate_stub(t, s0_stub, s4_extra[:])
	populate_stub(t, mes_stub, mes_req[:])
	populate_stub(t, nyacc_stub, nyacc_req[:])

	// Refusal 1: empty and whitespace-only paths for each input source.
	r_empty_s0, _ := tier2_stage4_sources_validate("", mes_stub, nyacc_stub)
	testing.expect_value(t, r_empty_s0, Tier2_Stage4_Refusal.Empty_Source_Path)
	r_space_mes, _ := tier2_stage4_sources_validate(s0_stub, "  \t\n ", nyacc_stub)
	testing.expect_value(t, r_space_mes, Tier2_Stage4_Refusal.Empty_Source_Path)
	r_empty_nyacc, _ := tier2_stage4_sources_validate(s0_stub, mes_stub, "")
	testing.expect_value(t, r_empty_nyacc, Tier2_Stage4_Refusal.Empty_Source_Path)
	res_empty := tier2_stage4_mes_verify("", mes_stub, nyacc_stub)
	defer delete(res_empty.detail)
	testing.expect_value(t, res_empty.refusal, Tier2_Stage4_Refusal.Empty_Source_Path)

	// Refusal 2: nonexistent directory for each input source.
	missing_dir := "/nonexistent/modus_stage4_absent"
	r_miss_s0, _ := tier2_stage4_sources_validate(missing_dir, mes_stub, nyacc_stub)
	testing.expect_value(t, r_miss_s0, Tier2_Stage4_Refusal.Missing_Source_Directory)
	r_miss_mes, _ := tier2_stage4_sources_validate(s0_stub, missing_dir, nyacc_stub)
	testing.expect_value(t, r_miss_mes, Tier2_Stage4_Refusal.Missing_Source_Directory)
	r_miss_nyacc, _ := tier2_stage4_sources_validate(s0_stub, mes_stub, missing_dir)
	testing.expect_value(t, r_miss_nyacc, Tier2_Stage4_Refusal.Missing_Source_Directory)

	// Refusal 3: existing directories missing required upstream files.
	r_inc_s0, d_inc_s0 := tier2_stage4_sources_validate(empty_dir, mes_stub, nyacc_stub)
	testing.expect_value(t, r_inc_s0, Tier2_Stage4_Refusal.Missing_Required_File)
	testing.expect(t, d_inc_s0 != "")
	r_inc_mes, d_inc_mes := tier2_stage4_sources_validate(s0_stub, empty_dir, nyacc_stub)
	testing.expect_value(t, r_inc_mes, Tier2_Stage4_Refusal.Missing_Required_File)
	testing.expect(t, d_inc_mes != "")
	r_inc_nyacc, d_inc_nyacc := tier2_stage4_sources_validate(s0_stub, mes_stub, empty_dir)
	testing.expect_value(t, r_inc_nyacc, Tier2_Stage4_Refusal.Missing_Required_File)
	testing.expect(t, d_inc_nyacc != "")

	// Refusal 4: all stub files exist, but damaged hex0-seed refuses Stage 3 inside Stage 4.
	when ODIN_OS == .Linux && ODIN_ARCH == .amd64 {
		res_bad_seed := tier2_stage4_mes_verify(s0_stub, mes_stub, nyacc_stub)
		defer delete(res_bad_seed.detail)
		testing.expect_value(t, res_bad_seed.refusal, Tier2_Stage4_Refusal.Stage3_Bootstrap_Refused)
	}

	// Refusal 5: absent or missing-path environment variables must be refused.
	// Use dedicated test env names so parallel tests never race on shared variables.
	env_s0 := "MODUS_TIER2_STAGE4_TEST_S0"
	env_mes := "MODUS_TIER2_STAGE4_TEST_MES"
	env_nyacc := "MODUS_TIER2_STAGE4_TEST_NYACC"
	_ = os.unset_env(env_s0)
	_ = os.unset_env(env_mes)
	_ = os.unset_env(env_nyacc)
	defer _ = os.unset_env(env_s0)
	defer _ = os.unset_env(env_mes)
	defer _ = os.unset_env(env_nyacc)

	_, env_empty_ref, _ := tier2_stage4_sources_from_env(stage0_env = env_s0, mes_env = env_mes, nyacc_env = env_nyacc)
	testing.expect_value(t, env_empty_ref, Tier2_Stage4_Refusal.Empty_Source_Path)

	_ = os.set_env(env_s0, s0_stub)
	_ = os.set_env(env_mes, missing_dir)
	_ = os.set_env(env_nyacc, nyacc_stub)
	_, env_bad_ref, _ := tier2_stage4_sources_from_env(stage0_env = env_s0, mes_env = env_mes, nyacc_env = env_nyacc)
	testing.expect_value(t, env_bad_ref, Tier2_Stage4_Refusal.Missing_Source_Directory)

	// Refusal 6: tier2_stage4_guest_recipe_make refuses empty buffers or zero hashes.
	kernel := []u8{'k', 'e', 'r', 'n', 'e', 'l', '-', 's', '4'}
	archive := []u8{'0', '7', '0', '7', '0', '1', 'c', 'p', 'i', 'o'}
	m2_tree := blake3.hash(transmute([]u8)string("stage3_m2_planet_tree"))
	mes_tree := blake3.hash(transmute([]u8)string("mes_0_28_tree"))
	nyacc_tree := blake3.hash(transmute([]u8)string("nyacc_1_00_2_lb1_tree"))

	_, ok_no_k := tier2_stage4_guest_recipe_make(nil, archive, m2_tree, mes_tree, nyacc_tree)
	testing.expect(t, !ok_no_k, "empty kernel must be refused")
	_, ok_no_a := tier2_stage4_guest_recipe_make(kernel, nil, m2_tree, mes_tree, nyacc_tree)
	testing.expect(t, !ok_no_a, "empty archive must be refused")
	_, ok_zero_m2 := tier2_stage4_guest_recipe_make(kernel, archive, {}, mes_tree, nyacc_tree)
	testing.expect(t, !ok_zero_m2, "zero Stage 3 m2_planet output hash must be refused")
	_, ok_zero_mes := tier2_stage4_guest_recipe_make(kernel, archive, m2_tree, {}, nyacc_tree)
	testing.expect(t, !ok_zero_mes, "zero mes source tree hash must be refused")
	_, ok_zero_nyacc := tier2_stage4_guest_recipe_make(kernel, archive, m2_tree, mes_tree, {})
	testing.expect(t, !ok_zero_nyacc, "zero nyacc source tree hash must be refused")

	// Success case last: deterministic Stage 4 guest_builder recipe packaging.
	rec1, ok1 := tier2_stage4_guest_recipe_make(kernel, archive, m2_tree, mes_tree, nyacc_tree)
	rec2, ok2 := tier2_stage4_guest_recipe_make(kernel, archive, m2_tree, mes_tree, nyacc_tree)
	if !testing.expect(t, ok1 && ok2, "Stage 4 guest_builder recipe must validate deterministically") {
		return
	}
	testing.expect_value(t, rec1.recipe_hash, rec2.recipe_hash)
	testing.expect(t, slice.equal(rec1.recipe_object, rec2.recipe_object), "Stage 4 recipe object encoding must be deterministic")

	decoded_spec := new(pr.Recipe_Spec, context.temp_allocator)
	decoded_hash, dec_ref := pr.recipe_object_decode(rec1.recipe_object, decoded_spec)
	testing.expect_value(t, dec_ref, pr.Recipe_Refusal.None)
	testing.expect_value(t, decoded_hash, rec1.recipe_hash)
	testing.expect_value(t, decoded_spec.source_date_unix, u64(0))
	testing.expect_value(t, decoded_spec.input_count, u32(3))
	testing.expect_value(t, string(decoded_spec.inputs[0].name_bytes[:decoded_spec.inputs[0].name_length]), "m2_planet")
	testing.expect_value(t, decoded_spec.inputs[0].hash, m2_tree)
	testing.expect_value(t, string(decoded_spec.inputs[1].name_bytes[:decoded_spec.inputs[1].name_length]), "mes_source")
	testing.expect_value(t, decoded_spec.inputs[1].hash, mes_tree)
	testing.expect_value(t, string(decoded_spec.inputs[2].name_bytes[:decoded_spec.inputs[2].name_length]), "nyacc_source")
	testing.expect_value(t, decoded_spec.inputs[2].hash, nyacc_tree)

	decoded_guest, gb_ref := gb.decode_build_spec(decoded_spec.arguments[:decoded_spec.arguments_length])
	testing.expect_value(t, gb_ref, gb.Guest_Builder_Refusal.None)
	testing.expect(t, !decoded_guest.allow_network)
	testing.expect(t, !decoded_guest.allow_real_clock)
	testing.expect(t, !decoded_guest.allow_writable_inputs)
	testing.expect_value(t, decoded_guest.frozen_epoch_seconds, u64(0))
	testing.expect_value(t, decoded_guest.input_count, u32(0))
	testing.expect_value(t, string(decoded_guest.command[:decoded_guest.command_length]), TIER2_STAGE4_MES_COMMAND)
}

// End-to-end Linux x86-64 verification of Tier 2 Stage 4 using unpatched
// upstream stage0-posix 1.9.1, mes-0.28, and nyacc-1.00.2-lb1 with zero host
// C compilers and zero host binaries in PATH: runs Stage 3 from the 229-byte
// hex0-seed, builds bin/mes-m2 twice in separate workspaces proving exact
// SHA-256 and byte-for-byte determinism, verifies Scheme evaluation in mes-m2,
// compiles a minimal C probe twice through mes-m2 + mescc.scm + nyacc -> M1 ->
// hex2, and executes the resulting x86-64 ELF checking stdout and exit code.
@(test)
tier2_stage4_mes_end_to_end_linux_amd64 :: proc(t: ^testing.T) {
	when ODIN_OS == .Linux && ODIN_ARCH == .amd64 {
		sources, env_ref, env_detail := tier2_stage4_sources_from_env()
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

		res := tier2_stage4_mes_verify(sources.stage0_posix_dir, sources.mes_dir, sources.nyacc_dir)
		defer delete(res.detail)
		defer delete(res.mes_m2_sha256)
		defer delete(res.scheme_version_stdout)
		defer delete(res.scheme_eval_stdout)
		defer delete(res.probe_stdout)

		if !testing.expectf(t, res.refusal == .None, "Stage 4 mes verify refused (%v): %s", res.refusal, res.detail) {
			return
		}
		testing.expect_value(t, res.mes_m2_bytes, TIER2_MES_M2_BYTES)
		testing.expect_value(t, res.mes_m2_sha256, TIER2_MES_M2_SHA256)
		testing.expect_value(t, res.mes_m2_run1_hash, res.mes_m2_run2_hash)
		testing.expect(t, strings.has_prefix(res.scheme_version_stdout, TIER2_STAGE4_SCHEME_VERSION_PREFIX), "mes-m2 --version must identify GNU Mes 0.28")
		testing.expect_value(t, res.scheme_eval_stdout, TIER2_STAGE4_SCHEME_EXPECTED_STDOUT)
		testing.expect(t, res.probe_elf_bytes > 0, "mescc compiled C probe ELF must be non-empty")
		testing.expect_value(t, res.probe_elf_run1_hash, res.probe_elf_run2_hash)
		testing.expect_value(t, res.probe_exit_code, TIER2_STAGE4_PROBE_EXPECTED_EXIT)
		testing.expect_value(t, res.probe_stdout, TIER2_STAGE4_PROBE_EXPECTED_STDOUT)

		hex_of :: proc(h: blake3.Hash) -> string {
			b := strings.builder_make(context.temp_allocator)
			for v in h {
				fmt.sbprintf(&b, "%02x", v)
			}
			return strings.to_string(b)
		}
		fmt.printfln(
			"tier2 stage4 mes-0.28 verified in %d ms (stage3=%d ms, mes_build=%d ms, scheme=%d ms, mescc=%d ms): mes-m2=%dB(sha256=%s blake3=%s) probe=%dB(blake3=%s) exit=%d",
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

// Verify edge-first refusals for Stage 5 source validation, environment lookup,
// and guest_builder Stage 5 recipe construction, followed by deterministic
// Stage 5 Recipe_Spec + Guest_Build_Spec verification.
@(test)
tier2_stage5_refusals_and_guest_recipe_spec :: proc(t: ^testing.T) {
	temp_base, _ := os.temp_dir(context.temp_allocator)
	if temp_base == "" {
		temp_base = "/tmp"
	}
	stub_root := fmt.aprintf("%s/modus_tier2_stage5_stub_%d", strings.trim_right(temp_base, "/"), os.get_pid())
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

	s3_req := TIER2_STAGE3_REQUIRED_FILES
	s4_extra := TIER2_STAGE4_STAGE0_EXTRA_FILES
	mes_req := TIER2_STAGE4_MES_REQUIRED_FILES
	mes_x86_req := TIER2_STAGE5_MES_X86_REQUIRED_FILES
	nyacc_req := TIER2_STAGE4_NYACC_REQUIRED_FILES
	tcc_req := TIER2_STAGE5_TCC_REQUIRED_FILES
	populate_stub(t, s0_stub, s3_req[:])
	populate_stub(t, s0_stub, s4_extra[:])
	populate_stub(t, mes_stub, mes_req[:])
	populate_stub(t, mes_stub, mes_x86_req[:])
	populate_stub(t, nyacc_stub, nyacc_req[:])
	populate_stub(t, tcc_stub, tcc_req[:])

	// Refusal 1: empty and whitespace-only paths for each input source.
	r_empty_s0, _ := tier2_stage5_source_validate("", mes_stub, nyacc_stub, tcc_stub)
	testing.expect_value(t, r_empty_s0, Tier2_Stage5_Refusal.Empty_Source_Path)
	r_space_mes, _ := tier2_stage5_source_validate(s0_stub, "  \t\n ", nyacc_stub, tcc_stub)
	testing.expect_value(t, r_space_mes, Tier2_Stage5_Refusal.Empty_Source_Path)
	r_empty_nyacc, _ := tier2_stage5_source_validate(s0_stub, mes_stub, "", tcc_stub)
	testing.expect_value(t, r_empty_nyacc, Tier2_Stage5_Refusal.Empty_Source_Path)
	r_space_tcc, _ := tier2_stage5_source_validate(s0_stub, mes_stub, nyacc_stub, "   ")
	testing.expect_value(t, r_space_tcc, Tier2_Stage5_Refusal.Empty_Source_Path)

	res_empty := tier2_stage5_tcc_verify(s0_stub, mes_stub, nyacc_stub, "")
	defer delete(res_empty.detail)
	testing.expect_value(t, res_empty.refusal, Tier2_Stage5_Refusal.Empty_Source_Path)

	smoke_empty := tier2_stage5_tcc_smoke_verify(s0_stub, mes_stub, nyacc_stub, "")
	defer delete(smoke_empty.detail)
	testing.expect_value(t, smoke_empty.refusal, Tier2_Stage5_Refusal.Empty_Source_Path)

	// Refusal 2: nonexistent directory for each input source.
	missing_dir := "/nonexistent/modus_stage5_absent"
	r_miss_s0, _ := tier2_stage5_source_validate(missing_dir, mes_stub, nyacc_stub, tcc_stub)
	testing.expect_value(t, r_miss_s0, Tier2_Stage5_Refusal.Missing_Source_Directory)
	r_miss_mes, _ := tier2_stage5_source_validate(s0_stub, missing_dir, nyacc_stub, tcc_stub)
	testing.expect_value(t, r_miss_mes, Tier2_Stage5_Refusal.Missing_Source_Directory)
	r_miss_nyacc, _ := tier2_stage5_source_validate(s0_stub, mes_stub, missing_dir, tcc_stub)
	testing.expect_value(t, r_miss_nyacc, Tier2_Stage5_Refusal.Missing_Source_Directory)
	r_miss_tcc, _ := tier2_stage5_source_validate(s0_stub, mes_stub, nyacc_stub, missing_dir)
	testing.expect_value(t, r_miss_tcc, Tier2_Stage5_Refusal.Missing_Source_Directory)

	// Refusal 3: existing directories missing required upstream files.
	r_inc_s0, d_inc_s0 := tier2_stage5_source_validate(empty_dir, mes_stub, nyacc_stub, tcc_stub)
	testing.expect_value(t, r_inc_s0, Tier2_Stage5_Refusal.Missing_Required_File)
	testing.expect(t, d_inc_s0 != "")
	r_inc_mes, d_inc_mes := tier2_stage5_source_validate(s0_stub, empty_dir, nyacc_stub, tcc_stub)
	testing.expect_value(t, r_inc_mes, Tier2_Stage5_Refusal.Missing_Required_File)
	testing.expect(t, d_inc_mes != "")
	r_inc_nyacc, d_inc_nyacc := tier2_stage5_source_validate(s0_stub, mes_stub, empty_dir, tcc_stub)
	testing.expect_value(t, r_inc_nyacc, Tier2_Stage5_Refusal.Missing_Required_File)
	testing.expect(t, d_inc_nyacc != "")
	r_inc_tcc, d_inc_tcc := tier2_stage5_source_validate(s0_stub, mes_stub, nyacc_stub, empty_dir)
	testing.expect_value(t, r_inc_tcc, Tier2_Stage5_Refusal.Missing_Required_File)
	testing.expect(t, d_inc_tcc != "")

	// Refusal 4: all stub files exist, but damaged hex0-seed refuses Stage 3 inside Stage 5.
	when ODIN_OS == .Linux && ODIN_ARCH == .amd64 {
		res_bad_seed := tier2_stage5_tcc_smoke_verify(s0_stub, mes_stub, nyacc_stub, tcc_stub)
		defer delete(res_bad_seed.detail)
		testing.expect_value(t, res_bad_seed.refusal, Tier2_Stage5_Refusal.Stage3_Bootstrap_Refused)
	}

	// Refusal 5: absent or missing-path environment variables must be refused.
	// Use dedicated test env names so parallel tests never race on shared variables.
	env_s0 := "MODUS_TIER2_STAGE5_TEST_S0"
	env_mes := "MODUS_TIER2_STAGE5_TEST_MES"
	env_nyacc := "MODUS_TIER2_STAGE5_TEST_NYACC"
	env_tcc := "MODUS_TIER2_STAGE5_TEST_TCC"
	_ = os.unset_env(env_s0)
	_ = os.unset_env(env_mes)
	_ = os.unset_env(env_nyacc)
	_ = os.unset_env(env_tcc)
	defer _ = os.unset_env(env_s0)
	defer _ = os.unset_env(env_mes)
	defer _ = os.unset_env(env_nyacc)
	defer _ = os.unset_env(env_tcc)

	_, env_empty_ref, _ := tier2_stage5_source_from_env(stage0_env = env_s0, mes_env = env_mes, nyacc_env = env_nyacc, tcc_env = env_tcc)
	testing.expect_value(t, env_empty_ref, Tier2_Stage5_Refusal.Empty_Source_Path)

	_ = os.set_env(env_s0, s0_stub)
	_ = os.set_env(env_mes, mes_stub)
	_ = os.set_env(env_nyacc, nyacc_stub)
	_ = os.set_env(env_tcc, missing_dir)
	_, env_bad_ref, _ := tier2_stage5_source_from_env(stage0_env = env_s0, mes_env = env_mes, nyacc_env = env_nyacc, tcc_env = env_tcc)
	testing.expect_value(t, env_bad_ref, Tier2_Stage5_Refusal.Missing_Source_Directory)

	// Refusal 6: tier2_stage5_guest_recipe_make refuses empty buffers or zero hashes.
	kernel := []u8{'k', 'e', 'r', 'n', 'e', 'l', '-', 's', '5'}
	archive := []u8{'0', '7', '0', '7', '0', '1', 'c', 'p', 'i', 'o'}
	m2_tree := blake3.hash(transmute([]u8)string("stage3_m2_planet_tree"))
	mes_out_tree := blake3.hash(transmute([]u8)string("stage4_mes_output_tree"))
	mes_src_tree := blake3.hash(transmute([]u8)string("mes_0_28_tree"))
	nyacc_tree := blake3.hash(transmute([]u8)string("nyacc_1_00_2_lb1_tree"))
	tcc_tree := blake3.hash(transmute([]u8)string("tcc_0_9_26_1147_tree"))

	_, ok_no_k := tier2_stage5_guest_recipe_make(nil, archive, m2_tree, mes_out_tree, mes_src_tree, nyacc_tree, tcc_tree)
	testing.expect(t, !ok_no_k, "empty kernel must be refused")
	_, ok_no_a := tier2_stage5_guest_recipe_make(kernel, nil, m2_tree, mes_out_tree, mes_src_tree, nyacc_tree, tcc_tree)
	testing.expect(t, !ok_no_a, "empty archive must be refused")
	_, ok_zero_m2 := tier2_stage5_guest_recipe_make(kernel, archive, {}, mes_out_tree, mes_src_tree, nyacc_tree, tcc_tree)
	testing.expect(t, !ok_zero_m2, "zero Stage 3 m2_planet output hash must be refused")
	_, ok_zero_mes_out := tier2_stage5_guest_recipe_make(kernel, archive, m2_tree, {}, mes_src_tree, nyacc_tree, tcc_tree)
	testing.expect(t, !ok_zero_mes_out, "zero Stage 4 mes output hash must be refused")
	_, ok_zero_mes_src := tier2_stage5_guest_recipe_make(kernel, archive, m2_tree, mes_out_tree, {}, nyacc_tree, tcc_tree)
	testing.expect(t, !ok_zero_mes_src, "zero mes source tree hash must be refused")
	_, ok_zero_nyacc := tier2_stage5_guest_recipe_make(kernel, archive, m2_tree, mes_out_tree, mes_src_tree, {}, tcc_tree)
	testing.expect(t, !ok_zero_nyacc, "zero nyacc source tree hash must be refused")
	_, ok_zero_tcc := tier2_stage5_guest_recipe_make(kernel, archive, m2_tree, mes_out_tree, mes_src_tree, nyacc_tree, {})
	testing.expect(t, !ok_zero_tcc, "zero tcc source tree hash must be refused")

	// Success case last: deterministic Stage 5 guest_builder recipe packaging.
	rec1, ok1 := tier2_stage5_guest_recipe_make(kernel, archive, m2_tree, mes_out_tree, mes_src_tree, nyacc_tree, tcc_tree)
	rec2, ok2 := tier2_stage5_guest_recipe_make(kernel, archive, m2_tree, mes_out_tree, mes_src_tree, nyacc_tree, tcc_tree)
	if !testing.expect(t, ok1 && ok2, "Stage 5 guest_builder recipe must validate deterministically") {
		return
	}
	testing.expect_value(t, rec1.recipe_hash, rec2.recipe_hash)
	testing.expect(t, slice.equal(rec1.recipe_object, rec2.recipe_object), "Stage 5 recipe object encoding must be deterministic")

	decoded_spec := new(pr.Recipe_Spec, context.temp_allocator)
	decoded_hash, dec_ref := pr.recipe_object_decode(rec1.recipe_object, decoded_spec)
	testing.expect_value(t, dec_ref, pr.Recipe_Refusal.None)
	testing.expect_value(t, decoded_hash, rec1.recipe_hash)
	testing.expect_value(t, decoded_spec.source_date_unix, u64(0))
	testing.expect_value(t, decoded_spec.input_count, u32(5))
	testing.expect_value(t, string(decoded_spec.inputs[0].name_bytes[:decoded_spec.inputs[0].name_length]), "m2_planet")
	testing.expect_value(t, decoded_spec.inputs[0].hash, m2_tree)
	testing.expect_value(t, string(decoded_spec.inputs[1].name_bytes[:decoded_spec.inputs[1].name_length]), "mes")
	testing.expect_value(t, decoded_spec.inputs[1].hash, mes_out_tree)
	testing.expect_value(t, string(decoded_spec.inputs[2].name_bytes[:decoded_spec.inputs[2].name_length]), "mes_source")
	testing.expect_value(t, decoded_spec.inputs[2].hash, mes_src_tree)
	testing.expect_value(t, string(decoded_spec.inputs[3].name_bytes[:decoded_spec.inputs[3].name_length]), "nyacc_source")
	testing.expect_value(t, decoded_spec.inputs[3].hash, nyacc_tree)
	testing.expect_value(t, string(decoded_spec.inputs[4].name_bytes[:decoded_spec.inputs[4].name_length]), "tcc_source")
	testing.expect_value(t, decoded_spec.inputs[4].hash, tcc_tree)

	decoded_guest, gb_ref := gb.decode_build_spec(decoded_spec.arguments[:decoded_spec.arguments_length])
	testing.expect_value(t, gb_ref, gb.Guest_Builder_Refusal.None)
	testing.expect(t, !decoded_guest.allow_network)
	testing.expect(t, !decoded_guest.allow_real_clock)
	testing.expect(t, !decoded_guest.allow_writable_inputs)
	testing.expect_value(t, decoded_guest.frozen_epoch_seconds, u64(0))
	testing.expect_value(t, decoded_guest.input_count, u32(0))
	testing.expect_value(t, string(decoded_guest.command[:decoded_guest.command_length]), TIER2_STAGE5_TCC_COMMAND)
}

// End-to-end Linux x86-64 verification of Tier 2 Stage 5 using unpatched
// upstream stage0-posix 1.9.1, mes-0.28, nyacc-1.00.2-lb1, and
// tcc-0.9.26-1147-gee75a10c with zero host C compilers and zero host PATH:
//   - Default mode (toolUnitTests on 4-vCPU CI): runs tier2_stage5_tcc_smoke_verify
//     (Stage 3 + Stage 4 mes-m2 + x86-mes crt1.o/libmescc.a + deterministic
//     mescc --arch=x86 -m 32 compilation of unpatched TinyCC i386-link.c twice).
//   - Full mode (MODUS_TIER2_STAGE5_FULL=1): runs tier2_stage5_tcc_verify
//     (full tcc-mes build, libc rebuild, tcc-boot0..6 byte-for-byte fixed point,
//     deterministic C99 probe execution, and tcc-x86_64 ELF64 object emission).
@(test)
tier2_stage5_tcc_end_to_end_linux_amd64 :: proc(t: ^testing.T) {
	when ODIN_OS == .Linux && ODIN_ARCH == .amd64 {
		sources, env_ref, env_detail := tier2_stage5_source_from_env()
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

		full_flag := os.get_env(TIER2_STAGE5_FULL_ENV, context.temp_allocator)
		if full_flag == "1" {
			res := tier2_stage5_tcc_verify(sources.stage0_posix_dir, sources.mes_dir, sources.nyacc_dir, sources.tcc_dir)
			defer delete(res.detail)
			defer delete(res.tcc_mes_sha256)
			defer delete(res.tcc_mes_version_stdout)
			defer delete(res.tcc_boot_sha256)
			defer delete(res.probe_stdout)

			if !testing.expectf(t, res.refusal == .None, "Stage 5 full tcc verify refused (%v): %s", res.refusal, res.detail) {
				return
			}
			testing.expect_value(t, res.tcc_mes_bytes, TIER2_TCC_MES_BYTES)
			testing.expect_value(t, res.tcc_mes_sha256, TIER2_TCC_MES_SHA256)
			testing.expect(t, strings.has_prefix(res.tcc_mes_version_stdout, TIER2_TCC_VERSION_PREFIX), "tcc-mes -version must identify TinyCC 0.9.26")
			testing.expect_value(t, res.tcc_boot_bytes, TIER2_TCC_BOOT_BYTES)
			testing.expect_value(t, res.tcc_boot_sha256, TIER2_TCC_BOOT_SHA256)
			testing.expect_value(t, res.tcc_boot5_hash, res.tcc_boot6_hash)
			testing.expect(t, res.probe_elf_bytes > 0, "tcc-boot5 compiled C99 probe ELF must be non-empty")
			testing.expect_value(t, res.probe_elf_run1_hash, res.probe_elf_run2_hash)
			testing.expect_value(t, res.probe_exit_code, TIER2_STAGE5_PROBE_EXPECTED_EXIT)
			testing.expect_value(t, res.probe_stdout, TIER2_STAGE5_PROBE_EXPECTED_STDOUT)
			testing.expect(t, res.x86_64_obj_bytes > 64, "tcc-x86_64 must emit valid ELF64 EM_X86_64 object")

			fmt.printfln(
				"tier2 stage5 tcc-0.9.26 FULL verified in %d ms (stage3=%d ms, mes=%d ms, libs=%d ms, tcc_mes=%d ms, self_host=%d ms, probe=%d ms): tcc-mes=%dB(sha256=%s blake3=%s) tcc-boot5==6=%dB(sha256=%s blake3=%s) probe=%dB(blake3=%s) exit=%d obj64=%dB(blake3=%s)",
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

		smoke := tier2_stage5_tcc_smoke_verify(sources.stage0_posix_dir, sources.mes_dir, sources.nyacc_dir, sources.tcc_dir)
		defer delete(smoke.detail)
		if !testing.expectf(t, smoke.refusal == .None, "Stage 5 smoke tcc verify refused (%v): %s", smoke.refusal, smoke.detail) {
			return
		}
		testing.expect(t, smoke.tcc_unit_bytes > 0, "compiled TinyCC i386-link.s must be non-empty")
		testing.expect_value(t, smoke.tcc_unit_run1_hash, smoke.tcc_unit_run2_hash)
		fmt.printfln(
			"tier2 stage5 tcc-0.9.26 smoke verified in %d ms (stage3=%d ms, mes=%d ms, mescc_tcc=%d ms): crt1=%s libmescc=%s i386-link.s=%dB(blake3=%s)",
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
