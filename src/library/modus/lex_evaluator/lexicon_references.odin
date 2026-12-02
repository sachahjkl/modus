// The declarations of one evaluation: the lexicon at the root and each
// lexicon that it reaches through an input or declaration(…), with the
// binding of inputs, of the input names and of the pins of each, and the
// outputs of a lexicon as the value of a reference
// (src/md/features/lexicon_inputs.md, "The evaluation of a declaration
// reference").
package lex_evaluator

import "modus:contract/blake3"
import "modus:contract/declaration_eval"
import "modus:contract/lexicon_metadata"
import "modus:lex_parser"

// The declaration of a chunk that no lexicon text holds: a binding of the
// caller, or a pins.lex.
NO_DECLARATION :: -1

// The file of a lexicon in its tree, and of the pins beside it.
LEXICON_FILE_NAME :: "lexicon.lex"
PINS_FILE_NAME :: "pins.lex"

// The name of the evaluation that the text of the record inputs of a
// declaration calls for each field; no other text can call it.
INPUT_VALUE_COMMAND :: "input_value"

// The detail of a refusal of the name catalog in a declaration: it says
// where the catalog of a declaration comes from.
CATALOG_REFUSAL_DETAIL :: "catalog: a declaration reads the catalog of an input, modus.catalog, with modus = github(\"sachahjkl/modus\", ...) in its inputs"
// The details of refusals of the removed machine-table names follow and keys.
FOLLOW_REFUSAL_DETAIL :: "follow: a declaration pins its inputs with github(...), git(...), archive(...) or declaration(...) in its file"
KEYS_REFUSAL_DETAIL :: "keys: a declaration writes its publisher key in the file beside its input, not from a machine table"

// An input with one of these names gives the name two meanings in one
// file: the names of the evaluation, and inputs, the record of the inputs.
@(rodata)
RESERVED_INPUT_NAMES := [?]string {
	"lexicon", "plan", "declaration", "github", "git", "archive", "github_release",
	"here", "import", "module", "recipe", "linux_build", "store", "map", "inputs",
	"subtree", "entries", "field", "module_build", "described",
}

// x.inputs and x.source of a reference are no outputs, and x.outputs is
// refused, so no output has these names.
@(rodata)
RESERVED_OUTPUT_NAMES := [?]string{"inputs", "source", "outputs"}

// The progress of one lazy step of a declaration, so that a step that its
// own computation reaches again stops with Cycle_Detected.
Step_State :: enum u8 {
	Not_Started = 0,
	Running     = 1,
	Done        = 2,
}

// One declaration of the evaluation.
Declaration_Entry :: struct {
	// false for the root, whose files are in the folder of the loader.
	in_tree:             bool,
	has_tree:            bool,
	tree:                blake3.Hash,
	loaded:              Step_State,
	// The chunk of the text of the lexicon: only that text reads the names
	// of its inputs; a file that it imports reads its tree, not its names.
	text_chunk:          u16,
	// The value of the text of the declaration: a Lexicon_Value for a lexicon.
	lexicon:             Value,
	inputs_checked:      bool,
	outputs:             Value,
	outputs_state:       Step_State,
	pins:                Value,
	pins_state:          Step_State,
	inputs_record:       Value,
	inputs_record_state: Step_State,
	inputs_record_chunk: u16,
	// The overrides of the inputs of this reference, in ws.overrides, in
	// order: a parent adds its own after those that it was given.
	override_first:      int,
	override_count:      int,
}

// One input override of a declaration reference: the value of the input
// name, a thunk of the text of the with that gave it, forced when the
// input is read (src/md/features/lexicon_inputs.md, "The override").
Override_Entry :: struct {
	name:  lex_parser.Sym_Id,
	value: Thunk_Ref,
	place: lex_parser.Place,
}

// The value of one input of one declaration, computed once.
Input_Value_Entry :: struct {
	declaration: i16,
	name:        lex_parser.Sym_Id,
	state:       Step_State,
	value:       Value,
}

@(private)
decl_hash_text :: proc "contextless" (ws: ^Declaration_Workspace, hash: blake3.Hash) -> string {
	HEX :: "0123456789abcdef"
	hex := HEX
	buffer: [7 + 2 * blake3.HASH_SIZE]u8
	copy(buffer[:7], "blake3:")
	for value, index in hash {
		buffer[7 + 2 * index] = hex[value >> 4]
		buffer[7 + 2 * index + 1] = hex[value & 0x0F]
	}
	text, ok := text_arena_alloc(&ws.evaluation, string(buffer[:]))
	if !ok {
		return "blake3"
	}
	return value_text(&ws.evaluation, text)
}

// decl_chunk_declaration gives the declaration whose text the chunk holds.
@(private)
decl_chunk_declaration :: proc "contextless" (ws: ^Declaration_Workspace, chunk: u16) -> int {
	if int(chunk) >= len(ws.chunk_declarations) {
		return NO_DECLARATION
	}
	return int(ws.chunk_declarations[chunk])
}

