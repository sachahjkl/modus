// The reference tables that the site generates from the code (docs/SITE.md,
// "The reference tables"): the kernel operations, the context, the errors,
// the grants, the fixed ranges, the commands of the console, and one page
// for each module. Each table is read from the file that defines the thing;
// no text of a table is typed here. Under each table, the page names the
// file that it was read from, at the commit of the build.
package site

import "modus:contract/value_kinds"
import "core:fmt"
import "core:strings"
import "modus:contract/enum_word"
import "modus:contract/fixed_addresses"
import module "modus:contract/module"
import op "modus:contract/operation"
import "modustool:foundation"
import "modustool:build"
import "modustool:checks"

SITE_OPERATION_FILE :: foundation.SOURCE_FOLDER_CONTRACT + "/operation/operation.odin"
SITE_CALL_OUTCOME_FILE :: foundation.SOURCE_FOLDER_CONTRACT + "/call_outcome/call_outcome.odin"
SITE_ERRORS_FILE :: foundation.SOURCE_FOLDER_CONTRACT + "/errors/errors.odin"
SITE_FIXED_ADDRESSES_FILE :: checks.FIXED_ADDRESSES_FOLDER + "/fixed_addresses.odin"
// The rule of the root service for the budget that a module asks for.
SITE_ROOT_BUDGETS_FILE :: foundation.SYSTEM_MODULE_SOURCES + "root/budgets.odin"
SITE_START_GRANT_FILE :: foundation.SOURCE_FOLDER_CONTRACT + "/start_grant/start_grant.odin"
// The reader of the module.lex of each module folder.
SITE_MODULES_FILE :: foundation.TOOL_SOURCE_FOLDER + "/foundation/module_description_reader.odin"
SITE_CONSOLE_COMMAND_FILES :: [?]string{foundation.SYSTEM_MODULE_SOURCES + "console/commands.odin", foundation.SYSTEM_MODULE_SOURCES + "console/debugger_commands.odin", foundation.SYSTEM_MODULE_SOURCES + "console/tables.odin", foundation.SYSTEM_MODULE_SOURCES + "console/facts.odin"}

// The folder of each page of a generated table: site_page_file gives its file.
SITE_OPERATIONS_FOLDER :: SITE_REFERENCE_FOLDER + "/operations"
SITE_CONTEXT_FOLDER :: SITE_REFERENCE_FOLDER + "/context"
SITE_ERRORS_FOLDER :: SITE_REFERENCE_FOLDER + "/errors"
SITE_GRANTS_FOLDER :: SITE_REFERENCE_FOLDER + "/grants"
SITE_FIXED_RANGES_FOLDER :: SITE_REFERENCE_FOLDER + "/fixed-ranges"
SITE_CONSOLE_FOLDER :: SITE_REFERENCE_FOLDER + "/console"
SITE_MODULES_FOLDER :: SITE_REFERENCE_FOLDER + "/modules"

// The constants of the context that are its sizes, not roles: the table of
// the roles leaves them out.
SITE_CONTEXT_SIZES :: [?]string{"CONTEXT_HANDLES", "CONTEXT_VALUES"}

// The description of a module, named before Site_Module: inside that
// struct, its field build hides the package build.
Site_Source_Description :: build.Source_Description

// One module of the module descriptions, with what its source says of it.
Site_Module :: struct {
	build:       foundation.Module_Description,
	kind:        string, // "entry" for a row marked entry, else "module".
	page:        string,
	description: Site_Source_Description,
}

// What the reference tables show, read once before any page is written:
// the guides link their code spans to the rows.
Site_Reference :: struct {
	operations:       []foundation.Operation_Comment_Parts,
	statuses:         []foundation.Enumeration_Member,
	context_roles:    []foundation.Source_Constant,
	grant_roles:      []foundation.Source_Constant,
	error_kinds:      []foundation.Enumeration_Member,
	error_units:      []foundation.Enumeration_Member,
	unit_names:       map[string]string,
	start_grants:     []foundation.Enumeration_Member, // Grant of src/library/modus/contract/start_grant: what a process receives at its start.
	root_grants:      []foundation.Enumeration_Member, // Root_Grant of src/library/modus/system: what the root service records and can revoke.
	root_grant_names: map[string]string,
	start_grant_sets:    []foundation.Start_Grant_Set_Row, // start_grant_sets of the root service: the whole start grant set of each process.
	fixed_ranges:     []foundation.Enumeration_Member,
	console_commands: []foundation.Console_Command_Entry,
	modules:          []Site_Module,
	// The comment above each declaration that a page shows, or "": the
	// text at the top of its page.
	operations_about:   string,
	statuses_about:     string,
	error_kinds_about:  string,
	error_units_about:  string,
	start_grants_about: string,
	root_grants_about:  string,
	fixed_ranges_about: string,
	// The comment above the record of a command of the console, and above
	// the procedure that adds the commands of tables: the introduction of
	// the page of the commands.
	console_about:        string,
	console_tables_about: string,
	// The comments above the two sizes of the context: what the context is,
	// and how its values are numbered.
	context_about:        string,
	context_values_about: string,
	// The comment of the package of the fixed ranges: why the addresses are
	// fixed, and the band that holds them.
	fixed_ranges_package_about: string,
}

// site_about_paragraph writes the comment above a declaration as a quote
// that names its file, or nothing when the file has none. Its pointers to
// documents are references (site_source_comment).
site_about_paragraph :: proc(site: ^Site, b: ^strings.Builder, from_page, about, file, declaration: string) {
	if about == "" {
		return
	}
	strings.write_string(b, "<blockquote class=\"source-comment\">\n")
	site_source_comment(site, b, from_page, about, .Paragraphs)
	strings.write_string(b, "</blockquote>\n<p class=\"source\">The comment above <code>")
	foundation.html_escape(b, declaration)
	strings.write_string(b, "</code> in <a href=\"")
	foundation.html_escape(b, site_repository_file(site, file))
	strings.write_string(b, "\"><code>")
	foundation.html_escape(b, file)
	strings.write_string(b, "</code></a>.</p>\n")
}

site_module_page :: proc(name: string) -> string {
	return site_page_file(strings.concatenate({SITE_MODULES_FOLDER, "/", name}, context.temp_allocator))
}

// site_line_address gives the address of one line of a file of the
// repository at the commit of the build.
site_line_address :: proc(site: ^Site, path: string, line: int) -> string {
	return fmt.tprintf("%s#L%d", site_repository_file(site, path), line)
}

