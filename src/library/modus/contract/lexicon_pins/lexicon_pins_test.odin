#+build !freestanding
#+build !modus
package lexicon_pins

import "core:strings"
import "core:testing"
import "modus:contract/blake3"
import "modus:contract/declaration_eval"

@(private = "file")
TREE_A :: blake3.Hash{0 = 0xe3, 1 = 0x65, 31 = 0x54}

@(private = "file")
COMMIT_A :: "6e8a012f30289ebcf888dd6f41e99ace06f3b84e"

@(private = "file")
NIX_HASH_A :: "sha256-to1wplLNmLX/EgGLe4Ox+/v96uW3t0e4JMUOKROBrSc="

// One field of a pin in a test output: a text, or a hash when text is "".
@(private = "file")
Test_Field :: struct {
	name: string,
	text: string,
	hash: blake3.Hash,
}

@(private = "file")
Test_Pin :: struct {
	name:   string,
	fields: []Test_Field,
}

// test_output writes the canonical output of a record of pins, as the
// evaluator gives it; the caller gives the fields in the byte order of
// their names, as a record of the output holds them.
@(private = "file")
test_output :: proc(pins: []Test_Pin) -> []u8 {
	buffer := make([]u8, 64 * 1024, context.temp_allocator)
	writer := declaration_eval.output_writer_start(buffer, {status = .Ok})
	declaration_eval.output_write_u8(&writer, u8(declaration_eval.Value_Tag.Record))
	declaration_eval.output_write_u32(&writer, u32(len(pins)))
	for pin in pins {
		declaration_eval.output_write_string(&writer, pin.name)
		declaration_eval.output_write_u8(&writer, u8(declaration_eval.Value_Tag.Record))
		declaration_eval.output_write_u32(&writer, u32(len(pin.fields)))
		for field in pin.fields {
			declaration_eval.output_write_string(&writer, field.name)
			if field.text != "" || field.hash == {} {
				declaration_eval.output_write_text(&writer, field.text)
			} else {
				declaration_eval.output_write_hash(&writer, field.hash)
			}
		}
	}
	assert(!writer.overflow)
	return buffer[:writer.written]
}

@(private = "file")
good_fields :: proc(commit := COMMIT_A, address := "https://github.com/sachahjkl/lexpkgs") -> []Test_Field {
	fields := make([]Test_Field, 3, context.temp_allocator)
	fields[0] = {name = "address", text = address}
	fields[1] = {name = "commit", text = commit}
	fields[2] = {name = "tree", hash = TREE_A}
	return fields
}

@(private = "file")
read_refusal :: proc(output: []u8) -> Pins_Problem {
	pins: [PINS_MOST]Pin
	count, problem := pins_read(output, pins[:])
	if problem.refusal != .None {
		assert(count == 0)
	}
	return problem
}

