// The machine test of the bootstrap chain (src/md/features/bootstrap.md,
// "The stage form"): each stage runs on modus through a recipe of the stage
// builder of the service recipes, in a call host with no grant and no
// clock, and each output is compared with the run on the host.
//
// 1. The refusals of the stage builder, each with no realisation kept: no
//    input stage, a stage that is no module, a Tree output, and a text that
//    no build gave.
// 2. The seed hex0, given its own source, gives its own bytes: the recipe
//    names the module of the boot image as its stage, and the output has the
//    hash of that module. A second build takes the realisation.
// 3. The seed, given the text of hex1 of stage0-posix, gives the bytes that
//    the upstream hex0-seed gives on the host.
//
// **Start**: the machine test part bootstrap starts it in the console. **What
// a reader sees**: no window; one line of the log for each output, then
// "bootstrap_chain: each stage gave the bytes of the host", or a line
// "bootstrap_chain: WRONG: ...". It stops itself with Done, or Failed.
package bootstrap_chain

import "modus:contract/blake3"
import "modus:contract/call_outcome"
import "modus:contract/errors"
import "modus:contract/isolated"
import module "modus:contract/module"
import "modus:contract/object_cache"
import pr "modus:contract/plans_recipes"
import "modus:contract/ring"
import "modus:contract/value_kinds"
import "modus:storage"
import "modus:system"

// The memory objects of the texts that it puts, one at a time: the largest
// text is under 1 MiB.
MODULE_BUDGET :: system.Stated_Budget{working_memory_pages = 512}

// Page tables for mapping the boot image plus the recipes call connection.
BOOT_IMAGE_AND_CONNECTION_PAGES :: 32
// Boot image page tables and recipes call connection mapped before exit.
MODULE_START_OBJECTS :: [?]system.Start_Object{BOOT_IMAGE_AND_CONNECTION_PAGES}

// Format property: the bytes that storage.read_range gives in one call fit
// the call region of 64 KiB with its argument record.
STORE_PIECE_BYTES :: 57_344

// The objects of the private store that the machine test writes.
SEED_SOURCE_OBJECT :: "hex0.hex0"
HEX1_SOURCE_OBJECT :: "hex1.hex0"
HEX2_SOURCE_OBJECT :: "hex2.hex1"
MODULE_HEADER_OBJECT :: "module-amd64.hex2"
M0_SOURCE_OBJECT :: "M0.hex2"
ELF_HEADER_OBJECT :: "ELF-amd64.hex2"
M0_TEXT_OBJECT :: "M0_AMD64.hex2"
HEX1_UPSTREAM_TEXT_OBJECT :: "hex1_AMD64.hex0"
CC_AMD64_M1_OBJECT :: "cc_amd64.M1"
BAD_LABEL_OBJECT :: "bad_label.hex2"

requests: ring.Ring
next_tag: u32 = 1
connection: system.Call_Connection
store_client: storage.Client
recipes_file: []u8
register_export: u32
build_export: u32
put_memory_export: u32
realisations_export: u32
cache_lookup_export: u32
read_output_export: u32
chain_actual_buffer: [65536]u8
chain_expected_buffer: [65536]u8

@(private = "file")
wrong :: proc "contextless" (text: string, value: u64) -> ! {
	system.log_fact(.Error, Wrong{value = value}, text)
	system.stop(.Failed)
}

// The row of the result of recipes.put_memory: the hash of the object.
Object_Reference :: struct {
	hash: value_kinds.Hash_Field,
}

// Input is one input of a recipe of the stage builder.
Input :: struct {
	name: string,
	kind: object_cache.Cache_Object_Kind,
	hash: blake3.Hash,
}

