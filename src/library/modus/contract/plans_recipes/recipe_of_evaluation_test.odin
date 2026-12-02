#+build !freestanding
#+build !modus
package plans_recipes

import "core:fmt"
import "core:testing"
import "modus:contract/byte_order"
import "modus:contract/blake3"
import "modus:contract/declaration_eval"
import "modus:contract/object_cache"

@(private = "file")
conversion_hash :: proc(tag: u8) -> blake3.Hash {
	data := [3]u8{'c', 'v', tag}
	return blake3.hash(data[:])
}

@(private = "file")
hash_bytes :: proc(hash: blake3.Hash) -> []u8 {
	copy := new([blake3.HASH_SIZE]u8, context.temp_allocator)
	copy^ = hash
	return copy[:]
}

// The arguments of collatz, as the evaluator writes them: the fields in the
// order of their names, path then source.
@(private = "file")
collatz_arguments :: proc(buffer: []u8, source: blake3.Hash) -> int {
	writer := declaration_eval.Output_Writer{buffer = buffer}
	declaration_eval.output_write_u8(&writer, u8(declaration_eval.Value_Tag.Record))
	declaration_eval.output_write_u32(&writer, 2)
	declaration_eval.output_write_string(&writer, "path")
	declaration_eval.output_write_text(&writer, "collatz.c")
	declaration_eval.output_write_string(&writer, "source")
	declaration_eval.output_write_tree(&writer, source)
	return writer.written
}

@(private = "file")
record_start :: proc(writer: ^declaration_eval.Output_Writer, count: u32) {
	declaration_eval.output_write_u8(writer, u8(declaration_eval.Value_Tag.Record))
	declaration_eval.output_write_u32(writer, count)
}

// refused converts the bytes, expects the refusal, and checks that the
// record is left zero: a refusal leaves nothing half written.
@(private = "file")
refused :: proc(t: ^testing.T, bytes: []u8, expected: Recipe_Refusal, builder: blake3.Hash = {}, location := #caller_location) {
	spec := new(Recipe_Spec, context.temp_allocator)
	// A record full of bytes before the call: the refusal must clear it.
	spec.input_count = 3
	spec.arguments[0] = 9
	used_builder := builder == {} ? conversion_hash(1) : builder
	if builder == {} && expected == .Zero_Builder_Hash {
		used_builder = {}
	}
	refusal := recipe_spec_of_arguments(used_builder, "", bytes, spec)
	testing.expect_value(t, refusal, expected, loc = location)
	testing.expect(t, spec^ == {}, "a refusal leaves the record zero", loc = location)
}

// The refusals of a value that names no kind: a bare hash at the first level
// and in a list, a tree below the first level, a tag that names no kind, a
// zero tree hash, a recipe among the arguments, arguments that are no
// record, a zero builder, and a nil record.
@(test)
the_conversion_of_a_recipe_refuses_a_value_that_names_no_kind :: proc(t: ^testing.T) {
	buffer: [8192]u8

	writer := declaration_eval.Output_Writer{buffer = buffer[:]}
	record_start(&writer, 1)
	declaration_eval.output_write_string(&writer, "source")
	declaration_eval.output_write_hash(&writer, conversion_hash(2))
	refused(t, buffer[:writer.written], .Untyped_Hash)

	writer = {buffer = buffer[:]}
	record_start(&writer, 1)
	declaration_eval.output_write_string(&writer, "flags")
	declaration_eval.output_write_u8(&writer, u8(declaration_eval.Value_Tag.List))
	declaration_eval.output_write_u32(&writer, 1)
	declaration_eval.output_write_hash(&writer, conversion_hash(2))
	refused(t, buffer[:writer.written], .Untyped_Hash)

	writer = {buffer = buffer[:]}
	record_start(&writer, 1)
	declaration_eval.output_write_string(&writer, "deep")
	record_start(&writer, 1)
	declaration_eval.output_write_string(&writer, "source")
	declaration_eval.output_write_tree(&writer, conversion_hash(2))
	refused(t, buffer[:writer.written], .Nested_Input)

	length := collatz_arguments(buffer[:], conversion_hash(2))
	unknown := buffer
	place := length - blake3.HASH_SIZE - 1
	testing.expect_value(t, unknown[place], u8(declaration_eval.Value_Tag.Tree_Ref))
	unknown[place] = 200
	refused(t, unknown[:length], .Damaged_Recipe)

	length = collatz_arguments(buffer[:], {})
	refused(t, buffer[:length], .Zero_Input_Hash)

	writer = {buffer = buffer[:]}
	record_start(&writer, 1)
	declaration_eval.output_write_string(&writer, "other")
	declaration_eval.output_write_u8(&writer, u8(declaration_eval.Value_Tag.Recipe_Ref))
	declaration_eval.output_write_bytes(&writer, hash_bytes(conversion_hash(3)))
	declaration_eval.output_write_bytes(&writer, hash_bytes(conversion_hash(1)))
	declaration_eval.output_write_string(&writer, "")
	record_start(&writer, 0)
	refused(t, buffer[:writer.written], .Unsupported_Argument)

	writer = {buffer = buffer[:]}
	declaration_eval.output_write_integer(&writer, 4)
	refused(t, buffer[:writer.written], .Not_A_Recipe)

	length = collatz_arguments(buffer[:], conversion_hash(2))
	refused(t, buffer[:length], .Zero_Builder_Hash)
	testing.expect_value(t, recipe_spec_of_arguments(conversion_hash(1), "", buffer[:length], nil), Recipe_Refusal.Buffer_Too_Small)
}