@(private)
decl_chunk_set :: proc "contextless" (ws: ^Declaration_Workspace, chunk: int, declaration: int) {
	if chunk >= 0 && chunk < len(ws.chunk_declarations) {
		ws.chunk_declarations[chunk] = i16(declaration)
	}
}

@(private)
decl_declaration_add :: proc "contextless" (ws: ^Declaration_Workspace, entry: Declaration_Entry) -> (index: int, ok: bool) {
	if ws.declaration_count >= len(ws.declarations) {
		ws.exhausted = .Nodes
		decl_host_fail(ws, .Pool_Exhausted, "declarations", {})
		return 0, false
	}
	index = ws.declaration_count
	ws.declarations[index] = entry
	ws.declaration_count += 1
	return index, true
}

// decl_record_field_place gives the place of the field name of a record
// literal, or no place for another value.
@(private)
decl_record_field_place :: proc "contextless" (ws: ^Declaration_Workspace, record: Value, name: string) -> lex_parser.Place {
	eval := &ws.evaluation
	if record.kind != .Record_Literal || int(record.data) >= eval.record_count {
		return {}
	}
	literal := eval.records[int(record.data)]
	sym, interned := lex_parser.intern_lookup(&eval.interner, name)
	if !interned || int(literal.chunk_id) >= eval.chunk_count {
		return {}
	}
	// The description of a record literal is numbered in its chunk.
	chunk := &eval.chunks[literal.chunk_id]
	desc_index := int(chunk.rec_desc_start) + int(literal.desc_id)
	if desc_index >= eval.rec_desc_count {
		return {}
	}
	field, found := shape_lookup_sym(eval, literal.shape_id, sym)
	desc := eval.rec_descs[desc_index]
	tree := chunk.tree
	if !found || desc.shape_id != literal.shape_id || tree == nil {
		return {}
	}
	return lex_parser.node_place(tree, eval.rec_field_nodes[int(desc.nodes_start) + field])
}

// decl_lazy_field forces the field name of a lazy record, and tells a field
// that the record does not have from a refusal.
@(private)
decl_lazy_field :: proc "contextless" (ws: ^Declaration_Workspace, record: Value, name: string) -> (value: Value, present: bool, ok: bool) {
	eval := &ws.evaluation
	if !is_lazy_record(record.kind) {
		return {}, false, true
	}
	sym, interned := lex_parser.intern_lookup(&eval.interner, name)
	if !interned {
		return {}, false, true
	}
	tref, found := lazy_record_lookup_thunk(eval, record, sym)
	if !found {
		return {}, false, true
	}
	value, ok = vm_force_thunk(eval, tref, 0, lex_parser.NO_NODE)
	return value, true, ok
}

// decl_shape_names gives the field names of a lazy record with no force.
@(private)
decl_shape_names :: proc "contextless" (ws: ^Declaration_Workspace, record: Value) -> []lex_parser.Sym_Id {
	eval := &ws.evaluation
	shape_id, ok := lazy_record_base_shape(eval, record)
	if !ok {
		return nil
	}
	shape := &eval.shapes[shape_id]
	return eval.shape_fields[int(shape.fields_off):int(shape.fields_off) + int(shape.field_count)]
}

// decl_inputs_literal gives the record inputs of the lexicon of a
// declaration, as its text writes it: input sources and declaration values.
// The first read refuses an input with a reserved name. A lexicon with no
// field inputs has no input.
@(private)
decl_inputs_literal :: proc "contextless" (ws: ^Declaration_Workspace, declaration: int) -> (record: Value, has_inputs: bool, ok: bool) {
	entry := &ws.declarations[declaration]
	if entry.lexicon.kind != .Lexicon_Value {
		return {}, false, true
	}
	record, has_inputs = decl_lazy_field(ws, entry.lexicon, "inputs") or_return
	if !has_inputs {
		return {}, false, true
	}
	if !is_lazy_record(record.kind) {
		decl_host_fail(ws, .Type_Error, "inputs", {})
		return {}, false, false
	}
	if !ws.declarations[declaration].inputs_checked {
		for sym in decl_shape_names(ws, record) {
			name := lex_parser.sym_text(&ws.evaluation.interner, sym)
			for reserved in RESERVED_INPUT_NAMES {
				if name == reserved {
					decl_host_fail(ws, .Input_Name_Reserved, name, decl_record_field_place(ws, record, name))
					return {}, false, false
				}
			}
		}
		ws.declarations[declaration].inputs_checked = true
	}
	return record, true, true
}

