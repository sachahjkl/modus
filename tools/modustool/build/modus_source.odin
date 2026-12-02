#+build !freestanding
package build

import "base:runtime"
import "core:fmt"
import "core:mem"
import "core:slice"
import "core:strings"
import "modus:contract/blake3"
import "modus:contract/declaration_eval"
import "modus:contract/modus_source"
import "modus:contract/tree_hash"
import "modus:lex_evaluator"
import "modustool:foundation"

// Host-side builder for the boot-image resource `modus_source`
// (src/md/features/lexicon_inputs.md, "The catalog of modus is an output of
// the lexicon of modus"): evaluates `declaration(here()).catalog.modules`
// over the repository source tree with a recording loader to capture every
// reached tree node and `.lex` blob and every module recipe hash, then packs
// the resource with the unsigned Boot_Image realisations of the modules
// shipped in a given boot image.

Catalog_Source_Snapshot :: struct {
	source_tree_root: blake3.Hash,
	module_recipes:   map[string]blake3.Hash,
	objects:          []modus_source.Object_Entry,
}

@(private = "file")
cached_catalog_snapshot: ^Catalog_Source_Snapshot

@(private = "file")
Modus_Source_Object_Key :: struct {
	kind: modus_source.Object_Kind,
	hash: blake3.Hash,
}

@(private = "file")
Recording_Loader_State :: struct {
	tree:     ^foundation.Source_Tree,
	recorded: map[Modus_Source_Object_Key][]u8,
}

@(private = "file")
hash_less :: proc(a, b: blake3.Hash) -> bool {
	for i in 0 ..< blake3.HASH_SIZE {
		if a[i] != b[i] {
			return a[i] < b[i]
		}
	}
	return false
}

@(private = "file")
object_entry_less :: proc(a, b: modus_source.Object_Entry) -> bool {
	if a.kind != b.kind {
		return a.kind < b.kind
	}
	return hash_less(a.hash, b.hash)
}

@(private = "file")
realisation_entry_less :: proc(a, b: modus_source.Realisation_Entry) -> bool {
	return hash_less(a.recipe_hash, b.recipe_hash)
}

