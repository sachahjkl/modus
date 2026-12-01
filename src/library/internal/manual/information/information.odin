package information

import "modus:contract/cut_mark"
import module "modus:contract/module"
import op "modus:contract/operation"
import "modus:system"

// The modules that a process can see, and the replacements of the
// machine. Today: the boot image that the process was granted
// (system.GRANT_IMAGE), and the records of the replacement table
// (system.GRANT_REPLACEMENTS, system.replacements_read). A module store
// gives the same functions another source later. The zero value is a
// catalog with no module and no replacement.
Catalog :: struct {
	image:        []u8, // The files, in the form of the boot image.
	replacements: []module.Replacement, // The replacements of the machine.
}

// replacement_of gives the module that a loader gives in place of an
// import that names a hash, on this machine. ok is false: no replacement.
replacement_of :: proc "contextless" (catalog: Catalog, hash: [32]u8) -> (to: [32]u8, ok: bool) {
	for item in catalog.replacements {
		if item.from == hash {
			return item.to, true
		}
	}
	return {}, false
}

// An item of the catalog: a name, a hash, and the file. The file is empty
// when the catalog names bytes outside itself.
Item :: struct {
	name: string, // The name of the entry of the catalog.
	hash: [32]u8, // The hash that the entry states.
	file: []u8, // The bytes of the file. Empty: the entry names bytes outside the catalog.
}

// item gives item `index` of the catalog, from 0. ok is false after the
// last one.
item :: proc "contextless" (catalog: Catalog, index: int) -> (found: Item, ok: bool) {
	entries := system.image_entries(catalog.image)
	if index < 0 || index >= len(entries) {
		return {}, false
	}
	entry := &entries[index]
	found = {name = system.name_of(entry.name[:]), hash = entry.hash}
	if entry.offset <= u64(len(catalog.image)) && entry.size <= u64(len(catalog.image)) - entry.offset {
		found.file = catalog.image[entry.offset:][:entry.size]
	}
	return found, true
}

// find gives the module of the catalog with a name. The name can also be
// the hash of the module, in hexadecimal: 64 digits. problem: No_Module, or
// what check found in the file.
find :: proc "contextless" (catalog: Catalog, name: string) -> (found: Item, problem: Problem) {
	hash, is_hash := hash_parse(name)
	for index := 0; ; index += 1 {
		candidate, ok := item(catalog, index)
		if !ok {
			return {}, {kind = .No_Module}
		}
		if is_hash ? candidate.hash == hash : candidate.name == name {
			return candidate, check(candidate.file)
		}
	}
}

// find_hash gives the module of the catalog with a hash. ok is false when
// the catalog has none.
find_hash :: proc "contextless" (catalog: Catalog, hash: [32]u8) -> (found: Item, ok: bool) {
	for index := 0; ; index += 1 {
		found = item(catalog, index) or_return
		if found.hash == hash {
			return found, true
		}
	}
}

// hash_parse reads a hash in hexadecimal: 64 digits, small letters.
hash_parse :: proc "contextless" (text: string) -> (hash: [32]u8, ok: bool) {
	if len(text) != 64 {
		return {}, false
	}
	for i in 0 ..< 64 {
		c := text[i]
		digit: u8
		switch c {
		case '0' ..= '9':
			digit = c - '0'
		case 'a' ..= 'f':
			digit = c - 'a' + 10
		case:
			return {}, false
		}
		hash[i / 2] |= i % 2 == 0 ? digit << 4 : digit
	}
	return hash, true
}

// hash_text writes a hash in hexadecimal: 64 digits.
hash_text :: proc "contextless" (hash: [32]u8, into: ^[64]u8) {
	digits := system.HEX_DIGITS
	for b, index in hash {
		into[2 * index], into[2 * index + 1] = digits[b >> 4], digits[b & 0xF]
	}
}

