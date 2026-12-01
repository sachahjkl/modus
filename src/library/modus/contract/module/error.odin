package module

import "modus:contract/enum_word"

// The error of a load: a record that the caller of a loader owns. Zero is
// "no error". It is data, not text: a process in any language reads it,
// and a call host gives it to its caller in the call region. A loader fills
// it when a load fails; the caller writes it as a sentence for its reader.

NAME_SIZE :: 32 // The bytes of a name of a module or of an export. Zero bytes after the name.

// The stage of the load that failed.
Load_Stage :: enum u32 {
	None  = 0, // No error: the load did not fail.
	Find  = 1, // Find the file of a module: the load source has no file with its hash.
	Read  = 2, // Read the file: it does not have the hash that names it, or its tables are not valid (`file_error`).
	Cycle = 3, // A module imports itself through its imports. Only a replacement can make a cycle: an import names a hash.
	Check = 4, // Check a replacement: an export that an import slot uses is missing in the module of the replacement, or its description differs (`difference`).
	Bind  = 5, // Bind an import slot: the import slot names no import or no export, or it is not in writable data.
	Map   = 6, // Map the memory of a module: a kernel operation failed (`status`).
	Room  = 7, // The module space, the imports of one module, or the table of prepared modules of the loader have no room for one more.
	Unmap = 8, // Remove a module: a kernel operation failed (`status`).
}

// What differs between the description of an export in the module that an
// import names (expected) and in the module of its replacement (found).
//
// `functions_compare` gives it, and the loader writes it in
// `Load_Error.difference` at the stage `Check`.
Difference :: enum u32 {
	None            = 0, // The two descriptions agree.
	Missing_Export  = 1, // The module of the replacement has no export with the name.
	Parameter_Count = 2, // expected.detail and found.detail are the counts.
	Parameter_Type  = 3, // Parameter `parameter` has another type.
	Parameter_Detail = 4, // Parameter `parameter`: a Handle with other rights, another Record, an Integer in another unit, another Enum, or an Enum that one side may leave out and the other needs.
	Result_Type     = 5, // The result has another type.
	Result_Detail   = 6, // A Record or Table result with another record, or an Enum result with another enum.
	Error_Record    = 7, // One gives an error record and the other does not, or the two records differ.
	Parameter_Direction = 8, // Parameter `parameter`: a Table or Bytes with another direction.
	Parameter_Range = 9, // Parameter `parameter`: an Integer with another range in the table Parameter_Settings, or a range on one side only.
}

// One side of a difference: a type, its detail (the rights of a Handle, or a
// count), the direction of a Table or Bytes parameter, and the name of a
// Record.
// load_stage_of_word is the border of Load_Error.stage: the member, or
// false for a word that names no load stage.
load_stage_of_word :: proc "contextless" (word: u32) -> (stage: Load_Stage, ok: bool) {
	return enum_word.member_of_word(Load_Stage, u64(word))
}

// file_error_of_word is the border of Load_Error.file_error: the member,
// or false for a word that names no file error.
file_error_of_word :: proc "contextless" (word: u32) -> (file_error: Error, ok: bool) {
	return enum_word.member_of_word(Error, u64(word))
}

// difference_of_word is the border of Load_Error.difference: the member,
// or false for a word that names no difference.
difference_of_word :: proc "contextless" (word: u32) -> (difference: Difference, ok: bool) {
	return enum_word.member_of_word(Difference, u64(word))
}

Described :: struct {
	type:      u8, // The type of the parameter or of the result: the byte of a Type as the file holds it, read through type_of_word.
	direction: u8, // A Table or Bytes parameter: the byte of a Direction (direction_of_word).
	_:         [2]u8,
	detail: u32, // The detail of the type: the rights of a Handle, the index of a record, or a count of parameters.
	record: [NAME_SIZE]u8, // A Record or a Table: the name of its record; an Enum: the name of its enum; zero bytes after it.
}

// A module, as the load source names it.
Named :: struct {
	hash: [HASH_SIZE]u8, // Zero: no module.
	name: [NAME_SIZE]u8, // Zero: the load source gives no name to the hash.
}

// Why a load failed: the stage, the module, the import, and the fact that
// the stage found. A loader fills it (`system.Module_Space`, a call host); a
// caller writes it as text (`system.load_error_text`). The fields that a
// stage does not use are zero. See [load error](term:load-error).
//
// Example: a module whose import has no file in the load source gives
// `{stage = u32(Load_Stage.Find), module = <the importer>, imported = <the hash of the
// import>}`.
Load_Error :: struct {
	stage:       u32, // The word of a Load_Stage (load_stage_of_word). 0 (None): no error.
	status:      u32, // Map, Unmap: the call_outcome.Call_Outcome word of the kernel operation.
	file_error:  u32, // Read: the word of an Error (file_error_of_word); 0 (None) when the hash differs.
	file_version: u32, // Read, Unknown_Version: the version that the file states, for a text that names it beside the version of this loader.
	difference:  u32, // Check: the word of a Difference (difference_of_word).
	module:      Named, // The module that was being loaded: the importer, when the stage concerns one of its imports.
	imported:    Named, // The import of `module` that the stage concerns, as the file of `module` names it. Zero: the stage concerns `module` itself.
	// A replacement on the path of the load: where a module imported
	// `replaced`, the loader gave `replacement` in its place. It says who
	// decided: the party that gave the replacements.
	replaced:    Named,
	replacement: Named,
	export:      [NAME_SIZE]u8, // Check, Bind: the name of the export, in the module that the import names.
	import_slot: u32, // Bind: the number of the import slot.
	parameter:   u32, // Parameter_Type, Parameter_Detail: the number of the parameter, from 1.
	expected:    Described, // Check: in the module that the import names.
	found:       Described, // Check: in the module of the replacement.
}