// catalog_source_snapshot computes (once per process) the repository source
// tree root, every module recipe hash from `lexicon.lex`, and the exact sorted
// set of tree nodes and file blobs reached by evaluating `catalog.modules`.
catalog_source_snapshot :: proc() -> (snapshot: ^Catalog_Source_Snapshot, problem: string) {
	if cached_catalog_snapshot != nil {
		return cached_catalog_snapshot, ""
	}
	tree, tree_problem := foundation.source_tree_read()
	if tree_problem != "" {
		return nil, fmt.tprintf("modus_source: cannot read repository source tree: %s", tree_problem)
	}
	context.allocator = runtime.heap_allocator()
	recorder := Recording_Loader_State {
		tree     = tree,
		recorded = make(map[Modus_Source_Object_Key][]u8),
	}
	defer delete(recorder.recorded)

	loader := lex_evaluator.Declaration_Loader {
		data = &recorder,
		load_object = proc "contextless" (data: rawptr, kind: tree_hash.Tree_Entry_Kind, hash: blake3.Hash) -> ([]u8, bool) {
			context = runtime.default_context()
			rec := (^Recording_Loader_State)(data)
			bytes, found := foundation.source_tree_object(rec.tree, kind, hash)
			if !found {
				return nil, false
			}
			ms_kind: modus_source.Object_Kind
			switch kind {
			case .Tree:
				ms_kind = .Tree_Node
			case .Object:
				ms_kind = .Blob
			case .Part:
				return nil, false
			}
			key := Modus_Source_Object_Key{kind = ms_kind, hash = hash}
			if key not_in rec.recorded {
				rec.recorded[key] = bytes
			}
			return bytes, true
		},
	}

	config := lex_evaluator.Declaration_Config {
		loader      = loader,
		has_here    = true,
		here_hash   = tree.root,
		stack_bytes = 2 * 1024 * 1024,
	}
	workspace := new(lex_evaluator.Declaration_Workspace)
	defer free(workspace)

	output_buf := make([]u8, 4 * 1024 * 1024)
	defer delete(output_buf)
	written := 0
	fits := false
	memory: []u8
	defer delete(memory)

	scale: uint = 0
	for {
		delete(memory)
		pools := lex_evaluator.declaration_pools_of_scale(scale)
		alloc_err: runtime.Allocator_Error
		memory, alloc_err = mem.alloc_bytes(lex_evaluator.declaration_workspace_bytes(pools), 64)
		if alloc_err != nil {
			return nil, "modus_source: out of memory allocating declaration workspace"
		}
		workspace^ = {}
		lex_evaluator.declaration_workspace_carve(workspace, memory, pools)
		written, fits = lex_evaluator.declaration_evaluate_to_buffer(workspace, "declaration(here()).catalog.modules", "", config, output_buf)
		next, grows := lex_evaluator.declaration_scale_after(workspace, scale)
		if !grows {
			break
		}
		scale = next
	}
	if !fits {
		return nil, "modus_source: catalog.modules output exceeded staging buffer"
	}
	header, reader, hdr_ref := declaration_eval.output_read_header(output_buf[:written])
	if hdr_ref != .None {
		return nil, fmt.tprintf("modus_source: catalog.modules output header invalid (%v)", hdr_ref)
	}
	if header.status != .Ok {
		detail, _ := declaration_eval.output_read_string(&reader)
		return nil, fmt.tprintf("modus_source: catalog.modules evaluation failed (%v %q)", header.failure_kind, detail)
	}
	root_tag, tag_ref := declaration_eval.output_read_tag(&reader)
	if tag_ref != .None || root_tag != .Record {
		return nil, fmt.tprintf("modus_source: catalog.modules is not a record (%v)", root_tag)
	}
	field_count, count_ref := declaration_eval.output_read_u32(&reader)
	if count_ref != .None {
		return nil, "modus_source: truncated catalog.modules record"
	}

	module_recipes := make(map[string]blake3.Hash)
	for _ in 0 ..< field_count {
		name, name_ref := declaration_eval.output_read_string(&reader)
		if name_ref != .None {
			return nil, "modus_source: truncated module name in catalog.modules"
		}
		vtag, vtag_ref := declaration_eval.output_read_tag(&reader)
		if vtag_ref != .None || vtag != .Recipe_Ref {
			return nil, fmt.tprintf("modus_source: catalog.modules.%s is not a recipe (%v)", name, vtag)
		}
		recipe_hash, rh_ref := declaration_eval.output_read_hash(&reader)
		if rh_ref != .None {
			return nil, fmt.tprintf("modus_source: truncated recipe hash for %s", name)
		}
		if _, bh_ref := declaration_eval.output_read_hash(&reader); bh_ref != .None {
			return nil, fmt.tprintf("modus_source: truncated builder hash for %s", name)
		}
		if _, be_ref := declaration_eval.output_read_string(&reader); be_ref != .None {
			return nil, fmt.tprintf("modus_source: truncated builder entry for %s", name)
		}
		if skip_ref := declaration_eval.output_skip_value(&reader, 1); skip_ref != .None {
			return nil, fmt.tprintf("modus_source: truncated arguments for %s", name)
		}
		module_recipes[strings.clone(name)] = recipe_hash
	}

	objects := make([]modus_source.Object_Entry, len(recorder.recorded))
	at := 0
	for key, payload in recorder.recorded {
		objects[at] = {
			kind  = key.kind,
			hash  = key.hash,
			bytes = slice.clone(payload),
		}
		at += 1
	}
	slice.sort_by(objects, object_entry_less)

	snapshot = new(Catalog_Source_Snapshot)
	snapshot.source_tree_root = tree.root
	snapshot.module_recipes = module_recipes
	snapshot.objects = objects
	cached_catalog_snapshot = snapshot
	return snapshot, ""
}

