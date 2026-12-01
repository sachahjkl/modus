#+build !freestanding
#+build !modus
package lex_evaluator

import "core:mem"
import "core:strings"
import "core:testing"
import "modus:contract/blake3"
import "modus:contract/declaration_eval"

// The tests of the inputs of a lexicon through its pins
// (src/md/features/lexicon_inputs.md, "The tests that must break the
// design"): each gives an input that the evaluation must refuse, and checks
// the refusal and its place; the successes come last.

@(private = "file")
REFERENCE_TEST_STACK :: 2 * 1024 * 1024

@(private = "file")
Test_File :: struct {
	tree:    string, // "" for a file of the folder of the root.
	path:    string,
	content: string,
}

@(private = "file")
tree_of :: proc(name: string) -> blake3.Hash {
	return blake3.hash(transmute([]u8)name)
}

@(private = "file")
literal_of :: proc(name: string) -> string {
	hex := "0123456789abcdef"
	hash := tree_of(name)
	text := make([]u8, 7 + 64, context.temp_allocator)
	copy(text[:7], "blake3:")
	for value, index in hash {
		text[7 + 2 * index] = hex[value >> 4]
		text[7 + 2 * index + 1] = hex[value & 0x0f]
	}
	return string(text)
}

// pins_text gives the pins.lex of inputs, each "name=tree" pinned to the
// tree of that name.
@(private = "file")
pins_text :: proc(pins: ..string) -> string {
	builder := strings.builder_make(context.temp_allocator)
	strings.write_string(&builder, "{\n")
	for pin in pins {
		equal := strings.index_byte(pin, '=')
		strings.write_string(&builder, "  ")
		strings.write_string(&builder, pin[:equal])
		strings.write_string(&builder, " = { address = \"https://github.com/a/b\", commit = \"6e8a012f30289ebcf888dd6f41e99ace06f3b84e\", tree = ")
		strings.write_string(&builder, literal_of(pin[equal + 1:]))
		strings.write_string(&builder, " },\n")
	}
	strings.write_string(&builder, "}\n")
	return strings.to_string(builder)
}

@(private = "file")
Evaluation_Under_Test :: struct {
	workspace: ^Declaration_Workspace,
	bundle:    []u8,
	config:    Declaration_Config,
}

@(private = "file")
evaluation_make :: proc(files: []Test_File, root_tree := "root") -> ^Evaluation_Under_Test {
	under_test := new(Evaluation_Under_Test, context.temp_allocator)
	under_test.workspace = new(Declaration_Workspace, context.temp_allocator)
	pools := declaration_pools_of_scale(0)
	memory, _ := mem.alloc_bytes(declaration_workspace_bytes(pools), 64, context.temp_allocator)
	carved := declaration_workspace_carve(under_test.workspace, memory, pools)
	assert(carved)
	entries := make([]declaration_eval.Bundle_Input_Entry, len(files), context.temp_allocator)
	for file, index in files {
		if file.tree == "" {
			entries[index] = {kind = .File_Path, path = file.path, content = file.content}
		} else {
			entries[index] = {kind = .Tree_File, hash = tree_of(file.tree), path = file.path, content = file.content}
		}
	}
	buffer := make([]u8, 1 << 16, context.temp_allocator)
	written, refusal := declaration_eval.bundle_write(buffer, entries, true, tree_of(root_tree))
	assert(refusal == .None)
	under_test.bundle = buffer[:written]
	under_test.config = {loader = bundle_loader(&under_test.bundle), has_here = true, here_hash = tree_of(root_tree), stack_bytes = REFERENCE_TEST_STACK}
	return under_test
}

@(private = "file")
evaluate :: proc(under_test: ^Evaluation_Under_Test, source: string, field_path: string) -> Declaration_Result {
	return declaration_evaluate(under_test.workspace, source, field_path, under_test.config)
}

@(private = "file")
expect_refusal :: proc(t: ^testing.T, result: Declaration_Result, kind: declaration_eval.Failure_Kind, detail: string, line: u32 = 0, loc := #caller_location) {
	testing.expectf(t, !result.ok && result.failure_kind == kind, "refusal %v %q, wanted %v %q", result.failure_kind, result.detail, kind, detail, loc = loc)
	testing.expectf(t, strings.contains(result.detail, detail), "detail %q, wanted %q in it", result.detail, detail, loc = loc)
	if line != 0 {
		testing.expectf(t, result.line == line && result.column > 0, "place %d:%d, wanted line %d", result.line, result.column, line, loc = loc)
	}
}

