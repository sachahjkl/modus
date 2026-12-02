package machine

import "core:fmt"
import "core:os"
import "core:strings"
import "modus:contract/blake3"
import "modustool:build"
import "modustool:foundation"

// The machine of the bootstrap chain (src/md/features/bootstrap.md, "The
// stage form"): the host reads the seed from its source, runs the upstream
// hex0-seed of stage0-posix on the text of hex1, and packs the texts into the
// private store of bootstrap_chain. On modus, bootstrap_chain runs each
// stage through a recipe of the stage builder, and the scenario waits for
// the hash of each output that the host computed.

TEST_OUTPUT_BOOTSTRAP_CHAIN :: foundation.BUILD_FOLDER + "/test_output_bootstrap_chain.txt"
TEST_DISK_BOOTSTRAP_CHAIN :: foundation.BUILD_FOLDER + "/test_disk_bootstrap_chain.img"
BOOTSTRAP_CHAIN_WORK_FOLDER :: foundation.BUILD_FOLDER + "/bootstrap_chain_work"
BOOTSTRAP_CHAIN_WRONG :: "bootstrap_chain: WRONG"

// Plan value: matches store_blocks for bootstrap_chain in start_grant_sets.odin.
BOOTSTRAP_CHAIN_STORE_BLOCKS :: 256

@(private = "file")
chain_hex :: proc(hash: blake3.Hash) -> string {
	b := strings.builder_make(context.temp_allocator)
	for value in hash {
		fmt.sbprintf(&b, "%02x", value)
	}
	return strings.to_string(b)
}

