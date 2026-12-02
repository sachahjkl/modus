// The one form of pins.lex: the typed pins that the evaluation of a
// pins.lex gives, read at one border from the canonical output of the
// evaluation, and the canonical text and output that each writer of pins.lex
// writes (src/md/infrastructure/host_pins.md, "The canonical pins form";
// src/md/features/lexicon_inputs.md, "What pins.lex records").
//
// A pins.lex is text that only the one evaluator of Lex reads. The tool
// evaluates it on the host, and the evaluation process evaluates it on
// modus; both give their output to this package, so one pins.lex reads the
// same on the host and on modus.
//
// This is a contract package: it imports contract packages only, calls no
// kernel operation, and allocates no memory.
package lexicon_pins

import "modus:contract/blake3"
import "modus:contract/declaration_eval"
import "modus:contract/text_encoding"

// Plan value: the pins of one lexicon. A lexicon names a few inputs (the
// lexicons of the repository name at most one); 32 is room for a lexicon
// that takes each of its C works as an input, and keeps the pins of a
// service in a fixed array.
PINS_MOST :: 32

// Plan value: the bytes of the name of an input, the bytes of a name of
// an entry of a tree in the records of the lexicons service.
NAME_BYTES_MOST :: 64

// Plan value: the bytes of an address. An HTTPS address of a git
// repository is far shorter; 256 keeps a pin within one row of the
// lexicons service.
ADDRESS_BYTES_MOST :: 256

// Plan value: the bytes of a branch or of a version. A name of a branch of
// git has no length limit of its own; 128 holds each name that a release
// or a branch of the inputs of modus uses.
REFERENCE_BYTES_MOST :: 128

// Format property: a commit of git is a SHA-1 of 20 bytes, written as 40
// lower case hexadecimal digits.
COMMIT_LENGTH :: 40

// Format property: the Nix archive hash is "sha256-" and the 32 bytes of
// SHA-256 in base64 with padding, 44 characters.
NIX_ARCHIVE_HASH_PREFIX :: "sha256-"
NIX_ARCHIVE_HASH_LENGTH :: len(NIX_ARCHIVE_HASH_PREFIX) + 44

// Format property: the address of a pin is an HTTPS address.
ADDRESS_PREFIX :: "https://"

// Format property: a hash literal of Lex, "blake3:" and 64 lower case
// hexadecimal digits.
HASH_LITERAL_LENGTH :: len("blake3:") + 2 * blake3.HASH_SIZE

// Computed: the canonical text of one pin with each field at its bound:
// the line of its name, one line for each field with its value, and its
// last line.
PIN_TEXT_BYTES_MOST ::
	len("  ") + NAME_BYTES_MOST + len(" = {\n") +
	len("    address = \"\",\n") + ADDRESS_BYTES_MOST +
	len("    branch = \"\",\n") + REFERENCE_BYTES_MOST +
	len("    commit = \"\",\n") + COMMIT_LENGTH +
	len("    nix_archive_hash = \"\",\n") + NIX_ARCHIVE_HASH_LENGTH +
	len("    signature = ,\n") + HASH_LITERAL_LENGTH +
	len("    tree = ,\n") + HASH_LITERAL_LENGTH +
	len("    version = \"\",\n") + REFERENCE_BYTES_MOST +
	len("  },\n")

// Computed: the canonical text of the most pins, each at its bound.
PINS_TEXT_BYTES_MOST :: len("{\n}\n") + PINS_MOST * PIN_TEXT_BYTES_MOST

// Computed: the canonical output of one pin with each field at its bound:
// its name, the tag and the count of its record, and for each field its
// name, its tag, and its text with its length or its hash.
PIN_OUTPUT_BYTES_MOST ::
	4 + NAME_BYTES_MOST + 1 + 4 +
	4 + len("address") + 1 + 4 + ADDRESS_BYTES_MOST +
	4 + len("branch") + 1 + 4 + REFERENCE_BYTES_MOST +
	4 + len("commit") + 1 + 4 + COMMIT_LENGTH +
	4 + len("nix_archive_hash") + 1 + 4 + NIX_ARCHIVE_HASH_LENGTH +
	4 + len("signature") + 1 + blake3.HASH_SIZE +
	4 + len("tree") + 1 + blake3.HASH_SIZE +
	4 + len("version") + 1 + 4 + REFERENCE_BYTES_MOST

