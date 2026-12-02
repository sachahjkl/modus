package module

import "base:intrinsics"
import "modus:contract/format_header"
import "modus:contract/value_kinds"

// What is not valid in a module file: the result of `header`, `validate` and
// `rebase`, and `Load_Error.file_error` at the stage `Read`. A loader maps no
// byte of a file that gives another value than `None`.
Error :: enum u32 {
	None            = 0, // The file is valid for this check.
	Too_Small       = 1, // The file is shorter than a `Header`.
	Bad_Magic       = 2, // The file does not start with the magic of the row Module_File of format_header: it is not a module.
	Unknown_Version = 3, // The version is not the version of the row Module_File; header_reading names both.
	Unknown_Feature = 4, // `must_understand` has a bit outside `UNDERSTOOD_FEATURES`.
	Unknown_Machine = 5, // The machine is not `X86_64`.
	Bad_Table       = 6, // A table is not inside the file, has records of no byte, or is the rebase table with records that are not words of 8 bytes.
	// A segment is not on pages, is outside `memory_size`, has more bytes in the file than in memory, is not
	// inside the file, or is executable and written by the loader.
	Bad_Segment     = 7,
	Bad_Rebase      = 8, // A location of the rebase table is not in a segment that the loader can write.
	Bad_Import_Slot        = 9, // No check gives it today: `bind` reports an import slot that is not valid at the stage Bind.
	Bad_Import      = 10, // No check gives it today.
	Bad_Export      = 11, // `entry_export` is not an index of the export table.
	Bad_Own_Hash_Place = 12, // The own-hash place is not `HASH_SIZE` bytes inside one segment that the loader can write.
	Bad_Record_Stream_Place = 13, // The place of a record output or a record input is not 0, nor `RECORD_STREAM_PLACE_SIZE` aligned bytes inside one segment that the loader can write and that is not `Read_Only_After_Load`; or it meets the own-hash place, a rebase location, an import slot or the place of another row.
	Too_Many_Record_Streams = 14, // The table `Record_Outputs` or `Record_Inputs` has more than `RECORD_STREAM_INDEX_MOST` rows after the entry 0.
	Unknown_Category = 15, // The category of the header names no member of `Module_Category`, or a subject bit names no member of `Subject`.
	Unknown_Processes = 16, // The processes byte of the header names no member of `Module_Processes`, or a file with no entry states `One_On_The_Machine`.
}

// read copies a T from file at offset. It gives zero when the range is not in file.
@(private)
read :: proc "contextless" (file: []u8, offset: u64, $T: typeid, size := u64(size_of(T))) -> (value: T, ok: bool) {
	count := min(size, size_of(T))
	if offset > u64(len(file)) || count > u64(len(file)) - offset {
		return {}, false
	}
	intrinsics.mem_copy_non_overlapping(&value, raw_data(file[offset:]), int(count))
	return value, true
}

// header reads the header of a module and checks its magic, its version,
// its features and its machine. A loader calls `validate`, which calls it.
header :: proc "contextless" (file: []u8) -> (value: Header, error: Error) {
	ok: bool
	value, ok = read(file, 0, Header)
	switch {
	case !ok:
		return {}, .Too_Small
	case format_header.header_check(value.format, .Module_File).refusal == .Other_Magic:
		return {}, .Bad_Magic
	case format_header.header_check(value.format, .Module_File).refusal == .Other_Version:
		return {}, .Unknown_Version
	case value.must_understand & ~UNDERSTOOD_FEATURES != 0:
		return {}, .Unknown_Feature
	case value.machine != .X86_64:
		return {}, .Unknown_Machine
	case !header_category_words_valid(&value):
		return {}, .Unknown_Category
	case !header_processes_word_valid(&value):
		return {}, .Unknown_Processes
	}
	return value, .None
}