// The reader refuses each output that is not the pins of the one form,
// and names the pin and the field.
@(test)
pins_read_refuses_each_fault :: proc(t: ^testing.T) {
	// Bytes that are no output at all, and an output cut by one byte.
	testing.expect_value(t, read_refusal(nil).refusal, Pins_Refusal.Output_Not_Read)
	testing.expect_value(t, read_refusal(transmute([]u8)string("{}\n")).refusal, Pins_Refusal.Output_Not_Read)
	whole := test_output({{name = "lexpkgs", fields = good_fields()}})
	testing.expect_value(t, read_refusal(whole[:len(whole) - 1]).refusal, Pins_Refusal.Output_Not_Read)

	// A refused evaluation keeps its place and its detail.
	refused := make([]u8, 256, context.temp_allocator)
	written, _ := declaration_eval.output_write_refusal(refused, .Parse_Error, 1, 3, 7, "= 2 }")
	problem := read_refusal(refused[:written])
	testing.expect_value(t, problem.refusal, Pins_Refusal.Evaluation_Refused)
	testing.expect_value(t, problem.failure_kind, declaration_eval.Failure_Kind.Parse_Error)
	testing.expect(t, problem.line == 3 && problem.column == 7 && problem.detail == "= 2 }")

	// A value that is no record.
	text_value := make([]u8, 256, context.temp_allocator)
	writer := declaration_eval.output_writer_start(text_value, {status = .Ok})
	declaration_eval.output_write_text(&writer, "pins")
	testing.expect_value(t, read_refusal(text_value[:writer.written]).refusal, Pins_Refusal.Not_A_Record)

	// A pin that is no record.
	not_record := make([]u8, 256, context.temp_allocator)
	writer = declaration_eval.output_writer_start(not_record, {status = .Ok})
	declaration_eval.output_write_u8(&writer, u8(declaration_eval.Value_Tag.Record))
	declaration_eval.output_write_u32(&writer, 1)
	declaration_eval.output_write_string(&writer, "lexpkgs")
	declaration_eval.output_write_hash(&writer, TREE_A)
	problem = read_refusal(not_record[:writer.written])
	testing.expect(t, problem.refusal == .Pin_Not_A_Record && problem.pin == "lexpkgs")

	// Names: upper case, a digit first, a word of Lex, one past the bound.
	for name in ([?]string{"Lexpkgs", "1lexpkgs", "let", "match", "_x", strings.repeat("a", NAME_BYTES_MOST + 1, context.temp_allocator)}) {
		problem = read_refusal(test_output({{name = name, fields = good_fields()}}))
		testing.expectf(t, problem.refusal == .Name_Not_Valid, "%q: %v", name, problem.refusal)
	}

	// The fields of the old form of the service, and a field missing.
	problem = read_refusal(test_output({{name = "lexpkgs", fields = {{name = "ref", text = "main"}, {name = "source", hash = TREE_A}, {name = "tree", hash = TREE_A}}}}))
	testing.expect(t, problem.refusal == .Field_Unknown && problem.pin == "lexpkgs" && problem.field == "ref")
	problem = read_refusal(test_output({{name = "lexpkgs", fields = {{name = "address", text = "https://github.com/a/b"}, {name = "tree", hash = TREE_A}}}}))
	testing.expect(t, problem.refusal == .Field_Missing && problem.field == "commit")
	problem = read_refusal(test_output({{name = "lexpkgs", fields = {{name = "address", text = "https://github.com/a/b"}, {name = "commit", text = COMMIT_A}}}}))
	testing.expect(t, problem.refusal == .Field_Missing && problem.field == "tree")

	// A field of the wrong kind: a tree as a text, a commit as a hash.
	problem = read_refusal(test_output({{name = "lexpkgs", fields = {{name = "address", text = "https://github.com/a/b"}, {name = "commit", text = COMMIT_A}, {name = "tree", text = "blake3:00"}}}}))
	testing.expect(t, problem.refusal == .Field_Wrong_Kind && problem.field == "tree")
	problem = read_refusal(test_output({{name = "lexpkgs", fields = {{name = "address", text = "https://github.com/a/b"}, {name = "commit", hash = TREE_A}, {name = "tree", hash = TREE_A}}}}))
	testing.expect(t, problem.refusal == .Field_Wrong_Kind && problem.field == "commit")

	// Commits: 39 and 41 digits, upper case, empty.
	for commit in ([?]string{COMMIT_A[:39], COMMIT_A + "0", strings.to_upper(COMMIT_A, context.temp_allocator)}) {
		problem = read_refusal(test_output({{name = "lexpkgs", fields = good_fields(commit = commit)}}))
		testing.expectf(t, problem.refusal == .Commit_Not_Valid && problem.field == "commit", "%q: %v", commit, problem.refusal)
	}

	// Addresses: no scheme, http, a scheme alone, a space, a quote, one past the bound.
	addresses := [?]string{"github.com/a/b", "http://github.com/a/b", "https://", "https:///a", "https://github.com/a b", strings.concatenate({"https://", strings.repeat("a", ADDRESS_BYTES_MOST - len("https://") + 1, context.temp_allocator)}, context.temp_allocator)}
	for address in addresses {
		problem = read_refusal(test_output({{name = "lexpkgs", fields = good_fields(address = address)}}))
		testing.expectf(t, problem.refusal == .Address_Not_Valid, "%q: %v", address, problem.refusal)
	}
	problem = read_refusal(test_output({{name = "lexpkgs", fields = good_fields(address = "https://github.com/a/\"b")}}))
	testing.expect_value(t, problem.refusal, Pins_Refusal.Text_Not_Literal)

	// A zero tree, a zero signature.
	problem = read_refusal(test_output({{name = "lexpkgs", fields = {{name = "address", text = "https://github.com/a/b"}, {name = "commit", text = COMMIT_A}, {name = "tree", text = ""}}}}))
	testing.expect(t, problem.refusal == .Field_Wrong_Kind)
	zero_tree := make([]u8, 512, context.temp_allocator)
	writer = declaration_eval.output_writer_start(zero_tree, {status = .Ok})
	declaration_eval.output_write_u8(&writer, u8(declaration_eval.Value_Tag.Record))
	declaration_eval.output_write_u32(&writer, 1)
	declaration_eval.output_write_string(&writer, "lexpkgs")
	declaration_eval.output_write_u8(&writer, u8(declaration_eval.Value_Tag.Record))
	declaration_eval.output_write_u32(&writer, 3)
	declaration_eval.output_write_string(&writer, "address")
	declaration_eval.output_write_text(&writer, "https://github.com/a/b")
	declaration_eval.output_write_string(&writer, "commit")
	declaration_eval.output_write_text(&writer, COMMIT_A)
	declaration_eval.output_write_string(&writer, "tree")
	declaration_eval.output_write_hash(&writer, {})
	problem = read_refusal(zero_tree[:writer.written])
	testing.expect(t, problem.refusal == .Hash_Zero && problem.field == "tree")

	// The Nix archive hash: no padding, one character short.
	for text in ([?]string{NIX_HASH_A[:len(NIX_HASH_A) - 1] + "A", NIX_HASH_A[:len(NIX_HASH_A) - 1], "sha512-" + NIX_HASH_A[7:]}) {
		fields := [?]Test_Field{{name = "address", text = "https://github.com/a/b"}, {name = "commit", text = COMMIT_A}, {name = "nix_archive_hash", text = text}, {name = "tree", hash = TREE_A}}
		problem = read_refusal(test_output({{name = "lexpkgs", fields = fields[:]}}))
		testing.expectf(t, problem.refusal == .Nix_Archive_Hash_Not_Valid, "%q: %v", text, problem.refusal)
	}

	// A branch one past its bound, and empty branch/version.
	long_branch := [?]Test_Field{{name = "address", text = "https://github.com/a/b"}, {name = "branch", text = strings.repeat("b", REFERENCE_BYTES_MOST + 1, context.temp_allocator)}, {name = "commit", text = COMMIT_A}, {name = "tree", hash = TREE_A}}
	problem = read_refusal(test_output({{name = "lexpkgs", fields = long_branch[:]}}))
	testing.expect(t, problem.refusal == .Text_Too_Long && problem.field == "branch")
	empty_branch := [?]Test_Field{{name = "address", text = "https://github.com/a/b"}, {name = "branch", text = ""}, {name = "commit", text = COMMIT_A}, {name = "tree", hash = TREE_A}}
	problem = read_refusal(test_output({{name = "lexpkgs", fields = empty_branch[:]}}))
	testing.expect(t, problem.refusal == .Text_Empty && problem.field == "branch")
	empty_version := [?]Test_Field{{name = "address", text = "https://github.com/a/b"}, {name = "commit", text = COMMIT_A}, {name = "tree", hash = TREE_A}, {name = "version", text = ""}}
	problem = read_refusal(test_output({{name = "lexpkgs", fields = empty_version[:]}}))
	testing.expect(t, problem.refusal == .Text_Empty && problem.field == "version")
	empty_field, empty_ok := pin_field_of_name("")
	testing.expect(t, !empty_ok && empty_field == .None)

	// More pins than the room of the caller, and one past the bound.
	two := test_output({{name = "a", fields = good_fields()}, {name = "b", fields = good_fields()}})
	one_room: [1]Pin
	_, problem = pins_read(two, one_room[:])
	testing.expect_value(t, problem.refusal, Pins_Refusal.Too_Many_Pins)
	many := make([]Test_Pin, PINS_MOST + 1, context.temp_allocator)
	for &pin, index in many {
		pin = {name = strings.concatenate({"p", strings.repeat("a", index, context.temp_allocator)}, context.temp_allocator), fields = good_fields()}
	}
	room := make([]Pin, PINS_MOST + 1, context.temp_allocator)
	_, problem = pins_read(test_output(many), room)
	testing.expect_value(t, problem.refusal, Pins_Refusal.Too_Many_Pins)

	// The bounds themselves read: PINS_MOST pins, a branch of the bound.
	count: int
	count, problem = pins_read(test_output(many[:PINS_MOST]), room)
	testing.expect(t, problem.refusal == .None && count == PINS_MOST)
	at_bound := [?]Test_Field{{name = "address", text = "https://github.com/a/b"}, {name = "branch", text = strings.repeat("b", REFERENCE_BYTES_MOST, context.temp_allocator)}, {name = "commit", text = COMMIT_A}, {name = "tree", hash = TREE_A}}
	count, problem = pins_read(test_output({{name = "lexpkgs", fields = at_bound[:]}}), room)
	testing.expect(t, problem.refusal == .None && count == 1 && room[0].branch_length == REFERENCE_BYTES_MOST)
}