// The source date is an integer of 0 or more: a negative one and one that
// is a text are refused; 0 is taken.
@(test)
the_source_date_of_a_recipe_is_an_integer :: proc(t: ^testing.T) {
	buffer: [256]u8
	writer := declaration_eval.Output_Writer{buffer = buffer[:]}
	record_start(&writer, 1)
	declaration_eval.output_write_string(&writer, SOURCE_DATE_FIELD)
	declaration_eval.output_write_integer(&writer, -1)
	refused(t, buffer[:writer.written], .Unsupported_Argument)

	writer = {buffer = buffer[:]}
	record_start(&writer, 1)
	declaration_eval.output_write_string(&writer, SOURCE_DATE_FIELD)
	declaration_eval.output_write_text(&writer, "2026-11-23")
	refused(t, buffer[:writer.written], .Unsupported_Argument)

	writer = {buffer = buffer[:]}
	record_start(&writer, 1)
	declaration_eval.output_write_string(&writer, SOURCE_DATE_FIELD)
	declaration_eval.output_write_integer(&writer, 0)
	spec := new(Recipe_Spec, context.temp_allocator)
	testing.expect_value(t, recipe_spec_of_arguments(conversion_hash(1), "", buffer[:writer.written], spec), Recipe_Refusal.None)
	testing.expect_value(t, spec.source_date_unix, u64(0))
}

// One value has one form: names out of the order of their bytes, a name
// twice, and a nested record out of order are refused, so {a = 1, b = 2}
// and {b = 2, a = 1} cannot give two argument forms.
@(test)
the_conversion_takes_only_the_canonical_form :: proc(t: ^testing.T) {
	buffer: [256]u8
	write_pair :: proc(buffer: []u8, first, second: string) -> int {
		writer := declaration_eval.Output_Writer{buffer = buffer}
		record_start(&writer, 2)
		declaration_eval.output_write_string(&writer, first)
		declaration_eval.output_write_integer(&writer, 1)
		declaration_eval.output_write_string(&writer, second)
		declaration_eval.output_write_integer(&writer, 2)
		return writer.written
	}
	refused(t, buffer[:write_pair(buffer[:], "b", "a")], .Damaged_Recipe)
	refused(t, buffer[:write_pair(buffer[:], "a", "a")], .Damaged_Recipe)

	writer := declaration_eval.Output_Writer{buffer = buffer[:]}
	record_start(&writer, 1)
	declaration_eval.output_write_string(&writer, "nested")
	record_start(&writer, 2)
	declaration_eval.output_write_string(&writer, "b")
	declaration_eval.output_write_integer(&writer, 2)
	declaration_eval.output_write_string(&writer, "a")
	declaration_eval.output_write_integer(&writer, 1)
	refused(t, buffer[:writer.written], .Damaged_Recipe)

	// The sorted form is the one that is taken.
	spec := new(Recipe_Spec, context.temp_allocator)
	testing.expect_value(t, recipe_spec_of_arguments(conversion_hash(1), "", buffer[:write_pair(buffer[:], "a", "b")], spec), Recipe_Refusal.None)
}

