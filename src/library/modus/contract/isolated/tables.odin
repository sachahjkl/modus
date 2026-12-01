package isolated

import "modus:contract/errors"
import module "modus:contract/module"
import op "modus:contract/operation"
import "base:intrinsics"

// Tables and bytes as parameters in an isolated call
// (docs/MODULE_CONTRACT.md, "Tables and bytes as parameters").
//
// The field of the argument record of a Table or Bytes parameter is a
// Table_Field. With memory 0 the records are in the call region: the caller
// copies the records 0 ..< count of a Read or Change table there, and
// reserves the records count ..< capacity of an Append table. Else memory is
// a memory object that the caller lent with the rights of the direction,
// and the records are in it from `start`: nothing is copied.
//
// The receiver gives the export a table place (module.Table_Place) in its
// own memory. After the export, it writes the count of each Append place
// back into the count of the field in the call region (counts_store). The
// caller reads it, trusts it only up to the capacity, and copies the
// records back into its own memory (tables_return).

// The field of a Table or Bytes parameter in the argument record of an
// isolated call: where the records are, how many, and how many fit.
//
// The caller writes it (`encode`); the receiver reads it as hostile input
// (`decode`): `start`, `count` and `capacity` must name records inside the
// call region or inside the lent object. After the export the receiver
// writes `count` of an Append table back. 32 bytes.
//
// Example: a Read table of 3 records of 16 bytes in the call region at the
// offset 256: `{start = 256, count = 3, capacity = 3, memory_handle = 0}`.
Table_Field :: struct {
	start:         u64, // The offset of the records: in the call region, or in the memory object.
	count:         u64, // The records of the table: on entry for Read and Change, the new count after an Append. Bytes for a Bytes parameter.
	capacity:      u64, // The records that fit: the callee of an Append table writes no record at or after it.
	memory_handle: u64, // 0: the call region. Else: a lent memory object, as the receiver names it.
}
#assert(size_of(Table_Field) == 32)

// One table argument, on the side of the caller.
Table_Argument :: struct {
	// The memory of the caller: capacity records (bytes for Bytes). For a
	// Read or Change table, the first count records are the table.
	records:      []u8,
	count:        u64, // In records. After tables_return: the count that the callee gave, for an Append table.
	memory_handle: u64, // Not 0: the records are in this memory object, as the receiver names it (system.lend writes it), from memory_start.
	memory_start: u64, // With `memory_handle`: the offset of the records in the object.
	region_start: u64, // Written by encode: the offset of the copy in the call region.
}

// A memory object of a table argument that the receiver maps for the time
// of the export: see export_serve of src/library/modus/system.
Table_Mapping :: struct {
	parameter: int, // The number of the parameter, from 0: its place is `TABLE_ADDRESS + parameter * TABLE_SPAN`.
	handle:    u32, // The memory object, as the receiver names it.
	start:     u64, // The offset of the records in the object.
	size:      u64, // The bytes of the records that the export can reach: the capacity, or the count of a Read or Change table.
	writable:  bool, // Change and Append.
}

// is_table_or_bytes says if the byte of a parameter type, as a module file
// holds it, is a Table or Bytes parameter.
is_table_or_bytes :: proc "contextless" (word: u8) -> bool {
	return word == u8(module.Type.Table) || word == u8(module.Type.Bytes)
}

// direction_rights gives the rights of a lent memory object for a
// direction: Read, or Read and Write. The rights are the direction: a
// callee gets no right to write a table that it only reads.
direction_rights :: proc "contextless" (direction: module.Direction) -> op.Rights {
	return direction == .Read ? {.Read} : {.Read, .Write}
}

// table_record gives the size and the alignment of one record of a Table
// or Bytes parameter, from the description of the module and the byte of
// its type. ok is false when the byte is no Table and no Bytes, when the
// record is not valid, or has a Handle field.
table_record :: proc "contextless" (file: []u8, word: u8, detail: u32) -> (size, alignment: u64, ok: bool) {
	if word == u8(module.Type.Bytes) {
		return 1, 1, detail == 0
	}
	if word != u8(module.Type.Table) {
		return 0, 0, false
	}
	described := module.record_type(file, detail) or_return
	if described.size == 0 || module.record_has_handle(file, described) {
		return 0, 0, false
	}
	return u64(described.size), u64(module.record_alignment(file, described)), true
}

