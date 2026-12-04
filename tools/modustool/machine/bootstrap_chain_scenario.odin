package machine

import "core:fmt"
import "core:net"
import "core:os"
import "core:strings"
import "modus:contract/blake3"
import "modus:contract/object_cache"
import "modus:cryptography/ed25519"
import "modustool:build"
import "modustool:cache_server"
import "modustool:foundation"

// The machine tests of the bootstrap chain and its Lex object cache
// (src/md/features/bootstrap.md):
//   1. Machine 1 (`bootstrap_chain`): packs `hex0`, `hex1`, `hex2`,
//      `module-amd64.hex2`, `M0.hex2`, and upstream stage0-posix texts into
//      the private store `bootstrap_chain`; runs `hex0 -> hex1 (fp) -> hex2 (fp)
//      -> M0 -> cc_amd64.hex2 -> cc_amd64` live through `recipes` stage-builder
//      call hosts with no grant and no clock, matches every host/upstream BLAKE3
//      hash, proves `.Cache_Only` substitution on all 6 native stages, and runs
//      the 10-stage realisation checker plus fault injection.
//   2. Machine 2 (Bootstrap Lexicon Builder): evaluates `src/bootstrap/lexicon.lex`
//      against `modus_source`, builds `chain_verify.c` via
//      `recipes.build_lexicon("build_only")`, runs its exports live, and publishes
//      the signed realisation and content-addressed closure over QUIC.
//   3. Machine 3 (Bootstrap Lexicon Consumer): boots on a separate fresh data
//      disk with no local build store and no publisher key, trusts the signer,
//      substitutes the module via `recipes.build_lexicon("cache_only")` and
//      `recipes.build_lexicon("prefer_cache")`, verifies `origin: remote_cache`,
//      and runs the substituted module live without rebuilding.

TEST_OUTPUT_BOOTSTRAP_CHAIN :: foundation.BUILD_FOLDER + "/test_output_bootstrap_chain.txt"
TEST_OUTPUT_BOOTSTRAP_CACHE_BUILDER :: foundation.BUILD_FOLDER + "/test_output_bootstrap_cache_builder.txt"
TEST_OUTPUT_BOOTSTRAP_CACHE_CONSUMER :: foundation.BUILD_FOLDER + "/test_output_bootstrap_cache_consumer.txt"
TEST_DISK_BOOTSTRAP_CHAIN :: foundation.BUILD_FOLDER + "/test_disk_bootstrap_chain.img"
BOOTSTRAP_CHAIN_WORK_FOLDER :: foundation.BUILD_FOLDER + "/bootstrap_chain_work"
BOOTSTRAP_CHAIN_WRONG :: "bootstrap_chain: WRONG"
BOOTSTRAP_LEXICON_DIR :: "src/bootstrap"

// Plan value: matches store_blocks for bootstrap_chain in start_grant_sets.odin.
BOOTSTRAP_CHAIN_STORE_BLOCKS :: 256
// Plan value: data disk store block limit for the `bootstrap` lexicon tree.
BOOTSTRAP_LEXICON_STORE_BLOCKS :: 2048

@(private = "file")
chain_hex :: proc(hash: blake3.Hash) -> string {
	b := strings.builder_make(context.temp_allocator)
	for value in hash {
		fmt.sbprintf(&b, "%02x", value)
	}
	return strings.to_string(b)
}

@(private = "file")
bootstrap_cache_ed25519_seed :: proc(base: u8) -> (seed: [32]u8) {
	for i in 0 ..< 32 {
		seed[i] = base + u8(i * 23 + 7)
	}
	return seed
}

Bootstrap_Cache_Bindings :: struct {
	cache_server_key:     string,
	cache_signer_key:     string,
	cache_publisher_seed: string,
	bootstrap_here:       string,
	bootstrap_recipe:     string,
}

Bootstrap_Cache_Fixture :: struct {
	work_dir:           string,
	builder_disk_path:  string,
	consumer_disk_path: string,
	cache_server_state: cache_server.Cache_Server,
	cache_server_open:  bool,
	cache_quic:         ^cache_server.Cache_Quic_Running,
	cache_endpoint:     net.Endpoint,
	bindings:           Bootstrap_Cache_Bindings,
}