// The bounds: exactly MAX_RECIPE_INPUTS inputs are taken and one more is
// refused; argument bytes of exactly MAX_RECIPE_ARG_BYTES are taken and one
// more is refused; a nesting at the depth bound is taken and one level more
// is refused; a field count of 0xFFFFFFFF over a few bytes, a value that
// ends early and one with a byte after its end are refused.
@(test)
the_conversion_holds_its_bounds :: proc(t: ^testing.T) {
	buffer := new([MAX_RECIPE_ARGUMENT_VALUE_BYTES + 64]u8, context.temp_allocator)
	spec := new(Recipe_Spec, context.temp_allocator)

	inputs :: proc(buffer: []u8, count: int) -> int {
		writer := declaration_eval.Output_Writer{buffer = buffer}
		record_start(&writer, u32(count))
		for index in 0 ..< count {
			name := [3]u8{'i', 'a' + u8(index / 26), 'a' + u8(index % 26)}
			declaration_eval.output_write_string(&writer, string(name[:]))
			declaration_eval.output_write_tree(&writer, conversion_hash(u8(10 + index)))
		}
		return writer.written
	}
	testing.expect_value(t, recipe_spec_of_arguments(conversion_hash(1), "", buffer[:inputs(buffer[:], MAX_RECIPE_INPUTS)], spec), Recipe_Refusal.None)
	testing.expect_value(t, spec.input_count, u32(MAX_RECIPE_INPUTS))
	refused(t, buffer[:inputs(buffer[:], MAX_RECIPE_INPUTS + 1)], .Too_Many_Inputs)

	// The argument record: its head (5 bytes), the name "t" (5), the tag (1)
	// and the length of the text (4), then the text.
	text_of :: proc(buffer: []u8, argument_bytes: int) -> int {
		text := make([]u8, argument_bytes - 15, context.temp_allocator)
		for &item in text {
			item = 'x'
		}
		writer := declaration_eval.Output_Writer{buffer = buffer}
		record_start(&writer, 1)
		declaration_eval.output_write_string(&writer, "t")
		declaration_eval.output_write_text(&writer, string(text))
		return writer.written
	}
	testing.expect_value(t, recipe_spec_of_arguments(conversion_hash(1), "", buffer[:text_of(buffer[:], MAX_RECIPE_ARG_BYTES)], spec), Recipe_Refusal.None)
	testing.expect_value(t, spec.arguments_length, u32(MAX_RECIPE_ARG_BYTES))
	refused(t, buffer[:text_of(buffer[:], MAX_RECIPE_ARG_BYTES + 1)], .Arguments_Too_Large)

	// Lists inside lists under one field: the reader of the output refuses a
	// value at OUTPUT_DEPTH_LIMIT, and the record and its field take two levels.
	nested :: proc(buffer: []u8, lists: int) -> int {
		writer := declaration_eval.Output_Writer{buffer = buffer}
		record_start(&writer, 1)
		declaration_eval.output_write_string(&writer, "deep")
		for _ in 0 ..< lists {
			declaration_eval.output_write_u8(&writer, u8(declaration_eval.Value_Tag.List))
			declaration_eval.output_write_u32(&writer, 1)
		}
		declaration_eval.output_write_integer(&writer, 7)
		return writer.written
	}
	deepest := declaration_eval.OUTPUT_DEPTH_LIMIT - 2
	testing.expect_value(t, recipe_spec_of_arguments(conversion_hash(1), "", buffer[:nested(buffer[:], deepest)], spec), Recipe_Refusal.None)
	refused(t, buffer[:nested(buffer[:], deepest + 1)], .Damaged_Recipe)

	writer := declaration_eval.Output_Writer{buffer = buffer[:]}
	record_start(&writer, 0xFFFFFFFF)
	declaration_eval.output_write_string(&writer, "a")
	refused(t, buffer[:writer.written], .Damaged_Recipe)

	length := collatz_arguments(buffer[:], conversion_hash(2))
	refused(t, buffer[:length - 1], .Damaged_Recipe)
	refused(t, buffer[:length + 1], .Damaged_Recipe)
	refused(t, nil, .Damaged_Recipe)
}