// directions_valid says if each direction of a description is in the
// enumeration, and Read for each parameter that is not a Table or Bytes.
directions_valid :: proc "contextless" (function: module.Function) -> bool {
	function := function
	for word, index in function.parameters[:min(int(function.parameter_count), module.PARAMETER_CAPACITY)] {
		direction, direction_ok := module.direction_of_word(function.parameter_directions[index])
		if !direction_ok || direction != .Read && !is_table_or_bytes(word) {
			return false
		}
	}
	return true
}

// table_encode writes the field of one table argument, and copies its
// records into the call region at `next` when it has no memory object.
// It gives the offset after the copy.
@(private)
table_encode :: proc "contextless" (file: []u8, word: u8, detail: u32, direction: module.Direction, argument: ^Table_Argument, region: []u8, field: u64, next: u64) -> (after: u64, ok: bool) {
	size, _ := table_record(file, word, detail) or_return
	capacity := u64(len(argument.records)) / size
	// An Append count can be over the capacity: earlier calls did not fit
	// (docs/MODULE_CONTRACT.md, "Did not fit, across calls"). A Read or
	// Change table holds its count. No count passes TABLE_SPAN: decode
	// refuses it, so encode does too.
	if direction != .Append && argument.count > capacity || argument.count > TABLE_SPAN / size {
		return 0, false
	}
	if argument.memory_handle != 0 {
		if argument.memory_handle >> 32 != 0 {
			return 0, false
		}
		store(region, field, Table_Field{start = argument.memory_start, count = argument.count, capacity = capacity, memory_handle = argument.memory_handle})
		return next, true
	}
	start := (next + 7) &~ 7
	records_in_region := direction == .Append ? capacity - min(argument.count, capacity) : argument.count
	if start > u64(len(region)) || records_in_region > (u64(len(region)) - start) / size {
		return 0, false
	}
	if direction != .Append {
		intrinsics.mem_copy_non_overlapping(raw_data(region[start:]), raw_data(argument.records), int(records_in_region * size))
	}
	argument.region_start = start
	store(region, field, Table_Field{start = start, count = argument.count, capacity = capacity})
	return start + records_in_region * size, true
}

// The ranges of the call region that one call reads or writes: decode
// refuses two ranges that overlap when one of them is written, because a
// write through one range changes what the other range holds: a Change
// table over another table, over the error
// record, or over the argument record whose counts the receiver writes back.
Region_Range :: struct {
	start, end: u64, // end is not in the range.
	written:    bool,
	argument:   i64, // The number of the parameter, from 1; 0: a result, the error record or the argument record.
}
REGION_RANGE_CAPACITY :: module.PARAMETER_CAPACITY + 3 // The parameters, the argument record, a result and the error record.

// The ranges of the call region that one call names so far: `decode` adds
// each one with `region_range_add`, which refuses an overlap.
Region_Ranges :: struct {
	ranges: [REGION_RANGE_CAPACITY]Region_Range,
	count:  int, // The entries of `ranges` in use.
}

// region_range_add adds a range, and gives false with an error record of
// the kind Overlap when it overlaps a range before it and one of the two
// is written. An empty range overlaps nothing.
@(private)
region_range_add :: proc "contextless" (ranges: ^Region_Ranges, item: Region_Range, refusal: ^errors.Error_Record) -> bool {
	if item.start == item.end {
		return true
	}
	for other in ranges.ranges[:ranges.count] {
		if (item.written || other.written) && item.start < other.end && other.start < item.end {
			return refuse(refusal, .Overlap, .Region, item.argument, item.start, item.end - item.start)
		}
	}
	if ranges.count == len(ranges.ranges) {
		// No call reaches it: each parameter adds at most one range.
		return refuse(refusal, .Too_Long, .Region, item.argument, 0, REGION_RANGE_CAPACITY)
	}
	ranges.ranges[ranges.count] = item
	ranges.count += 1
	return true
}