// site_folder_address gives the address of a folder of the repository.
site_folder_address :: proc(site: ^Site, path: string) -> string {
	at := site.commit != "" ? site.commit : "master"
	return strings.concatenate({checks.REPOSITORY_ADDRESS, "/tree/", at, "/", path}, context.temp_allocator)
}

// site_reference_read reads every source of the reference tables. A file
// that lost its form stops the command, with the file and the line.
site_reference_read :: proc(site: ^Site) -> bool {
	reference := &site.reference
	problems := make([dynamic]string, context.temp_allocator)
	note :: proc(problems: ^[dynamic]string, problem: string) {
		if problem != "" {
			append(problems, problem)
		}
	}
	operation_text := foundation.read_text_file(SITE_OPERATION_FILE) or_return
	call_outcome_text := foundation.read_text_file(SITE_CALL_OUTCOME_FILE) or_return
	errors_text := foundation.read_text_file(SITE_ERRORS_FILE) or_return
	fixed_text := foundation.read_text_file(SITE_FIXED_ADDRESSES_FILE) or_return
	grants_text := foundation.read_text_file(foundation.SYSTEM_GRANTS_FILE) or_return
	start_grant_sets_text := foundation.read_text_file(foundation.ROOT_START_GRANT_SETS_FILE) or_return
	start_grant_text := foundation.read_text_file(SITE_START_GRANT_FILE) or_return
	problem: string

	members: []foundation.Enumeration_Member
	members, problem = foundation.enumeration_read(operation_text, SITE_OPERATION_FILE, "Operation")
	note(&problems, problem)
	operations := make([dynamic]foundation.Operation_Comment_Parts, context.temp_allocator)
	for member in members {
		append(&operations, foundation.operation_comment_split(member))
	}
	reference.operations = operations[:]
	reference.statuses, problem = foundation.enumeration_read(call_outcome_text, SITE_CALL_OUTCOME_FILE, "Call_Outcome")
	note(&problems, problem)
	reference.context_roles, problem = foundation.constants_read(operation_text, SITE_OPERATION_FILE, "CONTEXT_HANDLES ::", {"CONTEXT_", "ROOT_"})
	note(&problems, problem)
	reference.grant_roles, problem = foundation.constants_read(grants_text, foundation.SYSTEM_GRANTS_FILE, "", {"GRANT_"})
	note(&problems, problem)
	reference.error_kinds, problem = foundation.enumeration_read(errors_text, SITE_ERRORS_FILE, "Kind")
	note(&problems, problem)
	reference.error_units, problem = foundation.enumeration_read(errors_text, SITE_ERRORS_FILE, "Unit")
	note(&problems, problem)
	reference.unit_names, problem = foundation.names_table_read(errors_text, SITE_ERRORS_FILE, "UNIT_NAMES")
	note(&problems, problem)
	reference.start_grants, problem = foundation.enumeration_read(start_grant_text, SITE_START_GRANT_FILE, "Grant")
	note(&problems, problem)
	reference.root_grants, problem = foundation.enumeration_read(grants_text, foundation.SYSTEM_GRANTS_FILE, "Root_Grant")
	note(&problems, problem)
	reference.root_grant_names, problem = foundation.names_table_read(grants_text, foundation.SYSTEM_GRANTS_FILE, "root_grant_names")
	note(&problems, problem)
	system_parts: []string
	reference.start_grant_sets, system_parts, problem = build.start_grant_sets_read(start_grant_sets_text)
	note(&problems, problem)
	// A page shows each grant of a row as a link to its row, and a page of
	// each process its start grant set: a grant of no member, or a process with no
	// row, stops the command, as it stops the build.
	if problem == "" {
		for item in build.start_grant_sets_problems(reference.start_grant_sets, system_parts, foundation.module_descriptions()[:], foundation.ROOT_START_GRANT_SETS_FILE) {
			note(&problems, item)
		}
	}
	reference.fixed_ranges, problem = foundation.enumeration_read(fixed_text, SITE_FIXED_ADDRESSES_FILE, "Fixed_Range")
	note(&problems, problem)
	commands := make([dynamic]foundation.Console_Command_Entry, context.temp_allocator)
	console_files := SITE_CONSOLE_COMMAND_FILES
	for file in console_files {
		text := foundation.read_text_file(file) or_return
		found: []foundation.Console_Command_Entry
		found, problem = foundation.console_commands_read(text, file)
		note(&problems, problem)
		append(&commands, ..found)
		if about := foundation.comment_above_declaration(text, "Command :: struct"); about != "" {
			reference.console_about = about
		}
		if about := foundation.comment_above_declaration(text, "tables_start :: proc"); about != "" {
			reference.console_tables_about = about
		}
	}
	reference.console_commands = commands[:]
	reference.operations_about = foundation.comment_above_declaration(operation_text, "Operation :: enum")
	reference.statuses_about = foundation.comment_above_declaration(call_outcome_text, "Call_Outcome :: enum")
	reference.error_kinds_about = foundation.comment_above_declaration(errors_text, "Kind :: enum")
	reference.error_units_about = foundation.comment_above_declaration(errors_text, "Unit :: enum")
	reference.start_grants_about = foundation.comment_above_declaration(start_grant_text, "Grant :: enum")
	reference.root_grants_about = foundation.comment_above_declaration(grants_text, "Root_Grant :: enum")
	reference.fixed_ranges_about = foundation.comment_above_declaration(fixed_text, "Fixed_Range :: enum")
	reference.context_about = foundation.comment_above_declaration(operation_text, "CONTEXT_HANDLES ::")
	reference.fixed_ranges_package_about = foundation.comment_above_declaration(fixed_text, "package fixed_addresses")
	reference.context_values_about = foundation.comment_above_declaration(operation_text, "CONTEXT_VALUES ::")

	// The modules: each module description, with the description that the
	// build writes into the module, read from the same source.
	modules := make([dynamic]Site_Module, context.temp_allocator)
	for module_build in foundation.module_descriptions() {
		description: build.Source_Description
		if module_build.target == .Hex0 {
			description = build.bootstrap_seed_source_description(module_build.about) or_return
		} else {
			description = build.describe_package(module_build.source) or_return
		}
		kind := module_build.form == .Process ? "entry" : "module"
		append(&modules, Site_Module{build = module_build, kind = kind, page = site_module_page(module_build.name), description = description})
	}
	reference.modules = modules[:]
	// The module graph needs each import to name a module of the build, and
	// no cycle: the command stops before any page otherwise.
	{
		graph_inputs := make([]Site_Graph_Input, len(modules), context.temp_allocator)
		for item, index in modules {
			graph_inputs[index] = {name = item.build.name, imports = item.build.imports}
		}
		if _, graph_problem := site_graph_layout(graph_inputs, SITE_GRAPH_BAND_COLUMNS); graph_problem != "" {
			append(&problems, strings.concatenate({SITE_MODULES_FILE, ": the module graph: ", graph_problem}, context.temp_allocator))
		}
	}

	if len(problems) > 0 {
		for item in problems {
			fmt.eprintfln("modustool: site: %s", item)
		}
		return false
	}
	// The types: after the operations and the modules, which name them.
	site_types_read(site) or_return
	site_code_links_make(site)
	return true
}