// decl_has_input tells whether the lexicon of a declaration has an input
// of that name, from the shape of its record inputs, with no force of a
// value.
@(private)
decl_has_input :: proc "contextless" (ws: ^Declaration_Workspace, declaration: int, name: string) -> (has: bool, ok: bool) {
	record, has_inputs := decl_inputs_literal(ws, declaration) or_return
	if !has_inputs {
		return false, true
	}
	for sym in decl_shape_names(ws, record) {
		if lex_parser.sym_text(&ws.evaluation.interner, sym) == name {
			return true, true
		}
	}
	return false, true
}

// decl_lexicon_check refuses a lexicon value whose inputs or outputs have a
// reserved name. It forces the two records, not their fields.
@(private)
decl_lexicon_check :: proc "contextless" (ws: ^Declaration_Workspace, lexicon: Value) -> bool {
	if lexicon.kind != .Lexicon_Value {
		return true
	}
	for index in 0 ..< ws.declaration_count {
		if ws.declarations[index].lexicon == lexicon {
			decl_inputs_literal(ws, index) or_return
			break
		}
	}
	outputs, has_outputs := decl_lazy_field(ws, lexicon, "outputs") or_return
	if has_outputs {
		decl_outputs_names_check(ws, outputs) or_return
	}
	return true
}

@(private)
decl_outputs_names_check :: proc "contextless" (ws: ^Declaration_Workspace, outputs: Value) -> bool {
	for sym in decl_shape_names(ws, outputs) {
		name := lex_parser.sym_text(&ws.evaluation.interner, sym)
		for reserved in RESERVED_OUTPUT_NAMES {
			if name == reserved {
				decl_host_fail(ws, .Output_Name_Reserved, name, decl_record_field_place(ws, outputs, name))
				return false
			}
		}
	}
	return true
}

// decl_pins gives the pins of a declaration: the value of the pins.lex
// beside its lexicon, or no value when it has none. The first read refuses a
// pin that names no input.
@(private)
decl_pins :: proc "contextless" (ws: ^Declaration_Workspace, declaration: int) -> (pins: Value, ok: bool) {
	switch ws.declarations[declaration].pins_state {
	case .Done:
		return ws.declarations[declaration].pins, true
	case .Running:
		decl_host_fail(ws, .Cycle_Detected, PINS_FILE_NAME, {})
		return {}, false
	case .Not_Started:
	}
	ws.declarations[declaration].pins_state = .Running
	entry := ws.declarations[declaration]
	value, lookup := decl_file_load(ws, entry.in_tree, entry.tree, PINS_FILE_NAME, NO_DECLARATION)
	switch lookup {
	case .Found:
	case .File_Absent:
		ws.declarations[declaration].pins_state = .Done
		ws.declarations[declaration].pins = {}
		return {}, true
	case .Tree_Absent:
		decl_host_fail(ws, .Tree_Absent, decl_hash_text(ws, ws.tree_absent), {})
		return {}, false
	}
	if refused(&ws.evaluation) || ws.host_failure_kind != .None {
		return {}, false
	}
	if !is_lazy_record(value.kind) {
		decl_host_fail(ws, .Type_Error, PINS_FILE_NAME, {})
		return {}, false
	}
	for sym in decl_shape_names(ws, value) {
		name := lex_parser.sym_text(&ws.evaluation.interner, sym)
		declared := decl_has_input(ws, declaration, name) or_return
		if !declared {
			decl_host_fail(ws, .Pin_Not_Declared, name, {})
			return {}, false
		}
	}
	ws.declarations[declaration].pins = value
	ws.declarations[declaration].pins_state = .Done
	return value, true
}