// Computed: the canonical output of the most pins, each at its bound.
PINS_OUTPUT_BYTES_MOST :: declaration_eval.OUTPUT_HEADER_BYTES + 1 + 4 + PINS_MOST * PIN_OUTPUT_BYTES_MOST

// The fields of a pin, in the byte order of their names: the order of the
// canonical form and of the canonical output of a record.
Pin_Field :: enum u8 {
	None             = 0,
	Address          = 1,
	Branch           = 2,
	Commit           = 3,
	Nix_Archive_Hash = 4,
	Signature        = 5,
	Tree             = 6,
	Version          = 7,
}

@(rodata)
PIN_FIELD_NAMES := [Pin_Field]string {
	.None             = "",
	.Address          = "address",
	.Branch           = "branch",
	.Commit           = "commit",
	.Nix_Archive_Hash = "nix_archive_hash",
	.Signature        = "signature",
	.Tree             = "tree",
	.Version          = "version",
}

// The fields that each pin holds. The others are present when the resolve
// wrote them: branch when the input follows the default branch, version
// for newest_tag, signature for a signed input, and nix_archive_hash on
// the host tier only.
PIN_FIELDS_REQUIRED :: bit_set[Pin_Field]{.Address, .Commit, .Tree}

// One pin: one input of a lexicon at one exact state. A text field is its
// bytes up to its length; an absent optional text has the length 0.
Pin :: struct {
	name:                    [NAME_BYTES_MOST]u8,
	name_length:             u8,
	address:                 [ADDRESS_BYTES_MOST]u8,
	address_length:          u16,
	branch:                  [REFERENCE_BYTES_MOST]u8,
	branch_length:           u8,
	commit:                  [COMMIT_LENGTH]u8,
	nix_archive_hash:        [NIX_ARCHIVE_HASH_LENGTH]u8,
	nix_archive_hash_length: u8,
	signature:               Maybe(blake3.Hash),
	tree:                    blake3.Hash,
	version:                 [REFERENCE_BYTES_MOST]u8,
	version_length:          u8,
}

// Why a pins.lex, or the pins that a writer takes, are refused.
Pins_Refusal :: enum u8 {
	None                       = 0,
	Output_Not_Read            = 1, // The bytes are not a canonical output of an evaluation.
	Evaluation_Refused         = 2, // The evaluation refused the text: the problem has its place.
	Not_A_Record               = 3,
	Too_Many_Pins              = 4,
	Name_Not_Valid             = 5,
	Name_Twice                 = 6,
	Pin_Not_A_Record           = 7,
	Field_Unknown              = 8,
	Field_Missing              = 9,
	Field_Wrong_Kind           = 10,
	Text_Not_Literal           = 11,
	Text_Too_Long              = 12,
	Address_Not_Valid          = 13,
	Commit_Not_Valid           = 14,
	Nix_Archive_Hash_Not_Valid = 15,
	Hash_Zero                  = 16,
	Buffer_Too_Small           = 17,
	Text_Empty                 = 18,
}

// A refusal with the pin and the field that it names. An evaluation that
// refused the text gives its failure kind, its line, its column and its
// detail; the other refusals name the pin and the field, as the canonical
// output of a value holds no place.
Pins_Problem :: struct {
	refusal:      Pins_Refusal,
	pin:          string,
	field:        string,
	failure_kind: declaration_eval.Failure_Kind,
	line:         u32,
	column:       u32,
	detail:       string,
}

pin_name :: proc "contextless" (pin: ^Pin) -> string {
	return string(pin.name[:pin.name_length])
}

pin_address :: proc "contextless" (pin: ^Pin) -> string {
	return string(pin.address[:pin.address_length])
}

pin_branch :: proc "contextless" (pin: ^Pin) -> string {
	return string(pin.branch[:pin.branch_length])
}

pin_commit :: proc "contextless" (pin: ^Pin) -> string {
	return string(pin.commit[:])
}

pin_nix_archive_hash :: proc "contextless" (pin: ^Pin) -> string {
	return string(pin.nix_archive_hash[:pin.nix_archive_hash_length])
}

