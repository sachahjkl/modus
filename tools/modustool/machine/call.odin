package machine

// The start of a failed line of the console, as the log of a machine has it.
CONSOLE_FAILURE_LINE_START :: "[console] error: "

// ends_with_a_bare_number says if a text ends with " (<integer>)": the
// result of a failed export, shown with no word. The error record holds
// the facts, and a reader cannot act on the number (docs/WRITING.md).
ends_with_a_bare_number :: proc(text: string) -> bool {
	if len(text) < 4 || text[len(text) - 1] != ')' {
		return false
	}
	open := len(text) - 2
	for open >= 0 && text[open] >= '0' && text[open] <= '9' {
		open -= 1
	}
	digits := len(text) - 2 - open
	if digits == 0 {
		return false
	}
	if open >= 0 && text[open] == '-' {
		open -= 1
	}
	return open >= 1 && text[open] == '(' && text[open - 1] == ' '
}

import "modus:contract/blake3"
import "modus:contract/call_outcome"
import "modus:contract/errors"
import "modus:contract/format_header"
import "modus:contract/isolated"
import module "modus:contract/module"
import "modus:contract/remote"
import "modus:contract/wide_grants"
import "core:encoding/hex"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:time"
import "modus:sentence"
import "modustool:foundation"
import "modustool:build"
import "modustool:checks"

// The call from the host (docs/MODULE_CONTRACT.md, section 4, "A call from
// the host"): `modustool call "monitor.processes()"` calls an export of a
// service in the machine, and prints its typed result.
//
// The tool reads the description of the export in the module file of the
// service (build/modules/<service>.module), checks each argument against
// it, and writes the argument record with isolated.encode, as a caller
// process does. It gives the call request to the peer on a Unix socket
// that only its user reaches (Call_Socket_Request, peer_remote.odin,
// call_socket_linux.odin); the QUIC
// client of the peer carries it on one stream of its connection to the
// remote service in the machine, and gives the call answer back.
//
// `modustool run` starts the peer with the socket CALL_SOCKET_RUN_NAME,
// and `modustool call` finds it by the same rule; it names the public key
// of `remote` that the developer reads in its window. The machine test gives
// the peer a socket of its own and the key on the log (step Remote_Key),
// and the step Call uses the same code.

// On the clock of the host: it only ends a call that hangs. The peer ends a
// call at PEER_REMOTE_CALL_LIMIT.
CALL_TIME_LIMIT :: PEER_REMOTE_CALL_LIMIT + 10 * time.Second
CALL_ERROR_DETAILS :: 16 // The places of the table of error details that the tool gives to an export.

// What a call gave, for the machine test.
Call_Result_Kind :: enum {
	Result, // The export ran and gave its result.
	Failed, // The export ran and gave an error record.
	Refused, // The remote service or the service refused the call.
	Reset, // The remote service reset the stream of the call (remote.Stream_Error).
	No_Answer, // No complete answer came.
	Wrong, // The text of the call, or its arguments, do not agree with the description.
}

Call_Result :: struct {
	outcome:           Call_Result_Kind,
	lines:             [dynamic]string, // What the tool prints, one line each.
	rows:              int, // A Table: its count of rows.
	value:             i64,
	text:              string, // A Text: its bytes, whole, for one test step; the lines hold them too.
	answer_bytes:      int, // The bytes of the answer on its stream: its header and its result.
	datagrams:         int, // The datagrams of `remote` that the peer received during the call.
	new_connection:    bool, // The call made a new QUIC connection.
	error:             errors.Error_Record, // Failed or Refused: the error record of the answer.
	transport_outcome: Remote_Call_Outcome, // When the call did not get an answer.
}

// A call that the tool can send again and again: the measures.
Prepared_Call :: struct {
	service:  string,
	export:   string,
	file:     []u8,
	function: module.Function,
	index:    u32,
	request:  remote.Request,
	bytes:    []u8, // The bytes of the call region, from offset 0.
}

Call_Client :: struct {
	socket: string, // The path of the socket of the calls of the peer.
	key:    [32]u8, // The public key of `remote` that the call names; all zero: the key that the peer pinned.
	wrong_hash: bool, // The next call request names another hash of the module: the test of the refusal.
	last_hash:  [32]u8, // The hash that the last call request named.
	modules:    [dynamic]Read_Module, // The module files that the client read, with their hashes: a call reads and hashes a file one time.
	region: []u8,
	result: []u8,
	request: []u8, // The bytes of a whole request.
	received: []u8, // A Call_Socket_Result and the bytes of a whole answer.
}

call_client_open :: proc(client: ^Call_Client, socket: string, key: [32]u8 = {}) -> bool {
	client.socket = socket
	client.key = key
	client.region = make([]u8, remote.REGION_SIZE)
	client.result = make([]u8, remote.REGION_SIZE)
	client.request = make([]u8, remote.REQUEST_LIMIT)
	client.received = make([]u8, size_of(Call_Socket_Result) + remote.ANSWER_LIMIT + 1)
	return true
}

call_client_close :: proc(client: ^Call_Client) {
	delete(client.request)
	delete(client.received)
	delete(client.region)
	delete(client.result)
	for item in client.modules {
		delete(item.file)
		delete(item.service)
	}
	delete(client.modules)
}

Read_Module :: struct {
	service: string,
	file:    []u8,
	hash:    [32]u8,
}

// module_read gives the module file of a service and its hash. The client
// reads each file one time.
module_read :: proc(client: ^Call_Client, service: string) -> (file: []u8, hash: [32]u8, problem: string) {
	for &item in client.modules {
		if item.service == service {
			return item.file, item.hash, ""
		}
	}
	path := foundation.module_path(service)
	bytes, err := os.read_entire_file(path, context.allocator)
	if err != nil {
		return nil, {}, fmt.tprintf("no module %s in %s: build it, or name a service of the build (%v)", service, path, err)
	}
	if module.validate(bytes) != .None {
		delete(bytes)
		return nil, {}, fmt.tprintf("%s is not a valid module", path)
	}
	item := Read_Module{service = strings.clone(service), file = bytes, hash = blake3.hash(bytes)}
	append(&client.modules, item)
	return item.file, item.hash, ""
}

