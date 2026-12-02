#+build !freestanding
package build

import "base:runtime"
import "core:fmt"
import "core:mem"
import "core:os"
import "core:path/filepath"
import "core:slice"
import "core:testing"
import "internal:recipes/recipes_core"
import "modus:contract/blake3"
import "modus:contract/object_cache"
import pr "modus:contract/plans_recipes"
import "modus:contract/tree_hash"
import "modus:lex_evaluator"
import "modustool:foundation"

// The lexicon of modus over the tree of this repository
// (src/md/features/module_descriptions.md, "One recipe for each module";
// src/md/features/lexicon_inputs.md, decision 11): the inputs that a lexicon
// must refuse come first, then a catalog whose descriptions are wrong, then
// the successes: one recipe for each module, the lexicons of the repository
// through the lexicon of modus, and a lexicon that needs four modules
// realises those four and no other.

// The folder of the files of the root and of the trees of the evaluation.
@(private = "file")
Tree_Loader :: struct {
	folder:   string,
	tree:     ^foundation.Source_Tree,
	pins:     string, // The pins.lex of the folder, in place of its file.
	has_pins: bool,
}

@(private = "file")
tree_loader :: proc(data: ^Tree_Loader) -> lex_evaluator.Declaration_Loader {
	return {
		data = data,
		load_path = proc "contextless" (data: rawptr, path: string) -> (string, bool) {
			context = runtime.default_context()
			loader := (^Tree_Loader)(data)
			if path == "pins.lex" && loader.has_pins {
				return loader.pins, true
			}
			full, _ := filepath.join({loader.folder, path}, context.temp_allocator)
			bytes, error := os.read_entire_file(full, context.temp_allocator)
			return string(bytes), error == nil
		},
		load_object = proc "contextless" (data: rawptr, kind: tree_hash.Tree_Entry_Kind, hash: blake3.Hash) -> ([]u8, bool) {
			context = runtime.default_context()
			return foundation.source_tree_object((^Tree_Loader)(data).tree, kind, hash)
		},
	}
}

// evaluate_on evaluates source over the tree of loader, with the pools of
// the scale that it needs, and gives the workspace that holds its values.
@(private = "file")
evaluate_on :: proc(source, field: string, loader: ^Tree_Loader, here: blake3.Hash) -> (result: lex_evaluator.Declaration_Result, workspace: ^lex_evaluator.Declaration_Workspace) {
	config := lex_evaluator.Declaration_Config{loader = tree_loader(loader), has_here = true, here_hash = here, stack_bytes = 2 * 1024 * 1024}
	scale: uint = 0
	for {
		workspace = new(lex_evaluator.Declaration_Workspace, context.temp_allocator)
		pools := lex_evaluator.declaration_pools_of_scale(scale)
		memory, _ := mem.alloc_bytes(lex_evaluator.declaration_workspace_bytes(pools), 64, context.temp_allocator)
		lex_evaluator.declaration_workspace_carve(workspace, memory, pools)
		result = lex_evaluator.declaration_evaluate(workspace, source, field, config)
		if !result.ok && result.failure_kind == .Pool_Exhausted {
			if next, grows := lex_evaluator.declaration_scale_after(workspace, scale); grows {
				scale = next
				continue
			}
		}
		return result, workspace
	}
}

@(private = "file")
hash_literal :: proc(hash: blake3.Hash) -> string {
	return fmt.tprintf("blake3:%s", hash_as_hexadecimal(hash))
}

@(private = "file")
repository_tree :: proc(t: ^testing.T) -> ^foundation.Source_Tree {
	tree, problem := foundation.source_tree_read()
	testing.expectf(t, problem == "", "the tree of the repository: %s", problem)
	return tree
}

@(private = "file")
COLLATZ_FOLDER :: "src/outside/lexicons/collatz"

