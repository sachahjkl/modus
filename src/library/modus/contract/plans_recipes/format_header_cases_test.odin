#+build !freestanding
#+build !modus
package plans_recipes

import "core:testing"
import "modus:contract/blake3"
import "modus:contract/format_header"
import "modus:contract/object_cache"
import "modus:contract/value_kinds"

// header_cases_refused gives each case of format_header to a decoder, on a
// copy of good bytes, and checks the refusal of each one.
@(private = "file")
header_cases_refused :: proc(t: ^testing.T, good: []u8, format: format_header.Format, refused: proc(bytes: []u8) -> bool) {
	for header_case in format_header.Header_Case {
		changed := make([]u8, len(good), context.temp_allocator)
		copy(changed, good)
		testing.expectf(t, refused(format_header.header_case_write(changed, format, header_case)), "%v, %v: taken", format, header_case)
	}
	testing.expectf(t, !refused(good), "%v: the good bytes are refused", format)
}

// The plan generation, the current plan, the lexicon object and the
// realisation object refuse the version 0, one before, one after, the
// largest u32, another magic and a header of 11 bytes; their good bytes
// read last.
@(test)
the_records_of_the_plans_and_the_recipes_refuse_each_header_case :: proc(t: ^testing.T) {
	row: Plan_Entry_Row
	copy(row.name[:], "console")
	row.kind_word = i64(Plan_Entry_Kind.Start_Module)
	row.module_hash = value_kinds.Hash_Field(blake3.hash([]u8{'m'}))
	rows := [1]Plan_Entry_Row{row}
	plan := test_plan(0, 0)
	plan_refusal, _ := plan_of_rows(0, rows[:], &plan)
	testing.expect_value(t, plan_refusal, Plan_Refusal.None)
	digest, _ := plan_hash(&plan)
	applied := Applied_Plan_Record{plan_hash = digest, generation = 1}
	generation := make([]u8, plan_generation_size(plan.entry_count), context.temp_allocator)
	generation_written, generation_refusal := encode_plan_generation(&applied, &plan, generation)
	testing.expect_value(t, generation_refusal, Plan_Refusal.None)
	header_cases_refused(t, generation[:generation_written], .Plan_Generation, proc(bytes: []u8) -> bool {
		decoded := test_plan(0, 0)
		_, refusal := decode_plan_generation(bytes, 0, 1, &decoded)
		return refusal != .None
	})

	current := Plan_Current_Record{principal = 3, current_generation = 1, highest_generation = 2, current_plan_hash = blake3.hash([]u8{1})}
	current_bytes: [256]u8
	current_written, current_refusal := encode_plan_current(&current, current_bytes[:])
	testing.expect_value(t, current_refusal, Plan_Refusal.None)
	header_cases_refused(t, current_bytes[:current_written], .Plan_Current, proc(bytes: []u8) -> bool {
		_, refusal := decode_plan_current(bytes, 3)
		return refusal != .None
	})

	lexicon: [256]u8
	lexicon_written, lexicon_ok := encode_lexicon_object(transmute([]u8)string("kernel"), transmute([]u8)string("eval"), transmute([]u8)string("pins"), lexicon[:])
	testing.expect(t, lexicon_ok)
	header_cases_refused(t, lexicon[:lexicon_written], .Lexicon_Object, proc(bytes: []u8) -> bool {
		_, _, decoded := decode_lexicon_object(bytes, transmute([]u8)string("kernel"))
		return !decoded
	})

	record := object_cache.Realisation_Record{recipe_hash = blake3.hash([]u8{'r'}), output_hash = blake3.hash([]u8{'o'}), output_kind = .Blob}
	realisation: [REALISATION_OBJECT_HEAD_SIZE]u8
	realisation_written, realisation_refusal := encode_realisation_object(&record, 1, 1, realisation[:])
	testing.expect_value(t, realisation_refusal, Recipe_Refusal.None)
	header_cases_refused(t, realisation[:realisation_written], .Realisation_Object, proc(bytes: []u8) -> bool {
		_, _, _, head_refusal := realisation_object_head_read(bytes)
		_, _, _, refusal := decode_realisation_object(bytes, blake3.hash([]u8{'r'}), .Blob)
		return head_refusal != .None && refusal != .None
	})
}