// The writers refuse each pin that the one form does not hold, and write
// nothing then.
@(test)
pins_writers_refuse_each_fault :: proc(t: ^testing.T) {
	pin, refusal, field := pin_make("lexpkgs", "https://github.com/sachahjkl/lexpkgs", COMMIT_A, TREE_A)
	testing.expect_value(t, refusal, Pins_Refusal.None)

	_, refusal, field = pin_make("let", "https://github.com/a/b", COMMIT_A, TREE_A)
	testing.expect_value(t, refusal, Pins_Refusal.Name_Not_Valid)
	_, refusal, field = pin_make("a", "https://github.com/a/b", COMMIT_A[:39], TREE_A)
	testing.expect(t, refusal == .Commit_Not_Valid && field == "commit")
	_, refusal, field = pin_make("a", "https://github.com/a/b", COMMIT_A, {})
	testing.expect(t, refusal == .Hash_Zero && field == "tree")
	_, refusal, _ = pin_make("a", "ftp://x", COMMIT_A, TREE_A)
	testing.expect_value(t, refusal, Pins_Refusal.Address_Not_Valid)
	testing.expect(t, !pin_nix_archive_hash_set(&pin, "sha256-x"))
	testing.expect_value(t, pin.nix_archive_hash_length, u8(0))

	output: [4096]u8
	sentinel := u8(0xA5)
	for &value in output {
		value = sentinel
	}
	// Two pins of one name.
	twice := [2]Pin{pin, pin}
	written, problem := pins_write_text(twice[:], output[:])
	testing.expect(t, written == 0 && problem.refusal == .Name_Twice && problem.pin == "lexpkgs")
	written, problem = pins_write_output(twice[:], output[:])
	testing.expect(t, written == 0 && problem.refusal == .Name_Twice)

	// A name length past its array, a zero signature, a branch with a quote.
	broken := pin
	broken.name_length = NAME_BYTES_MOST + 1
	_, problem = pins_write_text({broken}, output[:])
	testing.expect_value(t, problem.refusal, Pins_Refusal.Name_Not_Valid)
	broken = pin
	broken.signature = blake3.Hash{}
	_, problem = pins_write_text({broken}, output[:])
	testing.expect(t, problem.refusal == .Hash_Zero && problem.field == "signature")
	broken = pin
	copy(broken.branch[:], "a\"b")
	broken.branch_length = 3
	_, problem = pins_write_text({broken}, output[:])
	testing.expect(t, problem.refusal == .Text_Not_Literal && problem.field == "branch")

	// One past the count of pins.
	many := make([]Pin, PINS_MOST + 1, context.temp_allocator)
	_, problem = pins_write_text(many, output[:])
	testing.expect_value(t, problem.refusal, Pins_Refusal.Too_Many_Pins)

	for value in output {
		testing.expect_value(t, value, sentinel)
	}

	// An output one byte short is not written.
	whole, _ := pins_write_text({pin}, output[:])
	for &value in output {
		value = sentinel
	}
	written, problem = pins_write_text({pin}, output[:whole - 1])
	testing.expect(t, written == 0 && problem.refusal == .Buffer_Too_Small)
	for value in output {
		testing.expect_value(t, value, sentinel)
	}
	written, problem = pins_write_text(nil, output[:2])
	testing.expect(t, written == 0 && problem.refusal == .Buffer_Too_Small)
	whole_output, _ := pins_write_output({pin}, output[:])
	written, problem = pins_write_output({pin}, output[:whole_output - 1])
	testing.expect(t, written == 0 && problem.refusal == .Buffer_Too_Small)
}

