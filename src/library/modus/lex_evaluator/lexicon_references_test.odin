#+build !freestanding
#+build !modus
package lex_evaluator

import "core:mem"
import "core:strings"
import "core:testing"
import "modus:contract/blake3"
import "modus:contract/declaration_eval"
import "modus:contract/plans_recipes"
import "modus:contract/tree_hash"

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
	return hash_literal(tree_of(name))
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
	entries := make([dynamic]declaration_eval.Bundle_Input_Entry, context.temp_allocator)
	trees := make(map[string][dynamic]Test_Tree_File, context.temp_allocator)
	for file in files {
		if file.tree == "" {
			append(&entries, declaration_eval.Bundle_Input_Entry{kind = .File_Path, path = file.path, content = file.content})
			continue
		}
		if file.tree not_in trees {
			trees[file.tree] = make([dynamic]Test_Tree_File, context.temp_allocator)
		}
		append(&trees[file.tree], Test_Tree_File{path = file.path, content = file.content})
	}
	source := test_tree_source_make()
	for name, tree_files in trees {
		test_tree_put(source, tree_of(name), tree_files[:])
	}
	buffer := make([]u8, 1 << 16, context.temp_allocator)
	written, refusal := declaration_eval.bundle_write(buffer, entries[:], true, tree_of(root_tree))
	assert(refusal == .None)
	source.bundle = buffer[:written]
	under_test.bundle = source.bundle
	under_test.config = {loader = test_tree_loader(source), has_here = true, here_hash = tree_of(root_tree), stack_bytes = REFERENCE_TEST_STACK}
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

// A loader over the objects of real trees: the tree source of an evaluation
// of the lexicon of modus. The root folder has no file.
@(private = "file")
real_tree_evaluation :: proc(source: ^Test_Tree_Source, root: blake3.Hash) -> ^Evaluation_Under_Test {
	under_test := evaluation_make(nil)
	under_test.config.loader = test_tree_loader(source)
	under_test.config.here_hash = root
	return under_test
}

@(private = "file")
hash_literal :: proc(hash: blake3.Hash) -> string {
	hex := "0123456789abcdef"
	text := make([]u8, 7 + 64, context.temp_allocator)
	copy(text[:7], "blake3:")
	for value, index in hash {
		text[7 + 2 * index] = hex[value >> 4]
		text[7 + 2 * index + 1] = hex[value & 0x0f]
	}
	return string(text)
}

// subtree, entries and field read the nodes of a tree: a path that the tree
// does not have, a file where a folder is wanted, a tree or a file that the
// source does not hold, and a name that the record does not have are each
// refused; the successes come last.
@(test)
subtree_entries_and_field_read_the_nodes :: proc(t: ^testing.T) {
	source := test_tree_source_make()
	files := []Test_Tree_File {
		{path = "lexicon.lex", content = "lexicon { outputs = { console = import(\"src/modules/system/\" + \"console\" + \"/module.lex\").name } }\n"},
		{path = "src/modules/system/console/module.lex", content = "{ name = \"console\" }\n"},
		{path = "src/modules/system/text_rendering/module.lex", content = "{ name = \"text_rendering\" }\n"},
		{path = "src/library/a.odin", content = "package a\n"},
	}
	root := test_tree_put_real(source, files)
	under_test := real_tree_evaluation(source, root)
	expect_refusal(t, evaluate(under_test, "subtree(here(), \"src/missing\")", ""), .Import_Not_Found, "src/missing")
	expect_refusal(t, evaluate(under_test, "subtree(here(), \"lexicon.lex\")", ""), .Type_Error, "lexicon.lex")
	expect_refusal(t, evaluate(under_test, "subtree(here(), \"src/library/a.odin/b\")", ""), .Import_Not_Found, "a.odin/b")
	expect_refusal(t, evaluate(under_test, "subtree(\"src\", \"x\")", ""), .Type_Error, "subtree")
	expect_refusal(t, evaluate(under_test, "entries(3)", ""), .Type_Error, "entries")
	expect_refusal(t, evaluate(under_test, "field({ a = 1 }, \"b\")", ""), .Field_Unknown, "b")
	expect_refusal(t, evaluate(under_test, "field(3, \"a\")", ""), .Type_Error, "field")

	// A tree whose node the source does not hold, and a file whose bytes it
	// does not hold: each stops with Tree_Absent and the hash of the object.
	console_folder := evaluate(under_test, "subtree(here(), \"src/modules/system/console\")", "")
	testing.expectf(t, console_folder.ok && console_folder.value.kind == .Tree_Ref, "subtree: %v %q", console_folder.failure_kind, console_folder.detail)
	console_hash, _ := hash_of(&under_test.workspace.evaluation, console_folder.value)
	removed := source.objects[console_hash]
	delete_key(&source.objects, console_hash)
	expect_refusal(t, evaluate(under_test, "entries(subtree(here(), \"src/modules/system/console\"))", ""), .Tree_Absent, hash_literal(console_hash))
	source.objects[console_hash] = removed
	file_hash := blake3.hash(transmute([]u8)string("{ name = \"console\" }\n"))
	delete_key(&source.objects, file_hash)
	expect_refusal(t, evaluate(under_test, "declaration(here()).console", ""), .Tree_Absent, hash_literal(file_hash))
	source.objects[file_hash] = transmute([]u8)string("{ name = \"console\" }\n")

	// The successes: the names of a folder in their order, a folder by its
	// hash, a file of a folder by import, and a field by a computed name.
	names := evaluate(under_test, "join_text(entries(subtree(here(), \"src/modules/system\")), \",\")", "")
	testing.expect_value(t, text_of(under_test, names), "console,text_rendering")
	got := evaluate(under_test, "declaration(here()).console", "")
	testing.expect_value(t, text_of(under_test, got), "console")
	got = evaluate(under_test, "field({ console = \"found\" }, \"cons\" + \"ole\")", "")
	testing.expect_value(t, text_of(under_test, got), "found")
}