// register gives the recipe hash of a recipe of the stage builder.
@(private = "file")
register :: proc "contextless" (output_kind: object_cache.Cache_Object_Kind, inputs: []Input) -> blake3.Hash {
	head := pr.Recipe_Head {
		output_kind  = pr.Recipe_Object_Kind_Word(output_kind),
		builder_hash = value_kinds.Hash_Field(pr.stage_builder_hash()),
	}
	rows: [4]pr.Recipe_Input_Row
	if len(inputs) > len(rows) {
		wrong("a recipe of the test has too many inputs", u64(len(inputs)))
	}
	for input, index in inputs {
		rows[index] = {kind = pr.Recipe_Object_Kind_Word(input.kind), hash = value_kinds.Hash_Field(input.hash)}
		copy(rows[index].name[:], input.name)
	}
	arguments := [3]isolated.Argument {
		{record = ([^]u8)(&head)[:size_of(head)]},
		{table = {records = ([^]u8)(&rows[0])[:len(inputs) * size_of(pr.Recipe_Input_Row)], count = u64(len(inputs))}},
		{table = {}},
	}
	references: [1]pr.Recipe_Reference
	error: errors.Error_Record
	count, outcome := system.call_isolated(&connection, recipes_file, register_export, arguments[:], &error, false, ([^]u8)(&references[0])[:size_of(references)])
	if outcome != .Succeeded || count != 1 {
		wrong("recipes.register refused a recipe of the test; the error kind", u64(error.kind))
	}
	return blake3.Hash(references[0].recipe_hash)
}

// build builds a recipe in a mode, and gives its row, or its refusal: the
// value found of the error record of the service.
@(private = "file")
build :: proc "contextless" (recipe: blake3.Hash, mode: pr.Build_Mode) -> (row: pr.Recipe_Build_Row, refusal: pr.Recipe_Refusal) {
	reference := pr.Recipe_Reference{recipe_hash = value_kinds.Hash_Field(recipe)}
	arguments := [2]isolated.Argument{{record = ([^]u8)(&reference)[:size_of(reference)]}, {integer = u64(mode)}}
	rows: [1]pr.Recipe_Build_Row
	error: errors.Error_Record
	count, outcome := system.call_isolated(&connection, recipes_file, build_export, arguments[:], &error, false, ([^]u8)(&rows[0])[:size_of(rows)])
	if outcome == .Succeeded {
		if count != 1 {
			wrong("recipes.build gave no row; the count", u64(count))
		}
		return rows[0], .None
	}
	if system.connection_to_renew(outcome) {
		wrong("the call of recipes.build did not come back; the call outcome", u64(outcome))
	}
	found, known := pr.recipe_refusal_of_word(u64(error.found))
	if !known {
		wrong("recipes.build refused with a word that names no refusal", u64(error.found))
	}
	return {}, found
}

// realisation_count gives the count of the realisations of recipes.
@(private = "file")
realisation_count :: proc "contextless" () -> i64 {
	rows: [32]pr.Realisation_Row
	error: errors.Error_Record
	count, outcome := system.call_isolated(&connection, recipes_file, realisations_export, nil, &error, false, ([^]u8)(&rows[0])[:size_of(rows)])
	if outcome != .Succeeded {
		wrong("recipes.realisations did not answer; the call outcome", u64(outcome))
	}
	return count
}

@(private = "file")
refused_as_asked :: proc "contextless" (what: string, recipe: blake3.Hash, expected: pr.Recipe_Refusal) {
	before := realisation_count()
	_, refusal := build(recipe, .Build_Only)
	if refusal != expected {
		wrong("a recipe of the stage builder was not refused as the test asks; the refusal", u64(refusal))
	}
	if after := realisation_count(); after != before {
		wrong("a refused build left a realisation; the count", u64(after))
	}
	system.log_fact(.Info, Refused_As_Asked{refusal = u64(refusal)}, what)
}