pin_version :: proc "contextless" (pin: ^Pin) -> string {
	return string(pin.version[:pin.version_length])
}

// A word of Lex is no name of a field. The list is the list of the parser
// of Lex, which this contract cannot import; a host test of the tool
// compares the two.
@(rodata)
WORDS_OF_LEX := [?]string{"_", "let", "in", "with", "if", "then", "else", "true", "false", "match"}

// name_valid keeps a name that a Lex literal and the Nix reader both read:
// lower case letters, digits and _, from a letter, and no word of Lex.
name_valid :: proc "contextless" (name: string) -> bool {
	if len(name) == 0 || len(name) > NAME_BYTES_MOST || name[0] < 'a' || name[0] > 'z' {
		return false
	}
	for index in 0 ..< len(name) {
		character := name[index]
		if !(character >= 'a' && character <= 'z' || character >= '0' && character <= '9' || character == '_') {
			return false
		}
	}
	for word in WORDS_OF_LEX {
		if name == word {
			return false
		}
	}
	return true
}

// literal_text_valid keeps a text that a Lex literal holds as its bytes,
// with no escape and no interpolation: UTF-8 with no control character, no
// quote, no backslash and no $.
literal_text_valid :: proc "contextless" (text: string) -> bool {
	if !text_encoding.text_valid(transmute([]u8)text) {
		return false
	}
	for index in 0 ..< len(text) {
		character := text[index]
		if character == '"' || character == '\\' || character == '$' {
			return false
		}
	}
	return true
}

// address_valid keeps an HTTPS address with a host and no space.
address_valid :: proc "contextless" (address: string) -> bool {
	if len(address) <= len(ADDRESS_PREFIX) || len(address) > ADDRESS_BYTES_MOST || address[:len(ADDRESS_PREFIX)] != ADDRESS_PREFIX {
		return false
	}
	if address[len(ADDRESS_PREFIX)] == '/' || !literal_text_valid(address) {
		return false
	}
	for index in 0 ..< len(address) {
		if address[index] == ' ' {
			return false
		}
	}
	return true
}

commit_valid :: proc "contextless" (commit: string) -> bool {
	if len(commit) != COMMIT_LENGTH {
		return false
	}
	for index in 0 ..< len(commit) {
		character := commit[index]
		if !(character >= '0' && character <= '9' || character >= 'a' && character <= 'f') {
			return false
		}
	}
	return true
}

nix_archive_hash_valid :: proc "contextless" (text: string) -> bool {
	if len(text) != NIX_ARCHIVE_HASH_LENGTH || text[:len(NIX_ARCHIVE_HASH_PREFIX)] != NIX_ARCHIVE_HASH_PREFIX {
		return false
	}
	digits := text[len(NIX_ARCHIVE_HASH_PREFIX):]
	// 32 bytes take 43 characters of base64 and one '=' of padding.
	if digits[len(digits) - 1] != '=' {
		return false
	}
	for index in 0 ..< len(digits) - 1 {
		character := digits[index]
		if !(character >= 'a' && character <= 'z' || character >= 'A' && character <= 'Z' || character >= '0' && character <= '9' || character == '+' || character == '/') {
			return false
		}
	}
	return true
}

@(private)
hash_zero :: proc "contextless" (hash: blake3.Hash) -> bool {
	accumulated: u8
	for value in hash {
		accumulated |= value
	}
	return accumulated == 0
}

@(private)
text_compare :: proc "contextless" (left, right: string) -> int {
	for index in 0 ..< min(len(left), len(right)) {
		if left[index] != right[index] {
			return left[index] < right[index] ? -1 : 1
		}
	}
	if len(left) != len(right) {
		return len(left) < len(right) ? -1 : 1
	}
	return 0
}

// pin_field_of_name is the one border from the name of a field of a pin
// to its member. A name that names no member is refused.
pin_field_of_name :: proc "contextless" (name: string) -> (field: Pin_Field, ok: bool) {
	for field_name, member in PIN_FIELD_NAMES {
		if member != .None && field_name == name {
			return member, true
		}
	}
	return .None, false
}

