// Recipes and sandboxed builder contract: canonical recipe specifications,
// domain-separated BLAKE3 recipe hashing, substitution policy verification,
// sandbox configuration, and build results (src/md/features/recipes.md).
//
// This is a contract package: it imports base and contract packages only,
// calls no kernel operation, and allocates no memory.
package plans_recipes

import "base:intrinsics"
import "modus:contract/blake3"
import "modus:contract/byte_order"
import "modus:contract/format_header"
import "modus:contract/enum_word"
import "modus:contract/object_cache"
import "modus:contract/plans_recipes_status"
import "modus:contract/tree_hash"

// Domain separation context string passed to blake3.derive_key so recipe
// hashes are cryptographically separated from objects, trees, and plans.
RECIPE_HASH_DOMAIN :: "modus recipe v2"

// Structural bounds on recipes and deterministic builder arguments: the
// link step of a real program names hundreds of objects, and a release
// recipe carries a long argument record. A record of the largest bounds is
// about 90 KiB: a holder keeps it in its memory, never on a stack, and the
// recipe hash reads it in pieces with no canonical buffer.
MAX_RECIPE_INPUTS :: 256
MAX_RECIPE_ARG_BYTES :: 64 * 1024

// Context slots for the delegated recipes service.
RECIPES_SERVICE_RING_SLOT :: 10
RECIPES_SERVICE_REGION_SLOT :: 11

// Re-exported closed status enums and borders from the leaf contract package
// plans_recipes_status (registered in value_kinds.Contract_Enum so Status
// fields render member names in the console and log facts).
Build_Mode :: plans_recipes_status.Build_Mode
Build_Mode_Word :: plans_recipes_status.Build_Mode_Word
Recipe_Build_Outcome :: plans_recipes_status.Recipe_Build_Outcome
Recipe_Build_Outcome_Word :: plans_recipes_status.Recipe_Build_Outcome_Word
Provenance_Origin :: plans_recipes_status.Provenance_Origin
Provenance_Origin_Word :: plans_recipes_status.Provenance_Origin_Word
Recipe_Refusal :: plans_recipes_status.Recipe_Refusal
Recipe_Refusal_Word :: plans_recipes_status.Recipe_Refusal_Word
Recipe_Object_Kind :: plans_recipes_status.Recipe_Object_Kind
Recipe_Object_Kind_Word :: plans_recipes_status.Recipe_Object_Kind_Word

recipe_build_outcome_of_word :: plans_recipes_status.recipe_build_outcome_of_word
provenance_origin_of_word :: plans_recipes_status.provenance_origin_of_word
recipe_refusal_of_word :: plans_recipes_status.recipe_refusal_of_word

// The words of each refusal of a recipe, for the failure of an evaluation
// that names one.
@(rodata)
recipe_refusal_words := [Recipe_Refusal]string {
	.None                  = "no refusal",
	.Zero_Builder_Hash     = "the builder has a zero hash",
	.Bad_Output_Kind       = "the output kind is no kind",
	.Bad_Build_Mode        = "the build mode is no mode",
	.Too_Many_Inputs       = "more inputs than a recipe holds",
	.Invalid_Input_Name    = "an input has a name that a tree refuses",
	.Zero_Input_Hash       = "an input has a zero hash",
	.Duplicate_Input       = "two inputs have one name",
	.Bad_Input_Kind        = "an input kind is no kind",
	.Arguments_Too_Large   = "the arguments pass the bytes of a recipe",
	.Nonzero_Padding       = "the padding of the record is not zero",
	.Buffer_Too_Small      = "the buffer is too small",
	.Cache_Miss            = "no cache has the realisation",
	.Untrusted_Realisation = "the realisation has no trusted signer",
	.Hash_Mismatch         = "the output does not have its hash",
	.Bad_Signature         = "the signature of the realisation is wrong",
	.Malformed_Output      = "the output does not decode",
	.Builder_Failed        = "the builder failed",
	.Verify_Disagreement   = "two builds gave two outputs",
	.Sandbox_Violation     = "the builder left its sandbox",
	.Store_Full            = "the store is full",
	.Bad_Head_Value        = "a value of the head is wrong",
	.Unknown_Recipe        = "no recipe has this hash",
	.Recipe_Limit_Reached  = "the registry holds no more recipes",
	.Builder_Needs_Sandbox = "the builder needs the sandbox",
	.Store_Failed          = "the store did not take the realisation",
	.Store_Damaged         = "the realisation of the store is damaged",
	.Untyped_Hash          = "a bare hash names no input: use here() or module(...)",
	.Nested_Input          = "a tree or a module below the first level of the arguments",
	.Not_A_Recipe          = "the value is not a recipe",
	.Damaged_Recipe        = "the recipe does not decode",
	.Unsupported_Argument  = "an argument of a kind that a recipe does not take",
	.Builder_Absent        = "no module of the boot image is the builder",
	.Input_Absent          = "an input is not an output of a build of this machine",
	.Builder_Timed_Out     = "the builder gave no answer within the bound of a build",
	.Input_Too_Large       = "the inputs hold more objects than one build takes",
	.Output_Too_Large      = "the output passes the size bound of the recipe",
	.Builder_Busy          = "the guest builds of the service are full",
	.Memory_Past_Bound     = "the guest build needs more memory than the service has",
	.Put_Quota_Reached     = "the principal kept as many objects in the hour as it may",
	.Build_Cancelled       = "the principal cancelled the build",
	.Nothing_To_Compare    = "no cache has a signed realisation to compare with a local build",
	.Entry_Absent          = "the output of a recipe that an input names has no file of that name",
	.Not_A_Stage           = "the input stage is absent or is not a module of the stage form",
}

// Closed set of commands accepted on the recipes service ring.
Recipes_Ring_Command :: enum u32 {
	None             = 0,
	Build_Recipe     = 1,
	Query_Provenance = 2,
	Query_Counts     = 3,
}

// Where an input or the builder of a recipe comes from
// (src/md/features/recipes.md, "An output entry as an input").
// The zero value is an object, so a spec that names objects only is the
// spec of before the output entries.
Recipe_Input_Source :: enum u8 {
	Object       = 0, // An object or a tree by its hash.
	Output_Entry = 1, // The file of the entry name of the output of the recipe whose hash is the hash.
}

// Inline capacity: the distinct entry names that one holder of recipes
// keeps in place. Measured: the catalog of modus names one entry, "module",
// in each of its 190 module recipes and in c.module; four hold it, "debug"
// and two more. Past it, a name goes to the arena that the holder grows from
// its own budget, and names_in_arena counts each such name, so a holder that
// lives on the slow tier shows.
ENTRY_NAMES_INLINE :: 4

// One entry name, a name of a tree of at most MAX_ENTRY_NAME_BYTES bytes.
Entry_Name :: struct {
	length: u8,
	bytes:  [MAX_ENTRY_NAME_BYTES]u8,
}

