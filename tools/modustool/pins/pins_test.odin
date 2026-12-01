#+build !freestanding
package pins

import "core:fmt"
import "core:os"
import "core:strings"
import "core:testing"
import "modus:contract/blake3"
import "modus:contract/lexicon_pins"
import "modus:contract/tree_hash"
import "modus:lex_parser"
import "modus:lex_tools"

@(private = "file")
TREE_HEX :: "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"

@(private = "file")
COMMIT :: "a2fced8cfaca4c44b980fabed8702575b2a9558e"

@(private = "file")
NIX_HASH :: "sha256-S1mPcqLfIfIt9BteUTsDSpAUl/Vhar+OeA3GV2lEFb4="

@(private = "file")
LEXICON :: `lexicon {
  inputs = {
    lexpkgs = github("sachahjkl/lexpkgs", branch = "main"),
  },
}
`

@(private = "file")
pin_text :: proc(name, address, commit, nix_hash, tree: string) -> string {
	return strings.concatenate({
		"{\n  ", name, " = {\n",
		"    address = ", address, ",\n",
		"    commit = ", commit, ",\n",
		"    nix_archive_hash = ", nix_hash, ",\n",
		"    tree = ", tree, ",\n",
		"  },\n}\n",
	}, context.temp_allocator)
}

@(private = "file")
good_pins :: proc() -> string {
	return pin_text("lexpkgs", "\"https://github.com/sachahjkl/lexpkgs\"", "\"" + COMMIT + "\"", "\"" + NIX_HASH + "\"", "blake3:" + TREE_HEX)
}

@(private = "file")
expect_refusal :: proc(t: ^testing.T, lexicon_text, pins_text: string, wanted: Pins_Refusal, loc := #caller_location) {
	_, _, problem := pins_check(lexicon_text, pins_text)
	testing.expectf(t, problem.refusal == wanted, "refusal %v, wanted %v (%s)", problem.refusal, wanted, problem_sentence(problem), loc = loc)
	testing.expect(t, problem_sentence(problem) != "", loc = loc)
}

// expect_pin_refusal checks a refusal of the reader of the contract, which
// the tool gives as Pin_Refused.
@(private = "file")
expect_pin_refusal :: proc(t: ^testing.T, lexicon_text, pins_text: string, wanted: lexicon_pins.Pins_Refusal, loc := #caller_location) -> lexicon_pins.Pins_Problem {
	_, _, problem := pins_check(lexicon_text, pins_text)
	testing.expectf(t, problem.refusal == .Pin_Refused && problem.pin_problem.refusal == wanted, "refusal %v %v, wanted Pin_Refused %v (%s)", problem.refusal, problem.pin_problem.refusal, wanted, problem_sentence(problem), loc = loc)
	testing.expect(t, problem_sentence(problem) != "", loc = loc)
	return problem.pin_problem
}