// The canonical text, and the round trip through the canonical output.
@(test)
pins_write_and_read_again :: proc(t: ^testing.T) {
	output: [4096]u8
	written, problem := pins_write_text(nil, output[:])
	testing.expect(t, problem.refusal == .None && string(output[:written]) == "{}\n")

	empty_output: [256]u8
	written, problem = pins_write_output(nil, empty_output[:])
	read_back: [PINS_MOST]Pin
	count: int
	count, problem = pins_read(empty_output[:written], read_back[:])
	testing.expect(t, problem.refusal == .None && count == 0)

	host, _, _ := pin_make("lexpkgs", "https://github.com/sachahjkl/lexpkgs", COMMIT_A, TREE_A)
	testing.expect(t, pin_nix_archive_hash_set(&host, NIX_HASH_A))
	modus, _, _ := pin_make("modus", "https://github.com/sachahjkl/modus", COMMIT_A, TREE_A)
	copy(modus.version[:], "0.116.0")
	modus.version_length = 7
	modus.signature = TREE_A
	copy(modus.branch[:], "main")
	modus.branch_length = 4
	// Given out of order: the writer sorts by name.
	given := [2]Pin{modus, host}
	written, problem = pins_write_text(given[:], output[:])
	testing.expect_value(t, problem.refusal, Pins_Refusal.None)
	TREE_TEXT :: "blake3:e365000000000000000000000000000000000000000000000000000000000054"
	expected := "{\n" +
		"  lexpkgs = {\n" +
		"    address = \"https://github.com/sachahjkl/lexpkgs\",\n" +
		"    commit = \"" + COMMIT_A + "\",\n" +
		"    nix_archive_hash = \"" + NIX_HASH_A + "\",\n" +
		"    tree = " + TREE_TEXT + ",\n" +
		"  },\n" +
		"  modus = {\n" +
		"    address = \"https://github.com/sachahjkl/modus\",\n" +
		"    branch = \"main\",\n" +
		"    commit = \"" + COMMIT_A + "\",\n" +
		"    signature = " + TREE_TEXT + ",\n" +
		"    tree = " + TREE_TEXT + ",\n" +
		"    version = \"0.116.0\",\n" +
		"  },\n" +
		"}\n"
	testing.expectf(t, string(output[:written]) == expected, "the text:\n%s", string(output[:written]))

	written, problem = pins_write_output(given[:], output[:])
	testing.expect_value(t, problem.refusal, Pins_Refusal.None)
	count, problem = pins_read(output[:written], read_back[:])
	testing.expect(t, problem.refusal == .None && count == 2)
	testing.expect(t, read_back[0] == host && read_back[1] == modus)
}