// The entry names of the recipes of one holder, each once: a recipe input
// names its entry by its number in this table, so a recipe pays for its
// entries and no input carries the bytes of a name that it does not have
// (src/md/features/recipes.md, "An output entry as an input").
Entry_Name_Table :: struct {
	inline:         [ENTRY_NAMES_INLINE]Entry_Name,
	arena:          []Entry_Name, // The names past the inline capacity.
	count:          u32,
	// grow gives the arena with room for at least minimum names, the names
	// before kept in place; nil for a holder with no arena.
	grow:           proc "contextless" (data: rawptr, current: []Entry_Name, minimum: int) -> (grown: []Entry_Name, ok: bool),
	grow_data:      rawptr,
	names_in_arena: u64,
}

// entry_name_number gives the number of name in table, from 1, and adds it
// when the table does not hold it. Buffer_Too_Small when table is nil or has
// no arena callback; Memory_Past_Bound when the arena callback refuses to grow;
// Invalid_Input_Name for a name that a tree refuses.
entry_name_number :: proc "contextless" (table: ^Entry_Name_Table, name: string) -> (number: u32, refusal: Recipe_Refusal) {
	raw := transmute([]u8)name
	if len(raw) > MAX_ENTRY_NAME_BYTES || tree_hash.tree_name_validate(raw) != .None {
		return 0, .Invalid_Input_Name
	}
	if table == nil {
		return 0, .Buffer_Too_Small
	}
	for index in 1 ..= table.count {
		if known, _ := entry_name_text(table, index); known == name {
			return index, .None
		}
	}
	slot: ^Entry_Name
	if table.count < ENTRY_NAMES_INLINE {
		slot = &table.inline[table.count]
	} else {
		place := int(table.count) - ENTRY_NAMES_INLINE
		if place >= len(table.arena) {
			if table.grow == nil {
				return 0, .Buffer_Too_Small
			}
			grown, ok := table.grow(table.grow_data, table.arena, max(place + 1, 2 * len(table.arena)))
			if !ok || len(grown) <= place {
				return 0, .Memory_Past_Bound
			}
			table.arena = grown
		}
		slot = &table.arena[place]
		table.names_in_arena += 1
	}
	slot^ = {length = u8(len(raw))}
	copy(slot.bytes[:], raw)
	table.count += 1
	return table.count, .None
}

// Saved position of an Entry_Name_Table so a border rolls back any inserted
// names atomically when a later validation or allocation step refuses.
@(private)
Entry_Names_Mark :: struct {
	count:          u32,
	names_in_arena: u64,
}

@(private)
entry_names_mark :: proc "contextless" (table: ^Entry_Name_Table) -> Entry_Names_Mark {
	if table == nil {
		return {}
	}
	return {count = table.count, names_in_arena = table.names_in_arena}
}

@(private)
entry_names_restore :: proc "contextless" (table: ^Entry_Name_Table, mark: Entry_Names_Mark) {
	if table == nil {
		return
	}
	table.count = mark.count
	table.names_in_arena = mark.names_in_arena
}

// entry_name_text gives the name of number in table.
entry_name_text :: proc "contextless" (table: ^Entry_Name_Table, number: u32) -> (name: string, ok: bool) {
	if table == nil || number == 0 || number > table.count {
		return "", false
	}
	slot: ^Entry_Name
	if number <= ENTRY_NAMES_INLINE {
		slot = &table.inline[number - 1]
	} else {
		place := int(number) - 1 - ENTRY_NAMES_INLINE
		if place >= len(table.arena) {
			return "", false
		}
		slot = &table.arena[place]
	}
	return string(slot.bytes[:min(int(slot.length), MAX_ENTRY_NAME_BYTES)]), true
}

// recipe_input_source_of_word is the one border of a source word.
recipe_input_source_of_word :: proc "contextless" (word: u64) -> (source: Recipe_Input_Source, ok: bool) {
	return enum_word.member_of_word(Recipe_Input_Source, word)
}

// One named content-addressed input tree or object passed to a builder, or
// the output entry of a recipe, which the service realises first.
Recipe_Input :: struct {
	name_bytes:  [MAX_ENTRY_NAME_BYTES]u8,
	name_length: u8,
	kind:        object_cache.Cache_Object_Kind, // A border that takes a word refuses one that names no kind.
	source:      Recipe_Input_Source,
	entry:       u32, // An output entry: the number of its name in the entry names of the spec; else 0.
	hash:        blake3.Hash, // An object: its hash. An output entry: the recipe hash.
}

// Complete deterministic recipe specification. Two specs with the same
// builder, output kind, source date, input set (regardless of order), and
// canonical arguments produce the same recipe_hash.
Recipe_Spec :: struct {
	builder_hash:       blake3.Hash, // A module file, or the recipe of an output entry.
	builder_source:     Recipe_Input_Source,
	builder_entry:      u32, // An output entry: the number of its name; else 0.
	// The entry names of the holder of the spec, which outlive it. A spec
	// that crosses a border has none, so it names no output entry.
	entry_names:        ^Entry_Name_Table,
	output_kind:        object_cache.Cache_Object_Kind, // A border that takes a word refuses one that names no kind.
	source_date_unix:   u64,
	output_block_limit: u64,
	input_count:        u32,
	inputs:             [MAX_RECIPE_INPUTS]Recipe_Input,
	arguments_length:   u32,
	arguments:          [MAX_RECIPE_ARG_BYTES]u8,
}

// Sandboxed builder execution environment derived from a validated Recipe_Spec.
// A builder always receives read-only inputs, an empty output store, frozen
// date, deterministic seed equal to recipe_hash, zero network, and no root ring.
Builder_Sandbox_Spec :: struct {
	recipe_hash:        blake3.Hash,
	builder_hash:       blake3.Hash,
	output_kind:        object_cache.Cache_Object_Kind,
	random_seed:        blake3.Hash,
	frozen_date_unix:   u64,
	output_block_limit: u64,
	allow_network:      bool,
	allow_root_ring:    bool,
	inputs_read_only:   bool,
	output_store_empty: bool,
	entry_names:        ^Entry_Name_Table, // The names of the output entries before the service resolves them.
	input_count:        u32,
	inputs:             [MAX_RECIPE_INPUTS]Recipe_Input,
	arguments_length:   u32,
	arguments:          [MAX_RECIPE_ARG_BYTES]u8,
}

// Result returned by recipes.build, including provenance and Verify comparison.
Recipe_Build_Result :: struct {
	outcome:               Recipe_Build_Outcome,
	refusal:               Recipe_Refusal,
	recipe_hash:           blake3.Hash,
	output_hash:           blake3.Hash,
	local_output_hash:     blake3.Hash,
	output_kind:           object_cache.Cache_Object_Kind,
	signer_public_key:     [object_cache.PUBLIC_KEY_SIZE]u8,
	verified_reproducible: bool,
}

