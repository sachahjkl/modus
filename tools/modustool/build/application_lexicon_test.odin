#+build !freestanding
package build

import "base:runtime"
import "core:crypto/ed25519"
import "core:mem"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import "core:testing"
import "internal:lexicons/lexicons_core"
import "internal:recipes/recipes_core"
import "modus:contract/blake3"
import "modus:contract/declaration_eval"
import "modus:contract/lexicon_pins"
import "modus:contract/object_cache"
import pr "modus:contract/plans_recipes"
import "modus:contract/release"
import "modus:contract/tree_hash"
import "modus:lex_evaluator"

// The first application of the system described as a Lex lexicon, through
// the layer that holds today (src/md/features/application_lexicons.md, "The
// layers"): the real files of src/outside/lexicons/collatz, the tree hash of
// the folder as here(), the generated catalog declaration from a boot image,
// the evaluation of lexicon.lex, the load by lexicons_core, and the stop of
// layer 2 as the service gives it.

@(private = "file")
COLLATZ_FOLDER :: "src/outside/lexicons/collatz"

@(private = "file")
concat :: proc(parts: []string) -> string {
	total := 0
	for part in parts {
		total += len(part)
	}
	bytes := make([]u8, total, context.temp_allocator)
	at := 0
	for part in parts {
		copy(bytes[at:], part)
		at += len(part)
	}
	return string(bytes)
}

@(private = "file")
hash_literal :: proc(hash: blake3.Hash) -> string {
	HEX :: "0123456789abcdef"
	hex := HEX
	text := make([]u8, 7 + 64, context.temp_allocator)
	copy(text[:7], "blake3:")
	for byte_value, index in hash {
		text[7 + index * 2] = hex[byte_value >> 4]
		text[7 + index * 2 + 1] = hex[byte_value & 0x0f]
	}
	return string(text)
}

// The files of the lexicon, by name, as the folder holds them.
@(private = "file")
Lexicon_File :: struct {
	name:  string,
	bytes: []u8,
}

@(private = "file")
lexicon_files_read :: proc(t: ^testing.T) -> (files: []Lexicon_File, ok: bool) {
	names := [?]string{"collatz.c", "pins.lex", "lexicon.lex"}
	list := make([]Lexicon_File, len(names), context.temp_allocator)
	for name, index in names {
		bytes, error := os.read_entire_file(concat({COLLATZ_FOLDER, "/", name}), context.temp_allocator)
		testing.expectf(t, error == nil, "%s/%s cannot be read: %v", COLLATZ_FOLDER, name, error)
		if error != nil {
			return nil, false
		}
		list[index] = {name, bytes}
	}
	return list, true
}

// The tree hash of a folder of files: each file an object by the BLAKE3
// hash of its bytes, the entries sorted by name, as the storage freezes it.
@(private = "file")
folder_tree_hash :: proc(files: []Lexicon_File) -> (hash: blake3.Hash, refusal: tree_hash.Tree_Refusal) {
	sorted := slice.clone(files, context.temp_allocator)
	slice.sort_by(sorted, proc(a, b: Lexicon_File) -> bool {return a.name < b.name})
	entries := make([]tree_hash.Tree_Entry, len(sorted), context.temp_allocator)
	for file, index in sorted {
		entries[index], refusal = tree_hash.tree_entry_make(.Object, file.name, blake3.hash(file.bytes))
		if refusal != .None {
			return {}, refusal
		}
	}
	encoded := make([]u8, tree_hash.tree_encoded_size(entries), context.temp_allocator)
	written: int
	written, refusal = tree_hash.tree_encode(entries, encoded)
	if refusal != .None {
		return {}, refusal
	}
	return tree_hash.tree_hash(encoded[:written])
}

@(private = "file")
file_bytes :: proc(files: []Lexicon_File, name: string) -> []u8 {
	for file in files {
		if file.name == name {
			return file.bytes
		}
	}
	return nil
}