// Parsed argument of the text of a call.
Call_Argument :: struct {
	is_text:   bool,
	integer:   i64,
	text:      string,
	is_table:  bool,
	rows:      [][]Call_Argument, // A table: the values of the fields of each row, in order.
	name:      string, // A named argument: the name of its parameter. "": by its place.
	is_member: bool, // A member of an enum, ".french": its name is in text.
}

// call_parse reads "service.export(argument, ...)": an argument is an
// integer (decimal, or hexadecimal after 0x), a text in double quotes,
// with \" \\ and \n, a member of an enum after a dot, .french, or a table:
// rows in square brackets, each row the values of its fields in
// parentheses, [(1, "a"), (2, "b")]. An argument can name its parameter,
// `keyboard_layout = .french`; the arguments with no name come first.
call_parse :: proc(call_text: string) -> (service, export: string, arguments: [dynamic]Call_Argument, problem: string) {
	text := strings.trim_space(call_text)
	open := strings.index_byte(text, '(')
	dot := strings.index_byte(text, '.')
	if dot <= 0 || open < dot + 2 || !strings.has_suffix(text, ")") {
		return "", "", nil, "a call is service.export(arguments), for example monitor.processes()"
	}
	service, export = text[:dot], text[dot + 1:open]
	rest := strings.trim_space(text[open + 1:len(text) - 1])
	arguments, rest, problem = values_parse(rest, true)
	if problem == "" && len(rest) != 0 {
		problem = fmt.tprintf("%q is not an argument", rest)
	}
	return
}

// values_parse reads values separated by commas, up to the end of the text
// or to a closing parenthesis or square bracket. A table is allowed at the
// top level only: a row holds integers and texts.
@(private = "file")
values_parse :: proc(text: string, tables: bool) -> (values: [dynamic]Call_Argument, rest: string, problem: string) {
	values = make([dynamic]Call_Argument, context.temp_allocator)
	rest = strings.trim_space(text)
	name_end :: proc(text: string, start: int) -> int {
		end := start
		for end < len(text) && (text[end] >= 'a' && text[end] <= 'z' || text[end] >= 'A' && text[end] <= 'Z' || text[end] >= '0' && text[end] <= '9' || text[end] == '_') {
			end += 1
		}
		return end
	}
	named_seen := false
	for len(rest) > 0 && rest[0] != ')' && rest[0] != ']' {
		argument: Call_Argument
		// `name = value` names its parameter; a row of a table names none.
		if end := name_end(rest, 0); tables && end > 0 && rest[0] > '9' {
			after := strings.trim_left_space(rest[end:])
			if len(after) > 0 && after[0] == '=' && (len(after) == 1 || after[1] != '=') {
				argument.name = rest[:end]
				for value in values {
					if value.name == argument.name {
						return values, rest, fmt.tprintf("the parameter %s is named twice", argument.name)
					}
				}
				named_seen = true
				rest = strings.trim_space(after[1:])
			}
		}
		if named_seen && argument.name == "" {
			return values, rest, "an argument with no name comes after a named one: the arguments with no name come first"
		}
		switch {
		case len(rest) > 1 && rest[0] == '.':
			end := name_end(rest, 1)
			if end == 1 {
				return values, rest, "a member of an enum is a name after the dot: .french"
			}
			argument.is_member, argument.text = true, rest[1:end]
			rest = rest[end:]
		case len(rest) == 0:
			return values, rest, "a value is missing after the name of a parameter"
		case rest[0] == '"':
			builder := strings.builder_make(context.temp_allocator)
			index := 1
			closed := false
			for index < len(rest) {
				character := rest[index]
				if character == '"' {
					closed = true
					index += 1
					break
				}
				if character == '\\' && index + 1 < len(rest) {
					index += 1
					switch rest[index] {
					case 'n':
						strings.write_byte(&builder, '\n')
					case:
						strings.write_byte(&builder, rest[index])
					}
				} else {
					strings.write_byte(&builder, character)
				}
				index += 1
			}
			if !closed {
				return values, rest, "a text has no closing double quote"
			}
			argument = {is_text = true, text = strings.to_string(builder), name = argument.name}
			rest = rest[index:]
		case rest[0] == '[':
			if !tables {
				return values, rest, "a row of a table holds integers and texts, not a table"
			}
			rows := make([dynamic][]Call_Argument, context.temp_allocator)
			rest = strings.trim_space(rest[1:])
			for len(rest) > 0 && rest[0] == '(' {
				row, after, row_problem := values_parse(rest[1:], false)
				if row_problem != "" {
					return values, rest, row_problem
				}
				if len(after) == 0 || after[0] != ')' {
					return values, rest, "a row of a table ends with a closing parenthesis"
				}
				append(&rows, row[:])
				rest = strings.trim_space(after[1:])
				if len(rest) > 0 && rest[0] == ',' {
					rest = strings.trim_space(rest[1:])
				}
			}
			if len(rest) == 0 || rest[0] != ']' {
				return values, rest, "a table is rows in parentheses between square brackets: [(1, 2), (3, 4)]"
			}
			argument = {is_table = true, rows = rows[:], name = argument.name}
			rest = rest[1:]
		case:
			end := 0
			for end < len(rest) && rest[end] != ',' && rest[end] != ')' && rest[end] != ']' {
				end += 1
			}
			word := strings.trim_space(rest[:end])
			value, ok := strconv.parse_i64(word)
			if !ok {
				return values, rest, fmt.tprintf("%q is not an integer, not a text in double quotes and not a table", word)
			}
			argument = {integer = value, name = argument.name}
			rest = rest[end:]
		}
		append(&values, argument)
		rest = strings.trim_space(rest)
		if len(rest) > 0 && rest[0] == ',' {
			rest = strings.trim_space(rest[1:])
			if len(rest) == 0 || rest[0] == ')' || rest[0] == ']' {
				return values, rest, "an argument is missing after the last comma"
			}
		} else if len(rest) > 0 && rest[0] != ')' && rest[0] != ']' {
			return values, rest, "two arguments need a comma between them"
		}
	}
	return
}

