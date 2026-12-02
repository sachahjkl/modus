#+build !freestanding
package lexicons_core

import "core:mem"
import "core:testing"
import "modus:contract/blake3"
import "modus:contract/declaration_eval"
import "modus:contract/lexicon_pins"
import "modus:contract/object_cache"
import pr "modus:contract/plans_recipes"
import "modus:lex_evaluator"

// lexicons_test_tables_init empties table with a memory store that the test
// frees.
lexicons_test_tables_init :: proc(table: ^Loaded_Lexicons) -> ^pr.Memory_Private_Store {
	store := new(pr.Memory_Private_Store)
	loaded_lexicons_init(table, pr.memory_private_store_port(store))
	return store
}

// The commit that the pins of the tests name.
LEXICONS_TEST_COMMIT :: "6e8a012f30289ebcf888dd6f41e99ace06f3b84e"

// lexicons_test_pins_text writes the canonical pins.lex of two inputs,
// kernel and odin, at the trees that the test gives.
lexicons_test_pins_text :: proc(kernel_tree, odin_tree: blake3.Hash) -> string {
	pins: [2]lexicon_pins.Pin
	pins[0], _, _ = lexicon_pins.pin_make("kernel", "https://github.com/sachahjkl/modus", LEXICONS_TEST_COMMIT, kernel_tree)
	pins[1], _, _ = lexicon_pins.pin_make("odin", "https://github.com/sachahjkl/odin", LEXICONS_TEST_COMMIT, odin_tree)
	text := make([]u8, lexicon_pins.PINS_TEXT_BYTES_MOST, context.temp_allocator)
	written, problem := lexicon_pins.pins_write_text(pins[:], text)
	assert(problem.refusal == .None)
	return string(text[:written])
}

// lexicons_test_pins_evaluation evaluates a text of pins.lex with the one
// evaluator of Lex, as the evaluation process does for the service.
lexicons_test_pins_evaluation :: proc(text: string) -> []u8 {
	workspace := new(lex_evaluator.Declaration_Workspace, context.temp_allocator)
	pools := lex_evaluator.declaration_pools_of_scale(0)
	memory, _ := mem.alloc_bytes(lex_evaluator.declaration_workspace_bytes(pools), 64, context.temp_allocator)
	carved := lex_evaluator.declaration_workspace_carve(workspace, memory, pools)
	assert(carved)
	output := make([]u8, lexicon_pins.PINS_OUTPUT_BYTES_MOST, context.temp_allocator)
	written, fits := lex_evaluator.declaration_evaluate_to_buffer(workspace, text, "", {stack_bytes = 2 * 1024 * 1024}, output)
	assert(fits)
	return output[:written]
}

@(private = "file")
store_hash :: proc(tag: u8) -> blake3.Hash {
	data := [3]u8{'p', 's', tag}
	return blake3.hash(data[:])
}

@(private = "file")
store_evaluation :: proc(buffer: []u8) -> int {
	writer := declaration_eval.output_writer_start(buffer, {status = .Ok})
	declaration_eval.output_write_u8(&writer, u8(declaration_eval.Value_Tag.Lexicon))
	declaration_eval.output_write_u8(&writer, u8(declaration_eval.Value_Tag.Record))
	declaration_eval.output_write_u32(&writer, 3)
	declaration_eval.output_write_string(&writer, "about")
	declaration_eval.output_write_text(&writer, "Provides a test lexicon.")
	declaration_eval.output_write_string(&writer, "license")
	declaration_eval.output_write_text(&writer, "MIT")
	declaration_eval.output_write_string(&writer, "source")
	declaration_eval.output_write_tree(&writer, store_hash(7))
	return writer.written
}


// Store_Fixture holds a loaded lexicon "kernel" of principal 1 with two pins.
@(private = "file")
Store_Fixture :: struct {
	state:      ^Lexicons_State,
	table:      ^Loaded_Lexicons,
	store:      ^pr.Memory_Private_Store,
	evaluation: [512]u8,
	evaluation_length: int,
	pins:       []u8,
}

@(private = "file")
fixture_make :: proc(t: ^testing.T) -> ^Store_Fixture {
	fixture := new(Store_Fixture)
	fixture.state = new(Lexicons_State)
	fixture.table = new(Loaded_Lexicons)
	state_init(fixture.state)
	fixture.store = lexicons_test_tables_init(fixture.table)
	fixture.evaluation_length = store_evaluation(fixture.evaluation[:])
	fixture.pins = lexicons_test_pins_evaluation(lexicons_test_pins_text(store_hash(2), store_hash(4)))
	count, refusal := load_lexicon(fixture.table, fixture.state, 1, transmute([]u8)string("kernel"), fixture.evaluation[:fixture.evaluation_length], fixture.pins)
	testing.expect_value(t, refusal, pr.Lexicon_Refusal.None)
	testing.expect_value(t, count, 2)
	return fixture
}