@(private = "file")
text_of :: proc(under_test: ^Evaluation_Under_Test, result: Declaration_Result) -> string {
	if !result.ok || result.value.kind != .Text {
		return ""
	}
	return value_text(&under_test.workspace.evaluation, result.value)
}

// The root lexicon of the tests: an input lexpkgs, and outputs that read it.
@(private = "file")
ROOT_LEXICON :: `lexicon {
  source = here(),
  inputs = {
    lexpkgs = github("sachahjkl/lexpkgs", branch = "main"),
  },
  outputs = {
    zstd = lexpkgs.zstd,
    whole = lexpkgs,
    via_inputs = inputs.lexpkgs.zstd,
    sub_inputs = lexpkgs.inputs,
    sub_source = lexpkgs.source,
    sub_outputs = lexpkgs.outputs,
  },
}
`

@(private = "file")
LEXPKGS_LEXICON :: `lexicon {
  source = here(),
  outputs = {
    zstd = "the zstd of lexpkgs",
    lua = 1 / 0,
  },
}
`

// An input whose pin names a tree that the tree source does not hold stops
// with Tree_Absent, its hash and the line of the input; an input with no
// pin, and a pin with no input, are refused.
@(test)
an_input_with_no_tree_or_no_pin_is_refused :: proc(t: ^testing.T) {
	absent := evaluation_make({{path = "pins.lex", content = pins_text("lexpkgs=lexpkgs")}})
	expect_refusal(t, evaluate(absent, ROOT_LEXICON, "outputs.zstd"), .Tree_Absent, literal_of("lexpkgs"), 4)

	no_pins := evaluation_make({{tree = "lexpkgs", path = "lexicon.lex", content = LEXPKGS_LEXICON}})
	expect_refusal(t, evaluate(no_pins, ROOT_LEXICON, "outputs.zstd"), .Input_Not_Pinned, "lexpkgs", 4)

	empty_pins := evaluation_make({{path = "pins.lex", content = "{}\n"}, {tree = "lexpkgs", path = "lexicon.lex", content = LEXPKGS_LEXICON}})
	expect_refusal(t, evaluate(empty_pins, ROOT_LEXICON, "outputs.zstd"), .Input_Not_Pinned, "lexpkgs", 4)

	stray := evaluation_make({{path = "pins.lex", content = pins_text("lexpkgs=lexpkgs", "zstd=zstd")}, {tree = "lexpkgs", path = "lexicon.lex", content = LEXPKGS_LEXICON}})
	expect_refusal(t, evaluate(stray, ROOT_LEXICON, "outputs.zstd"), .Pin_Not_Declared, "zstd")

	// A pin whose tree is a text, not a hash.
	texted := evaluation_make({{path = "pins.lex", content = "{ lexpkgs = { tree = \"blake3:00\" } }\n"}, {tree = "lexpkgs", path = "lexicon.lex", content = LEXPKGS_LEXICON}})
	expect_refusal(t, evaluate(texted, ROOT_LEXICON, "outputs.zstd"), .Type_Error, "pins.lex", 4)

	// A tree with files and no lexicon.lex.
	no_lexicon := evaluation_make({{path = "pins.lex", content = pins_text("lexpkgs=lexpkgs")}, {tree = "lexpkgs", path = "pins.lex", content = "{}\n"}})
	expect_refusal(t, evaluate(no_lexicon, ROOT_LEXICON, "outputs.zstd"), .Import_Not_Found, "lexicon.lex", 4)

	// A tree whose lexicon.lex is no lexicon.
	plain := evaluation_make({{path = "pins.lex", content = pins_text("lexpkgs=lexpkgs")}, {tree = "lexpkgs", path = "lexicon.lex", content = "{ zstd = 1 }\n"}})
	expect_refusal(t, evaluate(plain, ROOT_LEXICON, "outputs.zstd"), .Type_Error, "declaration")
}