// bytes_reached gives the end in bytes of count records of size bytes from
// start, or the largest word when it passes it: a hostile count near 2^64
// does not wrap to a small end.
@(private)
bytes_reached :: proc "contextless" (start, count, size: u64) -> u64 {
	if size != 0 && count > (max(u64) - start) / size {
		return max(u64)
	}
	return start + count * size
}

// refuse writes the error record of a refusal of decode, and gives false.
// refusal can be nil. The unit is Region, or Lent_Handles for a handle: an
// export never writes these units, so the caller tells a refusal of the
// receiver from one of the export (src/md/api/call_outcome.md, "Who
// refused, in an isolated call").
@(private)
refuse :: proc "contextless" (refusal: ^errors.Error_Record, kind: errors.Kind, unit: errors.Unit, argument: i64, value: u64, limit: u64) -> bool {
	if refusal != nil {
		refusal^ = errors.error_make(kind, unit, argument, i64(min(value, u64(max(i64)))), i64(min(limit, u64(max(i64)))))
	}
	return false
}

// table_decode reads the field of one table argument, checks it against
// the call region, and gives the table place of the export. A table in a
// memory object is listed in call.mappings: the receiver maps it, and sets
// the address of the place. A refusal writes its error record.
@(private)
table_decode :: proc "contextless" (file: []u8, word: u8, detail: u32, direction: module.Direction, index: int, word_index: int, field: Table_Field, field_offset: u64, region: []u8, call: ^Call, ranges: ^Region_Ranges, refusal: ^errors.Error_Record) -> (ok: bool) {
	argument := i64(index + 1)
	size, alignment, described := table_record(file, word, detail)
	if !described {
		return refuse(refusal, .Bad_Value, .Region, argument, u64(detail), 0)
	}
	limit := u64(len(region))
	// A Read or Change table: the records 0 ..< count, so count <= capacity
	// by the form (the place has capacity = count). An Append count can be
	// over the capacity (across calls).
	// No count and no capacity times a size passes TABLE_SPAN, in each
	// form: no product and no sum below wraps, also for a count near 2^64
	// that a hostile caller gives.
	if field.count > TABLE_SPAN / size || field.capacity > TABLE_SPAN / size {
		return refuse(refusal, .Too_Long, .Region, argument, bytes_reached(0, max(field.count, field.capacity), size), TABLE_SPAN / size * size)
	}
	reachable_records := direction == .Append ? field.capacity : field.count
	place := &call.places[index]
	place^ = {count = field.count, capacity = direction == .Append ? field.capacity : field.count}
	if field.memory_handle != 0 {
		if field.memory_handle >> 32 != 0 {
			return refuse(refusal, .Handle_Absent, .Lent_Handles, argument, field.memory_handle, 0)
		}
		if field.start % alignment != 0 {
			return refuse(refusal, .Bad_Value, .Region, argument, field.start, 0)
		}
		// The pages of the records stay in the span of this parameter, so
		// that their mapping never enters the span of the next parameter.
		if reachable_records * size > TABLE_SPAN - module.PAGE_SIZE {
			return refuse(refusal, .Too_Long, .Region, argument, reachable_records * size, TABLE_SPAN - module.PAGE_SIZE)
		}
		if call.mapping_count == len(call.mappings) {
			// No call reaches it: each parameter adds at most one mapping.
			return refuse(refusal, .Too_Long, .Region, argument, 0, len(call.mappings))
		}
		call.mappings[call.mapping_count] = {parameter = index, handle = u32(field.memory_handle), start = field.start, size = reachable_records * size, writable = direction != .Read}
		call.mapping_count += 1
		if !lent_handle_add(call, field.memory_handle, transmute(u32)direction_rights(direction)) {
			return refuse(refusal, .Too_Long, .Lent_Handles, argument, 0, len(call.lent))
		}
	} else {
		// The region holds the records 0 ..< count of a Read or Change
		// table, and the records count ..< capacity of an Append table.
		records_in_region := direction == .Append ? field.capacity - min(field.count, field.capacity) : field.count
		if field.start % 8 != 0 {
			return refuse(refusal, .Bad_Value, .Region, argument, field.start, 0)
		}
		if field.start > limit || records_in_region > (limit - field.start) / size {
			return refuse(refusal, .Out_Of_Range, .Region, argument, field.start + records_in_region * size, limit)
		}
		region_range_add(ranges, {field.start, field.start + records_in_region * size, direction != .Read, argument}, refusal) or_return
		address := u64(uintptr(raw_data(region))) + field.start
		if direction == .Append {
			// Record min(count, capacity) is the first reserved byte: the
			// records before it are not in the call. Both numbers are at most
			// TABLE_SPAN / size (checked above): no product wraps.
			address -= min(field.count, field.capacity) * size
		}
		place.address = address
	}
	if direction == .Append {
		call.count_offsets[index] = field_offset + u64(offset_of(Table_Field, count))
	}
	call.arguments[word_index] = u64(uintptr(place))
	return true
}