@(private = "file")
fixture_free :: proc(fixture: ^Store_Fixture) {
	free(fixture.store)
	free(fixture.table)
	free(fixture.state)
	free(fixture)
}

// fixture_restart drops the memory of the service and keeps its store, as a
// service that starts again.
@(private = "file")
fixture_restart :: proc(fixture: ^Store_Fixture) {
	fixture.table^ = {}
	fixture.table.store = pr.memory_private_store_port(fixture.store)
	state_init(fixture.state)
}

@(private = "file")
fixture_object :: proc(fixture: ^Store_Fixture) -> ^pr.Memory_Private_Object {
	name := pr.lexicon_object_name(1, transmute([]u8)string("kernel"))
	return pr.memory_private_store_find(fixture.store, pr.private_object_name_text(&name))
}

@(test)
an_update_writes_pins_lex_to_the_store_and_a_restart_reads_it :: proc(t: ^testing.T) {
	fixture := fixture_make(t)
	defer fixture_free(fixture)
	kernel := transmute([]u8)string("kernel")
	testing.expect(t, fixture_object(fixture) != nil, "the load wrote the lexicon object")

	old_text, new_text: [lexicon_pins.PINS_TEXT_BYTES_MOST]u8
	outcome, refusal := update_pin(fixture.table, fixture.state, 1, kernel, transmute([]u8)string("odin"), store_hash(9), old_text[:], new_text[:])
	testing.expect_value(t, refusal, pr.Lexicon_Refusal.None)
	testing.expect_value(t, outcome.changed_lines, 1)
	testing.expect(t, outcome.old_tree_hash == store_hash(4) && outcome.new_tree_hash == store_hash(9))
	new_pins := string(new_text[:outcome.new_length])
	testing.expect_value(t, new_pins, lexicons_test_pins_text(store_hash(2), store_hash(9)))

	// The object holds the new pins whole, as the evaluation of the new
	// pins.lex gives them: the same value, past a header whose count of
	// steps is the evaluator's own.
	object := fixture_object(fixture)
	evaluation, pins_output, decoded := pr.decode_lexicon_object(object.bytes[:object.length], kernel)
	testing.expect(t, decoded)
	evaluated := lexicons_test_pins_evaluation(new_pins)
	testing.expect_value(t, string(pins_output[declaration_eval.OUTPUT_HEADER_BYTES:]), string(evaluated[declaration_eval.OUTPUT_HEADER_BYTES:]))
	testing.expect_value(t, string(evaluation), string(fixture.evaluation[:fixture.evaluation_length]))

	// A restart reads the lexicon from the store, with the moved pin.
	fixture_restart(fixture)
	testing.expect(t, find_loaded(fixture.table, 1, kernel) == nil, "the memory is empty after a restart")
	lexicon, read_refusal := lexicon_of(fixture.table, fixture.state, 1, kernel)
	testing.expect_value(t, read_refusal, pr.Lexicon_Refusal.None)
	testing.expect_value(t, lexicon.pin_count, 2)
	testing.expect(t, lexicon.pins[1].tree == store_hash(9), "the store keeps the moved pin")
	_, registered := lookup_lexicon(fixture.state, "kernel")
	testing.expect(t, registered, "a lexicon read back is registered for enter")
	// Another principal never reads the lexicon of principal 1.
	_, other := lexicon_of(fixture.table, fixture.state, 2, kernel)
	testing.expect_value(t, other, pr.Lexicon_Refusal.Unknown_Lexicon)
}

