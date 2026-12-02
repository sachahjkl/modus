package plans_recipes

// Realisation-based check of the native bootstrap chain
// (src/md/features/bootstrap.md, "The checks"): reads the realisation and
// output bytes of each stage recipe in order, verifies that the stored output
// bytes re-hash to the realisation's output hash, and compares the hashes of
// each fixed point or reference check. A stage with no realisation or one
// changed byte in one output makes the check fail with the stage name and,
// when bytes are compared, the exact offset of the first different byte.

import "modus:contract/blake3"
import "modus:contract/object_cache"

// How one stage of the bootstrap chain is verified against its realisation.
Bootstrap_Chain_Check_Kind :: enum u8 {
	Present      = 1, // Realisation and verified non-empty output bytes must exist.
	Equals_Hash  = 2, // Realised output hash must equal expected_hash.
	Equals_Stage = 3, // Realised output hash must equal the output hash of an earlier stage.
}

// One named stage of the native bootstrap chain.
Bootstrap_Chain_Stage :: struct {
	name:           string,
	recipe_hash:    blake3.Hash,
	kind:           Bootstrap_Chain_Check_Kind,
	target_index:   int,         // For .Equals_Stage: index of an earlier verified stage.
	expected_hash:  blake3.Hash, // For .Equals_Hash: expected BLAKE3 digest of the stage output.
	expected_bytes: []u8,        // Optional for .Equals_Hash: enables first-byte divergence offset.
}

// Outcome of checking a bootstrap chain from its realisations.
Bootstrap_Chain_Status :: enum u8 {
	Ok                  = 0,
	Empty_Chain         = 1,
	Invalid_Stage       = 2, // Empty name, zero recipe hash, zero expected hash, or bad target index.
	Missing_Realisation = 3, // Stage recipe has no realisation, or realisation output hash is zero.
	Output_Absent       = 4, // Realisation exists, but output bytes are unreadable or empty.
	Output_Damaged      = 5, // Stored output bytes do not hash to the realisation's output hash.
	Hash_Mismatch       = 6, // Realised output hash differs from expected_hash or target stage output.
}

// Caller-supplied reader over a realisation store (the recipes service or a
// host store). Both procedures must be non-nil.
Bootstrap_Chain_Reader :: struct {
	data:               rawptr,
	lookup_realisation: proc "contextless" (data: rawptr, recipe_hash: blake3.Hash) -> (output_hash: blake3.Hash, found: bool),
	read_output:        proc "contextless" (data: rawptr, output_hash: blake3.Hash, buffer: []u8) -> (bytes: []u8, ok: bool),
}

// Complete report of bootstrap_chain_check.
Bootstrap_Chain_Report :: struct {
	status:               Bootstrap_Chain_Status,
	stages_checked:       int,
	failed_stage_index:   int,
	failed_stage_name:    string,
	compared_stage_name:  string,
	recipe_hash:          blake3.Hash,
	expected_hash:        blake3.Hash,
	actual_hash:          blake3.Hash,
	first_different_byte: int, // -1 when no byte comparison ran.
	expected_byte:        u8,
	actual_byte:          u8,
	has_byte_values:      bool,
}

// bootstrap_first_different_byte finds the first 0-based byte offset where
// expected and actual differ, or min(len(expected), len(actual)) when one is
// a prefix of the other.
bootstrap_first_different_byte :: proc "contextless" (expected, actual: []u8) -> (offset: int, expected_byte, actual_byte: u8, has_bytes: bool) {
	shared := min(len(expected), len(actual))
	for index in 0 ..< shared {
		if expected[index] != actual[index] {
			return index, expected[index], actual[index], true
		}
	}
	return shared, 0, 0, false
}

// bootstrap_stage_recipe_hash computes the canonical recipe hash of a Blob
// stage recipe built by stage_builder_hash() with no arguments.
bootstrap_stage_recipe_hash :: proc "contextless" (inputs: []Recipe_Input_Row) -> (digest: blake3.Hash, refusal: Recipe_Refusal) {
	head := Recipe_Head {
		output_kind  = Recipe_Object_Kind_Word(object_cache.Cache_Object_Kind.Blob),
		builder_hash = {0 = 0},
	}
	builder := stage_builder_hash()
	copy(head.builder_hash[:], builder[:])
	spec: Recipe_Spec
	refusal, _ = recipe_spec_of_parts(&head, inputs, nil, &spec)
	if refusal != .None {
		return {}, refusal
	}
	digest, refusal = recipe_hash(&spec)
	return digest, refusal
}