// The output entry of a recipe names the recipe, never its result: an entry
// of an entry, and an entry below the first level of the arguments, are
// refused; a recipe whose builder and inputs are entries evaluates, and its
// output writes each entry as its recipe hash and its name.
@(test)
an_output_entry_names_its_recipe :: proc(t: ^testing.T) {
	source := test_tree_source_make()
	root := test_tree_put_real(source, {{path = "lexicon.lex", content = "lexicon {}\n"}, {path = "m/main.odin", content = "package m\n"}})
	under_test := real_tree_evaluation(source, root)
	BUILDER :: "let builder = module_build({ module = subtree(here(), \"m\"), description = { name = \"c_builder\" } }) in "
	expect_refusal(t, evaluate(under_test, BUILDER + "builder.module.inner", ""), .Field_Unknown, "inner")
	expect_refusal(t, evaluate(under_test, BUILDER + "recipe(builder.module, { deep = { compiler = builder.module } })", ""), .Recipe_Refused, "below the first level")
	expect_refusal(t, evaluate(under_test, BUILDER + "recipe(builder, { path = \"main.c\" })", ""), .Type_Error, "recipe")
	expect_refusal(t, evaluate(under_test, "module_build(3)", ""), .Type_Error, "module_build")

	built := evaluate(under_test, BUILDER + "builder", "")
	testing.expectf(t, built.ok && built.value.kind == .Recipe_Ref, "module_build: %v %q", built.failure_kind, built.detail)
	module_build_recipe := under_test.workspace.evaluation.recipes[int(built.value.data)]
	testing.expect(t, module_build_recipe.builder_hash == plans_recipes.module_builder_hash(), "the builder of a module recipe is the module build")
	result := evaluate(under_test, BUILDER + "recipe(builder.module, { compiler = builder.module, path = \"main.c\", source = here() })", "")
	testing.expectf(t, result.ok && result.value.kind == .Recipe_Ref, "recipe of an entry: %v %q", result.failure_kind, result.detail)
	recipe := under_test.workspace.evaluation.recipes[int(result.value.data)]
	testing.expect_value(t, recipe.builder_entry, "module")
	testing.expect(t, recipe.builder_hash == module_build_recipe.recipe_hash, "the builder is the entry of the recipe of c_builder")

	output := make([]u8, 4096, context.temp_allocator)
	written, fits := declaration_evaluate_to_buffer(under_test.workspace, BUILDER + "recipe(builder.module, { compiler = builder.module, path = \"main.c\", source = here() })", "", under_test.config, output)
	testing.expect(t, fits)
	spec := new(plans_recipes.Recipe_Spec, context.temp_allocator)
	spec.entry_names = new(plans_recipes.Entry_Name_Table, context.temp_allocator)
	hash, refusal := plans_recipes.recipe_spec_of_output(output[:written], spec)
	testing.expect_value(t, refusal, plans_recipes.Recipe_Refusal.None)
	testing.expect(t, hash == recipe.recipe_hash, "the service reads the hash of the evaluator")
	testing.expect_value(t, spec.builder_source, plans_recipes.Recipe_Input_Source.Output_Entry)
	testing.expect_value(t, spec.inputs[0].source, plans_recipes.Recipe_Input_Source.Output_Entry)
	testing.expect_value(t, plans_recipes.recipe_input_entry_name(spec.entry_names, &spec.inputs[0]), "module")
}