// The value of a lexicon is its outputs: x.outputs is refused, and an output
// named inputs, source or outputs is refused in a sub-lexicon and at the root.
@(test)
the_outputs_of_a_lexicon_are_its_value :: proc(t: ^testing.T) {
	files := []Test_File{{path = "pins.lex", content = pins_text("lexpkgs=lexpkgs")}, {tree = "lexpkgs", path = "lexicon.lex", content = LEXPKGS_LEXICON}}
	expect_refusal(t, evaluate(evaluation_make(files), ROOT_LEXICON, "outputs.sub_outputs"), .Outputs_Read, "outputs")

	for reserved in ([?]string{"inputs", "source", "outputs"}) {
		sub := strings.concatenate({"lexicon {\n  outputs = {\n    zstd = 1,\n    ", reserved, " = 2,\n  },\n}\n"}, context.temp_allocator)
		reserved_files := []Test_File{{path = "pins.lex", content = pins_text("lexpkgs=lexpkgs")}, {tree = "lexpkgs", path = "lexicon.lex", content = sub}}
		expect_refusal(t, evaluate(evaluation_make(reserved_files), ROOT_LEXICON, "outputs.zstd"), .Output_Name_Reserved, reserved, 4)
		root := strings.concatenate({"lexicon {\n  outputs = {\n    ", reserved, " = 2,\n  },\n}\n"}, context.temp_allocator)
		expect_refusal(t, evaluate(evaluation_make(nil), root, "outputs"), .Output_Name_Reserved, reserved, 3)
		written := make([]u8, 4096, context.temp_allocator)
		under_test := evaluation_make(nil)
		count, _ := declaration_evaluate_to_buffer(under_test.workspace, root, "", under_test.config, written)
		header, _ := declaration_eval.output_validate(written[:count])
		testing.expectf(t, header.status == .Refused && header.failure_kind == .Output_Name_Reserved, "the whole root with an output %s: %v", reserved, header.failure_kind)
	}
}

// An input named as a name of the evaluation, or inputs, is refused.
@(test)
an_input_with_a_reserved_name_is_refused :: proc(t: ^testing.T) {
	for reserved in ([?]string{"here", "github", "declaration", "inputs", "lexicon", "import"}) {
		root := strings.concatenate({"lexicon {\n  inputs = {\n    ", reserved, " = github(\"a/b\", branch = \"main\"),\n  },\n}\n"}, context.temp_allocator)
		expect_refusal(t, evaluate(evaluation_make(nil), root, "inputs"), .Input_Name_Reserved, reserved, 3)
	}
}

// The catalog of the machine is no name of a declaration: a lexicon that
// reads it is refused, and the detail names the input form.
@(test)
the_catalog_is_refused_in_a_lexicon :: proc(t: ^testing.T) {
	Case :: struct {
		source: string,
		field:  string,
	}
	cases := [?]Case {
		{"lexicon {\n  outputs = { default = catalog.c.module(\"main.c\") },\n}\n", "outputs.default"},
		{"lexicon {\n  inputs = { modus = catalog },\n}\n", "inputs.modus"},
		{"catalog\n", ""},
	}
	for item in cases {
		expect_refusal(t, evaluate(evaluation_make(nil), item.source, item.field), .Unknown_Name, "modus.catalog")
	}
	// A binding named catalog is no way around it.
	under_test := evaluation_make(nil)
	bindings := [1]Declaration_Binding{{name = "catalog", kind = .Integer, integer = 1}}
	under_test.config.bindings = bindings[:]
	expect_refusal(t, evaluate(under_test, "catalog + 1", ""), .Unknown_Name, "modus.catalog")
}

// A cycle between two lexicons stops with Cycle_Detected.
@(test)
a_cycle_between_two_lexicons_stops :: proc(t: ^testing.T) {
	a := "lexicon {\n  inputs = { b = github(\"o/b\", branch = \"main\") },\n  outputs = { x = b.y },\n}\n"
	b := "lexicon {\n  inputs = { a = github(\"o/a\", branch = \"main\") },\n  outputs = { y = a.x },\n}\n"
	files := []Test_File {
		{path = "pins.lex", content = pins_text("b=b")},
		{tree = "a", path = "lexicon.lex", content = a},
		{tree = "a", path = "pins.lex", content = pins_text("b=b")},
		{tree = "b", path = "lexicon.lex", content = b},
		{tree = "b", path = "pins.lex", content = pins_text("a=a")},
	}
	result := evaluate(evaluation_make(files, "a"), a, "outputs.x")
	testing.expectf(t, !result.ok && result.failure_kind == .Cycle_Detected, "a cycle between two lexicons: %v %q", result.failure_kind, result.detail)
	// declaration(…) of each other, as the value of the text.
	cross := []Test_File {
		{tree = "p", path = "lexicon.lex", content = strings.concatenate({"declaration(", literal_of("q"), ")"}, context.temp_allocator)},
		{tree = "q", path = "lexicon.lex", content = strings.concatenate({"declaration(", literal_of("p"), ")"}, context.temp_allocator)},
	}
	result = evaluate(evaluation_make(cross), strings.concatenate({"declaration(", literal_of("p"), ")"}, context.temp_allocator), "")
	testing.expectf(t, !result.ok && result.failure_kind == .Cycle_Detected, "declarations of each other: %v", result.failure_kind)
}