// header_category_words_valid is the border of the category and the subjects of
// a header: the category byte names a member, and each tag bit names a
// member. It reads the bytes of the local copied header as numbers, so
// a word that names no member is never held as the enum and the source slice is
// never read twice.
@(private)
header_category_words_valid :: proc "contextless" (head: ^Header) -> bool {
	bytes := ([^]u8)(head)[:size_of(Header)]
	category_word := bytes[offset_of(Header, category)]
	subject_word := u16(bytes[offset_of(Header, subjects)]) | u16(bytes[offset_of(Header, subjects) + 1]) << 8
	return category_word <= u8(max(Module_Category)) && subject_word & ~SUBJECT_BITS == 0
}

// header_processes_word_valid is the border of the processes byte of a
// header: it names a member, read as a number from the local copied header so
// a word that names no member is never held as the enum and the source slice
// is never read twice, and a file with no entry, which never runs as a
// process, states Any.
@(private)
header_processes_word_valid :: proc "contextless" (head: ^Header) -> bool {
	bytes := ([^]u8)(head)[:size_of(Header)]
	word := bytes[offset_of(Header, processes)]
	return word <= u8(max(Module_Processes)) && (head.entry_export != 0 || word == u8(Module_Processes.Any))
}

// module_processes_of gives how many processes of a module file run on the
// machine at once, from its header. ok is false for a file that the header
// refuses, a processes byte that names no member among them.
module_processes_of :: proc "contextless" (file: []u8) -> (processes: Module_Processes, ok: bool) {
	head, error := header(file)
	if error != .None {
		return .Any, false
	}
	return head.processes, true
}

// module_category_of gives the category and the subjects of a module file from
// its header. ok is false for a file that the header refuses, a category
// byte or a tag bit among them: a reader never shows a guess.
module_category_of :: proc "contextless" (file: []u8) -> (category: Module_Category, subjects: Subjects, ok: bool) {
	head, error := header(file)
	if error != .None {
		return .None, {}, false
	}
	return head.category, head.subjects, true
}

// table gives the directory entry of a table. A table that the file does not
// have is empty.
table :: proc "contextless" (file: []u8, kind: Table_Kind) -> Table_Entry {
	head, error := header(file)
	if error != .None || u32(kind) >= head.table_count {
		return {}
	}
	entry, _ := read(file, u64(head.header_size) + u64(kind) * size_of(Table_Entry), Table_Entry)
	return entry
}

// count gives the records of a table, record 0 included: the indexes from 1
// to `count - 1` name records. 0: the file has no such table.
count :: proc "contextless" (file: []u8, kind: Table_Kind) -> u32 {
	return table(file, kind).count
}

// record gives record index of a table. It gives the zero record when the
// table does not have this index.
record :: proc "contextless" (file: []u8, kind: Table_Kind, index: u32, $T: typeid) -> (value: T, ok: bool) {
	entry := table(file, kind)
	if index >= entry.count {
		return {}, false
	}
	return read(file, entry.offset + u64(index) * u64(entry.record_size), T, u64(entry.record_size))
}