// table_bytes writes the rows of a table literal as records of a
// description: each row has one value for each field, in order.
@(private = "file")
table_bytes :: proc(file: []u8, detail: u32, rows: [][]Call_Argument) -> (bytes: []u8, problem: string) {
	described, ok := module.record_type(file, detail)
	if !ok {
		return nil, "the record of the table has no valid description"
	}
	bytes = make([]u8, len(rows) * int(described.size), context.temp_allocator)
	for row, number in rows {
		if len(row) != int(described.field_count) {
			return nil, fmt.tprintf("row %d has %d values; a record %s has %d fields", number + 1, len(row), module.string_at(file, described.name_offset, described.name_count), described.field_count)
		}
		record := bytes[number * int(described.size):][:described.size]
		for value, index in row {
			item, _ := module.field(file, described, u32(index))
			if value.is_member {
				return nil, fmt.tprintf("row %d: the field %s holds no member of an enum", number + 1, module.string_at(file, item.name_offset, item.name_count))
			}
			type, type_ok := module.field_type(item)
			if !type_ok {
				return nil, fmt.tprintf("row %d: the field %s has the byte %d of a type, which names no type", number + 1, module.string_at(file, item.name_offset, item.name_count), item.type)
			}
			switch type {
			case .Integer:
				if value.is_text || value.is_table {
					return nil, fmt.tprintf("row %d: the field %s is an Integer", number + 1, module.string_at(file, item.name_offset, item.name_count))
				}
				if !module.field_integer_fits(item, value.integer) {
					buffer := make([]u8, 32, context.temp_allocator)
					writer := sentence.Writer{buffer = buffer}
					sentence.write_field_type(&writer, file, item)
					return nil, fmt.tprintf("row %d: the field %s is %s, it does not hold %d", number + 1, module.string_at(file, item.name_offset, item.name_count), sentence.written(&writer), value.integer)
				}
				module.field_integer_set(record, item, value.integer)
			case .Text:
				if !value.is_text || len(value.text) > int(item.detail) {
					return nil, fmt.tprintf("row %d: the field %s is a Text of %d bytes at most", number + 1, module.string_at(file, item.name_offset, item.name_count), item.detail)
				}
				copy(record[item.offset:], value.text)
			case .None, .Record, .Handle, .Table, .Bytes, .Enum, .Enum_Set:
				// A handle of the host has no meaning in the machine, and
				// record_type refuses the other types in a record.
				return nil, fmt.tprintf("row %d: the field %s has no text form", number + 1, module.string_at(file, item.name_offset, item.name_count))
			}
		}
	}
	return bytes, ""
}

// enum_members_text gives the members of an enum as a line names them:
// ".united_states, .french".
enum_members_text :: proc(file: []u8, described: module.Enum_Type) -> string {
	names := make([dynamic]string, context.temp_allocator)
	for number in 0 ..< described.member_count {
		member, _ := module.enum_member(file, described, number)
		append(&names, fmt.tprintf(".%s", module.string_at(file, member.name_offset, member.name_count)))
	}
	return strings.join(names[:], ", ", context.temp_allocator)
}

parameter_type_name :: proc(file: []u8, function: module.Function, number: int) -> string {
	buffer := make([]u8, 128, context.temp_allocator)
	writer := sentence.Writer{buffer = buffer}
	sentence.write_parameter_type_word(&writer, file, function.parameters[number], function.parameter_details[number], function.parameter_directions[number])
	return sentence.written(&writer)
}

type_name :: proc(file: []u8, type: module.Type, detail: u32) -> string {
	buffer := make([]u8, 128, context.temp_allocator)
	writer := sentence.Writer{buffer = buffer}
	sentence.write_type(&writer, file, type, detail)
	return sentence.written(&writer)
}

// call_prepare reads the description of the export, checks the arguments
// against it, and writes the call request in the region of the client.
call_prepare :: proc(client: ^Call_Client, text: string) -> (call: Prepared_Call, problem: string) {
	service, export, arguments, parse_problem := call_parse(text)
	if parse_problem != "" {
		return {}, parse_problem
	}
	return call_prepare_values(client, service, export, arguments[:])
}