// Single borders converting transport words into closed enum members.

build_mode_of_word :: proc "contextless" (word: u64) -> (mode: Build_Mode, ok: bool) {
	member := enum_word.member_of_word(Build_Mode, word) or_return
	if member == .None {
		return .None, false
	}
	return member, true
}

recipes_ring_command_of_word :: proc "contextless" (word: u32) -> (command: Recipes_Ring_Command, ok: bool) {
	member := enum_word.member_of_word(Recipes_Ring_Command, u64(word)) or_return
	if member == .None {
		return .None, false
	}
	return member, true
}

// build_mode_to_substitution_mode converts a Build_Mode to the matching
// object_cache.Substitution_Mode member.
build_mode_to_substitution_mode :: proc "contextless" (mode: Build_Mode) -> (sub_mode: object_cache.Substitution_Mode, ok: bool) {
	checked, mode_ok := build_mode_of_word(u64(mode))
	if !mode_ok {
		return {}, false
	}
	switch checked {
	case .None:
		return {}, false
	case .Prefer_Cache:
		return .Prefer_Cache, true
	case .Build_Only:
		return .Build_Only, true
	case .Cache_Only:
		return .Cache_Only, true
	case .Verify:
		return .Verify, true
	}
	return {}, false
}

// recipe_input_make constructs a validated Recipe_Input with zero-padded name bytes.
recipe_input_make :: proc "contextless" (name: string, kind: object_cache.Cache_Object_Kind, hash: blake3.Hash) -> (input: Recipe_Input, refusal: Recipe_Refusal) {
	if _, kind_ok := object_cache.cache_object_kind_of_word(u64(kind)); !kind_ok {
		return {}, .Bad_Input_Kind
	}
	if hash_is_zero(hash) {
		return {}, .Zero_Input_Hash
	}
	raw := transmute([]u8)name
	if tree_hash.tree_name_validate(raw) != .None {
		return {}, .Invalid_Input_Name
	}
	copy(input.name_bytes[:len(raw)], raw)
	input.name_length = u8(len(raw))
	input.kind = kind
	input.source = .Object
	input.hash = hash
	return input, .None
}

// recipe_entry_input_make constructs the input name that is the file entry
// of the output of the recipe recipe, its name in names.
recipe_entry_input_make :: proc "contextless" (names: ^Entry_Name_Table, name: string, recipe: blake3.Hash, entry: string) -> (input: Recipe_Input, refusal: Recipe_Refusal) {
	input = recipe_input_make(name, .Blob, recipe) or_return
	input.entry = entry_name_number(names, entry) or_return
	input.source = .Output_Entry
	return input, .None
}

// recipe_builder_set names the builder of spec: a module file by its hash
// when entry is empty, else the file entry of the output of the recipe
// builder, its name in the entry names of spec.
recipe_builder_set :: proc "contextless" (spec: ^Recipe_Spec, builder: blake3.Hash, entry: string) -> Recipe_Refusal {
	spec.builder_hash = builder
	spec.builder_source = .Object
	spec.builder_entry = 0
	if len(entry) == 0 {
		return .None
	}
	number, refusal := entry_name_number(spec.entry_names, entry)
	if refusal != .None {
		return refusal
	}
	spec.builder_source = .Output_Entry
	spec.builder_entry = number
	return .None
}

// recipe_input_entry_name gives the entry name of an output entry input.
recipe_input_entry_name :: proc "contextless" (names: ^Entry_Name_Table, input: ^Recipe_Input) -> string {
	name, _ := entry_name_text(names, input.entry)
	return name
}

// recipe_builder_entry_name gives the entry name of the builder, empty for
// a module file.
recipe_builder_entry_name :: proc "contextless" (spec: ^Recipe_Spec) -> string {
	name, _ := entry_name_text(spec.entry_names, spec.builder_entry)
	return name
}

// entry_name_check refuses an entry that does not match its source: an
// object has none, an output entry has a name of names.
@(private = "file")
entry_name_check :: proc "contextless" (names: ^Entry_Name_Table, source: Recipe_Input_Source, entry: u32) -> Recipe_Refusal {
	if _, source_ok := recipe_input_source_of_word(u64(source)); !source_ok {
		return .Bad_Input_Kind
	}
	switch source {
	case .Object:
		if entry != 0 {
			return .Invalid_Input_Name
		}
	case .Output_Entry:
		if _, named := entry_name_text(names, entry); !named {
			return .Invalid_Input_Name
		}
	}
	return .None
}

// recipe_validate_non_entries checks every non-entry field of spec (and that
// each source word names a valid Recipe_Input_Source) without looking up
// entry numbers in spec.entry_names. Borders call this before inserting any
// entry name into Entry_Name_Table so an invalid record never grows the table.
@(private)
recipe_validate_non_entries :: proc "contextless" (spec: ^Recipe_Spec) -> (refusal: Recipe_Refusal, bad_index: u32) {
	if spec == nil || hash_is_zero(spec.builder_hash) {
		return .Zero_Builder_Hash, 0
	}
	if _, source_ok := recipe_input_source_of_word(u64(spec.builder_source)); !source_ok {
		return .Bad_Input_Kind, 0
	}
	// The zero value of a spec names no kind.
	if _, out_ok := object_cache.cache_object_kind_of_word(u64(spec.output_kind)); !out_ok {
		return .Bad_Output_Kind, 0
	}
	if spec.input_count > MAX_RECIPE_INPUTS {
		return .Too_Many_Inputs, 0
	}
	if spec.arguments_length > MAX_RECIPE_ARG_BYTES {
		return .Arguments_Too_Large, 0
	}
	for pad in spec.arguments[spec.arguments_length:] {
		if pad != 0 {
			return .Nonzero_Padding, 0
		}
	}

	for index in u32(0) ..< spec.input_count {
		input := &spec.inputs[index]
		if int(input.name_length) == 0 || int(input.name_length) > MAX_ENTRY_NAME_BYTES {
			return .Invalid_Input_Name, index
		}
		if tree_hash.tree_name_validate(input.name_bytes[:input.name_length]) != .None {
			return .Invalid_Input_Name, index
		}
		for pad in input.name_bytes[input.name_length:] {
			if pad != 0 {
				return .Nonzero_Padding, index
			}
		}
		if _, kind_ok := object_cache.cache_object_kind_of_word(u64(input.kind)); !kind_ok {
			return .Bad_Input_Kind, index
		}
		if _, source_ok := recipe_input_source_of_word(u64(input.source)); !source_ok {
			return .Bad_Input_Kind, index
		}
		if hash_is_zero(input.hash) {
			return .Zero_Input_Hash, index
		}
		for earlier in u32(0) ..< index {
			prev := &spec.inputs[earlier]
			if bytes_equal(prev.name_bytes[:prev.name_length], input.name_bytes[:input.name_length]) {
				return .Duplicate_Input, index
			}
		}
	}
	return .None, 0
}

