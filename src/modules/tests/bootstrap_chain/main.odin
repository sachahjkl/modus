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
ELF_HEADER_OBJECT :: "ELF-amd64.hex2"
M0_TEXT_OBJECT :: "M0_AMD64.hex2"
HEX1_UPSTREAM_TEXT_OBJECT :: "hex1_AMD64.hex0"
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
read_output_export: u32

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
	rows: [16]pr.Realisation_Row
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
	read_output_export = module.export_find(recipes_file, "read_output")
	if register_export == 0 || build_export == 0 || put_memory_export == 0 || realisations_export == 0 || read_output_export == 0 {
		wrong("recipes has no export register, build, put_memory, realisations or read_output", 0)
	}
	system.ready()

	seed_source, _ := put(SEED_SOURCE_OBJECT)
	hex1_source, _ := put(HEX1_SOURCE_OBJECT)
	hex2_source, _ := put(HEX2_SOURCE_OBJECT)
	elf_header, _ := put(ELF_HEADER_OBJECT)
	m0_text, _ := put(M0_TEXT_OBJECT)
	hex1_upstream_text, _ := put(HEX1_UPSTREAM_TEXT_OBJECT)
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
	hex1_upstream := built("hex1 of stage0-posix", register(.Blob, {{"source", .Blob, hex1_upstream_text}, {pr.STAGE_INPUT_NAME, .Blob, seed_hash}}), .Build_Only, .Built_Locally)
	system.log_fact(.Info, Stage_Output{size = output_size(hex1_upstream), hash = value_kinds.Hash_Field(hex1_upstream)}, "hex0 gives the hex1 of stage0-posix")

	// 4. Native chain on modus: hex0 -> hex1 -> hex1 (fixed point) -> hex2 -> hex2 (fixed point).
	hex1_mod := built("hex0 builds hex1", register(.Blob, {{"source", .Blob, hex1_source}, {pr.STAGE_INPUT_NAME, .Blob, seed_hash}}), .Build_Only, .Built_Locally)
	hex1_fp := built("hex1 fixed point", register(.Blob, {{"source", .Blob, hex1_source}, {pr.STAGE_INPUT_NAME, .Blob, hex1_mod}}), .Build_Only, .Built_Locally)
	if hex1_fp != hex1_mod {
		wrong("hex1 did not reproduce itself on modus", 0)
	}
	system.log_fact(.Info, Stage_Output{size = output_size(hex1_mod), hash = value_kinds.Hash_Field(hex1_mod)}, "hex0 gives hex1")

	hex2_mod := built("hex1 builds hex2", register(.Blob, {{"source", .Blob, hex2_source}, {pr.STAGE_INPUT_NAME, .Blob, hex1_mod}}), .Build_Only, .Built_Locally)
	hex2_fp := built("hex2 fixed point", register(.Blob, {{"source", .Blob, hex2_source}, {pr.STAGE_INPUT_NAME, .Blob, hex2_mod}}), .Build_Only, .Built_Locally)
	if hex2_fp != hex2_mod {
		wrong("hex2 did not reproduce itself on modus", 0)
	}
	system.log_fact(.Info, Stage_Output{size = output_size(hex2_mod), hash = value_kinds.Hash_Field(hex2_mod)}, "hex1 gives hex2")

	// 5. Native hex2 joins two inputs in name order (00_elf + 01_m0) and gives upstream M0.
	m0_upstream := built("hex2 gives M0 of stage0-posix", register(.Blob, {{"00_elf", .Blob, elf_header}, {"01_m0", .Blob, m0_text}, {pr.STAGE_INPUT_NAME, .Blob, hex2_mod}}), .Build_Only, .Built_Locally)
	system.log_fact(.Info, Stage_Output{size = output_size(m0_upstream), hash = value_kinds.Hash_Field(m0_upstream)}, "hex2 gives the M0 of stage0-posix")

	// 6. Native hex2 refuses an undefined label with an error record, leaving no realisation.
	refused_as_asked("a hex2 text with an undefined label", register(.Blob, {{"source", .Blob, bad_label_text}, {pr.STAGE_INPUT_NAME, .Blob, hex2_mod}}), .Builder_Failed)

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