// Lexicons contract: unified source resolver-plus-fetch records, and
// lexicon development specifications for lexicons.enter and exit
// (src/md/features/declarations.md). The pins of a lexicon are in the
// contract lexicon_pins.
//
// This is a contract package: it imports base and contract packages only,
// calls no kernel operation, and allocates no memory.
package plans_recipes

import "modus:contract/blake3"
import "modus:contract/enum_word"
import "modus:contract/lexicon_metadata"
import "modus:contract/object_cache"
import "modus:contract/powerbox"
import "modus:contract/text_encoding"

// Structural bounds on source resolver requests, and the development
// field of a lexicon.
MAX_UPSTREAM_REF_BYTES :: 128
MAX_SOURCE_ADDRESS_BYTES :: 256
MAX_DEVELOPMENT_MODULES :: 16
MAX_DEVELOPMENT_STORES :: 8
MAX_LEXICON_CONSOLE_DEPTH :: 4
MAX_DEVELOPMENT_CANONICAL_BYTES :: 4096

// Domain separation string for canonical lexicon development grant digests.
LEXICON_DEVELOPMENT_HASH_DOMAIN :: "modus lexicon development v1"

// Context slots for the delegated lexicons service.
LEXICONS_SERVICE_RING_SLOT :: 10
LEXICONS_SERVICE_REGION_SLOT :: 11
LEXICONS_CONTEXT_VALUE_DISPLAY_SLOT :: 0

// Closed set of actions handled by a source module under the unified resolver
// and fetcher contract.
Source_Resolver_Action :: enum u8 {
	None    = 0,
	Resolve = 1,
	Fetch   = 2,
}

// Closed set of statuses returned by a source module resolver or fetcher.
Source_Resolver_Status :: enum u8 {
	None              = 0,
	Ok                = 1,
	Refused           = 2,
	Network_Denied    = 3,
	Hash_Mismatch     = 4,
	Signature_Invalid = 5,
	Not_Found         = 6,
}

// Closed set of refusal reasons for the pins, source resolution, and the
// development field of a lexicon.
Lexicon_Refusal :: enum u8 {
	None                  = 0,
	Invalid_Pin_Name      = 1,
	Zero_Hash             = 2,
	Too_Many_Pins         = 4,
	Invalid_Upstream_Ref  = 5,
	Buffer_Too_Small      = 6,
	Unknown_Field         = 9,
	Missing_Field         = 10,
	Trailing_Tokens       = 12,
	Bad_Resolver_Action   = 13,
	Bad_Resolver_Status   = 14,
	Invalid_Address       = 15,
	Host_Mismatch         = 16,
	Hash_Mismatch         = 17,
	Too_Many_Modules      = 18,
	Too_Many_Stores       = 19,
	Invalid_Module_Name   = 20,
	Duplicate_Module      = 21,
	Invalid_Store_Name    = 22,
	Duplicate_Store       = 23,
	Bad_Store_Rights      = 24,
	Undeclared_Store      = 25,
	Store_Rights_Exceeded = 26,
	Pin_Not_Found          = 27,
	Console_Limit_Reached  = 28,
	Unknown_Console        = 29,
	Empty_Development      = 30,
	Unknown_Lexicon        = 31,
	Nesting_Depth_Exceeded = 32,
	No_Active_Console      = 33,
	Consent_Required       = 34,
	Untrusted_Consent      = 35,
	Child_Console_Active   = 36,
	Lexicon_Limit_Reached  = 37,
	Bad_Evaluation         = 38,
	Evaluation_Refused     = 39,
	Not_A_Lexicon          = 40,
	Store_Failed           = 41, // The private store did not take the write: the lexicon and its pins did not change.
	Store_Damaged          = 42, // The lexicon object of the private store does not decode, or names another lexicon.
	Pins_Refused           = 43, // The evaluation of pins.lex is not the one form of the pins (modus:contract/lexicon_pins).
	Metadata_Refused       = 44, // A metadata field of the lexicon or of an output broke a rule of lexicon_metadata.
	Output_Without_About   = 45, // A first-level output has no described(..., { about = "..." }) description.
	Path_Absent            = 46, // A documentation, changelog, mark, screenshot, or LicenseRef file is absent from the tree.
	Known_Vulnerability    = 47, // An output carries an .Affected vulnerability statement not accepted by the caller.
}

