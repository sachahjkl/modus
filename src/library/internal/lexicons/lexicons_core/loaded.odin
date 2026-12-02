// The lexicons that a principal loaded, with their pins
// (src/md/features/declarations.md, "Declaration inputs and pins").
//
// lexicons.load reads the evaluation of lexicon.lex and the evaluation of
// pins.lex once, each the canonical output of the evaluation process: the
// service parses no text. lexicons.update then moves one input and gives
// the new pins.lex in its canonical form, which differs from the old one in
// the one line of that input, so a principal reviews each moved input as
// one line.
//
// Each loaded lexicon is one object of the private store of the service
// (plans_recipes/private_store.odin): its name, the evaluation of
// lexicon.lex and the pins, in the canonical output that lexicon_pins
// reads. A load and an update write that object whole before the
// memory changes, so a refusal of the store changes nothing, and a service
// that starts again reads each lexicon back at its first use.
package lexicons_core

import "modus:contract/blake3"
import "modus:contract/format_header"
import "modus:contract/lexicon_pins"
import pr "modus:contract/plans_recipes"

// The lexicons that the service keeps loaded at once, across principals.
MAX_LOADED_LEXICONS :: 8

// The bytes of the evaluation of a lexicon.lex that a load takes.
MAX_LEXICON_EVALUATION_BYTES :: 16384

// The most bytes of a lexicon object: its format header, 12-byte lengths,
// padded name, evaluation, and canonical pins evaluation output.
MAX_LEXICON_OBJECT_BYTES :: format_header.HEADER_SIZE + 12 + pr.MAX_ENTRY_NAME_BYTES + MAX_LEXICON_EVALUATION_BYTES + lexicon_pins.PINS_OUTPUT_BYTES_MOST

// One loaded lexicon of one principal, with the evaluation that a later
// update writes again beside the new pins.
Loaded_Lexicon :: struct {
	active:            bool,
	principal:         u64,
	declaration:       pr.Lexicon_Declaration,
	pin_count:         int,
	pins:              [lexicon_pins.PINS_MOST]lexicon_pins.Pin,
	evaluation_length: int,
	evaluation:        [MAX_LEXICON_EVALUATION_BYTES]u8,
}

// The loaded lexicons, and the private store that keeps them.
Loaded_Lexicons :: struct {
	lexicons:     [MAX_LOADED_LEXICONS]Loaded_Lexicon,
	loads:        u64,
	updates:      u64,
	store:        pr.Private_Store_Port,
	object_bytes: [MAX_LEXICON_OBJECT_BYTES]u8,
	pins_output:  [lexicon_pins.PINS_OUTPUT_BYTES_MOST]u8,
	staging_pins: [lexicon_pins.PINS_MOST]lexicon_pins.Pin,
}

// loaded_lexicons_init empties table and binds the private store.
loaded_lexicons_init :: proc "contextless" (table: ^Loaded_Lexicons, store: pr.Private_Store_Port) {
	table^ = {}
	table.store = store
}

// lexicon_persist writes the lexicon object of name: its evaluation and its
// pins, in one write.
@(private = "file")
lexicon_persist :: proc "contextless" (table: ^Loaded_Lexicons, principal: u64, name: []u8, evaluation: []u8, pins: []lexicon_pins.Pin) -> pr.Lexicon_Refusal {
	pins_written, pins_problem := lexicon_pins.pins_write_output(pins, table.pins_output[:])
	if pins_problem.refusal != .None {
		return .Pins_Refused
	}
	written, ok := pr.encode_lexicon_object(name, evaluation, table.pins_output[:pins_written], table.object_bytes[:])
	if !ok {
		return .Buffer_Too_Small
	}
	object_name := pr.lexicon_object_name(principal, name)
	if pr.private_store_write(&table.store, pr.private_object_name_text(&object_name), table.object_bytes[:written]) != .Ok {
		return .Store_Failed
	}
	return .None
}

// lexicon_of gives the loaded lexicon name of principal: from the memory,
// else from the private store, which it checks whole as a load does. A
// lexicon that neither holds is Unknown_Lexicon.
lexicon_of :: proc "contextless" (table: ^Loaded_Lexicons, state: ^Lexicons_State, principal: u64, name: []u8) -> (lexicon: ^Loaded_Lexicon, refusal: pr.Lexicon_Refusal) {
	if lexicon = find_loaded(table, principal, name); lexicon != nil {
		return lexicon, .None
	}
	if len(name) == 0 || len(name) > pr.MAX_ENTRY_NAME_BYTES {
		return nil, .Unknown_Lexicon
	}
	object_name := pr.lexicon_object_name(principal, name)
	bytes, status := pr.private_store_read(&table.store, pr.private_object_name_text(&object_name), table.object_bytes[:])
	switch status {
	case .Ok:
	case .Absent:
		return nil, .Unknown_Lexicon
	case .Too_Large:
		return nil, .Store_Damaged
	case .Failed:
		return nil, .Store_Failed
	}
	evaluation, pins_evaluation, decoded := pr.decode_lexicon_object(bytes, name)
	if !decoded || len(evaluation) > MAX_LEXICON_EVALUATION_BYTES {
		return nil, .Store_Damaged
	}
	if _, load_refusal := lexicon_take(table, state, principal, name, evaluation, pins_evaluation, false); load_refusal != .None {
		if load_refusal == .Lexicon_Limit_Reached || load_refusal == .Too_Many_Modules || load_refusal == .Too_Many_Stores {
			return nil, load_refusal
		}
		return nil, .Store_Damaged
	}
	return find_loaded(table, principal, name), .None
}