// decl_input_value gives the value of the input name of a declaration: a
// declaration value stays itself, and an input source becomes the
// declaration of its pin. Each input is computed once.
@(private)
decl_input_value :: proc "contextless" (ws: ^Declaration_Workspace, declaration: int, name: string) -> (value: Value, ok: bool) {
	eval := &ws.evaluation
	sym, interned := lex_parser.intern(&eval.interner, name)
	if !interned {
		decl_host_fail(ws, .Pool_Exhausted, name, {})
		return {}, false
	}
	slot := -1
	for index in 0 ..< ws.input_value_count {
		item := &ws.input_values[index]
		if int(item.declaration) == declaration && item.name == sym {
			slot = index
			break
		}
	}
	if slot >= 0 {
		switch ws.input_values[slot].state {
		case .Done:
			return ws.input_values[slot].value, true
		case .Running:
			decl_host_fail(ws, .Cycle_Detected, name, {})
			return {}, false
		case .Not_Started:
		}
	} else {
		if ws.input_value_count >= len(ws.input_values) {
			ws.exhausted = .Nodes
			decl_host_fail(ws, .Pool_Exhausted, "inputs", {})
			return {}, false
		}
		slot = ws.input_value_count
		ws.input_value_count += 1
		ws.input_values[slot] = {declaration = i16(declaration), name = sym}
	}
	ws.input_values[slot].state = .Running

	// An override of the reference replaces the source of its text; the
	// outermost, the last of the list, decides.
	entry := ws.declarations[declaration]
	for index := entry.override_count - 1; index >= 0; index -= 1 {
		override := ws.overrides[entry.override_first + index]
		if override.name != sym {
			continue
		}
		value = vm_force_thunk(eval, override.value, 0, lex_parser.NO_NODE) or_return
		if decl_reference_of_value(ws, value) < 0 {
			decl_host_fail(ws, .Type_Error, name, override.place)
			return {}, false
		}
		ws.input_values[slot].value = value
		ws.input_values[slot].state = .Done
		return value, true
	}

	inputs, has_inputs := decl_inputs_literal(ws, declaration) or_return
	place := decl_record_field_place(ws, inputs, name)
	source, present := decl_lazy_field(ws, inputs, name) or_return
	if !has_inputs || !present {
		decl_host_fail(ws, .Unknown_Name, name, {})
		return {}, false
	}
	if decl_reference_of_value(ws, source) >= 0 {
		value = source
	} else if decl_is_input_source(ws, source) {
		pins := decl_pins(ws, declaration) or_return
		pin, pinned := decl_lazy_field(ws, pins, name) or_return
		if !pinned {
			decl_host_fail(ws, .Input_Not_Pinned, name, place)
			return {}, false
		}
		tree_value, has_tree := decl_lazy_field(ws, pin, "tree") or_return
		tree, is_hash := hash_of(eval, tree_value)
		if !has_tree || tree_value.kind != .Hash || !is_hash {
			decl_host_fail(ws, .Type_Error, PINS_FILE_NAME, place)
			return {}, false
		}
		value = decl_reference(ws, tree, place) or_return
	} else {
		decl_host_fail(ws, .Type_Error, name, place)
		return {}, false
	}
	ws.input_values[slot].value = value
	ws.input_values[slot].state = .Done
	return value, true
}

// decl_inputs_record gives the record inputs of a declaration: one field
// for each input, whose value is the input value, forced when it is read.
// It is the text { name = input_value("name"), ... }, which no other text
// can write, so each field is a thunk of the evaluator.
@(private)
decl_inputs_record :: proc "contextless" (ws: ^Declaration_Workspace, declaration: int) -> (record: Value, ok: bool) {
	switch ws.declarations[declaration].inputs_record_state {
	case .Done:
		return ws.declarations[declaration].inputs_record, true
	case .Running:
		decl_host_fail(ws, .Cycle_Detected, "inputs", {})
		return {}, false
	case .Not_Started:
	}
	ws.declarations[declaration].inputs_record_state = .Running
	literal, has_inputs := decl_inputs_literal(ws, declaration) or_return
	eval := &ws.evaluation
	start := eval.text_used
	text_put :: proc "contextless" (eval: ^Evaluation, text: string) -> bool {
		if len(text) > len(eval.text_arena) - eval.text_used {
			return false
		}
		copy(eval.text_arena[eval.text_used:], text)
		eval.text_used += len(text)
		return true
	}
	fits := text_put(eval, "{")
	if has_inputs {
		for sym in decl_shape_names(ws, literal) {
			name := lex_parser.sym_text(&eval.interner, sym)
			fits = fits && text_put(eval, " ") && text_put(eval, name) && text_put(eval, " = " + INPUT_VALUE_COMMAND + "(\"") && text_put(eval, name) && text_put(eval, "\"),")
		}
	}
	fits = fits && text_put(eval, " }")
	if !fits {
		ws.exhausted = .Text
		decl_host_fail(ws, .Pool_Exhausted, "inputs", {})
		return {}, false
	}
	source := string(eval.text_arena[start:eval.text_used])
	ws.declarations[declaration].inputs_record_chunk = u16(eval.chunk_count)
	record = decl_load_source_into_chunk(ws, source, declaration) or_return
	ws.declarations[declaration].inputs_record = record
	ws.declarations[declaration].inputs_record_state = .Done
	return record, true
}

// decl_input_value_allowed tells whether the chunk that calls input_value
// is the text of the record inputs of its declaration.
@(private)
decl_input_value_allowed :: proc "contextless" (ws: ^Declaration_Workspace, chunk: u16) -> (declaration: int, allowed: bool) {
	declaration = decl_chunk_declaration(ws, chunk)
	if declaration < 0 {
		return declaration, false
	}
	entry := &ws.declarations[declaration]
	return declaration, entry.inputs_record_state != .Not_Started && entry.inputs_record_chunk == chunk
}