// call_prepare_values prepares a call whose arguments are values, not a
// text that call_parse reads: a Text value holds any byte, a quote too,
// which a text of the call cannot hold. The agent runner sends the words of
// a model so (tools/modustool/agent_runner).
call_prepare_values :: proc(client: ^Call_Client, service, export: string, arguments: []Call_Argument) -> (call: Prepared_Call, problem: string) {
	file, hash, read_problem := module_read(client, service)
	if read_problem != "" {
		return {}, read_problem
	}
	index := module.export_find(file, export)
	head, _ := module.header(file)
	function, described := module.function(file, index)
	if index == 0 || !described || index == head.entry_export {
		return {}, fmt.tprintf("the module %s has no export %s", service, export)
	}
	// The table of error details is the last parameter: the tool gives it,
	// the text of the call does not.
	details_index, has_details := module.error_details_parameter(file, function)
	written_parameters := has_details ? details_index : int(function.parameter_count)
	parameter_name :: proc(file: []u8, function: module.Function, number: int) -> string {
		return module.string_at(file, function.parameter_names[number], u32(function.parameter_name_counts[number]))
	}
	// Each argument at its parameter: by its place first, then by its name.
	// A parameter that the call does not give is refused, but an optional
	// one, which gets the Presence word Absent and the value 0.
	by_parameter := make([]Call_Argument, written_parameters, context.temp_allocator)
	given := make([]bool, written_parameters, context.temp_allocator)
	for argument, number in arguments {
		place := number
		if argument.name != "" {
			place = -1
			for index in 0 ..< written_parameters {
				if parameter_name(file, function, index) == argument.name {
					place = index
				}
			}
			if place < 0 {
				return {}, fmt.tprintf("%s.%s has no parameter %s", service, export, argument.name)
			}
			if given[place] {
				return {}, fmt.tprintf("%s.%s: the parameter %s is given twice", service, export, argument.name)
			}
		} else if number >= written_parameters {
			return {}, fmt.tprintf("%s.%s has %d parameters; the call gives %d", service, export, written_parameters, len(arguments))
		}
		by_parameter[place], given[place] = argument, true
	}
	for number in 0 ..< written_parameters {
		if !given[number] && !module.parameter_optional(function, number) {
			return {}, fmt.tprintf("%s.%s has %d parameters; the call gives %d, with no %s", service, export, written_parameters, len(arguments), parameter_name(file, function, number))
		}
	}
	encoded := make([]isolated.Argument, function.parameter_count, context.temp_allocator)
	if has_details {
		encoded[details_index].table = {records = make([]u8, CALL_ERROR_DETAILS * size_of(errors.Error_Record), context.temp_allocator), count = 0}
	}
	for argument, number in by_parameter {
		name := parameter_name(file, function, number)
		type, type_ok := module.function_parameter_type(function, number)
		if !type_ok {
			return {}, fmt.tprintf("the parameter %s of %s.%s has the byte %d of a type, which names no type", name, service, export, function.parameters[number])
		}
		if argument.is_member && type != .Enum && type != .Enum_Set {
			return {}, fmt.tprintf("the parameter %s of %s.%s is %s, the argument is a member of an enum", name, service, export, parameter_type_name(file, function, number))
		}
		// An optional parameter: Absent when the call leaves it out, as the
		// console gives it; Given before its value otherwise.
		if module.parameter_optional(function, number) {
			if !given[number] {
				encoded[number] = {presence = .Absent}
				continue
			}
			encoded[number].presence = .Given
		}
		switch type {
		case .Enum:
			enum_index, _ := module.enum_detail_of(function.parameter_details[number])
			described, problem := module.enum_type(file, enum_index)
			if problem != .None {
				return {}, fmt.tprintf("the parameter %s of %s.%s names an enum that the module file does not describe: %v", name, service, export, problem)
			}
			if !argument.is_member {
				return {}, fmt.tprintf("the parameter %s of %s.%s is the enum %s: give one of its members, %s", name, service, export, module.enum_name(file, described), enum_members_text(file, described))
			}
			value, found := module.enum_value_of_name(file, described, argument.text)
			if !found {
				return {}, fmt.tprintf("the parameter %s of %s.%s is the enum %s, which has no member %s: its members are %s", name, service, export, module.enum_name(file, described), argument.text, enum_members_text(file, described))
			}
			encoded[number].integer = u64(value)
		case .Enum_Set:
			// One member is a set of one: the host gives no "|".
			enum_index, _ := module.enum_detail_of(function.parameter_details[number])
			described, problem := module.enum_type(file, enum_index)
			if problem != .None {
				return {}, fmt.tprintf("the parameter %s of %s.%s names an enum that the module file does not describe: %v", name, service, export, problem)
			}
			if !argument.is_member {
				return {}, fmt.tprintf("the parameter %s of %s.%s is a flag set of %s: give one of its members, %s", name, service, export, module.enum_name(file, described), enum_members_text(file, described))
			}
			value, found := module.enum_value_of_name(file, described, argument.text)
			if !found {
				return {}, fmt.tprintf("the parameter %s of %s.%s is a flag set of %s, which has no member %s: its members are %s", name, service, export, module.enum_name(file, described), argument.text, enum_members_text(file, described))
			}
			if value < 0 || value > module.ENUM_SET_MEMBER_VALUE_MOST {
				return {}, fmt.tprintf("the parameter %s of %s.%s is a flag set of %s, whose member %s has the value %d: no bit of a word holds it", name, service, export, module.enum_name(file, described), argument.text, value)
			}
			encoded[number].integer = u64(1) << u64(value)
		case .Integer:
			if argument.is_text {
				return {}, fmt.tprintf("the parameter %s of %s.%s is an Integer, the argument is a Text", name, service, export)
			}
			encoded[number].integer = u64(argument.integer)
		case .Text:
			if !argument.is_text {
				return {}, fmt.tprintf("the parameter %s of %s.%s is a Text, the argument is an Integer", name, service, export)
			}
			encoded[number].text = transmute([]u8)argument.text
		case .Table, .Bytes:
			// The answer of the remote service has one result place: the
			// rows of a Change or Append table would not come back.
			if direction, direction_ok := module.direction_of_word(function.parameter_directions[number]); !direction_ok || direction != .Read {
				return {}, fmt.tprintf("the parameter %s of %s.%s is %s: a call from the host gives tables to read only, its rows would not come back", name, service, export, parameter_type_name(file, function, number))
			}
			if type == .Bytes {
				if !argument.is_text {
					return {}, fmt.tprintf("the parameter %s of %s.%s is Bytes(Read): give a text", name, service, export)
				}
				encoded[number].table = {records = transmute([]u8)argument.text, count = u64(len(argument.text))}
				break
			}
			if !argument.is_table {
				return {}, fmt.tprintf("the parameter %s of %s.%s is %s: give rows, [(1, 2), (3, 4)]", name, service, export, parameter_type_name(file, function, number))
			}
			bytes, table_problem := table_bytes(file, function.parameter_details[number], argument.rows)
			if table_problem != "" {
				return {}, fmt.tprintf("the parameter %s of %s.%s: %s", name, service, export, table_problem)
			}
			encoded[number].table = {records = bytes, count = u64(len(argument.rows))}
		case .None, .Record, .Handle:
			// A handle of the host has no meaning in the machine, a Record
			// argument has no text form yet, and isolated.record_size
			// refuses a parameter of the type None.
			return {}, fmt.tprintf("the parameter %s of %s.%s is a %s: a call from the host gives Integers, Texts and tables to read only", name, service, export, type_name(file, type, function.parameter_details[number]))
		}
		if (type == .Integer || type == .Text) && argument.is_table {
			return {}, fmt.tprintf("the parameter %s of %s.%s is %s, the argument is a table", name, service, export, type_name(file, type, function.parameter_details[number]))
		}
	}
	slice.zero(client.region)
	_, size, result, ok := isolated.encode(file, function, encoded, client.region)
	if !ok {
		return {}, fmt.tprintf("the arguments of %s.%s do not fit in a call region", service, export)
	}
	// The bytes that the call region needs: the argument record, its Texts
	// and Records, the place of a Record result and of the error record. The
	// buffer of a Text or a Table result is the rest of the region.
	end := u64(size)
	field := u64(0)
	details_end := u64(0)
	for word, number in function.parameters[:function.parameter_count] {
		// The Presence word of an optional parameter comes before its field.
		if module.parameter_optional(function, number) {
			field += 8
		}
		if has_details && number == details_index {
			details_end = field + isolated.field_size(word)
		}
		// encode refused each byte that names no type.
		type, type_ok := module.type_of_word(word)
		if !type_ok {
			return {}, fmt.tprintf("the parameter %d of %s.%s has the byte %d of a type, which names no type", number + 1, service, export, word)
		}
		switch type {
		case .None, .Integer, .Handle, .Enum, .Enum_Set:
			// The field of the argument record holds the whole value: it
			// names no bytes of the region.
		case .Text:
			slice_record := (^isolated.Slice)(&client.region[field])^
			end = max(end, slice_record.start + slice_record.count)
		case .Record:
			start := (^u64)(&client.region[field])^
			described, _ := module.record_type(file, function.parameter_details[number])
			end = max(end, start + u64(described.size))
		case .Table, .Bytes:
			table := (^isolated.Table_Field)(&client.region[field])^
			record_bytes, _, _ := isolated.table_record(file, word, function.parameter_details[number])
			end = max(end, table.start + table.count * record_bytes)
		}
		field += isolated.field_size(word)
	}
	unit: u32
	result_type, result_type_ok := module.function_result_type(function)
	if !result_type_ok {
		return {}, fmt.tprintf("the result of %s.%s has the byte %d of a type, which names no type", service, export, function.result)
	}
	switch result_type {
	case .None, .Integer, .Enum, .Enum_Set:
		// No buffer: the result is in the answer.
	case .Handle, .Bytes:
		// isolated.record_size refuses these results, and encode before.
	case .Record:
		end = max(end, result.start + result.count)
	case .Text:
		unit = 1
		result.count = u64(remote.REGION_SIZE) - result.start
	case .Table:
		described, _ := module.record_type(file, function.result_detail)
		unit = described.size
		result.count *= u64(described.size)
	}
	if end > remote.REGION_SIZE {
		return {}, fmt.tprintf("the arguments of %s.%s take %d bytes; one call request carries %d", service, export, end, remote.REGION_SIZE)
	}
	request := remote.Request {
		kind         = u32(remote.Request_Kind.Call),
		export       = index,
		record_size  = u32(size),
		result_start = u32(result.start),
		result_count = u32(result.count),
		result_unit  = unit,
		details_end  = u32(details_end),
	}
	if result_type == .Integer || result_type == .None || result_type == .Enum || result_type == .Enum_Set {
		request.result_start, request.result_count = 0, 0
	}
	remote.name_set(&request.service, service)
	request.hash = hash
	return {service = service, export = export, file = file, function = function, index = index, request = request, bytes = client.region[:end]}, ""
}