// A source function refuses two references, and an input that is neither
// an input source nor a declaration value is refused: a record that the
// text writes with the fields of a source is no input source.
@(test)
an_input_is_a_source_or_a_declaration :: proc(t: ^testing.T) {
	two := "lexicon {\n  inputs = { lexpkgs = github(\"o/r\", branch = \"a\", tag = \"b\") },\n  outputs = { x = lexpkgs.zstd },\n}\n"
	expect_refusal(t, evaluate(evaluation_make({{path = "pins.lex", content = pins_text("lexpkgs=lexpkgs")}}), two, "outputs.x"), .Type_Error, "branch and tag")
	for value in ([?]string{"3", "\"lexpkgs\"", "{ kind = \"github\", repository = \"o/r\", branch = \"main\" }"}) {
		root := strings.concatenate({"lexicon {\n  inputs = {\n    lexpkgs = ", value, ",\n  },\n  outputs = { x = lexpkgs.zstd },\n}\n"}, context.temp_allocator)
		files := []Test_File{{path = "pins.lex", content = pins_text("lexpkgs=lexpkgs")}, {tree = "lexpkgs", path = "lexicon.lex", content = LEXPKGS_LEXICON}}
		expect_refusal(t, evaluate(evaluation_make(files), root, "outputs.x"), .Type_Error, "lexpkgs", 3)
	}
	// A source function with no repository, and one with an argument that
	// it does not have.
	// The refusal of the call names the function.
	expect_refusal(t, evaluate(evaluation_make(nil), "github(branch = \"main\")", ""), .Type_Error, "github")
	result := evaluate(evaluation_make(nil), "github(\"o/r\", reference = \"main\")", "")
	testing.expect(t, !result.ok)
}

// here() is the tree of the declaration whose text holds the call: in a
// sub-lexicon, in a file that it imports, and in a function that it gives
// to its parent.
@(test)
here_is_the_tree_of_its_own_declaration :: proc(t: ^testing.T) {
	root := "lexicon {\n  source = here(),\n  inputs = { sub = github(\"o/sub\", branch = \"main\") },\n  outputs = {\n    mine = here(),\n    sub_tree = sub.tree,\n    sub_imported = sub.imported,\n    sub_function = sub.function(1),\n    sub_source = sub.source,\n  },\n}\n"
	sub := "lexicon {\n  source = here(),\n  outputs = {\n    imported = import(\"parts.lex\").where,\n    function = (n) => here(),\n    tree = here(),\n  },\n}\n"
	files := []Test_File {
		{path = "pins.lex", content = pins_text("sub=sub")},
		{path = "parts.lex", content = "{ where = \"the folder of the root\" }\n"},
		{tree = "sub", path = "lexicon.lex", content = sub},
		{tree = "sub", path = "parts.lex", content = "{ where = here() }\n"},
	}
	under_test := evaluation_make(files)
	Case :: struct {
		field: string,
		tree:  string,
	}
	for item in ([?]Case{{"outputs.mine", "root"}, {"outputs.sub_tree", "sub"}, {"outputs.sub_imported", "sub"}, {"outputs.sub_function", "sub"}, {"outputs.sub_source", "sub"}}) {
		result := evaluate(under_test, root, item.field)
		testing.expectf(t, result.ok && result.value.kind == .Tree_Ref, "%s: %v %q", item.field, result.failure_kind, result.detail)
		got, _ := hash_of(&under_test.workspace.evaluation, result.value)
		testing.expectf(t, got == tree_of(item.tree), "%s is not the tree %s", item.field, item.tree)
	}
	// An import of the root reads the folder of the root.
	imported := evaluate(under_test, "import(\"parts.lex\").where", "")
	testing.expect_value(t, text_of(under_test, imported), "the folder of the root")

	// A file that a lexicon imports reads the tree of the lexicon, and not
	// the names of its inputs.
	names := []Test_File {
		{path = "pins.lex", content = pins_text("sub=sub")},
		{path = "reads_an_input.lex", content = "{ where = sub.tree }\n"},
		{tree = "sub", path = "lexicon.lex", content = sub},
		{tree = "sub", path = "parts.lex", content = "{ where = here() }\n"},
	}
	importer := "lexicon {\n  inputs = { sub = github(\"o/sub\", branch = \"main\") },\n  outputs = { where = import(\"reads_an_input.lex\").where },\n}\n"
	expect_refusal(t, evaluate(evaluation_make(names), importer, "outputs.where"), .Unknown_Name, "sub.tree")
}