// Optional refusal detail naming the exact metadata refusal and offending
// field or output name when lexicon_declaration_of_evaluation refuses.
Lexicon_Refusal_Detail :: struct {
	metadata_refusal: lexicon_metadata.Metadata_Refusal,
	field_bytes:      [MAX_ENTRY_NAME_BYTES]u8,
	field_length:     u8,
}

// One input source summary extracted from a lexicon's `inputs` record.
Lexicon_Input_Source :: struct {
	name_bytes:  [MAX_ENTRY_NAME_BYTES]u8,
	name_length: u8,
	kind_bytes:  [32]u8,
	kind_length: u8,
	provenance:  lexicon_metadata.Source_Provenance,
}

// Closed set of commands accepted on the lexicons service ring. The pins
// of a lexicon are read and moved through the exports of the service.
Lexicons_Ring_Command :: enum u32 {
	None          = 0,
	Enter_Lexicon = 3,
	Exit_Lexicon  = 4,
}

// Unified resolver-plus-fetch request sent to any source module
// (catalog.git.source, catalog.jj.source, catalog.archive.source, follow).
Source_Resolver_Request :: struct {
	action_word:         u64,
	input_name_bytes:    [MAX_ENTRY_NAME_BYTES]u8,
	input_name_length:   u8,
	source_module_hash:  blake3.Hash,
	address_bytes:       [MAX_SOURCE_ADDRESS_BYTES]u8,
	address_length:      u16,
	allowed_host_bytes:  [powerbox.MAX_HOST_BYTES]u8,
	allowed_host_length: u16,
	requested_ref_bytes: [MAX_UPSTREAM_REF_BYTES]u8,
	requested_ref_length: u16,
	expected_tree_hash:  blake3.Hash,
	publisher_public_key: [object_cache.PUBLIC_KEY_SIZE]u8,
	has_publisher_key:   bool,
}

// Unified resolver-plus-fetch response returned by a source module.
Source_Resolver_Response :: struct {
	status_word:         u64,
	source_module_hash:  blake3.Hash,
	resolved_tree_hash:  blake3.Hash,
	resolved_ref_bytes:  [MAX_UPSTREAM_REF_BYTES]u8,
	resolved_ref_length: u16,
	release_number:      u64,
	publisher_signature: [object_cache.SIGNATURE_SIZE]u8,
}

// One module connected when entering a lexicon's child console.
Lexicon_Development_Module :: struct {
	name_bytes:  [MAX_ENTRY_NAME_BYTES]u8,
	name_length: u8,
	module_hash: blake3.Hash,
}

// One store granted to a lexicon's child console with attenuated rights.
Lexicon_Development_Store :: struct {
	name_bytes:  [MAX_ENTRY_NAME_BYTES]u8,
	name_length: u8,
	rights_word: u64,
}

// Declarative specification for lexicons.enter(lexicon): connects modules by
// hash and grants only stores the lexicon explicitly names, leaving nothing
// installed globally and never modifying the principal's applied plan.
Lexicon_Development_Spec :: struct {
	lexicon_tree_hash: blake3.Hash,
	principal:         u64,
	parent_console_id: u64,
	module_count:      u32,
	modules:           [MAX_DEVELOPMENT_MODULES]Lexicon_Development_Module,
	store_count:       u32,
	stores:            [MAX_DEVELOPMENT_STORES]Lexicon_Development_Store,
}

// Itemized grants added beyond the caller's current console session when
// entering a lexicon console. Any non-empty diff requires verified consent.
Lexicon_Development_Grant_Diff :: struct {
	spec_hash:          blake3.Hash,
	added_module_count: u32,
	added_modules:      [MAX_DEVELOPMENT_MODULES]Lexicon_Development_Module,
	added_store_count:  u32,
	added_stores:       [MAX_DEVELOPMENT_STORES]Lexicon_Development_Store,
	needs_consent:      bool,
}

