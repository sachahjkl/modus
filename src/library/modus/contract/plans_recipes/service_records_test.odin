#+build !freestanding
#+build !modus
package plans_recipes

import "core:strings"
import "core:testing"
import "modus:contract/blake3"
import "modus:contract/declaration_eval"
import "modus:contract/lexicon_pins"
import "modus:contract/object_cache"
import "modus:contract/tree_hash"
import "modus:contract/value_kinds"

@(private = "file")
row_hash :: proc(tag: u8) -> value_kinds.Hash_Field {
	data := [4]u8{'r', 'o', 'w', tag}
	return value_kinds.Hash_Field(blake3.hash(data[:]))
}

@(private = "file")
module_row :: proc(name: string, tag: u8) -> (row: Plan_Entry_Row) {
	copy(row.name[:], name)
	row.kind_word = i64(Plan_Entry_Kind.Start_Module)
	row.module_hash = row_hash(tag)
	return row
}

@(private = "file")
store_row :: proc(name: string, rights: Plan_Store_Rights) -> (row: Plan_Entry_Row) {
	copy(row.name[:], name)
	row.kind_word = i64(Plan_Entry_Kind.Store_Grant)
	row.store_rights_word = i64(rights)
	return row
}

@(private = "file")
plan_is_zero :: proc(plan: ^Plan_Spec) -> bool {
	return plan.entry_count == 0 && plan.principal == 0
}

@(test)
plan_of_rows_refuses_empty_and_past_the_bound :: proc(t: ^testing.T) {
	plan := test_plan(0, 0)
	refusal, _ := plan_of_rows(3, nil, &plan)
	testing.expect_value(t, refusal, Plan_Refusal.Empty_Plan)
	testing.expect(t, plan_is_zero(&plan))

	// 300 rows, past the 32 of a plan of a fixed size: a plan whose memory
	// holds one row fewer refuses them, and one that holds them takes them.
	ROWS :: 300
	rows := make([]Plan_Entry_Row, ROWS, context.temp_allocator)
	for index in 0 ..< len(rows) {
		rows[index] = module_row("m", u8(index))
		rows[index].module_hash[1] = u8(index >> 8)
		rows[index].name[1] = 'a' + u8(index % 26)
		rows[index].name[2] = 'a' + u8(index / 26)
	}
	short := test_plan(0, 0, ROWS - 1)
	past_index: u32
	refusal, past_index = plan_of_rows(3, rows[:], &short)
	testing.expect_value(t, refusal, Plan_Refusal.Too_Many_Entries)
	testing.expect_value(t, past_index, u32(ROWS - 1))
	testing.expect(t, plan_is_zero(&short))

	whole := test_plan(0, 0, ROWS)
	refusal, _ = plan_of_rows(3, rows[:], &whole)
	testing.expect_value(t, refusal, Plan_Refusal.None)
	testing.expect_value(t, whole.entry_count, u32(ROWS))
	// The rows of a generation of 300 entries cross the store and back.
	digest, _ := plan_hash(&whole)
	record := Applied_Plan_Record{plan_hash = digest, generation = 1, principal = 3}
	object := make([]u8, plan_generation_size(ROWS), context.temp_allocator)
	written, encode_refusal := encode_plan_generation(&record, &whole, object)
	testing.expect(t, encode_refusal == .None && written == len(object))
	count, count_ok := plan_generation_entry_count(object)
	testing.expect(t, count_ok && count == ROWS)
	_, count_ok = plan_generation_entry_count(object[:len(object) - 1])
	testing.expect(t, !count_ok)
	back := test_plan(0, 0, ROWS)
	back_record, decode_refusal := decode_plan_generation(object, 3, 1, &back)
	testing.expect(t, decode_refusal == .None && back_record == record && back.entry_count == ROWS)
	small := test_plan(0, 0, ROWS - 1)
	_, decode_refusal = decode_plan_generation(object, 3, 1, &small)
	testing.expect_value(t, decode_refusal, Plan_Refusal.Buffer_Too_Small)
	testing.expect(t, plan_is_zero(&small))

	refusal, _ = plan_of_rows(3, rows[:1], nil)
	testing.expect_value(t, refusal, Plan_Refusal.Buffer_Too_Small)
}