// recipe_validate checks every field of spec at the border before hashing or
// building. Refuses zero builder hash, invalid output or input kinds, invalid
// or duplicate input names, zero input hashes, oversized arguments, and
// non-zero trailing padding bytes.
recipe_validate :: proc "contextless" (spec: ^Recipe_Spec) -> (refusal: Recipe_Refusal, bad_index: u32) {
	if non_entry_refusal, idx := recipe_validate_non_entries(spec); non_entry_refusal != .None {
		return non_entry_refusal, idx
	}
	if builder_refusal := entry_name_check(spec.entry_names, spec.builder_source, spec.builder_entry); builder_refusal != .None {
		return builder_refusal, 0
	}
	for index in u32(0) ..< spec.input_count {
		input := &spec.inputs[index]
		if entry_refusal := entry_name_check(spec.entry_names, input.source, input.entry); entry_refusal != .None {
			return entry_refusal, index
		}
	}
	return .None, 0
}

@(private = "file")
sort_recipe_input_indices :: proc "contextless" (spec: ^Recipe_Spec, order: ^[MAX_RECIPE_INPUTS]u32) {
	for index in u32(0) ..< spec.input_count {
		order[index] = index
	}
	for i in u32(1) ..< spec.input_count {
		key_index := order[i]
		key_name := spec.inputs[key_index].name_bytes[:spec.inputs[key_index].name_length]
		j := int(i) - 1
		for j >= 0 {
			cur := &spec.inputs[order[j]]
			if compare_bytes(cur.name_bytes[:cur.name_length], key_name) <= 0 {
				break
			}
			order[j + 1] = order[j]
			j -= 1
		}
		order[j + 1] = key_index
	}
}

// recipe_hash validates spec and computes its canonical, input-order-independent
// domain-separated BLAKE3 digest under RECIPE_HASH_DOMAIN ("modus recipe v2").
// The canonical bytes go to the incremental hash in the order of their
// form, so no buffer holds them whole: the source of the builder, its hash
// and its entry name with a length of 4 bytes, the output kind, the source
// date and the output block limit, then the count and each input in the
// order of its name (its name with a length of 4 bytes, its kind, its
// source, its hash, its entry name with a length of 4 bytes), then the
// arguments with a length of 4 bytes. Each number is little endian.
recipe_hash :: proc "contextless" (spec: ^Recipe_Spec) -> (digest: blake3.Hash, refusal: Recipe_Refusal) {
	validation_refusal, _ := recipe_validate(spec)
	if validation_refusal != .None {
		return {}, validation_refusal
	}

	order: [MAX_RECIPE_INPUTS]u32
	sort_recipe_input_indices(spec, &order)

	hasher := blake3.hasher_make_derive_key(RECIPE_HASH_DOMAIN)
	builder_entry := recipe_builder_entry_name(spec)
	hash_byte(&hasher, u8(spec.builder_source))
	blake3.hasher_update(&hasher, spec.builder_hash[:])
	hash_u32(&hasher, u32(len(builder_entry)))
	blake3.hasher_update(&hasher, transmute([]u8)builder_entry)
	hash_byte(&hasher, u8(spec.output_kind))
	hash_u64(&hasher, spec.source_date_unix)
	hash_u64(&hasher, spec.output_block_limit)
	hash_u32(&hasher, spec.input_count)
	for pos in u32(0) ..< spec.input_count {
		input := &spec.inputs[order[pos]]
		hash_u32(&hasher, u32(input.name_length))
		blake3.hasher_update(&hasher, input.name_bytes[:input.name_length])
		hash_byte(&hasher, u8(input.kind))
		entry := recipe_input_entry_name(spec.entry_names, input)
		hash_byte(&hasher, u8(input.source))
		blake3.hasher_update(&hasher, input.hash[:])
		hash_u32(&hasher, u32(len(entry)))
		blake3.hasher_update(&hasher, transmute([]u8)entry)
	}
	hash_u32(&hasher, spec.arguments_length)
	blake3.hasher_update(&hasher, spec.arguments[:spec.arguments_length])
	return blake3.hasher_finish(&hasher), .None
}

@(private = "file")
hash_byte :: proc "contextless" (hasher: ^blake3.Hasher, value: u8) {
	bytes := [1]u8{value}
	blake3.hasher_update(hasher, bytes[:])
}

@(private = "file")
hash_u32 :: proc "contextless" (hasher: ^blake3.Hasher, value: u32) {
	bytes := transmute([4]u8)u32le(value)
	blake3.hasher_update(hasher, bytes[:])
}

@(private = "file")
hash_u64 :: proc "contextless" (hasher: ^blake3.Hasher, value: u64) {
	bytes := transmute([8]u8)u64le(value)
	blake3.hasher_update(hasher, bytes[:])
}

// The bytes of the canonical form of the largest recipe, which recipe_hash
// hashes: its head, each input with the longest name, and the largest
// arguments.
MAX_RECIPE_CANONICAL_BYTES :: 1 + blake3.HASH_SIZE + 4 + MAX_ENTRY_NAME_BYTES + 1 + 8 + 8 + 4 + MAX_RECIPE_INPUTS * (4 + MAX_ENTRY_NAME_BYTES + 1 + 1 + blake3.HASH_SIZE + 4 + MAX_ENTRY_NAME_BYTES) + 4 + MAX_RECIPE_ARG_BYTES

// A recipe object, a blob that holds a recipe, starts with the row
// Recipe_Object of format_header
// (src/md/infrastructure/cache_browser.md, "A realisation and its recipe").

// The largest recipe object: the format header and the largest canonical bytes.
MAX_RECIPE_OBJECT_BYTES :: format_header.HEADER_SIZE + MAX_RECIPE_CANONICAL_BYTES

// recipe_canonical_size gives the bytes of the canonical form of a valid
// spec.
@(private = "file")
recipe_canonical_size :: proc "contextless" (spec: ^Recipe_Spec) -> int {
	size := 1 + blake3.HASH_SIZE + 4 + len(recipe_builder_entry_name(spec)) + 1 + 8 + 8 + 4
	for index in 0 ..< int(spec.input_count) {
		size += 4 + int(spec.inputs[index].name_length) + 1 + 1 + blake3.HASH_SIZE + 4 + len(recipe_input_entry_name(spec.entry_names, &spec.inputs[index]))
	}
	return size + 4 + int(spec.arguments_length)
}