// The outcome of one update of a pin: the line of pins.lex that changed.
// old_line and new_line are ranges in the two texts that the caller gave.
Pin_Update_Outcome :: struct {
	changed_lines: int,
	line_number:   int,
	old_tree_hash: blake3.Hash,
	new_tree_hash: blake3.Hash,
	new_length:    int,
	old_line:      []u8,
	new_line:      []u8,
}

// find_loaded gives the lexicon name loaded for principal, or nil.
find_loaded :: proc "contextless" (table: ^Loaded_Lexicons, principal: u64, name: []u8) -> ^Loaded_Lexicon {
	for &slot in table.lexicons {
		if slot.active && slot.principal == principal && bytes_equal(slot.declaration.name_bytes[:slot.declaration.name_length], name) {
			return &slot
		}
	}
	return nil
}

// load_lexicon reads the evaluation of lexicon.lex and the evaluation of
// pins.lex of the lexicon name, for principal; an empty pins_evaluation is a
// lexicon with no input. It registers the lexicon for lexicons.enter. A load
// of a name that principal already loaded replaces it. On a refusal,
// nothing changes; a refusal of the pins gives Pins_Refused, and the
// problem of the contract in pins_problem.
load_lexicon :: proc "contextless" (
	table: ^Loaded_Lexicons,
	state: ^Lexicons_State,
	principal: u64,
	name: []u8,
	evaluation: []u8,
	pins_evaluation: []u8,
	pins_problem: ^lexicon_pins.Pins_Problem = nil,
) -> (pin_count: int, refusal: pr.Lexicon_Refusal) {
	return lexicon_take(table, state, principal, name, evaluation, pins_evaluation, true, pins_problem)
}

// lexicon_take checks a lexicon whole and takes it into the memory. With
// persist, it writes the lexicon object first; a lexicon read back from the
// store is not written again.
@(private = "file")
lexicon_take :: proc "contextless" (
	table: ^Loaded_Lexicons,
	state: ^Lexicons_State,
	principal: u64,
	name: []u8,
	evaluation: []u8,
	pins_evaluation: []u8,
	persist: bool,
	pins_problem: ^lexicon_pins.Pins_Problem = nil,
) -> (pin_count: int, refusal: pr.Lexicon_Refusal) {
	if len(evaluation) > MAX_LEXICON_EVALUATION_BYTES {
		state.counters.total_refusals += 1
		return 0, .Bad_Evaluation
	}
	declaration: pr.Lexicon_Declaration
	if refusal = pr.lexicon_declaration_of_evaluation(name, evaluation, &declaration); refusal != .None {
		state.counters.total_refusals += 1
		return 0, refusal
	}
	table.staging_pins = {}
	if len(pins_evaluation) > 0 {
		problem: lexicon_pins.Pins_Problem
		pin_count, problem = lexicon_pins.pins_read(pins_evaluation, table.staging_pins[:])
		if problem.refusal != .None {
			if pins_problem != nil {
				pins_problem^ = problem
			}
			state.counters.total_refusals += 1
			return 0, .Pins_Refused
		}
	}
	slot := find_loaded(table, principal, name)
	if slot == nil {
		for &candidate in table.lexicons {
			if !candidate.active {
				slot = &candidate
				break
			}
		}
	}
	if slot == nil {
		state.counters.total_refusals += 1
		return 0, .Lexicon_Limit_Reached
	}
	if refusal = register_lexicon_check(state, &declaration); refusal != .None {
		state.counters.total_refusals += 1
		return 0, refusal
	}
	if persist {
		if refusal = lexicon_persist(table, principal, name, evaluation, table.staging_pins[:pin_count]); refusal != .None {
			state.counters.total_refusals += 1
			return 0, refusal
		}
	}
	if refusal = register_lexicon(state, &declaration); refusal != .None {
		return 0, refusal
	}
	slot^ = {active = true, principal = principal, declaration = declaration, pin_count = pin_count, pins = table.staging_pins, evaluation_length = len(evaluation)}
	copy(slot.evaluation[:], evaluation)
	table.loads += 1
	return pin_count, .None
}