// The bound of a plan is its entries, in the memory of the plan: the rows
// of a text count as one entry. A plan whose memory holds ENTRIES entries
// takes ENTRIES texts of the longest length, and refuses one text entry
// more at its first row; then two entries of one row after ENTRIES - 1
// texts: the second one is refused at its row.
@(test)
the_rows_of_a_text_count_as_one_entry :: proc(t: ^testing.T) {
	ENTRIES :: 32
	rows := make([]Plan_Entry_Row, (ENTRIES + 1) * PLAN_TEXT_ROWS_MOST, context.temp_allocator)
	text: [PLAN_VALUE_TEXT_BYTES]u8
	for &byte in text {
		byte = 'a'
	}
	count := 0
	for index in 0 ..= ENTRIES {
		owner := [3]u8{'o', 'a' + u8(index % 26), 'a' + u8(index / 26)}
		entry, made := plan_entry_make_text_value(string(owner[:]), "home", string(text[:]), .Plan_Default)
		testing.expect(t, made)
		count += plan_rows_of_entry(&entry, rows[count:])
	}
	testing.expect_value(t, count, (ENTRIES + 1) * PLAN_TEXT_ROWS_MOST)
	plan := test_plan(0, 0, ENTRIES)
	refusal, _ := plan_of_rows(0, rows[:ENTRIES * PLAN_TEXT_ROWS_MOST], &plan)
	testing.expect_value(t, refusal, Plan_Refusal.None)
	testing.expect_value(t, plan.entry_count, u32(ENTRIES))
	testing.expect_value(t, int(plan.entries[ENTRIES - 1].value_text_length), PLAN_VALUE_TEXT_BYTES)
	past_index: u32
	refusal, past_index = plan_of_rows(0, rows, &plan)
	testing.expect_value(t, refusal, Plan_Refusal.Too_Many_Entries)
	testing.expect_value(t, past_index, u32(ENTRIES * PLAN_TEXT_ROWS_MOST))
	testing.expect(t, plan_is_zero(&plan))
	texts := (ENTRIES - 1) * PLAN_TEXT_ROWS_MOST
	one_more := make([]Plan_Entry_Row, texts + 2, context.temp_allocator)
	copy(one_more, rows[:texts])
	for index in 0 ..< 2 {
		word, word_made := plan_entry_make_value(index == 0 ? "pa" : "pb", "count", 1, .Plan_Default)
		testing.expect(t, word_made)
		testing.expect_value(t, plan_rows_of_entry(&word, one_more[texts + index:]), 1)
	}
	refusal, past_index = plan_of_rows(0, one_more, &plan)
	testing.expect_value(t, refusal, Plan_Refusal.Too_Many_Entries)
	testing.expect_value(t, past_index, u32(texts + 1))
	testing.expect(t, plan_is_zero(&plan))
}

@(test)
plan_of_rows_refuses_each_damaged_row_and_leaves_no_plan :: proc(t: ^testing.T) {
	plan := test_plan(0, 0)
	good := module_row("server", 1)

	empty_name := good
	empty_name.name = {}
	hidden_tail := good
	hidden_tail.name[10] = 'x'
	unknown_kind := good
	unknown_kind.kind_word = 99
	negative_kind := good
	negative_kind.kind_word = -1
	zero_hash := good
	zero_hash.module_hash = {}
	widest_grants := good
	widest_grants.start_grants_mask = -1
	slash_name := module_row("a/b", 2)

	cases := [?]struct {
		row:     Plan_Entry_Row,
		refusal: Plan_Refusal,
	}{
		{empty_name, .Invalid_Name},
		{hidden_tail, .Invalid_Name},
		{unknown_kind, .Bad_Entry_Kind},
		{negative_kind, .Bad_Entry_Kind},
		{zero_hash, .Zero_Module_Hash},
		{widest_grants, .Bad_Start_Grant},
		{slash_name, .Invalid_Name},
	}
	for item in cases {
		rows := [2]Plan_Entry_Row{store_row("home", .Read_Write), item.row}
		refusal, bad_index := plan_of_rows(5, rows[:], &plan)
		testing.expect_value(t, refusal, item.refusal)
		testing.expect_value(t, bad_index, u32(1))
		testing.expect(t, plan_is_zero(&plan))
	}

	twice := [2]Plan_Entry_Row{good, good}
	refusal, bad_index := plan_of_rows(5, twice[:], &plan)
	testing.expect_value(t, refusal, Plan_Refusal.Duplicate_Entry)
	testing.expect_value(t, bad_index, u32(1))

	bad_rights := [1]Plan_Entry_Row{store_row("home", .Read_Only)}
	bad_rights[0].store_rights_word = 3
	refusal, _ = plan_of_rows(5, bad_rights[:], &plan)
	testing.expect_value(t, refusal, Plan_Refusal.Bad_Store_Rights)
}