// put reads an object of the private store into a new memory object, gives
// it to recipes.put_memory, and gives its hash: the hash that recipes
// computed, checked against the hash of the bytes that were read.
@(private = "file")
put :: proc "contextless" (name: string) -> (hash: blake3.Hash, size: u64) {
	error: errors.Error_Record
	object_size, size_status := storage.size(&store_client, storage.ROOT, name, &error)
	if size_status != .Ok || object_size <= 0 {
		wrong("an object of the private store is missing; the status", u64(size_status))
	}
	size = u64(object_size)
	pages := (size + system.PAGE_SIZE - 1) / system.PAGE_SIZE
	memory, create_status := system.memory_create(pages)
	if create_status != .Succeeded {
		wrong("no memory for an object; the outcome", u64(create_status))
	}
	defer system.close(memory)
	address, map_status := system.memory_map(memory, {.Write})
	if map_status != .Succeeded {
		wrong("the memory of an object does not map; the outcome", u64(map_status))
	}
	bytes := ([^]u8)(address)[:pages * system.PAGE_SIZE]
	defer system.memory_unmap(address)
	read := u64(0)
	for read < size {
		want := min(u64(STORE_PIECE_BYTES), size - read)
		piece, read_status := storage.read_range(&store_client, storage.ROOT, name, read, bytes[read:][:want], &error)
		if read_status != .Ok || len(piece) == 0 {
			wrong("a read of the private store failed; the status", u64(read_status))
		}
		read += u64(len(piece))
	}
	hash = blake3.hash(bytes[:size])
	arguments := [3]isolated.Argument{{integer = u64(object_cache.Cache_Object_Kind.Blob)}, {integer = u64(memory)}, {integer = size}}
	references: [1]Object_Reference
	count, outcome := system.call_isolated(&connection, recipes_file, put_memory_export, arguments[:], &error, false, ([^]u8)(&references[0])[:size_of(references)])
	if outcome != .Succeeded || count != 1 {
		wrong("recipes.put_memory refused an object; the error kind", u64(error.kind))
	}
	if blake3.Hash(references[0].hash) != hash {
		wrong("recipes.put_memory gave another hash than the bytes", 0)
	}
	return hash, size
}

// built builds a recipe that must give an output, and logs its size and its
// hash.
@(private = "file")
built :: proc "contextless" (what: string, recipe: blake3.Hash, mode: pr.Build_Mode, outcome: pr.Recipe_Build_Outcome) -> blake3.Hash {
	row, refusal := build(recipe, mode)
	if refusal != .None {
		wrong("a recipe of the stage builder was refused; the refusal", u64(refusal))
	}
	if row.outcome != pr.Recipe_Build_Outcome_Word(outcome) {
		wrong("a build had another outcome than the test asks; the outcome", u64(row.outcome))
	}
	return blake3.Hash(row.output_hash)
}

