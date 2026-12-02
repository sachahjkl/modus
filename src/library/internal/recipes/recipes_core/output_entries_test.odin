#+build !freestanding
package recipes_core

import "core:testing"
import "modus:contract/blake3"
import "modus:contract/object_cache"
import pr "modus:contract/plans_recipes"
import "modus:contract/tree_hash"

// The output entries of a recipe (src/md/features/recipes.md, "An output
// entry as an input"): an entry of a recipe with no realisation, an entry
// that the output does not have, and a builder entry that is a folder are
// refused before the builder runs; a realisation of a cache counts once;
// the success comes last.

@(private = "file")
Entry_Harness :: struct {
	payload:        [256]u8,
	payload_length: int,
	saw_builder:    blake3.Hash,
	saw_input:      blake3.Hash,
	builder_calls:  int,
	fetches:        int,
	fetch_hits:     int,
	fetchable:      blake3.Hash, // The recipe whose realisation the cache gives.
	fetched_output: blake3.Hash,
	fetched_length: u64,
}

@(private = "file")
entry_harness_invoke :: proc "contextless" (sandbox: ^pr.Builder_Sandbox_Spec, out: []u8, user_data: rawptr) -> ([]u8, bool) {
	harness := (^Entry_Harness)(user_data)
	harness.builder_calls += 1
	harness.saw_builder = sandbox.builder_hash
	if sandbox.input_count > 0 {
		harness.saw_input = sandbox.inputs[0].hash
	}
	copy(out, harness.payload[:harness.payload_length])
	return out[:harness.payload_length], true
}

@(private = "file")
entry_harness_fetch :: proc "contextless" (state: ^Recipes_State, expected_kind: object_cache.Cache_Object_Kind, recipe_hash: blake3.Hash, policy: object_cache.Substitution_Policy, out_realisation: ^object_cache.Realisation_Record, out_length: ^u64, user_data: rawptr) -> (bool, pr.Recipe_Refusal) {
	harness := (^Entry_Harness)(user_data)
	harness.fetches += 1
	if recipe_hash != harness.fetchable {
		return false, .None
	}
	harness.fetch_hits += 1
	out_realisation^ = {recipe_hash = recipe_hash, output_hash = harness.fetched_output, output_kind = .Tree}
	out_length^ = harness.fetched_length
	return true, .None
}

@(private = "file")
entry_test_hash :: proc(word: string) -> blake3.Hash {
	return blake3.hash(transmute([]u8)word)
}

// entry_module_tree gives the output of a module recipe: the tree of one
// file named name.
@(private = "file")
entry_module_tree :: proc(harness: ^Entry_Harness, name: string, kind: tree_hash.Tree_Entry_Kind, file: blake3.Hash) -> blake3.Hash {
	entry, _ := tree_hash.tree_entry_make(kind, name, file)
	written, _ := tree_hash.tree_encode([]tree_hash.Tree_Entry{entry}, harness.payload[:])
	harness.payload_length = written
	hash, _ := tree_hash.tree_hash(harness.payload[:written])
	return hash
}

@(private = "file")
entry_spec :: proc(spec: ^pr.Recipe_Spec, builder: blake3.Hash, builder_entry: string, input_recipe: blake3.Hash, input_entry: string) {
	names := spec.entry_names
	spec^ = {}
	spec.entry_names = names
	_ = pr.recipe_builder_set(spec, builder, builder_entry)
	spec.output_kind = .Tree
	spec.inputs[0], _ = pr.recipe_entry_input_make(names, "compiler", input_recipe, input_entry)
	spec.input_count = 1
}