// An output whose value is no recipe, an output of a refused evaluation, an
// output that ends early, and an output whose written hash is not the hash
// of its record, are refused and leave the record zero.
@(test)
the_recipe_of_an_output_must_carry_its_own_hash :: proc(t: ^testing.T) {
	builder := conversion_hash(1)
	spec := new(Recipe_Spec, context.temp_allocator)
	arguments: [512]u8
	length := collatz_arguments(arguments[:], conversion_hash(2))
	testing.expect_value(t, recipe_spec_of_arguments(builder, "", arguments[:length], spec), Recipe_Refusal.None)
	hash, _ := recipe_hash(spec)

	output: [1024]u8
	write :: proc(output: []u8, written_hash, builder: blake3.Hash, arguments: []u8) -> int {
		writer := declaration_eval.output_writer_start(output, {status = .Ok})
		declaration_eval.output_write_u8(&writer, u8(declaration_eval.Value_Tag.Recipe_Ref))
		declaration_eval.output_write_bytes(&writer, hash_bytes(written_hash))
		declaration_eval.output_write_bytes(&writer, hash_bytes(builder))
		declaration_eval.output_write_string(&writer, "")
		declaration_eval.output_write_bytes(&writer, arguments)
		return writer.written
	}
	expect_output_refused :: proc(t: ^testing.T, output: []u8, expected: Recipe_Refusal, location := #caller_location) {
		spec := new(Recipe_Spec, context.temp_allocator)
		spec.input_count = 1
		_, refusal := recipe_spec_of_output(output, spec)
		testing.expect_value(t, refusal, expected, loc = location)
		testing.expect(t, spec^ == {}, "a refusal leaves the record zero", loc = location)
	}
	expect_output_refused(t, output[:write(output[:], conversion_hash(9), builder, arguments[:length])], .Damaged_Recipe)

	writer := declaration_eval.output_writer_start(output[:], {status = .Ok})
	declaration_eval.output_write_integer(&writer, 4)
	expect_output_refused(t, output[:writer.written], .Not_A_Recipe)

	refusal_length, _ := declaration_eval.output_write_refusal(output[:], .Type_Error, 1, 2, 3, "no")
	expect_output_refused(t, output[:refusal_length], .Not_A_Recipe)

	right := write(output[:], hash, builder, arguments[:length])
	expect_output_refused(t, output[:right - 1], .Damaged_Recipe)
	_, nil_refusal := recipe_spec_of_output(output[:right], nil)
	testing.expect_value(t, nil_refusal, Recipe_Refusal.Buffer_Too_Small)

	// The success case: the hash that the output carries is the hash of
	// the record that the service registers.
	read_hash, refusal := recipe_spec_of_output(output[:right], spec)
	testing.expect_value(t, refusal, Recipe_Refusal.None)
	testing.expect(t, read_hash == hash, "the written hash is the hash of the record")
}

// The success case of the conversion: the tree is an input under its name,
// with the kind Tree; a module file is an input with the kind Blob; the
// text is the argument bytes, a record of the other fields; the source date
// is the date of the recipe; the same value gives the same hash, and
// another tree another one.
@(test)
the_conversion_gives_the_record_that_the_service_builds :: proc(t: ^testing.T) {
	builder := conversion_hash(1)
	spec := new(Recipe_Spec, context.temp_allocator)
	buffer: [512]u8
	writer := declaration_eval.Output_Writer{buffer = buffer[:]}
	record_start(&writer, 4)
	declaration_eval.output_write_string(&writer, "compiler")
	declaration_eval.output_write_module_ref(&writer, conversion_hash(5))
	declaration_eval.output_write_string(&writer, "path")
	declaration_eval.output_write_text(&writer, "collatz.c")
	declaration_eval.output_write_string(&writer, "source")
	declaration_eval.output_write_tree(&writer, conversion_hash(2))
	declaration_eval.output_write_string(&writer, SOURCE_DATE_FIELD)
	declaration_eval.output_write_integer(&writer, 1700000000)
	testing.expect_value(t, recipe_spec_of_arguments(builder, "", buffer[:writer.written], spec), Recipe_Refusal.None)
	testing.expect(t, spec.builder_hash == builder)
	testing.expect_value(t, spec.output_kind, object_cache.Cache_Object_Kind.Tree)
	testing.expect_value(t, spec.source_date_unix, u64(1700000000))
	testing.expect_value(t, spec.input_count, u32(2))
	testing.expect_value(t, string(spec.inputs[0].name_bytes[:spec.inputs[0].name_length]), "compiler")
	testing.expect_value(t, spec.inputs[0].kind, object_cache.Cache_Object_Kind.Blob)
	testing.expect_value(t, string(spec.inputs[1].name_bytes[:spec.inputs[1].name_length]), "source")
	testing.expect_value(t, spec.inputs[1].kind, object_cache.Cache_Object_Kind.Tree)

	reader := declaration_eval.Output_Reader{bytes = spec.arguments[:spec.arguments_length]}
	tag, _ := declaration_eval.output_read_tag(&reader)
	count, _ := declaration_eval.output_read_u32(&reader)
	first, _ := declaration_eval.output_read_string(&reader)
	testing.expect(t, tag == .Record && count == 2 && first == "path", "the arguments are the fields that are no input")

	first_hash, _ := recipe_hash(spec)
	again := new(Recipe_Spec, context.temp_allocator)
	testing.expect_value(t, recipe_spec_of_arguments(builder, "", buffer[:writer.written], again), Recipe_Refusal.None)
	again_hash, _ := recipe_hash(again)
	testing.expect(t, first_hash == again_hash, "one value gives one hash")

	length := collatz_arguments(buffer[:], conversion_hash(3))
	testing.expect_value(t, recipe_spec_of_arguments(builder, "", buffer[:length], again), Recipe_Refusal.None)
	other_hash, _ := recipe_hash(again)
	testing.expect(t, other_hash != first_hash, "another tree gives another recipe")
}