// A pin with each field of a wrong form is refused, before any pin is
// accepted: the edges of each format first.
@(test)
pins_refuse_each_field_of_a_wrong_form :: proc(t: ^testing.T) {
	address := "\"https://github.com/sachahjkl/lexpkgs\""
	commit := "\"" + COMMIT + "\""
	nix_hash := "\"" + NIX_HASH + "\""
	tree := "blake3:" + TREE_HEX

	// A pin with no commit, and a pin of the host with no Nix archive hash.
	no_commit := strings.concatenate({"{\n  lexpkgs = {\n    address = ", address, ",\n    nix_archive_hash = ", nix_hash, ",\n    tree = ", tree, ",\n  },\n}\n"}, context.temp_allocator)
	missing := expect_pin_refusal(t, LEXICON, no_commit, .Field_Missing)
	testing.expect(t, missing.pin == "lexpkgs" && missing.field == "commit")
	no_nix_hash := strings.concatenate({"{\n  lexpkgs = {\n    address = ", address, ",\n    commit = ", commit, ",\n    tree = ", tree, ",\n  },\n}\n"}, context.temp_allocator)
	expect_refusal(t, LEXICON, no_nix_hash, .Field_Missing)
	// A field of the one form that the Nix reader of the host does not read.
	extra := strings.concatenate({"{\n  lexpkgs = {\n    address = ", address, ",\n    branch = \"main\",\n    commit = ", commit, ",\n    nix_archive_hash = ", nix_hash, ",\n    tree = ", tree, ",\n  },\n}\n"}, context.temp_allocator)
	expect_refusal(t, LEXICON, extra, .Field_Unknown)
	// A field that no pin has: the fields of the old form of the service.
	old_form := strings.concatenate({"{\n  lexpkgs = {\n    ref = \"main\",\n    source = ", tree, ",\n    tree = ", tree, ",\n  },\n}\n"}, context.temp_allocator)
	unknown := expect_pin_refusal(t, LEXICON, old_form, .Field_Unknown)
	testing.expect_value(t, unknown.field, "ref")

	// A commit of 39 digits, of 41, with an upper case digit, with a letter past f, empty.
	for bad in ([?]string{COMMIT[:39], COMMIT + "0", "A" + COMMIT[1:], "g" + COMMIT[1:], ""}) {
		expect_pin_refusal(t, LEXICON, pin_text("lexpkgs", address, strings.concatenate({"\"", bad, "\""}, context.temp_allocator), nix_hash, tree), .Commit_Not_Valid)
	}
	// A commit given as a hash, not a text.
	expect_pin_refusal(t, LEXICON, pin_text("lexpkgs", address, tree, nix_hash, tree), .Field_Wrong_Kind)

	// A tree hash of 63 digits, of 65, in upper case, of another algorithm:
	// the one parser refuses the literal.
	for bad in ([?]string{"blake3:" + TREE_HEX[:63], "blake3:" + TREE_HEX + "0", strings.concatenate({"blake3:", strings.to_upper(TREE_HEX, context.temp_allocator)}, context.temp_allocator), "sha256:" + TREE_HEX}) {
		refused := expect_pin_refusal(t, LEXICON, pin_text("lexpkgs", address, commit, nix_hash, bad), .Evaluation_Refused)
		// The literal is on line 6 of the pin text: the refusal names its place.
		testing.expectf(t, refused.line == 6 && refused.column > 0, "%q: place %d:%d", bad, refused.line, refused.column)
	}
	// A tree hash given as a text.
	expect_pin_refusal(t, LEXICON, pin_text("lexpkgs", address, commit, nix_hash, "\"blake3:" + TREE_HEX + "\""), .Field_Wrong_Kind)

	// A Nix archive hash with no padding, one character short, of another
	// algorithm, with a character outside base64, in hexadecimal.
	for bad in ([?]string{NIX_HASH[:len(NIX_HASH) - 1] + "A", NIX_HASH[1:], "sha512-" + NIX_HASH[7:], NIX_HASH[:20] + "-" + NIX_HASH[21:], "sha256:" + TREE_HEX}) {
		expect_pin_refusal(t, LEXICON, pin_text("lexpkgs", address, commit, strings.concatenate({"\"", bad, "\""}, context.temp_allocator), tree), .Nix_Archive_Hash_Not_Valid)
	}

	// An address of another host, with no repository name, with a quote or
	// a dollar sign escaped into it; an interpolation evaluates to a valid
	// address, and its text is not the canonical form.
	expect_refusal(t, LEXICON, pin_text("lexpkgs", "\"https://gitlab.com/sachahjkl/lexpkgs\"", commit, nix_hash, tree), .Address_Not_Valid)
	expect_refusal(t, LEXICON, pin_text("lexpkgs", "\"https://github.com/sachahjkl\"", commit, nix_hash, tree), .Address_Not_Valid)
	expect_pin_refusal(t, LEXICON, pin_text("lexpkgs", "\"https://github.com/sachahjkl/lex\\\"pkgs\"", commit, nix_hash, tree), .Text_Not_Literal)
	expect_pin_refusal(t, LEXICON, pin_text("lexpkgs", "\"https://github.com/sachahjkl/lex\\$pkgs\"", commit, nix_hash, tree), .Text_Not_Literal)
	expect_refusal(t, LEXICON, pin_text("lexpkgs", "\"https://github.com/$" + "{\"sachahjkl\"}/lexpkgs\"", commit, nix_hash, tree), .Not_Canonical)

	// A name with an upper case letter, which the Nix reader does not match.
	expect_pin_refusal(t, LEXICON, pin_text("Lexpkgs", address, commit, nix_hash, tree), .Name_Not_Valid)
	// A pin that is not a record, and a lock that is not a record.
	expect_pin_refusal(t, LEXICON, "{\n  lexpkgs = \"main\",\n}\n", .Pin_Not_A_Record)
	expect_pin_refusal(t, LEXICON, "\"lexpkgs\"\n", .Not_A_Record)
	// A text that is not Lex: the refusal of the parser, with its place.
	not_lex := expect_pin_refusal(t, LEXICON, "lexpkgs: pinned\n", .Evaluation_Refused)
	testing.expect(t, not_lex.line == 1 && not_lex.column > 0)
}