@(test)
plan_of_rows_gives_the_plan_of_the_makers :: proc(t: ^testing.T) {
	rows := [2]Plan_Entry_Row{module_row("server", 1), store_row("home", .Read_Write)}
	from_rows := test_plan(0, 0)
	refusal, _ := plan_of_rows(7, rows[:], &from_rows)
	testing.expect_value(t, refusal, Plan_Refusal.None)

	made := test_plan(0, 0)
	made.principal = 7
	made.entry_count = 2
	made.entries[0], _ = plan_entry_make_module(.Start_Module, "server", blake3.Hash(row_hash(1)))
	made.entries[1], _ = plan_entry_make_store("home", .Read_Write)
	first, first_refusal := plan_hash(&from_rows)
	second, second_refusal := plan_hash(&made)
	testing.expect_value(t, first_refusal, Plan_Refusal.None)
	testing.expect_value(t, second_refusal, Plan_Refusal.None)
	testing.expect(t, first == second, "a plan from rows has the hash of the same plan from the makers")

	back: [1]Plan_Entry_Row
	testing.expect_value(t, plan_rows_of_entry(&from_rows.entries[0], back[:]), 1)
	testing.expect(t, back[0] == rows[0], "a row survives the round trip through an entry")
}

@(test)
difference_summary_and_rows_carry_the_consent :: proc(t: ^testing.T) {
	rows := [1]Plan_Entry_Row{store_row("home", .Read_Write)}
	proposed := test_plan(0, 0)
	plan_of_rows(2, rows[:], &proposed)
	difference := test_difference()
	testing.expect_value(t, plan_diff_compute(nil, &proposed, &difference), Plan_Refusal.None)
	summary := plan_difference_summary_of(&difference)
	consent, consent_ok := plan_consent_of_word(u64(summary.consent))
	testing.expect(t, consent_ok)
	testing.expect_value(t, consent, Plan_Consent.Needed)
	testing.expect_value(t, summary.change_count, i64(1))
	testing.expect_value(t, summary.added_stores, i64(1))
	testing.expect(t, summary.current_plan_hash == {}, "a first plan has no current plan")

	row := plan_diff_row_of_item(&difference.changes[0])
	testing.expect_value(t, row.change_word, i64(Plan_Change_Kind.Added))
	testing.expect_value(t, row.new_store_rights_word, i64(Plan_Store_Rights.Read_Write))

	// Narrowing the store needs no consent.
	narrower := [1]Plan_Entry_Row{store_row("home", .Read_Only)}
	next := test_plan(0, 0)
	plan_of_rows(2, narrower[:], &next)
	testing.expect_value(t, plan_diff_compute(&proposed, &next, &difference), Plan_Refusal.None)
	summary = plan_difference_summary_of(&difference)
	testing.expect_value(t, summary.consent, Plan_Consent.Not_Needed)
	testing.expect_value(t, summary.removed_grants, i64(1))
}

@(test)
closed_sets_of_the_rows_refuse_unknown_words :: proc(t: ^testing.T) {
	for word in ([?]u64{0, 3, 4, max(u64)}) {
		_, ok := plan_consent_of_word(word)
		testing.expectf(t, !ok, "the consent word %d names no member", word)
	}
	for word in ([?]u64{0, 4, max(u64)}) {
		_, ok := generation_standing_of_word(word)
		testing.expectf(t, !ok, "the standing word %d names no member", word)
	}
	standing, ok := generation_standing_of_word(3)
	testing.expect(t, ok)
	testing.expect_value(t, standing, Generation_Standing.Later)
}

@(test)
generation_rows_stand_against_the_current_generation :: proc(t: ^testing.T) {
	record := Applied_Plan_Record{plan_hash = blake3.Hash(row_hash(1)), generation = 2, principal = 1}
	testing.expect_value(t, plan_generation_row_of(&record, 2).standing, Generation_Standing.Current)
	testing.expect_value(t, plan_generation_row_of(&record, 3).standing, Generation_Standing.Earlier)
	testing.expect_value(t, plan_generation_row_of(&record, 1).standing, Generation_Standing.Later)
	record.generation = max(u64)
	testing.expect_value(t, plan_generation_row_of(&record, 1).generation, max(i64))
}

@(test)
rollback_of_one_generation_has_no_previous :: proc(t: ^testing.T) {
	history := [1]Applied_Plan_Record{{plan_hash = blake3.Hash(row_hash(1)), generation = 1, principal = 4}}
	_, refusal := plan_rollback_check(history[:], 1)
	testing.expect_value(t, refusal, Plan_Refusal.Empty_History)
	_, refusal = plan_rollback_check(nil, 0)
	testing.expect_value(t, refusal, Plan_Refusal.Empty_History)
	_, refusal = plan_rollback_check(history[:], 1, 1, true)
	testing.expect_value(t, refusal, Plan_Refusal.Already_At_Generation)
}

@(private = "file")
input_row :: proc(name: string, kind: object_cache.Cache_Object_Kind, tag: u8) -> (row: Recipe_Input_Row) {
	copy(row.name[:], name)
	row.kind = Recipe_Object_Kind_Word(kind)
	row.hash = row_hash(tag)
	return row
}