// An output entry of a recipe is an input under its name, with its source
// and its entry name in the recipe hash; one below the first level is
// refused, and so is an entry name that a tree refuses. The builder can be
// an output entry. The successes come last.
@(test)
an_output_entry_is_an_input_named_by_its_recipe :: proc(t: ^testing.T) {
	buffer: [1024]u8
	entry_arguments :: proc(buffer: []u8, recipe: blake3.Hash, entry: string) -> int {
		writer := declaration_eval.Output_Writer{buffer = buffer}
		declaration_eval.output_write_u8(&writer, u8(declaration_eval.Value_Tag.Record))
		declaration_eval.output_write_u32(&writer, 2)
		declaration_eval.output_write_string(&writer, "compiler")
		declaration_eval.output_write_entry_ref(&writer, recipe, entry)
		declaration_eval.output_write_string(&writer, "path")
		declaration_eval.output_write_text(&writer, "main.c")
		return writer.written
	}
	// An entry name that a tree refuses, and an empty one.
	refused(t, buffer[:entry_arguments(buffer[:], conversion_hash(5), "a/b")], .Invalid_Input_Name)
	refused(t, buffer[:entry_arguments(buffer[:], conversion_hash(5), "")], .Invalid_Input_Name)
	// An entry below the first level has no name of an input.
	writer := declaration_eval.Output_Writer{buffer = buffer[:]}
	declaration_eval.output_write_u8(&writer, u8(declaration_eval.Value_Tag.Record))
	declaration_eval.output_write_u32(&writer, 1)
	declaration_eval.output_write_string(&writer, "deep")
	declaration_eval.output_write_u8(&writer, u8(declaration_eval.Value_Tag.Record))
	declaration_eval.output_write_u32(&writer, 1)
	declaration_eval.output_write_string(&writer, "compiler")
	declaration_eval.output_write_entry_ref(&writer, conversion_hash(5), "module")
	refused(t, buffer[:writer.written], .Nested_Input)
	// A builder entry that a tree refuses.
	spec := new(Recipe_Spec, context.temp_allocator)
	names := new(Entry_Name_Table, context.temp_allocator)
	spec.entry_names = names
	length := entry_arguments(buffer[:], conversion_hash(5), "module")
	testing.expect_value(t, recipe_spec_of_arguments(conversion_hash(1), "..", buffer[:length], spec), Recipe_Refusal.Invalid_Input_Name)

	// The success: one input of the source Output_Entry, and a recipe hash
	// that the entry name and the source change.
	testing.expect_value(t, recipe_spec_of_arguments(conversion_hash(1), "", buffer[:length], spec), Recipe_Refusal.None)
	testing.expect_value(t, spec.input_count, u32(1))
	testing.expect_value(t, spec.inputs[0].source, Recipe_Input_Source.Output_Entry)
	testing.expect_value(t, recipe_input_entry_name(names, &spec.inputs[0]), "module")
	testing.expect(t, spec.inputs[0].hash == conversion_hash(5))
	by_entry, _ := recipe_hash(spec)
	length = entry_arguments(buffer[:], conversion_hash(5), "debug")
	testing.expect_value(t, recipe_spec_of_arguments(conversion_hash(1), "", buffer[:length], spec), Recipe_Refusal.None)
	other_entry, _ := recipe_hash(spec)
	testing.expect(t, other_entry != by_entry, "another entry name gives another recipe")
	// The same hash as an object, not an entry, gives another recipe.
	as_object := spec^
	as_object.inputs[0].source = .Object
	as_object.inputs[0].entry = 0
	object_hash, _ := recipe_hash(&as_object)
	testing.expect(t, object_hash != other_entry, "an object of the hash of a recipe is no entry of it")
	// A builder that is an entry: the source and the name are in the hash,
	// and the object holds them.
	length = entry_arguments(buffer[:], conversion_hash(5), "module")
	testing.expect_value(t, recipe_spec_of_arguments(conversion_hash(1), "module", buffer[:length], spec), Recipe_Refusal.None)
	testing.expect_value(t, spec.builder_source, Recipe_Input_Source.Output_Entry)
	builder_entry_hash, _ := recipe_hash(spec)
	testing.expect(t, builder_entry_hash != by_entry, "a builder entry is another builder")
	object := make([]u8, MAX_RECIPE_OBJECT_BYTES, context.temp_allocator)
	written, encode_refusal := recipe_object_encode(spec, object)
	testing.expect_value(t, encode_refusal, Recipe_Refusal.None)
	decoded := new(Recipe_Spec, context.temp_allocator)
	decoded.entry_names = new(Entry_Name_Table, context.temp_allocator)
	decoded_hash, decode_refusal := recipe_object_decode(object[:written], decoded)
	testing.expect_value(t, decode_refusal, Recipe_Refusal.None)
	testing.expect(t, decoded_hash == builder_entry_hash, "the object gives the recipe hash")
	testing.expect_value(t, recipe_builder_entry_name(decoded), "module")
	testing.expect_value(t, recipe_input_entry_name(decoded.entry_names, &decoded.inputs[0]), "module")
}