// site_grant_set_items gives each grant of a set of the root service as one
// value: a link to its row in the table "What a process receives at its
// start", with its name and no period.
site_grant_set_items :: proc(site: ^Site, from_page: string, members: []string, with_icon: bool) -> []string {
	grants_page := site_page_file(SITE_GRANTS_FOLDER)
	page_link: string = from_page == grants_page ? "" : site_page_link(site, from_page, grants_page)
	items := make([dynamic]string, context.temp_allocator)
	for member in members {
		append(&items, site_value_link_html(.Grant, strings.concatenate({page_link, "#start-grant-", foundation.text_slug(member)}, context.temp_allocator), member, with_icon))
	}
	return items[:]
}

// site_grant_set_write writes a set of grants as a list of values, or
// "none" for the empty set.
site_grant_set_write :: proc(site: ^Site, b: ^strings.Builder, from_page: string, members: []string, with_icon: bool) {
	if len(members) == 0 {
		strings.write_string(b, "none")
		return
	}
	site_value_list(b, site_grant_set_items(site, from_page, members, with_icon))
}

// site_code_link_add records the target of a code span, or marks the name
// as ambiguous when another table has it too.
site_code_link_add :: proc(links: ^map[string]string, ambiguous: ^map[string]bool, name, target: string) {
	if existing, found := links^[name]; found && existing != target {
		ambiguous^[name] = true
	}
	links^[name] = target
}

// site_code_links_make gives the rows that a code span of a guide links to.
// The rule: the whole text of the span, with its case, is the name of one
// kernel operation, one error kind or one module; or the span is
// "<command>(...)" for a built-in command of the console. A name that two
// tables have links nowhere.
site_code_links_make :: proc(site: ^Site) {
	links := make(map[string]string, context.temp_allocator)
	ambiguous := make(map[string]bool, context.temp_allocator)
	for operation in site.reference.operations {
		if operation.member.number != 0 {
			site_code_link_add(&links, &ambiguous, operation.member.name, strings.concatenate({site_page_file(SITE_OPERATIONS_FOLDER), "#operation-", foundation.text_slug(operation.member.name)}, context.temp_allocator))
		}
	}
	for status in site.reference.statuses {
		// A status is not linked, but a name that is also a status is
		// ambiguous: Bad_Address is a status and an error kind.
		site_code_link_add(&links, &ambiguous, status.name, strings.concatenate({site_page_file(SITE_OPERATIONS_FOLDER), "#status-", foundation.text_slug(status.name)}, context.temp_allocator))
		ambiguous[status.name] = true
	}
	for kind in site.reference.error_kinds {
		if kind.number != 0 {
			site_code_link_add(&links, &ambiguous, kind.name, strings.concatenate({site_page_file(SITE_ERRORS_FOLDER), "#kind-", foundation.text_slug(kind.name)}, context.temp_allocator))
		}
	}
	for item in site.reference.modules {
		site_code_link_add(&links, &ambiguous, item.build.name, item.page)
	}
	for command in site.reference.console_commands {
		site_code_link_add(&links, &ambiguous, strings.concatenate({command.name, "()"}, context.temp_allocator), strings.concatenate({site_page_file(SITE_CONSOLE_FOLDER), "#command-", foundation.text_slug(command.name)}, context.temp_allocator))
	}
	for name in ambiguous {
		delete_key(&links, name)
	}
	site.code_links = links
}

// site_code_link gives the row that a code span names, by the rule of
// site_code_links_make.
site_code_link :: proc(site: ^Site, code: string) -> (target: string, found: bool) {
	key := code
	if paren := strings.index_byte(code, '('); paren > 0 && strings.has_suffix(code, ")") {
		key = strings.concatenate({code[:paren], "()"}, context.temp_allocator)
	} else if strings.contains_any(code, "() ") {
		return "", false
	}
	target, found = site.code_links[key]
	return
}

// site_type_text gives a type as the console prints it
// (src/library/modus/sentence, write_type and write_parameter_type).
site_type_text :: proc(description: build.Source_Description, type: module.Type, detail: u32, direction: module.Direction, parameter: bool) -> string {
	record_name := "Record"
	if detail >= 1 && int(detail) <= len(description.records) {
		record_name = description.records[detail - 1].name
	}
	direction_name := fmt.tprintf("%v", direction)
	switch type {
	case .None:
		return "None"
	case .Integer:
		return "Integer"
	case .Text:
		return detail != 0 ? fmt.tprintf("Text(%d)", detail) : "Text"
	case .Record:
		return record_name
	case .Handle:
		rights := transmute(op.Rights)detail
		if rights == {} {
			return "Handle"
		}
		names := make([dynamic]string, context.temp_allocator)
		for right in op.Right {
			if right in rights {
				append(&names, fmt.tprintf("%v", right))
			}
		}
		return fmt.tprintf("Handle(%s)", strings.join(names[:], ", ", context.temp_allocator))
	case .Table:
		return parameter ? fmt.tprintf("Table(%s, %s)", record_name, direction_name) : fmt.tprintf("Table(%s)", record_name)
	case .Bytes:
		return parameter ? fmt.tprintf("Bytes(%s)", direction_name) : "Bytes"
	case .Enum:
		return site_enum_name(description, detail)
	case .Enum_Set:
		return fmt.tprintf("Set(%s)", site_enum_name(description, detail))
	}
	return "?"
}

// site_enum_name gives the name of the enum of an Enum parameter or result,
// as the console prints it: the detail names it (module.enum_detail_of).
site_enum_name :: proc(description: build.Source_Description, detail: u32) -> string {
	enum_index, _ := module.enum_detail_of(detail)
	if enum_index >= 1 && int(enum_index) <= len(description.enums) {
		return description.enums[enum_index - 1].name
	}
	return "Enum"
}