@(test)
recipe_spec_of_parts_refuses_each_damaged_part :: proc(t: ^testing.T) {
	spec: Recipe_Spec
	head := Recipe_Head{output_kind = Recipe_Object_Kind_Word(object_cache.Cache_Object_Kind.Tree), builder_hash = row_hash(9)}
	inputs := [2]Recipe_Input_Row{input_row("src", .Tree, 1), input_row("lib", .Blob, 2)}

	refusal, _ := recipe_spec_of_parts(nil, inputs[:], nil, &spec)
	testing.expect_value(t, refusal, Recipe_Refusal.Buffer_Too_Small)

	for field in 0 ..< 2 {
		bad := head
		switch field {
		case 0:
			bad.source_date_unix = -1
		case 1:
			bad.output_block_limit = min(i64)
		}
		refusal, _ = recipe_spec_of_parts(&bad, inputs[:], nil, &spec)
		testing.expect_value(t, refusal, Recipe_Refusal.Bad_Head_Value)
		testing.expect(t, spec.input_count == 0 && spec.builder_hash == {}, "a refused recipe leaves no spec")
	}

	for bad_kind in ([?]Recipe_Object_Kind_Word{0, 3, max(Recipe_Object_Kind_Word)}) {
		unknown_output := head
		unknown_output.output_kind = bad_kind
		refusal, _ = recipe_spec_of_parts(&unknown_output, inputs[:], nil, &spec)
		testing.expect_value(t, refusal, Recipe_Refusal.Bad_Output_Kind)
	}

	zero_builder := head
	zero_builder.builder_hash = {}
	refusal, _ = recipe_spec_of_parts(&zero_builder, inputs[:], nil, &spec)
	testing.expect_value(t, refusal, Recipe_Refusal.Zero_Builder_Hash)

	many: [MAX_RECIPE_INPUTS + 1]Recipe_Input_Row
	refusal, _ = recipe_spec_of_parts(&head, many[:], nil, &spec)
	testing.expect_value(t, refusal, Recipe_Refusal.Too_Many_Inputs)

	large: [MAX_RECIPE_ARG_BYTES + 1]u8
	refusal, _ = recipe_spec_of_parts(&head, inputs[:], large[:], &spec)
	testing.expect_value(t, refusal, Recipe_Refusal.Arguments_Too_Large)
	refusal, _ = recipe_spec_of_parts(&head, inputs[:], large[:MAX_RECIPE_ARG_BYTES], &spec)
	testing.expect_value(t, refusal, Recipe_Refusal.None)

	damaged := inputs
	damaged[1].name = {}
	bad_index: u32
	refusal, bad_index = recipe_spec_of_parts(&head, damaged[:], nil, &spec)
	testing.expect_value(t, refusal, Recipe_Refusal.Invalid_Input_Name)
	testing.expect_value(t, bad_index, u32(1))

	damaged = inputs
	damaged[1].kind = max(Recipe_Object_Kind_Word)
	refusal, bad_index = recipe_spec_of_parts(&head, damaged[:], nil, &spec)
	testing.expect_value(t, refusal, Recipe_Refusal.Bad_Input_Kind)
	testing.expect_value(t, bad_index, u32(1))

	damaged = inputs
	damaged[1].kind = 7
	refusal, _ = recipe_spec_of_parts(&head, damaged[:], nil, &spec)
	testing.expect_value(t, refusal, Recipe_Refusal.Bad_Input_Kind)

	damaged = inputs
	damaged[1].hash = {}
	refusal, _ = recipe_spec_of_parts(&head, damaged[:], nil, &spec)
	testing.expect_value(t, refusal, Recipe_Refusal.Zero_Input_Hash)

	damaged = inputs
	damaged[1].name = damaged[0].name
	refusal, _ = recipe_spec_of_parts(&head, damaged[:], nil, &spec)
	testing.expect_value(t, refusal, Recipe_Refusal.Duplicate_Input)

	damaged = inputs
	damaged[0].name[20] = 'x'
	refusal, _ = recipe_spec_of_parts(&head, damaged[:], nil, &spec)
	testing.expect_value(t, refusal, Recipe_Refusal.Invalid_Input_Name)
}

@(test)
recipe_from_parts_hashes_as_its_spec_whatever_the_order :: proc(t: ^testing.T) {
	head := Recipe_Head{output_kind = Recipe_Object_Kind_Word(object_cache.Cache_Object_Kind.Tree), builder_hash = row_hash(9)}
	inputs := [2]Recipe_Input_Row{input_row("src", .Tree, 1), input_row("lib", .Blob, 2)}
	swapped := [2]Recipe_Input_Row{inputs[1], inputs[0]}
	first, second: Recipe_Spec
	refusal, _ := recipe_spec_of_parts(&head, inputs[:], nil, &first)
	testing.expect_value(t, refusal, Recipe_Refusal.None)
	refusal, _ = recipe_spec_of_parts(&head, swapped[:], nil, &second)
	testing.expect_value(t, refusal, Recipe_Refusal.None)
	first_hash, _ := recipe_hash(&first)
	second_hash, _ := recipe_hash(&second)
	testing.expect(t, first_hash == second_hash, "the order of the input rows does not change the recipe hash")
}