// The lock and the declaration must agree, name for name, and the lock
// must be its own canonical rewrite.
@(test)
pins_refuse_a_lock_that_does_not_agree :: proc(t: ^testing.T) {
	good := good_pins()

	// A pin that lexicon.lex does not declare.
	other_name := strings.concatenate({good[:len(good) - 2], "  other = {\n    address = \"https://github.com/sachahjkl/other\",\n    commit = \"", COMMIT, "\",\n    nix_archive_hash = \"", NIX_HASH, "\",\n    tree = blake3:", TREE_HEX, ",\n  },\n}\n"}, context.temp_allocator)
	expect_refusal(t, LEXICON, other_name, .Pin_Not_Declared)
	// An input that has no pin: an empty lock, in its canonical form.
	expect_refusal(t, LEXICON, "{}\n", .Input_Not_Pinned)
	// An empty lock on two lines is not the canonical form.
	expect_refusal(t, LEXICON, "{\n}\n", .Not_Canonical)
	// A duplicate name: the one parser refuses it.
	duplicate := strings.concatenate({good[:len(good) - 2], good[2:]}, context.temp_allocator)
	expect_pin_refusal(t, LEXICON, duplicate, .Evaluation_Refused)
	// A pin whose address is not the declared one.
	expect_refusal(t, LEXICON, pin_text("lexpkgs", "\"https://github.com/sachahjkl/other\"", "\"" + COMMIT + "\"", "\"" + NIX_HASH + "\"", "blake3:" + TREE_HEX), .Address_Not_Declared)
	// A fixed commit in the declaration that the pin does not hold.
	fixed, _ := strings.replace_all(LEXICON, "branch = \"main\"", "commit = \"0000000000000000000000000000000000000000\"", context.temp_allocator)
	expect_refusal(t, fixed, good, .Commit_Not_Declared)

	// Not canonical: a comment, one space more, the fields in another order,
	// no final newline, a field on the line of another.
	expect_refusal(t, LEXICON, strings.concatenate({"// pins\n", good}, context.temp_allocator), .Not_Canonical)
	spaced, _ := strings.replace(good, "  lexpkgs", "   lexpkgs", 1, context.temp_allocator)
	expect_refusal(t, LEXICON, spaced, .Not_Canonical)
	reordered := strings.concatenate({"{\n  lexpkgs = {\n    commit = \"", COMMIT, "\",\n    address = \"https://github.com/sachahjkl/lexpkgs\",\n    nix_archive_hash = \"", NIX_HASH, "\",\n    tree = blake3:", TREE_HEX, ",\n  },\n}\n"}, context.temp_allocator)
	expect_refusal(t, LEXICON, reordered, .Not_Canonical)
	expect_refusal(t, LEXICON, good[:len(good) - 1], .Not_Canonical)
	joined, _ := strings.replace(good, ",\n    commit", ", commit", 1, context.temp_allocator)
	expect_refusal(t, LEXICON, joined, .Not_Canonical)

	// The last case: the two files agree.
	inputs, pins, problem := pins_check(LEXICON, good)
	testing.expect_value(t, problem.refusal, Pins_Refusal.None)
	testing.expect_value(t, len(inputs), 1)
	testing.expect_value(t, len(pins), 1)
}

@(private = "file")
expect_declared :: proc(t: ^testing.T, lexicon_text: string, wanted: Pins_Refusal, loc := #caller_location) {
	_, problem := declared_inputs_read(lexicon_text)
	testing.expectf(t, problem.refusal == wanted, "refusal %v, wanted %v (%s)", problem.refusal, wanted, problem_sentence(problem), loc = loc)
}

