// The pins of the repository on the host: the declared inputs of
// project.lex and the lock pins.lex, both read through the one evaluator of
// Lex, and the one canonical form of pins.lex that the tool writes
// (src/md/infrastructure/host_pins.md).
package pins

import "core:fmt"
import "core:mem"
import "core:slice"
import "core:strings"
import "modus:contract/blake3"
import "modus:contract/declaration_eval"
import "modus:lex_evaluator"
import "modus:lex_parser"

// The declaration of the inputs, at the root of the repository.
PROJECT_FILE :: "project.lex"

// The lock of the inputs, beside the declaration.
PINS_FILE :: "pins.lex"

// The host catalog: the source functions of the catalog declaration that
// the host resolves. Each one gives a source record and does nothing else,
// so project.lex keeps its text when the native catalog replaces this one.
HOST_CATALOG_SOURCE :: `{
  github = {
    source = (repository: Text, branch: Text = "", tag: Text = "", commit: Text = "", newest_tag: Text = "") => {
      kind = "github",
      repository = repository,
      branch = branch,
      tag = tag,
      commit = commit,
      newest_tag = newest_tag,
    },
  },
}
`

// The address of a repository of GitHub, before its owner and its name.
GITHUB_ADDRESS_PREFIX :: "https://github.com/"

// Format property: the prefix of the Nix archive hash, SHA-256 in the
// form of a subresource integrity hash.
NIX_ARCHIVE_HASH_PREFIX :: "sha256-"

// Format property: 32 bytes of SHA-256 in base64 with padding.
NIX_ARCHIVE_HASH_BASE64_LENGTH :: 44

// Format property: a commit of git is a SHA-1 of 20 bytes in hexadecimal.
COMMIT_HEXADECIMAL_LENGTH :: 40

// The one place of the version in a pattern of tags.
VERSION_PLACEHOLDER :: "{version}"

// The kinds of source that the host catalog gives. The field kind of the
// source record crosses into the tool at source_kind_of_text only.
Source_Kind :: enum u8 {
	GitHub = 1,
}

// What a declared input follows: exactly one of the four arguments of a
// source function names it.
Reference_Kind :: enum u8 {
	Branch     = 1,
	Tag        = 2,
	Commit     = 3,
	Newest_Tag = 4,
}

// One input of project.lex, after the border.
Declared_Input :: struct {
	name:           string,
	source_kind:    Source_Kind,
	repository:     string,
	address:        string,
	reference_kind: Reference_Kind,
	reference:      string,
}

// One pin of pins.lex. Its fields are in the byte order of their names,
// the order of the canonical form.
Pin :: struct {
	name:             string,
	address:          string,
	commit:           string,
	nix_archive_hash: string,
	tree:             blake3.Hash,
}

// Why the tool refuses a declaration, a lock or a resolve.
Pins_Refusal :: enum u8 {
	None                       = 0,
	File_Not_Read              = 1,
	Evaluation_Refused         = 2,
	Not_A_Record               = 3,
	Name_Not_Valid             = 4,
	Pin_Not_A_Record           = 5,
	Field_Missing              = 6,
	Field_Unknown              = 7,
	Field_Wrong_Kind           = 8,
	Text_Not_Literal           = 9,
	Address_Not_Valid          = 10,
	Commit_Not_Valid           = 11,
	Nix_Archive_Hash_Not_Valid = 12,
	Not_Canonical              = 13,
	Pin_Not_Declared           = 14,
	Input_Not_Pinned           = 15,
	Address_Not_Declared       = 16,
	Commit_Not_Declared        = 17,
	Source_Not_A_Record        = 18,
	Source_Kind_Unknown        = 19,
	Repository_Not_Valid       = 20,
	Reference_Missing          = 21,
	Reference_Twice            = 22,
	Version_Pattern_Not_Valid  = 23,
	Reference_Not_Found        = 24,
	Input_Unknown              = 25,
	Process_Failed             = 26,
	Prefetch_Not_Read          = 27,
	Folder_Entry_Not_Kept      = 28,
	Folder_Not_Read            = 29,
	Folder_Too_Large           = 30,
	Folder_Name_Not_Kept       = 31,
	Submodules_Not_Kept        = 32,
}