// pin_check gives the first fault of one pin that a writer takes, with the
// field that it names.
pin_check :: proc "contextless" (pin: ^Pin) -> (refusal: Pins_Refusal, field: string) {
	if int(pin.name_length) > NAME_BYTES_MOST || !name_valid(pin_name(pin)) {
		return .Name_Not_Valid, ""
	}
	if int(pin.address_length) > ADDRESS_BYTES_MOST || !address_valid(pin_address(pin)) {
		return .Address_Not_Valid, PIN_FIELD_NAMES[.Address]
	}
	if int(pin.branch_length) > REFERENCE_BYTES_MOST || !literal_text_valid(pin_branch(pin)) {
		return .Text_Not_Literal, PIN_FIELD_NAMES[.Branch]
	}
	if !commit_valid(pin_commit(pin)) {
		return .Commit_Not_Valid, PIN_FIELD_NAMES[.Commit]
	}
	if int(pin.nix_archive_hash_length) > NIX_ARCHIVE_HASH_LENGTH || pin.nix_archive_hash_length != 0 && !nix_archive_hash_valid(pin_nix_archive_hash(pin)) {
		return .Nix_Archive_Hash_Not_Valid, PIN_FIELD_NAMES[.Nix_Archive_Hash]
	}
	if signature, signed := pin.signature.?; signed && hash_zero(signature) {
		return .Hash_Zero, PIN_FIELD_NAMES[.Signature]
	}
	if hash_zero(pin.tree) {
		return .Hash_Zero, PIN_FIELD_NAMES[.Tree]
	}
	if int(pin.version_length) > REFERENCE_BYTES_MOST || !literal_text_valid(pin_version(pin)) {
		return .Text_Not_Literal, PIN_FIELD_NAMES[.Version]
	}
	return .None, ""
}

// pins_read reads the canonical output of the evaluation of a pins.lex
// into pins, in the byte order of their names. It refuses the first fault
// and names its pin and its field; a refused evaluation gives its place.
// On a refusal, count is 0.
pins_read :: proc "contextless" (output: []u8, pins: []Pin) -> (count: int, problem: Pins_Problem) {
	header, validate_refusal := declaration_eval.output_validate(output)
	if validate_refusal != .None {
		return 0, {refusal = .Output_Not_Read}
	}
	reader := declaration_eval.Output_Reader{bytes = output, offset = declaration_eval.OUTPUT_HEADER_BYTES}
	switch header.status {
	case .Refused:
		detail, _ := declaration_eval.output_read_string(&reader)
		return 0, {refusal = .Evaluation_Refused, failure_kind = header.failure_kind, line = header.line, column = header.column, detail = detail}
	case .Ok:
	}
	// The output is valid whole, so each read below succeeds; the reads
	// still check, so that a fault of the validation is no read past the end.
	tag, tag_refusal := declaration_eval.output_read_tag(&reader)
	if tag_refusal != .None {
		return 0, {refusal = .Output_Not_Read}
	}
	if tag != .Record {
		return 0, {refusal = .Not_A_Record}
	}
	pin_count, count_refusal := declaration_eval.output_read_u32(&reader)
	if count_refusal != .None {
		return 0, {refusal = .Output_Not_Read}
	}
	if u64(pin_count) > u64(len(pins)) || pin_count > PINS_MOST {
		return 0, {refusal = .Too_Many_Pins}
	}
	for index in 0 ..< int(pin_count) {
		name, name_refusal := declaration_eval.output_read_string(&reader)
		if name_refusal != .None {
			return 0, {refusal = .Output_Not_Read}
		}
		if !name_valid(name) {
			return 0, {refusal = .Name_Not_Valid, pin = name}
		}
		pin := &pins[index]
		pin^ = {}
		copy(pin.name[:], name)
		pin.name_length = u8(len(name))
		if problem = pin_read(&reader, pin, name); problem.refusal != .None {
			return 0, problem
		}
	}
	return int(pin_count), {}
}