// decl_reference gives the value of the lexicon of the tree tree, as an
// input or declaration(…) names it: its outputs. A tree that the tree
// source does not hold stops with Tree_Absent at place.
@(private)
decl_reference :: proc "contextless" (ws: ^Declaration_Workspace, tree: blake3.Hash, place: lex_parser.Place) -> (value: Value, ok: bool) {
	for index in 0 ..< ws.declaration_count {
		entry := &ws.declarations[index]
		if !entry.in_tree || entry.tree != tree || entry.override_count != 0 {
			continue
		}
		if entry.loaded == .Running {
			decl_host_fail(ws, .Cycle_Detected, decl_hash_text(ws, tree), place)
			return {}, false
		}
		return decl_outputs(ws, index)
	}
	index := decl_declaration_add(ws, {in_tree = true, has_tree = true, tree = tree, loaded = .Running, text_chunk = u16(ws.evaluation.chunk_count)}) or_return
	root, lookup := decl_file_load(ws, true, tree, LEXICON_FILE_NAME, index)
	switch lookup {
	case .Found:
	case .Tree_Absent:
		decl_host_fail(ws, .Tree_Absent, decl_hash_text(ws, ws.tree_absent), place)
		return {}, false
	case .File_Absent:
		decl_host_fail(ws, .Import_Not_Found, LEXICON_FILE_NAME, place)
		return {}, false
	}
	if refused(&ws.evaluation) || ws.host_failure_kind != .None {
		return {}, false
	}
	ws.declarations[index].lexicon = root
	ws.declarations[index].loaded = .Done
	return decl_outputs(ws, index)
}

// decl_outputs gives the outputs of the lexicon of a declaration, checked
// once: the value of a reference to it.
@(private)
decl_outputs :: proc "contextless" (ws: ^Declaration_Workspace, declaration: int) -> (value: Value, ok: bool) {
	switch ws.declarations[declaration].outputs_state {
	case .Done:
		return ws.declarations[declaration].outputs, true
	case .Running:
		decl_host_fail(ws, .Cycle_Detected, "outputs", {})
		return {}, false
	case .Not_Started:
	}
	lexicon := ws.declarations[declaration].lexicon
	if lexicon.kind != .Lexicon_Value {
		decl_host_fail(ws, .Type_Error, "declaration", {})
		return {}, false
	}
	ws.declarations[declaration].outputs_state = .Running
	outputs, has_outputs := decl_lazy_field(ws, lexicon, "outputs") or_return
	if !has_outputs {
		outputs = build_dynamic_record_from_pairs(&ws.evaluation, nil, 0, lex_parser.NO_NODE) or_return
	}
	if !is_lazy_record(outputs.kind) {
		decl_host_fail(ws, .Type_Error, "outputs", {})
		return {}, false
	}
	decl_outputs_names_check(ws, outputs) or_return
	ws.declarations[declaration].outputs = outputs
	ws.declarations[declaration].outputs_state = .Done
	return outputs, true
}

// decl_reference_of_value gives the referenced declaration whose outputs
// value is, or NO_DECLARATION.
decl_reference_of_value :: proc "contextless" (ws: ^Declaration_Workspace, value: Value) -> int {
	if !is_lazy_record(value.kind) {
		return NO_DECLARATION
	}
	for index in 0 ..< ws.declaration_count {
		entry := &ws.declarations[index]
		if entry.in_tree && entry.outputs_state == .Done && entry.outputs.kind == value.kind && entry.outputs.data == value.data {
			return index
		}
	}
	return NO_DECLARATION
}

@(private)
decl_is_input_source :: proc "contextless" (ws: ^Declaration_Workspace, value: Value) -> bool {
	if value.kind != .Record_Literal {
		return false
	}
	for index in 0 ..< ws.input_source_count {
		if u64(ws.input_sources[index]) == value.data {
			return true
		}
	}
	return false
}

// decl_missing_field gives the fields of a reference that are no outputs:
// x.inputs and x.source; x.outputs is refused, as the value of a lexicon is
// its outputs.
@(private)
decl_missing_field :: proc "contextless" (data: rawptr, base_in: Value, field: string) -> (value: Value, handled: bool, ok: bool) {
	ws := (^Declaration_Workspace)(data)
	base := unwrap_described(&ws.evaluation, base_in)
	if base.kind == .Recipe_Ref {
		value, ok = decl_entry_make(ws, int(base.data), field)
		return value, true, ok
	}
	declaration := decl_reference_of_value(ws, base)
	if declaration < 0 {
		return {}, false, true
	}
	switch field {
	case "inputs":
		value, ok = decl_inputs_record(ws, declaration)
		return value, true, ok
	case "source":
		source, present, read := decl_lazy_field(ws, ws.declarations[declaration].lexicon, "source")
		if read && !present {
			decl_host_fail(ws, .Field_Unknown, "source", {})
			return {}, true, false
		}
		return source, true, read
	case "outputs":
		decl_host_fail(ws, .Outputs_Read, "outputs", {})
		return {}, true, false
	}
	return {}, false, true
}