// A refusal with the input or the field that it names, and a detail that
// the sentence gives when the tool knows it.
Pins_Problem :: struct {
	refusal: Pins_Refusal,
	subject: string,
	detail:  string,
}

// problem_sentence gives the sentence of a refusal: what did not happen,
// to which object, then the cause, then what the reader can do.
problem_sentence :: proc(problem: Pins_Problem) -> string {
	s, d := problem.subject, problem.detail
	switch problem.refusal {
	case .None:
		return ""
	case .File_Not_Read:
		return fmt.tprintf("%s was not read: %s.", s, d)
	case .Evaluation_Refused:
		return fmt.tprintf("%s was not evaluated: %s.", s, d)
	case .Not_A_Record:
		return fmt.tprintf("%s was not read: its value is not a record of inputs.", s)
	case .Name_Not_Valid:
		return fmt.tprintf("The input %q was not read: a name has lower case letters, digits and _, and starts with a letter.", s)
	case .Pin_Not_A_Record:
		return fmt.tprintf("The pin %s was not read: its value is not a record.", s)
	case .Field_Missing:
		return fmt.tprintf("The pin %s was not read: it has no field %s.", s, d)
	case .Field_Unknown:
		return fmt.tprintf("The pin %s was not read: the field %s is not a field of a pin.", s, d)
	case .Field_Wrong_Kind:
		return fmt.tprintf("The pin %s was not read: the field %s is not of its kind.", s, d)
	case .Text_Not_Literal:
		return fmt.tprintf("The pin %s was not read: the field %s holds a quote, a backslash, a dollar sign or a control character.", s, d)
	case .Address_Not_Valid:
		return fmt.tprintf("The pin %s was not read: the address %q is not an address of a repository of GitHub.", s, d)
	case .Commit_Not_Valid:
		return fmt.tprintf("The pin %s was not read: the commit %q is not 40 lower case hexadecimal digits.", s, d)
	case .Nix_Archive_Hash_Not_Valid:
		return fmt.tprintf("The pin %s was not read: the Nix archive hash %q is not sha256- and 44 characters of base64.", s, d)
	case .Not_Canonical:
		return fmt.tprintf("%s was not accepted: it is not in its canonical form. Run modustool pins update to write it again.", s)
	case .Pin_Not_Declared:
		return fmt.tprintf("The pin %s was not accepted: project.lex declares no input %s. Run modustool pins update to remove it.", s, s)
	case .Input_Not_Pinned:
		return fmt.tprintf("The input %s has no pin in pins.lex. Run modustool pins update %s.", s, s)
	case .Address_Not_Declared:
		return fmt.tprintf("The pin %s was not accepted: its address %q is not the address that project.lex declares. Run modustool pins update %s.", s, d, s)
	case .Commit_Not_Declared:
		return fmt.tprintf("The pin %s was not accepted: project.lex declares the commit %s. Run modustool pins update %s.", s, d, s)
	case .Source_Not_A_Record:
		return fmt.tprintf("The input %s was not read: its value is not a source of the catalog.", s)
	case .Source_Kind_Unknown:
		return fmt.tprintf("The input %s was not read: the host has no source of the kind %q.", s, d)
	case .Repository_Not_Valid:
		return fmt.tprintf("The input %s was not read: the repository %q is not an owner and a name with one / between them.", s, d)
	case .Reference_Missing:
		return fmt.tprintf("The input %s was not read: it names no branch, tag, commit or newest_tag.", s)
	case .Reference_Twice:
		return fmt.tprintf("The input %s was not read: it names more than one of branch, tag, commit and newest_tag.", s)
	case .Version_Pattern_Not_Valid:
		return fmt.tprintf("The input %s was not read: the pattern %q does not hold {version} once.", s, d)
	case .Reference_Not_Found:
		return fmt.tprintf("The input %s was not resolved: %s.", s, d)
	case .Input_Unknown:
		return fmt.tprintf("The input %s was not resolved: project.lex declares no input of this name.", s)
	case .Process_Failed:
		return fmt.tprintf("The input %s was not resolved: %s.", s, d)
	case .Prefetch_Not_Read:
		return fmt.tprintf("The input %s was not resolved: the answer of nix flake prefetch was not read (%s).", s, d)
	case .Folder_Entry_Not_Kept:
		return fmt.tprintf("The tree of %s was not hashed: %s is not a file or a folder, and a modus tree holds no other kind.", s, d)
	case .Folder_Not_Read:
		return fmt.tprintf("The tree of %s was not hashed: %s was not read.", s, d)
	case .Folder_Too_Large:
		return fmt.tprintf("The tree of %s was not hashed: the folder %s has more entries than the tree format holds.", s, d)
	case .Folder_Name_Not_Kept:
		return fmt.tprintf("The tree of %s was not hashed: the name of %s is not a name of a modus tree (empty, longer than 255 bytes, or not UTF-8).", s, d)
	case .Submodules_Not_Kept:
		return fmt.tprintf("The input %s was not pinned: its tree holds .gitmodules, and a modus tree keeps no submodule. Declare each submodule as one more input.", s)
	}
	return ""
}