// text_put writes a text in a Text field. A text longer than the field
// ends with the cut mark and the count of the missing bytes, after a whole
// character (modus:contract/cut_mark); the bytes after it are zero.
text_put :: proc "contextless" (field: []u8, text: string) {
	for &b in field {
		b = 0
	}
	count := copy(field, text)
	_, _, _ = cut_mark.apply(field, count, len(text) - count)
}

// described_export says if export `index` has a description that a caller
// can call: each export but the entry, with a name.
described_export :: proc "contextless" (file: []u8, index: u32) -> (function: module.Function, ok: bool) {
	head, _ := module.header(file)
	function = module.function(file, index) or_return
	return function, index != head.entry_export && function.name_count != 0
}

// modules fills one row for each module of the catalog: its name, its
// hash, its sizes, what it has, and its first problem. A malformed module
// has a row too: the fields `problem`, `place`, `index` and `offset` say
// where it breaks a rule, and its counts are 0.
// count is the count of modules: the rows that fit are written.
modules :: proc "contextless" (catalog: Catalog, rows: []Module) -> (count: int) {
	for index := 0; ; index += 1 {
		found := item(catalog, index) or_break
		if count < len(rows) {
			module_row(found, &rows[count])
		}
		count += 1
	}
	return count
}

// module_row fills the row of one module.
module_row :: proc "contextless" (found: Item, row: ^Module) {
	row^ = {}
	text_put(row.name[:], found.name)
	hash_text(found.hash, &row.hash)
	row.file = i64(len(found.file))
	problem := check(found.file)
	if problem.kind != .None {
		text_put(row.problem[:], problem_names[problem.kind])
		text_put(row.place[:], table_names[problem.table])
		row.index, row.offset = i64(problem.index), i64(problem.offset)
		return
	}
	file := found.file
	head, _ := module.header(file)
	for index in 1 ..< module.count(file, .Segments) {
		segment, _ := module.record(file, .Segments, index, module.Segment)
		switch {
		case .Execute in segment.flags:
			row.code += i64(segment.memory_size)
		case .Write not_in segment.flags || .Read_Only_After_Load in segment.flags:
			row.constants += i64(segment.memory_size)
		case:
			row.data += i64(segment.file_size)
			row.zero += i64(segment.memory_size - segment.file_size)
		}
	}
	row.entry = i64(head.entry_export != 0)
	for index in 1 ..< module.count(file, .Exports) {
		_, described := described_export(file, index)
		row.exports += i64(described)
	}
	row.imports = i64(max(module.count(file, .Imports), 1) - 1)
	row.records = i64(max(module.count(file, .Records), 1) - 1)
}

// exports fills one row for each export with a description of a module,
// by name or by hash. With the name "", it fills the rows of each module of
// the catalog that has no problem. problem: the named module is not in the
// catalog, or is malformed; then count is 0.
exports :: proc "contextless" (catalog: Catalog, name: string, rows: []Export) -> (count: int, problem: Problem) {
	return export_rows(catalog, name, {}, rows)
}

// exporters fills the rows of the exports, in each module of the catalog,
// that have a name. The answer to "which modules export this function".
exporters :: proc "contextless" (catalog: Catalog, export: string, rows: []Export) -> (count: int) {
	count, _ = export_rows(catalog, "", {name = export}, rows)
	return count
}

// described fills the rows of the exports, in each module of the catalog,
// whose help or documentation text holds a text: "which modules export a
// function that does this". The comparison is exact, byte by byte.
described :: proc "contextless" (catalog: Catalog, words: string, rows: []Export) -> (count: int) {
	count, _ = export_rows(catalog, "", {words = words}, rows)
	return count
}

// handles fills the rows of the exports, in each module of the catalog,
// that take a handle with a right: in a Handle parameter, or in a Handle
// field of a Record parameter. No export gives a handle: a result has no
// Handle (docs/MODULE_CONTRACT.md, section 4).
handles :: proc "contextless" (catalog: Catalog, right: op.Right, rows: []Export) -> (count: int) {
	count, _ = export_rows(catalog, "", {right = right, by_right = true}, rows)
	return count
}