// recipe_object_encode writes the recipe object of spec: the format header, then
// the canonical bytes over which recipe_hash is computed. So the recipe
// hash of an object is computed from the object alone.
recipe_object_encode :: proc "contextless" (spec: ^Recipe_Spec, output: []u8) -> (written: int, refusal: Recipe_Refusal) {
	validation_refusal, _ := recipe_validate(spec)
	if validation_refusal != .None {
		return 0, validation_refusal
	}
	// The size is known before the first byte, so a refused call writes no
	// byte of output, and no copy of the canonical bytes takes the stack.
	size := format_header.HEADER_SIZE + recipe_canonical_size(spec)
	if len(output) < size {
		return 0, .Buffer_Too_Small
	}
	order: [MAX_RECIPE_INPUTS]u32
	sort_recipe_input_indices(spec, &order)
	format_header.header_write(output, .Recipe_Object)
	encoder := Canonical_Encoder{buffer = output[format_header.HEADER_SIZE:size]}
	encoder_byte(&encoder, u8(spec.builder_source))
	encoder_raw_bytes(&encoder, spec.builder_hash[:])
	encoder_bytes(&encoder, transmute([]u8)recipe_builder_entry_name(spec))
	encoder_byte(&encoder, u8(spec.output_kind))
	encoder_u64(&encoder, spec.source_date_unix)
	encoder_u64(&encoder, spec.output_block_limit)
	encoder_u32(&encoder, spec.input_count)
	for pos in u32(0) ..< spec.input_count {
		input := &spec.inputs[order[pos]]
		encoder_bytes(&encoder, input.name_bytes[:input.name_length])
		encoder_byte(&encoder, u8(input.kind))
		encoder_byte(&encoder, u8(input.source))
		encoder_raw_bytes(&encoder, input.hash[:])
		encoder_bytes(&encoder, transmute([]u8)recipe_input_entry_name(spec.entry_names, input))
	}
	encoder_bytes(&encoder, spec.arguments[:spec.arguments_length])
	if encoder.overflow || encoder.position != size - format_header.HEADER_SIZE {
		return 0, .Buffer_Too_Small
	}
	return size, .None
}

// recipe_object_decode reads a recipe object into spec and gives its recipe
// hash. It refuses bytes with no format header of this version, a field past its bound, an input
// kind or an output kind that names no kind, bytes after the arguments, and
// bytes that are not the canonical form: the inputs out of the order of
// their names. So one recipe has one object. On any refusal, spec is zero
// (keeping its entry_names pointer) and entry_names is unchanged.
recipe_object_decode :: proc "contextless" (input: []u8, spec: ^Recipe_Spec) -> (digest: blake3.Hash, refusal: Recipe_Refusal) {
	if spec == nil {
		return {}, .Damaged_Recipe
	}
	names := spec.entry_names
	mark := entry_names_mark(names)
	digest, refusal = recipe_object_decode_whole(input, spec, names)
	if refusal != .None {
		entry_names_restore(names, mark)
		intrinsics.mem_zero(spec, size_of(Recipe_Spec))
		spec.entry_names = names
		return {}, refusal
	}
	return digest, .None
}

@(private = "file")
recipe_object_decode_whole :: proc "contextless" (input: []u8, spec: ^Recipe_Spec, names: ^Entry_Name_Table) -> (digest: blake3.Hash, refusal: Recipe_Refusal) {
	if len(input) > MAX_RECIPE_OBJECT_BYTES {
		return {}, .Damaged_Recipe
	}
	if !format_header.accepted(format_header.header_read(input, .Recipe_Object)) {
		return {}, .Damaged_Recipe
	}
	canonical := input[format_header.HEADER_SIZE:]
	intrinsics.mem_zero(spec, size_of(Recipe_Spec))
	spec.entry_names = names
	position := 0
	take :: proc "contextless" (canonical: []u8, position: ^int, count: int) -> (bytes: []u8, ok: bool) {
		if count < 0 || len(canonical) - position^ < count {
			return nil, false
		}
		bytes = canonical[position^:position^ + count]
		position^ += count
		return bytes, true
	}
	// An entry name: a length of 4 bytes, then at most MAX_ENTRY_NAME_BYTES bytes.
	take_name :: proc "contextless" (canonical: []u8, position: ^int) -> (bytes: []u8, ok: bool) {
		length_bytes := take(canonical, position, 4) or_return
		length := byte_order.read_u32_little_endian(length_bytes, 0)
		if length > MAX_ENTRY_NAME_BYTES {
			return nil, false
		}
		return take(canonical, position, int(length))
	}
	entry_bytes_match_source :: proc "contextless" (source: Recipe_Input_Source, entry: []u8) -> bool {
		switch source {
		case .Object:
			return len(entry) == 0
		case .Output_Entry:
			return len(entry) > 0 && len(entry) <= MAX_ENTRY_NAME_BYTES && tree_hash.tree_name_validate(entry) == .None
		}
		return false
	}
	builder_source_bytes, builder_source_ok := take(canonical, &position, 1)
	builder, builder_ok := take(canonical, &position, blake3.HASH_SIZE)
	if !builder_source_ok || !builder_ok {
		return {}, .Damaged_Recipe
	}
	builder_source, source_ok := recipe_input_source_of_word(u64(builder_source_bytes[0]))
	if !source_ok {
		return {}, .Bad_Input_Kind
	}
	spec.builder_source = builder_source
	copy(spec.builder_hash[:], builder)
	builder_entry, builder_entry_ok := take_name(canonical, &position)
	if !builder_entry_ok || !entry_bytes_match_source(builder_source, builder_entry) {
		return {}, .Invalid_Input_Name
	}
	head, head_ok := take(canonical, &position, 1 + 8 + 8 + 4)
	if !head_ok {
		return {}, .Damaged_Recipe
	}
	output_kind, output_kind_ok := object_cache.cache_object_kind_of_word(u64(head[0]))
	if !output_kind_ok {
		return {}, .Bad_Output_Kind
	}
	spec.output_kind = output_kind
	spec.source_date_unix = byte_order.read_u64_little_endian(head, 1)
	spec.output_block_limit = byte_order.read_u64_little_endian(head, 9)
	input_count := byte_order.read_u32_little_endian(head, 17)
	if input_count > MAX_RECIPE_INPUTS {
		return {}, .Too_Many_Inputs
	}
	spec.input_count = input_count
	input_entries: [MAX_RECIPE_INPUTS][]u8
	for index in 0 ..< int(input_count) {
		length_bytes, length_ok := take(canonical, &position, 4)
		if !length_ok {
			return {}, .Damaged_Recipe
		}
		name_length := byte_order.read_u32_little_endian(length_bytes, 0)
		if name_length == 0 || name_length > MAX_ENTRY_NAME_BYTES {
			return {}, .Invalid_Input_Name
		}
		name, name_ok := take(canonical, &position, int(name_length))
		kind_source_and_hash, rest_ok := take(canonical, &position, 1 + 1 + blake3.HASH_SIZE)
		if !name_ok || !rest_ok {
			return {}, .Damaged_Recipe
		}
		input_kind, input_kind_ok := object_cache.cache_object_kind_of_word(u64(kind_source_and_hash[0]))
		input_source, input_source_ok := recipe_input_source_of_word(u64(kind_source_and_hash[1]))
		if !input_kind_ok || !input_source_ok {
			return {}, .Bad_Input_Kind
		}
		entry, entry_ok := take_name(canonical, &position)
		if !entry_ok || !entry_bytes_match_source(input_source, entry) {
			return {}, .Invalid_Input_Name
		}
		item := &spec.inputs[index]
		copy(item.name_bytes[:], name)
		item.name_length = u8(name_length)
		item.kind = input_kind
		item.source = input_source
		copy(item.hash[:], kind_source_and_hash[2:])
		input_entries[index] = entry
	}
	arguments_length_bytes, arguments_length_ok := take(canonical, &position, 4)
	if !arguments_length_ok {
		return {}, .Damaged_Recipe
	}
	arguments_length := byte_order.read_u32_little_endian(arguments_length_bytes, 0)
	if arguments_length > MAX_RECIPE_ARG_BYTES {
		return {}, .Arguments_Too_Large
	}
	arguments, arguments_ok := take(canonical, &position, int(arguments_length))
	if !arguments_ok || position != len(canonical) {
		return {}, .Damaged_Recipe
	}
	copy(spec.arguments[:], arguments)
	spec.arguments_length = arguments_length
	// Validate all non-entry fields and canonical sort order before interning
	// any entry name into names so a refused object never grows the table.
	if validation, _ := recipe_validate_non_entries(spec); validation != .None {
		return {}, validation
	}
	for index in 1 ..< int(input_count) {
		previous := &spec.inputs[index - 1]
		current := &spec.inputs[index]
		if compare_bytes(previous.name_bytes[:previous.name_length], current.name_bytes[:current.name_length]) >= 0 {
			return {}, .Damaged_Recipe
		}
	}
	if builder_source == .Output_Entry {
		spec.builder_entry = entry_name_number(names, string(builder_entry)) or_return
	}
	for index in 0 ..< int(input_count) {
		if spec.inputs[index].source == .Output_Entry {
			spec.inputs[index].entry = entry_name_number(names, string(input_entries[index])) or_return
		}
	}
	if validation, _ := recipe_validate(spec); validation != .None {
		return {}, validation
	}
	return blake3.derive_key(RECIPE_HASH_DOMAIN, canonical), .None
}