// A value of the canonical output of the evaluator, as the pins read it.
Lex_Value_Kind :: enum u8 {
	Text   = 1,
	Hash   = 2,
	Member = 3,
	Record = 4,
	Other  = 5,
}

Lex_Value :: struct {
	kind:   Lex_Value_Kind,
	text:   string,
	hash:   blake3.Hash,
	fields: []Lex_Field,
}

Lex_Field :: struct {
	name:  string,
	value: Lex_Value,
}

// evaluate reads source with the one evaluator of Lex, forces field_path,
// and gives its value from the canonical output. The pools grow by scale
// until the declaration fits, as the evaluation process does.
evaluate :: proc(subject, source, field_path: string, bindings: []lex_evaluator.Declaration_Binding) -> (value: Lex_Value, problem: Pins_Problem) {
	workspace := new(lex_evaluator.Declaration_Workspace)
	defer free(workspace)
	scale := lex_evaluator.declaration_scale_of_text(u64(len(source)))
	// Plan value: the canonical output of a record of texts and hashes is
	// near the size of its text (a hash is 32 bytes for a literal of 71),
	// so four times the text is room; 64 KiB keeps a small file from a
	// second try for a few bytes of headers. The buffer doubles when it is
	// short, so no size of a file is refused here.
	output_bytes := max(4 * len(source), 64 * 1024)
	for {
		pools := lex_evaluator.declaration_pools_of_scale(scale)
		memory, allocation_error := mem.alloc_bytes(lex_evaluator.declaration_workspace_bytes(pools), 64)
		if allocation_error != nil {
			return {}, {refusal = .Evaluation_Refused, subject = subject, detail = "the memory of the evaluation was not given"}
		}
		defer delete(memory)
		if !lex_evaluator.declaration_workspace_carve(workspace, memory, pools) {
			return {}, {refusal = .Evaluation_Refused, subject = subject, detail = "the memory of the evaluation was not given"}
		}
		config := lex_evaluator.Declaration_Config {
			bindings    = bindings,
			stack_bytes = EVALUATION_STACK_BYTES,
		}
		output := make([]u8, output_bytes, context.temp_allocator)
		written, ok := lex_evaluator.declaration_evaluate_to_buffer(workspace, source, field_path, config, output)
		if next_scale, grow := lex_evaluator.declaration_scale_after(workspace, scale); grow {
			scale = next_scale
			continue
		}
		if !ok {
			output_bytes *= 2
			continue
		}
		header, reader, header_refusal := declaration_eval.output_read_header(output[:written])
		if header_refusal != .None {
			return {}, {refusal = .Evaluation_Refused, subject = subject, detail = fmt.tprintf("its output was refused (%v)", header_refusal)}
		}
		switch header.status {
		case .Refused:
			detail, _ := declaration_eval.output_read_string(&reader)
			text := fmt.tprintf("line %d, column %d: %v", header.line, header.column, header.failure_kind)
			if detail != "" {
				text = fmt.tprintf("%s, %s", text, detail)
			}
			return {}, {refusal = .Evaluation_Refused, subject = subject, detail = text}
		case .Ok:
		}
		read_value, read_refusal := value_read(&reader, 0)
		if read_refusal != .None || reader.offset != written {
			return {}, {refusal = .Evaluation_Refused, subject = subject, detail = fmt.tprintf("its output was refused (%v)", read_refusal)}
		}
		return read_value, {}
	}
}