// Evaluated lexicon declaration carrying its development field (or output
// builders and source store when the lexicon omits the development field).
Lexicon_Declaration :: struct {
	name_bytes:               [MAX_ENTRY_NAME_BYTES]u8,
	name_length:              u8,
	lexicon_tree_hash:        blake3.Hash,
	metadata:                 lexicon_metadata.Lexicon_Metadata,
	has_development_field:    bool,
	development_module_count: u32,
	development_modules:      [MAX_DEVELOPMENT_MODULES]Lexicon_Development_Module,
	development_store_count:  u32,
	development_stores:       [MAX_DEVELOPMENT_STORES]Lexicon_Development_Store,
	builder_module_count:     u32,
	builder_modules:          [MAX_DEVELOPMENT_MODULES]Lexicon_Development_Module,
	has_source_store:         bool,
	source_store_bytes:       [MAX_ENTRY_NAME_BYTES]u8,
	source_store_length:      u8,
}

// Single borders converting transport words into closed enum members.

source_resolver_action_of_word :: proc "contextless" (word: u64) -> (action: Source_Resolver_Action, ok: bool) {
	member := enum_word.member_of_word(Source_Resolver_Action, word) or_return
	if member == .None {
		return .None, false
	}
	return member, true
}

source_resolver_status_of_word :: proc "contextless" (word: u64) -> (status: Source_Resolver_Status, ok: bool) {
	member := enum_word.member_of_word(Source_Resolver_Status, word) or_return
	if member == .None {
		return .None, false
	}
	return member, true
}

lexicons_ring_command_of_word :: proc "contextless" (word: u32) -> (command: Lexicons_Ring_Command, ok: bool) {
	member := enum_word.member_of_word(Lexicons_Ring_Command, u64(word)) or_return
	if member == .None {
		return .None, false
	}
	return member, true
}

// Reserved Lex words that may never appear as pin or module field names.
@(private = "file", rodata)
LEX_RESERVED_WORDS := [?]string{"let", "in", "with", "_", "if", "then", "else", "true", "false"}

// lex_field_name_valid checks that name is a legal ASCII Lex record field name:
// starts with [A-Za-z_], continues with [A-Za-z0-9_], is not a reserved Lex
// keyword, and contains no path separator or dot.
lex_field_name_valid :: proc "contextless" (bytes: []u8) -> bool {
	if len(bytes) == 0 || len(bytes) > MAX_ENTRY_NAME_BYTES {
		return false
	}
	first := bytes[0]
	first_ok := (first >= 'a' && first <= 'z') || (first >= 'A' && first <= 'Z') || first == '_'
	if !first_ok {
		return false
	}
	for item in bytes[1:] {
		char_ok := (item >= 'a' && item <= 'z') || (item >= 'A' && item <= 'Z') || (item >= '0' && item <= '9') || item == '_'
		if !char_ok {
			return false
		}
	}
	candidate := string(bytes)
	for reserved in LEX_RESERVED_WORDS {
		if candidate == reserved {
			return false
		}
	}
	return true
}

// upstream_ref_valid checks that ref bytes are non-control UTF-8 without quote
// or backslash characters so canonical pins.lex formatting cannot be escaped or
// injected.
upstream_ref_valid :: proc "contextless" (bytes: []u8) -> bool {
	if len(bytes) > MAX_UPSTREAM_REF_BYTES {
		return false
	}
	if len(bytes) == 0 {
		return true
	}
	if !text_encoding.text_valid(bytes) {
		return false
	}
	for item in bytes {
		if item == '"' || item == '\\' {
			return false
		}
	}
	return true
}

// extract_address_host returns the host portion of an "https://host/..." or
// "http://host/..." address (stripping optional :port) for host-grant matching.
@(private = "file")
extract_address_host :: proc "contextless" (address: []u8) -> (host: []u8, ok: bool) {
	rest := address
	https_prefix := transmute([]u8)string("https://")
	http_prefix := transmute([]u8)string("http://")
	if len(rest) > len(https_prefix) && bytes_equal(rest[:len(https_prefix)], https_prefix) {
		rest = rest[len(https_prefix):]
	} else if len(rest) > len(http_prefix) && bytes_equal(rest[:len(http_prefix)], http_prefix) {
		rest = rest[len(http_prefix):]
	} else {
		return nil, false
	}
	end := 0
	for end < len(rest) && rest[end] != '/' && rest[end] != ':' && rest[end] != '?' {
		end += 1
	}
	if end == 0 {
		return nil, false
	}
	return rest[:end], true
}