// An input override through a declaration reference: an input that the
// sub-lexicon does not have, the shallow form, a nested path, and a value
// that is no declaration are refused; the override replaces the pin, the
// outermost decides, and the output writes the reference with its
// override. The successes come last.
@(test)
an_input_override_replaces_the_pin :: proc(t: ^testing.T) {
	sub := "lexicon {\n  inputs = { modus = github(\"sachahjkl/modus\", newest_tag = \"v{version}\") },\n  outputs = { name = modus.name },\n}\n"
	files := []Test_File {
		{tree = "sub", path = "lexicon.lex", content = sub},
		{tree = "sub", path = "pins.lex", content = pins_text("modus=old_modus")},
		{tree = "new_modus", path = "lexicon.lex", content = "lexicon { outputs = { name = \"new\" } }\n"},
		{tree = "other_modus", path = "lexicon.lex", content = "lexicon { outputs = { name = \"other\" } }\n"},
	}
	under_test := evaluation_make(files)
	sub_ref := strings.concatenate({"declaration(", literal_of("sub"), ")"}, context.temp_allocator)
	new_ref := strings.concatenate({"declaration(", literal_of("new_modus"), ")"}, context.temp_allocator)
	other_ref := strings.concatenate({"declaration(", literal_of("other_modus"), ")"}, context.temp_allocator)

	// With no override, the pin names a tree that the source does not hold.
	expect_refusal(t, evaluate(under_test, strings.concatenate({sub_ref, ".name"}, context.temp_allocator), ""), .Tree_Absent, literal_of("old_modus"))
	expect_refusal(t, evaluate(under_test, strings.concatenate({sub_ref, " with { inputs.modsu = ", new_ref, " }"}, context.temp_allocator), ""), .Field_Unknown, "modsu")
	expect_refusal(t, evaluate(under_test, strings.concatenate({sub_ref, " with { inputs = { modus = ", new_ref, " } }"}, context.temp_allocator), ""), .Type_Error, "inputs")
	expect_refusal(t, evaluate(under_test, strings.concatenate({sub_ref, " with { inputs.modus.inputs.x = ", new_ref, " }"}, context.temp_allocator), ""), .Type_Error, "inputs.modus.inputs.x")
	expect_refusal(t, evaluate(under_test, strings.concatenate({"(", sub_ref, " with { inputs.modus = { name = \"forged\" } }).name"}, context.temp_allocator), ""), .Type_Error, "modus")

	// The successes: the override gives the input, the outermost decides,
	// and the output is the reference with its override, never its outputs.
	result := evaluate(under_test, strings.concatenate({"(", sub_ref, " with { inputs.modus = ", new_ref, " }).name"}, context.temp_allocator), "")
	testing.expectf(t, text_of(under_test, result) == "new", "the override: %v %q", result.failure_kind, result.detail)
	result = evaluate(under_test, strings.concatenate({"((", sub_ref, " with { inputs.modus = ", new_ref, " }) with { inputs.modus = ", other_ref, " }).name"}, context.temp_allocator), "")
	testing.expectf(t, text_of(under_test, result) == "other", "the outermost: %v %q", result.failure_kind, result.detail)
	output := make([]u8, 4096, context.temp_allocator)
	written, fits := declaration_evaluate_to_buffer(under_test.workspace, strings.concatenate({sub_ref, " with { inputs.modus = ", new_ref, " }"}, context.temp_allocator), "", under_test.config, output)
	testing.expect(t, fits)
	header, refusal := declaration_eval.output_validate(output[:written])
	testing.expectf(t, refusal == .None && header.status == .Ok, "the output of an override: %v %v", refusal, header.failure_kind)
	reader := declaration_eval.Output_Reader{bytes = output[:written], offset = declaration_eval.OUTPUT_HEADER_BYTES + 1}
	tree, _ := declaration_eval.output_read_hash(&reader)
	count, _ := declaration_eval.output_read_u32(&reader)
	path, _ := declaration_eval.output_read_string(&reader)
	testing.expect(t, tree == tree_of("sub") && count == 1 && path == "inputs.modus", "the reference of the sub-lexicon with its override")
}

// A lexicon whose output reads the same output of its own tree stops with
// Cycle_Detected: a declaration(here()) is the lexicon of its tree.
@(test)
a_lexicon_that_reads_itself_stops :: proc(t: ^testing.T) {
	source := test_tree_source_make()
	lexicon := "lexicon {\n  outputs = { x = declaration(here()).x },\n}\n"
	root := test_tree_put_real(source, {{path = "lexicon.lex", content = lexicon}})
	under_test := real_tree_evaluation(source, root)
	result := evaluate(under_test, lexicon, "outputs.x")
	testing.expectf(t, !result.ok && result.failure_kind == .Cycle_Detected, "a lexicon that reads itself: %v %q", result.failure_kind, result.detail)
}