// What an export must have to be a row.
@(private)
Export_Filter :: struct {
	name:     string, // Not empty: only the export with this name.
	words:    string, // Not empty: only the exports whose help holds these words.
	right:    op.Right, // With by_right: only the exports that take a handle with this right.
	by_right: bool, // `right` filters.
}

// export_rows writes the rows of the exports of one module (`name`) or of
// each module of the catalog, that pass the filter.
@(private)
export_rows :: proc "contextless" (catalog: Catalog, name: string, filter: Export_Filter, rows: []Export) -> (count: int, problem: Problem) {
	if name != "" {
		found: Item
		found, problem = find(catalog, name)
		if problem.kind != .None {
			return 0, problem
		}
		return module_exports(found, filter, rows, 0), {}
	}
	for index := 0; ; index += 1 {
		found := item(catalog, index) or_break
		if check(found.file).kind == .None {
			count = module_exports(found, filter, rows, count)
		}
	}
	return count, {}
}

// module_exports adds the rows of the exports of one module that pass the
// filter, after `count` rows. It gives the new count.
@(private)
module_exports :: proc "contextless" (found: Item, filter: Export_Filter, rows: []Export, count: int) -> int {
	count := count
	file := found.file
	for index in 1 ..< module.count(file, .Exports) {
		function := described_export(file, index) or_continue
		if filter.name != "" && module.string_at(file, function.name_offset, function.name_count) != filter.name {
			continue
		}
		if filter.words != "" && !contains(module.string_at(file, function.about_offset, function.about_count), filter.words) && !contains(module.string_at(file, function.text_offset, function.text_count), filter.words) {
			continue
		}
		rights := rights_of(file, function)
		if filter.by_right && filter.right not_in rights {
			continue
		}
		if count < len(rows) {
			export_row(found, index, function, rights, &rows[count])
		}
		count += 1
	}
	return count
}

// rights_of gives the rights that an export asks of the handles that it
// takes: each Handle parameter, and each Handle field of a Record parameter.
rights_of :: proc "contextless" (file: []u8, function: module.Function) -> (rights: op.Rights) {
	function := function
	for word, number in function.parameters[:min(int(function.parameter_count), module.PARAMETER_CAPACITY)] {
		// A byte that names no type asks no right: the check of the file
		// refuses it.
		type := module.type_of_word(word) or_continue
		switch type {
		case .None, .Integer, .Text, .Table, .Bytes, .Enum, .Enum_Set:
			// No handle: the parameter asks no right.
		case .Handle:
			rights += transmute(op.Rights)function.parameter_details[number]
		case .Record:
			described := module.record_type(file, function.parameter_details[number]) or_continue
			for field in 0 ..< described.field_count {
				item := module.field(file, described, field) or_continue
				if item.type == u8(module.Type.Handle) {
					rights += transmute(op.Rights)item.detail
				}
			}
		}
	}
	return rights
}

@(rodata)
result_names := [module.Type]string {
	.None     = "",
	.Integer  = "Integer",
	.Text     = "Text",
	.Record   = "Record",
	.Handle   = "Handle",
	.Table    = "Table",
	.Bytes    = "Bytes",
	.Enum     = "Enum",
	.Enum_Set = "Enum_Set",
}

@(private)
export_row :: proc "contextless" (found: Item, index: u32, function: module.Function, rights: op.Rights, row: ^Export) {
	row^ = {}
	file := found.file
	text_put(row.module[:], found.name)
	text_put(row.name[:], module.string_at(file, function.name_offset, function.name_count))
	row.number = i64(index)
	row.parameters = i64(function.parameter_count)
	// A byte that names no type has no name: "?", as the signature writes it.
	result_type, result_ok := module.function_result_type(function)
	text_put(row.result[:], result_ok ? result_names[result_type] : "?")
	buffer: [256]u8
	writer := system.Writer {
		buffer = buffer[:],
	}
	system.write_rights(&writer, rights, " ")
	text_put(row.rights[:], system.written(&writer))
	system.writer_reset(&writer)
	signature_write(&writer, file, function)
	text_put(row.signature[:], system.written(&writer))
}