@(private = "file")
inputs_tree_sandbox :: proc(inputs: []Recipe_Input_Row) -> (sandbox: Builder_Sandbox_Spec, refusal: Recipe_Refusal) {
	head := Recipe_Head{output_kind = Recipe_Object_Kind_Word(object_cache.Cache_Object_Kind.Tree), builder_hash = value_kinds.Hash_Field(inputs_tree_builder_hash())}
	spec: Recipe_Spec
	refusal, _ = recipe_spec_of_parts(&head, inputs, nil, &spec)
	if refusal != .None {
		return {}, refusal
	}
	refusal = builder_sandbox_prepare(&spec, &sandbox)
	return sandbox, refusal
}

@(test)
inputs_tree_builder_refuses_what_it_does_not_build :: proc(t: ^testing.T) {
	inputs := [2]Recipe_Input_Row{input_row("src", .Tree, 1), input_row("lib", .Blob, 2)}
	sandbox, refusal := inputs_tree_sandbox(inputs[:])
	testing.expect_value(t, refusal, Recipe_Refusal.None)
	output: [4096]u8

	_, refusal = inputs_tree_build(nil, output[:])
	testing.expect_value(t, refusal, Recipe_Refusal.Builder_Failed)

	other := sandbox
	other.builder_hash = blake3.Hash(row_hash(9))
	_, refusal = inputs_tree_build(&other, output[:])
	testing.expect_value(t, refusal, Recipe_Refusal.Builder_Needs_Sandbox)

	network := sandbox
	network.allow_network = true
	_, refusal = inputs_tree_build(&network, output[:])
	testing.expect_value(t, refusal, Recipe_Refusal.Sandbox_Violation)

	writable := sandbox
	writable.inputs_read_only = false
	_, refusal = inputs_tree_build(&writable, output[:])
	testing.expect_value(t, refusal, Recipe_Refusal.Sandbox_Violation)

	blob := sandbox
	blob.output_kind = .Blob
	_, refusal = inputs_tree_build(&blob, output[:])
	testing.expect_value(t, refusal, Recipe_Refusal.Sandbox_Violation)

	arguments := sandbox
	arguments.arguments_length = 1
	_, refusal = inputs_tree_build(&arguments, output[:])
	testing.expect_value(t, refusal, Recipe_Refusal.Sandbox_Violation)

	_, refusal = inputs_tree_build(&sandbox, output[:8])
	testing.expect_value(t, refusal, Recipe_Refusal.Malformed_Output)
}

@(test)
inputs_tree_builder_gives_one_tree_whatever_the_order :: proc(t: ^testing.T) {
	inputs := [2]Recipe_Input_Row{input_row("src", .Tree, 1), input_row("lib", .Blob, 2)}
	swapped := [2]Recipe_Input_Row{inputs[1], inputs[0]}
	first_sandbox, _ := inputs_tree_sandbox(inputs[:])
	second_sandbox, _ := inputs_tree_sandbox(swapped[:])
	first, second: [4096]u8
	first_length, first_refusal := inputs_tree_build(&first_sandbox, first[:])
	second_length, second_refusal := inputs_tree_build(&second_sandbox, second[:])
	testing.expect_value(t, first_refusal, Recipe_Refusal.None)
	testing.expect_value(t, second_refusal, Recipe_Refusal.None)
	first_hash, first_tree := tree_hash.tree_hash(first[:first_length])
	second_hash, second_tree := tree_hash.tree_hash(second[:second_length])
	testing.expect_value(t, first_tree, tree_hash.Tree_Refusal.None)
	testing.expect_value(t, second_tree, tree_hash.Tree_Refusal.None)
	testing.expect(t, first_hash == second_hash, "the tree of the inputs does not depend on their order")
	entry, found, _ := tree_hash.tree_lookup(first[:first_length], "src")
	testing.expect(t, found)
	testing.expect_value(t, entry.kind, tree_hash.Tree_Entry_Kind.Tree)
	entry, found, _ = tree_hash.tree_lookup(first[:first_length], "lib")
	testing.expect(t, found)
	testing.expect_value(t, entry.kind, tree_hash.Tree_Entry_Kind.Object)
}