// A lexicon of the repository standalone: its pin names a release whose tree
// the host does not hold; no pin, a pin of a tree that no source gives, and
// a tree whose lexicon has no catalog are each refused. A pin of the tree
// of this source gives the recipe that the lexicon of modus gives.
@(test)
a_lexicon_of_the_repository_refuses_a_pin_that_gives_no_catalog :: proc(t: ^testing.T) {
	tree := repository_tree(t)
	if tree == nil {
		return
	}
	lexicon_bytes, _ := os.read_entire_file(COLLATZ_FOLDER + "/lexicon.lex", context.temp_allocator)
	lexicon := string(lexicon_bytes)
	here, _ := foundation.source_tree_folder_hash(tree, COLLATZ_FOLDER)

	// The pinned release: a tree that the host does not hold.
	pinned := Tree_Loader{folder = COLLATZ_FOLDER, tree = tree}
	result, _ := evaluate_on(lexicon, "outputs.default", &pinned, here)
	testing.expectf(t, !result.ok && result.failure_kind == .Tree_Absent, "the pinned release: %v %q", result.failure_kind, result.detail)

	// No pin.
	no_pin := Tree_Loader{folder = COLLATZ_FOLDER, tree = tree, pins = "{}\n", has_pins = true}
	result, _ = evaluate_on(lexicon, "outputs.default", &no_pin, here)
	testing.expectf(t, !result.ok && result.failure_kind == .Input_Not_Pinned && result.detail == "modus", "no pin: %v %q", result.failure_kind, result.detail)

	// A pin whose tree is the tree of this source with one bit changed: no
	// source gives a tree of that hash, whatever its commit says.
	changed := tree.root
	changed[0] ~= 1
	pin_of :: proc(tree: blake3.Hash) -> string {
		return fmt.tprintf("{{\n  modus = {{\n    address = \"https://github.com/sachahjkl/modus\",\n    commit = \"574e1e8a27859a3df6adeb6920856e7ea1616a5f\",\n    tree = %s,\n    version = \"0.117.0\",\n  }},\n}}\n", hash_literal(tree))
	}
	wrong := Tree_Loader{folder = COLLATZ_FOLDER, tree = tree, pins = pin_of(changed), has_pins = true}
	result, _ = evaluate_on(lexicon, "outputs.default", &wrong, here)
	testing.expectf(t, !result.ok && result.failure_kind == .Tree_Absent && result.detail == hash_literal(changed), "a pin of no tree: %v %q", result.failure_kind, result.detail)

	// A pin of a tree whose lexicon gives no catalog: the tree of collatz.
	no_catalog := Tree_Loader{folder = COLLATZ_FOLDER, tree = tree, pins = pin_of(here), has_pins = true}
	result, _ = evaluate_on(lexicon, "outputs.default", &no_catalog, here)
	testing.expectf(t, !result.ok && result.failure_kind == .Field_Unknown, "a tree with no catalog: %v %q", result.failure_kind, result.detail)

	// The success: a pin of the tree of this source gives the recipe of the
	// lexicon of modus, which overrides the input with that same tree.
	this_source := Tree_Loader{folder = COLLATZ_FOLDER, tree = tree, pins = pin_of(tree.root), has_pins = true}
	pinned_result, pinned_workspace := evaluate_on(lexicon, "outputs.default", &this_source, here)
	pinned_val := lex_evaluator.unwrap_described(&pinned_workspace.evaluation, pinned_result.value)
	testing.expectf(t, pinned_result.ok && pinned_val.kind == .Recipe_Ref, "a pin of this source: %v %q", pinned_result.failure_kind, pinned_result.detail)
	root := Tree_Loader{folder = ".", tree = tree}
	through_root, root_workspace := evaluate_on("declaration(here()).lexicons.collatz.default", "", &root, tree.root)
	through_val := lex_evaluator.unwrap_described(&root_workspace.evaluation, through_root.value)
	testing.expectf(t, through_root.ok && through_val.kind == .Recipe_Ref, "collatz through the lexicon of modus: %v %q", through_root.failure_kind, through_root.detail)
	if pinned_result.ok && through_root.ok {
		testing.expect(t, pinned_workspace.evaluation.recipes[int(pinned_val.data)].recipe_hash == root_workspace.evaluation.recipes[int(through_val.data)].recipe_hash, "the pin and the override of one tree give one recipe")
	}
}