// validate checks all that a loader relies on before it maps a module:
// the header, the range of each table, and the range of each segment.
//
// It does not check the import slots, the imports or the descriptions: `bind` and
// the readers of descriptions check what they read. A file from a store or
// from another process is hostile input: call it first.
//
// ```odin
// if module.validate(file) != .None {
// 	return .Argument_Refused
// }
// ```
validate :: proc "contextless" (file: []u8) -> Error {
	head, error := header(file)
	if error != .None {
		return error
	}
	if head.memory_size % PAGE_SIZE != 0 {
		return .Bad_Segment
	}
	for kind in Table_Kind {
		entry := table(file, kind)
		size := u64(entry.count) * u64(entry.record_size)
		if entry.offset > u64(len(file)) || size > u64(len(file)) - entry.offset {
			return .Bad_Table
		}
		// Records of no byte would let a file of a few bytes state 2^32 - 1
		// of them: each loop of a loader over the table would then run
		// for minutes. With one byte at least, the bytes of the file bound
		// the count of the records.
		if entry.count != 0 && entry.record_size == 0 {
			return .Bad_Table
		}
	}
	if table(file, .Rebases).count != 0 && table(file, .Rebases).record_size != REBASE_WORD_SIZE {
		return .Bad_Table
	}
	for index in 1 ..< count(file, .Segments) {
		segment, _ := record(file, .Segments, index, Segment)
		switch {
		case segment.memory_offset % PAGE_SIZE != 0 || segment.memory_size % PAGE_SIZE != 0:
			return .Bad_Segment
		case segment.memory_offset > head.memory_size || segment.memory_size > head.memory_size - segment.memory_offset:
			return .Bad_Segment
		case segment.file_size > segment.memory_size:
			return .Bad_Segment
		case segment.file_offset > u64(len(file)) || segment.file_size > u64(len(file)) - segment.file_offset:
			return .Bad_Segment
		case .Execute in segment.flags && segment.flags & {.Write, .Read_Only_After_Load} != {}:
			return .Bad_Segment // The loader never writes to code.
		}
	}
	if head.entry_export >= max(count(file, .Exports), 1) {
		return .Bad_Export
	}
	// Each loader writes the hash there: a place outside writable data
	// would let a file make the loader write into its code.
	if place, present := own_hash_place(file); present && !writable_range(file, place, HASH_SIZE) {
		return .Bad_Own_Hash_Place
	}
	// Each loader writes the index of each record stream at its place, as
	// it writes the hash. The count of the rows is checked before any row
	// is read: it bounds the work of the check of the places.
	if !record_stream_counts_valid(file) {
		return .Too_Many_Record_Streams
	}
	if !record_stream_places_valid(file) {
		return .Bad_Record_Stream_Place
	}
	return .None
}

// copy_segments copies the data of each segment into memory. The caller gives
// memory that is zero, of Header.memory_size bytes, and calls validate first.
copy_segments :: proc "contextless" (file: []u8, memory: []u8) {
	for index in 1 ..< count(file, .Segments) {
		segment, _ := record(file, .Segments, index, Segment)
		intrinsics.mem_copy_non_overlapping(
			raw_data(memory[segment.memory_offset:]),
			raw_data(file[segment.file_offset:]),
			int(segment.file_size),
		)
	}
}

// writable says if the loader can write 8 bytes at memory_offset: the
// location is in a segment that has Write and not Execute.
@(private)
writable :: proc "contextless" (file: []u8, memory_offset: u64) -> bool {
	return writable_range(file, memory_offset, 8)
}

// writable_range says if the loader can write size bytes at memory_offset:
// the bytes are inside one segment that has Write and not Execute.
@(private)
writable_range :: proc "contextless" (file: []u8, memory_offset: u64, size: u64) -> bool {
	for index in 1 ..< count(file, .Segments) {
		segment, _ := record(file, .Segments, index, Segment)
		if range_holds(segment.memory_offset, segment.memory_size, memory_offset, size) {
			return .Write in segment.flags && .Execute not_in segment.flags
		}
	}
	return false
}

// range_holds says if the bytes from offset, count of them, lie inside the
// range from start, size of them. Each value comes from a file that the
// loader does not trust, so no sum is formed: a sum near 2^64 wraps, and a
// location near the top of the address space would pass as one inside a
// segment that starts near 0.
@(private)
range_holds :: proc "contextless" (start, size, offset, count: u64) -> bool {
	if offset < start {
		return false
	}
	into := offset - start
	return into <= size && size - into >= count
}

// rebase adds base to each location of the rebase table. base is the address
// where the module runs. It differs from the address of memory when a loader
// prepares a module for another address space.
rebase :: proc "contextless" (file: []u8, memory: []u8, load_address: uintptr) -> Error {
	return rebase_range(file, memory, load_address, 0, u64(len(memory)))
}