@(test)
pins_lex_line_difference_counts_each_changed_line :: proc(t: ^testing.T) {
	same := "{\n  a = 1,\n}\n"
	changed, _, _, _ := pins_lex_line_difference(transmute([]u8)same, transmute([]u8)same)
	testing.expect_value(t, changed, 0)

	moved := "{\n  a = 2,\n}\n"
	line_number: int
	old_line, new_line: []u8
	changed, line_number, old_line, new_line = pins_lex_line_difference(transmute([]u8)same, transmute([]u8)moved)
	testing.expect_value(t, changed, 1)
	testing.expect_value(t, line_number, 2)
	testing.expect_value(t, string(old_line), "  a = 1,")
	testing.expect_value(t, string(new_line), "  a = 2,")

	two := "{\n  a = 2,\n]\n"
	changed, line_number, old_line, _ = pins_lex_line_difference(transmute([]u8)same, transmute([]u8)two)
	testing.expect_value(t, changed, 2)
	testing.expect_value(t, line_number, 0)
	testing.expect(t, old_line == nil, "two changed lines give no single line")

	longer := "{\n  a = 1,\n}\nextra\n"
	changed, line_number, _, new_line = pins_lex_line_difference(transmute([]u8)same, transmute([]u8)longer)
	testing.expect_value(t, changed, 1)
	testing.expect_value(t, line_number, 4)
	testing.expect_value(t, string(new_line), "extra")

	changed, _, _, _ = pins_lex_line_difference(nil, transmute([]u8)same)
	testing.expect_value(t, changed, 3)
}

@(test)
pins_lex_update_changes_one_line_of_the_canonical_form :: proc(t: ^testing.T) {
	COMMIT :: "6e8a012f30289ebcf888dd6f41e99ace06f3b84e"
	pins: [2]lexicon_pins.Pin
	pins[0], _, _ = lexicon_pins.pin_make("kernel", "https://github.com/sachahjkl/modus", COMMIT, blake3.Hash(row_hash(2)))
	pins[1], _, _ = lexicon_pins.pin_make("odin", "https://github.com/sachahjkl/odin", COMMIT, blake3.Hash(row_hash(4)))
	old_text, new_text: [lexicon_pins.PINS_TEXT_BYTES_MOST]u8
	old_length, _ := lexicon_pins.pins_write_text(pins[:], old_text[:])
	pins[1].tree = blake3.Hash(row_hash(5))
	new_length, _ := lexicon_pins.pins_write_text(pins[:], new_text[:])
	changed, line_number, _, new_line := pins_lex_line_difference(old_text[:old_length], new_text[:new_length])
	testing.expect_value(t, changed, 1)
	testing.expect_value(t, line_number, 10)
	testing.expect(t, strings.has_prefix(string(new_line), "    tree = blake3:"), "the tree of odin moved")
	row := pin_row_of_pin(&pins[1])
	length, ok := text_field_length(row.name[:])
	testing.expect(t, ok && string(row.name[:length]) == "odin")
	testing.expect(t, string(row.commit[:]) == COMMIT && blake3.Hash(row.tree_hash) == blake3.Hash(row_hash(5)))
}

@(private = "file")
Lexicon_Evaluation_Shape :: enum {
	Whole,
	No_Source,
	Zero_Source,
	Bare_Source, // A source that is a bare hash, not a tree: it names no kind.
	Bare_Module, // A module of the development field that is a bare hash, not a module file.
	Write_Only_Store,
	Unknown_Right,
	Right_Twice,
	Store_Twice,
	Module_Twice,
	Unknown_Development_Field,
	Unknown_Lexicon_Field, // A field of the lexicon that names no part of it, as the former name console.
	Text_Module,
	Not_A_Lexicon,
	Trailing_Byte,
}