@(private = "file")
with_call :: proc(call: string) -> string {
	return strings.concatenate({"lexicon { inputs = { lexpkgs = ", call, " } }\n"}, context.temp_allocator)
}

// A declared input names exactly one reference, of a valid form, through
// a source function of the evaluation.
@(test)
declared_inputs_refuse_a_wrong_source :: proc(t: ^testing.T) {
	expect_declared(t, with_call("github(\"sachahjkl/lexpkgs\")"), .Reference_Missing)
	// Two references: the source function refuses the call; a record that
	// the text writes with two is refused by the host.
	expect_declared(t, with_call("github(\"sachahjkl/lexpkgs\", branch = \"main\", tag = \"v1\")"), .Evaluation_Refused)
	expect_declared(t, with_call("{ kind = \"github\", repository = \"a/b\", branch = \"main\", tag = \"v1\" }"), .Reference_Twice)
	// An input named as a name of the evaluation, and the catalog of the
	// machine, which a declaration does not read.
	expect_declared(t, "lexicon { inputs = { here = github(\"a/b\", branch = \"main\") } }\n", .Evaluation_Refused)
	expect_declared(t, "lexicon { inputs = { lexpkgs = catalog.github.source(repository = \"a/b\", branch = \"main\") } }\n", .Evaluation_Refused)
	expect_declared(t, with_call("github(\"sachahjkl\", branch = \"main\")"), .Repository_Not_Valid)
	expect_declared(t, with_call("github(\"sachahjkl/..\", branch = \"main\")"), .Repository_Not_Valid)
	expect_declared(t, with_call("github(\"a/b\", commit = \"abc\")"), .Commit_Not_Valid)
	expect_declared(t, with_call("github(\"a/b\", newest_tag = \"v1\")"), .Version_Pattern_Not_Valid)
	expect_declared(t, with_call("github(\"a/b\", newest_tag = \"v{version}{version}\")"), .Version_Pattern_Not_Valid)
	// An argument that the function does not have: the evaluator refuses the call.
	expect_declared(t, with_call("github(\"a/b\", ref = \"main\")"), .Evaluation_Refused)
	// A source of a kind that the host does not resolve.
	expect_declared(t, with_call("{ kind = \"gitlab\", repository = \"a/b\", branch = \"main\" }"), .Source_Kind_Unknown)
	expect_declared(t, with_call("\"https://github.com/a/b\""), .Source_Not_A_Record)
	expect_declared(t, "lexicon { inputs = { Lexpkgs = github(\"a/b\", branch = \"main\") } }\n", .Name_Not_Valid)

	// The last case: a let function as a short name of a host.
	aliased := "let\n  mine = (name, branch) => github(\"sachahjkl/\" + name, branch = branch),\nin\nlexicon { inputs = { lexpkgs = mine(\"lexpkgs\", \"main\") } }\n"
	inputs, problem := declared_inputs_read(aliased)
	testing.expectf(t, problem.refusal == .None, "%s", problem_sentence(problem))
	testing.expect_value(t, len(inputs), 1)
	if len(inputs) == 1 {
		testing.expect_value(t, inputs[0].address, "https://github.com/sachahjkl/lexpkgs")
		testing.expect_value(t, inputs[0].reference_kind, Reference_Kind.Branch)
		testing.expect_value(t, inputs[0].reference, "main")
	}
}