// The successes, last: the outputs of an input are its value, inputs and
// the input name are one value, x.inputs and x.source are readable, an
// input value is written as its reference, and only the inputs that the
// evaluation reads are reached.
@(test)
an_input_reads_the_outputs_of_its_pinned_lexicon :: proc(t: ^testing.T) {
	lexpkgs := "lexicon {\n  source = here(),\n  inputs = { gt = github(\"o/gt\", branch = \"main\") },\n  outputs = {\n    zstd = \"the zstd of lexpkgs\",\n    lua = 1 / 0,\n    window = gt.window,\n  },\n}\n"
	files := []Test_File {
		{path = "pins.lex", content = pins_text("lexpkgs=lexpkgs")},
		{tree = "lexpkgs", path = "lexicon.lex", content = lexpkgs},
		{tree = "lexpkgs", path = "pins.lex", content = pins_text("gt=gt")},
	}
	under_test := evaluation_make(files)
	// The tree of gt is absent, and never reached for zstd: an evaluation
	// forces only what it reads.
	result := evaluate(under_test, ROOT_LEXICON, "outputs.zstd")
	testing.expectf(t, text_of(under_test, result) == "the zstd of lexpkgs", "lexpkgs.zstd: %v %q", result.failure_kind, result.detail)
	result = evaluate(under_test, ROOT_LEXICON, "outputs.via_inputs")
	testing.expectf(t, text_of(under_test, result) == "the zstd of lexpkgs", "inputs.lexpkgs.zstd: %v %q", result.failure_kind, result.detail)
	// x.inputs gives the input values of the sub-lexicon, lazily: gt is
	// absent and the record still reads; its field reaches the tree.
	result = evaluate(under_test, ROOT_LEXICON, "outputs.sub_inputs")
	testing.expectf(t, result.ok && is_lazy_record(result.value.kind), "lexpkgs.inputs: %v %q", result.failure_kind, result.detail)
	window := evaluate(under_test, "lexicon {\n  inputs = { lexpkgs = github(\"o/l\", branch = \"main\") },\n  outputs = { window = lexpkgs.inputs.gt },\n}\n", "outputs.window")
	expect_refusal(t, window, .Tree_Absent, literal_of("gt"))
	result = evaluate(under_test, ROOT_LEXICON, "outputs.sub_source")
	testing.expectf(t, result.ok && result.value.kind == .Tree_Ref, "lexpkgs.source: %v %q", result.failure_kind, result.detail)

	// The output of an input value is its reference, never its outputs,
	// which hold a division by zero here.
	output := make([]u8, 4096, context.temp_allocator)
	written, fits := declaration_evaluate_to_buffer(under_test.workspace, ROOT_LEXICON, "outputs.whole", under_test.config, output)
	testing.expect(t, fits)
	header, refusal := declaration_eval.output_validate(output[:written])
	testing.expectf(t, refusal == .None && header.status == .Ok, "the output of an input value: %v %v", refusal, header.failure_kind)
	testing.expect_value(t, output[declaration_eval.OUTPUT_HEADER_BYTES], u8(declaration_eval.Value_Tag.Declaration_Ref))
	reader := declaration_eval.Output_Reader{bytes = output[:written], offset = declaration_eval.OUTPUT_HEADER_BYTES + 1}
	tree, _ := declaration_eval.output_read_hash(&reader)
	testing.expect(t, tree == tree_of("lexpkgs"))

	// declaration(…) of a tree gives the outputs of its lexicon, and stays
	// itself as an input, with no pin.
	direct := evaluate(under_test, strings.concatenate({"declaration(", literal_of("lexpkgs"), ").zstd"}, context.temp_allocator), "")
	testing.expect_value(t, text_of(under_test, direct), "the zstd of lexpkgs")
	as_input := strings.concatenate({"lexicon {\n  inputs = { old = declaration(", literal_of("lexpkgs"), ") },\n  outputs = { zstd = old.zstd },\n}\n"}, context.temp_allocator)
	no_root_pins := evaluation_make(files[1:])
	direct = evaluate(no_root_pins, as_input, "outputs.zstd")
	testing.expectf(t, text_of(no_root_pins, direct) == "the zstd of lexpkgs", "declaration as an input: %v %q", direct.failure_kind, direct.detail)

	// The input sources of the root are written as records of their kind,
	// which the host tier reads.
	written, fits = declaration_evaluate_to_buffer(under_test.workspace, ROOT_LEXICON, "inputs", under_test.config, output)
	header, refusal = declaration_eval.output_validate(output[:written])
	testing.expectf(t, fits && refusal == .None && header.status == .Ok, "the inputs of the root: %v %v", refusal, header.failure_kind)
}