// counts_store writes the count of each Append place back into its field
// of the argument record, in the call region. Call it after the export
// returned.
counts_store :: proc "contextless" (function: module.Function, call: ^Call, region: []u8) {
	function := function
	for word, index in function.parameters[:function.parameter_count] {
		if is_table_or_bytes(word) && function.parameter_directions[index] == u8(module.Direction.Append) {
			offset := call.count_offsets[index]
			if offset <= u64(len(region)) && 8 <= u64(len(region)) - offset {
				store(region, offset, call.places[index].count)
			}
		}
	}
}

// Return_Problem: what tables_return found wrong in the answer of the callee.
Return_Problem :: enum u32 {
	None            = 0, // The answer is good: the records are copied.
	Count_Smaller   = 1, // An Append table: the callee gave a count smaller than the count on entry.
	Bad_Region      = 2, // The argument record is not in the call region.
	Bad_Description = 3, // The record of a table parameter has no valid description.
}

// tables_return copies the answer of the callee back into the memory of
// the caller: the records 0 ..< count of a Change table, and the records
// count ..< min(new count, capacity) of an Append table, whose count it
// sets to the new count. The caller never writes its memory at or after
// the capacity. offset is the offset of the argument record that encode
// gave. A memory object needs no copy: the callee wrote the memory of the
// caller. It checks each answer first, then copies: on a problem, parameter
// is its number, from 1, and no count and no record of the caller changes:
// the caller never keeps half of an answer.
tables_return :: proc "contextless" (file: []u8, function: module.Function, arguments: []Argument, region: []u8, offset: u64) -> (problem: Return_Problem, parameter: int) {
	return tables_return_of(file, function, arguments, region, offset, 0)
}

// error_details_return copies back the table of error details of an export
// that failed (docs/MODULE_CONTRACT.md, section 8, "The table of error
// details"), and no other table: the error record and the details are one
// answer, and the other tables of a failed call stay as they were. It has
// the checks of tables_return. An export with no table of error details:
// nothing to do.
error_details_return :: proc "contextless" (file: []u8, function: module.Function, arguments: []Argument, region: []u8, offset: u64) -> (problem: Return_Problem, parameter: int) {
	index, has_details := module.error_details_parameter(file, function)
	if !has_details {
		return .None, 0
	}
	return tables_return_of(file, function, arguments, region, offset, index + 1)
}