// The arguments of a source function, in the order of its parameters.
@(private)
Source_Function :: struct {
	name:       string,
	parameters: []string,
	required:   int, // The first parameters that a call must give.
	references: bool, // Its parameters 1 to 4 are branch, tag, commit and newest_tag.
}

@(rodata, private)
SOURCE_FUNCTIONS := [?]Source_Function {
	{name = "github", parameters = {"repository", "branch", "tag", "commit", "newest_tag", "provenance"}, required = 1, references = true},
	{name = "git", parameters = {"address", "branch", "tag", "commit", "newest_tag", "provenance"}, required = 1, references = true},
	{name = "archive", parameters = {"address", "provenance"}, required = 2},
	{name = "github_release", parameters = {"repository", "tag", "file", "provenance"}, required = 4},
}

@(private)
decl_source_function :: proc "contextless" (name: string) -> (function: Source_Function, found: bool) {
	for candidate in SOURCE_FUNCTIONS {
		if candidate.name == name {
			return candidate, true
		}
	}
	return {}, false
}

// decl_source_make gives the input source of a call of a source function:
// the record of its kind and of the arguments that the call gives. It
// reaches no network: the pin of the input gives its tree.
@(private)
decl_source_make :: proc "contextless" (ws: ^Declaration_Workspace, function: Source_Function, arguments: []Host_Value) -> (value: Host_Value, ok: bool) {
	eval := &ws.evaluation
	chunk := eval.host_chunk
	given_references: [2]string
	reference_count := 0
	pairs: [2 * 8]Value
	pair_count := 0
	add_pair :: proc "contextless" (ws: ^Declaration_Workspace, pairs: ^[2 * 8]Value, count: ^int, key: string, item: Value, chunk: u16) -> bool {
		key_value, key_ok := text_arena_alloc(&ws.evaluation, key)
		if !key_ok {
			ws.exhausted = .Text
			decl_host_fail(ws, .Pool_Exhausted, key, {})
			return false
		}
		thunk, thunk_ok := alloc_forced_thunk(&ws.evaluation, item, chunk, lex_parser.NO_NODE)
		if !thunk_ok {
			return false
		}
		pairs[count^] = key_value
		pairs[count^ + 1] = {kind = .None, data = u64(thunk)}
		count^ += 2
		return true
	}
	kind_value, kind_ok := text_arena_alloc(eval, function.name)
	if !kind_ok {
		ws.exhausted = .Text
		decl_host_fail(ws, .Pool_Exhausted, function.name, {})
		return {}, false
	}
	add_pair(ws, &pairs, &pair_count, "kind", kind_value, chunk) or_return
	if len(arguments) > len(function.parameters) {
		decl_host_fail(ws, .Type_Error, function.name, {})
		return {}, false
	}
	for parameter, index in function.parameters {
		argument: Host_Value
		if index < len(arguments) {
			argument = arguments[index]
		}
		if argument.kind == .None {
			if index < function.required {
				decl_host_fail(ws, .Type_Error, parameter, {})
				return {}, false
			}
			// github and git default to .Source when provenance is omitted.
			if parameter == "provenance" {
				sym, interned := lex_parser.intern(&eval.interner, "Source")
				if !interned {
					decl_host_fail(ws, .Pool_Exhausted, "provenance", {})
					return {}, false
				}
				add_pair(ws, &pairs, &pair_count, parameter, value_member(sym, chunk, lex_parser.NO_NODE), chunk) or_return
			}
			continue
		}
		wanted: Kind = parameter == "provenance" ? .Member : .Text
		if argument.kind != wanted {
			decl_host_fail(ws, .Type_Error, parameter, {})
			return {}, false
		}
		if parameter == "provenance" {
			if _, prov_ok := lexicon_metadata.source_provenance_of_member(member_name_of(eval, argument.vm_value)); !prov_ok {
				decl_host_fail(ws, .Type_Error, parameter, {})
				return {}, false
			}
		}
		if function.references && index >= 1 && index <= 4 {
			if reference_count == len(given_references) {
				decl_host_fail(ws, .Type_Error, function.name, {})
				return {}, false
			}
			given_references[reference_count] = parameter
			reference_count += 1
		}
		item := host_to_value(eval, argument) or_return
		add_pair(ws, &pairs, &pair_count, parameter, item, chunk) or_return
	}
	if reference_count > 1 {
		// The detail names the two references, so the reader sees which to drop.
		detail, detail_ok := concat_into_arena(ws, given_references[0], " and ", given_references[1])
		if !detail_ok {
			ws.exhausted = .Text
			decl_host_fail(ws, .Pool_Exhausted, given_references[0], {})
			return {}, false
		}
		decl_host_fail(ws, .Type_Error, detail, {})
		return {}, false
	}
	record := build_dynamic_record_from_pairs(eval, pairs[:pair_count], chunk, lex_parser.NO_NODE) or_return
	if ws.input_source_count >= len(ws.input_sources) {
		ws.exhausted = .Nodes
		decl_host_fail(ws, .Pool_Exhausted, function.name, {})
		return {}, false
	}
	ws.input_sources[ws.input_source_count] = u32(record.data)
	ws.input_source_count += 1
	return value_to_host(eval, record), true
}