@(test)
an_output_entry_is_realised_before_the_builder_runs :: proc(t: ^testing.T) {
	state := new(Recipes_State, context.temp_allocator)
	store := new(pr.Memory_Private_Store, context.temp_allocator)
	state_init(state, pr.memory_private_store_port(store))
	harness := new(Entry_Harness, context.temp_allocator)

	// The module recipe M, built once: its output is { module = file }.
	module_file := entry_test_hash("the module file of c_builder")
	module_spec := new(pr.Recipe_Spec, context.temp_allocator)
	module_spec^ = {builder_hash = pr.module_builder_hash(), output_kind = .Tree}
	module_spec.inputs[0], _ = pr.recipe_input_make("module", .Tree, entry_test_hash("the folder of c_builder"))
	module_spec.input_count = 1
	entry_module_tree(harness, "module", .Object, module_file)
	module_built := build_recipe(state, module_spec, .Build_Only, {}, nil, entry_harness_invoke, nil, nil, harness)
	testing.expect_value(t, module_built.refusal, pr.Recipe_Refusal.None)
	module_recipe := module_built.recipe_hash

	spec := new(pr.Recipe_Spec, context.temp_allocator)
	spec.entry_names = new(pr.Entry_Name_Table, context.temp_allocator)
	calls_before := harness.builder_calls
	// An entry of a recipe that no store and no cache realises.
	entry_spec(spec, module_recipe, "module", entry_test_hash("a recipe with no realisation"), "module")
	result := build_recipe(state, spec, .Build_Only, {}, nil, entry_harness_invoke, nil, nil, harness)
	testing.expect_value(t, result.refusal, pr.Recipe_Refusal.Input_Absent)
	// An entry that the output does not have.
	entry_spec(spec, module_recipe, "module", module_recipe, "debug")
	result = build_recipe(state, spec, .Build_Only, {}, nil, entry_harness_invoke, nil, nil, harness)
	testing.expect_value(t, result.refusal, pr.Recipe_Refusal.Entry_Absent)
	testing.expect_value(t, harness.builder_calls, calls_before)

	// A builder entry that is a folder of the output.
	folder_spec := new(pr.Recipe_Spec, context.temp_allocator)
	folder_spec^ = {builder_hash = pr.module_builder_hash(), output_kind = .Tree, source_date_unix = 1}
	folder_spec.inputs[0], _ = pr.recipe_input_make("module", .Tree, entry_test_hash("another folder"))
	folder_spec.input_count = 1
	entry_module_tree(harness, "module", .Tree, entry_test_hash("a folder"))
	folder_built := build_recipe(state, folder_spec, .Build_Only, {}, nil, entry_harness_invoke, nil, nil, harness)
	testing.expect_value(t, folder_built.refusal, pr.Recipe_Refusal.None)
	entry_spec(spec, folder_built.recipe_hash, "module", module_recipe, "module")
	calls_before = harness.builder_calls
	result = build_recipe(state, spec, .Build_Only, {}, nil, entry_harness_invoke, nil, nil, harness)
	testing.expect_value(t, result.refusal, pr.Recipe_Refusal.Entry_Absent)
	testing.expect_value(t, harness.builder_calls, calls_before)

	// The success, last: the builder runs with the object of each entry, and
	// a realisation of a cache is fetched once, then held by the store.
	cached_file := entry_test_hash("the module file of c_compiler")
	cached_recipe := entry_test_hash("the recipe of c_compiler")
	harness.fetchable = cached_recipe
	harness.fetched_output = entry_module_tree(harness, "module", .Object, cached_file)
	harness.fetched_length = u64(harness.payload_length)
	store_local_object(state, harness.fetched_output, .Tree, u64(harness.payload_length))
	name := pr.blob_object_name(harness.fetched_output)
	_ = pr.private_store_write(&state.store, pr.private_object_name_text(&name), harness.payload[:harness.payload_length])
	state.remote_cache_fetch = entry_harness_fetch
	state.remote_cache_user = harness
	entry_spec(spec, module_recipe, "module", cached_recipe, "module")
	entry_module_tree(harness, "out", .Object, entry_test_hash("the output of collatz"))
	// Build_Only must never contact the remote cache for an uncached input recipe.
	result = build_recipe(state, spec, .Build_Only, {}, nil, entry_harness_invoke, nil, nil, harness)
	testing.expect_value(t, result.refusal, pr.Recipe_Refusal.Input_Absent)
	testing.expect_value(t, harness.fetches, 0)
	// Prefer_Cache checks outer spec (miss) and fetches cached_recipe once, then builds locally.
	result = build_recipe(state, spec, .Prefer_Cache, {}, nil, entry_harness_invoke, nil, nil, harness)
	testing.expect_value(t, result.refusal, pr.Recipe_Refusal.None)
	testing.expect(t, harness.saw_builder == module_file, "the builder is the module file of the entry")
	testing.expect(t, harness.saw_input == cached_file, "the input is the module file of the entry")
	testing.expect_value(t, harness.fetch_hits, 1)
	fetches_after_prefer := harness.fetches
	// Once cached_recipe is in the local store, Build_Only succeeds with zero new fetches.
	spec.source_date_unix = 2
	result = build_recipe(state, spec, .Build_Only, {}, nil, entry_harness_invoke, nil, nil, harness)
	testing.expect_value(t, result.refusal, pr.Recipe_Refusal.None)
	testing.expect_value(t, harness.fetches, fetches_after_prefer)
	testing.expect_value(t, harness.fetch_hits, 1)

	// The same recipe from the ring: its record carries its names, which the
	// table of the service takes, and it builds with the object of each entry.
	spec.source_date_unix = 3
	record := make([]u8, pr.RING_RECIPE_BYTES_MOST, context.temp_allocator)
	written, write_refusal := pr.ring_recipe_write(spec, record)
	testing.expect_value(t, write_refusal, pr.Recipe_Refusal.None)
	service_names := new(pr.Entry_Name_Table, context.temp_allocator)
	from_ring := new(pr.Recipe_Spec, context.temp_allocator)
	ring_scratch := new(pr.Ring_Names, context.temp_allocator)
	testing.expect_value(t, pr.ring_recipe_read(record[:written], from_ring, service_names, ring_scratch), pr.Recipe_Refusal.None)
	harness.saw_builder, harness.saw_input = {}, {}
	result = build_recipe(state, from_ring, .Build_Only, {}, nil, entry_harness_invoke, nil, nil, harness)
	testing.expect_value(t, result.refusal, pr.Recipe_Refusal.None)
	testing.expect(t, harness.saw_builder == module_file && harness.saw_input == cached_file, "a recipe of the ring builds with the objects of its entries")
}