@(private = "file")
ascii_lower_byte :: proc "contextless" (value: u8) -> u8 {
	if value >= 'A' && value <= 'Z' {
		return value + ('a' - 'A')
	}
	return value
}

@(private = "file")
hosts_equal_case_insensitive :: proc "contextless" (first, second: []u8) -> bool {
	if len(first) != len(second) {
		return false
	}
	for index in 0 ..< len(first) {
		if ascii_lower_byte(first[index]) != ascii_lower_byte(second[index]) {
			return false
		}
	}
	return true
}

// source_resolver_request_validate validates a unified resolver-plus-fetch
// request at the border. Ensures network grants cover ONLY the address host,
// and Fetch requests always carry an expected_tree_hash in advance.
source_resolver_request_validate :: proc "contextless" (request: ^Source_Resolver_Request) -> Lexicon_Refusal {
	if request == nil {
		return .Bad_Resolver_Action
	}
	action, action_ok := source_resolver_action_of_word(request.action_word)
	if !action_ok {
		return .Bad_Resolver_Action
	}
	if int(request.input_name_length) == 0 || int(request.input_name_length) > MAX_ENTRY_NAME_BYTES || !lex_field_name_valid(request.input_name_bytes[:request.input_name_length]) {
		return .Invalid_Pin_Name
	}
	if hash_is_zero(request.source_module_hash) {
		return .Zero_Hash
	}
	if int(request.address_length) == 0 || int(request.address_length) > MAX_SOURCE_ADDRESS_BYTES {
		return .Invalid_Address
	}
	address := request.address_bytes[:request.address_length]
	if !text_encoding.text_valid(address) {
		return .Invalid_Address
	}
	if int(request.allowed_host_length) == 0 || int(request.allowed_host_length) > powerbox.MAX_HOST_BYTES {
		return .Host_Mismatch
	}
	allowed_host := request.allowed_host_bytes[:request.allowed_host_length]
	if !powerbox.host_name_valid(allowed_host) {
		return .Host_Mismatch
	}
	address_host, host_ok := extract_address_host(address)
	if !host_ok {
		return .Invalid_Address
	}
	if !hosts_equal_case_insensitive(address_host, allowed_host) {
		return .Host_Mismatch
	}
	if int(request.requested_ref_length) > MAX_UPSTREAM_REF_BYTES || !upstream_ref_valid(request.requested_ref_bytes[:request.requested_ref_length]) {
		return .Invalid_Upstream_Ref
	}
	switch action {
	case .None:
		return .Bad_Resolver_Action
	case .Resolve:
	case .Fetch:
		if hash_is_zero(request.expected_tree_hash) {
			return .Zero_Hash
		}
	}
	return .None
}

// source_resolver_response_validate validates a source module response against
// its originating request. Refuses unknown statuses, source module mismatch,
// zero resolved tree hashes, and any Fetch whose output tree hash disagrees
// with expected_tree_hash.
source_resolver_response_validate :: proc "contextless" (
	request: ^Source_Resolver_Request,
	response: ^Source_Resolver_Response,
) -> Lexicon_Refusal {
	if req_refusal := source_resolver_request_validate(request); req_refusal != .None {
		return req_refusal
	}
	if response == nil {
		return .Bad_Resolver_Status
	}
	status, status_ok := source_resolver_status_of_word(response.status_word)
	if !status_ok {
		return .Bad_Resolver_Status
	}
	if response.source_module_hash != request.source_module_hash {
		return .Hash_Mismatch
	}
	if int(response.resolved_ref_length) > MAX_UPSTREAM_REF_BYTES || !upstream_ref_valid(response.resolved_ref_bytes[:response.resolved_ref_length]) {
		return .Invalid_Upstream_Ref
	}
	if status != .Ok {
		return .None
	}
	if hash_is_zero(response.resolved_tree_hash) {
		return .Zero_Hash
	}
	action, _ := source_resolver_action_of_word(request.action_word)
	if action == .Fetch && response.resolved_tree_hash != request.expected_tree_hash {
		return .Hash_Mismatch
	}
	return .None
}

@(private = "file")
store_rights_cover :: proc "contextless" (held, requested: Plan_Store_Rights) -> bool {
	switch held {
	case .None:
		return false
	case .Read_Only:
		return requested == .Read_Only
	case .Read_Write:
		return requested == .Read_Only || requested == .Read_Write
	}
	return false
}