// Computed: the stack of the evaluator on the host, the size that the host
// tests of the evaluator give it for whole declarations.
EVALUATION_STACK_BYTES :: 2 * 1024 * 1024

// value_read decodes one value of the canonical output. A kind that the
// pins never hold is kept as Other, and its bytes are still checked.
value_read :: proc(reader: ^declaration_eval.Output_Reader, depth: int) -> (value: Lex_Value, refusal: declaration_eval.Output_Refusal) {
	if depth >= declaration_eval.OUTPUT_DEPTH_LIMIT {
		return {}, .Depth_Limit_Exceeded
	}
	start := reader.offset
	tag := declaration_eval.output_read_tag(reader) or_return
	switch tag {
	case .Text:
		return {kind = .Text, text = declaration_eval.output_read_string(reader) or_return}, .None
	case .Member:
		return {kind = .Member, text = declaration_eval.output_read_string(reader) or_return}, .None
	case .Hash:
		return {kind = .Hash, hash = declaration_eval.output_read_hash(reader) or_return}, .None
	case .Record:
		count := declaration_eval.output_read_u32(reader) or_return
		if u64(count) > u64(len(reader.bytes) - reader.offset) / 5 {
			return {}, .Truncated
		}
		fields := make([]Lex_Field, count, context.temp_allocator)
		for &field in fields {
			field.name = declaration_eval.output_read_string(reader) or_return
			field.value = value_read(reader, depth + 1) or_return
		}
		return {kind = .Record, fields = fields}, .None
	case .Integer, .Boolean, .Module_Ref, .Recipe_Ref, .Follow_Ref, .Store_Ref, .List, .Plan, .Project, .Tree_Ref, .Integer_Unit:
		reader.offset = start
		declaration_eval.output_skip_value(reader, depth) or_return
		return {kind = .Other}, .None
	}
	return {}, .Unknown_Value_Tag
}

// input_name_valid keeps the names that the Nix reader matches too: lower
// case letters, digits and _, from a letter, and no word of Lex.
input_name_valid :: proc(name: string) -> bool {
	if len(name) == 0 || name[0] < 'a' || name[0] > 'z' || !lex_parser.name_valid(name) {
		return false
	}
	for character in transmute([]u8)name {
		if !(character >= 'a' && character <= 'z' || character >= '0' && character <= '9' || character == '_') {
			return false
		}
	}
	return true
}

// literal_text_valid keeps a text that a Lex literal holds as its bytes,
// with no escape and no interpolation.
literal_text_valid :: proc(text: string) -> bool {
	for character in transmute([]u8)text {
		if character < 0x20 || character == 0x7F || character == '"' || character == '\\' || character == '$' {
			return false
		}
	}
	return true
}

// repository_valid keeps an owner and a name of GitHub: letters, digits,
// '.', '-' and '_', with one '/' between them.
repository_valid :: proc(repository: string) -> bool {
	slash := strings.index_byte(repository, '/')
	if slash <= 0 || slash == len(repository) - 1 {
		return false
	}
	owner, name := repository[:slash], repository[slash + 1:]
	for part in ([2]string{owner, name}) {
		if part == "." || part == ".." {
			return false
		}
		for character in transmute([]u8)part {
			if !(character >= 'a' && character <= 'z' || character >= 'A' && character <= 'Z' || character >= '0' && character <= '9' || character == '.' || character == '-' || character == '_') {
				return false
			}
		}
	}
	return true
}