// site_export_signature gives an export as the console prints it:
// "write(name: Text, data: Text) -> Integer".
site_export_signature :: proc(description: build.Source_Description, export: build.Export_Description) -> string {
	builder := strings.builder_make(context.temp_allocator)
	strings.write_string(&builder, export.name)
	strings.write_byte(&builder, '(')
	for type, index in export.parameters {
		if index > 0 {
			strings.write_string(&builder, ", ")
		}
		if index < len(export.names) && export.names[index] != "" {
			strings.write_string(&builder, export.names[index])
			strings.write_string(&builder, ": ")
		}
		detail: u32 = index < len(export.details) ? export.details[index] : 0
		direction: module.Direction = index < len(export.directions) ? export.directions[index] : .Read
		strings.write_string(&builder, site_type_text(description, type, detail, direction, true))
	}
	strings.write_byte(&builder, ')')
	if export.result != .None {
		strings.write_string(&builder, " -> ")
		strings.write_string(&builder, site_type_text(description, export.result, export.result_detail, .Read, false))
	}
	return strings.to_string(builder)
}

// site_type_html gives a type as site_type_text writes it, with the wire
// form and the record as references to their cards: the same text, from
// the same data.
site_type_html :: proc(site: ^Site, module_name: string, description: build.Source_Description, type: module.Type, detail: u32, direction: module.Direction, parameter: bool) -> string {
	b := strings.builder_make(context.temp_allocator)
	form_key := site_wire_form_key(type)
	form_name := fmt.tprintf("%v", type)
	record_name := "Record"
	if detail >= 1 && int(detail) <= len(description.records) {
		record_name = description.records[detail - 1].name
	}
	record_key := site_module_record_key(module_name, record_name)
	switch type {
	case .None:
		strings.write_string(&b, "None")
	case .Integer:
		site_type_reference(site, &b, form_key, form_name, false)
	case .Text:
		site_type_reference(site, &b, form_key, form_name, false)
		if detail != 0 {
			fmt.sbprintf(&b, "(%d)", detail)
		}
	case .Record:
		site_type_reference(site, &b, record_key, record_name, false)
	case .Handle:
		// The rights after the form: the text of site_type_text after "Handle".
		site_type_reference(site, &b, form_key, form_name, false)
		text := site_type_text(description, type, detail, direction, parameter)
		foundation.html_escape(&b, text[len("Handle"):])
	case .Table:
		site_type_reference(site, &b, form_key, form_name, false)
		strings.write_byte(&b, '(')
		site_type_reference(site, &b, record_key, record_name, false)
		if parameter {
			fmt.sbprintf(&b, ", %v", direction)
		}
		strings.write_byte(&b, ')')
	case .Bytes:
		site_type_reference(site, &b, form_key, form_name, false)
		if parameter {
			fmt.sbprintf(&b, "(%v)", direction)
		}
	case .Enum:
		// The name of the enum: the page of the export lists its members.
		foundation.html_escape(&b, site_enum_name(description, detail))
	case .Enum_Set:
		foundation.html_escape(&b, site_type_text(description, type, detail, direction, parameter))
	}
	return strings.to_string(b)
}

// site_export_signature_html gives the signature of an export as
// site_export_signature writes it, with each type as a reference.
site_export_signature_html :: proc(site: ^Site, module_name: string, description: build.Source_Description, export: build.Export_Description) -> string {
	// Each part in the color of its role in the code: the name, the
	// punctuation, and each type as a reference.
	builder := strings.builder_make(context.temp_allocator)
	site_code_span(&builder, .Name, export.name)
	site_code_span(&builder, .Punctuation, "(")
	for type, index in export.parameters {
		if index > 0 {
			site_code_span(&builder, .Punctuation, ",")
			strings.write_byte(&builder, ' ')
		}
		if index < len(export.names) && export.names[index] != "" {
			foundation.html_escape(&builder, export.names[index])
			site_code_span(&builder, .Punctuation, ":")
			strings.write_byte(&builder, ' ')
		}
		detail: u32 = index < len(export.details) ? export.details[index] : 0
		direction: module.Direction = index < len(export.directions) ? export.directions[index] : .Read
		strings.write_string(&builder, site_type_html(site, module_name, description, type, detail, direction, true))
	}
	site_code_span(&builder, .Punctuation, ")")
	if export.result != .None {
		strings.write_byte(&builder, ' ')
		site_code_span(&builder, .Punctuation, "->")
		strings.write_byte(&builder, ' ')
		strings.write_string(&builder, site_type_html(site, module_name, description, export.result, export.result_detail, .Read, false))
	}
	return strings.to_string(builder)
}

// site_operation_signature_html gives the signature of a kernel operation,
// "Name(<parameters>) -> <result>", with each word that names a type of the
// package operation as a reference; "" when its comment states no form.
site_operation_signature_html :: proc(site: ^Site, operation: foundation.Operation_Comment_Parts) -> string {
	if !strings.has_prefix(operation.member.comment, "(") {
		return ""
	}
	// The parameters are words of a comment, not code: only the name, the
	// parentheses, the arrow and the types have the colors of the code.
	b := strings.builder_make(context.temp_allocator)
	site_code_span(&b, .Name, operation.member.name)
	site_code_span(&b, .Punctuation, "(")
	site_text_with_type_references(site, &b, operation.parameters, "operation")
	site_code_span(&b, .Punctuation, ")")
	if operation.result != "" {
		strings.write_byte(&b, ' ')
		site_code_span(&b, .Punctuation, "->")
		strings.write_byte(&b, ' ')
		site_text_with_type_references(site, &b, operation.result, "operation")
	}
	return strings.to_string(b)
}

// site_console_signature_html gives a command as console_signature
// writes it, with each kind that is a wire form of the module contract as
// a reference.
site_console_signature_html :: proc(site: ^Site, command: foundation.Console_Command_Entry) -> string {
	b := strings.builder_make(context.temp_allocator)
	site_code_span(&b, .Name, command.name)
	site_code_span(&b, .Punctuation, "(")
	for parameter, index in command.parameters {
		if index > 0 {
			site_code_span(&b, .Punctuation, ",")
			strings.write_byte(&b, ' ')
		}
		// The brackets of a last parameter that a call may leave out, as
		// foundation.console_signature writes them.
		optional := command.optional_last && index == len(command.parameters) - 1
		if optional {
			site_code_span(&b, .Punctuation, "[")
		}
		site_type_reference(site, &b, strings.concatenate({"wire.", parameter}, context.temp_allocator), parameter, false)
		if optional {
			site_code_span(&b, .Punctuation, "]")
		}
	}
	site_code_span(&b, .Punctuation, ")")
	if command.result != "None" {
		strings.write_byte(&b, ' ')
		site_code_span(&b, .Punctuation, "->")
		strings.write_byte(&b, ' ')
		site_type_reference(site, &b, strings.concatenate({"wire.", command.result}, context.temp_allocator), command.result, false)
	}
	return strings.to_string(b)
}