// rebase_range does the work of rebase for the locations from offset first
// to offset end only: a loader that writes one segment at a time rebases
// each one alone. It checks each location of the table.
rebase_range :: proc "contextless" (file: []u8, memory: []u8, load_address: uintptr, first, end: u64) -> Error {
	base := u64(load_address)
	cursor: u64
	for index in 0 ..< count(file, .Rebases) {
		word, _ := record(file, .Rebases, index, u64)
		if word & 1 == 0 {
			rebase_location(file, memory, word, base, first, end) or_return
			cursor = word + 8
			continue
		}
		for bit in u64(1) ..= REBASE_BITMAP_LOCATIONS {
			if word >> bit & 1 != 0 {
				rebase_location(file, memory, cursor + 8 * (bit - 1), base, first, end) or_return
			}
		}
		cursor += 8 * REBASE_BITMAP_LOCATIONS
	}
	return .None
}

// rebase_location adds base to one location, when it is between first and
// end. A location outside a writable segment is `Bad_Rebase` in every case.
@(private)
rebase_location :: proc "contextless" (file: []u8, memory: []u8, memory_offset: u64, base: u64, first, end: u64) -> Error {
	if !writable(file, memory_offset) {
		return .Bad_Rebase
	}
	if memory_offset < first || memory_offset >= end {
		return .None
	}
	location := (^u64)(raw_data(memory[memory_offset:]))
	intrinsics.unaligned_store(location, intrinsics.unaligned_load(location) + base)
	return .None
}

// export_address gives the address of an export of a module that is loaded at base.
// ok is false for the index 0, an index that the file does not have, or a
// code offset outside the module.
//
// Example: `module.export_address(file, op.PROCESS_BASE, head.entry_export)`
// gives the entry of the module of a process.
export_address :: proc "contextless" (file: []u8, base: uintptr, export_index: u32) -> (address: uintptr, ok: bool) {
	if export_index == 0 {
		return 0, false
	}
	export := record(file, .Exports, export_index, Export) or_return
	head, _ := header(file)
	if export.code_offset >= head.memory_size {
		return 0, false
	}
	return base + uintptr(export.code_offset), true
}

// An import as a loader resolved it: the module that is loaded for it, and
// where. When a replacement applies, `named` is the file of the module that
// the import names: an import slot names an export by its index in that file.
Bound_Import :: struct {
	file:  []u8, // The file of the module that is loaded for the import.
	base:  uintptr, // Its address in the process that runs it.
	named: []u8, // nil: `file` is the module that the import names.
}

// A replacement: where a module imports the module `from`, the loader loads
// the module `to` (docs/MODULE_CONTRACT.md, "Replacement of an import").
//
// The party that starts a process gives the replacements; the loader checks
// that each export that an import slot uses has the same description in `to`
// (`functions_compare`). 64 bytes. See [replacement](term:replacement).
Replacement :: struct {
	from: [HASH_SIZE]u8, // The hash that an import names.
	to:   [HASH_SIZE]u8, // The hash of the module that the loader loads in its place.
}
#assert(size_of(Replacement) == 64)