// generated_test_catalogs builds a boot image with c_builder, c_compiler,
// assemble, host, shipped modules, and a test module, then runs the real
// catalog declaration generator to produce both catalog.lex and catalog_release.lex.
@(private = "file")
generated_test_catalogs :: proc(t: ^testing.T, c_builder_text, c_compiler_text, assemble_text, host_text: string) -> (dev_catalog, release_catalog: string, c_builder_hash, c_compiler_hash, assemble_hash, host_hash: blake3.Hash, ok: bool) {
	root_text, console_text, flood_text: string = "root-module", "console-module", "flood-test-module"
	cb_bytes := transmute([]u8)c_builder_text
	cc_bytes := transmute([]u8)c_compiler_text
	asm_bytes := transmute([]u8)assemble_text
	host_bytes := transmute([]u8)host_text
	image_files := []Image_File {
		{name = ROOT_SERVICE_MODULE, file = transmute([]u8)root_text},
		{name = "console", file = transmute([]u8)console_text},
		{name = CATALOG_C_BUILDER_MODULE, file = cb_bytes},
		{name = CATALOG_C_COMPILER_MODULE, file = cc_bytes},
		{name = CATALOG_ASSEMBLER_MODULE, file = asm_bytes},
		{name = CATALOG_HOST_MODULE, file = host_bytes},
		{name = "flood", file = transmute([]u8)flood_text},
	}
	boot_image := boot_image_encode(image_files, len(image_files))
	dev_problem, release_problem: string
	dev_catalog, dev_problem = system_catalog_of_image(boot_image, release.RELEASE_NUMBER, .Boot_Image)
	testing.expect_value(t, dev_problem, "")
	release_catalog, release_problem = system_catalog_release_of_boot_image(boot_image, release.RELEASE_NUMBER)
	testing.expect_value(t, release_problem, "")
	if dev_problem != "" || release_problem != "" {
		return "", "", {}, {}, {}, {}, false
	}
	return dev_catalog, release_catalog, blake3.hash(cb_bytes), blake3.hash(cc_bytes), blake3.hash(asm_bytes), blake3.hash(host_bytes), true
}

// pins_evaluation evaluates a text of pins.lex with no binding, as the
// evaluation process does before lexicons.load.
@(private = "file")
pins_evaluation :: proc(text: string) -> []u8 {
	workspace := application_test_workspace()
	output := make([]u8, lexicon_pins.PINS_OUTPUT_BYTES_MOST, context.temp_allocator)
	written, fits := lex_evaluator.declaration_evaluate_to_buffer(workspace, text, "", {stack_bytes = 2 * 1024 * 1024}, output)
	assert(fits)
	return output[:written]
}

// The tree source of an evaluation of a lexicon of the repository: its
// pins.lex, and the tree that its input modus pins, which holds here a
// lexicon whose output catalog is the catalog declaration of a build. A
// lexicon reaches its catalog through its pinned input only.
@(private = "file")
Modus_Fixture :: struct {
	bundle: []u8,
}

@(private = "file")
COLLATZ_PINS :: COLLATZ_FOLDER + "/pins.lex"

// modus_pinned_tree gives the tree that the pins.lex of collatz pins for
// modus, read through the one reader of the pins.
@(private = "file")
modus_pinned_tree :: proc(pins_lex: string) -> blake3.Hash {
	pins := make([]lexicon_pins.Pin, lexicon_pins.PINS_MOST, context.temp_allocator)
	count, problem := lexicon_pins.pins_read(pins_evaluation(pins_lex), pins)
	assert(problem.refusal == .None)
	for &pin in pins[:count] {
		if lexicon_pins.pin_name(&pin) == "modus" {
			return pin.tree
		}
	}
	return {}
}

// evaluation_config gives the tree source of fixture: the pins.lex of
// collatz and, unless catalog_lex is empty, the tree of modus with that
// catalog.
@(private = "file")
evaluation_config :: proc(here: blake3.Hash, catalog_lex: string, fixture: ^Modus_Fixture) -> lex_evaluator.Declaration_Config {
	pins_bytes, _ := os.read_entire_file(COLLATZ_PINS, context.temp_allocator)
	pins_lex := string(pins_bytes)
	modus_tree := modus_pinned_tree(pins_lex)
	entries := make([dynamic]declaration_eval.Bundle_Input_Entry, context.temp_allocator)
	append(&entries, declaration_eval.Bundle_Input_Entry{kind = .File_Path, path = "pins.lex", content = pins_lex})
	if catalog_lex != "" {
		append(&entries, declaration_eval.Bundle_Input_Entry{kind = .Tree_File, hash = modus_tree, path = "lexicon.lex", content = "lexicon {\n  outputs = {\n    catalog = import(\"catalog.lex\"),\n  },\n}\n"})
		append(&entries, declaration_eval.Bundle_Input_Entry{kind = .Tree_File, hash = modus_tree, path = "catalog.lex", content = catalog_lex})
	}
	buffer := make([]u8, 1 << 20, context.temp_allocator)
	written, refusal := declaration_eval.bundle_write(buffer, entries[:], true, here)
	assert(refusal == .None)
	fixture.bundle = buffer[:written]
	return {loader = lex_evaluator.bundle_loader(&fixture.bundle), has_here = true, here_hash = here, stack_bytes = 2 * 1024 * 1024}
}

