#+build !freestanding
package machine

import "base:runtime"
import "core:fmt"
import "core:mem"
import "core:strings"
import "core:testing"
import "lex:lex_evaluator"
import "modus:contract/blake3"
import "modus:contract/tree_hash"
import "modustool:foundation"

// Evaluates `src/bootstrap/lexicon.lex` against this repository source tree:
// verifies `outputs.default` yields a deterministic content-addressed Recipe_Ref
// sensitive to any change in `here()`, verifies `outputs.chain` exposes all 7
// stages (`hex0`, `hex1`, `hex2`, `m0`, `chibicc`, `formula`, `modus`), and
// checks bootstrap cache scenario placeholder expansion and refusals.
@(test)
bootstrap_lexicon_evaluates_and_cache_scenarios_expand :: proc(t: ^testing.T) {
	// 1. Placeholder expansion refuses missing bindings and expands full bindings.
	_, bad_ok := bootstrap_cache_expand_steps(scenario_bootstrap_cache_builder[:], {})
	testing.expect(t, !bad_ok, "bootstrap_cache_expand_steps must refuse empty bindings")

	sample := Bootstrap_Cache_Bindings{
		cache_server_key     = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
		cache_signer_key     = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
		cache_publisher_seed = "cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc",
		bootstrap_here       = "dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd",
		bootstrap_recipe     = "eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee",
	}
	b_steps, b_ok := bootstrap_cache_expand_steps(scenario_bootstrap_cache_builder[:], sample)
	testing.expect(t, b_ok && len(b_steps) == len(scenario_bootstrap_cache_builder))
	defer bootstrap_cache_steps_free(b_steps)
	for step in b_steps {
		testing.expectf(t, !strings.contains_rune(step.text, '{'), "unexpanded builder placeholder in %q", step.text)
	}
	c_steps, c_ok := bootstrap_cache_expand_steps(scenario_bootstrap_cache_consumer[:], sample)
	testing.expect(t, c_ok && len(c_steps) == len(scenario_bootstrap_cache_consumer))
	defer bootstrap_cache_steps_free(c_steps)
	for step in c_steps {
		testing.expectf(t, !strings.contains_rune(step.text, '{'), "unexpanded consumer placeholder in %q", step.text)
	}

	// 2. Read `src/bootstrap/` lexicon tree and evaluate `outputs.default`.
	objs, trees, _, read_ok := tutorial_read_lexicon_tree(BOOTSTRAP_LEXICON_DIR)
	if !testing.expect(t, read_ok, "src/bootstrap lexicon tree must read cleanly") {
		return
	}
	defer tutorial_free_lexicon_tree(objs, trees)

	lexicon_lex, pins_lex, on_src := tutorial_objects_on_this_source(objs)
	if !testing.expect(t, on_src, "src/bootstrap/lexicon.lex must name the modus release input") {
		return
	}
	here_hash, hash_ok := tutorial_tree_hash_of(objs, trees)
	if !testing.expect(t, hash_ok, "src/bootstrap tree hash must compute cleanly") {
		return
	}
	recipe_1, r1_ok := tutorial_evaluate_lexicon_recipe(lexicon_lex, pins_lex, here_hash)
	recipe_2, r2_ok := tutorial_evaluate_lexicon_recipe(lexicon_lex, pins_lex, here_hash)
	if !testing.expect(t, r1_ok && r2_ok, "src/bootstrap/lexicon.lex outputs.default must evaluate to a Recipe_Ref") {
		return
	}
	testing.expect(t, recipe_1 == recipe_2, "bootstrap lexicon recipe hash must be deterministic")

	// Flipping one byte of here_hash must produce a distinct recipe hash.
	changed_here := here_hash
	changed_here[0] ~= 0x01
	recipe_changed, rc_ok := tutorial_evaluate_lexicon_recipe(lexicon_lex, pins_lex, changed_here)
	testing.expect(t, rc_ok && recipe_changed != recipe_1, "changing any byte of src/bootstrap must change its recipe hash")

	// 3. Evaluate `outputs.chain` and verify all 7 bootstrap stages resolve cleanly.
	tree, tree_problem := foundation.source_tree_read()
	if !testing.expectf(t, tree_problem == "", "source_tree_read failed: %s", tree_problem) {
		return
	}
	Loader_Ctx :: struct {
		pins_lex: string,
		tree:     ^foundation.Source_Tree,
	}
	ctx := Loader_Ctx{pins_lex = pins_lex, tree = tree}
	loader := lex_evaluator.Declaration_Loader{
		data = &ctx,
		load_path = proc "contextless" (data: rawptr, path: string) -> (string, bool) {
			s := (^Loader_Ctx)(data)
			if path == "pins.lex" {
				return s.pins_lex, true
			}
			return "", false
		},
		load_object = proc "contextless" (data: rawptr, kind: tree_hash.Tree_Entry_Kind, hash: blake3.Hash) -> ([]u8, bool) {
			context = runtime.default_context()
			return foundation.source_tree_object((^Loader_Ctx)(data).tree, kind, hash)
		},
	}
	config := lex_evaluator.Declaration_Config{
		loader      = loader,
		has_here    = true,
		here_hash   = here_hash,
		stack_bytes = 2 * 1024 * 1024,
	}
	workspace := new(lex_evaluator.Declaration_Workspace)
	defer free(workspace)
	stage_fields := [7]string{
		"outputs.chain.hex0.builder",
		"outputs.chain.hex1.built_by",
		"outputs.chain.hex2.built_by",
		"outputs.chain.m0.built_by",
		"outputs.chain.chibicc.compiler",
		"outputs.chain.formula.built_by",
		"outputs.chain.modus.host",
	}
	for field_path in stage_fields {
		scale: uint = 0
		evaluated := false
		for {
			pools := lex_evaluator.declaration_pools_of_scale(scale)
			memory, alloc_err := mem.alloc_bytes(lex_evaluator.declaration_workspace_bytes(pools), 64)
			if alloc_err != nil {
				break
			}
			defer delete(memory)
			workspace^ = {}
			lex_evaluator.declaration_workspace_carve(workspace, memory, pools)
			res := lex_evaluator.declaration_evaluate(workspace, lexicon_lex, field_path, config)
			if !res.ok && res.failure_kind == .Pool_Exhausted {
				if next, grows := lex_evaluator.declaration_scale_after(workspace, scale); grows {
					scale = next
					continue
				}
			}
			testing.expectf(t, res.ok, "field %s failed to evaluate (%v %q)", field_path, res.failure_kind, res.detail)
			evaluated = res.ok
			break
		}
		testing.expectf(t, evaluated, "field %s did not evaluate", field_path)
	}

	here_hex := tutorial_hex_of(here_hash)
	defer delete(here_hex)
	recipe_hex := tutorial_hex_of(recipe_1)
	defer delete(recipe_hex)
	fmt.printfln("bootstrap lexicon evaluated cleanly: here=%s recipe=%s", here_hex, recipe_hex)
}
