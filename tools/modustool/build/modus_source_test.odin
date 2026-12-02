#+build !freestanding
package build

import "core:fmt"
import "core:mem"
import "core:os"
import "core:strings"
import "core:testing"
import "modus:contract/blake3"
import "modus:contract/modus_source"
import "modus:contract/tree_hash"
import "modus:lex_evaluator"

@(test)
modus_source_resource_evaluates_all_application_lexicons_offline_and_filters_release :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)

	// Build a minimal module list containing the 4 C toolchain modules plus one test module.
	c_builder_bytes := transmute([]u8)string("fake c_builder module bytes")
	c_compiler_bytes := transmute([]u8)string("fake c_compiler module bytes")
	assemble_bytes := transmute([]u8)string("fake assemble module bytes")
	host_bytes := transmute([]u8)string("fake host module bytes")
	lonely_bytes := transmute([]u8)string("fake lonely test module bytes")
	all_mods := [?]Image_File{
		{name = "c_builder", file = c_builder_bytes},
		{name = "c_compiler", file = c_compiler_bytes},
		{name = "assemble", file = assemble_bytes},
		{name = "host", file = host_bytes},
		{name = "lonely", file = lonely_bytes},
	}

	encoded, enc_problem := modus_source_encode_for_modules(all_mods[:])
	testing.expect_value(t, enc_problem, "")
	if enc_problem != "" {
		return
	}
	hdr, val_ref := modus_source.validate(encoded)
	testing.expect_value(t, val_ref, modus_source.Refusal.None)
	testing.expect_value(t, hdr.realisation_count, u32(5))
	testing.expect(t, hdr.object_count > 100, "modus_source holds the reached source tree objects of catalog")

	// Filtering out the test module drops its realisation while keeping the 4 shipped modules.
	filtered, filter_problem := modus_source_filter_for_modules(encoded, all_mods[:4])
	testing.expect_value(t, filter_problem, "")
	f_hdr, f_ref := modus_source.validate(filtered)
	testing.expect_value(t, f_ref, modus_source.Refusal.None)
	testing.expect_value(t, f_hdr.realisation_count, u32(4))
	testing.expect_value(t, f_hdr.object_count, hdr.object_count)
	testing.expect_value(t, f_hdr.source_tree_root, hdr.source_tree_root)

	// Mutating one byte of modus_source must fail validation.
	corrupt := make([]u8, len(encoded), context.temp_allocator)
	copy(corrupt, encoded)
	corrupt[len(corrupt) - 1] ~= 0x80
	_, bad_ref := modus_source.validate(corrupt)
	testing.expect(t, bad_ref != .None, "mutating one byte of modus_source is refused")

	// Evaluate collatz, db_browser, and store_explorer using ONLY the objects
	// embedded inside modus_source (zero reads from the host repository tree).
	Offline_Loader :: struct {
		resource: []u8,
		pins_lex: string,
	}
	offline_data := Offline_Loader{resource = encoded, pins_lex = "{}\n"}
	offline_loader := lex_evaluator.Declaration_Loader{
		data = &offline_data,
		load_path = proc "contextless" (data: rawptr, path: string) -> (string, bool) {
			if path == "pins.lex" {
				return (^Offline_Loader)(data).pins_lex, true
			}
			return "", false
		},
		load_object = proc "contextless" (data: rawptr, kind: tree_hash.Tree_Entry_Kind, hash: blake3.Hash) -> ([]u8, bool) {
			ms_kind: modus_source.Object_Kind
			switch kind {
			case .Tree:
				ms_kind = .Tree_Node
			case .Object:
				ms_kind = .Blob
			case .Part:
				return nil, false
			}
			return modus_source.find_object((^Offline_Loader)(data).resource, ms_kind, hash)
		},
	}

	root_hex := hash_as_hexadecimal(hdr.source_tree_root)
	modus_override := fmt.tprintf("modus = declaration(blake3:%s)", root_hex)
	release_input :: "modus = github(\"sachahjkl/modus\", newest_tag = \"v{version}\")"

	workspace := new(lex_evaluator.Declaration_Workspace, context.temp_allocator)
	for name in ([?]string{"collatz", "db_browser", "store_explorer"}) {
		lex_path := fmt.tprintf("src/outside/lexicons/%s/lexicon.lex", name)
		raw_lex, read_err := os.read_entire_file(lex_path, context.temp_allocator)
		if !testing.expectf(t, read_err == nil, "read %s", lex_path) {
			continue
		}
		patched, _ := strings.replace_all(string(raw_lex), release_input, modus_override, context.temp_allocator)
		config := lex_evaluator.Declaration_Config{
			loader      = offline_loader,
			has_here    = true,
			here_hash   = blake3.hash(transmute([]u8)name),
			stack_bytes = 2 * 1024 * 1024,
		}
		scale: uint = 0
		result: lex_evaluator.Declaration_Result
		for {
			pools := lex_evaluator.declaration_pools_of_scale(scale)
			memory, _ := mem.alloc_bytes(lex_evaluator.declaration_workspace_bytes(pools), 64, context.temp_allocator)
			workspace^ = {}
			lex_evaluator.declaration_workspace_carve(workspace, memory, pools)
			result = lex_evaluator.declaration_evaluate(workspace, patched, "outputs.default", config)
			if !result.ok && result.failure_kind == .Pool_Exhausted {
				if next, grows := lex_evaluator.declaration_scale_after(workspace, scale); grows {
					scale = next
					continue
				}
			}
			break
		}
		unwrapped := lex_evaluator.unwrap_described(&workspace.evaluation, result.value)
		testing.expectf(t, result.ok && unwrapped.kind == .Recipe_Ref, "%s evaluates offline against modus_source alone: %v %q", name, result.failure_kind, result.detail)
		if name == "collatz" && result.ok {
			// Verify all 4 C tool module recipes resolve via Boot_Image realisations in modus_source.
			spec_recipe := workspace.evaluation.recipes[int(unwrapped.data)]
			builder_mod, has_builder := modus_source.find_realisation(encoded, spec_recipe.builder_hash)
			testing.expect(t, has_builder && builder_mod == blake3.hash(c_builder_bytes), "collatz builder resolves to c_builder in modus_source")
		}
	}
}