@(export, link_name = "entry")
entry :: proc "c" (ctx: ^system.Context) -> ! {
	opened_store, store_ok := storage.open(ctx)
	if !store_ok {
		wrong("no private store", 0)
	}
	store_client = opened_store
	opened, ring_status := system.ring_open(ctx.handles[system.GRANT_ROOT], receive_handles = true)
	if ring_status != .Succeeded {
		wrong("no root ring; the status", u64(ring_status))
	}
	requests = opened
	image_handle := ctx.handles[system.GRANT_IMAGE]
	address, map_status := system.memory_map(image_handle, {})
	if image_handle == 0 || map_status != .Succeeded {
		wrong("the boot image does not map; the status", u64(map_status))
	}
	image := ([^]u8)(address)[:ctx.values[system.GRANT_VALUE_IMAGE_SIZE]]
	seed_file := system.image_find(image, "hex0")
	if seed_file == nil {
		wrong("the boot image holds no seed hex0", 0)
	}
	seed_hash := blake3.hash(seed_file)

	connected: call_outcome.Call_Outcome
	connection, connected = system.service_connection(&requests, next_tag, "recipes")
	next_tag += 1
	if connected != .Succeeded {
		wrong("the root service gave no connection to recipes; the outcome word", u64(connected))
	}
	entry := system.image_entry_of(image, connection.module_hash)
	if entry == nil {
		wrong("recipes is no module of the boot image", 0)
	}
	recipes_file = image[entry.offset:][:entry.size]
	register_export = module.export_find(recipes_file, "register")
	build_export = module.export_find(recipes_file, "build")
	put_memory_export = module.export_find(recipes_file, "put_memory")
	realisations_export = module.export_find(recipes_file, "realisations")
	cache_lookup_export = module.export_find(recipes_file, "cache_lookup")
	read_output_export = module.export_find(recipes_file, "read_output")
	if register_export == 0 || build_export == 0 || put_memory_export == 0 || realisations_export == 0 || cache_lookup_export == 0 || read_output_export == 0 {
		wrong("recipes has no export register, build, put_memory, realisations, cache_lookup or read_output", 0)
	}
	system.ready()

	seed_source, _ := put(SEED_SOURCE_OBJECT)
	hex1_source, _ := put(HEX1_SOURCE_OBJECT)
	hex2_source, _ := put(HEX2_SOURCE_OBJECT)
	module_header, _ := put(MODULE_HEADER_OBJECT)
	m0_source, _ := put(M0_SOURCE_OBJECT)
	elf_header, _ := put(ELF_HEADER_OBJECT)
	m0_text, _ := put(M0_TEXT_OBJECT)
	hex1_upstream_text, _ := put(HEX1_UPSTREAM_TEXT_OBJECT)
	cc_amd64_m1, _ := put(CC_AMD64_M1_OBJECT)
	bad_label_text, _ := put(BAD_LABEL_OBJECT)

	// 1. The refusals, each before any build of its inputs.
	refused_as_asked("a text with no stage", register(.Blob, {{"source", .Blob, seed_source}}), .Not_A_Stage)
	refused_as_asked("a stage that is no module", register(.Blob, {{"source", .Blob, seed_source}, {pr.STAGE_INPUT_NAME, .Blob, hex1_upstream_text}}), .Not_A_Stage)
	refused_as_asked("a stage that gives a tree", register(.Tree, {{"source", .Blob, seed_source}, {pr.STAGE_INPUT_NAME, .Blob, seed_hash}}), .Bad_Output_Kind)
	never := "a text that no build gave"
	refused_as_asked("a text that no build gave", register(.Blob, {{"source", .Blob, blake3.hash(transmute([]u8)never)}, {pr.STAGE_INPUT_NAME, .Blob, seed_hash}}), .Input_Absent)

	// 2. The seed gives itself: the output is the module of the boot image.
	itself := register(.Blob, {{"source", .Blob, seed_source}, {pr.STAGE_INPUT_NAME, .Blob, seed_hash}})
	output := built("hex0 of its own source", itself, .Build_Only, .Built_Locally)
	if output != seed_hash {
		wrong("the seed did not give its own bytes on modus", 0)
	}
	system.log_fact(.Info, Stage_Output{size = output_size(output), hash = value_kinds.Hash_Field(output)}, "hex0 gives hex0")
	if again := built("hex0 again", itself, .Prefer_Cache, .From_Cache); again != output {
		wrong("the second build of the seed did not take its realisation", 0)
	}

	// 3. The seed reads the text of hex1 of stage0-posix as upstream does.
	hex1_upstream_recipe := register(.Blob, {{"source", .Blob, hex1_upstream_text}, {pr.STAGE_INPUT_NAME, .Blob, seed_hash}})
	hex1_upstream := built("hex1 of stage0-posix", hex1_upstream_recipe, .Build_Only, .Built_Locally)
	system.log_fact(.Info, Stage_Output{size = output_size(hex1_upstream), hash = value_kinds.Hash_Field(hex1_upstream)}, "hex0 gives the hex1 of stage0-posix")

	// 4. Native chain on modus: hex0 -> hex1 -> hex1 (fixed point) -> hex2 -> hex2 (fixed point).
	hex1_recipe := register(.Blob, {{"source", .Blob, hex1_source}, {pr.STAGE_INPUT_NAME, .Blob, seed_hash}})
	hex1_mod := built("hex0 builds hex1", hex1_recipe, .Build_Only, .Built_Locally)
	hex1_fp_recipe := register(.Blob, {{"source", .Blob, hex1_source}, {pr.STAGE_INPUT_NAME, .Blob, hex1_mod}})
	hex1_fp := built("hex1 fixed point", hex1_fp_recipe, .Build_Only, .Built_Locally)
	if hex1_fp != hex1_mod {
		wrong("hex1 did not reproduce itself on modus", 0)
	}
	system.log_fact(.Info, Stage_Output{size = output_size(hex1_mod), hash = value_kinds.Hash_Field(hex1_mod)}, "hex0 gives hex1")

	hex2_recipe := register(.Blob, {{"source", .Blob, hex2_source}, {pr.STAGE_INPUT_NAME, .Blob, hex1_mod}})
	hex2_mod := built("hex1 builds hex2", hex2_recipe, .Build_Only, .Built_Locally)
	hex2_fp_recipe := register(.Blob, {{"source", .Blob, hex2_source}, {pr.STAGE_INPUT_NAME, .Blob, hex2_mod}})
	hex2_fp := built("hex2 fixed point", hex2_fp_recipe, .Build_Only, .Built_Locally)
	if hex2_fp != hex2_mod {
		wrong("hex2 did not reproduce itself on modus", 0)
	}
	system.log_fact(.Info, Stage_Output{size = output_size(hex2_mod), hash = value_kinds.Hash_Field(hex2_mod)}, "hex1 gives hex2")

	// 5. Native hex2 joins two inputs in name order (00_elf + 01_m0) and gives upstream M0.
	m0_upstream_recipe := register(.Blob, {{"00_elf", .Blob, elf_header}, {"01_m0", .Blob, m0_text}, {pr.STAGE_INPUT_NAME, .Blob, hex2_mod}})
	m0_upstream := built("hex2 gives M0 of stage0-posix", m0_upstream_recipe, .Build_Only, .Built_Locally)
	system.log_fact(.Info, Stage_Output{size = output_size(m0_upstream), hash = value_kinds.Hash_Field(m0_upstream)}, "hex2 gives the M0 of stage0-posix")

	// 5b. Native M0 built by native hex2 from module-amd64.hex2 + M0.hex2, then
	// native M0 builds cc_amd64.hex2 from cc_amd64.M1, and native hex2 links
	// ELF-amd64.hex2 + cc_amd64.hex2 into upstream cc_amd64 byte-for-byte.
	m0_recipe := register(.Blob, {{"00_hdr", .Blob, module_header}, {"01_m0", .Blob, m0_source}, {pr.STAGE_INPUT_NAME, .Blob, hex2_mod}})
	m0_mod := built("hex2 builds M0", m0_recipe, .Build_Only, .Built_Locally)
	system.log_fact(.Info, Stage_Output{size = output_size(m0_mod), hash = value_kinds.Hash_Field(m0_mod)}, "hex2 gives M0")

	cc_hex2_recipe := register(.Blob, {{"source", .Blob, cc_amd64_m1}, {pr.STAGE_INPUT_NAME, .Blob, m0_mod}})
	cc_hex2 := built("M0 builds cc_amd64.hex2", cc_hex2_recipe, .Build_Only, .Built_Locally)
	system.log_fact(.Info, Stage_Output{size = output_size(cc_hex2), hash = value_kinds.Hash_Field(cc_hex2)}, "M0 gives cc_amd64.hex2 of stage0-posix")

	cc_elf_recipe := register(.Blob, {{"00_elf", .Blob, elf_header}, {"01_cc", .Blob, cc_hex2}, {pr.STAGE_INPUT_NAME, .Blob, hex2_mod}})
	cc_elf := built("hex2 builds cc_amd64", cc_elf_recipe, .Build_Only, .Built_Locally)
	system.log_fact(.Info, Stage_Output{size = output_size(cc_elf), hash = value_kinds.Hash_Field(cc_elf)}, "hex2 gives cc_amd64 of stage0-posix")

	// 5c. Verify cache-only substitution (From_Cache without rebuilding) on every native stage.
	cached_checks := [6]struct {
		recipe:   blake3.Hash,
		expected: blake3.Hash,
	}{
		{itself, seed_hash},
		{hex1_recipe, hex1_mod},
		{hex2_recipe, hex2_mod},
		{m0_recipe, m0_mod},
		{cc_hex2_recipe, cc_hex2},
		{cc_elf_recipe, cc_elf},
	}
	for item, idx in cached_checks {
		substituted := built("cache_only stage substitution", item.recipe, .Cache_Only, .From_Cache)
		if substituted != item.expected {
			wrong("cache_only stage substitution gave another hash than the build; stage", u64(idx))
		}
	}
	system.log_fact(.Info, Cache_Hits_Verified{stages = u64(len(cached_checks))})

	// 6. Native hex2 refuses an undefined label with an error record, leaving no realisation.
	refused_as_asked("a hex2 text with an undefined label", register(.Blob, {{"source", .Blob, bad_label_text}, {pr.STAGE_INPUT_NAME, .Blob, hex2_mod}}), .Builder_Failed)

	// 7. Check the whole native chain from its realisations in recipes, then
	// verify that a missing realisation and a one-byte mismatch both fail naming the stage.
	chain_stages := [?]pr.Bootstrap_Chain_Stage {
		{name = "hex0", recipe_hash = itself, kind = .Equals_Hash, expected_hash = seed_hash, expected_bytes = seed_file},
		{name = "hex1_upstream", recipe_hash = hex1_upstream_recipe, kind = .Present},
		{name = "hex1", recipe_hash = hex1_recipe, kind = .Present},
		{name = "hex1_fixed_point", recipe_hash = hex1_fp_recipe, kind = .Equals_Stage, target_index = 2},
		{name = "hex2", recipe_hash = hex2_recipe, kind = .Present},
		{name = "hex2_fixed_point", recipe_hash = hex2_fp_recipe, kind = .Equals_Stage, target_index = 4},
		{name = "m0_upstream", recipe_hash = m0_upstream_recipe, kind = .Present},
		{name = "m0", recipe_hash = m0_recipe, kind = .Present},
		{name = "cc_amd64_hex2", recipe_hash = cc_hex2_recipe, kind = .Present},
		{name = "cc_amd64_elf", recipe_hash = cc_elf_recipe, kind = .Present},
	}
	chain_reader := pr.Bootstrap_Chain_Reader{lookup_realisation = chain_lookup_realisation, read_output = chain_read_output}
	resolved_hashes: [len(chain_stages)]blake3.Hash
	chain_report := pr.bootstrap_chain_check(chain_stages[:], chain_reader, chain_actual_buffer[:], chain_expected_buffer[:], resolved_hashes[:])
	if chain_report.status != .Ok || chain_report.stages_checked != len(chain_stages) {
		wrong("bootstrap chain check from realisations failed; status", u64(chain_report.status))
	}
	system.log_fact(.Info, Chain_Checked{stages = u64(chain_report.stages_checked)})

	missing_recipe := blake3.hash(transmute([]u8)string("unbuilt bootstrap stage"))
	missing_stages := [1]pr.Bootstrap_Chain_Stage{{name = "unbuilt_stage", recipe_hash = missing_recipe, kind = .Present}}
	missing_resolved: [1]blake3.Hash
	missing_report := pr.bootstrap_chain_check(missing_stages[:], chain_reader, chain_actual_buffer[:], chain_expected_buffer[:], missing_resolved[:])
	if missing_report.status != .Missing_Realisation || missing_report.failed_stage_name != "unbuilt_stage" {
		wrong("bootstrap chain check did not catch missing realisation; status", u64(missing_report.status))
	}

	if len(seed_file) > len(chain_expected_buffer) || len(seed_file) <= 10 {
		wrong("seed size out of bounds for one-byte mismatch check", u64(len(seed_file)))
	}
	copy(chain_expected_buffer[:len(seed_file)], seed_file)
	chain_expected_buffer[10] ~= 0x01
	mutated_seed := chain_expected_buffer[:len(seed_file)]
	mutated_stages := [1]pr.Bootstrap_Chain_Stage{
		{name = "hex0", recipe_hash = itself, kind = .Equals_Hash, expected_hash = blake3.hash(mutated_seed), expected_bytes = mutated_seed},
	}
	mutated_resolved: [1]blake3.Hash
	mutated_report := pr.bootstrap_chain_check(mutated_stages[:], chain_reader, chain_actual_buffer[:], nil, mutated_resolved[:])
	if mutated_report.status != .Hash_Mismatch || mutated_report.failed_stage_name != "hex0" || mutated_report.first_different_byte != 10 {
		wrong("bootstrap chain check did not catch one-byte mismatch; status", u64(mutated_report.status))
	}
	system.log_fact(.Info, Chain_Faults_Caught{missing_status = u64(missing_report.status), mismatch_offset = u64(mutated_report.first_different_byte)})

	system.call_connection_end(&connection)
	storage.close(&store_client)
	system.log_fact(.Info, Done{})
	system.stop(.Done)
}