commit_valid :: proc(commit: string) -> bool {
	if len(commit) != COMMIT_HEXADECIMAL_LENGTH {
		return false
	}
	for character in transmute([]u8)commit {
		if !(character >= '0' && character <= '9' || character >= 'a' && character <= 'f') {
			return false
		}
	}
	return true
}

nix_archive_hash_valid :: proc(text: string) -> bool {
	if len(text) != len(NIX_ARCHIVE_HASH_PREFIX) + NIX_ARCHIVE_HASH_BASE64_LENGTH || !strings.has_prefix(text, NIX_ARCHIVE_HASH_PREFIX) {
		return false
	}
	digits := text[len(NIX_ARCHIVE_HASH_PREFIX):]
	// 32 bytes take 43 characters of base64 and one '=' of padding.
	if digits[len(digits) - 1] != '=' {
		return false
	}
	for character in transmute([]u8)digits[:len(digits) - 1] {
		if !(character >= 'a' && character <= 'z' || character >= 'A' && character <= 'Z' || character >= '0' && character <= '9' || character == '+' || character == '/') {
			return false
		}
	}
	return true
}

// version_pattern_valid keeps a pattern with {version} once and no other
// brace, around text that a name of a tag of git holds.
version_pattern_valid :: proc(pattern: string) -> bool {
	place := strings.index(pattern, VERSION_PLACEHOLDER)
	if place < 0 {
		return false
	}
	rest := pattern[place + len(VERSION_PLACEHOLDER):]
	around := strings.concatenate({pattern[:place], rest}, context.temp_allocator)
	return strings.index_any(around, "{}") < 0 && literal_text_valid(around) && strings.index_any(around, " ~^:?*[") < 0
}

// source_kind_of_text is the one border from the field kind of a source
// record to its kind.
source_kind_of_text :: proc(text: string) -> (kind: Source_Kind, ok: bool) {
	switch text {
	case "github":
		return .GitHub, true
	}
	return {}, false
}

// declared_inputs_read evaluates project.lex with the host catalog and
// gives its inputs, sorted by name.
declared_inputs_read :: proc(project_text: string) -> (inputs: []Declared_Input, problem: Pins_Problem) {
	bindings := [1]lex_evaluator.Declaration_Binding{{name = "catalog", kind = .Lex_Source, source = HOST_CATALOG_SOURCE}}
	value: Lex_Value
	value, problem = evaluate(PROJECT_FILE, project_text, "inputs", bindings[:])
	if problem.refusal != .None {
		return nil, problem
	}
	if value.kind != .Record {
		return nil, {refusal = .Not_A_Record, subject = PROJECT_FILE}
	}
	result := make([]Declared_Input, len(value.fields), context.temp_allocator)
	for field, index in value.fields {
		result[index], problem = declared_input_of(field)
		if problem.refusal != .None {
			return nil, problem
		}
	}
	return result, {}
}