// signature_write writes the description of an export as one line:
// "name(parameter: Type, ...) -> Type".
signature_write :: proc "contextless" (writer: ^system.Writer, file: []u8, function: module.Function) {
	function := function
	system.write_part(writer, module.string_at(file, function.name_offset, function.name_count))
	system.write_part(writer, "(")
	for word, parameter in function.parameters[:min(int(function.parameter_count), module.PARAMETER_CAPACITY)] {
		system.write_part(writer, parameter > 0 ? ", " : "")
		system.write_part(writer, module.string_at(file, function.parameter_names[parameter], u32(function.parameter_name_counts[parameter])))
		system.write_part(writer, ": ")
		system.write_parameter_type_word(writer, file, word, function.parameter_details[parameter], function.parameter_directions[parameter])
	}
	system.write_part(writer, ")")
	if function.result != u8(module.Type.None) {
		system.write_part(writer, " -> ")
		system.write_type_word(writer, file, function.result, function.result_detail)
	}
}

// export_text gives the documentation text of an export: bytes of the file,
// with no copy. It is empty when the export has no description.
export_text :: proc "contextless" (file: []u8, index: u32) -> string {
	function, ok := described_export(file, index)
	if !ok {
		return ""
	}
	return module.string_at(file, function.text_offset, function.text_count)
}

// imports fills one row for each import of a module, by name or by hash.
// With the name "", it fills the rows of each module of the catalog that
// has no problem.
imports :: proc "contextless" (catalog: Catalog, name: string, rows: []Import) -> (count: int, problem: Problem) {
	if name != "" {
		found: Item
		found, problem = find(catalog, name)
		if problem.kind != .None {
			return 0, problem
		}
		return module_imports(catalog, found, false, {}, rows, 0), {}
	}
	for index := 0; ; index += 1 {
		found := item(catalog, index) or_break
		if check(found.file).kind == .None {
			count = module_imports(catalog, found, false, {}, rows, count)
		}
	}
	return count, {}
}

// importers fills the rows of the imports, in each module of the catalog,
// that name a hash, or that a replacement of the machine changes to that
// hash: "who imports this module". A module that imports it two times has
// two rows. The field `replacement` of a row says which imports a
// replacement gives.
importers :: proc "contextless" (catalog: Catalog, hash: [32]u8, rows: []Import) -> (count: int) {
	for index := 0; ; index += 1 {
		found := item(catalog, index) or_break
		if check(found.file).kind == .None {
			count = module_imports(catalog, found, true, hash, rows, count)
		}
	}
	return count
}

@(private)
module_imports :: proc "contextless" (catalog: Catalog, found: Item, by_hash: bool, hash: [32]u8, rows: []Import, count: int) -> int {
	count := count
	file := found.file
	for index in 1 ..< module.count(file, .Imports) {
		imported, _ := module.record(file, .Imports, index, module.Import)
		replaced, has_replacement := replacement_of(catalog, imported.hash)
		if by_hash && imported.hash != hash && !(has_replacement && replaced == hash) {
			continue
		}
		if count < len(rows) {
			row := &rows[count]
			row^ = {number = i64(index)}
			text_put(row.module[:], found.name)
			hash_text(imported.hash, &row.hash)
			if target, known := find_hash(catalog, imported.hash); known {
				text_put(row.name[:], target.name)
			}
			if has_replacement {
				text_put(row.replacement[:], name_of_hash(catalog, replaced))
			}
			for import_slot_index in 1 ..< module.count(file, .Import_Slots) {
				import_slot, _ := module.record(file, .Import_Slots, import_slot_index, module.Import_Slot)
				row.import_slots += i64(import_slot.import_index == index)
			}
		}
		count += 1
	}
	return count
}