// The entry names of a holder: the inline capacity, one past it into the
// arena, and the next growth of the arena, each counted; a name that a tree
// refuses, and a holder whose arena does not grow, are refused, and the
// table keeps what it held. A name given twice has one number.
@(test)
entry_names_cross_the_inline_capacity_into_the_arena :: proc(t: ^testing.T) {
	Arena :: struct {
		memory: [64]Entry_Name,
		used:   int,
		growths: int,
	}
	arena := new(Arena, context.temp_allocator)
	grow := proc "contextless" (data: rawptr, current: []Entry_Name, minimum: int) -> ([]Entry_Name, bool) {
		arena := (^Arena)(data)
		if arena.used + minimum > len(arena.memory) {
			return nil, false
		}
		grown := arena.memory[arena.used:arena.used + minimum]
		copy(grown, current)
		arena.used += minimum
		arena.growths += 1
		return grown, true
	}
	refused_table := new(Entry_Name_Table, context.temp_allocator)
	_, refusal := entry_name_number(refused_table, "a/b")
	testing.expect_value(t, refusal, Recipe_Refusal.Invalid_Input_Name)
	_, refusal = entry_name_number(refused_table, "")
	testing.expect_value(t, refusal, Recipe_Refusal.Invalid_Input_Name)
	testing.expect_value(t, refused_table.count, u32(0))
	// A holder with no arena: the inline capacity holds, one past it does not.
	for index in 0 ..< ENTRY_NAMES_INLINE {
		_, refusal = entry_name_number(refused_table, fmt.tprintf("name%d", index))
		testing.expect_value(t, refusal, Recipe_Refusal.None)
	}
	_, refusal = entry_name_number(refused_table, "one_past")
	testing.expect_value(t, refusal, Recipe_Refusal.Buffer_Too_Small)
	testing.expect_value(t, refused_table.count, u32(ENTRY_NAMES_INLINE))
	// A holder whose arena grow callback refuses returns Memory_Past_Bound.
	refused_table.grow = proc "contextless" (data: rawptr, current: []Entry_Name, minimum: int) -> ([]Entry_Name, bool) {
		return nil, false
	}
	_, refusal = entry_name_number(refused_table, "one_past")
	testing.expect_value(t, refusal, Recipe_Refusal.Memory_Past_Bound)
	testing.expect_value(t, refused_table.count, u32(ENTRY_NAMES_INLINE))
	testing.expect_value(t, refused_table.names_in_arena, u64(0))

	// The successes: the capacity, one past it, and past the first arena.
	table := new(Entry_Name_Table, context.temp_allocator)
	table.grow, table.grow_data = grow, arena
	numbers: [ENTRY_NAMES_INLINE + 4]u32
	for index in 0 ..< len(numbers) {
		numbers[index], refusal = entry_name_number(table, fmt.tprintf("name%d", index))
		testing.expect_value(t, refusal, Recipe_Refusal.None)
		if index < ENTRY_NAMES_INLINE {
			testing.expect_value(t, table.names_in_arena, u64(0))
		}
	}
	testing.expect_value(t, table.names_in_arena, u64(4))
	testing.expect(t, arena.growths >= 2, "the arena grew past its first size")
	for number, index in numbers {
		name, named := entry_name_text(table, number)
		testing.expect(t, named && name == fmt.tprintf("name%d", index), "each name keeps its number across the growths")
	}
	again, _ := entry_name_number(table, "name1")
	testing.expect_value(t, again, numbers[1])
	_, named := entry_name_text(table, u32(len(numbers) + 1))
	testing.expect(t, !named, "a number past the table names nothing")
}

