#+build !freestanding
#+build !modus
package lex_evaluator

import "core:testing"
import "modus:contract/blake3"
import "modus:contract/declaration_eval"
import "modus:contract/plans_recipes"

@(private = "file")
test_described_eval :: proc(t: ^testing.T, source: string, field_path: string = "") -> (ws: ^Declaration_Workspace, backing: []u8, res: Declaration_Result) {
	pools := declaration_pools_of_scale(0)
	backing = make([]u8, declaration_workspace_bytes(pools) + 64)
	ws = new(Declaration_Workspace)
	aligned := (uintptr(raw_data(backing)) + 63) &~ uintptr(63)
	off := int(aligned - uintptr(raw_data(backing)))
	ok := declaration_workspace_carve(ws, backing[off:], pools)
	testing.expect(t, ok)
	res = declaration_evaluate(ws, source, field_path)
	return ws, backing, res
}

@(test)
described_recipe_hash_is_unchanged :: proc(t: ^testing.T) {
	builder_hex :: "blake3:0101010101010101010101010101010101010101010101010101010101010101"
	src_a := `described(recipe(module(` + builder_hex + `), { flag = described(1, { about = "First." }) }), { about = "Builds A." })`
	src_b := `described(recipe(module(` + builder_hex + `), { flag = described(1, { about = "Changed." }) }), { about = "Builds B differently." })`
	src_plain := `recipe(module(` + builder_hex + `), { flag = 1 })`

	ws_a, back_a, res_a := test_described_eval(t, src_a)
	defer { free(ws_a); delete(back_a) }
	testing.expect(t, res_a.ok)
	testing.expect_value(t, res_a.value.kind, Kind.Described)

	ws_b, back_b, res_b := test_described_eval(t, src_b)
	defer { free(ws_b); delete(back_b) }
	testing.expect(t, res_b.ok)
	testing.expect_value(t, res_b.value.kind, Kind.Described)

	ws_p, back_p, res_p := test_described_eval(t, src_plain)
	defer { free(ws_p); delete(back_p) }
	testing.expect(t, res_p.ok)
	testing.expect_value(t, res_p.value.kind, Kind.Recipe_Ref)

	hash_a := ws_a.evaluation.recipes[int(unwrap_described(&ws_a.evaluation, res_a.value).data)].recipe_hash
	hash_b := ws_b.evaluation.recipes[int(unwrap_described(&ws_b.evaluation, res_b.value).data)].recipe_hash
	hash_p := ws_p.evaluation.recipes[int(res_p.value.data)].recipe_hash
	testing.expect_value(t, hash_a, hash_p)
	testing.expect_value(t, hash_b, hash_p)

	// Serialized output of a described recipe converts via recipe_spec_of_output to the same hash.
	out_buf: [4096]u8
	written, ok := declaration_evaluate_to_buffer(ws_a, src_a, "", {}, out_buf[:])
	testing.expect(t, ok)
	spec: plans_recipes.Recipe_Spec
	out_hash, refusal := plans_recipes.recipe_spec_of_output(out_buf[:written], &spec)
	testing.expect_value(t, refusal, plans_recipes.Recipe_Refusal.None)
	testing.expect_value(t, out_hash, hash_p)
}

@(test)
described_nested_replaces_whole :: proc(t: ^testing.T) {
	src := `described(described(42, { about = "Old.", license = "MIT" }), { about = "New." })`
	ws, back, res := test_described_eval(t, src)
	defer { free(ws); delete(back) }
	testing.expect(t, res.ok)
	inner, desc, ok := described_parts(&ws.evaluation, res.value)
	testing.expect(t, ok)
	testing.expect_value(t, inner.kind, Kind.Integer)
	testing.expect_value(t, value_integer(inner), i64(42))

	about_v, aok := field_force(&ws.evaluation, desc, "about", 0)
	testing.expect(t, aok)
	testing.expect_value(t, value_text(&ws.evaluation, about_v), "New.")

	// Field from inner description must not be merged.
	_, has_license := field_force(&ws.evaluation, desc, "license", 0)
	testing.expect(t, !has_license)
}

@(test)
described_with_drops_description :: proc(t: ^testing.T) {
	src := `described({ x = 1, y = 2 }, { about = "A pair." }) with { x = 9 }`
	ws, back, res := test_described_eval(t, src)
	defer { free(ws); delete(back) }
	testing.expect(t, res.ok)
	testing.expect(t, res.value.kind != .Described)

	xv, xok := field_force(&ws.evaluation, res.value, "x", 0)
	testing.expect(t, xok)
	testing.expect_value(t, value_integer(xv), i64(9))
}

@(test)
described_transparent_in_uses :: proc(t: ^testing.T) {
	src := `let
	  rec = described({ n = described(40, { about = "Forty." }) }, { about = "Container." }),
	  add = described((x) => x + 2, { about = "Adds two." }),
	in add(rec.n)`
	ws, back, res := test_described_eval(t, src)
	defer { free(ws); delete(back) }
	testing.expect(t, res.ok)
	testing.expect_value(t, res.value.kind, Kind.Integer)
	testing.expect_value(t, value_integer(res.value), i64(42))
}

@(test)
source_provenance_rules :: proc(t: ^testing.T) {
	// github_release without provenance is refused.
	ws1, back1, res1 := test_described_eval(t, `github_release("owner/repo", tag = "v1", file = "tool.tar.gz")`)
	defer { free(ws1); delete(back1) }
	testing.expect(t, !res1.ok)

	// github_release with provenance succeeds.
	ws2, back2, res2 := test_described_eval(t, `github_release("owner/repo", tag = "v1", file = "tool.tar.gz", provenance = .Native_Code)`)
	defer { free(ws2); delete(back2) }
	testing.expect(t, res2.ok)
	pv2, pv2_ok := field_force(&ws2.evaluation, res2.value, "provenance", 0)
	testing.expect(t, pv2_ok)
	testing.expect_value(t, member_name_of(&ws2.evaluation, pv2), "Native_Code")

	// archive without provenance is refused.
	ws3, back3, res3 := test_described_eval(t, `archive("https://example.com/a.tar.gz")`)
	defer { free(ws3); delete(back3) }
	testing.expect(t, !res3.ok)

	// archive with provenance succeeds.
	ws4, back4, res4 := test_described_eval(t, `archive("https://example.com/a.tar.gz", provenance = .Source)`)
	defer { free(ws4); delete(back4) }
	testing.expect(t, res4.ok)

	// github defaults provenance to .Source.
	ws5, back5, res5 := test_described_eval(t, `github("sachahjkl/modus", branch = "main")`)
	defer { free(ws5); delete(back5) }
	testing.expect(t, res5.ok)
	pv5, pv5_ok := field_force(&ws5.evaluation, res5.value, "provenance", 0)
	testing.expect(t, pv5_ok)
	testing.expect_value(t, member_name_of(&ws5.evaluation, pv5), "Source")

	// github with unknown provenance is refused.
	ws6, back6, res6 := test_described_eval(t, `github("sachahjkl/modus", provenance = .Unknown_Kind)`)
	defer { free(ws6); delete(back6) }
	testing.expect(t, !res6.ok)

	// Ensure unused import check stays clean.
	_ = blake3.HASH_SIZE
	_ = declaration_eval.Value_Tag.Described
}