@(private = "file")
lexicon_evaluation :: proc(buffer: []u8, shape: Lexicon_Evaluation_Shape) -> int {
	writer := declaration_eval.output_writer_start(buffer, {status = .Ok})
	if shape == .Not_A_Lexicon {
		declaration_eval.output_write_integer(&writer, 4)
		return writer.written
	}
	declaration_eval.output_write_u8(&writer, u8(declaration_eval.Value_Tag.Lexicon))
	declaration_eval.output_write_u8(&writer, u8(declaration_eval.Value_Tag.Record))
	field_count: u32 = shape == .No_Source ? 4 : 5
	if shape == .Unknown_Lexicon_Field {
		field_count += 1
	}
	declaration_eval.output_write_u32(&writer, field_count)
	declaration_eval.output_write_string(&writer, "about")
	declaration_eval.output_write_text(&writer, "Provides the kernel lexicon for tests.")
	if shape == .Unknown_Lexicon_Field {
		declaration_eval.output_write_string(&writer, "console")
		declaration_eval.output_write_u8(&writer, u8(declaration_eval.Value_Tag.Record))
		declaration_eval.output_write_u32(&writer, 0)
	}

	declaration_eval.output_write_string(&writer, "development")
	declaration_eval.output_write_u8(&writer, u8(declaration_eval.Value_Tag.Record))
	declaration_eval.output_write_u32(&writer, shape == .Unknown_Development_Field ? 3 : 2)
	declaration_eval.output_write_string(&writer, "modules")
	declaration_eval.output_write_u8(&writer, u8(declaration_eval.Value_Tag.List))
	declaration_eval.output_write_u32(&writer, 2)
	if shape == .Text_Module {
		declaration_eval.output_write_text(&writer, "odin")
	} else {
		declaration_eval.output_write_module_ref(&writer, blake3.Hash(row_hash(1)))
	}
	if shape == .Bare_Module {
		declaration_eval.output_write_hash(&writer, blake3.Hash(row_hash(2)))
	} else {
		declaration_eval.output_write_module_ref(&writer, blake3.Hash(row_hash(shape == .Module_Twice ? 1 : 2)))
	}
	if shape == .Unknown_Development_Field {
		declaration_eval.output_write_string(&writer, "network")
		declaration_eval.output_write_integer(&writer, 1)
	}
	declaration_eval.output_write_string(&writer, "stores")
	declaration_eval.output_write_u8(&writer, u8(declaration_eval.Value_Tag.List))
	declaration_eval.output_write_u32(&writer, 2)
	declaration_eval.output_write_u8(&writer, u8(declaration_eval.Value_Tag.Store_Ref))
	declaration_eval.output_write_string(&writer, "kernel")
	switch shape {
	case .Write_Only_Store:
		declaration_eval.output_write_u32(&writer, 1)
		declaration_eval.output_write_string(&writer, "Write")
	case .Unknown_Right:
		declaration_eval.output_write_u32(&writer, 1)
		declaration_eval.output_write_string(&writer, "Execute")
	case .Right_Twice:
		declaration_eval.output_write_u32(&writer, 2)
		declaration_eval.output_write_string(&writer, "Read")
		declaration_eval.output_write_string(&writer, "Read")
	case .Whole, .No_Source, .Zero_Source, .Bare_Source, .Bare_Module, .Store_Twice, .Module_Twice, .Unknown_Development_Field, .Unknown_Lexicon_Field, .Text_Module, .Not_A_Lexicon, .Trailing_Byte:
		declaration_eval.output_write_u32(&writer, 2)
		declaration_eval.output_write_string(&writer, "Read")
		declaration_eval.output_write_string(&writer, "Write")
	}
	declaration_eval.output_write_u8(&writer, u8(declaration_eval.Value_Tag.Store_Ref))
	declaration_eval.output_write_string(&writer, shape == .Store_Twice ? "kernel" : "notes")
	declaration_eval.output_write_u32(&writer, 1)
	declaration_eval.output_write_string(&writer, "Read")

	declaration_eval.output_write_string(&writer, "license")
	declaration_eval.output_write_text(&writer, "MIT")

	declaration_eval.output_write_string(&writer, "outputs")
	declaration_eval.output_write_u8(&writer, u8(declaration_eval.Value_Tag.Record))
	declaration_eval.output_write_u32(&writer, 0)

	if shape != .No_Source {
		declaration_eval.output_write_string(&writer, "source")
		if shape == .Bare_Source {
			declaration_eval.output_write_hash(&writer, blake3.Hash(row_hash(7)))
		} else {
			declaration_eval.output_write_tree(&writer, shape == .Zero_Source ? blake3.Hash{} : blake3.Hash(row_hash(7)))
		}
	}
	if shape == .Trailing_Byte {
		declaration_eval.output_write_u8(&writer, 0)
	}
	return writer.written
}

@(test)
lexicon_of_evaluation_reads_source_and_development :: proc(t: ^testing.T) {
	buffer: [2048]u8
	length := lexicon_evaluation(buffer[:], .Whole)
	declaration: Lexicon_Declaration
	refusal := lexicon_declaration_of_evaluation(transmute([]u8)string("kernel"), buffer[:length], &declaration)
	testing.expect_value(t, refusal, Lexicon_Refusal.None)
	testing.expect(t, declaration.lexicon_tree_hash == blake3.Hash(row_hash(7)), "the tree of the lexicon is its field source")
	testing.expect_value(t, string(declaration.name_bytes[:declaration.name_length]), "kernel")
	testing.expect(t, declaration.has_development_field)
	testing.expect_value(t, declaration.development_module_count, u32(2))
	testing.expect_value(t, declaration.development_store_count, u32(2))
	testing.expect_value(t, declaration.development_stores[0].rights_word, u64(Plan_Store_Rights.Read_Write))
	testing.expect_value(t, declaration.development_stores[1].rights_word, u64(Plan_Store_Rights.Read_Only))
	name := development_module_name(blake3.Hash(row_hash(1)))
	testing.expect_value(t, string(declaration.development_modules[0].name_bytes[:declaration.development_modules[0].name_length]), string(name[:]))
	testing.expect(t, lex_field_name_valid(name[:]), "the name of a development module is a Lex name")
}

