package recipes_core

import "modus:contract/blake3"
import pr "modus:contract/plans_recipes"
import "modus:contract/object_cache"
import "modus:contract/tree_hash"

// The output entries of a recipe (src/md/features/recipes.md, "An output
// entry as an input"): before a builder runs, each input and the builder
// that name the entry of the output of another recipe become the object of
// that entry. The service builds no input recipe yet: a realisation of the
// local store gives the output, or a cache that the policy trusts when the
// build mode allows remote substitution (never in Build_Only).

// sandbox_entries_realise resolves each output entry of the sandbox of spec.
sandbox_entries_realise :: proc "contextless" (state: ^Recipes_State, spec: ^pr.Recipe_Spec, sandbox: ^pr.Builder_Sandbox_Spec, policy: object_cache.Substitution_Policy) -> pr.Recipe_Refusal {
	for index in 0 ..< int(sandbox.input_count) {
		input := &sandbox.inputs[index]
		switch input.source {
		case .Object:
		case .Output_Entry:
			object, kind, refusal := entry_realise(state, input.hash, pr.recipe_input_entry_name(sandbox.entry_names, input), policy)
			if refusal != .None {
				return refusal
			}
			if resolve_refusal := pr.builder_sandbox_entry_resolve(sandbox, index, object, kind); resolve_refusal != .None {
				return resolve_refusal
			}
		}
	}
	switch spec.builder_source {
	case .Object:
	case .Output_Entry:
		object, kind, refusal := entry_realise(state, spec.builder_hash, pr.recipe_builder_entry_name(spec), policy)
		if refusal != .None {
			return refusal
		}
		// A builder is a module file, never a tree.
		if kind != .Blob {
			return .Entry_Absent
		}
		sandbox.builder_hash = object
	}
	return .None
}

// entry_realise gives the object of the entry name of the output of the
// recipe recipe: the output of its realisation, from the local store or a
// cache, and the entry of that tree. A recipe with no realisation is
// Input_Absent; an output with no entry of that name is Entry_Absent.
entry_realise :: proc "contextless" (state: ^Recipes_State, recipe: blake3.Hash, name: string, policy: object_cache.Substitution_Policy) -> (object: blake3.Hash, kind: object_cache.Cache_Object_Kind, refusal: pr.Recipe_Refusal) {
	known := find_local_realisation(state, recipe)
	if known == nil || find_local_object(state, known.record.output_hash) == nil {
		_, recall_refusal := realisation_recall(state, recipe, .Tree)
		if recall_refusal != .None {
			return {}, {}, recall_refusal
		}
		known = find_local_realisation(state, recipe)
	}
	if known == nil && state.boot_image_realise != nil {
		boot_slot, boot_refusal := boot_image_materialise(state, recipe)
		if boot_refusal != .None {
			return {}, {}, boot_refusal
		}
		known = boot_slot
	}
	if known == nil && state.remote_cache_fetch != nil && policy.mode != .Build_Only {
		fetched: object_cache.Realisation_Record
		length: u64
		cache_policy := object_cache.Substitution_Policy{mode = .Prefer_Cache, trusted_signers = policy.trusted_signers}
		found, fetch_refusal := state.remote_cache_fetch(state, .Tree, recipe, cache_policy, &fetched, &length, state.remote_cache_user)
		if fetch_refusal != .None {
			return {}, {}, fetch_refusal
		}
		if found {
			if persist_refusal := realisation_head_persist(state, &fetched, .Remote_Cache, length); persist_refusal != .None {
				return {}, {}, persist_refusal
			}
			store_local_object(state, fetched.output_hash, .Tree, length)
			store_local_realisation(state, fetched, .Remote_Cache, false)
			state.counters.cache_hits_remote += 1
			known = find_local_realisation(state, recipe)
		}
	}
	if known == nil || known.record.output_kind != .Tree {
		return {}, {}, .Input_Absent
	}
	// The node of the output, then the node of the part that holds name
	// when the output is a large folder.
	node_hash := known.record.output_hash
	for _ in 0 ..= tree_hash.PART_LEVEL_LIMIT {
		node, read_refusal := output_read(state, node_hash, state.cache_staging[:])
		if read_refusal != .None {
			return {}, {}, .Input_Absent
		}
		if hash, hash_refusal := tree_hash.tree_hash(node); hash_refusal != .None || hash != node_hash {
			return {}, {}, .Store_Damaged
		}
		if tree_hash.tree_holds_parts(node) {
			part, _, _, part_found := tree_hash.tree_part_find(node, name)
			if !part_found {
				return {}, {}, .Entry_Absent
			}
			node_hash = part.hash
			continue
		}
		offset := tree_hash.HEADER_SIZE
		for _ in 0 ..< tree_hash.tree_entry_count(node) {
			entry, next, ok := tree_hash.tree_entry_next(node, offset)
			if !ok {
				return {}, {}, .Store_Damaged
			}
			if tree_hash.tree_entry_name(&entry) == name {
				switch entry.kind {
				case .Object:
					return entry.hash, .Blob, .None
				case .Tree:
					return entry.hash, .Tree, .None
				case .Part:
					return {}, {}, .Store_Damaged
				}
			}
			offset = next
		}
		return {}, {}, .Entry_Absent
	}
	return {}, {}, .Entry_Absent
}