// When a tree names pins.lex whose blob is absent from the tree source,
// decl_pins must fail with Tree_Absent (not Input_Not_Pinned) so the lazy
// object-fetch loop can fetch the missing blob.
@(test)
missing_pins_blob_reports_tree_absent :: proc(t: ^testing.T) {
	source := test_tree_source_make()
	sub_lex := "lexicon {\n  inputs = { dep = github(\"o/dep\", branch = \"main\") },\n  outputs = { x = dep.x },\n}\n"
	pins_blob := blake3.hash(transmute([]u8)string("absent pins.lex blob"))
	lex_blob := blake3.hash(transmute([]u8)sub_lex)
	source.objects[lex_blob] = transmute([]u8)sub_lex
	// Put lexicon.lex and pins.lex in the tree node, but omit pins.lex's blob from source.objects.
	e0, _ := tree_hash.tree_entry_make(.Object, "lexicon.lex", lex_blob)
	e1, _ := tree_hash.tree_entry_make(.Object, "pins.lex", pins_blob)
	node_buf := make([]u8, tree_hash.MAX_ENCODED_TREE_BYTES, context.temp_allocator)
	written, _ := tree_hash.tree_encode([]tree_hash.Tree_Entry{e0, e1}, node_buf)
	node_bytes := node_buf[:written]
	sub_tree, _ := tree_hash.tree_hash(node_bytes)
	source.objects[sub_tree] = node_bytes

	under_test := real_tree_evaluation(source, sub_tree)
	result := evaluate(under_test, strings.concatenate({"declaration(", hash_literal(sub_tree), ").x"}, context.temp_allocator), "")
	expect_refusal(t, result, .Tree_Absent, hash_literal(pins_blob))
}

// with { inputs.x = ... } on a locally constructed lexicon (not a declaration
// reference) is refused with Input_Override_Not_Reference; and L2 cache hashing
// distinguishes two declaration references with different overrides.
@(test)
local_lexicon_override_refused_and_cache_hashes_overrides :: proc(t: ^testing.T) {
	sub := "lexicon {\n  inputs = { modus = github(\"sachahjkl/modus\", newest_tag = \"v{version}\") },\n  outputs = { name = modus.name },\n}\n"
	files := []Test_File {
		{tree = "sub", path = "lexicon.lex", content = sub},
		{tree = "sub", path = "pins.lex", content = pins_text("modus=a")},
		{tree = "a", path = "lexicon.lex", content = "lexicon { outputs = { name = \"a\" } }\n"},
		{tree = "b", path = "lexicon.lex", content = "lexicon { outputs = { name = \"b\" } }\n"},
	}
	under_test := evaluation_make(files)
	a_ref := strings.concatenate({"declaration(", literal_of("a"), ")"}, context.temp_allocator)
	b_ref := strings.concatenate({"declaration(", literal_of("b"), ")"}, context.temp_allocator)
	sub_ref := strings.concatenate({"declaration(", literal_of("sub"), ")"}, context.temp_allocator)

	// Local lexicon with { inputs.modus = ... } must fail with Input_Override_Not_Reference.
	local_src := strings.concatenate({"let loc = lexicon { inputs = { modus = ", a_ref, " }, outputs = { x = 1 } } in loc with { inputs.modus = ", b_ref, " }"}, context.temp_allocator)
	expect_refusal(t, evaluate(under_test, local_src, ""), .Input_Override_Not_Reference, "inputs.modus")

	// Two references to the same tree with different overrides must produce
	// different hash_value_stream digests in the query cache.
	r1 := evaluate(under_test, strings.concatenate({sub_ref, " with { inputs.modus = ", a_ref, " }"}, context.temp_allocator), "")
	testing.expect(t, r1.ok)
	h1 := blake3.hasher_make()
	ok1, _ := hash_value_stream(under_test.workspace, &h1, r1.value, 0)
	testing.expect(t, ok1)
	d1 := blake3.hasher_finish(&h1)

	r2 := evaluate(under_test, strings.concatenate({sub_ref, " with { inputs.modus = ", b_ref, " }"}, context.temp_allocator), "")
	testing.expect(t, r2.ok)
	h2 := blake3.hasher_make()
	ok2, _ := hash_value_stream(under_test.workspace, &h2, r2.value, 0)
	testing.expect(t, ok2)
	d2 := blake3.hasher_finish(&h2)
	testing.expect(t, d1 != d2, "different overrides must hash differently in L2 cache")
}