// bind writes, in each import slot, the address of its export. imports gives each
// import, in the order of the import table: its index 0 is import 1.
// A replaced import binds by name, one time: the loader finds in the
// replacement the export with the name of the export of the import slot, and the
// two descriptions must be equal. If not, or if an import slot is not valid, bind
// fills the stage, the export, the import slot and the difference of error, and
// the module must not run. The loader fills the modules of the record.
// It checks each import slot, and writes the import slots from offset first to offset end
// only: a loader that writes one segment at a time binds each one alone.
bind :: proc "contextless" (file: []u8, memory: []u8, imports: []Bound_Import, error: ^Load_Error, first: u64 = 0, end: u64 = max(u64)) -> bool {
	count_of_imports := count(file, .Imports)
	if count_of_imports > 1 && len(imports) != int(count_of_imports) - 1 {
		error.stage = u32(Load_Stage.Bind)
		return false
	}
	for index in 1 ..< count(file, .Import_Slots) {
		import_slot, _ := record(file, .Import_Slots, index, Import_Slot)
		error.import_slot = index
		if import_slot.import_index == 0 || import_slot.import_index >= count_of_imports || !writable(file, import_slot.memory_offset) {
			error.stage = u32(Load_Stage.Bind)
			return false
		}
		item := imports[import_slot.import_index - 1]
		named_file := item.named != nil ? item.named : item.file
		if named, has_function := function(named_file, import_slot.export_index); has_function {
			name_set(&error.export, string_at(named_file, named.name_offset, named.name_count))
		} else {
			error.export = {}
		}
		export_index := import_slot.export_index
		if item.named != nil {
			export_index = export_find(item.file, name_get(&error.export))
			if error.export == {} {
				error.stage = u32(Load_Stage.Bind)
				return false
			}
			if export_index == 0 {
				error.stage, error.difference = u32(Load_Stage.Check), u32(Difference.Missing_Export)
				return false
			}
			difference: Difference
			difference, error.parameter, error.expected, error.found = functions_compare(item.named, import_slot.export_index, item.file, export_index)
			error.difference = u32(difference)
			if difference != .None {
				error.stage = u32(Load_Stage.Check)
				return false
			}
		}
		address, ok := export_address(item.file, item.base, export_index)
		if !ok {
			error.stage = u32(Load_Stage.Bind)
			return false
		}
		if import_slot.memory_offset >= first && import_slot.memory_offset < end {
			intrinsics.unaligned_store((^u64)(raw_data(memory[import_slot.memory_offset:])), u64(address))
		}
	}
	error.import_slot, error.export = 0, {}
	return true
}

// export_find gives the index of the export with a name. 0: no export has it.
export_find :: proc "contextless" (file: []u8, name: string) -> u32 {
	for index in 1 ..< count(file, .Exports) {
		if value, ok := function(file, index); ok && string_at(file, value.name_offset, value.name_count) == name {
			return index
		}
	}
	return 0
}

// string_at gives bytes of the string table. Call validate first.
string_at :: proc "contextless" (file: []u8, offset, count: u32) -> string {
	entry := table(file, .Strings)
	if offset > entry.count || count > entry.count - offset {
		return ""
	}
	return string(file[entry.offset + u64(offset):][:count])
}

// function gives the description of an export.
function :: proc "contextless" (file: []u8, export_index: u32) -> (value: Function, ok: bool) {
	if export_index == 0 {
		return {}, false
	}
	export := record(file, .Exports, export_index, Export) or_return
	value = record(file, .Functions, export.function, Function) or_return
	// The count comes from the file, and each reader indexes the arrays of
	// names with it: a count past their capacity is a damaged description.
	if int(value.parameter_count) > PARAMETER_CAPACITY {
		return {}, false
	}
	return value, true
}

// record_type gives the description of a record, by its index in the
// record table, after it checked the description: the size is in the
// limit, and each field is of a known type and inside the record.
record_type :: proc "contextless" (file: []u8, index: u32) -> (value: Record, ok: bool) {
	if index == 0 {
		return {}, false
	}
	value = record(file, .Records, index, Record) or_return
	if value.size > RECORD_SIZE_LIMIT || value.field_count > RECORD_SIZE_LIMIT / 4 {
		return {}, false
	}
	for number in 0 ..< value.field_count {
		item := field(file, value, number) or_return
		size := field_size(item)
		if size == 0 || item.offset > value.size || size > value.size - item.offset {
			return {}, false
		}
		if item.type == u8(Type.Integer) && item.offset % size != 0 {
			return {}, false
		}
		if !field_integer_unit_valid(item) || !field_kind_valid(item) {
			return {}, false
		}
	}
	// The size is a multiple of the alignment: a record that follows
	// another in a table keeps the alignment of its fields.
	if value.size % record_alignment(file, value) != 0 {
		return {}, false
	}
	return value, true
}