@(private)
concat_into_arena :: proc "contextless" (ws: ^Declaration_Workspace, parts: ..string) -> (text: string, ok: bool) {
	eval := &ws.evaluation
	start := eval.text_used
	for part in parts {
		if len(part) > len(eval.text_arena) - eval.text_used {
			eval.text_used = start
			return "", false
		}
		copy(eval.text_arena[eval.text_used:], part)
		eval.text_used += len(part)
	}
	return string(eval.text_arena[start:eval.text_used]), true
}

// decl_file_load reads the file path of a declaration once: of the tree
// tree when in_tree, else of the folder of the loader. The chunk of the file
// holds the text of declaration. Each file is an import entry, which the
// query cache checks.
@(private)
decl_file_load :: proc "contextless" (ws: ^Declaration_Workspace, in_tree: bool, tree: blake3.Hash, path: string, declaration: int) -> (value: Value, lookup: declaration_eval.Tree_File_Lookup) {
	for index in 0 ..< ws.import_count {
		entry := &ws.imports[index]
		if entry.in_tree == in_tree && (!in_tree || entry.tree == tree) && entry.path == path {
			if entry.loading {
				decl_host_fail(ws, .Cycle_Detected, path, {})
				return {}, .Found
			}
			return entry.root_value, .Found
		}
	}
	source: string
	if in_tree {
		found: Tree_Path_Entry
		source, found = tree_file_read(ws.loader, tree, path)
		if found.lookup != .Found {
			ws.tree_absent = found.absent
			return {}, found.lookup
		}
	} else {
		if ws.loader.load_path == nil {
			return {}, .File_Absent
		}
		found: bool
		source, found = ws.loader.load_path(ws.loader.data, path)
		if !found {
			return {}, .File_Absent
		}
	}
	if ws.import_count >= len(ws.imports) {
		ws.exhausted = .Nodes
		decl_host_fail(ws, .Pool_Exhausted, path, {})
		return {}, .Found
	}
	slot := ws.import_count
	ws.import_count += 1
	ws.imports[slot] = {in_tree = in_tree, tree = tree, path = path, source = source, loading = true}
	loaded, loaded_ok := decl_load_source_into_chunk(ws, source, declaration)
	ws.imports[slot].loading = false
	if !loaded_ok {
		return {}, .Found
	}
	ws.imports[slot].loaded = true
	ws.imports[slot].root_value = loaded
	if loaded.kind == .Record_Literal {
		record := int(loaded.data)
		if record >= 0 && record < ws.evaluation.record_count && ws.evaluation.records[record].flags == 0 {
			ws.evaluation.records[record].flags = u16(slot + 1)
		}
	}
	return loaded, .Found
}