// What the path of a call gave, besides the answer.
Call_Transport :: struct {
	outcome:        Remote_Call_Outcome,
	code:           u64, // A Reset: the remote.Stream_Error.
	reason:         string,
	answer_bytes:   int,
	datagrams:      int,
	new_connection: bool,
}

// call_send gives a call request to the peer, and gives the answer: its
// header and the bytes of the result. ok is false when no whole answer
// came: transport says why. A call is never sent again: a call that may
// have run is not run a second time.
call_send :: proc(client: ^Call_Client, call: ^Prepared_Call) -> (answer: remote.Answer, result: []u8, transport: Call_Transport, ok: bool) {
	header := call.request
	if client.wrong_hash {
		header.hash[0] ~= 0xFF
		client.wrong_hash = false
	}
	client.last_hash = header.hash
	bytes, written := remote.request_write(client.request, header, call.bytes)
	if !written {
		return {}, nil, {outcome = .Request_Too_Large, reason = "the request does not fit in a call region"}, false
	}
	return stream_send(client, bytes)
}

// wide_grant_ask_send gives the ask of a wide grant to the peer: a stream
// of the kind Wide_Grant_Ask, which names no key, since `remote` takes the
// key that the client proved in its handshake
// (src/md/features/wide_grants.md, "The ask of an agent"). The value of the
// answer is the number of the screen.
wide_grant_ask_send :: proc(client: ^Call_Client, authorities: wide_grants.Wide_Authorities, duration_ms: u64) -> (answer: remote.Answer, transport: Call_Transport, ok: bool) {
	bytes, written := wide_grants.wide_grant_ask_write(client.request, authorities, duration_ms)
	if !written {
		return {}, {outcome = .Lost, reason = "the ask does not fit in a request"}, false
	}
	answer, _, transport, ok = stream_send(client, bytes)
	return answer, transport, ok
}

// stream_send gives the bytes of one stream to the peer, and gives the
// answer: its header and the bytes of the result. ok is false when no whole
// answer came: transport says why.
@(private = "file")
stream_send :: proc(client: ^Call_Client, bytes: []u8) -> (answer: remote.Answer, result: []u8, transport: Call_Transport, ok: bool) {
	received, sent := socket_call(client, bytes)
	if !sent {
		return {}, nil, {outcome = .Peer_Absent, reason = fmt.tprintf("the peer of the tool does not answer at %s: does `modustool run` run?", client.socket)}, false
	}
	if len(received) < size_of(Call_Socket_Result) {
		return {}, nil, {outcome = .Lost, reason = "the peer ended the call with no outcome"}, false
	}
	outcome := (^Call_Socket_Result)(raw_data(received))^
	transport = {outcome = outcome.outcome, code = outcome.code, datagrams = int(outcome.datagrams), new_connection = outcome.new_connection != 0}
	reason_count := 0
	for reason_count < len(outcome.reason) && outcome.reason[reason_count] != 0 {
		reason_count += 1
	}
	transport.reason = strings.clone(string(outcome.reason[:reason_count]), context.temp_allocator)
	if outcome.outcome != .Answer {
		return {}, nil, transport, false
	}
	answer_part := received[size_of(Call_Socket_Result):]
	transport.answer_bytes = len(answer_part)
	checked, part, valid := remote.answer_check(answer_part)
	if !valid {
		transport.outcome, transport.reason = answer_refusal_cause(answer_part)
		return {}, nil, transport, false
	}
	copy(client.result, part)
	return checked, client.result[:len(part)], transport, true
}

// socket_call writes a call on a connection of the socket of the calls of
// the peer, and reads all that the peer writes back, up to its end.
@(private = "file")
socket_call :: proc(client: ^Call_Client, request: []u8) -> (received: []u8, ok: bool) {
	connection, connected := call_socket_connect(client.socket)
	if !connected {
		return nil, false
	}
	defer call_socket_close(connection)
	header := Call_Socket_Request{mark = CALL_SOCKET_MARK, request_length = u64(len(request)), key = client.key}
	header_bytes := transmute([size_of(Call_Socket_Request)]u8)header
	if !call_socket_send_all(connection, header_bytes[:]) || !call_socket_send_all(connection, request) {
		return nil, false
	}
	call_socket_end_sending(connection)
	count, _ := call_socket_receive_all(connection, client.received, CALL_TIME_LIMIT)
	return client.received[:count], true
}