// The recipe hash that the evaluator gives for outputs.default.
@(private = "file")
output_recipe_hash :: proc(t: ^testing.T, lexicon_lex: string, config: lex_evaluator.Declaration_Config) -> (hash: blake3.Hash, ok: bool) {
	workspace := application_test_workspace()
	result := lex_evaluator.declaration_evaluate(workspace, lexicon_lex, "outputs.default", config)
	testing.expectf(t, result.ok && result.value.kind == .Recipe_Ref, "outputs.default is not a recipe: %v", result)
	if !result.ok || result.value.kind != .Recipe_Ref {
		return {}, false
	}
	return workspace.evaluation.recipes[int(result.value.data)].recipe_hash, true
}

@(private = "file")
signed_realisation :: proc(recipe, output: blake3.Hash, seed_byte: u8) -> (record: object_cache.Realisation_Record) {
	seed: [ed25519.PRIVATE_KEY_SIZE]u8
	for &item in seed {
		item = seed_byte
	}
	private_key: ed25519.Private_Key
	_ = ed25519.private_key_set_bytes(&private_key, seed[:])
	ed25519.private_key_public_bytes(&private_key, record.signer_public_key[:])
	record.recipe_hash, record.output_hash, record.output_kind = recipe, output, .Tree
	signing, _ := object_cache.realisation_signing_bytes(&record)
	ed25519.sign(&private_key, signing[:], record.signature[:])
	return record
}

@(private = "file")
ed25519_check :: proc "contextless" (public_key: [object_cache.PUBLIC_KEY_SIZE]u8, message: []u8, signature: [object_cache.SIGNATURE_SIZE]u8, _: rawptr) -> bool {
	context = runtime.default_context()
	key_copy, signature_copy := public_key, signature
	parsed: ed25519.Public_Key
	if !ed25519.public_key_set_bytes(&parsed, key_copy[:]) {
		return false
	}
	return ed25519.verify(&parsed, message, signature_copy[:])
}

