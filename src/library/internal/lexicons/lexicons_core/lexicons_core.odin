// Pure state machine for the delegated lexicons service
// (src/md/features/declarations.md, "The console of a lexicon").
//
// Provides the registered lexicons and the ephemeral child console contexts
// for lexicons.enter and exit with zero installed state. The pins of the
// loaded lexicons are in loaded.odin.
package lexicons_core

import "modus:contract/blake3"
import pr "modus:contract/plans_recipes"
import "modus:contract/powerbox"

// Maximum simultaneously open lexicon child consoles tracked by the service.
MAX_ACTIVE_CONSOLES :: 16

// Maximum named lexicon declarations registered for lookup by lexicons.enter.
MAX_REGISTERED_LEXICONS :: 32

// Registered lexicon declaration held in fixed-capacity service memory.
Registered_Lexicon :: struct {
	active:      bool,
	declaration: pr.Lexicon_Declaration,
}

// Ephemeral child console context created by lexicons.enter(lexicon) and
// destroyed completely on exit(). Nothing is installed globally and the
// principal's applied plan is never modified.
Child_Console_Context :: struct {
	active:                     bool,
	console_id:                 u64,
	parent_console_id:          u64,
	depth:                      u32,
	principal:                  u64,
	lexicon_tree_hash:          blake3.Hash,
	spec_hash:                  blake3.Hash,
	applied_plan_hash_snapshot: blake3.Hash,
	consent_verified:           bool,
	module_count:               u32,
	modules:                    [pr.MAX_DEVELOPMENT_MODULES]pr.Lexicon_Development_Module,
	store_count:                u32,
	stores:                     [pr.MAX_DEVELOPMENT_STORES]pr.Lexicon_Development_Store,
}

// Teardown report returned by exit(): lists every temporary module connection
// and store share revoked and identifies the parent console restored.
Exit_Teardown_Report :: struct {
	exited_console_id:          u64,
	restored_parent_id:         u64,
	restored_depth:             u32,
	principal:                  u64,
	applied_plan_hash_snapshot: blake3.Hash,
	revoked_module_count:       u32,
	revoked_modules:            [pr.MAX_DEVELOPMENT_MODULES]pr.Lexicon_Development_Module,
	revoked_store_count:        u32,
	revoked_stores:             [pr.MAX_DEVELOPMENT_STORES]pr.Lexicon_Development_Store,
}

// Aggregate counters for status inspection.
Lexicons_Counters :: struct {
	total_updates:         u64,
	total_enters:          u64,
	total_exits:           u64,
	active_consoles:       u64,
	total_refusals:        u64,
	max_depth_reached:     u64,
	total_revoked_modules: u64,
	total_revoked_stores:  u64,
}

// Complete fixed-capacity state of the lexicons service engine.
Lexicons_State :: struct {
	initialized:          bool,
	trusted_display_slot: u32,
	next_console_id:      u64,
	consoles:             [MAX_ACTIVE_CONSOLES]Child_Console_Context,
	lexicons:             [MAX_REGISTERED_LEXICONS]Registered_Lexicon,
	counters:             Lexicons_Counters,
}

// state_init resets state, binds the trusted Display role holder slot used to
// verify consent answers, and initializes console serial numbering.
state_init :: proc "contextless" (state: ^Lexicons_State, trusted_display_slot: u32 = 0) {
	state^ = {}
	state.initialized = true
	state.trusted_display_slot = trusted_display_slot
	state.next_console_id = 1
}

@(private)
bytes_equal :: proc "contextless" (first, second: []u8) -> bool {
	if len(first) != len(second) {
		return false
	}
	for index in 0 ..< len(first) {
		if first[index] != second[index] {
			return false
		}
	}
	return true
}