// lexicon_development_module_make constructs a validated Lexicon_Development_Module.
lexicon_development_module_make :: proc "contextless" (name: string, module_hash: blake3.Hash) -> (mod: Lexicon_Development_Module, refusal: Lexicon_Refusal) {
	raw := transmute([]u8)name
	if !lex_field_name_valid(raw) {
		return {}, .Invalid_Module_Name
	}
	if hash_is_zero(module_hash) {
		return {}, .Zero_Hash
	}
	copy(mod.name_bytes[:len(raw)], raw)
	mod.name_length = u8(len(raw))
	mod.module_hash = module_hash
	return mod, .None
}

// lexicon_development_store_make constructs a validated Lexicon_Development_Store.
lexicon_development_store_make :: proc "contextless" (name: string, rights: Plan_Store_Rights) -> (store: Lexicon_Development_Store, refusal: Lexicon_Refusal) {
	raw := transmute([]u8)name
	if len(raw) == 0 || len(raw) > MAX_ENTRY_NAME_BYTES {
		return {}, .Invalid_Store_Name
	}
	copy(store.name_bytes[:len(raw)], raw)
	store.name_length = u8(len(raw))
	if !entry_name_valid(store.name_bytes[:], store.name_length) {
		return {}, .Invalid_Store_Name
	}
	if _, rights_ok := plan_store_rights_of_word(u64(rights)); !rights_ok {
		return {}, .Bad_Store_Rights
	}
	store.rights_word = u64(rights)
	return store, .None
}

// lexicon_development_spec_validate_structure validates the standalone structural
// invariants of a Lexicon_Development_Spec: non-zero lexicon tree hash, non-empty
// development specification, bounded counts, valid non-duplicate module names and
// hashes, and valid non-duplicate store names and rights words.
lexicon_development_spec_validate_structure :: proc "contextless" (
	spec: ^Lexicon_Development_Spec,
) -> (refusal: Lexicon_Refusal, bad_index: u32) {
	if spec == nil || hash_is_zero(spec.lexicon_tree_hash) {
		return .Zero_Hash, 0
	}
	if spec.module_count > MAX_DEVELOPMENT_MODULES {
		return .Too_Many_Modules, 0
	}
	if spec.store_count > MAX_DEVELOPMENT_STORES {
		return .Too_Many_Stores, 0
	}
	if spec.module_count == 0 && spec.store_count == 0 {
		return .Empty_Development, 0
	}

	for index in u32(0) ..< spec.module_count {
		mod := &spec.modules[index]
		if int(mod.name_length) == 0 || int(mod.name_length) > MAX_ENTRY_NAME_BYTES || !lex_field_name_valid(mod.name_bytes[:mod.name_length]) {
			return .Invalid_Module_Name, index
		}
		for pad in mod.name_bytes[mod.name_length:] {
			if pad != 0 {
				return .Invalid_Module_Name, index
			}
		}
		if hash_is_zero(mod.module_hash) {
			return .Zero_Hash, index
		}
		for earlier in u32(0) ..< index {
			prev := &spec.modules[earlier]
			if bytes_equal(prev.name_bytes[:prev.name_length], mod.name_bytes[:mod.name_length]) {
				return .Duplicate_Module, index
			}
		}
	}

	for index in u32(0) ..< spec.store_count {
		req_store := &spec.stores[index]
		if !entry_name_valid(req_store.name_bytes[:], req_store.name_length) {
			return .Invalid_Store_Name, index
		}
		if _, rights_ok := plan_store_rights_of_word(req_store.rights_word); !rights_ok {
			return .Bad_Store_Rights, index
		}
		for earlier in u32(0) ..< index {
			prev := &spec.stores[earlier]
			if bytes_equal(prev.name_bytes[:prev.name_length], req_store.name_bytes[:req_store.name_length]) {
				return .Duplicate_Store, index
			}
		}
	}
	return .None, 0
}