// import_slots fills one row for each import slot of a module, by name or by hash: the
// export of an import that the import slot receives. The name of the export comes
// from the imported module, when the catalog has it.
import_slots :: proc "contextless" (catalog: Catalog, name: string, rows: []Import_Slot) -> (count: int, problem: Problem) {
	found: Item
	found, problem = find(catalog, name)
	if problem.kind != .None {
		return 0, problem
	}
	file := found.file
	for index in 1 ..< module.count(file, .Import_Slots) {
		import_slot, _ := module.record(file, .Import_Slots, index, module.Import_Slot)
		if count < len(rows) {
			row := &rows[count]
			row^ = {number = i64(index), import_index = i64(import_slot.import_index), export_index = i64(import_slot.export_index)}
			text_put(row.module[:], found.name)
			imported, _ := module.record(file, .Imports, import_slot.import_index, module.Import)
			if target, known := find_hash(catalog, imported.hash); known && check(target.file).kind == .None {
				text_put(row.target[:], target.name)
				if function, described := module.function(target.file, import_slot.export_index); described {
					text_put(row.name[:], module.string_at(target.file, function.name_offset, function.name_count))
				}
			}
		}
		count += 1
	}
	return count, {}
}

@(rodata)
segment_kinds := [4]string{"code", "constants", "constants after load", "data"}

// segments fills one row for each segment of a module, by name or by hash.
segments :: proc "contextless" (catalog: Catalog, name: string, rows: []Segment) -> (count: int, problem: Problem) {
	found: Item
	found, problem = find(catalog, name)
	if problem.kind != .None {
		return 0, problem
	}
	file := found.file
	for index in 1 ..< module.count(file, .Segments) {
		segment, _ := module.record(file, .Segments, index, module.Segment)
		if count < len(rows) {
			row := &rows[count]
			row^ = {number = i64(index), memory_offset = i64(segment.memory_offset), memory_size = i64(segment.memory_size), file_offset = i64(segment.file_offset), file_size = i64(segment.file_size)}
			text_put(row.module[:], found.name)
			kind := 3
			switch {
			case .Execute in segment.flags:
				kind = 0
			case .Read_Only_After_Load in segment.flags:
				kind = 2
			case .Write not_in segment.flags:
				kind = 1
			}
			text_put(row.kind[:], segment_kinds[kind])
		}
		count += 1
	}
	return count, {}
}

// The field writer of a row holds each word of op.module_writer_name.
#assert(size_of(Running) - offset_of(Running, writer) == op.MODULE_WRITER_NAME_CAPACITY)

// running fills one row for each module that runs in a process: the
// module records that each loader gave to the kernel (operation
// Process_Module), with the hash that a replacement changed and the module
// writer of each record (the starter or the process itself). The kernel
// gives them to a holder of the machine with the right Inspect: a process
// sees what runs only with that grant, because a process sees no other
// process. The kernel has the
// records of each process, also of processes that the root service did not
// start. problem: Refused, with the status of the kernel.
running :: proc "contextless" (machine: system.Handle, catalog: Catalog, rows: []Running) -> (count: int, problem: Problem) {
	slots: u64
	if slots, problem = process_slots(machine); problem.kind != .None {
		return 0, problem
	}
	for slot in 1 ..< slots {
		process: op.Process_Report
		modules: op.Module_Report
		runs: bool
		if runs, problem = process_modules(machine, slot, &process, &modules); problem.kind != .None {
			return count, problem
		}
		if !runs {
			continue
		}
		for record in modules.modules[:min(modules.count, op.PROCESS_MODULE_CAPACITY)] {
			if count < len(rows) {
				row := &rows[count]
				row^ = {slot = i64(slot), base = i64(record.base), size = i64(record.size)}
				text_put(row.process[:], system.name_of(process.name[:]))
				if found, known := find_hash(catalog, record.hash); known {
					text_put(row.module[:], found.name)
				}
				hash_text(record.hash, &row.hash)
				if record.replaces != {} {
					hash_text(record.replaces, &row.replaces)
				}
				// The kernel writes the word. A word that names no writer
				// gives an empty writer and a line: the row never says who
				// made a claim that no kernel marked.
				if writer, writer_ok := op.module_writer_of_word(record.writer); writer_ok {
					text_put(row.writer[:], op.module_writer_name(writer))
				} else {
					system.log(.Info, "information: the module record at ", record.base, " of the process slot ", slot, " has the writer word ", record.writer, ", which names no writer")
				}
			}
			count += 1
		}
	}
	return count, {}
}