// register_lexicon stores a lexicon declaration by name for lookup during
// lexicons.enter(lexicon). The development field itself is validated lazily
// when entering so declarations with empty or invalid development fields are
// refused at enter time.
// register_lexicon_check gives the refusal that register_lexicon gives for
// decl, and changes nothing: a load checks it before it writes the store.
register_lexicon_check :: proc "contextless" (state: ^Lexicons_State, decl: ^pr.Lexicon_Declaration) -> pr.Lexicon_Refusal {
	if decl == nil || int(decl.name_length) == 0 || int(decl.name_length) > pr.MAX_ENTRY_NAME_BYTES {
		return .Unknown_Lexicon
	}
	if !pr.lex_field_name_valid(decl.name_bytes[:decl.name_length]) {
		return .Unknown_Lexicon
	}
	if decl.lexicon_tree_hash == {} {
		return .Zero_Hash
	}
	name_slice := decl.name_bytes[:decl.name_length]
	for &slot in state.lexicons {
		if !slot.active || bytes_equal(slot.declaration.name_bytes[:slot.declaration.name_length], name_slice) {
			return .None
		}
	}
	return .Lexicon_Limit_Reached
}

register_lexicon :: proc "contextless" (state: ^Lexicons_State, decl: ^pr.Lexicon_Declaration) -> pr.Lexicon_Refusal {
	if decl == nil || int(decl.name_length) == 0 || int(decl.name_length) > pr.MAX_ENTRY_NAME_BYTES {
		state.counters.total_refusals += 1
		return .Unknown_Lexicon
	}
	if !pr.lex_field_name_valid(decl.name_bytes[:decl.name_length]) {
		state.counters.total_refusals += 1
		return .Unknown_Lexicon
	}
	all_zero := true
	for b in decl.lexicon_tree_hash {
		if b != 0 {
			all_zero = false
			break
		}
	}
	if all_zero {
		state.counters.total_refusals += 1
		return .Zero_Hash
	}
	name_slice := decl.name_bytes[:decl.name_length]
	free_idx := -1
	for &slot, idx in state.lexicons {
		if slot.active {
			if bytes_equal(slot.declaration.name_bytes[:slot.declaration.name_length], name_slice) {
				slot.declaration = decl^
				return .None
			}
		} else if free_idx < 0 {
			free_idx = idx
		}
	}
	if free_idx < 0 {
		state.counters.total_refusals += 1
		return .Lexicon_Limit_Reached
	}
	state.lexicons[free_idx] = {active = true, declaration = decl^}
	return .None
}

// lookup_lexicon finds a registered Lexicon_Declaration by exact name.
lookup_lexicon :: proc "contextless" (state: ^Lexicons_State, name: string) -> (decl: pr.Lexicon_Declaration, found: bool) {
	raw := transmute([]u8)name
	if len(raw) == 0 || len(raw) > pr.MAX_ENTRY_NAME_BYTES {
		return {}, false
	}
	for &slot in state.lexicons {
		if slot.active && bytes_equal(slot.declaration.name_bytes[:slot.declaration.name_length], raw) {
			return slot.declaration, true
		}
	}
	return {}, false
}

@(private = "file")
find_console_slot :: proc "contextless" (state: ^Lexicons_State, console_id: u64) -> int {
	if console_id == 0 {
		return -1
	}
	for &slot, idx in state.consoles {
		if slot.active && slot.console_id == console_id {
			return idx
		}
	}
	return -1
}

@(private = "file")
verify_console_consent :: proc "contextless" (
	trusted_display_slot: u32,
	principal: u64,
	spec_hash: blake3.Hash,
	consent_dialog: ^powerbox.Dialog_Record,
	consent_answer: ^powerbox.Grant_Answer,
) -> pr.Lexicon_Refusal {
	if consent_dialog == nil || consent_answer == nil {
		return .Consent_Required
	}
	if consent_dialog.action_word != u64(powerbox.Dialog_Action.Show_Plan_Difference) {
		return .Untrusted_Consent
	}
	if consent_dialog.session_principal != principal {
		return .Untrusted_Consent
	}
	if consent_dialog.item_count != 1 || consent_dialog.items[0].plan_hash != spec_hash {
		return .Untrusted_Consent
	}
	if pb_refusal, _ := powerbox.answer_record_validate(consent_dialog, consent_answer, trusted_display_slot); pb_refusal != .None {
		return .Untrusted_Consent
	}
	if !consent_answer.whole_plan_accepted {
		return .Untrusted_Consent
	}
	return .None
}