// record_has_handle says if a record has a Handle field: a record of a
// table, and a record of a result, has none.
record_has_handle :: proc "contextless" (file: []u8, of: Record) -> bool {
	for number in 0 ..< of.field_count {
		if item, ok := field(file, of, number); ok && item.type == u8(Type.Handle) {
			return true
		}
	}
	return false
}

// record_alignment gives the alignment of a record: the largest size of
// its Integer and Handle fields, at least 1. A Text and Bytes are bytes,
// with no alignment.
record_alignment :: proc "contextless" (file: []u8, of: Record) -> (alignment: u32) {
	alignment = 1
	for number in 0 ..< of.field_count {
		if item, ok := field(file, of, number); ok && (item.type == u8(Type.Integer) || item.type == u8(Type.Handle)) {
			alignment = max(alignment, field_size(item))
		}
	}
	return alignment
}

// records_equal says if two descriptions of a record are equal: the same
// name, the same size, and the same fields at the same places. The two
// records can be in two modules: a record has no identity but its
// description.
records_equal :: proc "contextless" (file: []u8, index: u32, other_file: []u8, other_index: u32) -> bool {
	first := record_type(file, index) or_return
	second := record_type(other_file, other_index) or_return
	if first.size != second.size || first.field_count != second.field_count || string_at(file, first.name_offset, first.name_count) != string_at(other_file, second.name_offset, second.name_count) {
		return false
	}
	for number in 0 ..< first.field_count {
		a := field(file, first, number) or_return
		b := field(other_file, second, number) or_return
		// The kind and the enum are part of what the field means, as the
		// unit and the sign are: a reader writes the value by them.
		if a.offset != b.offset || a.type != b.type || a.unsigned != b.unsigned || a.detail != b.detail || a.integer_unit != b.integer_unit || a.kind != b.kind || a.contract_enum != b.contract_enum || string_at(file, a.name_offset, a.name_count) != string_at(other_file, b.name_offset, b.name_count) {
			return false
		}
	}
	return true
}

// field gives field `number` of a record, from 0.
field :: proc "contextless" (file: []u8, of: Record, number: u32) -> (value: Field, ok: bool) {
	if number >= of.field_count || of.first_field == 0 {
		return {}, false
	}
	return record(file, .Fields, of.first_field + number, Field)
}

// field_integer_unit_valid says if the integer unit of a field that another
// party wrote is one of the contract: a unit of the contract on an Integer,
// and no unit on a Handle or a Text. A reader shows the unit, so a unit out
// of the contract is a fault of the description.
field_integer_unit_valid :: proc "contextless" (item: Field) -> bool {
	if item.type != u8(Type.Integer) {
		return item.integer_unit == {}
	}
	return value_kinds.integer_unit_valid(item.integer_unit)
}