// Write then read gives the same pins, the text is a formatted text of
// Lex, and a second write gives the same bytes.
@(test)
pins_canonical_form_round_trips :: proc(t: ^testing.T) {
	tree_a, tree_b: blake3.Hash
	for index in 0 ..< len(tree_a) {
		tree_a[index] = u8(index)
		tree_b[index] = u8(255 - index)
	}
	zeta, _, _ := lexicon_pins.pin_make("zeta", "https://github.com/a/zeta", COMMIT, tree_b)
	alpha, _, _ := lexicon_pins.pin_make("alpha_1", "https://github.com/a/alpha", COMMIT, tree_a)
	testing.expect(t, lexicon_pins.pin_nix_archive_hash_set(&zeta, NIX_HASH) && lexicon_pins.pin_nix_archive_hash_set(&alpha, NIX_HASH))
	written := []Pin{zeta, alpha}
	text := pins_canonical_text(written, context.temp_allocator)
	read, problem := pins_read(text)
	testing.expectf(t, problem.refusal == .None, "%s", problem_sentence(problem))
	testing.expect_value(t, len(read), 2)
	if len(read) == 2 {
		testing.expect_value(t, read[0], written[1])
		testing.expect_value(t, read[1], written[0])
	}
	testing.expect_value(t, pins_canonical_text(read, context.temp_allocator), text)

	formatted := make([]u8, 4 * len(text), context.temp_allocator)
	length, format_error := lex_tools.lex_format(text, formatted)
	testing.expect_value(t, format_error, lex_tools.Format_Error.None)
	testing.expect_value(t, string(formatted[:length]), text)

	// An empty lock is {} on one line: a formatted text of Lex with no
	// lint diagnostic. It reads as no pin and writes the same bytes.
	empty := pins_canonical_text(nil, context.temp_allocator)
	testing.expect_value(t, empty, "{}\n")
	none, empty_problem := pins_read(empty)
	testing.expectf(t, empty_problem.refusal == .None, "%s", problem_sentence(empty_problem))
	testing.expect_value(t, len(none), 0)
	empty_formatted := make([]u8, 64, context.temp_allocator)
	empty_length, empty_format_error := lex_tools.lex_format(empty, empty_formatted)
	testing.expect(t, empty_format_error == .None && string(empty_formatted[:empty_length]) == empty)
	diagnostics: [8]lex_tools.Lint_Diagnostic
	diagnostic_count, _ := lex_tools.lex_lint(empty, diagnostics[:])
	testing.expect_value(t, diagnostic_count, 0)
}

// The contract keeps its own list of the words of Lex, as it cannot import
// the parser: each word of the parser is no name of a pin, and a name that
// the parser takes is one.
@(test)
pin_names_refuse_each_word_of_lex :: proc(t: ^testing.T) {
	testing.expect_value(t, len(lexicon_pins.WORDS_OF_LEX), len(lex_parser.WORDS_OF_LEX))
	for word in lex_parser.WORDS_OF_LEX {
		testing.expectf(t, !lexicon_pins.name_valid(word), "%q is a word of Lex and a valid name of a pin", word)
	}
	testing.expect(t, lexicon_pins.name_valid("lexpkgs") && lex_parser.name_valid("lexpkgs"))
}

// The answer of git ls-remote, read with no network.
@(test)
references_resolve_from_a_listing :: proc(t: ^testing.T) {
	c1 := "1111111111111111111111111111111111111111"
	c2 := "2222222222222222222222222222222222222222"
	c3 := "3333333333333333333333333333333333333333"
	c4 := "4444444444444444444444444444444444444444"
	listing := strings.concatenate({
		c1, "\tHEAD\n",
		c1, "\trefs/heads/main\n",
		c2, "\trefs/tags/v1.9.0\n",
		c3, "\trefs/tags/v1.10.0\n",
		c4, "\trefs/tags/v1.10.0^{}\n",
		c2, "\trefs/tags/v2.0-rc1\n",
		c2, "\trefs/tags/v01.9.9\n",
		"not a commit\trefs/heads/other\n",
	}, context.temp_allocator)

	// What is absent is refused with a reason.
	commit, detail := commit_of_reference(listing, .Branch, "other")
	testing.expect(t, commit == "" && detail != "")
	commit, detail = commit_of_reference(listing, .Tag, "v3")
	testing.expect(t, commit == "" && detail != "")
	commit, detail = commit_of_reference(listing, .Newest_Tag, "release-{version}")
	testing.expect(t, commit == "" && detail != "")
	// A branch is not a tag of the same name.
	commit, _ = commit_of_reference(listing, .Tag, "main")
	testing.expect_value(t, commit, "")

	// The peeled commit of an annotated tag; 1.10 is newer than 1.9 and
	// than 01.9.9; a release candidate does not match.
	commit, _ = commit_of_reference(listing, .Tag, "v1.10.0")
	testing.expect_value(t, commit, c4)
	commit, _ = commit_of_reference(listing, .Newest_Tag, "v{version}")
	testing.expect_value(t, commit, c4)
	commit, _ = commit_of_reference(listing, .Branch, "main")
	testing.expect_value(t, commit, c1)
	commit, _ = commit_of_reference(listing, .Commit, c3)
	testing.expect_value(t, commit, c3)
}