// site_name_cell writes the cell of a name that links to its line in the
// source file.
site_name_cell :: proc(site: ^Site, b: ^strings.Builder, name, file: string, line: int) {
	strings.write_string(b, "<td class=\"code name\"><a href=\"")
	foundation.html_escape(b, site_line_address(site, file, line))
	strings.write_string(b, "\"><code>")
	foundation.html_escape(b, name)
	strings.write_string(b, "</code></a></td>")
}

// site_text_cell writes a cell of text of a source file: escaped, with no
// Markdown.
site_text_cell :: proc(b: ^strings.Builder, text: string, class: string = "") {
	if class != "" {
		fmt.sbprintf(b, "<td class=\"%s\">", class)
	} else {
		strings.write_string(b, "<td>")
	}
	foundation.html_escape(b, text)
	strings.write_string(b, "</td>")
}

// site_start_grant_set_terms_cell writes the other terms of a start grant set as the source
// writes them, as code, or "none". The code breaks at its spaces, so a
// long list of services goes on more lines and is never cut.
site_start_grant_set_terms_cell :: proc(b: ^strings.Builder, terms: string) {
	if terms == "" {
		strings.write_string(b, "<td>none</td>")
		return
	}
	strings.write_string(b, "<td><code>")
	foundation.html_escape(b, terms)
	strings.write_string(b, "</code></td>")
}

// site_enumeration_table writes the members of an enumeration: the
// number, the name (a link to its line), and its comment.
// The names are values of one kind (a status, a grant): the kind is in the
// head of their column.
site_enumeration_table :: proc(site: ^Site, b: ^strings.Builder, from_page: string, members: []foundation.Enumeration_Member, file, id_prefix, name: string, headers: [3]string, name_kind: value_kinds.Value_Kind) {
	enumeration_table := site_table_start(b, name, {{headers[0], .Number}, {headers[1], .Name}, {headers[2], .Prose}}, {.None, name_kind, .None})
	for member in members {
		fmt.sbprintf(b, "<tr id=\"%s-%s\" data-outline=\"%s\">", id_prefix, foundation.text_slug(member.name), member.name)
		fmt.sbprintf(b, "<td class=\"code\">%d</td>", member.number)
		site_name_cell(site, b, member.name, file, member.line)
		site_comment_cell(site, b, from_page, member.comment)
		strings.write_string(b, "</tr>\n")
	}
	site_table_end(b, enumeration_table)
}