// process_slots gives the count of process slots of the machine. problem:
// Refused, with the status of the kernel.
@(private)
process_slots :: proc "contextless" (machine: system.Handle) -> (slots: u64, problem: Problem) {
	report: op.System_Report
	if _, status := system.call(.Inspect, u64(machine), u64(op.Inspect_Kind.System), 0, u64(uintptr(&report)), size_of(report)); status != .Succeeded {
		return 0, {kind = .Refused, value = u64(status)}
	}
	return u64(report.process_slots), {}
}

// process_modules reads the report and the module records of the process
// of a slot. runs is false for an empty slot and for a stopped process: a
// stopped process runs no module.
@(private)
process_modules :: proc "contextless" (machine: system.Handle, slot: u64, process: ^op.Process_Report, modules: ^op.Module_Report) -> (runs: bool, problem: Problem) {
	process^ = {}
	modules^ = {}
	system.call(.Inspect, u64(machine), u64(op.Inspect_Kind.Process), slot, u64(uintptr(process)), size_of(process^))
	if process.state == .None || process.state == .Stopped {
		return false, {}
	}
	if _, status := system.call(.Inspect, u64(machine), u64(op.Inspect_Kind.Modules), slot, u64(uintptr(modules)), size_of(modules^)); status != .Succeeded {
		return false, {kind = .Refused, value = u64(status)}
	}
	return true, {}
}

// edges fills one row for each import edge of each process that runs (see
// Edge): the module records of the kernel, as running() reads them, and
// the imports of the module files of the catalog. It is the graph of the
// modules as it runs now: which process holds which module, who imports
// it, and which replacement put it there. problem: Refused, with the
// status of the kernel.
edges :: proc "contextless" (machine: system.Handle, catalog: Catalog, rows: []Edge) -> (count: int, problem: Problem) {
	slots: u64
	if slots, problem = process_slots(machine); problem.kind != .None {
		return 0, problem
	}
	for slot in 1 ..< slots {
		process: op.Process_Report
		modules: op.Module_Report
		runs: bool
		if runs, problem = process_modules(machine, slot, &process, &modules); problem.kind != .None {
			return count, problem
		}
		if !runs {
			continue
		}
		count = process_edges(catalog, system.name_of(process.name[:]), i64(slot), modules.modules[:min(modules.count, op.PROCESS_MODULE_CAPACITY)], rows, count)
	}
	return count, {}
}