@(test)
versions_compare_as_numbers :: proc(t: ^testing.T) {
	_, matches := version_of_tag("v{version}", "v")
	testing.expect(t, !matches)
	_, matches = version_of_tag("v{version}", "v1..2")
	testing.expect(t, !matches)
	_, matches = version_of_tag("v{version}", "v1.2-rc1")
	testing.expect(t, !matches)
	_, matches = version_of_tag("v{version}", "w1.2")
	testing.expect(t, !matches)
	v1_9, _ := version_of_tag("v{version}", "v1.9")
	v1_10, _ := version_of_tag("v{version}", "v1.10")
	v1_10_0, _ := version_of_tag("v{version}", "v1.10.0")
	v0010, _ := version_of_tag("v{version}", "v0010")
	v9, _ := version_of_tag("v{version}", "v9")
	big, _ := version_of_tag("v{version}", "v99999999999999999999999")
	testing.expect(t, version_less(v1_9, v1_10) && !version_less(v1_10, v1_9))
	testing.expect(t, version_less(v1_10, v1_10_0))
	testing.expect(t, version_less(v9, v0010))
	testing.expect(t, version_less(v9, big))
	testing.expect(t, !version_less(v1_9, v1_9))
}

@(test)
prefetch_answer_refuses_a_wrong_answer :: proc(t: ^testing.T) {
	_, _, detail := prefetch_answer_read("not json")
	testing.expect(t, detail != "")
	_, _, detail = prefetch_answer_read("{\"hash\":\"sha256-short\",\"storePath\":\"/nix/store/x-source\"}")
	testing.expect(t, detail != "")
	_, _, detail = prefetch_answer_read("{\"hash\":\"" + NIX_HASH + "\",\"storePath\":\"/tmp/x\"}")
	testing.expect(t, detail != "")
	store_path, nix_hash, last := prefetch_answer_read("{\"hash\":\"" + NIX_HASH + "\",\"locked\":{},\"storePath\":\"/nix/store/x-source\"}")
	testing.expect_value(t, last, "")
	testing.expect_value(t, store_path, "/nix/store/x-source")
	testing.expect_value(t, nix_hash, NIX_HASH)
}

@(private = "file")
entry_of :: proc(kind: tree_hash.Tree_Entry_Kind, name: string, hash: blake3.Hash) -> tree_hash.Tree_Entry {
	entry, _ := tree_hash.tree_entry_make(kind, name, hash)
	return entry
}

@(private = "file")
node_of :: proc(entries: ..tree_hash.Tree_Entry) -> blake3.Hash {
	encoded := make([]u8, tree_hash.tree_encoded_size(entries), context.temp_allocator)
	written, _ := tree_hash.tree_encode(entries, encoded)
	hash, _ := tree_hash.tree_hash(encoded[:written])
	return hash
}

@(private = "file")
part_over :: proc(first: tree_hash.Tree_Entry, hash: blake3.Hash) -> tree_hash.Tree_Entry {
	part := first
	part.kind = .Part
	part.hash = hash
	return part
}