@(test)
an_update_that_the_store_refuses_leaves_the_pins_and_the_object :: proc(t: ^testing.T) {
	fixture := fixture_make(t)
	defer fixture_free(fixture)
	kernel := transmute([]u8)string("kernel")
	object := fixture_object(fixture)
	before := string(object.bytes[:object.length])
	pins_before := find_loaded(fixture.table, 1, kernel).pins
	fixture.store.writes_allowed = fixture.store.writes
	old_text, new_text: [lexicon_pins.PINS_TEXT_BYTES_MOST]u8
	_, refusal := update_pin(fixture.table, fixture.state, 1, kernel, transmute([]u8)string("odin"), store_hash(9), old_text[:], new_text[:])
	testing.expect_value(t, refusal, pr.Lexicon_Refusal.Store_Failed)
	testing.expect(t, find_loaded(fixture.table, 1, kernel).pins == pins_before, "a refused update moves no pin")
	testing.expect_value(t, string(object.bytes[:object.length]), before)
	// The same hash again changes no line, so it needs no write.
	same, same_refusal := update_pin(fixture.table, fixture.state, 1, kernel, transmute([]u8)string("odin"), store_hash(4), old_text[:], new_text[:])
	testing.expect_value(t, same_refusal, pr.Lexicon_Refusal.None)
	testing.expect_value(t, same.changed_lines, 0)
	// A load that the store refuses keeps no lexicon.
	_, load_refusal := load_lexicon(fixture.table, fixture.state, 1, transmute([]u8)string("other"), fixture.evaluation[:fixture.evaluation_length], nil)
	testing.expect_value(t, load_refusal, pr.Lexicon_Refusal.Store_Failed)
	testing.expect(t, find_loaded(fixture.table, 1, transmute([]u8)string("other")) == nil)
	_, other_registered := lookup_lexicon(fixture.state, "other")
	testing.expect(t, !other_registered, "a refused load registers nothing")
}

@(test)
a_damaged_lexicon_object_is_refused_whole :: proc(t: ^testing.T) {
	fixture := fixture_make(t)
	defer fixture_free(fixture)
	kernel := transmute([]u8)string("kernel")
	object := fixture_object(fixture)
	saved := new_clone(object^)
	defer free(saved)
	head := 20 + pr.MAX_ENTRY_NAME_BYTES
	damages := [?]struct {
		offset: int,
		length: int,
	} {
		{0, -1}, // The magic.
		{8, -1}, // The length of the name.
		{12, -1}, // The length of the evaluation.
		{16, -1}, // The length of the pins.
		{20, -1}, // A byte of the name: another lexicon.
		{20 + 10, -1}, // A byte after the name.
		{head + 1, -1}, // A byte of the evaluation.
		{-1, head - 1}, // Shorter than its head.
		{-1, saved.length - 1}, // One byte of the pins missing.
		{-1, saved.length + 1}, // One byte more.
	}
	for damage, index in damages {
		object^ = saved^
		if damage.offset >= 0 {
			object.bytes[damage.offset] ~= 0x5a
		} else {
			object.length = damage.length
		}
		fixture_restart(fixture)
		_, refusal := lexicon_of(fixture.table, fixture.state, 1, kernel)
		testing.expectf(t, refusal == .Store_Damaged, "damage %d: %v", index, refusal)
		testing.expect(t, find_loaded(fixture.table, 1, kernel) == nil)
	}
	// Pins in the object that are no pins: a text in place of an output,
	// and an output whose pins are not the one form.
	bad_pins := [?][]u8{transmute([]u8)string("{ kernel = nonsense }"), lexicons_test_pins_evaluation("{ kernel = { tree = blake3:0000000000000000000000000000000000000000000000000000000000000001 } }")}
	for bytes in bad_pins {
		object^ = saved^
		written, encoded := pr.encode_lexicon_object(kernel, fixture.evaluation[:fixture.evaluation_length], bytes, object.bytes[:])
		testing.expect(t, encoded)
		object.length = written
		fixture_restart(fixture)
		_, bad := lexicon_of(fixture.table, fixture.state, 1, kernel)
		testing.expect_value(t, bad, pr.Lexicon_Refusal.Store_Damaged)
	}
	// The object whole again: the lexicon reads.
	object^ = saved^
	fixture_restart(fixture)
	_, whole := lexicon_of(fixture.table, fixture.state, 1, kernel)
	testing.expect_value(t, whole, pr.Lexicon_Refusal.None)
}

