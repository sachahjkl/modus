#+build !freestanding
package lexicons_core

import "core:strings"
import "core:testing"
import "modus:contract/blake3"
import "modus:contract/declaration_eval"
import "modus:contract/lexicon_pins"
import pr "modus:contract/plans_recipes"

@(private = "file")
loaded_hash :: proc(tag: u8) -> blake3.Hash {
	data := [3]u8{'l', 'd', tag}
	return blake3.hash(data[:])
}

@(private = "file")
lexicon_evaluation_bytes :: proc(buffer: []u8) -> int {
	writer := declaration_eval.output_writer_start(buffer, {status = .Ok})
	declaration_eval.output_write_u8(&writer, u8(declaration_eval.Value_Tag.Lexicon))
	declaration_eval.output_write_u8(&writer, u8(declaration_eval.Value_Tag.Record))
	declaration_eval.output_write_u32(&writer, 3)
	declaration_eval.output_write_string(&writer, "about")
	declaration_eval.output_write_text(&writer, "Provides a test lexicon.")
	declaration_eval.output_write_string(&writer, "license")
	declaration_eval.output_write_text(&writer, "MIT")
	declaration_eval.output_write_string(&writer, "source")
	declaration_eval.output_write_tree(&writer, loaded_hash(7))
	return writer.written
}


@(test)
an_update_moves_one_input_as_one_line :: proc(t: ^testing.T) {
	state := new(Lexicons_State)
	defer free(state)
	table := new(Loaded_Lexicons)
	defer free(table)
	state_init(state)
	store := lexicons_test_tables_init(table)
	defer free(store)
	evaluation: [512]u8
	evaluation_length := lexicon_evaluation_bytes(evaluation[:])
	pins := lexicons_test_pins_evaluation(lexicons_test_pins_text(loaded_hash(2), loaded_hash(4)))
	kernel := transmute([]u8)string("kernel")
	count, refusal := load_lexicon(table, state, 1, kernel, evaluation[:evaluation_length], pins)
	testing.expect_value(t, refusal, pr.Lexicon_Refusal.None)
	testing.expect_value(t, count, 2)
	_, registered := lookup_lexicon(state, "kernel")
	testing.expect(t, registered, "a loaded lexicon is registered for enter")

	old_text, new_text: [lexicon_pins.PINS_TEXT_BYTES_MOST]u8
	outcome: Pin_Update_Outcome
	outcome, refusal = update_pin(table, state, 1, kernel, transmute([]u8)string("odin"), loaded_hash(9), old_text[:], new_text[:])
	testing.expect_value(t, refusal, pr.Lexicon_Refusal.None)
	testing.expect_value(t, outcome.changed_lines, 1)
	// The tree of odin is line 10: "{", five lines of kernel, then the
	// name, the address and the commit of odin.
	testing.expect_value(t, outcome.line_number, 10)
	testing.expect(t, string(outcome.new_line) == strings.concatenate({"    tree = blake3:", hash_hex(loaded_hash(9)), ","}, context.temp_allocator), "the new line is the tree of odin")
	testing.expect(t, outcome.old_tree_hash == loaded_hash(4), "the old tree of the input")
	testing.expect(t, outcome.new_tree_hash == loaded_hash(9), "the new tree of the input")
	lexicon := find_loaded(table, 1, kernel)
	testing.expect(t, lexicon.pins[1].tree == loaded_hash(9), "the pin moved")
	testing.expect(t, lexicon_pins.pin_commit(&lexicon.pins[1]) == LEXICONS_TEST_COMMIT, "the commit of the pin stays")
	testing.expect(t, lexicon.pins[0].tree == loaded_hash(2), "the other pin stays")

	outcome, refusal = update_pin(table, state, 1, kernel, transmute([]u8)string("odin"), loaded_hash(9), old_text[:], new_text[:])
	testing.expect_value(t, refusal, pr.Lexicon_Refusal.None)
	testing.expect_value(t, outcome.changed_lines, 0)
}