// answer_refusal_cause names why answer_check refused an answer: a stream
// header of another format or of another build, with the sentence that
// names both values, or an answer that is not its header and the bytes that
// it names. The outcome words cross their own border, remote.answer_outcome.
answer_refusal_cause :: proc(bytes: []u8) -> (outcome: Remote_Call_Outcome, reason: string) {
	reading := remote.stream_header_read(bytes)
	switch reading.refusal {
	case .Accepted, .Truncated:
	case .Other_Magic, .Other_Version:
		text: [format_header.REFUSAL_TEXT_CAPACITY]u8
		return .Answer_Other_Format, strings.clone(format_header.refusal_text(reading, text[:]), context.temp_allocator)
	}
	return .Answer_Too_Large, "the answer is not a header and the bytes that it names"
}

// call_run makes one call and gives what the tool prints.
call_run :: proc(client: ^Call_Client, text: string) -> (outcome: Call_Result) {
	call, problem := call_prepare(client, text)
	return call_run_prepared(client, &call, problem)
}

// call_run_values runs a call whose arguments are values
// (call_prepare_values).
call_run_values :: proc(client: ^Call_Client, service, export: string, arguments: []Call_Argument) -> (outcome: Call_Result) {
	call, problem := call_prepare_values(client, service, export, arguments)
	return call_run_prepared(client, &call, problem)
}

// call_run_prepared sends a prepared call, or gives the problem of its
// preparation as the outcome Wrong.
call_run_prepared :: proc(client: ^Call_Client, prepared: ^Prepared_Call, problem: string) -> (outcome: Call_Result) {
	outcome.lines = make([dynamic]string, context.temp_allocator)
	call := prepared^
	if problem != "" {
		outcome.outcome = .Wrong
		append(&outcome.lines, fmt.tprintf("error: %s", problem))
		return outcome
	}
	answer, result, transport, answered := call_send(client, &call)
	outcome.datagrams = transport.datagrams
	outcome.answer_bytes = transport.answer_bytes
	outcome.new_connection = transport.new_connection
	if !answered {
		outcome.transport_outcome = transport.outcome
		#partial switch transport.outcome {
		case .Key_Refused, .No_Key, .Client_Refused:
			outcome.outcome = .No_Answer
			append(&outcome.lines, fmt.tprintf("error: %s", transport.reason))
		case .Reset:
			outcome.outcome = .Reset
			name := remote.stream_error_name(transport.code)
			if name == "" {
				name = fmt.tprintf("%d, a code that the contract does not name", transport.code)
			}
			append(&outcome.lines, fmt.tprintf("error: remote reset the stream of the call with the code %s", name))
		case:
			outcome.outcome = .No_Answer
			append(&outcome.lines, fmt.tprintf("error: no whole answer: %s", transport.reason))
		}
		return outcome
	}
	write_sentence :: proc(prefix: string, record: ^errors.Error_Record, operation, argument: string) -> string {
		buffer := make([]u8, 512, context.temp_allocator)
		writer := sentence.Writer{buffer = buffer}
		sentence.write_part(&writer, prefix)
		sentence.error_text(&writer, record, operation, argument)
		return sentence.written(&writer)
	}
	// The answer comes from the network: its two outcome words go through
	// their border. The record of a word that names no outcome says so.
	call_ended, record, request_refused := remote.answer_outcome(answer)
	if request_refused {
		outcome.outcome = .Refused
		outcome.error = answer.error
		field := ""
		if record.argument >= 1 && record.argument <= len(remote.REQUEST_FIELD_NAMES) {
			field = remote.REQUEST_FIELD_NAMES[record.argument - 1]
		}
		append(&outcome.lines, write_sentence("error: ", &record, "remote", field))
		append(&outcome.lines, fmt.tprintf("  outcome    %s", call_outcome.CALL_OUTCOME_NAMES[call_ended]))
		if record.argument == remote.FIELD_HASH {
			append(&outcome.lines, fmt.tprintf("error: the machine runs %s %s; the request named %s (%s is %s): start the machine of this build", call.service, hex_of(answer.hash[:8]), hex_of(client.last_hash[:8]), foundation.module_path(call.service), hex_of(call.request.hash[:8])))
		}
		return outcome
	}
	answer.error = record
	if call_ended != .Succeeded {
		outcome.outcome = .Failed
		outcome.error = answer.error
		buffer := make([]u8, 512, context.temp_allocator)
		writer := sentence.Writer{buffer = buffer}
		sentence.write_part(&writer, "error: ")
		sentence.export_error_text(&writer, call.file, call.index, call.service, &answer.error, call_ended)
		append(&outcome.lines, sentence.written(&writer))
		append(&outcome.lines, fmt.tprintf("  outcome    %s", call_outcome.CALL_OUTCOME_NAMES[call_ended]))
		append(&outcome.lines, fmt.tprintf("  effect     %s", call_outcome.EFFECT_GROUP_NAMES[call_outcome.effect_group_of(call_ended)]))
		if _, has_details := module.error_details_parameter(call.file, call.function); has_details {
			error_details_lines(&outcome.lines, &call, answer, result)
		}
		return outcome
	}
	outcome.value = answer.value
	outcome.outcome = .Result
	result_type, result_type_ok := module.function_result_type(call.function)
	if !result_type_ok {
		append(&outcome.lines, fmt.tprintf("the result has the byte %d of a type, which names no type", call.function.result))
		return outcome
	}
	switch result_type {
	case .Handle, .Bytes:
		// call_prepare refused the call before, as isolated.record_size does.
		append(&outcome.lines, fmt.tprintf("the result has the type %v, which no call gives", result_type))
	case .None:
		append(&outcome.lines, "done")
	case .Integer:
		append(&outcome.lines, fmt.tprintf("%d", answer.value))
	case .Enum:
		// The name of the member, as a line names it; a value that names no
		// member is its number, never the name of another member.
		described, problem := module.enum_type(call.file, call.function.result_detail)
		value := module.enum_value_of_register(described, answer.value)
		if name, named := module.enum_name_of_value(call.file, described, value); problem == .None && named {
			append(&outcome.lines, fmt.tprintf(".%s", name))
		} else {
			append(&outcome.lines, fmt.tprintf("%d", value))
		}
	case .Enum_Set:
		// The members joined by "|", in the order of their values; a bit
		// that names no member is its number.
		described, problem := module.enum_type(call.file, call.function.result_detail)
		parts := make([dynamic]string, context.temp_allocator)
		for bit in 0 ..= module.ENUM_SET_MEMBER_VALUE_MOST {
			if u64(answer.value) & (u64(1) << u64(bit)) == 0 {
				continue
			}
			if name, named := module.enum_name_of_value(call.file, described, i64(bit)); problem == .None && named {
				append(&parts, fmt.tprintf(".%s", name))
			} else {
				append(&parts, fmt.tprintf("%d", bit))
			}
		}
		append(&outcome.lines, strings.join(parts[:], " | ", context.temp_allocator))
	case .Text:
		outcome.text = strings.clone(string(result), context.temp_allocator)
		for line in strings.split_lines(string(result), context.temp_allocator) {
			append(&outcome.lines, line)
		}
		if answer.value > i64(call.request.result_count) {
			append(&outcome.lines, fmt.tprintf("(the text has %d bytes; %d fit in the call region)", answer.value, len(result)))
		}
	case .Record:
		described, _ := module.record_type(call.file, call.function.result_detail)
		append(&outcome.lines, checks.record_text(call.file, described, result))
	case .Table:
		described, _ := module.record_type(call.file, call.function.result_detail)
		outcome.rows = table_print(&outcome.lines, call.file, described, result, answer.value)
		source_lines_of_table(&outcome.lines, call.file, described, result)
	}
	return outcome
}