// output_size reads an output of recipes into a new memory object, checks
// that its bytes are its hash, and gives its size: the store of recipes
// holds the bytes that the realisation names.
@(private = "file")
output_size :: proc "contextless" (output: blake3.Hash) -> u64 {
	hex_digits := "0123456789abcdef"
	digits: [2 * blake3.HASH_SIZE]u8
	for value, index in output {
		digits[2 * index] = hex_digits[value >> 4]
		digits[2 * index + 1] = hex_digits[value & 0x0f]
	}
	pages := u64(1)
	for attempt in 0 ..< 2 {
		memory, create_status := system.memory_create(pages)
		if create_status != .Succeeded {
			wrong("no memory for an output; the outcome", u64(create_status))
		}
		defer system.close(memory)
		// The empty entry name: the output is a blob.
		arguments := [3]isolated.Argument{{table = {records = digits[:], count = len(digits)}}, {text = nil}, {integer = u64(memory)}}
		error: errors.Error_Record
		size, outcome := system.call_isolated(&connection, recipes_file, read_output_export, arguments[:], &error)
		if outcome == .Succeeded {
			address, map_status := system.memory_map(memory, {})
			if map_status != .Succeeded || u64(size) > pages * system.PAGE_SIZE {
				wrong("the memory of an output does not map; the outcome", u64(map_status))
			}
			defer system.memory_unmap(address)
			if blake3.hash(([^]u8)(address)[:size]) != output {
				wrong("the output that recipes keeps is not its hash", 0)
			}
			return u64(size)
		}
		if attempt == 1 || error.kind != i64(errors.Kind.Too_Small) || error.limit <= 0 {
			wrong("recipes.read_output refused an output; the error kind", u64(error.kind))
		}
		pages = (u64(error.limit) + system.PAGE_SIZE - 1) / system.PAGE_SIZE
	}
	wrong("recipes.read_output refused an output twice", 0)
}