// field_kind_valid says if the field kind and the contract enum of a field
// that another party wrote are one pair of the contract: each byte names a
// member, the reserved bytes are 0, and the kind fits the type
// (docs/MODULE_CONTRACT.md, "The kind of a field"):
//
// - Plain: an Integer, a Handle or a Text, with no enum.
// - Hexadecimal: an Integer with no unit and no enum.
// - Status: an unsigned Integer with no unit and an enum that is not None.
// - Module_Name: a Text with no enum.
// - Hash: Bytes of 1 to value_kinds.HASH_FIELD_BYTES bytes, with no enum.
// - Fact_Values: Bytes of value_kinds.FACT_VALUES_FIELD_BYTES, with no enum.
// - Hexadecimal_Sixteen_Digits: an unsigned Integer of 8 bytes with no
//   unit and no enum: its 16 digits are the digits of 8 bytes.
// - Hash_Head: Bytes of value_kinds.HASH_FIELD_BYTES, with no enum: the
//   field holds a whole hash.
// - Hundredths: an Integer with no unit and no enum.
// - Nanoseconds_As_Microseconds and Time_Of_Day: an unsigned Integer with
//   no unit and no enum: the field states its own unit.
// - Tenths: an Integer with no unit and no enum.
// - Hexadecimal_No_Leading_Zero: an unsigned Integer of 8 bytes with no
//   unit and no enum.
// - Text_View: Bytes of value_kinds.TEXT_VIEW_BYTES, with no enum.
//
// A Bytes field is a hash, its head, the values of a fact or a text view,
// and nothing else: a reader has no form for other bytes.
field_kind_valid :: proc "contextless" (item: Field) -> bool {
	kind, kind_ok := field_kind(item)
	which, which_ok := field_contract_enum(item)
	type, type_ok := field_type(item)
	if !kind_ok || !which_ok || !type_ok || item.reserved[0] != 0 || item.reserved[1] != 0 {
		return false
	}
	if (kind == .Status) != (which != .None) {
		return false
	}
	switch kind {
	case .Plain:
		return type == .Integer || type == .Handle || type == .Text
	case .Hexadecimal:
		return type == .Integer && item.integer_unit == {}
	case .Status:
		return type == .Integer && item.unsigned && item.integer_unit == {}
	case .Module_Name:
		return type == .Text
	case .Hash:
		return type == .Bytes && item.detail >= 1 && item.detail <= value_kinds.HASH_FIELD_BYTES
	case .Fact_Values:
		// The values of one fact, whole: a reader renders them with the
		// description of the fact type, which needs every byte.
		return type == .Bytes && item.detail == value_kinds.FACT_VALUES_FIELD_BYTES
	case .Hexadecimal_Sixteen_Digits:
		return type == .Integer && item.unsigned && field_size(item) == 8 && item.integer_unit == {}
	case .Hash_Head:
		return type == .Bytes && item.detail == value_kinds.HASH_FIELD_BYTES
	case .Log_Body:
		// The body of one log record, whole: the border of its form reads
		// the runs and the text, or the part of a fact, from every byte.
		return type == .Bytes && item.detail == value_kinds.LOG_BODY_FIELD_BYTES
	case .Hundredths:
		return type == .Integer && item.integer_unit == {}
	case .Nanoseconds_As_Microseconds, .Time_Of_Day:
		return type == .Integer && item.unsigned && item.integer_unit == {}
	case .Tenths:
		return type == .Integer && item.integer_unit == {}
	case .Hexadecimal_No_Leading_Zero:
		return type == .Integer && item.unsigned && field_size(item) == 8 && item.integer_unit == {}
	case .Text_View:
		return type == .Bytes && item.detail == value_kinds.TEXT_VIEW_BYTES
	}
	return false
}

// record_has_text_view says if a record has a field of the kind Text_View:
// the values of its fact then go on past the record, in its out-of-line
// area (src/md/features/log_facts.md, "Text views").
record_has_text_view :: proc "contextless" (file: []u8, of: Record) -> bool {
	for number in 0 ..< of.field_count {
		if item, ok := field(file, of, number); ok && item.kind == u8(value_kinds.Field_Kind.Text_View) {
			return true
		}
	}
	return false
}

// field_size gives the bytes of a field of a record, from its type and its
// detail. 0: a record cannot have such a field, and a byte of the type that
// names no type.
field_size :: proc "contextless" (item: Field) -> u32 {
	type, type_ok := field_type(item)
	if !type_ok {
		return 0
	}
	detail := item.detail
	switch type {
	case .Integer:
		switch detail {
		case 0:
			return 8
		case 1, 2, 4, 8:
			return detail
		}
		return 0
	case .Handle:
		return 4
	case .Text, .Bytes:
		return detail <= RECORD_SIZE_LIMIT ? detail : 0
	case .None, .Record, .Table, .Enum, .Enum_Set:
		// A record holds values only: no record in a record, and no table.
		// An enum field is an Integer of the field kind Status, whose enum
		// the contract names, and a field is never a flag set.
	}
	return 0
}