// error_details_lines writes one line for each error detail of a call that
// failed: the bytes of the answer. The answer comes from the network: the
// tool reads whole records only, and at most the count that the answer
// names; it says when the bytes do not agree with the count. The error
// record is the first detail: with one detail, its line says all of it.
error_details_lines :: proc(lines: ^[dynamic]string, call: ^Prepared_Call, answer: remote.Answer, bytes: []u8) {
	count := u64(answer.details)
	shown, sound := remote.details_shown(answer, u64(len(bytes)))
	if count >= 2 {
		for number in 0 ..< shown {
			detail := (^errors.Error_Record)(raw_data(bytes[number * size_of(errors.Error_Record):]))^
			buffer := make([]u8, 512, context.temp_allocator)
			writer := sentence.Writer{buffer = buffer}
			sentence.write_part(&writer, "error: ")
			sentence.export_error_detail_text(&writer, call.file, call.index, call.service, number + 1, count, &detail)
			append(lines, sentence.written(&writer))
		}
		buffer := make([]u8, 128, context.temp_allocator)
		writer := sentence.Writer{buffer = buffer}
		sentence.error_details_rest_text(&writer, shown, count)
		if rest := sentence.written(&writer); rest != "" {
			append(lines, fmt.tprintf("error: %s", rest))
		}
	}
	if !sound {
		append(lines, fmt.tprintf("error: the answer of remote has %d bytes of error details for a count of %d: the tool reads %d whole records, and no more", len(bytes), count, shown))
	}
}

// A table that a call gave: the rows, and the description of a row.
Call_Table :: struct {
	file:      []u8,
	described: module.Record,
	rows:      []u8, // A copy, in the temporary memory.
	size:      int, // The bytes of one row.
	total:     i64, // The count of the full table, as the export gave it.
}

// answer_succeeded says if the call of an answer of `remote` succeeded: its
// two outcome words, read through their border, give Succeeded.
answer_succeeded :: proc(answer: remote.Answer) -> bool {
	outcome, _, _ := remote.answer_outcome(answer)
	return outcome == .Succeeded
}

// table_call makes a call with a Table result, and gives its rows.
table_call :: proc(client: ^Call_Client, text: string) -> (table: Call_Table, ok: bool) {
	call, problem := call_prepare(client, text)
	if problem != "" || call.function.result != u8(module.Type.Table) {
		return {}, false
	}
	answer, result, _, answered := call_send(client, &call)
	if !answered || !answer_succeeded(answer) {
		return {}, false
	}
	table.described = module.record_type(call.file, call.function.result_detail) or_return
	table.file = call.file
	table.size = int(max(table.described.size, 1))
	table.rows = slice.clone(result[:len(result) / table.size * table.size], context.temp_allocator)
	table.total = answer.value
	return table, true
}

// table_value gives the field with a name of row `row`, as text: an
// Integer as decimal digits.
table_value :: proc(table: ^Call_Table, row: int, name: string) -> string {
	bytes := table.rows[row * table.size:][:table.size]
	for number in 0 ..< table.described.field_count {
		item, _ := module.field(table.file, table.described, number)
		if module.string_at(table.file, item.name_offset, item.name_count) == name {
			return build.field_value(bytes, item)
		}
	}
	return ""
}

// table_field_bytes gives the bytes of the field with a name of row `row`,
// as the row holds them. nil: no field has the name, or the field is past
// the row.
table_field_bytes :: proc(table: ^Call_Table, row: int, name: string) -> []u8 {
	bytes := table.rows[row * table.size:][:table.size]
	for number in 0 ..< table.described.field_count {
		item, _ := module.field(table.file, table.described, number)
		if module.string_at(table.file, item.name_offset, item.name_count) != name {
			continue
		}
		size := module.field_size(item)
		if u64(item.offset) + u64(size) > u64(len(bytes)) {
			return nil
		}
		return bytes[item.offset:][:size]
	}
	return nil
}

// hex_of gives bytes in hexadecimal.
hex_of :: proc(bytes: []u8) -> string {
	builder := strings.builder_make(context.temp_allocator)
	for byte in bytes {
		fmt.sbprintf(&builder, "%02x", byte)
	}
	return strings.to_string(builder)
}

// record_field calls an export with no arguments and a Record result, or
// a Table result, and gives one Integer field of the record (of the first
// row of the Table), by its name.
record_field :: proc(client: ^Call_Client, text: string, name: string) -> (value: i64, ok: bool) {
	values := record_fields(client, text, {name}) or_return
	return values[0], true
}

