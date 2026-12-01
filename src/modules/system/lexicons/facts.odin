package lexicons_service

import "modus:contract/value_kinds"

// Log facts emitted by the delegated lexicons service.

FAILURE_FIELD_BYTES :: 96

// store is 1 when the root service gave the private store, else 0: with no
// store the service records no lexicon.
@(log_fact = "lexicons: ready, store {store}")
Service_Ready :: struct {
	store: u64,
}

@(log_fact = "lexicons: {failure}")
Service_Failed :: struct {
	failure: [96]u8,
}

#assert(size_of(Service_Failed) == FAILURE_FIELD_BYTES)

@(log_fact = "lexicons: opened child console {console_id} for principal {principal}")
Lexicon_Entered :: struct {
	console_id: u64,
	principal:  u64,
}

@(log_fact = "lexicons: closed child console {console_id} for principal {principal}")
Lexicon_Exited :: struct {
	console_id: u64,
	principal:  u64,
}

@(log_fact = "lexicons: refused command with refusal {refusal_code}")
Lexicon_Command_Refused :: struct {
	refusal_code: u64,
}

// lexicons.new made a lexicon of a principal, with the store of its name.
@(log_fact = "lexicons: made the lexicon {lexicon} of principal {principal}, with the store of its name for its source")
Lexicon_Made :: struct {
	principal: u64,
	lexicon:   value_kinds.Module_Name_Field,
}