@(rodata)
scenario_bootstrap_cache_builder := [?]Step {
	{kind = .Wait, text = "storage: ok, generation ", any_order = true},
	{kind = .Wait, text = "compositor: surface console", any_order = true},
	{kind = .Wait, text = "root: settings stopped: itself, done"},
	{kind = .Front, text = "console"},
	{kind = .Type, text = "connect(\"recipes\")"},
	{kind = .Wait, text = "[console]   module     recipes"},
	{kind = .Type, text = "recipes.configure_cache(\"{cache_server_key}\", \"{cache_signer_key}\")"},
	{kind = .Wait, text = "[console] 1"},
	{kind = .Type, text = "recipes.configure_publisher(\"{cache_publisher_seed}\")"},
	{kind = .Wait, text = "[console] {cache_signer_key}"},
	{kind = .Type, text = "tree = \"bootstrap\" |> recipes.ingest_tree"},
	{kind = .Type, text = "tree"},
	{kind = .Wait, text = "[console] {bootstrap_here}"},
	{kind = .Type, text = "pkg = \"bootstrap\" |> recipes.build_lexicon(\"build_only\")"},
	{kind = .Wait, text = "recipes: build completed with outcome "},
	{kind = .Type, text = "pkg"},
	{kind = .Wait, text = "[console]   outcome  built"},
	{kind = .Wait, text = "[console]   recipe   {bootstrap_recipe}"},
	{kind = .Type, text = "pkg.recipe |> recipes.provenance"},
	{kind = .Wait, text = "[console]   origin  local_build"},
	{kind = .Type, text = "mod = pkg.output |> recipes.deliver_module(\"module\", \"bootstrap_verify\")"},
	{kind = .Wait, text = "module_files: put bootstrap_verify: "},
	{kind = .Type, text = "f = buffer(16)"},
	{kind = .Type, text = "n = module_files.read(\"bootstrap_verify\", f)"},
	{kind = .Type, text = "bv = isolate_memory(\"bootstrap_verify\", f, n)"},
	{kind = .Wait, text = "[bootstrap_verify] host: ready, 2 exports", any_order = true},
	{kind = .Wait, text = "console: bootstrap_verify is a module from memory: "},
	{kind = .Type, text = "bv.stage_count(0)"},
	{kind = .Wait, text = "[console] 4"},
	{kind = .Type, text = "bv.stage_count(1)"},
	{kind = .Wait, text = "[console] 7"},
	{kind = .Type, text = "bv.hex0_pair(52, 68)"},
	{kind = .Wait, text = "[console] 77"},
	{kind = .Type, text = "bv.hex0_pair(71, 48)"},
	{kind = .Wait, text = "[console] -1"},
	{kind = .Type, text = "unload(bv)"},
	{kind = .Wait, text = "[console]   module    bootstrap_verify"},
	{kind = .Type, text = "release(f)"},
	{kind = .Type, text = "pub = recipes.publish(pkg.recipe)"},
	{kind = .Wait, text = "recipes: published recipe {bootstrap_recipe}"},
	{kind = .Type, text = "pub"},
	{kind = .Wait, text = "[console]   bytes_uploaded"},
	{kind = .Type, text = "shutdown()"},
	{kind = .Wait, text = "kernel: the machine stops with code 0"},
}