// enter_lexicon validates spec strictly against caller_stores (pure
// attenuation, no grant escalation) and allocates an ephemeral
// Child_Console_Context with bounded nesting depth. Nothing is installed
// globally and the principal's applied plan is untouched.
enter_lexicon :: proc "contextless" (
	state: ^Lexicons_State,
	spec: ^pr.Lexicon_Development_Spec,
	caller_stores: []pr.Lexicon_Development_Store,
) -> (ctx: Child_Console_Context, refusal: pr.Lexicon_Refusal) {
	if spec == nil {
		state.counters.total_refusals += 1
		return {}, .Zero_Hash
	}

	depth := u32(1)
	effective_stores := caller_stores
	if spec.parent_console_id != 0 {
		parent_idx := find_console_slot(state, spec.parent_console_id)
		if parent_idx < 0 || state.consoles[parent_idx].principal != spec.principal {
			state.counters.total_refusals += 1
			return {}, .Unknown_Console
		}
		parent := &state.consoles[parent_idx]
		if parent.depth >= pr.MAX_LEXICON_CONSOLE_DEPTH {
			state.counters.total_refusals += 1
			return {}, .Nesting_Depth_Exceeded
		}
		depth = parent.depth + 1
		effective_stores = parent.stores[:parent.store_count]
	}

	border_refusal, _ := pr.lexicon_development_spec_validate(spec, effective_stores)
	if border_refusal != .None {
		state.counters.total_refusals += 1
		return {}, border_refusal
	}
	spec_hash, hash_ref := pr.lexicon_development_spec_hash(spec)
	if hash_ref != .None {
		state.counters.total_refusals += 1
		return {}, hash_ref
	}

	slot_index := -1
	for &slot, idx in state.consoles {
		if !slot.active {
			slot_index = idx
			break
		}
	}
	if slot_index < 0 {
		state.counters.total_refusals += 1
		return {}, .Console_Limit_Reached
	}

	id := state.next_console_id
	state.next_console_id += 1
	ctx = {
		active            = true,
		console_id        = id,
		parent_console_id = spec.parent_console_id,
		depth             = depth,
		principal         = spec.principal,
		lexicon_tree_hash = spec.lexicon_tree_hash,
		spec_hash         = spec_hash,
		module_count      = spec.module_count,
		modules           = spec.modules,
		store_count       = spec.store_count,
		stores            = spec.stores,
	}
	state.consoles[slot_index] = ctx
	state.counters.total_enters += 1
	state.counters.active_consoles += 1
	if u64(depth) > state.counters.max_depth_reached {
		state.counters.max_depth_reached = u64(depth)
	}
	return ctx, .None
}