// update_pin moves the input input_name of the loaded lexicon name of
// principal to new_tree_hash. It writes the old pins.lex into old_text and
// the new one into new_text, each in the canonical form, and gives the one
// line that changed: none when the input already had that hash. On a
// refusal, the pins do not change.
update_pin :: proc "contextless" (
	table: ^Loaded_Lexicons,
	state: ^Lexicons_State,
	principal: u64,
	name: []u8,
	input_name: []u8,
	new_tree_hash: blake3.Hash,
	old_text: []u8,
	new_text: []u8,
) -> (outcome: Pin_Update_Outcome, refusal: pr.Lexicon_Refusal) {
	lexicon, lexicon_refusal := lexicon_of(table, state, principal, name)
	if lexicon_refusal != .None {
		state.counters.total_refusals += 1
		return {}, lexicon_refusal
	}
	if !pr.lex_field_name_valid(input_name) {
		state.counters.total_refusals += 1
		return {}, .Invalid_Pin_Name
	}
	if new_tree_hash == {} {
		state.counters.total_refusals += 1
		return {}, .Zero_Hash
	}
	found := -1
	for index in 0 ..< lexicon.pin_count {
		if lexicon_pins.pin_name(&lexicon.pins[index]) == string(input_name) {
			found = index
			break
		}
	}
	if found < 0 {
		state.counters.total_refusals += 1
		return {}, .Pin_Not_Found
	}
	old_length, old_problem := lexicon_pins.pins_write_text(lexicon.pins[:lexicon.pin_count], old_text)
	if old_problem.refusal != .None {
		state.counters.total_refusals += 1
		return {}, old_problem.refusal == .Buffer_Too_Small ? .Buffer_Too_Small : .Pins_Refused
	}
	table.staging_pins = lexicon.pins
	outcome.old_tree_hash = table.staging_pins[found].tree
	table.staging_pins[found].tree = new_tree_hash
	outcome.new_tree_hash = new_tree_hash
	new_length, new_problem := lexicon_pins.pins_write_text(table.staging_pins[:lexicon.pin_count], new_text)
	if new_problem.refusal != .None {
		state.counters.total_refusals += 1
		return {}, new_problem.refusal == .Buffer_Too_Small ? .Buffer_Too_Small : .Pins_Refused
	}
	outcome.new_length = new_length
	outcome.changed_lines, outcome.line_number, outcome.old_line, outcome.new_line = pr.pins_lex_line_difference(old_text[:old_length], new_text[:new_length])
	// The new pins.lex goes to the store first, in the one object of the
	// lexicon: a refusal of the store leaves the pins as they were.
	if outcome.changed_lines > 0 {
		if refusal = lexicon_persist(table, principal, name, lexicon.evaluation[:lexicon.evaluation_length], table.staging_pins[:lexicon.pin_count]); refusal != .None {
			state.counters.total_refusals += 1
			return {}, refusal
		}
	}
	lexicon.pins = table.staging_pins
	table.updates += 1
	state.counters.total_updates += 1
	return outcome, .None
}

// inputs_recipe gives the recipe of the inputs tree of the lexicon name of
// principal: one input for each pin, a Tree by its tree hash under the name
// of the pin. The recipes service builds such a recipe itself, so a build of
// the inputs of a lexicon needs no sandbox (src/md/features/recipes.md,
// "The inputs tree builder"). A lexicon with no pin has no input to build.
// The recipe goes into spec, which the caller holds: a recipe of the
// largest bounds is too large for a value on a stack. On a refusal spec is
// zero.
inputs_recipe :: proc "contextless" (table: ^Loaded_Lexicons, state: ^Lexicons_State, principal: u64, name: []u8, spec: ^pr.Recipe_Spec) -> (refusal: pr.Lexicon_Refusal) {
	spec^ = {}
	lexicon, lexicon_refusal := lexicon_of(table, state, principal, name)
	if lexicon_refusal != .None {
		state.counters.total_refusals += 1
		return lexicon_refusal
	}
	if lexicon.pin_count == 0 {
		state.counters.total_refusals += 1
		return .Pin_Not_Found
	}
	spec.builder_hash = pr.inputs_tree_builder_hash()
	spec.output_kind = .Tree
	for index in 0 ..< lexicon.pin_count {
		pin := &lexicon.pins[index]
		input, input_refusal := pr.recipe_input_make(lexicon_pins.pin_name(pin), .Tree, pin.tree)
		if input_refusal != .None {
			state.counters.total_refusals += 1
			spec^ = {}
			return .Invalid_Pin_Name
		}
		spec.inputs[index] = input
	}
	spec.input_count = u32(lexicon.pin_count)
	if recipe_refusal, _ := pr.recipe_validate(spec); recipe_refusal != .None {
		state.counters.total_refusals += 1
		spec^ = {}
		return .Invalid_Pin_Name
	}
	return .None
}