@(test)
boot_image_realisations_skip_top_level_build_only_and_serve_output_entries :: proc(t: ^testing.T) {
	Boot_Image_Table :: struct {
		c_builder_recipe:  blake3.Hash,
		c_builder_module:  blake3.Hash,
		c_compiler_recipe: blake3.Hash,
		c_compiler_module: blake3.Hash,
	}
	boot_lookup :: proc "contextless" (recipe_hash: blake3.Hash, user_data: rawptr) -> (blake3.Hash, bool) {
		tbl := (^Boot_Image_Table)(user_data)
		if recipe_hash == tbl.c_builder_recipe {
			return tbl.c_builder_module, true
		}
		if recipe_hash == tbl.c_compiler_recipe {
			return tbl.c_compiler_module, true
		}
		return {}, false
	}

	state := new(Recipes_State, context.temp_allocator)
	store := new(pr.Memory_Private_Store, context.temp_allocator)
	state_init(state, pr.memory_private_store_port(store))
	harness := new(Entry_Harness, context.temp_allocator)

	cb_spec := new(pr.Recipe_Spec, context.temp_allocator)
	cb_spec^ = {builder_hash = pr.module_builder_hash(), output_kind = .Tree}
	cb_spec.inputs[0], _ = pr.recipe_input_make("module", .Tree, entry_test_hash("boot c_builder folder"))
	cb_spec.input_count = 1
	cb_recipe, _ := pr.recipe_hash(cb_spec)

	cc_spec := new(pr.Recipe_Spec, context.temp_allocator)
	cc_spec^ = {builder_hash = pr.module_builder_hash(), output_kind = .Tree}
	cc_spec.inputs[0], _ = pr.recipe_input_make("module", .Tree, entry_test_hash("boot c_compiler folder"))
	cc_spec.input_count = 1
	cc_recipe, _ := pr.recipe_hash(cc_spec)

	table := Boot_Image_Table{
		c_builder_recipe  = cb_recipe,
		c_builder_module  = entry_test_hash("boot c_builder bytes"),
		c_compiler_recipe = cc_recipe,
		c_compiler_module = entry_test_hash("boot c_compiler bytes"),
	}
	state.boot_image_realise = boot_lookup
	state.boot_image_user = &table
	state.remote_cache_fetch = entry_harness_fetch
	state.remote_cache_user = harness

	// 1. Top-level Build_Only on a module recipe must NOT use its Boot_Image realisation.
	top_build_only := build_recipe(state, cb_spec, .Build_Only, {}, nil, nil, nil, nil, harness)
	testing.expect_value(t, top_build_only.outcome, pr.Recipe_Build_Outcome.Refused)
	testing.expect_value(t, top_build_only.refusal, pr.Recipe_Refusal.Builder_Failed)

	// 2. Top-level Cache_Only hits Boot_Image with origin = .Boot_Image and zero signer.
	top_cache := build_recipe(state, cb_spec, .Cache_Only, {}, nil, nil, nil, nil, harness)
	testing.expect_value(t, top_cache.outcome, pr.Recipe_Build_Outcome.From_Cache)
	testing.expect_value(t, top_cache.refusal, pr.Recipe_Refusal.None)
	testing.expect_value(t, top_cache.signer_public_key, [32]u8{})
	prov, has_prov := query_provenance(state, cb_recipe)
	testing.expect(t, has_prov && prov.origin == .Boot_Image)
	testing.expect_value(t, harness.fetches, 0)

	// 3. Outer recipe (like collatz) in Build_Only resolves its builder and input
	//    entries from Boot_Image realisations with zero remote cache calls.
	outer := new(pr.Recipe_Spec, context.temp_allocator)
	outer.entry_names = new(pr.Entry_Name_Table, context.temp_allocator)
	entry_spec(outer, cb_recipe, "module", cc_recipe, "module")
	entry_module_tree(harness, "module", .Object, entry_test_hash("built collatz module"))
	built := build_recipe(state, outer, .Build_Only, {}, nil, entry_harness_invoke, nil, nil, harness)
	testing.expect_value(t, built.refusal, pr.Recipe_Refusal.None)
	testing.expect_value(t, built.outcome, pr.Recipe_Build_Outcome.Built_Locally)
	testing.expect_value(t, harness.saw_builder, table.c_builder_module)
	testing.expect_value(t, harness.saw_input, table.c_compiler_module)
	testing.expect_value(t, harness.fetches, 0)
}