@(private = "file")
declared_input_of :: proc(field: Lex_Field) -> (input: Declared_Input, problem: Pins_Problem) {
	name := field.name
	if !input_name_valid(name) {
		return {}, {refusal = .Name_Not_Valid, subject = name}
	}
	if field.value.kind != .Record {
		return {}, {refusal = .Source_Not_A_Record, subject = name}
	}
	texts: map[string]string
	texts.allocator = context.temp_allocator
	for source_field in field.value.fields {
		switch source_field.value.kind {
		case .Text:
			texts[source_field.name] = source_field.value.text
		case .Member, .Hash, .Record, .Other:
		}
	}
	source_kind, kind_ok := source_kind_of_text(texts["kind"])
	if !kind_ok {
		return {}, {refusal = .Source_Kind_Unknown, subject = name, detail = texts["kind"]}
	}
	input = {name = name, source_kind = source_kind}
	switch source_kind {
	case .GitHub:
		input.repository = texts["repository"]
		if !repository_valid(input.repository) {
			return {}, {refusal = .Repository_Not_Valid, subject = name, detail = input.repository}
		}
		input.address = strings.concatenate({GITHUB_ADDRESS_PREFIX, input.repository}, context.temp_allocator)
	}
	REFERENCE_ARGUMENTS :: [Reference_Kind]string {
		.Branch     = "branch",
		.Tag        = "tag",
		.Commit     = "commit",
		.Newest_Tag = "newest_tag",
	}
	found := 0
	for argument, kind in REFERENCE_ARGUMENTS {
		text := texts[argument]
		if text == "" {
			continue
		}
		found += 1
		input.reference_kind, input.reference = kind, text
	}
	if found == 0 {
		return {}, {refusal = .Reference_Missing, subject = name}
	}
	if found > 1 {
		return {}, {refusal = .Reference_Twice, subject = name}
	}
	switch input.reference_kind {
	case .Commit:
		if !commit_valid(input.reference) {
			return {}, {refusal = .Commit_Not_Valid, subject = name, detail = input.reference}
		}
	case .Newest_Tag:
		if !version_pattern_valid(input.reference) {
			return {}, {refusal = .Version_Pattern_Not_Valid, subject = name, detail = input.reference}
		}
	case .Branch, .Tag:
		if !literal_text_valid(input.reference) {
			return {}, {refusal = .Reference_Not_Found, subject = name, detail = fmt.tprintf("the reference %q holds a character that no name of git holds", input.reference)}
		}
	}
	return input, {}
}

// pins_read evaluates pins.lex with no binding and gives its pins, sorted
// by name: the canonical output of a record is in the byte order of its
// field names.
pins_read :: proc(pins_text: string) -> (pins: []Pin, problem: Pins_Problem) {
	value: Lex_Value
	value, problem = evaluate(PINS_FILE, pins_text, "", nil)
	if problem.refusal != .None {
		return nil, problem
	}
	if value.kind != .Record {
		return nil, {refusal = .Not_A_Record, subject = PINS_FILE}
	}
	result := make([]Pin, len(value.fields), context.temp_allocator)
	for field, index in value.fields {
		result[index], problem = pin_of(field)
		if problem.refusal != .None {
			return nil, problem
		}
	}
	return result, {}
}

@(private = "file")
Pin_Field :: enum u8 {
	Address          = 1,
	Commit           = 2,
	Nix_Archive_Hash = 3,
	Tree             = 4,
}

@(private = "file")
PIN_FIELD_NAMES :: [Pin_Field]string {
	.Address          = "address",
	.Commit           = "commit",
	.Nix_Archive_Hash = "nix_archive_hash",
	.Tree             = "tree",
}

@(private = "file")
pin_of :: proc(field: Lex_Field) -> (pin: Pin, problem: Pins_Problem) {
	name := field.name
	if !input_name_valid(name) {
		return {}, {refusal = .Name_Not_Valid, subject = name}
	}
	if field.value.kind != .Record {
		return {}, {refusal = .Pin_Not_A_Record, subject = name}
	}
	pin.name = name
	seen: bit_set[Pin_Field]
	for pin_field in field.value.fields {
		member: Pin_Field
		known := false
		for field_name, candidate in PIN_FIELD_NAMES {
			if field_name == pin_field.name {
				member, known = candidate, true
			}
		}
		if !known {
			return {}, {refusal = .Field_Unknown, subject = name, detail = pin_field.name}
		}
		seen += {member}
		wanted: Lex_Value_Kind = member == .Tree ? .Hash : .Text
		if pin_field.value.kind != wanted {
			return {}, {refusal = .Field_Wrong_Kind, subject = name, detail = pin_field.name}
		}
		text := pin_field.value.text
		if wanted == .Text && !literal_text_valid(text) {
			return {}, {refusal = .Text_Not_Literal, subject = name, detail = pin_field.name}
		}
		switch member {
		case .Address:
			repository := strings.trim_prefix(text, GITHUB_ADDRESS_PREFIX)
			if !strings.has_prefix(text, GITHUB_ADDRESS_PREFIX) || !repository_valid(repository) {
				return {}, {refusal = .Address_Not_Valid, subject = name, detail = text}
			}
			pin.address = text
		case .Commit:
			if !commit_valid(text) {
				return {}, {refusal = .Commit_Not_Valid, subject = name, detail = text}
			}
			pin.commit = text
		case .Nix_Archive_Hash:
			if !nix_archive_hash_valid(text) {
				return {}, {refusal = .Nix_Archive_Hash_Not_Valid, subject = name, detail = text}
			}
			pin.nix_archive_hash = text
		case .Tree:
			pin.tree = pin_field.value.hash
		}
	}
	for field_name, member in PIN_FIELD_NAMES {
		if member not_in seen {
			return {}, {refusal = .Field_Missing, subject = name, detail = field_name}
		}
	}
	return pin, {}
}