// tables_return_of is tables_return for each table (only_parameter 0), or
// for the parameter only_parameter only, from 1.
@(private)
tables_return_of :: proc "contextless" (file: []u8, function: module.Function, arguments: []Argument, region: []u8, offset: u64, only_parameter: int) -> (problem: Return_Problem, parameter: int) {
	function := function
	count_given_by_callee: [module.PARAMETER_CAPACITY]u64
	for pass in 0 ..< 2 {
		field := offset
		for word, index in function.parameters[:min(int(function.parameter_count), len(arguments))] {
			if module.parameter_optional(function, index) {
				field += 8
			}
			defer field += field_size(word)
			direction, direction_ok := module.direction_of_word(function.parameter_directions[index])
			if !is_table_or_bytes(word) || !direction_ok || direction == .Read || (only_parameter != 0 && index + 1 != only_parameter) {
				continue
			}
			argument := &arguments[index].table
			size, _, ok := table_record(file, word, function.parameter_details[index])
			if !ok {
				return .Bad_Description, index + 1
			}
			capacity := u64(len(argument.records)) / size
			if pass == 0 {
				if direction == .Append {
					count_offset := field + u64(offset_of(Table_Field, count))
					if count_offset > u64(len(region)) || 8 > u64(len(region)) - count_offset {
						return .Bad_Region, index + 1
					}
					count_given_by_callee[index] = load(region, count_offset, u64)
					if count_given_by_callee[index] < argument.count {
						return .Count_Smaller, index + 1
					}
				}
				continue
			}
			if direction == .Change {
				if argument.memory_handle == 0 {
					intrinsics.mem_copy_non_overlapping(raw_data(argument.records), raw_data(region[argument.region_start:]), int(argument.count * size))
				}
				continue
			}
			if argument.memory_handle == 0 {
				// The records that came: from min(count on entry, capacity) to
				// min(new count, capacity); none when the count on entry was
				// at or over the capacity.
				first_record := min(argument.count, capacity)
				kept_records := min(count_given_by_callee[index], capacity)
				intrinsics.mem_copy_non_overlapping(raw_data(argument.records[first_record * size:]), raw_data(region[argument.region_start:]), int((kept_records - first_record) * size))
			}
			argument.count = count_given_by_callee[index]
		}
	}
	return .None, 0
}

// Missing_Room: the table argument that does not fit in the call region, for
// the sentence of the caller.
Missing_Room :: struct {
	parameter: int, // From 1. 0: each table fits.
	needed:    u64, // The bytes that its records need.
	free:      u64, // The bytes of the call region that were free for it.
}

// room_missing gives the first table argument that does not fit in a call
// region of `region_size` bytes, after the argument record and the
// arguments before it. Call it when encode refused, to say why.
room_missing :: proc "contextless" (file: []u8, function: module.Function, arguments: []Argument, region_size: u64) -> (missing: Missing_Room) {
	function := function
	next := record_size(function) or_else 0
	for word, index in function.parameters[:min(int(function.parameter_count), len(arguments))] {
		// A byte that names no type: encode refused it already, and no table
		// after it is measured.
		type, type_ok := module.type_of_word(word)
		if !type_ok {
			return {}
		}
		// An absent optional parameter writes no bytes past the argument record.
		if module.parameter_optional(function, index) && arguments[index].presence != .Given {
			continue
		}
		switch type {
		case .None, .Integer, .Handle, .Enum, .Enum_Set:
			// The field of the argument record holds the whole value.
		case .Text:
			next += u64(len(arguments[index].text))
		case .Record:
			next = (next + 7) &~ 7 + u64(len(arguments[index].record))
		case .Table, .Bytes:
			argument := arguments[index].table
			if argument.memory_handle != 0 {
				continue
			}
			size, _, ok := table_record(file, word, function.parameter_details[index])
			if !ok {
				continue
			}
			direction, direction_ok := module.direction_of_word(function.parameter_directions[index])
			if !direction_ok {
				continue
			}
			capacity := u64(len(argument.records)) / size
			records_in_region := direction == .Append ? capacity - min(argument.count, capacity) : argument.count
			next = (next + 7) &~ 7
			free := next < region_size ? region_size - next : 0
			if records_in_region > free / size {
				return {parameter = index + 1, needed = records_in_region * size, free = free}
			}
			next += records_in_region * size
		}
	}
	return {}
}