@(test)
lexicon_of_evaluation_refuses_each_damaged_evaluation :: proc(t: ^testing.T) {
	buffer: [2048]u8
	declaration: Lexicon_Declaration
	kernel := transmute([]u8)string("kernel")

	testing.expect_value(t, lexicon_declaration_of_evaluation(kernel, nil, &declaration), Lexicon_Refusal.Bad_Evaluation)
	testing.expect_value(t, lexicon_declaration_of_evaluation(kernel, buffer[:10], &declaration), Lexicon_Refusal.Bad_Evaluation)

	refused, _ := declaration_eval.output_write_refusal(buffer[:], .Parse_Error, 1, 2, 3, "no")
	testing.expect_value(t, lexicon_declaration_of_evaluation(kernel, buffer[:refused], &declaration), Lexicon_Refusal.Evaluation_Refused)

	cases := [?]struct {
		shape:   Lexicon_Evaluation_Shape,
		refusal: Lexicon_Refusal,
	}{
		{.Not_A_Lexicon, .Not_A_Lexicon},
		{.No_Source, .Missing_Field},
		{.Zero_Source, .Zero_Hash},
		{.Bare_Source, .Missing_Field},
		{.Bare_Module, .Invalid_Module_Name},
		{.Write_Only_Store, .Bad_Store_Rights},
		{.Unknown_Right, .Bad_Store_Rights},
		{.Right_Twice, .Bad_Store_Rights},
		{.Store_Twice, .Duplicate_Store},
		{.Module_Twice, .Duplicate_Module},
		{.Unknown_Development_Field, .Unknown_Field},
		{.Unknown_Lexicon_Field, .Unknown_Field},
		{.Text_Module, .Invalid_Module_Name},
		{.Trailing_Byte, .Bad_Evaluation},
	}
	for item in cases {
		length := lexicon_evaluation(buffer[:], item.shape)
		refusal := lexicon_declaration_of_evaluation(kernel, buffer[:length], &declaration)
		testing.expectf(t, refusal == item.refusal, "%v: %v, expected %v", item.shape, refusal, item.refusal)
		testing.expect(t, declaration.name_length == 0 && declaration.lexicon_tree_hash == {}, "a refused evaluation leaves no declaration")
	}

	length := lexicon_evaluation(buffer[:], .Whole)
	for name in ([?]string{"", "1kernel", "a-b", "if"}) {
		refusal := lexicon_declaration_of_evaluation(transmute([]u8)name, buffer[:length], &declaration)
		testing.expectf(t, refusal == .Unknown_Lexicon, "the name %q is no Lex name", name)
	}
	testing.expect_value(t, lexicon_declaration_of_evaluation(kernel, buffer[:length], nil), Lexicon_Refusal.Buffer_Too_Small)

	damaged := buffer
	damaged[length - 1] ~= 0xFF
	testing.expect(t, lexicon_declaration_of_evaluation(kernel, damaged[:length], &declaration) == .None, "a changed hash byte is still a hash")
	damaged = buffer
	damaged[declaration_eval.OUTPUT_HEADER_BYTES] = 200
	testing.expect_value(t, lexicon_declaration_of_evaluation(kernel, damaged[:length], &declaration), Lexicon_Refusal.Bad_Evaluation)
}

@(test)
text_field_length_refuses_a_hidden_tail :: proc(t: ^testing.T) {
	field: [8]u8
	length, ok := text_field_length(field[:])
	testing.expect(t, ok)
	testing.expect_value(t, length, 0)
	field = {'a', 'b', 'c', 'd', 'e', 'f', 'g', 'h'}
	length, ok = text_field_length(field[:])
	testing.expect(t, ok)
	testing.expect_value(t, length, 8)
	field = {'a', 0, 'c', 0, 0, 0, 0, 0}
	_, ok = text_field_length(field[:])
	testing.expect(t, !ok)
}

@(test)
publish_row_layout_has_zero_padding_and_exact_offsets :: proc(t: ^testing.T) {
	testing.expect_value(t, size_of(Publish_Row), 120)
	testing.expect_value(t, int(offset_of(Publish_Row, recipe_hash)), 0)
	testing.expect_value(t, int(offset_of(Publish_Row, output_hash)), 32)
	testing.expect_value(t, int(offset_of(Publish_Row, signer_public_key)), 64)
	testing.expect_value(t, int(offset_of(Publish_Row, objects_uploaded)), 96)
	testing.expect_value(t, int(offset_of(Publish_Row, objects_skipped)), 104)
	testing.expect_value(t, int(offset_of(Publish_Row, bytes_uploaded)), 112)
	row := Publish_Row {
		recipe_hash       = row_hash(1),
		output_hash       = row_hash(2),
		signer_public_key = row_hash(3),
		objects_uploaded  = 5,
		objects_skipped   = 2,
		bytes_uploaded    = 1_234_567,
	}
	testing.expect_value(t, row.objects_uploaded, u64(5))
	testing.expect_value(t, row.objects_skipped, u64(2))
	testing.expect_value(t, row.bytes_uploaded, u64(1_234_567))
}