// record_fields gives several Integer fields, from one call.
record_fields :: proc(client: ^Call_Client, text: string, names: []string) -> (values: []i64, ok: bool) {
	call, problem := call_prepare(client, text)
	if problem != "" || (call.function.result != u8(module.Type.Record) && call.function.result != u8(module.Type.Table)) {
		return nil, false
	}
	answer, result, _, answered := call_send(client, &call)
	if !answered || !answer_succeeded(answer) || (call.function.result == u8(module.Type.Table) && answer.value < 1) {
		return nil, false
	}
	described := module.record_type(call.file, call.function.result_detail) or_return
	values = make([]i64, len(names), context.temp_allocator)
	found := 0
	for name, index in names {
		for number in 0 ..< described.field_count {
			item := module.field(call.file, described, number) or_return
			if module.string_at(call.file, item.name_offset, item.name_count) == name && item.type == u8(module.Type.Integer) && int(item.offset) + int(module.field_size(item)) <= len(result) {
				values[index] = module.field_integer(result, item)
				found += 1
			}
		}
	}
	return values, found == len(names)
}

// record_text_field calls an export with a Record or a Table result, and
// gives the Text field with this name of the first record, without its
// zero bytes.
record_text_field :: proc(client: ^Call_Client, text: string, name: string) -> (value: string, ok: bool) {
	call, problem := call_prepare(client, text)
	if problem != "" || (call.function.result != u8(module.Type.Record) && call.function.result != u8(module.Type.Table)) {
		return "", false
	}
	answer, result, _, answered := call_send(client, &call)
	if !answered || !answer_succeeded(answer) || (call.function.result == u8(module.Type.Table) && answer.value < 1) {
		return "", false
	}
	described := module.record_type(call.file, call.function.result_detail) or_return
	for number in 0 ..< described.field_count {
		item := module.field(call.file, described, number) or_return
		if module.string_at(call.file, item.name_offset, item.name_count) == name && item.type == u8(module.Type.Text) {
			return strings.clone(module.field_text(result, item), context.temp_allocator), true
		}
	}
	return "", false
}

// table_print writes a table: one line of the names of the fields, one line
// for each record, each column as wide as its widest value, and a count.
// It gives the count of rows that it printed.
table_print :: proc(lines: ^[dynamic]string, file: []u8, described: module.Record, bytes: []u8, count: i64) -> int {
	size := int(max(described.size, 1))
	rows := len(bytes) / size
	columns := int(described.field_count)
	cells := make([][]string, rows + 1, context.temp_allocator)
	widths := make([]int, columns, context.temp_allocator)
	numeric := make([]bool, columns, context.temp_allocator)
	for row in 0 ..= rows {
		cells[row] = make([]string, columns, context.temp_allocator)
		for column in 0 ..< columns {
			item, _ := module.field(file, described, u32(column))
			value := row == 0 ? module.string_at(file, item.name_offset, item.name_count) : build.field_value(bytes[(row - 1) * size:][:size], item)
			cells[row][column] = value
			widths[column] = max(widths[column], len(value))
			numeric[column] = item.type != u8(module.Type.Text)
		}
	}
	for row in cells {
		builder := strings.builder_make(context.temp_allocator)
		for value, column in row {
			if column > 0 {
				strings.write_string(&builder, "  ")
			}
			pad := widths[column] - len(value)
			if numeric[column] {
				for _ in 0 ..< pad {
					strings.write_byte(&builder, ' ')
				}
				strings.write_string(&builder, value)
			} else {
				strings.write_string(&builder, value)
				if column < columns - 1 {
					for _ in 0 ..< pad {
						strings.write_byte(&builder, ' ')
					}
				}
			}
		}
		append(lines, strings.to_string(builder))
	}
	name := module.string_at(file, described.name_offset, described.name_count)
	if i64(rows) < count {
		append(lines, fmt.tprintf("%d rows of %s; the table has %d, and %d fit in the call region", rows, name, count, rows))
	} else {
		append(lines, fmt.tprintf("%d rows of %s", rows, name))
	}
	return rows
}

// call_measure sends the same call again and again: the round trip of one
// call, then the calls in one second, one after the other.
call_measure :: proc(client: ^Call_Client, text: string, count: int) -> (least, middle: time.Duration, per_second: int, ok: bool) {
	call, problem := call_prepare(client, text)
	if problem != "" {
		return 0, 0, 0, false
	}
	times := make([]time.Duration, count, context.temp_allocator)
	for index in 0 ..< count {
		start := time.tick_now()
		_, _, _, answered := call_send(client, &call)
		if !answered {
			return 0, 0, 0, false
		}
		times[index] = time.tick_since(start)
	}
	slice.sort(times)
	start := time.tick_now()
	for time.tick_since(start) < time.Second {
		if _, _, _, answered := call_send(client, &call); !answered {
			return 0, 0, 0, false
		}
		per_second += 1
	}
	return times[0], times[count / 2], per_second, true
}

// run_call is the command `call`: a call to the machine that `modustool
// run` started. Its first argument is the public key of `remote`, as its
// window shows it: the QUIC client of the peer pins it.
run_call :: proc(args: []string) -> int {
	key_text := ""
	if len(args) == 2 {
		key_text = args[0]
	}
	key_bytes, key_ok := hex.decode(transmute([]u8)key_text, context.temp_allocator)
	if len(args) != 2 || !key_ok || len(key_bytes) != 32 {
		fmt.eprintln("modustool: call <the public key of remote, 64 hexadecimal digits, from its window> \"service.export(arguments)\", for example call 3f2a...9c \"monitor.processes()\"")
		return foundation.EXIT_USAGE
	}
	key: [32]u8
	copy(key[:], key_bytes)
	socket, problem := call_socket_path(CALL_SOCKET_RUN_NAME)
	if problem != "" {
		fmt.eprintfln("modustool: %s", problem)
		return foundation.EXIT_FAILURE
	}
	client: Call_Client
	if !call_client_open(&client, socket, key) {
		return foundation.EXIT_FAILURE
	}
	defer call_client_close(&client)
	result := call_run(&client, args[1])
	for line in result.lines {
		if result.outcome == .Result {
			fmt.println(line)
		} else {
			fmt.eprintln(line)
		}
	}
	return result.outcome == .Result ? 0 : foundation.EXIT_FAILURE
}