bootstrap_chain_tests_run :: proc(part: ^Test_Part_Run) -> bool {
	source_folder := os.get_env(build.STAGE0_POSIX_SOURCE_ENV, context.temp_allocator)
	if source_folder == "" {
		fmt.eprintfln("modustool: bootstrap_chain: %s is not set", build.STAGE0_POSIX_SOURCE_ENV)
		return false
	}
	seed := build.bootstrap_seed_read(context.temp_allocator) or_return
	foundation.reset_folder(BOOTSTRAP_CHAIN_WORK_FOLDER) or_return
	hex1_source := foundation.read_file(build.BOOTSTRAP_HEX1_SOURCE) or_return
	hex2_source := foundation.read_file(build.BOOTSTRAP_HEX2_SOURCE) or_return
	hex1_mod := build.bootstrap_stage_build(seed.file, hex1_source, allocator = context.temp_allocator) or_return
	hex2_mod := build.bootstrap_stage_build(hex1_mod, hex2_source, allocator = context.temp_allocator) or_return
	hex1_text := foundation.read_file(foundation.join(source_folder, "/AMD64/hex1_AMD64.hex0")) or_return
	hex1 := build.upstream_hex0_run(source_folder, "hex1_AMD64.hex0", BOOTSTRAP_CHAIN_WORK_FOLDER, context.temp_allocator) or_return
	elf_header := foundation.read_file(foundation.join(source_folder, "/AMD64/ELF-amd64.hex2")) or_return
	m0_text := foundation.read_file(foundation.join(source_folder, "/AMD64/M0_AMD64.hex2")) or_return
	m0 := build.upstream_hex2_run(source_folder, "M0_AMD64.hex2", BOOTSTRAP_CHAIN_WORK_FOLDER, context.temp_allocator) or_return
	bad_label := ":ok %missing \n"

	objects := [?]build.Module_File {
		{name = "hex0.hex0", bytes = seed.source},
		{name = "hex1.hex0", bytes = hex1_source},
		{name = "hex2.hex1", bytes = hex2_source},
		{name = "ELF-amd64.hex2", bytes = elf_header},
		{name = "M0_AMD64.hex2", bytes = m0_text},
		{name = "hex1_AMD64.hex0", bytes = hex1_text},
		{name = "bad_label.hex2", bytes = transmute([]u8)bad_label},
	}
	image, disk_ok := build.data_disk_encode({name = "bootstrap_chain", limit = BOOTSTRAP_CHAIN_STORE_BLOCKS, objects = objects[:]}, build.DATA_DISK_SIZE)
	if !disk_ok {
		return false
	}
	defer delete(image)
	if write_error := os.write_entire_file(TEST_DISK_BOOTSTRAP_CHAIN, image); write_error != nil {
		fmt.eprintfln("modustool: cannot write %s: %v", TEST_DISK_BOOTSTRAP_CHAIN, write_error)
		return false
	}

	steps := [?]Step {
		{kind = .Wait, text = fmt.tprintf("storage: ok, generation 2: 1 stores, %d objects", len(objects)), any_order = true},
		{kind = .Wait, text = "display: console" + WINDOW_TAKEN, any_order = true},
		{kind = .Front, text = "console"},
		{kind = .Type, text = "start(\"bootstrap_chain\")"},
		{kind = .Wait, text = "bootstrap_chain: the recipe of a text with no stage was refused as asked: the refusal 43", fails_on = BOOTSTRAP_CHAIN_WRONG},
		{kind = .Wait, text = "bootstrap_chain: the recipe of a stage that is no module was refused as asked: the refusal 43", fails_on = BOOTSTRAP_CHAIN_WRONG},
		{kind = .Wait, text = "bootstrap_chain: the recipe of a stage that gives a tree was refused as asked: the refusal 2", fails_on = BOOTSTRAP_CHAIN_WRONG},
		{kind = .Wait, text = "bootstrap_chain: the recipe of a text that no build gave was refused as asked: the refusal 33", fails_on = BOOTSTRAP_CHAIN_WRONG},
		{kind = .Wait, text = fmt.tprintf("bootstrap_chain: hex0 gives hex0: %d bytes, hash %s", len(seed.file), chain_hex(blake3.hash(seed.file))), fails_on = BOOTSTRAP_CHAIN_WRONG},
		{kind = .Wait, text = fmt.tprintf("bootstrap_chain: hex0 gives the hex1 of stage0-posix: %d bytes, hash %s", len(hex1), chain_hex(blake3.hash(hex1))), fails_on = BOOTSTRAP_CHAIN_WRONG},
		{kind = .Wait, text = fmt.tprintf("bootstrap_chain: hex0 gives hex1: %d bytes, hash %s", len(hex1_mod), chain_hex(blake3.hash(hex1_mod))), fails_on = BOOTSTRAP_CHAIN_WRONG},
		{kind = .Wait, text = fmt.tprintf("bootstrap_chain: hex1 gives hex2: %d bytes, hash %s", len(hex2_mod), chain_hex(blake3.hash(hex2_mod))), fails_on = BOOTSTRAP_CHAIN_WRONG},
		{kind = .Wait, text = fmt.tprintf("bootstrap_chain: hex2 gives the M0 of stage0-posix: %d bytes, hash %s", len(m0), chain_hex(blake3.hash(m0))), fails_on = BOOTSTRAP_CHAIN_WRONG},
		{kind = .Wait, text = "bootstrap_chain: the recipe of a hex2 text with an undefined label was refused as asked: the refusal 17", fails_on = BOOTSTRAP_CHAIN_WRONG},
		{kind = .Wait, text = "bootstrap_chain: checked 7 stages from their realisations", fails_on = BOOTSTRAP_CHAIN_WRONG},
		{kind = .Wait, text = "bootstrap_chain: caught missing realisation (3) and one-byte mismatch at offset 10", fails_on = BOOTSTRAP_CHAIN_WRONG},
		{kind = .Wait, text = "bootstrap_chain: each stage gave the bytes of the host", fails_on = BOOTSTRAP_CHAIN_WRONG},
		{kind = .Wait, text = "root: bootstrap_chain stopped: itself, done", fails_on = BOOTSTRAP_CHAIN_WRONG},
		{kind = .Front, text = "console"},
		{kind = .Type, text = "shutdown()"},
		{kind = .Wait, text = "kernel: the machine stops with code 0"},
	}
	return machine_test(part, steps[:], {
		volume      = build.BOOT_VOLUME_PLAN_AND_AUDIT,
		output      = TEST_OUTPUT_BOOTSTRAP_CHAIN,
		exit_status = build.MACHINE_STOP_OK,
		data_disk   = TEST_DISK_BOOTSTRAP_CHAIN,
	})
}

@(init)
bootstrap_chain_test_part_register :: proc "contextless" () {
	test_part_scenario_register("bootstrap_chain", bootstrap_chain_tests_run)
}