// A small tree with the lexicon of modus and the module descriptions that a
// case gives, in a folder of the build.
@(private = "file")
catalog_tree_of :: proc(t: ^testing.T, name: string, descriptions: []string) -> ^foundation.Source_Tree {
	folder := fmt.tprintf("%s/test_catalog_%s_%d", foundation.BUILD_FOLDER, name, os.get_pid())
	if !foundation.reset_folder(folder) {
		testing.fail_now(t, "the folder of the test tree was not made")
	}
	write :: proc(folder, path, text: string) {
		full, _ := filepath.join({folder, path}, context.temp_allocator)
		os.make_directory_all(filepath.dir(full))
		_ = os.write_entire_file(full, transmute([]u8)text)
	}
	lexicon, _ := os.read_entire_file("lexicon.lex", context.temp_allocator)
	write(folder, "lexicon.lex", string(lexicon))
	for path in ([?]string{"src/library/a.odin", "src/runtime/a.asm", "tools/modustool/main.odin", "src/modulus/main.odin"}) {
		write(folder, path, "package a\n")
	}
	// A folder of each group with no description, which the catalog skips.
	for group in ([?]string{"system", "applications", "libraries", "demonstrations", "tests"}) {
		write(folder, fmt.tprintf("src/modules/%s/notes/README", group), "no module\n")
	}
	write(folder, "src/modulus/module.lex", "{ name = \"kernel\", about = \"The kernel\", form = .Kernel, placement = .Boot_Volume }\n")
	write(folder, "src/bootstrap/hex0/module.lex", "{ name = \"hex0\", about = \"The bootstrap seed\", form = .Callable, category = .Service, target = .Hex0 }\n")
	for description, index in descriptions {
		write(folder, fmt.tprintf("src/modules/system/m%d/module.lex", index), description)
		write(folder, fmt.tprintf("src/modules/system/m%d/main.odin", index), fmt.tprintf("package m%d\n", index))
	}
	tree, problem := foundation.source_tree_of_folder(folder)
	testing.expectf(t, problem == "", "the test tree: %s", problem)
	return tree
}

@(private = "file")
module_recipe_hash :: proc(t: ^testing.T, tree: ^foundation.Source_Tree, name: string, loc := #caller_location) -> (hash: blake3.Hash, result: lex_evaluator.Declaration_Result) {
	loader := Tree_Loader{folder = tree.folder, tree = tree}
	workspace: ^lex_evaluator.Declaration_Workspace
	result, workspace = evaluate_on(fmt.tprintf("declaration(here()).catalog.modules.%s", name), "", &loader, tree.root)
	if result.ok && result.value.kind == .Recipe_Ref {
		hash = workspace.evaluation.recipes[int(result.value.data)].recipe_hash
	}
	return
}

// The descriptions that the catalog refuses: an import that names no
// module, a cycle of imports, and two descriptions with one name. Then a
// change in the folder of one module changes its recipe and the recipe of
// each importer, and no other.
@(test)
the_catalog_refuses_wrong_descriptions_and_rekeys_what_a_change_reaches :: proc(t: ^testing.T) {
	description :: proc(name: string, imports: string) -> string {
		return fmt.tprintf("{{ name = \"%s\", about = \"A module\", form = .Process, category = .Service, imports = [%s] }}\n", name, imports)
	}
	unknown := catalog_tree_of(t, "unknown_import", {description("a", "\"nope\"")})
	_, result := module_recipe_hash(t, unknown, "a")
	testing.expectf(t, !result.ok && result.failure_kind == .Field_Unknown && result.detail == "nope", "an import of no module: %v %q", result.failure_kind, result.detail)

	cycle := catalog_tree_of(t, "import_cycle", {description("a", "\"b\""), description("b", "\"a\"")})
	_, result = module_recipe_hash(t, cycle, "a")
	testing.expectf(t, !result.ok && result.failure_kind == .Cycle_Detected, "a cycle of imports: %v %q", result.failure_kind, result.detail)

	twice := catalog_tree_of(t, "name_twice", {description("a", ""), description("a", "")})
	_, result = module_recipe_hash(t, twice, "a")
	testing.expectf(t, !result.ok && result.failure_kind == .Type_Error, "one name twice: %v %q", result.failure_kind, result.detail)

	// The successes: a imports b; c imports nothing.
	base := catalog_tree_of(t, "base", {description("a", "\"b\""), description("b", ""), description("c", "")})
	a_hash, a_result := module_recipe_hash(t, base, "a")
	testing.expectf(t, a_result.ok, "the recipe of a: %v %q", a_result.failure_kind, a_result.detail)
	b_hash, _ := module_recipe_hash(t, base, "b")
	c_hash, _ := module_recipe_hash(t, base, "c")
	testing.expect(t, a_hash != b_hash && b_hash != c_hash, "three modules, three recipes")
	// One byte more in the folder of b: b and its importer a change, c not.
	changed_folder := fmt.tprintf("%s/src/modules/system/m1/main.odin", base.folder)
	_ = os.write_entire_file(changed_folder, transmute([]u8)string("package m1 \n"))
	changed, _ := foundation.source_tree_of_folder(base.folder)
	a_after, _ := module_recipe_hash(t, changed, "a")
	b_after, _ := module_recipe_hash(t, changed, "b")
	c_after, _ := module_recipe_hash(t, changed, "c")
	testing.expect(t, b_after != b_hash, "a change in the folder of b changes its recipe")
	testing.expect(t, a_after != a_hash, "and the recipe of its importer a")
	testing.expect(t, c_after == c_hash, "and not the recipe of c")
}