// The most pins, each with every field at its bound, take exactly the
// computed bounds of the text and of the output, and read back.
@(test)
pins_at_their_bounds_fit_the_computed_sizes :: proc(t: ^testing.T) {
	pins := make([]Pin, PINS_MOST, context.temp_allocator)
	for &pin, index in pins {
		name := strings.concatenate({strings.repeat("a", NAME_BYTES_MOST - 2, context.temp_allocator), "0", string([]u8{'a' + u8(index % 26)})}, context.temp_allocator)
		if index >= 26 {
			name = strings.concatenate({strings.repeat("b", NAME_BYTES_MOST - 2, context.temp_allocator), "0", string([]u8{'a' + u8(index - 26)})}, context.temp_allocator)
		}
		address := strings.concatenate({"https://", strings.repeat("h", ADDRESS_BYTES_MOST - len("https://"), context.temp_allocator)}, context.temp_allocator)
		made, refusal, _ := pin_make(name, address, COMMIT_A, TREE_A)
		testing.expect_value(t, refusal, Pins_Refusal.None)
		testing.expect(t, pin_nix_archive_hash_set(&made, NIX_HASH_A))
		made.signature = TREE_A
		for value in 0 ..< REFERENCE_BYTES_MOST {
			made.branch[value] = 'r'
			made.version[value] = '1'
		}
		made.branch_length = REFERENCE_BYTES_MOST
		made.version_length = REFERENCE_BYTES_MOST
		pin = made
	}
	text := make([]u8, PINS_TEXT_BYTES_MOST, context.temp_allocator)
	written, problem := pins_write_text(pins, text)
	testing.expectf(t, problem.refusal == .None && written == PINS_TEXT_BYTES_MOST, "text %d bytes, bound %d (%v)", written, PINS_TEXT_BYTES_MOST, problem.refusal)
	output := make([]u8, PINS_OUTPUT_BYTES_MOST, context.temp_allocator)
	written, problem = pins_write_output(pins, output)
	testing.expectf(t, problem.refusal == .None && written == PINS_OUTPUT_BYTES_MOST, "output %d bytes, bound %d (%v)", written, PINS_OUTPUT_BYTES_MOST, problem.refusal)
	read_back := make([]Pin, PINS_MOST, context.temp_allocator)
	count: int
	count, problem = pins_read(output[:written], read_back)
	testing.expect(t, problem.refusal == .None && count == PINS_MOST)
}