@(private = "file")
pin_read :: proc "contextless" (reader: ^declaration_eval.Output_Reader, pin: ^Pin, name: string) -> (problem: Pins_Problem) {
	tag, tag_refusal := declaration_eval.output_read_tag(reader)
	if tag_refusal != .None {
		return {refusal = .Output_Not_Read, pin = name}
	}
	if tag != .Record {
		return {refusal = .Pin_Not_A_Record, pin = name}
	}
	field_count, count_refusal := declaration_eval.output_read_u32(reader)
	if count_refusal != .None {
		return {refusal = .Output_Not_Read, pin = name}
	}
	seen: bit_set[Pin_Field]
	for _ in 0 ..< field_count {
		field_name, field_name_refusal := declaration_eval.output_read_string(reader)
		if field_name_refusal != .None {
			return {refusal = .Output_Not_Read, pin = name}
		}
		field, known := pin_field_of_name(field_name)
		if !known {
			return {refusal = .Field_Unknown, pin = name, field = field_name}
		}
		seen += {field}
		value_tag, value_tag_refusal := declaration_eval.output_read_tag(reader)
		if value_tag_refusal != .None {
			return {refusal = .Output_Not_Read, pin = name}
		}
		switch field {
		case .None:
			return {refusal = .Field_Unknown, pin = name, field = field_name}
		case .Signature, .Tree:
			if value_tag != .Hash {
				return {refusal = .Field_Wrong_Kind, pin = name, field = field_name}
			}
			hash, hash_refusal := declaration_eval.output_read_hash(reader)
			if hash_refusal != .None {
				return {refusal = .Output_Not_Read, pin = name}
			}
			if hash_zero(hash) {
				return {refusal = .Hash_Zero, pin = name, field = field_name}
			}
			if field == .Tree {
				pin.tree = hash
			} else {
				pin.signature = hash
			}
		case .Address, .Branch, .Commit, .Nix_Archive_Hash, .Version:
			if value_tag != .Text {
				return {refusal = .Field_Wrong_Kind, pin = name, field = field_name}
			}
			text, text_refusal := declaration_eval.output_read_string(reader)
			if text_refusal != .None {
				return {refusal = .Output_Not_Read, pin = name}
			}
			if !literal_text_valid(text) {
				return {refusal = .Text_Not_Literal, pin = name, field = field_name, detail = text}
			}
			if problem = pin_text_take(pin, field, text); problem.refusal != .None {
				problem.pin, problem.field = name, field_name
				return problem
			}
		}
	}
	for field_name, member in PIN_FIELD_NAMES {
		if member in PIN_FIELDS_REQUIRED && member not_in seen {
			return {refusal = .Field_Missing, pin = name, field = field_name}
		}
	}
	return {}
}

// pin_text_take checks one text field of a pin and writes it.
@(private = "file")
pin_text_take :: proc "contextless" (pin: ^Pin, field: Pin_Field, text: string) -> (problem: Pins_Problem) {
	switch field {
	case .Address:
		if !address_valid(text) {
			return {refusal = .Address_Not_Valid, detail = text}
		}
		copy(pin.address[:], text)
		pin.address_length = u16(len(text))
	case .Branch:
		if len(text) == 0 {
			return {refusal = .Text_Empty, detail = text}
		}
		if len(text) > REFERENCE_BYTES_MOST {
			return {refusal = .Text_Too_Long, detail = text}
		}
		copy(pin.branch[:], text)
		pin.branch_length = u8(len(text))
	case .Commit:
		if !commit_valid(text) {
			return {refusal = .Commit_Not_Valid, detail = text}
		}
		copy(pin.commit[:], text)
	case .Nix_Archive_Hash:
		if !nix_archive_hash_valid(text) {
			return {refusal = .Nix_Archive_Hash_Not_Valid, detail = text}
		}
		copy(pin.nix_archive_hash[:], text)
		pin.nix_archive_hash_length = u8(len(text))
	case .Version:
		if len(text) == 0 {
			return {refusal = .Text_Empty, detail = text}
		}
		if len(text) > REFERENCE_BYTES_MOST {
			return {refusal = .Text_Too_Long, detail = text}
		}
		copy(pin.version[:], text)
		pin.version_length = u8(len(text))
	case .None, .Signature, .Tree:
	}
	return {}
}