// The catalog of this repository has one recipe for each module that the
// tool reads, under the name of its description.
@(test)
the_catalog_of_modus_has_one_recipe_for_each_module :: proc(t: ^testing.T) {
	tree := repository_tree(t)
	if tree == nil {
		return
	}
	descriptions, problem := foundation.module_descriptions_read()
	testing.expectf(t, problem.refusal == .None, "the module descriptions: %v", problem)
	names := make([dynamic]string, context.temp_allocator)
	for description in descriptions {
		append(&names, description.name)
	}
	slice.sort(names[:])
	root := Tree_Loader{folder = ".", tree = tree}
	result, workspace := evaluate_on("fields(declaration(here()).catalog.modules)", "", &root, tree.root)
	testing.expectf(t, result.ok && result.value.kind == .List, "the names of the catalog: %v %q", result.failure_kind, result.detail)
	if !result.ok {
		return
	}
	items := lex_evaluator.list_items_of(&workspace.evaluation, result.value)
	testing.expect_value(t, len(items), len(names))
	for item, index in items {
		if index < len(names) {
			testing.expect_value(t, lex_evaluator.value_text(&workspace.evaluation, item), names[index])
		}
	}
}

// The recipes that a cache gives in the test of the realisations: the
// module recipes of the catalog, each with an output { module }.
@(private = "file")
Realisation_Count :: struct {
	module_recipes: map[blake3.Hash]blake3.Hash, // The module file of each module recipe.
	fetched:        [dynamic]blake3.Hash,
	builder_seen:   blake3.Hash,
}

@(private = "file")
count_fetch :: proc "contextless" (state: ^recipes_core.Recipes_State, expected_kind: object_cache.Cache_Object_Kind, recipe_hash: blake3.Hash, policy: object_cache.Substitution_Policy, out_realisation: ^object_cache.Realisation_Record, out_length: ^u64, user_data: rawptr) -> (bool, pr.Recipe_Refusal) {
	context = runtime.default_context()
	count := (^Realisation_Count)(user_data)
	module_file, known := count.module_recipes[recipe_hash]
	if !known {
		return false, .None
	}
	append(&count.fetched, recipe_hash)
	entry, _ := tree_hash.tree_entry_make(.Object, "module", module_file)
	node: [tree_hash.HEADER_SIZE + tree_hash.ENTRY_SIZE_MOST]u8
	written, _ := tree_hash.tree_encode([]tree_hash.Tree_Entry{entry}, node[:])
	output, _ := tree_hash.tree_hash(node[:written])
	name := pr.blob_object_name(output)
	_ = pr.private_store_write(&state.store, pr.private_object_name_text(&name), node[:written])
	out_realisation^ = {recipe_hash = recipe_hash, output_hash = output, output_kind = .Tree}
	out_length^ = u64(written)
	return true, .None
}

@(private = "file")
count_build :: proc "contextless" (sandbox: ^pr.Builder_Sandbox_Spec, out: []u8, user_data: rawptr) -> ([]u8, bool) {
	(^Realisation_Count)(user_data).builder_seen = sandbox.builder_hash
	entry, _ := tree_hash.tree_entry_make(.Object, "module", blake3.hash(transmute([]u8)string("the module of collatz")))
	written, _ := tree_hash.tree_encode([]tree_hash.Tree_Entry{entry}, out)
	return out[:written], true
}