@(test)
the_recipe_of_a_lexicon_names_each_pin :: proc(t: ^testing.T) {
	fixture := fixture_make(t)
	defer fixture_free(fixture)
	kernel := transmute([]u8)string("kernel")
	spec := new(pr.Recipe_Spec, context.temp_allocator)
	refusal := inputs_recipe(fixture.table, fixture.state, 1, kernel, spec)
	testing.expect_value(t, refusal, pr.Lexicon_Refusal.None)
	testing.expect(t, spec.builder_hash == pr.inputs_tree_builder_hash())
	testing.expect_value(t, spec.output_kind, object_cache.Cache_Object_Kind.Tree)
	testing.expect_value(t, spec.input_count, u32(2))
	testing.expect_value(t, string(spec.inputs[1].name_bytes[:spec.inputs[1].name_length]), "odin")
	testing.expect(t, spec.inputs[1].hash == store_hash(4), "an input is the tree hash of its pin")
	first, _ := pr.recipe_hash(spec)

	// A moved pin gives another recipe; moving it back gives the first one.
	old_text, new_text: [lexicon_pins.PINS_TEXT_BYTES_MOST]u8
	update_pin(fixture.table, fixture.state, 1, kernel, transmute([]u8)string("odin"), store_hash(9), old_text[:], new_text[:])
	inputs_recipe(fixture.table, fixture.state, 1, kernel, spec)
	moved, _ := pr.recipe_hash(spec)
	testing.expect(t, moved != first, "a moved pin changes the recipe")
	update_pin(fixture.table, fixture.state, 1, kernel, transmute([]u8)string("odin"), store_hash(4), old_text[:], new_text[:])
	inputs_recipe(fixture.table, fixture.state, 1, kernel, spec)
	back, _ := pr.recipe_hash(spec)
	testing.expect(t, back == first, "the recipe of the same pins has the same hash")

	// A lexicon with no pin has no input to build, and an unknown lexicon
	// has no recipe.
	_, empty := load_lexicon(fixture.table, fixture.state, 1, transmute([]u8)string("empty"), fixture.evaluation[:fixture.evaluation_length], nil)
	testing.expect_value(t, empty, pr.Lexicon_Refusal.None)
	no_pin := inputs_recipe(fixture.table, fixture.state, 1, transmute([]u8)string("empty"), spec)
	testing.expect_value(t, no_pin, pr.Lexicon_Refusal.Pin_Not_Found)
	unknown := inputs_recipe(fixture.table, fixture.state, 1, transmute([]u8)string("absent"), spec)
	testing.expect_value(t, unknown, pr.Lexicon_Refusal.Unknown_Lexicon)
}

@(test)
an_invalid_lexicon_or_pins_lex_writes_nothing :: proc(t: ^testing.T) {
	fixture := fixture_make(t)
	defer fixture_free(fixture)
	writes := fixture.store.writes
	other := transmute([]u8)string("other")
	_, bad_evaluation := load_lexicon(fixture.table, fixture.state, 1, other, fixture.evaluation[:10], nil)
	testing.expect_value(t, bad_evaluation, pr.Lexicon_Refusal.Bad_Evaluation)
	// Texts of pins.lex that the evaluation refuses, or whose value is not
	// the one form: the old form of the service among them. Each is
	// refused as its evaluation, and as raw text in place of an output.
	HASH :: "blake3:0000000000000000000000000000000000000000000000000000000000000001"
	bad_pins := [?]struct {
		text:    string,
		refusal: lexicon_pins.Pins_Refusal,
	} {
		{"{ kernel = nonsense }", .Evaluation_Refused},
		{"{ kernel = { source = blake3:00, tree = blake3:00 } }", .Evaluation_Refused},
		{"{", .Evaluation_Refused},
		{"{ kernel = { source = " + HASH + ", tree = " + HASH + " } }", .Field_Unknown},
		{"{ kernel = { address = \"https://github.com/a/b\", tree = " + HASH + " } }", .Field_Missing},
		{"[]", .Not_A_Record},
	}
	for item in bad_pins {
		problem: lexicon_pins.Pins_Problem
		_, refusal := load_lexicon(fixture.table, fixture.state, 1, other, fixture.evaluation[:fixture.evaluation_length], lexicons_test_pins_evaluation(item.text), &problem)
		testing.expectf(t, refusal == .Pins_Refused && problem.refusal == item.refusal, "%q: %v %v", item.text, refusal, problem.refusal)
		if item.refusal == .Evaluation_Refused {
			testing.expectf(t, problem.line == 1 && problem.column > 0, "%q: the refusal has its place", item.text)
		}
		_, refusal = load_lexicon(fixture.table, fixture.state, 1, other, fixture.evaluation[:fixture.evaluation_length], transmute([]u8)item.text, &problem)
		testing.expectf(t, refusal == .Pins_Refused && problem.refusal == .Output_Not_Read, "%q as text: %v %v", item.text, refusal, problem.refusal)
	}
	long_evaluation := make([]u8, MAX_LEXICON_EVALUATION_BYTES + 1)
	defer delete(long_evaluation)
	_, too_long := load_lexicon(fixture.table, fixture.state, 1, other, long_evaluation, nil)
	testing.expect_value(t, too_long, pr.Lexicon_Refusal.Bad_Evaluation)
	testing.expect_value(t, fixture.store.writes, writes)
	testing.expect(t, find_loaded(fixture.table, 1, other) == nil)
}