// site_generated_tables_add adds the pages of the tables generated from the
// code, and their lines in the index of the reference.
site_generated_tables_add :: proc(site: ^Site, entries: ^[dynamic]Site_Reference_Entry) {
	reference := &site.reference
	add :: proc(site: ^Site, entries: ^[dynamic]Site_Reference_Entry, path, title, description, what, source: string, count: int, kind: value_kinds.Value_Kind, b: ^strings.Builder, sources: ..string) {
		site_page_add(site, Site_Page{path = path, title = title, description = site_description_cut(description), section = .Reference, crumbs = site_crumbs(.Reference), body = strings.to_string(b^), sources = site_sources(..sources), layout = .Documentation})
		append(entries, Site_Reference_Entry{path = path, title = title, what = what, source = source, count = count, kind = kind})
	}

	// The kernel operations.
	{
		b := strings.builder_make(context.temp_allocator)
		count := len(reference.operations) - 1 // The member None is not an operation.
		fmt.sbprintf(&b, "<h1>Kernel operations</h1>\n<p>What a process can ask the kernel: %d operations. The parameters and the result of each are the words of the comment of the contract: \"(parameters) -&gt; result\", then its text; the contract has no other form of them.</p>\n", count)
		site_about_paragraph(site, &b, site_page_file(SITE_OPERATIONS_FOLDER), reference.operations_about, SITE_OPERATION_FILE, "Operation")
		strings.write_string(&b, "<p>The table gives the number and the form of each operation; a name leads to the operation under the table, with its text, the statuses that its text names, and its line in the contract.</p>\n")
		operations_table := site_table_start(&b, "Kernel operations", {{"Number", .Number}, {"Operation", .Name}, {"Parameters", .Short}, {"Result", .Short}}, {.None, .Operation, .None, .None})
		for operation in reference.operations {
			if operation.member.number == 0 {
				continue // The member None is not an operation.
			}
			fmt.sbprintf(&b, "<tr><td class=\"code\">%d</td><td class=\"code name\"><a href=\"#operation-%s\"><code>", operation.member.number, foundation.text_slug(operation.member.name))
			foundation.html_escape(&b, operation.member.name)
			strings.write_string(&b, "</code></a></td><td class=\"code\">")
			// The words that name a type of the contract open its card.
			site_text_with_type_references(site, &b, operation.parameters, "operation")
			strings.write_string(&b, "</td><td class=\"code\">")
			site_text_with_type_references(site, &b, operation.result, "operation")
			strings.write_string(&b, "</td></tr>\n")
		}
		site_table_end(&b, operations_table)
		site_source_line(site, &b, SITE_OPERATION_FILE)
		status_names := make([dynamic]string, context.temp_allocator)
		for status in reference.statuses {
			if status.number != 0 {
				append(&status_names, status.name)
			}
		}
		strings.write_string(&b, "<h2 id=\"each-operation\">Each operation</h2>\n")
		for operation in reference.operations {
			if operation.member.number == 0 {
				continue
			}
			name := operation.member.name
			// The contract states the form only as "(parameters) -> result"
			// at the start of the comment; with no such start, no signature.
			signature := ""
			if strings.has_prefix(operation.member.comment, "(") {
				signature = fmt.tprintf("%s(%s)", name, operation.parameters)
				if operation.result != "" {
					signature = strings.concatenate({signature, " -> ", operation.result}, context.temp_allocator)
				}
			}
			facts := make([dynamic]Site_Symbol_Fact, context.temp_allocator)
			append(&facts, Site_Symbol_Fact{label = "Number", kind = .Number, html = site_value_html(.Number, fmt.tprintf("%d", operation.member.number))})
			if named := site_names_in_text(operation.member.comment, status_names[:]); len(named) > 0 {
				refused := make([dynamic]string, context.temp_allocator)
				for status in named {
					append(&refused, site_value_link_html(.Status, strings.concatenate({"#status-", foundation.text_slug(status)}, context.temp_allocator), status, false))
				}
				append(&facts, Site_Symbol_Fact{label = "Statuses that its text names", kind = .Status, html = site_value_list_html(refused[:])})
			}
			site_symbol_write(site, &b, Site_Symbol{id = strings.concatenate({"operation-", foundation.text_slug(name)}, context.temp_allocator), name = name, signature = signature, signature_html = site_operation_signature_html(site, operation), description = operation.text, page = site_page_file(SITE_OPERATIONS_FOLDER), facts = facts[:], source = SITE_OPERATION_FILE, line = operation.member.line})
		}
		strings.write_string(&b, "<h2 id=\"status\">The status of a completion</h2>\n")
		site_about_paragraph(site, &b, site_page_file(SITE_OPERATIONS_FOLDER), reference.statuses_about, SITE_CALL_OUTCOME_FILE, "Call_Outcome")
		site_enumeration_table(site, &b, site_page_file(SITE_OPERATIONS_FOLDER), reference.statuses, SITE_CALL_OUTCOME_FILE, "status", "Outcomes of a completion", {"Number", "Outcome", "What the contract says"}, .Status)
		site_source_line(site, &b, SITE_OPERATION_FILE)
		add(site, entries, site_page_file(SITE_OPERATIONS_FOLDER), "Kernel operations", fmt.tprintf("The %d kernel operations of %s, with their numbers, their parameters and their results, read from the contract.", count, SITE_SYSTEM_NAME), "Each operation that a process asks the kernel, with its number, its parameters and its result; the status of a completion.", SITE_OPERATION_FILE, count, .Operation, &b, SITE_OPERATION_FILE)
	}

	// The context: the roles of its handles and of its values.
	{
		b := strings.builder_make(context.temp_allocator)
		strings.write_string(&b, "<h1>The context of a process</h1>\n")
		fmt.sbprintf(&b, "<p>The one record that a process receives when it starts: %d handles and %d values. A role is a place of the record with a meaning.</p>\n", op.CONTEXT_HANDLES, op.CONTEXT_VALUES)
		site_about_paragraph(site, &b, site_page_file(SITE_CONTEXT_FOLDER), reference.context_about, SITE_OPERATION_FILE, "CONTEXT_HANDLES")
		// The roles of the first process are in the same file, under their
		// own heading: no other process has them.
		every_process := make([dynamic]foundation.Source_Constant, context.temp_allocator)
		first_process := make([dynamic]foundation.Source_Constant, context.temp_allocator)
		for role in reference.context_roles {
			if strings.has_prefix(role.name, "ROOT_") {
				append(&first_process, role)
			} else {
				append(&every_process, role)
			}
		}
		groups := [?]struct {
			id, title, file: string,
			roles:           []foundation.Source_Constant,
		} {
			{"every-process", "The roles that the system fixes for each process", SITE_OPERATION_FILE, every_process[:]},
			{"first-process", "The roles of the first process, the root service", SITE_OPERATION_FILE, first_process[:]},
			{"started-by-root", "The roles of a process that the root service starts", foundation.SYSTEM_GRANTS_FILE, reference.grant_roles},
		}
		for group in groups {
			fmt.sbprintf(&b, "<h2 id=\"%s\">%s</h2>\n", group.id, group.title)
			if group.id == "every-process" {
				site_about_paragraph(site, &b, site_page_file(SITE_CONTEXT_FOLDER), reference.context_values_about, SITE_OPERATION_FILE, "CONTEXT_VALUES")
			}
			roles_table := site_table_start(&b, group.title, {{"Constant", .Name}, {"Place", .Number}, {"Handle or value", .Short}, {"What the file says", .Prose}})
			for role in group.roles {
				size := false
				sizes := SITE_CONTEXT_SIZES
				for name in sizes {
					size ||= role.name == name
				}
				if size || strings.has_suffix(role.name, "_COUNT") {
					continue
				}
				what: string = strings.contains(role.name, "_VALUE_") ? "value" : "handle"
				fmt.sbprintf(&b, "<tr id=\"role-%s\" data-outline=\"%s\">", foundation.text_slug(role.name), role.name)
				site_name_cell(site, &b, role.name, group.file, role.line)
				// The column holds handles and values: each cell has the icon of its kind.
				fmt.sbprintf(&b, "<td>%d</td><td>", role.value)
				site_value(&b, what == "value" ? value_kinds.Value_Kind.Value : value_kinds.Value_Kind.Handle, what, true)
				strings.write_string(&b, "</td>")
				site_comment_cell(site, &b, site_page_file(SITE_CONTEXT_FOLDER), role.comment)
				strings.write_string(&b, "</tr>\n")
			}
			site_table_end(&b, roles_table)
			site_source_line(site, &b, group.file)
		}
		add(site, entries, site_page_file(SITE_CONTEXT_FOLDER), "The context of a process", fmt.tprintf("The roles of the %d handles and %d values of the context, the record that each process of %s receives at its start.", op.CONTEXT_HANDLES, op.CONTEXT_VALUES, SITE_SYSTEM_NAME), "The place of each handle and each value in the context that a process receives.", SITE_OPERATION_FILE, len(reference.context_roles), .Handle, &b, SITE_OPERATION_FILE, foundation.SYSTEM_GRANTS_FILE)
	}

	// The errors.
	{
		b := strings.builder_make(context.temp_allocator)
		fmt.sbprintf(&b, "<h1>Error kinds and units</h1>\n<p>The error record of a call that failed holds a kind, a unit, and values. %d kinds and %d units.</p>\n<h2 id=\"kinds\">Kinds</h2>\n", len(reference.error_kinds) - 1, len(reference.error_units) - 1)
		site_about_paragraph(site, &b, site_page_file(SITE_ERRORS_FOLDER), reference.error_kinds_about, SITE_ERRORS_FILE, "Kind")
		site_enumeration_table(site, &b, site_page_file(SITE_ERRORS_FOLDER), reference.error_kinds, SITE_ERRORS_FILE, "kind", "Error kinds", {"Number", "Kind", "What value, limit and found hold"}, .Status)
		site_source_line(site, &b, SITE_ERRORS_FILE)
		strings.write_string(&b, "<h2 id=\"units\">Units</h2>\n")
		site_about_paragraph(site, &b, site_page_file(SITE_ERRORS_FOLDER), reference.error_units_about, SITE_ERRORS_FILE, "Unit")
		units_table := site_table_start(&b, "Units", {{"Number", .Number}, {"Unit", .Name}, {"In a sentence", .Prose}, {"What the contract says", .Prose}})
		for unit in reference.error_units {
			fmt.sbprintf(&b, "<tr id=\"unit-%s\" data-outline=\"%s\">", foundation.text_slug(unit.name), unit.name)
			fmt.sbprintf(&b, "<td class=\"code\">%d</td>", unit.number)
			site_name_cell(site, &b, unit.name, SITE_ERRORS_FILE, unit.line)
			site_text_cell(&b, reference.unit_names[unit.name])
			site_comment_cell(site, &b, site_page_file(SITE_ERRORS_FOLDER), unit.comment)
			strings.write_string(&b, "</tr>\n")
		}
		site_table_end(&b, units_table)
		site_source_line(site, &b, SITE_ERRORS_FILE)
		add(site, entries, site_page_file(SITE_ERRORS_FOLDER), "Error kinds and units", fmt.tprintf("The %d kinds and %d units of the error record of %s, with what each kind puts in its values.", len(reference.error_kinds) - 1, len(reference.error_units) - 1, SITE_SYSTEM_NAME), "Each kind and each unit of the error record, with the meaning of its values.", SITE_ERRORS_FILE, len(reference.error_kinds) - 1 + len(reference.error_units) - 1, .Status, &b, SITE_ERRORS_FILE)
	}

	// The grants.
	{
		b := strings.builder_make(context.temp_allocator)
		strings.write_string(&b, "<h1>Grants of the root service</h1>\n<p>The root service starts the processes and gives each one only the handles of its start grant set.</p>\n<h2 id=\"at-start\">What a process receives at its start</h2>\n")
		site_about_paragraph(site, &b, site_page_file(SITE_GRANTS_FOLDER), reference.start_grants_about, SITE_START_GRANT_FILE, "Grant")
		site_enumeration_table(site, &b, site_page_file(SITE_GRANTS_FOLDER), reference.start_grants, SITE_START_GRANT_FILE, "start-grant", "What a process receives at its start", {"Place", "Grant", "What the root service gives"}, .Grant)
		site_source_line(site, &b, SITE_START_GRANT_FILE)
		strings.write_string(&b, "<h2 id=\"recorded\">What the root service records and can revoke</h2>\n")
		site_about_paragraph(site, &b, site_page_file(SITE_GRANTS_FOLDER), reference.root_grants_about, foundation.SYSTEM_GRANTS_FILE, "Root_Grant")
		grants_table := site_table_start(&b, "Grants", {{"Bit", .Number}, {"Grant", .Name}, {"Name in the console", .Name}, {"What it gives", .Prose}}, {.None, .Grant, .Grant, .None})
		for grant in reference.root_grants {
			fmt.sbprintf(&b, "<tr id=\"root-grant-%s\" data-outline=\"%s\"><td class=\"code\">%d</td>", foundation.text_slug(grant.name), grant.name, grant.number)
			site_name_cell(site, &b, grant.name, foundation.SYSTEM_GRANTS_FILE, grant.line)
			site_text_cell(&b, reference.root_grant_names[grant.name], "code name")
			site_comment_cell(site, &b, site_page_file(SITE_GRANTS_FOLDER), grant.comment)
			strings.write_string(&b, "</tr>\n")
		}
		site_table_end(&b, grants_table)
		site_source_line(site, &b, foundation.SYSTEM_GRANTS_FILE)
		strings.write_string(&b, "<h2 id=\"processes\">The grants of each process</h2>\n<p>One row for each process of the boot image: its start grants, each a link to its row in the first table of this page, and the other terms of its start grant set. A build stops when a process has no row.</p>\n")
		// The processes and the grants are lists of names: they break
		// between the names, so the column of the reasons keeps its room.
		// The terms are code that breaks at its spaces.
		processes_table := site_table_start(&b, "Grants of each process", {{"Process", .List}, {"Grants", .List}, {"Other terms", .Prose}, {"Why, as the root service says", .Prose}}, {.Module, .Grant, .None, .None})
		for item in reference.start_grant_sets {
			// Each row is a link target, named by its process.
			fmt.sbprintf(&b, "<tr id=\"processes-%s\" data-outline=\"", foundation.text_slug(item.name))
			foundation.html_escape(&b, item.name)
			strings.write_string(&b, "\">")
			site_process_names_cell(site, &b, {item.name})
			strings.write_string(&b, "<td>")
			site_grant_set_write(site, &b, site_page_file(SITE_GRANTS_FOLDER), item.grants, false)
			strings.write_string(&b, "</td>")
			site_start_grant_set_terms_cell(&b, item.terms)
			site_comment_cell(site, &b, site_page_file(SITE_GRANTS_FOLDER), item.comment)
			strings.write_string(&b, "</tr>\n")
		}
		site_table_end(&b, processes_table)
		site_source_line(site, &b, foundation.ROOT_START_GRANT_SETS_FILE)
		add(site, entries, site_page_file(SITE_GRANTS_FOLDER), "Grants of the root service", fmt.tprintf("The %d grants that the root service of %s gives at the start of a process, the %d that it records, and the start grant set of each process.", len(reference.start_grants), len(reference.root_grants), SITE_SYSTEM_NAME), "What the root service gives each process at its start, and what it records and can revoke.", foundation.ROOT_START_GRANT_SETS_FILE, len(reference.start_grants) + len(reference.root_grants), .Grant, &b, foundation.ROOT_START_GRANT_SETS_FILE, SITE_START_GRANT_FILE, foundation.SYSTEM_GRANTS_FILE)
	}

	// The fixed ranges.
	{
		b := strings.builder_make(context.temp_allocator)
		strings.write_string(&b, "<h1>Fixed ranges</h1>\n<p>The addresses of the mappings that the system gives a process: one slot of the band for each range, so that no two ranges overlap.</p>\n")
		site_about_paragraph(site, &b, site_page_file(SITE_FIXED_RANGES_FOLDER), reference.fixed_ranges_package_about, SITE_FIXED_ADDRESSES_FILE, "package fixed_addresses")
		fmt.sbprintf(&b, "<p>The band starts at <code>0x%016X</code>; each slot is <code>0x%X</code> bytes (1 TiB) from the start of the one before. The table gives the slot of each range, its address, and what is mapped there.</p>\n", u64(fixed_addresses.BAND_START), u64(fixed_addresses.SLOT))
		site_about_paragraph(site, &b, site_page_file(SITE_FIXED_RANGES_FOLDER), reference.fixed_ranges_about, SITE_FIXED_ADDRESSES_FILE, "Fixed_Range")
		ranges_table := site_table_start(&b, "Fixed ranges", {{"Slot", .Number}, {"Range", .Name}, {"Address", .Name}, {"What is mapped there", .Prose}}, {.None, .None, .Number, .None})
		for fixed_range in reference.fixed_ranges {
			fmt.sbprintf(&b, "<tr id=\"range-%s\" data-outline=\"%s\"><td class=\"code\">%d</td>", foundation.text_slug(fixed_range.name), fixed_range.name, fixed_range.number)
			site_name_cell(site, &b, fixed_range.name, SITE_FIXED_ADDRESSES_FILE, fixed_range.line)
			// The address comes from the contract itself, not from a copy of
			// its constants. The number comes from the source, which the
			// compiler of the tool also read: a number of no range is a
			// fault of the reader of the source, and stops the tool.
			range_member, range_known := enum_word.member_of_word(fixed_addresses.Fixed_Range, u64(fixed_range.number))
			if !range_known {
				fmt.panicf("modustool: the source names the fixed range %s with the number %d, which names no range", fixed_range.name, fixed_range.number)
			}
			fmt.sbprintf(&b, "<td class=\"code name\">0x%016X</td>", fixed_addresses.range_of(range_member).address)
			site_comment_cell(site, &b, site_page_file(SITE_FIXED_RANGES_FOLDER), fixed_range.comment)
			strings.write_string(&b, "</tr>\n")
		}
		site_table_end(&b, ranges_table)
		site_source_line(site, &b, SITE_FIXED_ADDRESSES_FILE)
		add(site, entries, site_page_file(SITE_FIXED_RANGES_FOLDER), "Fixed ranges", fmt.tprintf("The %d fixed ranges of the addresses of a process of %s: the mappings that the system gives, each in its own slot.", len(reference.fixed_ranges), SITE_SYSTEM_NAME), "Each range of addresses that the system gives a process, with its address.", SITE_FIXED_ADDRESSES_FILE, len(reference.fixed_ranges), .Number, &b, SITE_FIXED_ADDRESSES_FILE)
	}

	// The commands of the console.
	{
		b := strings.builder_make(context.temp_allocator)
		fmt.sbprintf(&b, "<h1>Commands of the console</h1>\n<p>The %d commands that the console has before any module is loaded, as <code>help()</code> prints them. A module that the console loads adds its exports: see the <a href=\"%s\">modules</a>.</p>\n", len(reference.console_commands), site_page_link(site, site_page_file(SITE_CONSOLE_FOLDER), site_page_file(SITE_MODULES_FOLDER)))
		files := SITE_CONSOLE_COMMAND_FILES
		site_about_paragraph(site, &b, site_page_file(SITE_CONSOLE_FOLDER), reference.console_about, files[0], "Command")
		console_table := site_table_start(&b, "Commands of the console", {{"Command", .Name}, {"What it does", .Prose}}, {.Command, .None})
		for command in reference.console_commands {
			fmt.sbprintf(&b, "<tr><td class=\"code name\"><a href=\"#command-%s\"><code>", foundation.text_slug(command.name))
			foundation.html_escape(&b, foundation.console_signature(command))
			strings.write_string(&b, "</code></a></td>")
			// A summary: the first sentence of the documentation, or the help;
			// the symbol under the table shows the whole text with its references.
			summary := command.documentation != "" ? site_first_sentence(command.documentation) : command.about
			// The first sentence keeps its code and its links: a name of a
			// document in it stays a reference.
			if command.documentation != "" {
				site_comment_cell(site, &b, site_page_file(SITE_CONSOLE_FOLDER), summary)
			} else {
				site_text_cell(&b, summary)
			}
			strings.write_string(&b, "</tr>\n")
		}
		site_table_end(&b, console_table)
		site_source_line(site, &b, ..files[:])
		if reference.console_tables_about != "" {
			strings.write_string(&b, "<h2 id=\"tables\">The commands of tables</h2>\n")
			site_about_paragraph(site, &b, site_page_file(SITE_CONSOLE_FOLDER), reference.console_tables_about, files[1], "tables_start")
		}
		strings.write_string(&b, "<h2 id=\"each-command\">Each command</h2>\n")
		for command in reference.console_commands {
			facts := make([dynamic]Site_Symbol_Fact, context.temp_allocator)
			// The parameters in their order, as a list of values.
			parameters := make([dynamic]string, context.temp_allocator)
			for parameter in command.parameters {
				append(&parameters, site_type_reference_html(site, strings.concatenate({"wire.", parameter}, context.temp_allocator), parameter, true))
			}
			parameters_html := len(parameters) == 0 ? site_value_html(.Type, "none") : site_value_list_html(parameters[:])
			append(&facts, Site_Symbol_Fact{label = "Parameters", kind = .Type, html = parameters_html})
			append(&facts, Site_Symbol_Fact{label = "Result", kind = .Type, html = site_type_reference_html(site, strings.concatenate({"wire.", command.result}, context.temp_allocator), command.result, true)})
			// The help is the line of help(); the documentation, when the
			// source has one, is the text of the symbol.
			help_html := strings.builder_make(context.temp_allocator)
			foundation.html_escape(&help_html, command.about)
			append(&facts, Site_Symbol_Fact{label = "What help() prints", kind = .None, html = strings.to_string(help_html)})
			description := command.documentation != "" ? command.documentation : command.about
			site_symbol_write(site, &b, Site_Symbol{id = strings.concatenate({"command-", foundation.text_slug(command.name)}, context.temp_allocator), name = command.name, signature = foundation.console_signature(command), signature_html = site_console_signature_html(site, command), description = description, page = site_page_file(SITE_CONSOLE_FOLDER), facts = facts[:], source = command.file, line = command.line})
		}
		add(site, entries, site_page_file(SITE_CONSOLE_FOLDER), "Commands of the console", fmt.tprintf("The %d built-in commands of the console of %s, with their parameters, their results and their help.", len(reference.console_commands), SITE_SYSTEM_NAME), "Each built-in command of the console, as help() prints it.", files[0], len(reference.console_commands), .Command, &b, ..files[:])
	}

	// The types: each type that the pages above and the module pages show.
	site_types_page_add(site, entries)

	site_module_pages_add(site, entries)
}