@(rodata)
scenario_bootstrap_cache_consumer := [?]Step {
	{kind = .Wait, text = "storage: ok, generation ", any_order = true},
	{kind = .Wait, text = "compositor: surface console", any_order = true},
	{kind = .Wait, text = "root: settings stopped: itself, done"},
	{kind = .Front, text = "console"},
	{kind = .Type, text = "connect(\"recipes\")"},
	{kind = .Wait, text = "[console]   module     recipes"},
	{kind = .Type, text = "recipes.configure_cache(\"{cache_server_key}\", \"{cache_signer_key}\")"},
	{kind = .Wait, text = "[console] 1"},
	{kind = .Type, text = "pkg = \"bootstrap\" |> recipes.build_lexicon(\"cache_only\")"},
	{kind = .Wait, text = "recipes: build completed with outcome "},
	{kind = .Type, text = "pkg"},
	{kind = .Wait, text = "[console]   outcome  cached"},
	{kind = .Wait, text = "[console]   recipe   {bootstrap_recipe}"},
	{kind = .Type, text = "pkg.recipe |> recipes.provenance"},
	{kind = .Wait, text = "[console]   origin  remote_cache"},
	{kind = .Wait, text = "[console]   signer  {cache_signer_key}"},
	{kind = .Type, text = "mod = pkg.output |> recipes.deliver_module(\"module\", \"bootstrap_verify\")"},
	{kind = .Wait, text = "module_files: put bootstrap_verify: "},
	{kind = .Type, text = "f = buffer(16)"},
	{kind = .Type, text = "n = module_files.read(\"bootstrap_verify\", f)"},
	{kind = .Type, text = "bv = isolate_memory(\"bootstrap_verify\", f, n)"},
	{kind = .Wait, text = "[bootstrap_verify] host: ready, 2 exports", any_order = true},
	{kind = .Wait, text = "console: bootstrap_verify is a module from memory: "},
	{kind = .Type, text = "bv.stage_count(1)"},
	{kind = .Wait, text = "[console] 7"},
	{kind = .Type, text = "bv.hex0_pair(70, 102)"},
	{kind = .Wait, text = "[console] 255"},
	{kind = .Type, text = "unload(bv)"},
	{kind = .Wait, text = "[console]   module    bootstrap_verify"},
	{kind = .Type, text = "release(f)"},
	{kind = .Type, text = "pkg2 = \"bootstrap\" |> recipes.build_lexicon(\"prefer_cache\")"},
	{kind = .Wait, text = "recipes: build completed with outcome "},
	{kind = .Type, text = "pkg2"},
	{kind = .Wait, text = "[console]   outcome  cached"},
	{kind = .Wait, text = "[console]   recipe   {bootstrap_recipe}"},
	{kind = .Type, text = "shutdown()"},
	{kind = .Wait, text = "kernel: the machine stops with code 0"},
}

@(private = "file")
bootstrap_cache_expand_text :: proc(text: string, bindings: Bootstrap_Cache_Bindings, allocator := context.allocator) -> (expanded: string, ok: bool) {
	if !strings.contains_rune(text, '{') {
		return strings.clone(text, allocator), true
	}
	pairs := [?][2]string{
		{"{cache_server_key}", bindings.cache_server_key},
		{"{cache_signer_key}", bindings.cache_signer_key},
		{"{cache_publisher_seed}", bindings.cache_publisher_seed},
		{"{bootstrap_here}", bindings.bootstrap_here},
		{"{bootstrap_recipe}", bindings.bootstrap_recipe},
	}
	current := strings.clone(text, context.temp_allocator)
	for pair in pairs {
		if strings.contains(current, pair[0]) {
			if len(pair[1]) == 0 {
				return "", false
			}
			current, _ = strings.replace_all(current, pair[0], pair[1], context.temp_allocator)
		}
	}
	for pair in pairs {
		if strings.contains(current, pair[0]) {
			return "", false
		}
	}
	return strings.clone(current, allocator), true
}

// bootstrap_cache_expand_steps clones template and expands all bootstrap cache
// scenario placeholders. Refuses empty required bindings.
bootstrap_cache_expand_steps :: proc(template: []Step, bindings: Bootstrap_Cache_Bindings, allocator := context.allocator) -> (steps: []Step, ok: bool) {
	if len(template) == 0 {
		return nil, true
	}
	out := make([]Step, len(template), allocator)
	defer if !ok {
		bootstrap_cache_steps_free(out, allocator)
	}
	for step, index in template {
		copied := step
		copied.text = bootstrap_cache_expand_text(step.text, bindings, allocator) or_return
		copied.expected = bootstrap_cache_expand_text(step.expected, bindings, allocator) or_return
		copied.fails_on = bootstrap_cache_expand_text(step.fails_on, bindings, allocator) or_return
		out[index] = copied
	}
	return out, true
}