// enter_lexicon_session opens a bounded, isolated child lexicon console from
// spec. If spec requests any module connection or store grant outside the
// caller's active session grants (or parent child console grants when nested),
// verified trusted Display consent bound to diff.spec_hash is mandatory.
// On any refusal, zero state changes occur.
enter_lexicon_session :: proc "contextless" (
	state: ^Lexicons_State,
	spec: ^pr.Lexicon_Development_Spec,
	session_stores: []pr.Lexicon_Development_Store,
	session_modules: []pr.Lexicon_Development_Module,
	consent_dialog: ^powerbox.Dialog_Record = nil,
	consent_answer: ^powerbox.Grant_Answer = nil,
	applied_plan_hash: blake3.Hash = {},
) -> (ctx: Child_Console_Context, diff: pr.Lexicon_Development_Grant_Diff, refusal: pr.Lexicon_Refusal) {
	if spec == nil {
		state.counters.total_refusals += 1
		return {}, {}, .Zero_Hash
	}

	depth := u32(1)
	effective_stores := session_stores
	effective_modules := session_modules
	if spec.parent_console_id != 0 {
		parent_idx := find_console_slot(state, spec.parent_console_id)
		if parent_idx < 0 || state.consoles[parent_idx].principal != spec.principal {
			state.counters.total_refusals += 1
			return {}, {}, .Unknown_Console
		}
		parent := &state.consoles[parent_idx]
		if parent.depth >= pr.MAX_LEXICON_CONSOLE_DEPTH {
			state.counters.total_refusals += 1
			return {}, {}, .Nesting_Depth_Exceeded
		}
		depth = parent.depth + 1
		effective_stores = parent.stores[:parent.store_count]
		effective_modules = parent.modules[:parent.module_count]
	}

	diff, refusal = pr.lexicon_development_grant_diff(spec, effective_stores, effective_modules)
	if refusal != .None {
		state.counters.total_refusals += 1
		return {}, {}, refusal
	}

	if diff.needs_consent {
		consent_ref := verify_console_consent(state.trusted_display_slot, spec.principal, diff.spec_hash, consent_dialog, consent_answer)
		if consent_ref != .None {
			state.counters.total_refusals += 1
			return {}, diff, consent_ref
		}
	}

	slot_index := -1
	for &slot, idx in state.consoles {
		if !slot.active {
			slot_index = idx
			break
		}
	}
	if slot_index < 0 {
		state.counters.total_refusals += 1
		return {}, diff, .Console_Limit_Reached
	}

	id := state.next_console_id
	state.next_console_id += 1
	ctx = {
		active                     = true,
		console_id                 = id,
		parent_console_id          = spec.parent_console_id,
		depth                      = depth,
		principal                  = spec.principal,
		lexicon_tree_hash          = spec.lexicon_tree_hash,
		spec_hash                  = diff.spec_hash,
		applied_plan_hash_snapshot = applied_plan_hash,
		consent_verified           = diff.needs_consent,
		module_count               = spec.module_count,
		modules                    = spec.modules,
		store_count                = spec.store_count,
		stores                     = spec.stores,
	}
	state.consoles[slot_index] = ctx
	state.counters.total_enters += 1
	state.counters.active_consoles += 1
	if u64(depth) > state.counters.max_depth_reached {
		state.counters.max_depth_reached = u64(depth)
	}
	return ctx, diff, .None
}

// enter_named_lexicon resolves lexicon_name from the service's registered
// lexicon declarations, derives its isolated Lexicon_Development_Spec, and enters
// the child console session. Refuses unknown lexicons with Unknown_Lexicon.
enter_named_lexicon :: proc "contextless" (
	state: ^Lexicons_State,
	principal: u64,
	lexicon_name: string,
	parent_console_id: u64,
	session_stores: []pr.Lexicon_Development_Store,
	session_modules: []pr.Lexicon_Development_Module,
	consent_dialog: ^powerbox.Dialog_Record = nil,
	consent_answer: ^powerbox.Grant_Answer = nil,
	applied_plan_hash: blake3.Hash = {},
) -> (ctx: Child_Console_Context, diff: pr.Lexicon_Development_Grant_Diff, refusal: pr.Lexicon_Refusal) {
	decl, found := lookup_lexicon(state, lexicon_name)
	if !found {
		state.counters.total_refusals += 1
		return {}, {}, .Unknown_Lexicon
	}
	spec, spec_ref := pr.lexicon_development_spec_from_declaration(&decl, principal, parent_console_id)
	if spec_ref != .None {
		state.counters.total_refusals += 1
		return {}, {}, spec_ref
	}
	return enter_lexicon_session(state, &spec, session_stores, session_modules, consent_dialog, consent_answer, applied_plan_hash)
}