// name_set copies a name into a field of a record. A name longer than
// `NAME_SIZE - 1` bytes is cut, so that a zero byte always ends it.
name_set :: proc "contextless" (field: ^[NAME_SIZE]u8, name: string) {
	field^ = {}
	for index in 0 ..< min(len(name), NAME_SIZE - 1) {
		field[index] = name[index]
	}
}

// name_get gives the name of a field: the bytes before the first zero.
name_get :: proc "contextless" (field: ^[NAME_SIZE]u8) -> string {
	count := 0
	for count < NAME_SIZE && field[count] != 0 {
		count += 1
	}
	return string(field[:count])
}

// functions_compare compares the description of two exports in two
// modules: the same parameters with the same types, the same result, equal
// records, the same rights for each handle, and the same unit for each
// Integer (value_kinds.integer_unit_detail). The names of the
// parameters and the help are for a reader: they can differ. It gives the
// first difference, and its two sides.
functions_compare :: proc "contextless" (file: []u8, index: u32, other_file: []u8, other_index: u32) -> (difference: Difference, parameter: u32, expected, found: Described) {
	a, has_a := function(file, index)
	b, has_b := function(other_file, other_index)
	if !has_a || !has_b {
		return .Missing_Export, 0, {}, {}
	}
	// A side keeps the byte of the file: a byte that names no type is
	// compared as a byte, and the reader of the error writes "?" for it.
	side :: proc "contextless" (file: []u8, type: u8, detail: u32) -> (value: Described) {
		value.type, value.detail = type, detail
		if type == u8(Type.Record) || type == u8(Type.Table) {
			if described, ok := record_type(file, detail); ok {
				name_set(&value.record, string_at(file, described.name_offset, described.name_count))
			}
		}
		if type == u8(Type.Enum) || type == u8(Type.Enum_Set) {
			enum_index, _ := enum_detail_of(detail)
			if described, problem := enum_type(file, enum_index); problem == .None {
				name_set(&value.record, enum_name(file, described))
			}
		}
		return value
	}
	if a.parameter_count != b.parameter_count || a.parameter_count > PARAMETER_CAPACITY {
		return .Parameter_Count, 0, {detail = u32(a.parameter_count)}, {detail = u32(b.parameter_count)}
	}
	for number in 0 ..< u32(a.parameter_count) {
		expected = side(file, a.parameters[number], a.parameter_details[number])
		found = side(other_file, b.parameters[number], b.parameter_details[number])
		if expected.type != found.type {
			return .Parameter_Type, number + 1, expected, found
		}
		// A parameter that one side may leave out and the other needs is
		// another call form: the optional one takes two words, a Presence
		// word and its value.
		if !details_equal(file, other_file, expected, found) || parameter_optional(a, int(number)) != parameter_optional(b, int(number)) {
			return .Parameter_Detail, number + 1, expected, found
		}
		expected.direction, found.direction = a.parameter_directions[number], b.parameter_directions[number]
		if expected.direction != found.direction {
			return .Parameter_Direction, number + 1, expected, found
		}
	}
	expected = side(file, a.result, a.result_detail)
	found = side(other_file, b.result, b.result_detail)
	if expected.type != found.type {
		return .Result_Type, 0, expected, found
	}
	if !details_equal(file, other_file, expected, found) {
		return .Result_Detail, 0, expected, found
	}
	if (a.error_record == 0) != (b.error_record == 0) || a.error_record != 0 && !records_equal(file, a.error_record, other_file, b.error_record) {
		return .Error_Record, 0, side(file, u8(Type.Record), a.error_record), side(other_file, u8(Type.Record), b.error_record)
	}
	return .None, 0, {}, {}
}

// details_equal: two Records or two Tables with equal record descriptions,
// two Enums or two flag sets with equal enum descriptions, or two equal
// details. The getter of an Enum or Enum_Set parameter is an index in its
// own file, and says nothing of the call: it is not compared.
@(private)
details_equal :: proc "contextless" (file, other_file: []u8, expected, found: Described) -> bool {
	if expected.type == u8(Type.Record) || expected.type == u8(Type.Table) {
		return records_equal(file, expected.detail, other_file, found.detail)
	}
	if expected.type == u8(Type.Enum) || expected.type == u8(Type.Enum_Set) {
		expected_enum, _ := enum_detail_of(expected.detail)
		found_enum, _ := enum_detail_of(found.detail)
		return enums_equal(file, expected_enum, other_file, found_enum)
	}
	return expected.detail == found.detail
}