bootstrap_cache_steps_free :: proc(steps: []Step, allocator := context.allocator) {
	for step in steps {
		delete(step.text, allocator)
		delete(step.expected, allocator)
		delete(step.fails_on, allocator)
	}
	delete(steps, allocator)
}

bootstrap_cache_prepare :: proc() -> (fixture: ^Bootstrap_Cache_Fixture, ok: bool) {
	work_dir := fmt.aprintf("%s/bootstrap_cache_%d", foundation.BUILD_FOLDER, os.get_pid())
	if !foundation.reset_folder(work_dir) {
		delete(work_dir)
		return nil, false
	}
	fixture = new(Bootstrap_Cache_Fixture)
	fixture.work_dir = work_dir
	defer if !ok {
		bootstrap_cache_teardown(fixture)
		fixture = nil
	}

	objs, trees, _ := tutorial_read_lexicon_tree(BOOTSTRAP_LEXICON_DIR) or_return
	defer tutorial_free_lexicon_tree(objs, trees)
	lexicon_lex, pins_lex := tutorial_objects_on_this_source(objs) or_return
	bootstrap_here := tutorial_tree_hash_of(objs, trees) or_return
	bootstrap_recipe := tutorial_evaluate_lexicon_recipe(lexicon_lex, pins_lex, bootstrap_here) or_return

	stores := [?]build.Data_Disk_Store{
		{name = "bootstrap", limit = BOOTSTRAP_LEXICON_STORE_BLOCKS, objects = objs, trees = trees},
	}
	fixture.builder_disk_path = fmt.aprintf("%s/bootstrap_builder_disk.img", work_dir)
	if !build.data_disk_write_stores(fixture.builder_disk_path, stores[:], build.DATA_DISK_SIZE) {
		fmt.eprintln("modustool: bootstrap_cache: cannot write builder data disk")
		return nil, false
	}
	fixture.consumer_disk_path = fmt.aprintf("%s/bootstrap_consumer_disk.img", work_dir)
	if !build.data_disk_write_stores(fixture.consumer_disk_path, stores[:], build.DATA_DISK_SIZE) {
		fmt.eprintln("modustool: bootstrap_cache: cannot write consumer data disk")
		return nil, false
	}

	publisher_seed := bootstrap_cache_ed25519_seed(0x51)
	quic_seed := bootstrap_cache_ed25519_seed(0x73)
	publisher_priv: ed25519.Private_Key
	defer ed25519.private_key_clear(&publisher_priv)
	if !ed25519.private_key_set_bytes(&publisher_priv, publisher_seed[:]) {
		return nil, false
	}
	publisher_pub: [object_cache.PUBLIC_KEY_SIZE]u8
	ed25519.private_key_public_bytes(&publisher_priv, publisher_pub[:])

	cache_dir := foundation.join(work_dir, "/cache")
	server, opened := cache_server.cache_server_open(cache_dir, [][32]u8{publisher_pub})
	if !opened {
		fmt.eprintln("modustool: bootstrap_cache: cannot open local cache server")
		return nil, false
	}
	fixture.cache_server_state = server
	fixture.cache_server_open = true

	running, quic_err := cache_server.cache_quic_start(&fixture.cache_server_state, net.Endpoint{address = net.IP4_Loopback, port = 0}, quic_seed)
	if quic_err != "" || running == nil {
		fmt.eprintfln("modustool: bootstrap_cache: cannot start local QUIC cache: %s", quic_err)
		return nil, false
	}
	fixture.cache_quic = running
	fixture.cache_endpoint = running.bound_endpoint

	fixture.bindings = {
		cache_server_key     = tutorial_hex_of(running.public_key),
		cache_signer_key     = tutorial_hex_of(publisher_pub),
		cache_publisher_seed = tutorial_hex_of(publisher_seed),
		bootstrap_here       = tutorial_hex_of(bootstrap_here),
		bootstrap_recipe     = tutorial_hex_of(bootstrap_recipe),
	}
	return fixture, true
}