// pins_canonical_text writes the one canonical form of a lock: the pins
// in the byte order of their names, one field for each line in the byte
// order of the field names. The pins must be valid: the writer adds no
// escape.
pins_canonical_text :: proc(pins: []Pin, allocator := context.allocator) -> string {
	sorted := slice.clone(pins, context.temp_allocator)
	slice.sort_by(sorted, proc(left, right: Pin) -> bool {return left.name < right.name})
	builder := strings.builder_make(allocator)
	strings.write_string(&builder, "{\n")
	for pin in sorted {
		fmt.sbprintf(&builder, "  %s = {{\n", pin.name)
		fmt.sbprintf(&builder, "    address = \"%s\",\n", pin.address)
		fmt.sbprintf(&builder, "    commit = \"%s\",\n", pin.commit)
		fmt.sbprintf(&builder, "    nix_archive_hash = \"%s\",\n", pin.nix_archive_hash)
		strings.write_string(&builder, "    tree = blake3:")
		for value in pin.tree {
			fmt.sbprintf(&builder, "%02x", value)
		}
		strings.write_string(&builder, ",\n  },\n")
	}
	strings.write_string(&builder, "}\n")
	return strings.to_string(builder)
}

// pins_check reads both files and refuses the first fault: a declaration
// that does not evaluate, a lock that does not evaluate or is not
// canonical, a pin with no input, an input with no pin, a pin whose
// address or fixed commit is not the declared one.
pins_check :: proc(project_text, pins_text: string) -> (inputs: []Declared_Input, pins: []Pin, problem: Pins_Problem) {
	inputs, problem = declared_inputs_read(project_text)
	if problem.refusal != .None {
		return nil, nil, problem
	}
	pins, problem = pins_read(pins_text)
	if problem.refusal != .None {
		return nil, nil, problem
	}
	if pins_canonical_text(pins, context.temp_allocator) != pins_text {
		return nil, nil, {refusal = .Not_Canonical, subject = PINS_FILE}
	}
	for pin in pins {
		input, declared := input_named(inputs, pin.name)
		if !declared {
			return nil, nil, {refusal = .Pin_Not_Declared, subject = pin.name}
		}
		if pin.address != input.address {
			return nil, nil, {refusal = .Address_Not_Declared, subject = pin.name, detail = pin.address}
		}
		if input.reference_kind == .Commit && pin.commit != input.reference {
			return nil, nil, {refusal = .Commit_Not_Declared, subject = pin.name, detail = input.reference}
		}
	}
	for input in inputs {
		if _, pinned := pin_named(pins, input.name); !pinned {
			return nil, nil, {refusal = .Input_Not_Pinned, subject = input.name}
		}
	}
	return inputs, pins, {}
}

input_named :: proc(inputs: []Declared_Input, name: string) -> (input: Declared_Input, found: bool) {
	for candidate in inputs {
		if candidate.name == name {
			return candidate, true
		}
	}
	return {}, false
}

pin_named :: proc(pins: []Pin, name: string) -> (pin: Pin, found: bool) {
	for candidate in pins {
		if candidate.name == name {
			return candidate, true
		}
	}
	return {}, false
}