// pins_sorted_check checks each pin, and that no name is there twice, and
// writes into order the indexes of pins in the byte order of their names.
@(private = "file")
pins_sorted_check :: proc "contextless" (pins: []Pin, order: ^[PINS_MOST]int) -> (problem: Pins_Problem) {
	if len(pins) > PINS_MOST {
		return {refusal = .Too_Many_Pins}
	}
	for index in 0 ..< len(pins) {
		if refusal, field := pin_check(&pins[index]); refusal != .None {
			name := pin_name(&pins[index]) if int(pins[index].name_length) <= NAME_BYTES_MOST else ""
			return {refusal = refusal, pin = name, field = field}
		}
		order[index] = index
	}
	for index in 1 ..< len(pins) {
		key := order[index]
		place := index - 1
		for place >= 0 && text_compare(pin_name(&pins[order[place]]), pin_name(&pins[key])) > 0 {
			order[place + 1] = order[place]
			place -= 1
		}
		order[place + 1] = key
	}
	for index in 1 ..< len(pins) {
		if pin_name(&pins[order[index - 1]]) == pin_name(&pins[order[index]]) {
			return {refusal = .Name_Twice, pin = pin_name(&pins[order[index]])}
		}
	}
	return {}
}

@(rodata, private = "file")
LOWER_HEXADECIMAL_DIGITS := [16]u8{'0', '1', '2', '3', '4', '5', '6', '7', '8', '9', 'a', 'b', 'c', 'd', 'e', 'f'}

// A writer of text that counts the bytes that it needs, and writes them
// only where the output holds them.
@(private = "file")
Text_Writer :: struct {
	output:  []u8,
	written: int,
}

@(private = "file")
text_put :: proc "contextless" (writer: ^Text_Writer, text: string) {
	if writer.written + len(text) <= len(writer.output) {
		copy(writer.output[writer.written:], text)
	}
	writer.written += len(text)
}

@(private = "file")
text_put_hash :: proc "contextless" (writer: ^Text_Writer, hash: blake3.Hash) {
	text_put(writer, "blake3:")
	pair: [2]u8
	for value in hash {
		pair[0] = LOWER_HEXADECIMAL_DIGITS[value >> 4]
		pair[1] = LOWER_HEXADECIMAL_DIGITS[value & 0x0F]
		text_put(writer, string(pair[:]))
	}
}

@(private = "file")
text_put_field :: proc "contextless" (writer: ^Text_Writer, field: Pin_Field, value: string) {
	text_put(writer, "    ")
	text_put(writer, PIN_FIELD_NAMES[field])
	text_put(writer, " = \"")
	text_put(writer, value)
	text_put(writer, "\",\n")
}

@(private = "file")
pins_text_put :: proc "contextless" (writer: ^Text_Writer, pins: []Pin, order: ^[PINS_MOST]int) {
	text_put(writer, "{\n")
	for position in 0 ..< len(pins) {
		pin := &pins[order[position]]
		text_put(writer, "  ")
		text_put(writer, pin_name(pin))
		text_put(writer, " = {\n")
		text_put_field(writer, .Address, pin_address(pin))
		if pin.branch_length > 0 {
			text_put_field(writer, .Branch, pin_branch(pin))
		}
		text_put_field(writer, .Commit, pin_commit(pin))
		if pin.nix_archive_hash_length > 0 {
			text_put_field(writer, .Nix_Archive_Hash, pin_nix_archive_hash(pin))
		}
		if signature, signed := pin.signature.?; signed {
			text_put(writer, "    signature = ")
			text_put_hash(writer, signature)
			text_put(writer, ",\n")
		}
		text_put(writer, "    tree = ")
		text_put_hash(writer, pin.tree)
		text_put(writer, ",\n")
		if pin.version_length > 0 {
			text_put_field(writer, .Version, pin_version(pin))
		}
		text_put(writer, "  },\n")
	}
	text_put(writer, "}\n")
}

// pins_write_text writes the one canonical form of pins.lex: the pins in
// the byte order of their names, one field for each line in the byte order
// of the field names, two spaces of indentation, a comma after each field
// and each pin, and one newline at the end. A lexicon with no input is
// "{}" and a newline. It checks each pin first, and writes nothing on a
// refusal or when output is too small.
pins_write_text :: proc "contextless" (pins: []Pin, output: []u8) -> (written: int, problem: Pins_Problem) {
	order: [PINS_MOST]int
	if problem = pins_sorted_check(pins, &order); problem.refusal != .None {
		return 0, problem
	}
	if len(pins) == 0 {
		EMPTY :: "{}\n"
		if len(output) < len(EMPTY) {
			return 0, {refusal = .Buffer_Too_Small}
		}
		copy(output, EMPTY)
		return len(EMPTY), {}
	}
	counter := Text_Writer{}
	pins_text_put(&counter, pins, &order)
	if counter.written > len(output) {
		return 0, {refusal = .Buffer_Too_Small}
	}
	writer := Text_Writer{output = output}
	pins_text_put(&writer, pins, &order)
	return writer.written, {}
}