// Each lexicon of the repository evaluates through the lexicon of modus.
// collatz needs four modules, the C tools: its evaluation forces their four
// module recipes of all the catalog, and its build realises those four and
// builds collatz alone.
@(test)
a_lexicon_that_needs_four_modules_realises_those_four :: proc(t: ^testing.T) {
	tree := repository_tree(t)
	if tree == nil {
		return
	}
	root := Tree_Loader{folder = ".", tree = tree}
	for name in ([?]string{"collatz", "db_browser", "store_explorer"}) {
		result, ws := evaluate_on(fmt.tprintf("declaration(here()).lexicons.%s.default", name), "", &root, tree.root)
		val := lex_evaluator.unwrap_described(&ws.evaluation, result.value)
		testing.expectf(t, result.ok && val.kind == .Recipe_Ref, "%s through the lexicon of modus: %v %q", name, result.failure_kind, result.detail)
	}

	source := "declaration(here()).lexicons.collatz.default"
	result, workspace := evaluate_on(source, "", &root, tree.root)
	if !testing.expectf(t, result.ok, "collatz: %v %q", result.failure_kind, result.detail) {
		return
	}
	collatz_val := lex_evaluator.unwrap_described(&workspace.evaluation, result.value)
	forced := 0
	for index in 0 ..< workspace.evaluation.recipe_count {
		recipe := workspace.evaluation.recipes[index]
		if recipe.builder_hash == pr.module_builder_hash() && len(recipe.entry_name) == 0 {
			forced += 1
		}
	}
	testing.expect_value(t, forced, 4)

	// The module recipes of the catalog, each with a module file of its own.
	count := new(Realisation_Count, context.temp_allocator)
	count.module_recipes = make(map[blake3.Hash]blake3.Hash, context.temp_allocator)
	count.fetched = make([dynamic]blake3.Hash, context.temp_allocator)
	for name in ([?]string{"c_builder", "c_compiler", "assemble", "host", "console", "text_rendering", "compositor"}) {
		module_result, module_workspace := evaluate_on(fmt.tprintf("declaration(here()).catalog.modules.%s", name), "", &root, tree.root)
		testing.expectf(t, module_result.ok, "the recipe of %s: %v", name, module_result.failure_kind)
		if module_result.ok {
			count.module_recipes[module_workspace.evaluation.recipes[int(module_result.value.data)].recipe_hash] = blake3.hash(transmute([]u8)name)
		}
	}

	output := make([]u8, 1 << 20, context.temp_allocator)
	config := lex_evaluator.Declaration_Config{loader = tree_loader(&root), has_here = true, here_hash = tree.root, stack_bytes = 2 * 1024 * 1024}
	written, fits := lex_evaluator.declaration_evaluate_to_buffer(workspace, source, "", config, output)
	testing.expect(t, fits)
	registry := new(recipes_core.Recipe_Registry, context.temp_allocator)
	spec := new(pr.Recipe_Spec, context.temp_allocator)
	spec.entry_names = new(pr.Entry_Name_Table, context.temp_allocator)
	spec.entry_names.arena = make([]pr.Entry_Name, pr.RING_ENTRY_NAMES_MOST - pr.ENTRY_NAMES_INLINE, context.temp_allocator)
	recipe, register_refusal := recipes_core.register_evaluation(registry, output[:written], spec)
	testing.expect_value(t, register_refusal, pr.Recipe_Refusal.None)
	testing.expect(t, recipe == workspace.evaluation.recipes[int(collatz_val.data)].recipe_hash, "the service registers the hash of the evaluator")
	testing.expect_value(t, spec.builder_source, pr.Recipe_Input_Source.Output_Entry)

	state := new(recipes_core.Recipes_State, context.temp_allocator)
	store := new(pr.Memory_Private_Store, context.temp_allocator)
	recipes_core.state_init(state, pr.memory_private_store_port(store))
	state.remote_cache_fetch = count_fetch
	state.remote_cache_user = count
	// Build_Only must not contact remote cache for missing input realisations.
	build_only := recipes_core.build_recipe(state, spec, .Build_Only, {}, nil, count_build, nil, nil, count)
	testing.expect_value(t, build_only.refusal, pr.Recipe_Refusal.Input_Absent)
	testing.expect_value(t, len(count.fetched), 0)
	// Prefer_Cache realises the four tool recipes from remote cache and builds collatz locally.
	built := recipes_core.build_recipe(state, spec, .Prefer_Cache, {}, nil, count_build, nil, nil, count)
	testing.expect_value(t, built.refusal, pr.Recipe_Refusal.None)
	testing.expect_value(t, built.outcome, pr.Recipe_Build_Outcome.Built_Locally)
	testing.expect_value(t, len(count.fetched), 4)
	testing.expect(t, count.builder_seen == blake3.hash(transmute([]u8)string("c_builder")), "the builder is the module file of c_builder")
}