// builder_sandbox_prepare derives the deterministic, zero-network sandbox
// configuration for executing a validated Recipe_Spec into sandbox, which
// the caller holds: a sandbox of the largest bounds is about 90 KiB, too
// large for a value on a stack. On a refusal sandbox is zero.
builder_sandbox_prepare :: proc "contextless" (spec: ^Recipe_Spec, sandbox: ^Builder_Sandbox_Spec) -> Recipe_Refusal {
	if sandbox == nil {
		return .Buffer_Too_Small
	}
	intrinsics.mem_zero(sandbox, size_of(Builder_Sandbox_Spec))
	rhash, hash_refusal := recipe_hash(spec)
	if hash_refusal != .None {
		return hash_refusal
	}
	order: [MAX_RECIPE_INPUTS]u32
	sort_recipe_input_indices(spec, &order)

	sandbox.recipe_hash = rhash
	sandbox.builder_hash = spec.builder_hash
	sandbox.output_kind = spec.output_kind
	sandbox.random_seed = rhash
	sandbox.frozen_date_unix = spec.source_date_unix
	sandbox.output_block_limit = spec.output_block_limit
	sandbox.allow_network = false
	sandbox.allow_root_ring = false
	sandbox.inputs_read_only = true
	sandbox.output_store_empty = true
	sandbox.entry_names = spec.entry_names
	sandbox.input_count = spec.input_count
	sandbox.arguments_length = spec.arguments_length
	for pos in u32(0) ..< spec.input_count {
		sandbox.inputs[pos] = spec.inputs[order[pos]]
	}
	if spec.arguments_length > 0 {
		copy(sandbox.arguments[:spec.arguments_length], spec.arguments[:spec.arguments_length])
	}
	return .None
}

// builder_sandbox_validate verifies every sandbox isolation invariant before
// starting a builder process: read-only inputs, empty output store, zero
// network, no root ring, and deterministic seed equal to recipe_hash.
builder_sandbox_validate :: proc "contextless" (sandbox: ^Builder_Sandbox_Spec) -> Recipe_Refusal {
	if sandbox == nil || hash_is_zero(sandbox.recipe_hash) || hash_is_zero(sandbox.builder_hash) {
		return .Sandbox_Violation
	}
	if sandbox.allow_network || sandbox.allow_root_ring || !sandbox.inputs_read_only || !sandbox.output_store_empty {
		return .Sandbox_Violation
	}
	if sandbox.random_seed != sandbox.recipe_hash {
		return .Sandbox_Violation
	}
	if _, out_ok := object_cache.cache_object_kind_of_word(u64(sandbox.output_kind)); !out_ok {
		return .Bad_Output_Kind
	}
	if sandbox.input_count > MAX_RECIPE_INPUTS || sandbox.arguments_length > MAX_RECIPE_ARG_BYTES {
		return .Sandbox_Violation
	}
	// A builder reads objects only: the service resolved each output entry
	// to its object before (builder_sandbox_entry_resolve).
	for index in 0 ..< int(sandbox.input_count) {
		if sandbox.inputs[index].source != .Object {
			return .Sandbox_Violation
		}
	}
	return .None
}

// builder_sandbox_entry_resolve gives the input at index of sandbox, an
// output entry, the object that the realisation of its recipe holds under
// its entry name. The recipe hash of the sandbox stays the hash of the
// recipe, which names the entry, never its object.
builder_sandbox_entry_resolve :: proc "contextless" (sandbox: ^Builder_Sandbox_Spec, index: int, object_hash: blake3.Hash, kind: object_cache.Cache_Object_Kind) -> Recipe_Refusal {
	if index < 0 || index >= int(sandbox.input_count) || sandbox.inputs[index].source != .Output_Entry || hash_is_zero(object_hash) {
		return .Sandbox_Violation
	}
	item := &sandbox.inputs[index]
	item.source = .Object
	item.kind = kind
	item.hash = object_hash
	item.entry = 0
	return .None
}