// field_integer gives the value of an Integer field of a record, as an
// i64: an unsigned field of 8 bytes is its bits. record has the size of
// the description. 0 for another field.
field_integer :: proc "contextless" (record: []u8, item: Field) -> i64 {
	size := field_size(item)
	if item.type != u8(Type.Integer) || u64(item.offset) > u64(len(record)) || u64(size) > u64(len(record)) - u64(item.offset) {
		return 0
	}
	bits: u64
	for index in 0 ..< size {
		bits |= u64(record[item.offset + index]) << (8 * index)
	}
	if !item.unsigned && size < 8 && bits >> (8 * size - 1) & 1 != 0 {
		bits |= ~u64(0) << (8 * size) // The sign.
	}
	return i64(bits)
}

// field_integer_fits says if an Integer field holds a value: a signed field
// of n bytes holds -2^(8n-1) ..< 2^(8n-1), an unsigned one 0 ..< 2^(8n). An
// unsigned field of 8 bytes holds each value as its bits. A caller that
// writes a value from the input refuses one that does not fit.
field_integer_fits :: proc "contextless" (item: Field, value: i64) -> bool {
	size := field_size(item)
	if item.type != u8(Type.Integer) || size == 0 || size == 8 {
		return item.type == u8(Type.Integer) && size == 8
	}
	bits := 8 * u64(size)
	if item.unsigned {
		return value >= 0 && u64(value) < u64(1) << bits
	}
	return value >= -(i64(1) << (bits - 1)) && value < i64(1) << (bits - 1)
}

// field_integer_set writes the low bytes of a value in an Integer field
// of a record.
field_integer_set :: proc "contextless" (record: []u8, item: Field, value: i64) {
	size := field_size(item)
	if item.type != u8(Type.Integer) || u64(item.offset) > u64(len(record)) || u64(size) > u64(len(record)) - u64(item.offset) {
		return
	}
	for index in 0 ..< size {
		record[item.offset + index] = u8(u64(value) >> (8 * index))
	}
}

// field_text gives the text of a Text field of a record: the bytes before
// the first zero byte. record has the size of the description.
field_text :: proc "contextless" (record: []u8, item: Field) -> string {
	if item.type != u8(Type.Text) || u64(item.offset) > u64(len(record)) || u64(item.detail) > u64(len(record)) - u64(item.offset) {
		return ""
	}
	bytes := record[item.offset:][:item.detail]
	count := 0
	for count < len(bytes) && bytes[count] != 0 {
		count += 1
	}
	return string(bytes[:count])
}

// field_bytes gives the bytes of a Bytes field of a record: each of them,
// zero bytes too. record has the size of the description. nil for another
// field, or a field outside the record.
field_bytes :: proc "contextless" (record: []u8, item: Field) -> []u8 {
	if item.type != u8(Type.Bytes) || u64(item.offset) > u64(len(record)) || u64(item.detail) > u64(len(record)) - u64(item.offset) {
		return nil
	}
	return record[item.offset:][:item.detail]
}

// floor_read gives the floor of a module: record 1 of the table Floor.
// found is false when the file has no such record: a starter then refuses
// the start. A record shorter than `Floor` gives 0 for each part that it
// does not have, and a record that is longer gives its first parts. Call
// validate first: it checks the range of the table in the file.
floor_read :: proc "contextless" (file: []u8) -> (floor: Floor, found: bool) {
	return record(file, .Floor, 1, Floor)
}

// documentation gives the documentation of a module: one line, and the text.
// A module with no documentation gives two empty texts.
documentation :: proc "contextless" (file: []u8) -> (about, text: string) {
	value, _ := record(file, .Documentation, 1, Documentation)
	return string_at(file, value.about_offset, value.about_count), string_at(file, value.text_offset, value.text_count)
}