// lexicon_development_spec_validate validates a Lexicon_Development_Spec for
// lexicons.enter(lexicon) against the caller's held stores. Refuses zero
// lexicon tree hash, empty development specs, duplicate or invalid modules/stores,
// any store not declared in caller_stores, and any store whose requested
// rights exceed what the caller holds.
lexicon_development_spec_validate :: proc "contextless" (
	spec: ^Lexicon_Development_Spec,
	caller_stores: []Lexicon_Development_Store,
) -> (refusal: Lexicon_Refusal, bad_index: u32) {
	if struct_ref, struct_bad := lexicon_development_spec_validate_structure(spec); struct_ref != .None {
		return struct_ref, struct_bad
	}

	for index in u32(0) ..< spec.store_count {
		req_store := &spec.stores[index]
		req_rights, _ := plan_store_rights_of_word(req_store.rights_word)

		// Verify caller holds the declared store with covering rights.
		matched_store := false
		rights_covered := false
		for &held_store in caller_stores {
			if int(held_store.name_length) > MAX_ENTRY_NAME_BYTES {
				continue
			}
			if !bytes_equal(held_store.name_bytes[:held_store.name_length], req_store.name_bytes[:req_store.name_length]) {
				continue
			}
			matched_store = true
			held_rights, held_ok := plan_store_rights_of_word(held_store.rights_word)
			if held_ok && store_rights_cover(held_rights, req_rights) {
				rights_covered = true
			}
			break
		}
		if !matched_store {
			return .Undeclared_Store, index
		}
		if !rights_covered {
			return .Store_Rights_Exceeded, index
		}
	}
	return .None, 0
}

// lexicon_development_spec_hash computes the order-independent canonical BLAKE3
// digest of a validated Lexicon_Development_Spec so trusted Display consent binds
// to the exact modules and store grants of the child console.
lexicon_development_spec_hash :: proc "contextless" (spec: ^Lexicon_Development_Spec) -> (digest: blake3.Hash, refusal: Lexicon_Refusal) {
	if struct_ref, _ := lexicon_development_spec_validate_structure(spec); struct_ref != .None {
		return {}, struct_ref
	}

	mod_order: [MAX_DEVELOPMENT_MODULES]u32
	for i in u32(0) ..< spec.module_count {
		mod_order[i] = i
	}
	for i in u32(1) ..< spec.module_count {
		key := mod_order[i]
		key_name := spec.modules[key].name_bytes[:spec.modules[key].name_length]
		j := int(i) - 1
		for j >= 0 {
			cur := &spec.modules[mod_order[j]]
			if compare_bytes(cur.name_bytes[:cur.name_length], key_name) <= 0 {
				break
			}
			mod_order[j + 1] = mod_order[j]
			j -= 1
		}
		mod_order[j + 1] = key
	}

	store_order: [MAX_DEVELOPMENT_STORES]u32
	for i in u32(0) ..< spec.store_count {
		store_order[i] = i
	}
	for i in u32(1) ..< spec.store_count {
		key := store_order[i]
		key_name := spec.stores[key].name_bytes[:spec.stores[key].name_length]
		j := int(i) - 1
		for j >= 0 {
			cur := &spec.stores[store_order[j]]
			if compare_bytes(cur.name_bytes[:cur.name_length], key_name) <= 0 {
				break
			}
			store_order[j + 1] = store_order[j]
			j -= 1
		}
		store_order[j + 1] = key
	}

	buf: [MAX_DEVELOPMENT_CANONICAL_BYTES]u8
	enc := Canonical_Encoder{buffer = buf[:]}
	encoder_raw_bytes(&enc, spec.lexicon_tree_hash[:])
	encoder_u64(&enc, spec.principal)
	encoder_u32(&enc, spec.module_count)
	for pos in u32(0) ..< spec.module_count {
		mod := &spec.modules[mod_order[pos]]
		encoder_bytes(&enc, mod.name_bytes[:mod.name_length])
		encoder_raw_bytes(&enc, mod.module_hash[:])
	}
	encoder_u32(&enc, spec.store_count)
	for pos in u32(0) ..< spec.store_count {
		st := &spec.stores[store_order[pos]]
		encoder_bytes(&enc, st.name_bytes[:st.name_length])
		encoder_u64(&enc, st.rights_word)
	}
	if enc.overflow {
		return {}, .Buffer_Too_Small
	}
	return blake3.derive_key(LEXICON_DEVELOPMENT_HASH_DOMAIN, buf[:enc.position]), .None
}