// A folder at the bound is one node; one past it is nodes of entries
// under nodes of parts, cut as tree_hash states.
@(test)
entries_cut_into_nodes_at_the_shape :: proc(t: ^testing.T) {
	shape := tree_hash.Folder_Shape{node_entries = 2, part_fanout = 2}
	sorted: [5]tree_hash.Tree_Entry
	for name, index in ([?]string{"a", "b", "c", "d", "e"}) {
		sorted[index] = entry_of(.Object, name, blake3.hash(transmute([]u8)name))
	}
	entries := [5]tree_hash.Tree_Entry{sorted[4], sorted[2], sorted[0], sorted[3], sorted[1]}

	// Two entries: one node, at the bound.
	two := [2]tree_hash.Tree_Entry{sorted[1], sorted[0]}
	hash, ok := entries_tree_hash(two[:], shape)
	testing.expect(t, ok)
	testing.expect_value(t, hash, node_of(sorted[0], sorted[1]))

	// Three entries, one past the bound: [a b] [c] under a root of two parts.
	three := [3]tree_hash.Tree_Entry{sorted[2], sorted[0], sorted[1]}
	hash, ok = entries_tree_hash(three[:], shape)
	testing.expect(t, ok)
	testing.expect_value(t, hash, node_of(part_over(sorted[0], node_of(sorted[0], sorted[1])), part_over(sorted[2], node_of(sorted[2]))))

	// Five entries: nodes [a b] [c d] [e], parts over them cut again
	// into [P(a) P(c)] [P(e)], and a root of two parts.
	hash, ok = entries_tree_hash(entries[:], shape)
	testing.expect(t, ok)
	p_a := part_over(sorted[0], node_of(sorted[0], sorted[1]))
	p_c := part_over(sorted[2], node_of(sorted[2], sorted[3]))
	p_e := part_over(sorted[4], node_of(sorted[4]))
	q_a := part_over(p_a, node_of(p_a, p_c))
	q_e := part_over(p_e, node_of(p_e))
	testing.expect_value(t, hash, node_of(q_a, q_e))

	// The levels of parts that the format holds: 2 * 2^PART_LEVEL_LIMIT
	// entries, 32, are one tree; one more is refused.
	most := 2
	for _ in 0 ..< tree_hash.PART_LEVEL_LIMIT {
		most *= 2
	}
	testing.expect_value(t, most, 32)
	_, ok = entries_tree_hash(numbered_entries(most), shape)
	testing.expect(t, ok)
	_, ok = entries_tree_hash(numbered_entries(most + 1), shape)
	testing.expect(t, !ok)
	// A shape out of the format is refused.
	_, ok = entries_tree_hash(numbered_entries(3), {node_entries = 1, part_fanout = 2})
	testing.expect(t, !ok)
}

@(private = "file")
numbered_entries :: proc(count: int) -> []tree_hash.Tree_Entry {
	entries := make([]tree_hash.Tree_Entry, count, context.temp_allocator)
	for &entry, index in entries {
		name := fmt.tprintf("n%04d", index)
		entry = entry_of(.Object, name, blake3.hash(transmute([]u8)name))
	}
	return entries
}

// A link in a folder is refused with its path; files and folders hash as
// a modus tree, in the byte order of their names.
@(test)
folder_tree_hash_refuses_a_link :: proc(t: ^testing.T) {
	// A folder of its own for each run, so two runs at once do not meet.
	base, temporary_error := os.make_directory_temp("", "modustool_pins_test_*", context.temp_allocator)
	testing.expect(t, temporary_error == nil)
	defer os.remove_all(base)
	testing.expect(t, os.make_directory_all(strings.concatenate({base, "/sub"}, context.temp_allocator)) == nil)
	testing.expect(t, os.write_entire_file(strings.concatenate({base, "/b"}, context.temp_allocator), transmute([]u8)string("bee")) == nil)
	testing.expect(t, os.write_entire_file(strings.concatenate({base, "/sub/a"}, context.temp_allocator), transmute([]u8)string("a")) == nil)
	testing.expect(t, os.symlink("b", strings.concatenate({base, "/link"}, context.temp_allocator)) == nil)

	_, problem := folder_tree_hash("test", base)
	testing.expect_value(t, problem.refusal, Pins_Refusal.Folder_Entry_Not_Kept)
	testing.expect(t, strings.has_suffix(problem.detail, "/link"))

	_, absent := folder_tree_hash("test", strings.concatenate({base, "/absent"}, context.temp_allocator))
	testing.expect_value(t, absent.refusal, Pins_Refusal.Folder_Not_Read)

	testing.expect(t, os.remove(strings.concatenate({base, "/link"}, context.temp_allocator)) == nil)
	hash, last := folder_tree_hash("test", base)
	testing.expect_value(t, last.refusal, Pins_Refusal.None)
	sub := node_of(entry_of(.Object, "a", blake3.hash(transmute([]u8)string("a"))))
	testing.expect_value(t, hash, node_of(entry_of(.Object, "b", blake3.hash(transmute([]u8)string("bee"))), entry_of(.Tree, "sub", sub)))
}