// bootstrap_chain_check verifies each stage of the native bootstrap chain in
// order from its realisation and stored output bytes. Every stage must have a
// non-zero realisation whose stored bytes re-hash to its output hash, and
// every .Equals_Hash or .Equals_Stage comparison must match byte for byte.
bootstrap_chain_check :: proc "contextless" (
	stages: []Bootstrap_Chain_Stage,
	reader: Bootstrap_Chain_Reader,
	actual_buffer: []u8,
	expected_buffer: []u8,
	resolved_hashes: []blake3.Hash,
) -> (report: Bootstrap_Chain_Report) {
	report.failed_stage_index = -1
	report.first_different_byte = -1
	if len(stages) == 0 {
		report.status = .Empty_Chain
		return report
	}
	if len(resolved_hashes) < len(stages) || reader.lookup_realisation == nil || reader.read_output == nil || len(actual_buffer) == 0 {
		report.status = .Invalid_Stage
		return report
	}
	for stage, index in stages {
		if len(stage.name) == 0 || hash_is_zero(stage.recipe_hash) {
			report.status = .Invalid_Stage
			report.failed_stage_index = index
			report.failed_stage_name = stage.name
			report.recipe_hash = stage.recipe_hash
			return report
		}
		switch stage.kind {
		case .Present:
		case .Equals_Hash:
			if hash_is_zero(stage.expected_hash) {
				report.status = .Invalid_Stage
				report.failed_stage_index = index
				report.failed_stage_name = stage.name
				report.recipe_hash = stage.recipe_hash
				return report
			}
		case .Equals_Stage:
			if stage.target_index < 0 || stage.target_index >= index {
				report.status = .Invalid_Stage
				report.failed_stage_index = index
				report.failed_stage_name = stage.name
				report.recipe_hash = stage.recipe_hash
				return report
			}
		case:
			report.status = .Invalid_Stage
			report.failed_stage_index = index
			report.failed_stage_name = stage.name
			report.recipe_hash = stage.recipe_hash
			return report
		}

		output_hash, found := reader.lookup_realisation(reader.data, stage.recipe_hash)
		if !found || hash_is_zero(output_hash) {
			report.status = .Missing_Realisation
			report.failed_stage_index = index
			report.failed_stage_name = stage.name
			report.recipe_hash = stage.recipe_hash
			return report
		}

		actual_bytes, read_ok := reader.read_output(reader.data, output_hash, actual_buffer)
		if !read_ok || len(actual_bytes) == 0 {
			report.status = .Output_Absent
			report.failed_stage_index = index
			report.failed_stage_name = stage.name
			report.recipe_hash = stage.recipe_hash
			report.actual_hash = output_hash
			return report
		}

		computed_hash := blake3.hash(actual_bytes)
		if computed_hash != output_hash {
			report.status = .Output_Damaged
			report.failed_stage_index = index
			report.failed_stage_name = stage.name
			report.recipe_hash = stage.recipe_hash
			report.expected_hash = output_hash
			report.actual_hash = computed_hash
			return report
		}

		resolved_hashes[index] = output_hash

		switch stage.kind {
		case .Present:
		case .Equals_Hash:
			if output_hash != stage.expected_hash {
				report.status = .Hash_Mismatch
				report.failed_stage_index = index
				report.failed_stage_name = stage.name
				report.recipe_hash = stage.recipe_hash
				report.expected_hash = stage.expected_hash
				report.actual_hash = output_hash
				if len(stage.expected_bytes) > 0 {
					off, exp_b, act_b, has_b := bootstrap_first_different_byte(stage.expected_bytes, actual_bytes)
					report.first_different_byte = off
					report.expected_byte = exp_b
					report.actual_byte = act_b
					report.has_byte_values = has_b
				}
				return report
			}
		case .Equals_Stage:
			target_hash := resolved_hashes[stage.target_index]
			if output_hash != target_hash {
				report.status = .Hash_Mismatch
				report.failed_stage_index = index
				report.failed_stage_name = stage.name
				report.compared_stage_name = stages[stage.target_index].name
				report.recipe_hash = stage.recipe_hash
				report.expected_hash = target_hash
				report.actual_hash = output_hash
				if len(expected_buffer) > 0 {
					if target_bytes, target_ok := reader.read_output(reader.data, target_hash, expected_buffer); target_ok && len(target_bytes) > 0 {
						off, exp_b, act_b, has_b := bootstrap_first_different_byte(target_bytes, actual_bytes)
						report.first_different_byte = off
						report.expected_byte = exp_b
						report.actual_byte = act_b
						report.has_byte_values = has_b
					}
				}
				return report
			}
		}

		report.stages_checked += 1
	}

	report.status = .Ok
	return report
}