@(private = "file")
chain_lookup_realisation :: proc "contextless" (_: rawptr, recipe_hash: blake3.Hash) -> (output_hash: blake3.Hash, found: bool) {
	reference := pr.Recipe_Reference{recipe_hash = value_kinds.Hash_Field(recipe_hash)}
	arguments := [1]isolated.Argument{{record = ([^]u8)(&reference)[:size_of(reference)]}}
	rows: [1]pr.Realisation_Row
	error: errors.Error_Record
	count, outcome := system.call_isolated(&connection, recipes_file, cache_lookup_export, arguments[:], &error, false, ([^]u8)(&rows[0])[:size_of(rows)])
	if outcome != .Succeeded || count != 1 {
		return {}, false
	}
	return blake3.Hash(rows[0].output_hash), true
}

@(private = "file")
chain_read_output :: proc "contextless" (_: rawptr, output_hash: blake3.Hash, buffer: []u8) -> (bytes: []u8, ok: bool) {
	hex_digits := "0123456789abcdef"
	digits: [2 * blake3.HASH_SIZE]u8
	for value, index in output_hash {
		digits[2 * index] = hex_digits[value >> 4]
		digits[2 * index + 1] = hex_digits[value & 0x0f]
	}
	pages := u64(1)
	for attempt in 0 ..< 2 {
		memory, create_status := system.memory_create(pages)
		if create_status != .Succeeded {
			return nil, false
		}
		defer system.close(memory)
		arguments := [3]isolated.Argument{{table = {records = digits[:], count = len(digits)}}, {text = nil}, {integer = u64(memory)}}
		error: errors.Error_Record
		size, outcome := system.call_isolated(&connection, recipes_file, read_output_export, arguments[:], &error)
		if outcome == .Succeeded {
			if size <= 0 || u64(size) > pages * system.PAGE_SIZE || int(size) > len(buffer) {
				return nil, false
			}
			address, map_status := system.memory_map(memory, {})
			if map_status != .Succeeded {
				return nil, false
			}
			defer system.memory_unmap(address)
			copy(buffer[:size], ([^]u8)(address)[:size])
			return buffer[:size], true
		}
		if attempt == 1 || error.kind != i64(errors.Kind.Too_Small) || error.limit <= 0 {
			return nil, false
		}
		pages = (u64(error.limit) + system.PAGE_SIZE - 1) / system.PAGE_SIZE
	}
	return nil, false
}