// The refusals of layer 1, on the real files with the generated catalog
// declaration: a pins.lex with a damaged hash, a lexicon whose source is not
// a tree, a lexicon with no pin asked for the recipe of its inputs, a recipe
// whose builder needs the sandbox, and a realisation of the lexicon signed
// by a key that the policy does not trust or with a wrong signature. Nothing
// is kept after a refusal.
@(test)
the_collatz_lexicon_refuses_what_layer_one_must_refuse :: proc(t: ^testing.T) {
	files, read := lexicon_files_read(t)
	if !read {
		return
	}
	here, tree_refusal := folder_tree_hash(files)
	testing.expect_value(t, tree_refusal, tree_hash.Tree_Refusal.None)
	catalog_lex, _, c_builder_hash, _, _, _, catalog_ok := generated_test_catalogs(t, "c_builder-module", "c_compiler-module", "assemble-module", "host-module")
	if !catalog_ok {
		return
	}
	bindings: Modus_Fixture
	config := evaluation_config(here, catalog_lex, &bindings)
	lexicon_lex := string(file_bytes(files, "lexicon.lex"))

	workspace := application_test_workspace()
	evaluation: [4096]u8
	evaluation_length, evaluated := lex_evaluator.declaration_evaluate_to_buffer(workspace, lexicon_lex, "", config, evaluation[:])
	testing.expect(t, evaluated, "lexicon.lex evaluates")

	state := new(lexicons_core.Lexicons_State, context.temp_allocator)
	table := new(lexicons_core.Loaded_Lexicons, context.temp_allocator)
	store := new(pr.Memory_Private_Store, context.temp_allocator)
	lexicons_core.state_init(state)
	lexicons_core.loaded_lexicons_init(table, pr.memory_private_store_port(store))
	name := transmute([]u8)string("collatz")

	// A pins.lex whose hash is not 64 hexadecimal digits: the evaluation
	// refuses it at its place, and the service refuses the pins.
	damaged := "{\n  tool = { tree = blake3:12 },\n}\n"
	pins_problem: lexicon_pins.Pins_Problem
	_, refusal := lexicons_core.load_lexicon(table, state, 1, name, evaluation[:evaluation_length], pins_evaluation(damaged), &pins_problem)
	testing.expect_value(t, refusal, pr.Lexicon_Refusal.Pins_Refused)
	testing.expect(t, pins_problem.refusal == .Evaluation_Refused && pins_problem.line == 2, "the refusal names the line of the hash")
	testing.expect(t, lexicons_core.find_loaded(table, 1, name) == nil, "a refused load keeps no lexicon")

	// A lexicon whose source is a text, and one whose source is a bare
	// hash: neither is a tree.
	texted := "lexicon {\n  source = \"collatz\",\n}\n"
	text_length, _ := lex_evaluator.declaration_evaluate_to_buffer(workspace, texted, "", config, evaluation[:])
	_, refusal = lexicons_core.load_lexicon(table, state, 1, name, evaluation[:text_length], pins_evaluation(string(file_bytes(files, "pins.lex"))))
	testing.expect_value(t, refusal, pr.Lexicon_Refusal.Missing_Field)
	bare := concat({"lexicon {\n  source = ", hash_literal(here), ",\n}\n"})
	bare_length, _ := lex_evaluator.declaration_evaluate_to_buffer(workspace, bare, "", config, evaluation[:])
	_, refusal = lexicons_core.load_lexicon(table, state, 1, name, evaluation[:bare_length], pins_evaluation(string(file_bytes(files, "pins.lex"))))
	testing.expect_value(t, refusal, pr.Lexicon_Refusal.Missing_Field)

	// A recipe whose arguments name the source by a bare hash: the
	// evaluation refuses it, as the conversion does.
	untyped := concat({"lexicon {\n  source = here(),\n  outputs = { default = recipe(module(", hash_literal(c_builder_hash), "), { source = ", hash_literal(here), " }) },\n}\n"})
	untyped_result := lex_evaluator.declaration_evaluate(workspace, untyped, "outputs.default", config)
	testing.expect_value(t, untyped_result.failure_kind, declaration_eval.Failure_Kind.Recipe_Refused)
	testing.expect_value(t, untyped_result.detail, pr.recipe_refusal_words[.Untyped_Hash])
	// A builder given by a bare hash names no kind either.
	bare_builder := concat({"lexicon {\n  source = here(),\n  outputs = { default = recipe(", hash_literal(c_builder_hash), ", { source = here() }) },\n}\n"})
	bare_builder_result := lex_evaluator.declaration_evaluate(workspace, bare_builder, "outputs.default", config)
	testing.expect_value(t, bare_builder_result.failure_kind, declaration_eval.Failure_Kind.Type_Error)
	testing.expect_value(t, bare_builder_result.detail, "recipe")

	// Loaded right, the lexicon has one pin, modus, and the recipe of its
	// inputs names the tree of that pin.
	evaluation_length, _ = lex_evaluator.declaration_evaluate_to_buffer(workspace, lexicon_lex, "", config, evaluation[:])
	count, loaded := lexicons_core.load_lexicon(table, state, 1, name, evaluation[:evaluation_length], pins_evaluation(string(file_bytes(files, "pins.lex"))))
	testing.expect_value(t, loaded, pr.Lexicon_Refusal.None)
	testing.expect_value(t, count, 1)
	inputs_spec := new(pr.Recipe_Spec, context.temp_allocator)
	inputs_refusal := lexicons_core.inputs_recipe(table, state, 1, name, inputs_spec)
	testing.expect_value(t, inputs_refusal, pr.Lexicon_Refusal.None)
	testing.expect(t, inputs_spec.input_count == 1 && inputs_spec.inputs[0].hash == modus_pinned_tree(string(file_bytes(files, "pins.lex"))), "the inputs of collatz are the tree of modus")

	// The recipe of the output, on the path of the export
	// register_evaluation: the evaluator writes outputs.default, the service
	// converts it with the one conversion and registers it, and refuses at
	// its build a builder that needs the sandbox, and keeps nothing.
	spec := new(pr.Recipe_Spec, context.temp_allocator)
	output_length, output_ok := lex_evaluator.declaration_evaluate_to_buffer(workspace, lexicon_lex, "outputs.default", config, evaluation[:])
	testing.expect(t, output_ok, "outputs.default evaluates")
	recipes := new(recipes_core.Recipes_State, context.temp_allocator)
	registry := new(recipes_core.Recipe_Registry, context.temp_allocator)
	recipes_store := new(pr.Memory_Private_Store, context.temp_allocator)
	recipes_core.state_init(recipes, pr.memory_private_store_port(recipes_store))
	recipe, register_refusal := recipes_core.register_evaluation(registry, evaluation[:output_length], spec)
	testing.expect_value(t, register_refusal, pr.Recipe_Refusal.None)
	built := recipes_core.build_registered(recipes, registry, recipe, .Prefer_Cache)
	testing.expect_value(t, built.refusal, pr.Recipe_Refusal.Builder_Needs_Sandbox)
	testing.expect_value(t, recipes_core.realisation_rows(recipes, nil), 0)

	// A realisation of that recipe from a cache: signed by a key that the
	// policy does not trust, then by the trusted key with one bit changed.
	trusted := signed_realisation(recipe, here, 1)
	stranger := signed_realisation(recipe, here, 2)
	signers := [1][object_cache.PUBLIC_KEY_SIZE]u8{trusted.signer_public_key}
	policy := object_cache.Substitution_Policy{mode = .Cache_Only, trusted_signers = signers[:]}
	decision := object_cache.substitution_check(policy, object_cache.Substitution_Realisation_Subject{expected_recipe_hash = recipe, realisation = stranger}, ed25519_check)
	testing.expect_value(t, decision, object_cache.Substitution_Decision.Refuse_Untrusted_Signer)
	forged := trusted
	forged.signature[0] ~= 1
	decision = object_cache.substitution_check(policy, object_cache.Substitution_Realisation_Subject{expected_recipe_hash = recipe, realisation = forged}, ed25519_check)
	testing.expect_value(t, decision, object_cache.Substitution_Decision.Refuse_Bad_Signature)
	other_recipe := blake3.hash(transmute([]u8)string("another recipe"))
	decision = object_cache.substitution_check(policy, object_cache.Substitution_Realisation_Subject{expected_recipe_hash = other_recipe, realisation = trusted}, ed25519_check)
	testing.expect(t, decision != .Trust_By_Signer, "a realisation of another recipe is not trusted")

	// The success case of the check: the trusted, intact realisation.
	decision = object_cache.substitution_check(policy, object_cache.Substitution_Realisation_Subject{expected_recipe_hash = recipe, realisation = trusted}, ed25519_check)
	testing.expect_value(t, decision, object_cache.Substitution_Decision.Trust_By_Signer)
}