// exit_lexicon_with_report tears down child console console_id owned by
// principal, refuses if any nested child console still references it as a
// parent, revokes all temporary module connections and store shares, wipes its
// slot completely, and returns the teardown report naming the restored parent.
exit_lexicon_with_report :: proc "contextless" (
	state: ^Lexicons_State,
	console_id: u64,
	principal: u64,
) -> (report: Exit_Teardown_Report, refusal: pr.Lexicon_Refusal) {
	idx := find_console_slot(state, console_id)
	if idx < 0 || state.consoles[idx].principal != principal {
		state.counters.total_refusals += 1
		return {}, .Unknown_Console
	}
	for &other in state.consoles {
		if other.active && other.parent_console_id == console_id {
			state.counters.total_refusals += 1
			return {}, .Child_Console_Active
		}
	}

	slot := &state.consoles[idx]
	report = {
		exited_console_id          = slot.console_id,
		restored_parent_id         = slot.parent_console_id,
		restored_depth             = slot.depth > 0 ? slot.depth - 1 : 0,
		principal                  = slot.principal,
		applied_plan_hash_snapshot = slot.applied_plan_hash_snapshot,
		revoked_module_count       = slot.module_count,
		revoked_modules            = slot.modules,
		revoked_store_count        = slot.store_count,
		revoked_stores             = slot.stores,
	}
	slot^ = {}
	if state.counters.active_consoles > 0 {
		state.counters.active_consoles -= 1
	}
	state.counters.total_exits += 1
	state.counters.total_revoked_modules += u64(report.revoked_module_count)
	state.counters.total_revoked_stores += u64(report.revoked_store_count)
	return report, .None
}

// exit_lexicon closes the ephemeral child console console_id owned by
// principal and wipes its slot completely, leaving zero installed state.
exit_lexicon :: proc "contextless" (state: ^Lexicons_State, console_id: u64, principal: u64) -> pr.Lexicon_Refusal {
	_, refusal := exit_lexicon_with_report(state, console_id, principal)
	return refusal
}

// exit_current_lexicon implements exit(): pops the innermost active child
// lexicon console for principal, revoking its temporary module connections and
// store shares and restoring the parent console. Refuses with No_Active_Console
// when principal is not inside any lexicon console.
exit_current_lexicon :: proc "contextless" (
	state: ^Lexicons_State,
	principal: u64,
) -> (report: Exit_Teardown_Report, refusal: pr.Lexicon_Refusal) {
	best_id := u64(0)
	best_depth := u32(0)
	for &slot in state.consoles {
		if !slot.active || slot.principal != principal {
			continue
		}
		if slot.depth > best_depth || (slot.depth == best_depth && slot.console_id > best_id) {
			best_depth = slot.depth
			best_id = slot.console_id
		}
	}
	if best_id == 0 {
		state.counters.total_refusals += 1
		return {}, .No_Active_Console
	}
	return exit_lexicon_with_report(state, best_id, principal)
}

// active_console_for_principal returns the innermost active child console of
// principal, or found = false when principal is at the root console.
active_console_for_principal :: proc "contextless" (state: ^Lexicons_State, principal: u64) -> (ctx: Child_Console_Context, found: bool) {
	best_idx := -1
	best_depth := u32(0)
	best_id := u64(0)
	for &slot, idx in state.consoles {
		if !slot.active || slot.principal != principal {
			continue
		}
		if slot.depth > best_depth || (slot.depth == best_depth && slot.console_id > best_id) {
			best_depth = slot.depth
			best_id = slot.console_id
			best_idx = idx
		}
	}
	if best_idx < 0 {
		return {}, false
	}
	return state.consoles[best_idx], true
}

// active_console_count_for_principal returns the number of active child
// consoles currently open for principal.
active_console_count_for_principal :: proc "contextless" (state: ^Lexicons_State, principal: u64) -> u32 {
	count := u32(0)
	for &slot in state.consoles {
		if slot.active && slot.principal == principal {
			count += 1
		}
	}
	return count
}

// lookup_console returns the active Child_Console_Context for console_id.
lookup_console :: proc "contextless" (state: ^Lexicons_State, console_id: u64) -> (ctx: Child_Console_Context, found: bool) {
	idx := find_console_slot(state, console_id)
	if idx < 0 {
		return {}, false
	}
	return state.consoles[idx], true
}