bootstrap_cache_teardown :: proc(fixture: ^Bootstrap_Cache_Fixture) {
	if fixture == nil {
		return
	}
	if fixture.cache_quic != nil {
		cache_server.cache_quic_stop(fixture.cache_quic)
		fixture.cache_quic = nil
	}
	if fixture.cache_server_open {
		cache_server.cache_server_destroy(&fixture.cache_server_state)
		fixture.cache_server_open = false
	}
	delete(fixture.bindings.cache_server_key)
	delete(fixture.bindings.cache_signer_key)
	delete(fixture.bindings.cache_publisher_seed)
	delete(fixture.bindings.bootstrap_here)
	delete(fixture.bindings.bootstrap_recipe)
	delete(fixture.builder_disk_path)
	delete(fixture.consumer_disk_path)
	if fixture.work_dir != "" {
		_ = os.remove_all(fixture.work_dir)
		delete(fixture.work_dir)
	}
	free(fixture)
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
	module_header := foundation.read_file(build.BOOTSTRAP_MODULE_HEADER_HEX2) or_return
	m0_source := foundation.read_file(build.BOOTSTRAP_M0_SOURCE) or_return
	hex1_mod := build.bootstrap_stage_build(seed.file, hex1_source, allocator = context.temp_allocator) or_return
	hex2_mod := build.bootstrap_stage_build(hex1_mod, hex2_source, allocator = context.temp_allocator) or_return
	m0_mod := build.bootstrap_stage_build(hex2_mod, build.bootstrap_join_sources({module_header, m0_source}), allocator = context.temp_allocator) or_return
	hex1_text := foundation.read_file(foundation.join(source_folder, "/AMD64/hex1_AMD64.hex0")) or_return
	hex1 := build.upstream_hex0_run(source_folder, "hex1_AMD64.hex0", BOOTSTRAP_CHAIN_WORK_FOLDER, context.temp_allocator) or_return
	elf_header := foundation.read_file(foundation.join(source_folder, "/AMD64/ELF-amd64.hex2")) or_return
	m0_text := foundation.read_file(foundation.join(source_folder, "/AMD64/M0_AMD64.hex2")) or_return
	m0 := build.upstream_hex2_run(source_folder, "M0_AMD64.hex2", BOOTSTRAP_CHAIN_WORK_FOLDER, context.temp_allocator) or_return
	cc_m1_text := foundation.read_file(foundation.join(source_folder, "/AMD64/cc_amd64.M1")) or_return
	cc_hex2 := build.upstream_m0_run(source_folder, "cc_amd64.M1", BOOTSTRAP_CHAIN_WORK_FOLDER, context.temp_allocator) or_return
	cc_elf := build.upstream_hex2_run_bytes(source_folder, "cc_amd64", cc_hex2, BOOTSTRAP_CHAIN_WORK_FOLDER, context.temp_allocator) or_return
	bad_label := ":ok %missing \n"

	objects := [?]build.Module_File {
		{name = "hex0.hex0", bytes = seed.source},
		{name = "hex1.hex0", bytes = hex1_source},
		{name = "hex2.hex1", bytes = hex2_source},
		{name = "module-amd64.hex2", bytes = module_header},
		{name = "M0.hex2", bytes = m0_source},
		{name = "ELF-amd64.hex2", bytes = elf_header},
		{name = "M0_AMD64.hex2", bytes = m0_text},
		{name = "hex1_AMD64.hex0", bytes = hex1_text},
		{name = "cc_amd64.M1", bytes = cc_m1_text},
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
		{kind = .Wait, text = fmt.tprintf("bootstrap_chain: hex2 gives M0: %d bytes, hash %s", len(m0_mod), chain_hex(blake3.hash(m0_mod))), fails_on = BOOTSTRAP_CHAIN_WRONG},
		{kind = .Wait, text = fmt.tprintf("bootstrap_chain: M0 gives cc_amd64.hex2 of stage0-posix: %d bytes, hash %s", len(cc_hex2), chain_hex(blake3.hash(cc_hex2))), fails_on = BOOTSTRAP_CHAIN_WRONG},
		{kind = .Wait, text = fmt.tprintf("bootstrap_chain: hex2 gives cc_amd64 of stage0-posix: %d bytes, hash %s", len(cc_elf), chain_hex(blake3.hash(cc_elf))), fails_on = BOOTSTRAP_CHAIN_WRONG},
		{kind = .Wait, text = "bootstrap_chain: substituted 6 stages from cache without rebuilding", fails_on = BOOTSTRAP_CHAIN_WRONG},
		{kind = .Wait, text = "bootstrap_chain: the recipe of a hex2 text with an undefined label was refused as asked: the refusal 17", fails_on = BOOTSTRAP_CHAIN_WRONG},
		{kind = .Wait, text = "bootstrap_chain: checked 10 stages from their realisations", fails_on = BOOTSTRAP_CHAIN_WRONG},
		{kind = .Wait, text = "bootstrap_chain: caught missing realisation (3) and one-byte mismatch at offset 10", fails_on = BOOTSTRAP_CHAIN_WRONG},
		{kind = .Wait, text = "bootstrap_chain: each stage gave the bytes of the host", fails_on = BOOTSTRAP_CHAIN_WRONG},
		{kind = .Wait, text = "root: bootstrap_chain stopped: itself, done", fails_on = BOOTSTRAP_CHAIN_WRONG},
		{kind = .Front, text = "console"},
		{kind = .Type, text = "shutdown()"},
		{kind = .Wait, text = "kernel: the machine stops with code 0"},
	}
	machine_test(part, steps[:], {
		volume      = build.BOOT_VOLUME_PLAN_AND_AUDIT,
		output      = TEST_OUTPUT_BOOTSTRAP_CHAIN,
		exit_status = build.MACHINE_STOP_OK,
		data_disk   = TEST_DISK_BOOTSTRAP_CHAIN,
	}) or_return

	// Machine 2 & Machine 3: live Lex evaluation + QUIC object cache publish
	// and cache-only substitution for `src/bootstrap/lexicon.lex`.
	fixture, prepared := bootstrap_cache_prepare()
	if !prepared {
		return false
	}
	defer bootstrap_cache_teardown(fixture)

	builder_steps, builder_ok := bootstrap_cache_expand_steps(scenario_bootstrap_cache_builder[:], fixture.bindings)
	if !builder_ok {
		fmt.eprintln("modustool: bootstrap_cache: cannot expand builder scenario placeholders")
		return false
	}
	defer bootstrap_cache_steps_free(builder_steps)

	consumer_steps, consumer_ok := bootstrap_cache_expand_steps(scenario_bootstrap_cache_consumer[:], fixture.bindings)
	if !consumer_ok {
		fmt.eprintln("modustool: bootstrap_cache: cannot expand consumer scenario placeholders")
		return false
	}
	defer bootstrap_cache_steps_free(consumer_steps)

	machine_test(part, builder_steps, {
		volume         = build.BOOT_VOLUME_PLAN_AND_AUDIT,
		output         = TEST_OUTPUT_BOOTSTRAP_CACHE_BUILDER,
		exit_status    = build.MACHINE_STOP_OK,
		data_disk      = fixture.builder_disk_path,
		cache_endpoint = fixture.cache_endpoint,
	}) or_return

	return machine_test(part, consumer_steps, {
		volume         = build.BOOT_VOLUME_PLAN_AND_AUDIT,
		output         = TEST_OUTPUT_BOOTSTRAP_CACHE_CONSUMER,
		exit_status    = build.MACHINE_STOP_OK,
		data_disk      = fixture.consumer_disk_path,
		cache_endpoint = fixture.cache_endpoint,
	})
}

@(init)
bootstrap_chain_test_part_register :: proc "contextless" () {
	test_part_scenario_register("bootstrap_chain", bootstrap_chain_tests_run)
}