// Layer 1, the success case: the real lexicon evaluates against the generated
// catalog.lex (and catalog_release.lex), loads, registers its recipe with
// recipes_core under one identity, and changes its recipe hash when any byte
// of collatz.c, c_compiler, or assemble changes.
@(test)
the_collatz_lexicon_evaluates_loads_and_names_its_output :: proc(t: ^testing.T) {
	files, read := lexicon_files_read(t)
	if !read {
		return
	}
	here, tree_refusal := folder_tree_hash(files)
	testing.expect_value(t, tree_refusal, tree_hash.Tree_Refusal.None)
	catalog_lex, release_catalog_lex, c_builder_hash, c_compiler_hash, assemble_hash, host_hash, catalog_ok := generated_test_catalogs(t, "c_builder-module", "c_compiler-module", "assemble-module", "host-module")
	if !catalog_ok {
		return
	}
	bindings: Modus_Fixture
	config := evaluation_config(here, catalog_lex, &bindings)
	lexicon_lex := string(file_bytes(files, "lexicon.lex"))

	workspace := application_test_workspace()
	evaluation: [4096]u8
	evaluation_length, evaluated := lex_evaluator.declaration_evaluate_to_buffer(workspace, lexicon_lex, "", config, evaluation[:])
	testing.expect(t, evaluated, "lexicon.lex evaluates")
	header, output_refusal := declaration_eval.output_validate(evaluation[:evaluation_length])
	testing.expect_value(t, output_refusal, declaration_eval.Output_Refusal.None)
	testing.expect_value(t, header.status, declaration_eval.Output_Status.Ok)

	declaration: pr.Lexicon_Declaration
	testing.expect_value(t, pr.lexicon_declaration_of_evaluation(transmute([]u8)string("collatz"), evaluation[:evaluation_length], &declaration), pr.Lexicon_Refusal.None)
	testing.expect(t, declaration.lexicon_tree_hash == here, "the source of the lexicon is the tree of its folder")

	state := new(lexicons_core.Lexicons_State, context.temp_allocator)
	table := new(lexicons_core.Loaded_Lexicons, context.temp_allocator)
	store := new(pr.Memory_Private_Store, context.temp_allocator)
	lexicons_core.state_init(state)
	lexicons_core.loaded_lexicons_init(table, pr.memory_private_store_port(store))
	count, refusal := lexicons_core.load_lexicon(table, state, 1, transmute([]u8)string("collatz"), evaluation[:evaluation_length], pins_evaluation(string(file_bytes(files, "pins.lex"))))
	testing.expect_value(t, refusal, pr.Lexicon_Refusal.None)
	testing.expect_value(t, count, 1)

	first, first_ok := output_recipe_hash(t, lexicon_lex, config)
	again, again_ok := output_recipe_hash(t, lexicon_lex, config)
	testing.expect(t, first_ok && again_ok && first == again, "the same files give the same recipe")

	// Development catalog and release catalog give the exact same recipe hash
	// because c_compiler and assemble have the same bytes in both images.
	release_bindings: Modus_Fixture
	from_release, from_release_ok := output_recipe_hash(t, lexicon_lex, evaluation_config(here, release_catalog_lex, &release_bindings))
	testing.expect(t, from_release_ok && from_release == first, "catalog.lex and catalog_release.lex give the same collatz recipe hash")

	// One identity: the hash that the evaluator gives is the hash under
	// which the service registers the recipe of the output, through the
	// real conversion, and the record names c_builder as builder and
	// assembler, compiler, host, and source as typed inputs.
	output_length, output_ok := lex_evaluator.declaration_evaluate_to_buffer(workspace, lexicon_lex, "outputs.default", config, evaluation[:])
	testing.expect(t, output_ok, "outputs.default evaluates")
	spec := new(pr.Recipe_Spec, context.temp_allocator)
	registry := new(recipes_core.Recipe_Registry, context.temp_allocator)
	registered, register_refusal := recipes_core.register_evaluation(registry, evaluation[:output_length], spec)
	testing.expect_value(t, register_refusal, pr.Recipe_Refusal.None)
	testing.expect(t, registered == first, "the service registers the recipe under the hash of the evaluator")
	testing.expect(t, spec.builder_hash == c_builder_hash, "the builder of catalog.c.module is c_builder")
	testing.expect_value(t, spec.input_count, u32(4))
	testing.expect_value(t, string(spec.inputs[0].name_bytes[:spec.inputs[0].name_length]), "assembler")
	testing.expect_value(t, spec.inputs[0].kind, object_cache.Cache_Object_Kind.Blob)
	testing.expect(t, spec.inputs[0].hash == assemble_hash, "the first input is the assemble module file")
	testing.expect_value(t, string(spec.inputs[1].name_bytes[:spec.inputs[1].name_length]), "compiler")
	testing.expect_value(t, spec.inputs[1].kind, object_cache.Cache_Object_Kind.Blob)
	testing.expect(t, spec.inputs[1].hash == c_compiler_hash, "the second input is the c_compiler module file")
	testing.expect_value(t, string(spec.inputs[2].name_bytes[:spec.inputs[2].name_length]), "host")
	testing.expect_value(t, spec.inputs[2].kind, object_cache.Cache_Object_Kind.Blob)
	testing.expect(t, spec.inputs[2].hash == host_hash, "the third input is the host module file")
	testing.expect_value(t, string(spec.inputs[3].name_bytes[:spec.inputs[3].name_length]), "source")
	testing.expect_value(t, spec.inputs[3].kind, object_cache.Cache_Object_Kind.Tree)
	testing.expect(t, spec.inputs[3].hash == here, "the fourth input is the tree of the folder")

	// One changed byte of collatz.c gives another tree and another recipe.
	changed := slice.clone(files, context.temp_allocator)
	for &file in changed {
		if file.name == "collatz.c" {
			file.bytes = slice.clone(file.bytes, context.temp_allocator)
			file.bytes[0] ~= 1
		}
	}
	other_here, _ := folder_tree_hash(changed)
	testing.expect(t, other_here != here, "a changed byte of the source gives another tree")
	other_bindings: Modus_Fixture
	other, other_ok := output_recipe_hash(t, lexicon_lex, evaluation_config(other_here, catalog_lex, &other_bindings))
	testing.expect(t, other_ok && other != first, "another source gives another recipe")

	// One changed byte of c_builder, c_compiler, assemble, or host changes the
	// generated catalog and gives another recipe.
	other_cb_catalog, _, _, _, _, _, other_cb_ok := generated_test_catalogs(t, "c_builder-module-v2", "c_compiler-module", "assemble-module", "host-module")
	testing.expect(t, other_cb_ok && other_cb_catalog != catalog_lex)
	other_cb_bindings: Modus_Fixture
	other_cb, other_cb_eval_ok := output_recipe_hash(t, lexicon_lex, evaluation_config(here, other_cb_catalog, &other_cb_bindings))
	testing.expect(t, other_cb_eval_ok && other_cb != first, "another c_builder gives another recipe")

	other_cc_catalog, _, _, _, _, _, other_cc_ok := generated_test_catalogs(t, "c_builder-module", "c_compiler-module-v2", "assemble-module", "host-module")
	testing.expect(t, other_cc_ok && other_cc_catalog != catalog_lex)
	other_cc_bindings: Modus_Fixture
	other_cc, other_cc_eval_ok := output_recipe_hash(t, lexicon_lex, evaluation_config(here, other_cc_catalog, &other_cc_bindings))
	testing.expect(t, other_cc_eval_ok && other_cc != first, "another c_compiler gives another recipe")

	other_asm_catalog, _, _, _, _, _, other_asm_ok := generated_test_catalogs(t, "c_builder-module", "c_compiler-module", "assemble-module-v2", "host-module")
	testing.expect(t, other_asm_ok && other_asm_catalog != catalog_lex)
	other_asm_bindings: Modus_Fixture
	other_asm, other_asm_eval_ok := output_recipe_hash(t, lexicon_lex, evaluation_config(here, other_asm_catalog, &other_asm_bindings))
	testing.expect(t, other_asm_eval_ok && other_asm != first, "another assemble gives another recipe")

	other_host_catalog, _, _, _, _, _, other_host_ok := generated_test_catalogs(t, "c_builder-module", "c_compiler-module", "assemble-module", "host-module-v2")
	testing.expect(t, other_host_ok && other_host_catalog != catalog_lex)
	other_host_bindings: Modus_Fixture
	other_host, other_host_eval_ok := output_recipe_hash(t, lexicon_lex, evaluation_config(here, other_host_catalog, &other_host_bindings))
	testing.expect(t, other_host_eval_ok && other_host != first, "another host gives another recipe")
}

