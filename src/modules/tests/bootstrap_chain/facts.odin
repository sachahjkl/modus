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

// Each check passed.
@(log_fact = "bootstrap_chain: each stage gave the bytes of the host")
Done :: struct {}