@(test)
an_update_refuses_and_leaves_the_pins :: proc(t: ^testing.T) {
	state := new(Lexicons_State)
	defer free(state)
	table := new(Loaded_Lexicons)
	defer free(table)
	state_init(state)
	store := lexicons_test_tables_init(table)
	defer free(store)
	evaluation: [512]u8
	evaluation_length := lexicon_evaluation_bytes(evaluation[:])
	pins := lexicons_test_pins_evaluation(lexicons_test_pins_text(loaded_hash(2), loaded_hash(4)))
	kernel := transmute([]u8)string("kernel")
	load_lexicon(table, state, 1, kernel, evaluation[:evaluation_length], pins)
	before := find_loaded(table, 1, kernel).pins
	old_text, new_text: [lexicon_pins.PINS_TEXT_BYTES_MOST]u8

	cases := [?]struct {
		principal: u64,
		lexicon:   string,
		input:     string,
		hash:      blake3.Hash,
		refusal:   pr.Lexicon_Refusal,
	}{
		{2, "kernel", "odin", loaded_hash(9), .Unknown_Lexicon},
		{1, "other", "odin", loaded_hash(9), .Unknown_Lexicon},
		{1, "kernel", "nasm", loaded_hash(9), .Pin_Not_Found},
		{1, "kernel", "", loaded_hash(9), .Invalid_Pin_Name},
		{1, "kernel", "o-d", loaded_hash(9), .Invalid_Pin_Name},
		{1, "kernel", "odin", {}, .Zero_Hash},
	}
	for item in cases {
		_, refusal := update_pin(table, state, item.principal, transmute([]u8)item.lexicon, transmute([]u8)item.input, item.hash, old_text[:], new_text[:])
		testing.expectf(t, refusal == item.refusal, "%v: %v, expected %v", item, refusal, item.refusal)
	}
	_, refusal := update_pin(table, state, 1, kernel, transmute([]u8)string("odin"), loaded_hash(9), old_text[:10], new_text[:])
	testing.expect_value(t, refusal, pr.Lexicon_Refusal.Buffer_Too_Small)
	testing.expect(t, find_loaded(table, 1, kernel).pins == before, "a refused update moves no pin")
}

@(test)
a_refused_load_changes_no_lexicon :: proc(t: ^testing.T) {
	state := new(Lexicons_State)
	defer free(state)
	table := new(Loaded_Lexicons)
	defer free(table)
	state_init(state)
	store := lexicons_test_tables_init(table)
	defer free(store)
	evaluation: [512]u8
	evaluation_length := lexicon_evaluation_bytes(evaluation[:])
	kernel := transmute([]u8)string("kernel")
	_, refusal := load_lexicon(table, state, 1, kernel, evaluation[:evaluation_length], lexicons_test_pins_evaluation("{ kernel = nonsense }"))
	testing.expect_value(t, refusal, pr.Lexicon_Refusal.Pins_Refused)
	testing.expect(t, find_loaded(table, 1, kernel) == nil, "a refused load keeps no lexicon")
	_, refusal = load_lexicon(table, state, 1, kernel, evaluation[:10], nil)
	testing.expect_value(t, refusal, pr.Lexicon_Refusal.Bad_Evaluation)

	name: [2]u8 = {'p', 'a'}
	for index in 0 ..< MAX_LOADED_LEXICONS {
		name[1] = 'a' + u8(index)
		_, refusal = load_lexicon(table, state, 1, name[:], evaluation[:evaluation_length], nil)
		testing.expect_value(t, refusal, pr.Lexicon_Refusal.None)
	}
	_, refusal = load_lexicon(table, state, 1, kernel, evaluation[:evaluation_length], nil)
	testing.expect_value(t, refusal, pr.Lexicon_Refusal.Lexicon_Limit_Reached)
	name[1] = 'a'
	_, refusal = load_lexicon(table, state, 1, name[:], evaluation[:evaluation_length], nil)
	testing.expect_value(t, refusal, pr.Lexicon_Refusal.None)
}

@(private = "file")
hash_hex :: proc(hash: blake3.Hash) -> string {
	digits := "0123456789abcdef"
	text := make([]u8, 2 * len(hash), context.temp_allocator)
	for value, index in hash {
		text[2 * index] = digits[value >> 4]
		text[2 * index + 1] = digits[value & 0x0F]
	}
	return string(text)
}