// recipe_verify_cache_realisation strictly verifies a remote cache realisation
// and its payload bytes against spec and policy using object_cache.substitution_check.
// Refuses untrusted signers, invalid signatures, wrong recipe hash, mismatched
// output kind, malformed trees, or any single tampered byte in payload.
recipe_verify_cache_realisation :: proc "contextless" (
	spec: ^Recipe_Spec,
	policy: object_cache.Substitution_Policy,
	realisation: ^object_cache.Realisation_Record,
	payload: []u8,
	verify_signature: object_cache.Signature_Verify_Proc,
	user_data: rawptr = nil,
) -> (output_hash: blake3.Hash, refusal: Recipe_Refusal) {
	if realisation == nil {
		return {}, .Malformed_Output
	}
	rhash, hash_refusal := recipe_hash(spec)
	if hash_refusal != .None {
		return {}, hash_refusal
	}
	if realisation.output_kind != spec.output_kind {
		return {}, .Malformed_Output
	}

	realisation_decision := object_cache.substitution_check(
		policy,
		object_cache.Substitution_Realisation_Subject{expected_recipe_hash = rhash, realisation = realisation^},
		verify_signature,
		user_data,
	)
	switch realisation_decision {
	case .Trust_By_Signer:
		// Signature and trusted signer verified.
	case .Refuse_Untrusted_Signer:
		return {}, .Untrusted_Realisation
	case .Refuse_Bad_Signature:
		return {}, .Bad_Signature
	case .Refuse_Hash_Mismatch:
		return {}, .Hash_Mismatch
	case .Refuse_Malformed, .Trust_By_Hash:
		return {}, .Malformed_Output
	}

	object_decision := object_cache.substitution_check(
		policy,
		object_cache.Substitution_Object_Subject{
			expected_hash = realisation.output_hash,
			object_kind   = realisation.output_kind,
			payload       = payload,
		},
	)
	switch object_decision {
	case .Trust_By_Hash:
		return realisation.output_hash, .None
	case .Refuse_Hash_Mismatch:
		return {}, .Hash_Mismatch
	case .Refuse_Malformed, .Refuse_Untrusted_Signer, .Refuse_Bad_Signature, .Trust_By_Signer:
		return {}, .Malformed_Output
	}
	return {}, .Malformed_Output
}

// The bytes of the output of a recipe that the recipes service keeps and
// gives: one object of a cache, as a realisation is shared through a
// cache. The protocol of the cache carries an object of any size up to
// this bound in frames of 1 MiB checked against its BLAKE3 root
// (src/md/features/recipes.md, "The local store").
RECIPE_OUTPUT_BYTES_MOST :: object_cache.MAX_OBJECT_BYTES

// recipe_hash_output computes the content-addressed digest of a builder's
// output bytes according to output_kind (domain-separated tree_hash for Tree,
// plain BLAKE3 for Blob).
recipe_hash_output :: proc "contextless" (output_kind: object_cache.Cache_Object_Kind, payload: []u8) -> (output_hash: blake3.Hash, refusal: Recipe_Refusal) {
	checked_kind, kind_ok := object_cache.cache_object_kind_of_word(u64(output_kind))
	if !kind_ok {
		return {}, .Bad_Output_Kind
	}
	switch checked_kind {
	case .Blob:
		if u64(len(payload)) > object_cache.MAX_OBJECT_BYTES {
			return {}, .Malformed_Output
		}
		return blake3.hash(payload), .None
	case .Tree:
		digest, tree_refusal := tree_hash.tree_hash(payload)
		if tree_refusal != .None {
			return {}, .Malformed_Output
		}
		return digest, .None
	}
	return {}, .Bad_Output_Kind
}

// ---- A recipe on the delegated ring.
//
// The record of a recipe on the ring is the spec, then the section of its
// entry names: the count of the names as a u32, then each name in
// RING_ENTRY_NAME_BYTES bytes, its length and its bytes, zero past the
// length. A number of an entry in the spec of the record is a number in the
// section, from 1: the table of the sender names nothing in the service,
// which reads the section at one border (ring_recipe_read) into its own
// table.

// Format property: the bytes of one name of the section.
RING_ENTRY_NAME_BYTES :: 1 + MAX_ENTRY_NAME_BYTES

// Format property: a recipe names at most one entry for each input and one
// for its builder.
RING_ENTRY_NAMES_MOST :: MAX_RECIPE_INPUTS + 1

// The bytes of the record of a recipe whose section holds count names.
ring_recipe_bytes :: proc "contextless" (count: int) -> int {
	return size_of(Recipe_Spec) + 4 + count * RING_ENTRY_NAME_BYTES
}

// The bytes of the largest record of a recipe.
RING_RECIPE_BYTES_MOST :: size_of(Recipe_Spec) + 4 + RING_ENTRY_NAMES_MOST * RING_ENTRY_NAME_BYTES

// ring_recipe_write writes the record of spec into output: the spec, its
// entry numbers given again as numbers of the section, each name once, and
// the section. A refused write writes no byte.
ring_recipe_write :: proc "contextless" (spec: ^Recipe_Spec, output: []u8) -> (written: int, refusal: Recipe_Refusal) {
	if validation, _ := recipe_validate(spec); validation != .None {
		return 0, validation
	}
	// The names of the section and the number of each entry in it.
	section: [RING_ENTRY_NAMES_MOST]string
	count := 0
	number_of :: proc "contextless" (section: ^[RING_ENTRY_NAMES_MOST]string, count: ^int, name: string) -> u32 {
		for index in 0 ..< count^ {
			if section[index] == name {
				return u32(index + 1)
			}
		}
		section[count^] = name
		count^ += 1
		return u32(count^)
	}
	builder_number: u32
	input_numbers: [MAX_RECIPE_INPUTS]u32
	if spec.builder_source == .Output_Entry {
		builder_number = number_of(&section, &count, recipe_builder_entry_name(spec))
	}
	for index in 0 ..< int(spec.input_count) {
		if spec.inputs[index].source == .Output_Entry {
			input_numbers[index] = number_of(&section, &count, recipe_input_entry_name(spec.entry_names, &spec.inputs[index]))
		}
	}
	if len(output) < ring_recipe_bytes(count) {
		return 0, .Buffer_Too_Small
	}
	// Zero the entire spec region first, then write only validated fields by
	// offset so no struct padding, unused input slots, or unaligned pointer
	// casts cross onto shared memory.
	intrinsics.mem_zero(raw_data(output), size_of(Recipe_Spec))
	write_field :: proc "contextless" (dst: []u8, field_offset: uintptr, src: rawptr, n: int) {
		intrinsics.mem_copy_non_overlapping(&dst[int(field_offset)], src, n)
	}
	builder_hash := spec.builder_hash
	builder_source := spec.builder_source
	output_kind := spec.output_kind
	source_date_unix := spec.source_date_unix
	output_block_limit := spec.output_block_limit
	input_count := spec.input_count
	arguments_length := spec.arguments_length
	write_field(output, offset_of(Recipe_Spec, builder_hash), &builder_hash, size_of(builder_hash))
	write_field(output, offset_of(Recipe_Spec, builder_source), &builder_source, size_of(builder_source))
	write_field(output, offset_of(Recipe_Spec, builder_entry), &builder_number, size_of(builder_number))
	write_field(output, offset_of(Recipe_Spec, output_kind), &output_kind, size_of(output_kind))
	write_field(output, offset_of(Recipe_Spec, source_date_unix), &source_date_unix, size_of(source_date_unix))
	write_field(output, offset_of(Recipe_Spec, output_block_limit), &output_block_limit, size_of(output_block_limit))
	write_field(output, offset_of(Recipe_Spec, input_count), &input_count, size_of(input_count))
	for index in 0 ..< int(spec.input_count) {
		in_off := offset_of(Recipe_Spec, inputs) + uintptr(index) * size_of(Recipe_Input)
		item := &spec.inputs[index]
		name_len := item.name_length
		kind := item.kind
		source := item.source
		entry_num := input_numbers[index]
		item_hash := item.hash
		if name_len > 0 {
			copy(output[int(in_off + offset_of(Recipe_Input, name_bytes)):], item.name_bytes[:name_len])
		}
		write_field(output, in_off + offset_of(Recipe_Input, name_length), &name_len, size_of(name_len))
		write_field(output, in_off + offset_of(Recipe_Input, kind), &kind, size_of(kind))
		write_field(output, in_off + offset_of(Recipe_Input, source), &source, size_of(source))
		write_field(output, in_off + offset_of(Recipe_Input, entry), &entry_num, size_of(entry_num))
		write_field(output, in_off + offset_of(Recipe_Input, hash), &item_hash, size_of(item_hash))
	}
	write_field(output, offset_of(Recipe_Spec, arguments_length), &arguments_length, size_of(arguments_length))
	if spec.arguments_length > 0 {
		copy(output[int(offset_of(Recipe_Spec, arguments)):], spec.arguments[:spec.arguments_length])
	}
	byte_order.write_u32_little_endian(output, size_of(Recipe_Spec), u32(count))
	for name, index in section[:count] {
		at := size_of(Recipe_Spec) + 4 + index * RING_ENTRY_NAME_BYTES
		intrinsics.mem_zero(&output[at], RING_ENTRY_NAME_BYTES)
		output[at] = u8(len(name))
		copy(output[at + 1:], name)
	}
	return ring_recipe_bytes(count), .None
}