// modus_source_encode_for_modules encodes the canonical modus_source resource
// for the given boot-image module list.
modus_source_encode_for_modules :: proc(modules: []Image_File, allocator := context.temp_allocator) -> (encoded: []u8, problem: string) {
	snapshot, snap_problem := catalog_source_snapshot()
	if snap_problem != "" {
		return nil, snap_problem
	}
	reals := make([dynamic]modus_source.Realisation_Entry, 0, len(modules), context.temp_allocator)
	for mod in modules {
		recipe_hash, known := snapshot.module_recipes[mod.name]
		if !known {
			continue
		}
		append(&reals, modus_source.Realisation_Entry{
			recipe_hash = recipe_hash,
			module_hash = blake3.hash(mod.file),
		})
	}
	slice.sort_by(reals[:], realisation_entry_less)

	needed, size_ok := modus_source.encoded_size(reals[:], snapshot.objects)
	if !size_ok {
		return nil, "modus_source: encoded resource exceeds format size limit"
	}
	buf := make([]u8, needed, allocator)
	written, encode_ref := modus_source.encode(buf, snapshot.source_tree_root, reals[:], snapshot.objects)
	if encode_ref != .None {
		return nil, fmt.tprintf("modus_source: encode refused (%v)", encode_ref)
	}
	if _, val_ref := modus_source.validate(buf[:written]); val_ref != .None {
		return nil, fmt.tprintf("modus_source: encoded resource failed validation (%v)", val_ref)
	}
	return buf[:written], ""
}

// modus_source_append_to_files builds the modus_source resource for
// files[:module_count] and appends it to files before image_tree packing.
modus_source_append_to_files :: proc(files: ^[dynamic]Image_File, module_count: int, allocator := context.temp_allocator) -> string {
	if module_count < 0 || module_count > len(files) {
		return "modus_source: module_count is out of range"
	}
	encoded, problem := modus_source_encode_for_modules(files[:module_count], allocator)
	if problem != "" {
		return problem
	}
	append(files, Image_File{name = modus_source.RESOURCE_NAME, file = encoded})
	return ""
}

// modus_source_filter_for_modules re-encodes an existing validated modus_source
// resource keeping only realisations whose module_hash belongs to kept_modules
// (used when deriving boot_release.image without test modules).
modus_source_filter_for_modules :: proc(existing: []u8, kept_modules: []Image_File, allocator := context.temp_allocator) -> (filtered: []u8, problem: string) {
	hdr, val_ref := modus_source.validate(existing)
	if val_ref != .None {
		return nil, fmt.tprintf("modus_source: base resource is invalid (%v)", val_ref)
	}
	kept_hashes := make(map[blake3.Hash]bool, len(kept_modules), context.temp_allocator)
	for mod in kept_modules {
		kept_hashes[blake3.hash(mod.file)] = true
	}

	reals := make([dynamic]modus_source.Realisation_Entry, 0, int(hdr.realisation_count), context.temp_allocator)
	for idx in 0 ..< int(hdr.realisation_count) {
		entry, ok := modus_source.realisation_at(existing, idx)
		if !ok {
			return nil, "modus_source: truncated realisation table"
		}
		if entry.module_hash in kept_hashes {
			append(&reals, entry)
		}
	}

	objects := make([]modus_source.Object_Entry, int(hdr.object_count), context.temp_allocator)
	for idx in 0 ..< int(hdr.object_count) {
		entry, ok := modus_source.object_at(existing, idx)
		if !ok {
			return nil, "modus_source: truncated object table"
		}
		objects[idx] = entry
	}

	needed, size_ok := modus_source.encoded_size(reals[:], objects)
	if !size_ok {
		return nil, "modus_source: filtered resource exceeds size limit"
	}
	buf := make([]u8, needed, allocator)
	written, enc_ref := modus_source.encode(buf, hdr.source_tree_root, reals[:], objects)
	if enc_ref != .None {
		return nil, fmt.tprintf("modus_source: filtered encode refused (%v)", enc_ref)
	}
	if _, reval_ref := modus_source.validate(buf[:written]); reval_ref != .None {
		return nil, fmt.tprintf("modus_source: filtered resource failed validation (%v)", reval_ref)
	}
	return buf[:written], ""
}