// decl_reference_with gives x with { inputs.name = value, ... } on a
// declaration reference x: a new reference to the same tree with the
// overrides of x and these, in order. The input must exist in the lexicon
// of x; its value is forced when the input is read, and must then be a
// declaration value. Another with on x replaces fields of its outputs.
@(private)
decl_reference_with :: proc "contextless" (data: rawptr, left, right: Value, chunk_id: u16, node_idx: lex_parser.Node_Index) -> (value: Value, handled: bool, ok: bool) {
	ws := (^Declaration_Workspace)(data)
	eval := &ws.evaluation
	if right.kind != .Record_Literal || int(right.data) >= eval.record_count {
		return {}, false, true
	}
	record := eval.records[int(right.data)]
	shape := &eval.shapes[record.shape_id]
	count := int(shape.field_count)
	syms := eval.shape_fields[int(shape.fields_off):int(shape.fields_off) + count]
	thunks := eval.record_thunk_refs[int(record.refs_off):int(record.refs_off) + count]
	INPUTS_PREFIX :: "inputs."
	touches_inputs := false
	first_input_path := ""
	for sym in syms {
		path := lex_parser.sym_text(&eval.interner, sym)
		if path == "inputs" || (len(path) > len(INPUTS_PREFIX) && path[:len(INPUTS_PREFIX)] == INPUTS_PREFIX) {
			if !touches_inputs {
				first_input_path = path
			}
			touches_inputs = true
		}
	}
	if !touches_inputs {
		return {}, false, true
	}
	base := decl_reference_of_value(ws, left)
	if base < 0 {
		if left.kind == .Lexicon_Value {
			place := decl_record_field_place(ws, right, first_input_path)
			decl_host_fail(ws, .Input_Override_Not_Reference, first_input_path, place)
			return {}, true, false
		}
		return {}, false, true
	}
	place := decl_record_field_place(ws, right, lex_parser.sym_text(&eval.interner, syms[0]))
	base_entry := ws.declarations[base]
	if ws.override_count + base_entry.override_count + count > len(ws.overrides) {
		ws.exhausted = .Nodes
		decl_host_fail(ws, .Pool_Exhausted, "inputs", place)
		return {}, true, false
	}
	first := ws.override_count
	for index in 0 ..< base_entry.override_count {
		ws.overrides[first + index] = ws.overrides[base_entry.override_first + index]
	}
	added := base_entry.override_count
	for sym, index in syms {
		path := lex_parser.sym_text(&eval.interner, sym)
		field_place := decl_record_field_place(ws, right, path)
		if path == "inputs" || !(len(path) > len(INPUTS_PREFIX) && path[:len(INPUTS_PREFIX)] == INPUTS_PREFIX) {
			// The shallow with { inputs = { … } } removes the other inputs,
			// and a field of the outputs beside an override mixes two things.
			decl_host_fail(ws, .Type_Error, path, field_place)
			return {}, true, false
		}
		name := path[len(INPUTS_PREFIX):]
		if index_byte(name, '.') >= 0 {
			// An input of an input comes with the nested pins of an override.
			decl_host_fail(ws, .Type_Error, path, field_place)
			return {}, true, false
		}
		has, has_ok := decl_has_input(ws, base, name)
		if !has_ok {
			return {}, true, false
		}
		if !has {
			decl_host_fail(ws, .Field_Unknown, name, field_place)
			return {}, true, false
		}
		name_sym, interned := lex_parser.intern(&eval.interner, name)
		if !interned {
			decl_host_fail(ws, .Pool_Exhausted, name, field_place)
			return {}, true, false
		}
		ws.overrides[first + added] = {name = name_sym, value = thunks[index], place = field_place}
		added += 1
	}
	// One identity is one value: the same tree with the same overrides.
	for index in 0 ..< ws.declaration_count {
		entry := &ws.declarations[index]
		if !entry.in_tree || entry.tree != base_entry.tree || entry.override_count != added {
			continue
		}
		same := true
		for item in 0 ..< added {
			a, b := ws.overrides[entry.override_first + item], ws.overrides[first + item]
			if a.name != b.name || a.value != b.value {
				same = false
				break
			}
		}
		if same {
			value, ok = decl_outputs(ws, index)
			return value, true, ok
		}
	}
	ws.override_count = first + added
	declaration, decl_ok := decl_declaration_add(ws, {in_tree = true, has_tree = true, tree = base_entry.tree, loaded = .Running, text_chunk = u16(eval.chunk_count), override_first = first, override_count = added})
	if !decl_ok {
		return {}, true, false
	}
	// The reference reads its own chunk of the text of its lexicon: the names
	// of a lexicon are of the declaration whose chunk asks for them.
	source, found := tree_file_read(ws.loader, base_entry.tree, LEXICON_FILE_NAME)
	switch found.lookup {
	case .Found:
	case .Tree_Absent:
		decl_host_fail(ws, .Tree_Absent, decl_hash_text(ws, found.absent), place)
		return {}, true, false
	case .File_Absent:
		decl_host_fail(ws, .Import_Not_Found, LEXICON_FILE_NAME, place)
		return {}, true, false
	}
	root, root_ok := decl_load_source_into_chunk(ws, source, declaration)
	if !root_ok {
		return {}, true, false
	}
	ws.declarations[declaration].lexicon = root
	ws.declarations[declaration].loaded = .Done
	value, ok = decl_outputs(ws, declaration)
	return value, true, ok
}

// decl_reference_serialize writes a reference as its tree and its
// overrides in order, each as its path and the reference that it gives.
@(private)
decl_reference_serialize :: proc "contextless" (ws: ^Declaration_Workspace, writer: ^declaration_eval.Output_Writer, declaration: int, depth: int) -> declaration_eval.Failure_Kind {
	entry := ws.declarations[declaration]
	declaration_eval.output_write_declaration_ref_head(writer, entry.tree, u32(entry.override_count))
	for index in 0 ..< entry.override_count {
		override := ws.overrides[entry.override_first + index]
		name := lex_parser.sym_text(&ws.evaluation.interner, override.name)
		path, path_ok := concat_into_arena(ws, "inputs.", name)
		if !path_ok {
			ws.exhausted = .Text
			return .Pool_Exhausted
		}
		declaration_eval.output_write_string(writer, path)
		value, ok := vm_force_thunk(&ws.evaluation, override.value, 0, lex_parser.NO_NODE)
		if !ok {
			return decl_result_from_refusal(ws).failure_kind
		}
		if err := serialize_value_into(ws, writer, value, depth + 1, true); err != .None {
			return err
		}
	}
	return .None
}