// process_edges adds the rows of the edges of one process after `count`
// rows, and gives the new count. A module record is what the loader of the
// process asserted to the kernel; the imports come from the module files of
// the catalog, each file checked before its tables are read.
//
// The rule of an edge: module A of the process imports module B of the
// process when an import of A holds the hash that B replaces, or holds the
// hash of B and no module of the process replaces that hash. A loader gives
// a replacement in place of each import of the replaced hash, so the second
// part keeps a module that the process loaded by its name (a replacement
// does not apply to it) from taking the edges of its replacement. A module
// that imports B twice gives one row.
process_edges :: proc "contextless" (catalog: Catalog, process: string, slot: i64, records: []op.Module_Record, rows: []Edge, count: int) -> int {
	count := count
	for record in records {
		if record.size == 0 {
			continue
		}
		replaced_in_process := false
		for other in records {
			replaced_in_process ||= other.size != 0 && other.replaces != {} && other.replaces == record.hash
		}
		importer_count := 0
		for importer in records {
			if importer.size == 0 {
				continue
			}
			found, known := find_hash(catalog, importer.hash)
			if !known || check(found.file).kind != .None {
				continue
			}
			for index in 1 ..< module.count(found.file, .Imports) {
				imported, _ := module.record(found.file, .Imports, index, module.Import)
				through_replacement := record.replaces != {} && imported.hash == record.replaces
				direct := imported.hash == record.hash && !replaced_in_process
				if !through_replacement && !direct {
					continue
				}
				if count < len(rows) {
					edge_row(catalog, process, slot, record, importer.hash, true, &rows[count])
				}
				count += 1
				importer_count += 1
				break
			}
		}
		if importer_count == 0 {
			if count < len(rows) {
				edge_row(catalog, process, slot, record, {}, false, &rows[count])
			}
			count += 1
		}
	}
	return count
}

@(private)
edge_row :: proc "contextless" (catalog: Catalog, process: string, slot: i64, record: op.Module_Record, importer: [32]u8, imported: bool, row: ^Edge) {
	row^ = {slot = slot}
	text_put(row.process[:], process)
	module_name_put(catalog, record.hash, row.module[:])
	hash_text(record.hash, &row.hash)
	if imported {
		module_name_put(catalog, importer, row.imported_by[:])
	}
	if record.replaces != {} {
		module_name_put(catalog, record.replaces, row.replaces[:])
	}
}

// module_name_put writes the name of a module of the catalog in a field,
// or the first 16 digits of its hash when the catalog has no module with
// this hash: the field of a module that exists is never empty, and empty
// keeps its one meaning, "none".
@(private)
module_name_put :: proc "contextless" (catalog: Catalog, hash: [32]u8, field: []u8) {
	if name := name_of_hash(catalog, hash); name != "" {
		text_put(field, name)
		return
	}
	digits: [64]u8
	hash_text(hash, &digits)
	text_put(field, string(digits[:16]))
}

// replacements fills one row for each record of the replacement table of
// the catalog: where an import names `from`, a loader gives `to`.
replacements :: proc "contextless" (catalog: Catalog, rows: []Replacement) -> (count: int) {
	for item in catalog.replacements {
		if count < len(rows) {
			row := &rows[count]
			row^ = {}
			text_put(row.from[:], name_of_hash(catalog, item.from))
			hash_text(item.from, &row.from_hash)
			text_put(row.to[:], name_of_hash(catalog, item.to))
			hash_text(item.to, &row.to_hash)
		}
		count += 1
	}
	return count
}

// name_of_hash gives the name of a module of the catalog, or "" when the
// catalog has no module with this hash.
name_of_hash :: proc "contextless" (catalog: Catalog, hash: [32]u8) -> string {
	found, known := find_hash(catalog, hash)
	return known ? found.name : ""
}

// padded_write writes a text, then the spaces that make it one character
// wider than `width`, for a column of a table of the page. It stops at the
// first byte that the writer drops: a full buffer takes no more space, so
// a loop on the count alone would never end.
padded_write :: proc "contextless" (writer: ^system.Writer, text: string, width: int) {
	system.write_part(writer, text)
	for writer.count < width + 1 && writer.dropped == 0 && !writer.marked {
		system.write_part(writer, " ")
	}
}

// contains says if a text holds another text.
contains :: proc "contextless" (text, part: string) -> bool {
	if len(part) > len(text) {
		return false
	}
	for start in 0 ..= len(text) - len(part) {
		if text[start:][:len(part)] == part {
			return true
		}
	}
	return false
}