// A recipe on the ring carries the names of its entries in its record: a
// count past its bound, a record cut short, a number past the count, a name
// past its bound, a name that a tree refuses and bytes past a name are
// refused, and the spec is zero; the success copies the names into the
// table of the reader, under its own numbers, with one recipe hash.
@(test)
a_recipe_on_the_ring_carries_its_entry_names :: proc(t: ^testing.T) {
	sender_names := new(Entry_Name_Table, context.temp_allocator)
	spec := new(Recipe_Spec, context.temp_allocator)
	spec.entry_names = sender_names
	// The sender knows a name that this recipe does not use, so its numbers
	// are not the numbers of the section.
	_, _ = entry_name_number(sender_names, "unused")
	buffer: [1024]u8
	writer := declaration_eval.Output_Writer{buffer = buffer[:]}
	declaration_eval.output_write_u8(&writer, u8(declaration_eval.Value_Tag.Record))
	declaration_eval.output_write_u32(&writer, 2)
	declaration_eval.output_write_string(&writer, "compiler")
	declaration_eval.output_write_entry_ref(&writer, conversion_hash(5), "module")
	declaration_eval.output_write_string(&writer, "path")
	declaration_eval.output_write_text(&writer, "main.c")
	testing.expect_value(t, recipe_spec_of_arguments(conversion_hash(1), "module", buffer[:writer.written], spec), Recipe_Refusal.None)
	sent_hash, _ := recipe_hash(spec)

	// Dirty unused input slot and padding in spec must not leak into ring_recipe_write output.
	spec.inputs[spec.input_count].name_bytes[0] = 0xDE
	spec.inputs[spec.input_count].name_length = 7
	record := make([]u8, RING_RECIPE_BYTES_MOST, context.temp_allocator)
	for &b in record {
		b = 0xAA
	}
	written, write_refusal := ring_recipe_write(spec, record)
	testing.expect_value(t, write_refusal, Recipe_Refusal.None)
	testing.expect_value(t, written, ring_recipe_bytes(1))
	unused_off := int(offset_of(Recipe_Spec, inputs) + uintptr(spec.input_count) * size_of(Recipe_Input))
	testing.expect_value(t, record[unused_off], u8(0))
	// A buffer one byte short writes nothing.
	short := make([]u8, written, context.temp_allocator)
	_, small := ring_recipe_write(spec, short[:written - 1])
	testing.expect_value(t, small, Recipe_Refusal.Buffer_Too_Small)
	for value in short {
		testing.expect_value(t, value, u8(0))
	}

	reader_names := new(Entry_Name_Table, context.temp_allocator)
	read := new(Recipe_Spec, context.temp_allocator)
	scratch := new(Ring_Names, context.temp_allocator)
	// Nil spec or nil scratch is refused cleanly without dereference.
	testing.expect_value(t, ring_recipe_read(record[:written], nil, reader_names, scratch), Recipe_Refusal.Buffer_Too_Small)
	testing.expect_value(t, ring_recipe_read(record[:written], read, reader_names, nil), Recipe_Refusal.Buffer_Too_Small)
	damaged := make([]u8, written, context.temp_allocator)
	name_at := size_of(Recipe_Spec) + 4
	expect_read :: proc(t: ^testing.T, record: []u8, read: ^Recipe_Spec, names: ^Entry_Name_Table, scratch: ^Ring_Names, expected: Recipe_Refusal, loc := #caller_location) {
		testing.expect_value(t, ring_recipe_read(record, read, names, scratch), expected, loc = loc)
		testing.expect(t, read.input_count == 0 && read.entry_names == names, "a refused record leaves a zero spec", loc = loc)
		testing.expect_value(t, names.count, u32(0), loc = loc)
		testing.expect_value(t, names.names_in_arena, u64(0), loc = loc)
	}
	// A count past its bound, and a section cut short.
	copy(damaged, record[:written])
	byte_order.write_u32_little_endian(damaged, size_of(Recipe_Spec), RING_ENTRY_NAMES_MOST + 1)
	expect_read(t, damaged, read, reader_names, scratch, .Damaged_Recipe)
	expect_read(t, record[:written - 1], read, reader_names, scratch, .Damaged_Recipe)
	expect_read(t, record[:size_of(Recipe_Spec)], read, reader_names, scratch, .Damaged_Recipe)
	// A number of an entry past the count of the section.
	copy(damaged, record[:written])
	(^Recipe_Spec)(raw_data(damaged)).inputs[0].entry = 2
	expect_read(t, damaged, read, reader_names, scratch, .Invalid_Input_Name)
	// A name past its bound, a name that a tree refuses, and a byte past a name.
	copy(damaged, record[:written])
	damaged[name_at] = MAX_ENTRY_NAME_BYTES + 1
	expect_read(t, damaged, read, reader_names, scratch, .Invalid_Input_Name)
	copy(damaged, record[:written])
	damaged[name_at + 1] = '/'
	expect_read(t, damaged, read, reader_names, scratch, .Invalid_Input_Name)
	copy(damaged, record[:written])
	damaged[name_at + RING_ENTRY_NAME_BYTES - 1] = 1
	expect_read(t, damaged, read, reader_names, scratch, .Nonzero_Padding)
	// An object whose number of an entry is not 0.
	copy(damaged, record[:written])
	(^Recipe_Spec)(raw_data(damaged)).builder_source = .Object
	expect_read(t, damaged, read, reader_names, scratch, .Invalid_Input_Name)
	// Valid entry names with a zero builder hash must refuse WITHOUT mutating reader_names.
	copy(damaged, record[:written])
	(^Recipe_Spec)(raw_data(damaged)).builder_hash = {}
	expect_read(t, damaged, read, reader_names, scratch, .Zero_Builder_Hash)
	// Unused trailing entry in the ring name section is refused without mutating reader_names.
	extra := make([]u8, ring_recipe_bytes(2), context.temp_allocator)
	copy(extra, record[:written])
	byte_order.write_u32_little_endian(extra, size_of(Recipe_Spec), 2)
	extra_at := size_of(Recipe_Spec) + 4 + RING_ENTRY_NAME_BYTES
	extra[extra_at] = 3
	copy(extra[extra_at + 1:], "ext")
	expect_read(t, extra, read, reader_names, scratch, .Damaged_Recipe)
	// recipe_spec_of_arguments with a valid builder entry and an invalid argument
	// must refuse without leaving any name in reader_names.
	bad_args := make([]u8, 64, context.temp_allocator)
	bad_writer := declaration_eval.Output_Writer{buffer = bad_args}
	declaration_eval.output_write_u8(&bad_writer, u8(declaration_eval.Value_Tag.Record))
	declaration_eval.output_write_u32(&bad_writer, 1)
	declaration_eval.output_write_string(&bad_writer, "raw")
	declaration_eval.output_write_hash(&bad_writer, conversion_hash(9))
	read.entry_names = reader_names
	testing.expect_value(t, recipe_spec_of_arguments(conversion_hash(1), "module", bad_args[:bad_writer.written], read), Recipe_Refusal.Untyped_Hash)
	testing.expect_value(t, reader_names.count, u32(0))

	// The success, last.
	testing.expect_value(t, ring_recipe_read(record[:written], read, reader_names, scratch), Recipe_Refusal.None)
	testing.expect_value(t, reader_names.count, u32(1))
	read_hash, _ := recipe_hash(read)
	testing.expect(t, read_hash == sent_hash, "the record gives the recipe of the sender")
	testing.expect_value(t, recipe_input_entry_name(reader_names, &read.inputs[0]), "module")
	testing.expect_value(t, recipe_builder_entry_name(read), "module")
}