// pins_write_output writes pins as the canonical output of an evaluation
// of their pins.lex, the form that pins_read reads: a service that takes
// the pins as an output keeps them in that form, with no parser of text.
// It checks each pin first. On a refusal, written is 0.
pins_write_output :: proc "contextless" (pins: []Pin, output: []u8) -> (written: int, problem: Pins_Problem) {
	order: [PINS_MOST]int
	if problem = pins_sorted_check(pins, &order); problem.refusal != .None {
		return 0, problem
	}
	writer := declaration_eval.output_writer_start(output, {status = .Ok, failure_kind = .None})
	declaration_eval.output_write_u8(&writer, u8(declaration_eval.Value_Tag.Record))
	declaration_eval.output_write_u32(&writer, u32(len(pins)))
	for position in 0 ..< len(pins) {
		pin := &pins[order[position]]
		declaration_eval.output_write_string(&writer, pin_name(pin))
		present := PIN_FIELDS_REQUIRED
		if pin.branch_length > 0 {
			present += {.Branch}
		}
		if pin.nix_archive_hash_length > 0 {
			present += {.Nix_Archive_Hash}
		}
		if _, signed := pin.signature.?; signed {
			present += {.Signature}
		}
		if pin.version_length > 0 {
			present += {.Version}
		}
		declaration_eval.output_write_u8(&writer, u8(declaration_eval.Value_Tag.Record))
		declaration_eval.output_write_u32(&writer, u32(card(present)))
		for field in Pin_Field {
			if field not_in present {
				continue
			}
			declaration_eval.output_write_string(&writer, PIN_FIELD_NAMES[field])
			switch field {
			case .None:
			case .Address:
				declaration_eval.output_write_text(&writer, pin_address(pin))
			case .Branch:
				declaration_eval.output_write_text(&writer, pin_branch(pin))
			case .Commit:
				declaration_eval.output_write_text(&writer, pin_commit(pin))
			case .Nix_Archive_Hash:
				declaration_eval.output_write_text(&writer, pin_nix_archive_hash(pin))
			case .Signature:
				declaration_eval.output_write_hash(&writer, pin.signature.? or_else {})
			case .Tree:
				declaration_eval.output_write_hash(&writer, pin.tree)
			case .Version:
				declaration_eval.output_write_text(&writer, pin_version(pin))
			}
		}
	}
	if writer.overflow {
		return 0, {refusal = .Buffer_Too_Small}
	}
	return writer.written, {}
}

// pin_make gives a pin of the required fields, checked. A caller adds an
// optional field with its setter.
pin_make :: proc "contextless" (name, address, commit: string, tree: blake3.Hash) -> (pin: Pin, refusal: Pins_Refusal, field: string) {
	if !name_valid(name) {
		return {}, .Name_Not_Valid, ""
	}
	if !address_valid(address) {
		return {}, .Address_Not_Valid, PIN_FIELD_NAMES[.Address]
	}
	if !commit_valid(commit) {
		return {}, .Commit_Not_Valid, PIN_FIELD_NAMES[.Commit]
	}
	if hash_zero(tree) {
		return {}, .Hash_Zero, PIN_FIELD_NAMES[.Tree]
	}
	copy(pin.name[:], name)
	pin.name_length = u8(len(name))
	copy(pin.address[:], address)
	pin.address_length = u16(len(address))
	copy(pin.commit[:], commit)
	pin.tree = tree
	return pin, .None, ""
}

// pin_nix_archive_hash_set writes the Nix archive hash of a pin of the
// host tier, checked.
pin_nix_archive_hash_set :: proc "contextless" (pin: ^Pin, text: string) -> bool {
	if !nix_archive_hash_valid(text) {
		return false
	}
	copy(pin.nix_archive_hash[:], text)
	pin.nix_archive_hash_length = u8(len(text))
	return true
}