// application_test_workspace gives an evaluation workspace with the pools
// of the scale 0, which hold each lexicon of these tests.
@(private)
application_test_workspace :: proc() -> ^lex_evaluator.Declaration_Workspace {
	workspace := new(lex_evaluator.Declaration_Workspace, context.temp_allocator)
	pools := lex_evaluator.declaration_pools_of_scale(0)
	memory, _ := mem.alloc_bytes(lex_evaluator.declaration_workspace_bytes(pools), 64, context.temp_allocator)
	lex_evaluator.declaration_workspace_carve(workspace, memory, pools)
	return workspace
}

// Each lexicon of src/outside/lexicons reads its catalog through its pinned
// input modus: with no tree of modus it stops with Tree_Absent, and with a
// tree of modus whose output catalog is the catalog declaration of a build
// it evaluates whole, its default output evaluates, its pins.lex is the
// canonical form, and the lexicons service loads the two evaluations.
@(test)
each_lexicon_of_the_repository_evaluates_and_loads :: proc(t: ^testing.T) {
	catalog_lex, _, _, _, _, _, catalog_ok := generated_test_catalogs(t, "c_builder-module", "c_compiler-module", "assemble-module", "host-module")
	if !catalog_ok {
		return
	}
	folders, list_error := os.read_all_directory_by_path("src/outside/lexicons", context.temp_allocator)
	testing.expectf(t, list_error == nil, "src/outside/lexicons cannot be listed: %v", list_error)
	state := new(lexicons_core.Lexicons_State, context.temp_allocator)
	table := new(lexicons_core.Loaded_Lexicons, context.temp_allocator)
	store := new(pr.Memory_Private_Store, context.temp_allocator)
	lexicons_core.state_init(state)
	lexicons_core.loaded_lexicons_init(table, pr.memory_private_store_port(store))
	checked := 0
	for folder in folders {
		lexicon_path, _ := filepath.join({folder.fullpath, "lexicon.lex"}, context.temp_allocator)
		pins_path, _ := filepath.join({folder.fullpath, "pins.lex"}, context.temp_allocator)
		lexicon_bytes, lexicon_error := os.read_entire_file(lexicon_path, context.temp_allocator)
		if lexicon_error != nil {
			continue
		}
		pins_bytes, pins_error := os.read_entire_file(pins_path, context.temp_allocator)
		testing.expectf(t, pins_error == nil, "%s has a lexicon.lex and no pins.lex", folder.name)
		// here() is the tree of the folder; its value does not change what
		// evaluates, so the test names it by the name of the folder.
		here := blake3.hash(transmute([]u8)folder.name)
		bindings: Modus_Fixture
		// With no tree of modus in its tree source, the lexicon stops at its
		// input modus, which pins a release whose lexicon gives no catalog
		// yet (src/md/features/lexicon_inputs.md, "State").
		no_modus: Modus_Fixture
		absent := lex_evaluator.declaration_evaluate(application_test_workspace(), string(lexicon_bytes), "outputs.default", evaluation_config(here, "", &no_modus))
		testing.expectf(t, !absent.ok && absent.failure_kind == .Tree_Absent, "%s/lexicon.lex with no tree of modus: %v %q", folder.name, absent.failure_kind, absent.detail)
		config := evaluation_config(here, catalog_lex, &bindings)
		workspace := application_test_workspace()
		for field in ([?]string{"", "outputs.default"}) {
			result := lex_evaluator.declaration_evaluate(workspace, string(lexicon_bytes), field, config)
			testing.expectf(t, result.ok, "%s/lexicon.lex %q does not evaluate: %v at %d:%d (%s)", folder.name, field, result.failure_kind, result.line, result.column, result.detail)
		}
		evaluation := make([]u8, 64 * 1024, context.temp_allocator)
		evaluation_length, evaluated := lex_evaluator.declaration_evaluate_to_buffer(workspace, string(lexicon_bytes), "", config, evaluation)
		testing.expectf(t, evaluated, "%s/lexicon.lex does not fit its output", folder.name)

		pins_output := pins_evaluation(string(pins_bytes))
		pins := make([]lexicon_pins.Pin, lexicon_pins.PINS_MOST, context.temp_allocator)
		count, problem := lexicon_pins.pins_read(pins_output, pins)
		testing.expectf(t, problem.refusal == .None, "%s/pins.lex does not read: %v", folder.name, problem)
		canonical := make([]u8, lexicon_pins.PINS_TEXT_BYTES_MOST, context.temp_allocator)
		written, _ := lexicon_pins.pins_write_text(pins[:count], canonical)
		testing.expectf(t, string(canonical[:written]) == string(pins_bytes), "%s/pins.lex is not its canonical form", folder.name)

		_, refusal := lexicons_core.load_lexicon(table, state, 1, transmute([]u8)strings.clone(folder.name, context.temp_allocator), evaluation[:evaluation_length], pins_output)
		testing.expectf(t, refusal == .None, "%s does not load: %v", folder.name, refusal)
		checked += 1
	}
	// collatz, db_browser and store_explorer: a check that finds fewer read
	// the wrong folder.
	testing.expectf(t, checked >= 3, "%d lexicons checked; src/outside/lexicons holds at least three", checked)
}
