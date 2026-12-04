package bootstrap_chain

import "modus:contract/value_kinds"

// The log facts of the test module bootstrap_chain
// (src/md/features/log_facts.md). A text view is the last field.

// A check failed: what the test checked, and the value that it found.
@(log_fact = "bootstrap_chain: WRONG: {what} {value}")
Wrong :: struct {
	value: u64,
	what:  value_kinds.Text_View,
}

// A recipe of the stage builder was refused as the test asks: the word of
// the refusal (plans_recipes.Recipe_Refusal).
@(log_fact = "bootstrap_chain: the recipe of {what} was refused as asked: the refusal {refusal}")
Refused_As_Asked :: struct {
	refusal: u64,
	what:    value_kinds.Text_View,
}

// A stage gave its output through a recipe: its size and its hash, which
// the machine test compares with the run on the host.
@(log_fact = "bootstrap_chain: {what}: {size} bytes, hash {hash}")
Stage_Output :: struct {
	size: u64,
	hash: value_kinds.Hash_Field,
	what: value_kinds.Text_View,
}

// Every stage of the chain was substituted from recipes's content-addressed cache without rebuilding.
@(log_fact = "bootstrap_chain: substituted {stages} stages from cache without rebuilding")
Cache_Hits_Verified :: struct {
	stages: u64,
}

// Every stage of the chain passed the realisation check.
@(log_fact = "bootstrap_chain: checked {stages} stages from their realisations")
Chain_Checked :: struct {
	stages: u64,
}

// Both injected faults (missing realisation and one-byte mismatch) were caught.
@(log_fact = "bootstrap_chain: caught missing realisation ({missing_status}) and one-byte mismatch at offset {mismatch_offset}")
Chain_Faults_Caught :: struct {
	missing_status:  u64,
	mismatch_offset: u64,
}

// Each check passed.
@(log_fact = "bootstrap_chain: each stage gave the bytes of the host")
Done :: struct {}