// lexicon_development_grant_diff computes which module connections and store
// grants requested by spec lie outside the caller's current console session.
// Any added module or uncovered/widened store sets needs_consent = true.
lexicon_development_grant_diff :: proc "contextless" (
	spec: ^Lexicon_Development_Spec,
	session_stores: []Lexicon_Development_Store,
	session_modules: []Lexicon_Development_Module,
) -> (diff: Lexicon_Development_Grant_Diff, refusal: Lexicon_Refusal) {
	spec_hash, hash_ref := lexicon_development_spec_hash(spec)
	if hash_ref != .None {
		return {}, hash_ref
	}
	diff.spec_hash = spec_hash

	for index in u32(0) ..< spec.module_count {
		req_mod := spec.modules[index]
		covered := false
		for &held_mod in session_modules {
			if int(held_mod.name_length) > MAX_ENTRY_NAME_BYTES {
				continue
			}
			if bytes_equal(held_mod.name_bytes[:held_mod.name_length], req_mod.name_bytes[:req_mod.name_length]) &&
			   held_mod.module_hash == req_mod.module_hash {
				covered = true
				break
			}
		}
		if !covered {
			diff.added_modules[diff.added_module_count] = req_mod
			diff.added_module_count += 1
		}
	}

	for index in u32(0) ..< spec.store_count {
		req_store := spec.stores[index]
		req_rights, _ := plan_store_rights_of_word(req_store.rights_word)
		covered := false
		for &held_store in session_stores {
			if int(held_store.name_length) > MAX_ENTRY_NAME_BYTES {
				continue
			}
			if !bytes_equal(held_store.name_bytes[:held_store.name_length], req_store.name_bytes[:req_store.name_length]) {
				continue
			}
			held_rights, held_ok := plan_store_rights_of_word(held_store.rights_word)
			if held_ok && store_rights_cover(held_rights, req_rights) {
				covered = true
			}
			break
		}
		if !covered {
			diff.added_stores[diff.added_store_count] = req_store
			diff.added_store_count += 1
		}
	}

	diff.needs_consent = diff.added_module_count > 0 || diff.added_store_count > 0
	return diff, .None
}

// lexicon_development_spec_from_declaration constructs an isolated
// Lexicon_Development_Spec from a Lexicon_Declaration's development field (or
// from its output builders and source store with Read_Write when no development
// field is declared). Refuses unknown lexicons and empty development fields
// cleanly.
lexicon_development_spec_from_declaration :: proc "contextless" (
	decl: ^Lexicon_Declaration,
	principal: u64,
	parent_console_id: u64 = 0,
) -> (spec: Lexicon_Development_Spec, refusal: Lexicon_Refusal) {
	if decl == nil || hash_is_zero(decl.lexicon_tree_hash) {
		return {}, .Unknown_Lexicon
	}
	spec.lexicon_tree_hash = decl.lexicon_tree_hash
	spec.principal = principal
	spec.parent_console_id = parent_console_id

	if decl.has_development_field {
		if decl.development_module_count > MAX_DEVELOPMENT_MODULES {
			return {}, .Too_Many_Modules
		}
		if decl.development_store_count > MAX_DEVELOPMENT_STORES {
			return {}, .Too_Many_Stores
		}
		spec.module_count = decl.development_module_count
		for i in u32(0) ..< decl.development_module_count {
			spec.modules[i] = decl.development_modules[i]
		}
		spec.store_count = decl.development_store_count
		for i in u32(0) ..< decl.development_store_count {
			spec.stores[i] = decl.development_stores[i]
		}
	} else {
		if decl.builder_module_count > MAX_DEVELOPMENT_MODULES {
			return {}, .Too_Many_Modules
		}
		spec.module_count = decl.builder_module_count
		for i in u32(0) ..< decl.builder_module_count {
			spec.modules[i] = decl.builder_modules[i]
		}
		if decl.has_source_store {
			if !entry_name_valid(decl.source_store_bytes[:], decl.source_store_length) {
				return {}, .Invalid_Store_Name
			}
			spec.stores[0] = {
				name_bytes  = decl.source_store_bytes,
				name_length = decl.source_store_length,
				rights_word = u64(Plan_Store_Rights.Read_Write),
			}
			spec.store_count = 1
		}
	}

	if struct_ref, _ := lexicon_development_spec_validate_structure(&spec); struct_ref != .None {
		return {}, struct_ref
	}
	return spec, .None
}