// ring_recipe_read reads the record of a recipe that the ring gives into
// spec, with its entry names in names, using caller-owned scratch storage
// (avoiding a 16 KiB stack frame). It reads each byte of the record once, so
// a record that its writer changes during the read gives what was read, and
// validates all non-entry fields and every name in the section before
// inserting into names. On any refusal, spec is zero (keeping names) and
// names is unchanged.
ring_recipe_read :: proc "contextless" (record: []u8, spec: ^Recipe_Spec, names: ^Entry_Name_Table, scratch: ^Ring_Names) -> Recipe_Refusal {
	if spec == nil || scratch == nil {
		return .Buffer_Too_Small
	}
	mark := entry_names_mark(names)
	refusal := ring_recipe_read_whole(record, spec, names, scratch)
	if refusal != .None {
		entry_names_restore(names, mark)
		intrinsics.mem_zero(spec, size_of(Recipe_Spec))
		spec.entry_names = names
	}
	return refusal
}

// ring_name_read reads the name number of the section of record once, into
// slot, and checks it: a number past count, a name past its bound or that
// a tree refuses, and bytes past the name are refused.
@(private = "file")
ring_name_read :: proc "contextless" (record: []u8, count: int, number: u32, slot: ^[RING_ENTRY_NAME_BYTES]u8) -> Recipe_Refusal {
	if number == 0 || int(number) > count {
		return .Invalid_Input_Name
	}
	at := size_of(Recipe_Spec) + 4 + int(number - 1) * RING_ENTRY_NAME_BYTES
	copy(slot[:], record[at:at + RING_ENTRY_NAME_BYTES])
	length := int(slot[0])
	if length == 0 || length > MAX_ENTRY_NAME_BYTES || tree_hash.tree_name_validate(slot[1:1 + length]) != .None {
		return .Invalid_Input_Name
	}
	for pad in slot[1 + length:] {
		if pad != 0 {
			return .Nonzero_Padding
		}
	}
	return .None
}

// Caller-owned scratch buffer holding the entry names read from a ring record
// before any of them enters Entry_Name_Table, kept in caller/service memory
// rather than on a worker stack.
Ring_Names :: struct {
	slots: [RING_ENTRY_NAMES_MOST][RING_ENTRY_NAME_BYTES]u8,
	read:  [RING_ENTRY_NAMES_MOST]bool,
}

@(private = "file")
ring_recipe_read_whole :: proc "contextless" (record: []u8, spec: ^Recipe_Spec, names: ^Entry_Name_Table, ring_names: ^Ring_Names) -> Recipe_Refusal {
	if len(record) < size_of(Recipe_Spec) + 4 {
		return .Damaged_Recipe
	}
	count := int(byte_order.read_u32_little_endian(record, size_of(Recipe_Spec)))
	if count > RING_ENTRY_NAMES_MOST || len(record) < ring_recipe_bytes(count) {
		return .Damaged_Recipe
	}
	intrinsics.mem_copy_non_overlapping(spec, raw_data(record), size_of(Recipe_Spec))
	spec.entry_names = names
	// Validate every non-entry field before reading names or mutating names.
	if non_entry_refusal, _ := recipe_validate_non_entries(spec); non_entry_refusal != .None {
		return non_entry_refusal
	}
	// The first pass reads and checks each name that the spec names.
	ring_names.read = {}
	check :: proc "contextless" (record: []u8, count: int, ring_names: ^Ring_Names, source: Recipe_Input_Source, number: u32) -> Recipe_Refusal {
		if _, source_ok := recipe_input_source_of_word(u64(source)); !source_ok {
			return .Bad_Input_Kind
		}
		switch source {
		case .Object:
			if number != 0 {
				return .Invalid_Input_Name
			}
		case .Output_Entry:
			if number == 0 || int(number) > count {
				return .Invalid_Input_Name
			}
			if !ring_names.read[number - 1] {
				ring_name_read(record, count, number, &ring_names.slots[number - 1]) or_return
				ring_names.read[number - 1] = true
			}
		}
		return .None
	}
	check(record, count, ring_names, spec.builder_source, spec.builder_entry) or_return
	for index in 0 ..< int(spec.input_count) {
		check(record, count, ring_names, spec.inputs[index].source, spec.inputs[index].entry) or_return
	}
	// Refuse unused entries in the section so a ring record carries only the
	// distinct names referenced by the spec.
	for index in 0 ..< count {
		if !ring_names.read[index] {
			return .Damaged_Recipe
		}
	}
	// The second pass gives each entry its number in the table.
	renumber :: proc "contextless" (ring_names: ^Ring_Names, names: ^Entry_Name_Table, source: Recipe_Input_Source, number: ^u32) -> Recipe_Refusal {
		if source == .Output_Entry {
			slot := &ring_names.slots[number^ - 1]
			number^ = entry_name_number(names, string(slot[1:1 + int(slot[0])])) or_return
		}
		return .None
	}
	renumber(ring_names, names, spec.builder_source, &spec.builder_entry) or_return
	for index in 0 ..< int(spec.input_count) {
		renumber(ring_names, names, spec.inputs[index].source, &spec.inputs[index].entry) or_return
	}
	refusal, _ := recipe_validate(spec)
	return refusal
}
