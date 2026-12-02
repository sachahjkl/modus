// The reader of the module descriptions: the file module.lex in the folder
// of each module, evaluated by the one Lex evaluator, and read here as typed
// records (src/md/features/module_descriptions.md, "The tool reads
// module.lex through the one evaluator"). This is the one border where a
// word of a description becomes an enum: past it, the tool holds members.
package foundation

import "core:fmt"
import "core:os"
import "core:reflect"
import "core:slice"
import "core:mem/virtual"
import "core:strings"
import "core:sync"
import "core:time"
import info "modus:contract/boot_info"
import "modus:contract/declaration_eval"
import module "modus:contract/module"

// The name of the file of a module description, in the folder of the module.
MODULE_DESCRIPTION_FILE_NAME :: "module.lex"

// The name of the build file that module.lex replaced: a folder that still
// holds it is refused with a sentence that names module.lex.
MODULE_TEXT_FILE_NAME :: "module.txt"

// The bytes of the name of a module, at most. Format property: an entry of
// a boot image holds the name with one zero byte after it.
MODULE_NAME_BYTES_MOST :: info.IMAGE_NAME_SIZE - 1

// What the module is when it runs: the kernel, a process that the root
// service starts, a library that many processes import at their own
// address, or a module that another module imports or calls in a call
// host. The zero value is Callable: a description that code writes with no
// form is no kernel and starts nothing.
Module_Form :: enum u8 {
	Callable = 0, // No entry: another module imports it or calls it in a call host.
	Process  = 1, // It has an entry function, which the root service starts.
	Library  = 2, // A library module (docs/MODULE_CONTRACT.md, "A library as a module"): no segment that is read-only after the load.
	Kernel   = 3, // It runs in kernel mode: interrupts use its stack.
}

// Where the file of a module goes.
Module_Placement :: enum u8 {
	Boot_Images = 0, // Each boot image of the build, or the one image that boot_image names.
	Data_Disk   = 1, // The store module_files of a data disk: no boot image holds it (disk_processes.odin).
	Boot_Volume = 2, // Beside the boot image, on the boot volume: a kernel.
	Host_Test   = 3, // No image: only a host test or a loader test reads its file.
}

// One module, as its module.lex describes it.
Module_Description :: struct {
	name:           string,
	about:          string, // The summary of one line, with no full stop: the build writes it into the module file.
	source:         string, // The folder of the module: the folder of its module.lex, from the root of the repository.
	form:           Module_Form,
	category:       module.Module_Category, // As written: .None when absent (module_category_of_row gives the one of the group).
	subjects:       module.Subjects,
	keywords:       []string,
	imports:        []string, // In the order of the import table of the module file.
	// The modules that the process of this module starts before its first
	// state of work: its floor holds their floors
	// (src/md/features/module_budget_request.md, "The floor is counted
	// whole"). The order of the build puts each before this module, so its
	// file is there at the conversion of this one.
	children:       []string,
	defines:        []string, // Settings of the compiler, NAME=value, in the order of the names.
	target:         Module_Target,
	placement:      Module_Placement,
	// The path of the one boot image of a test that holds the module, and
	// no other image, from the name that module.lex gives. "": each boot
	// image of the build. A release refuses an image that holds such a
	// module (release_test_module_problem).
	boot_image:     string,
	// The C files of a work of others that the module compiles in. The
	// zero record: the module has no C part
	// (src/md/infrastructure/outside_source.md).
	outside_source: Outside_Source,
	menu:           Menu_Presence,
	processes:      module.Module_Processes, // .Any when absent; the header carries it to the root service.
}

// Why a module description is refused. Each refusal names the folder, and
// the field or the module when it has one.
Module_Description_Refusal :: enum u8 {
	None                     = 0,
	No_Description_File      = 1, // A module folder holds no module.lex.
	Module_Text_File         = 2, // A module folder holds module.txt, which module.lex replaced.
	Not_Evaluated            = 3, // The evaluator refused the text: the detail is its sentence.
	Not_A_Description        = 4, // The value is not a record, or a list of records.
	Empty_List               = 5, // The value is a list with no description.
	Unknown_Field            = 6,
	Missing_Field            = 7,
	Field_Kind               = 8, // The value of a field has a kind that the field does not take.
	Unknown_Member           = 9, // A member that the enum of the field does not have.
	Name_Not_Valid           = 10,
	About_Empty              = 11,
	About_Line_Break         = 12,
	About_Full_Stop          = 13, // A full stop at the end.
	About_Second_Sentence    = 14, // A full stop, a space and an upper-case letter.
	Category_Not_Allowed     = 15, // A category that the group of the folder does not allow, or none where the group has several.
	Written_Twice            = 16, // One import, child, subject or keyword two times in its list.
	Define_Kind              = 17, // A define whose value is not a Boolean, an Integer or a Text.
	Boot_Image_Unknown       = 18,
	Boot_Image_Placement     = 19, // boot_image with a placement other than Boot_Images.
	Outside_Source_Unknown   = 20,
	Menu_Category            = 21, // menu on a category that the start menu does not list.
	Form_Placement           = 22, // A kernel that is not on the boot volume, or a boot volume that holds no kernel.
	Module_Name_Twice        = 23, // Two descriptions with one name: the detail is the other folder.
	Unknown_Import           = 24,
	Unknown_Child            = 25,
	Import_Cycle             = 26, // The detail is the chain.
	Processes_Form           = 27, // processes on a module that is not a process.
}

Module_Description_Problem :: struct {
	refusal: Module_Description_Refusal,
	folder:  string,
	field:   string,
	detail:  string,
}

// The boot images whose name a description gives in boot_image: the images
// of one test, which hold the modules of the boot image and the modules of
// that test.
TEST_BOOT_IMAGES :: [?]string{BOOT_IMAGE_OPERATION_SEQUENCES, BOOT_IMAGE_SHORTAGE, BOOT_IMAGE_MISSING_CONSOLE, BOOT_IMAGE_PLAN_AND_AUDIT}

// The outside sources whose work a description names in outside_source.
// The reuse list names each (checks/reuse_list.odin).
OUTSIDE_SOURCES :: [?]Outside_Source{CHIBICC, DOOMGENERIC}

// module_description_problem_sentence writes a refusal as an error
// sentence: what was not read, then the cause.
module_description_problem_sentence :: proc(problem: Module_Description_Problem) -> string {
	file := join(problem.folder, "/", MODULE_DESCRIPTION_FILE_NAME)
	field := problem.field
	detail := problem.detail
	cause := ""
	switch problem.refusal {
	case .None:
		return ""
	case .No_Description_File:
		return fmt.tprintf("%s is not a module: it holds no %s, the description of its module", problem.folder, MODULE_DESCRIPTION_FILE_NAME)
	case .Module_Text_File:
		return fmt.tprintf("%s: the file %s is not read: write the description of the module in %s", problem.folder, MODULE_TEXT_FILE_NAME, MODULE_DESCRIPTION_FILE_NAME)
	case .Not_Evaluated:
		return detail
	case .Not_A_Description:
		cause = "its value is not a record of the fields of a module, or a list of such records"
	case .Empty_List:
		cause = "its value is a list with no description"
	case .Unknown_Field:
		cause = fmt.tprintf("a module description has no field %s", field)
	case .Missing_Field:
		cause = fmt.tprintf("the field %s is absent, and a module description needs it", field)
	case .Field_Kind:
		cause = fmt.tprintf("the field %s holds %s, a kind of value that it does not take", field, detail)
	case .Unknown_Member:
		cause = fmt.tprintf("the field %s names .%s, which is not one of its members", field, detail)
	case .Name_Not_Valid:
		cause = fmt.tprintf("%q in the field %s is not a name of a module: a name has lower case letters, digits and _, and at most %d bytes", detail, field, MODULE_NAME_BYTES_MOST)
	case .About_Empty:
		cause = "the about sentence is empty"
	case .About_Line_Break:
		cause = "the about sentence holds a line break: it is one line"
	case .About_Full_Stop:
		cause = "the about sentence ends with a full stop: it has none"
	case .About_Second_Sentence:
		cause = "the about sentence holds a second sentence: it is one sentence"
	case .Category_Not_Allowed:
		cause = detail
	case .Written_Twice:
		cause = fmt.tprintf("the field %s holds %s two times", field, detail)
	case .Define_Kind:
		cause = fmt.tprintf("the define %s holds %s: a define is a Boolean, an Integer or a Text", field, detail)
	case .Boot_Image_Unknown:
		cause = fmt.tprintf("no boot image of a test has the name %q", detail)
	case .Boot_Image_Placement:
		cause = fmt.tprintf("boot_image names an image, and the placement is .%s: only a module of the boot images is in one image", detail)
	case .Outside_Source_Unknown:
		cause = fmt.tprintf("no outside source of the reuse list has the name %q", detail)
	case .Menu_Category:
		cause = fmt.tprintf("menu is set on a module of the category %s, which the start menu does not list", detail)
	case .Form_Placement:
		cause = detail
	case .Module_Name_Twice:
		cause = fmt.tprintf("the module %s has a second description in %s", field, detail)
	case .Unknown_Import:
		cause = fmt.tprintf("the import %s is the name of no module", detail)
	case .Unknown_Child:
		cause = fmt.tprintf("the child %s is the name of no module", detail)
	case .Import_Cycle:
		cause = fmt.tprintf("the imports make a cycle: %s", detail)
	case .Processes_Form:
		cause = fmt.tprintf("processes is set on a module of the form .%s: only a process runs", detail)
	}
	return fmt.tprintf("%s: the module description was not read: %s", file, cause)
}

// member_of_word converts the name of a member, as Lex writes it after
// its ".", into the member of E. ok is false for a name that names no
// member.
@(private = "file")
member_of_word :: proc($E: typeid, word: string) -> (member: E, ok: bool) {
	return reflect.enum_from_name(E, word)
}

// module_name_is_valid tells whether a text is a name of a module: lower
// case letters, digits and "_", with a bound of bytes.
module_name_is_valid :: proc(name: string) -> bool {
	if len(name) == 0 || len(name) > MODULE_NAME_BYTES_MOST {
		return false
	}
	for index in 0 ..< len(name) {
		switch name[index] {
		case 'a' ..= 'z', '0' ..= '9', '_':
		case:
			return false
		}
	}
	return true
}

// about_refusal checks the form of an about sentence; its truth is a
// matter for a reviewer. The bound of its length in
// src/md/features/lexicon_metadata.md waits for the about sentences written
// by hand: today an about is the first line of the comment of the package,
// and 32 of them are longer (src/md/features/module_descriptions.md,
// "The about sentence").
about_refusal :: proc(about: string) -> Module_Description_Refusal {
	switch {
	case strings.trim_space(about) == "":
		return .About_Empty
	case strings.index_any(about, "\r\n") >= 0:
		return .About_Line_Break
	case strings.has_suffix(about, "."):
		return .About_Full_Stop
	}
	for index in 0 ..< len(about) - 2 {
		if about[index] == '.' && about[index + 1] == ' ' && about[index + 2] >= 'A' && about[index + 2] <= 'Z' {
			return .About_Second_Sentence
		}
	}
	return .None
}

@(private = "file")
Description_Field :: enum {
	Name,
	About,
	Form,
	Category,
	Subjects,
	Keywords,
	Imports,
	Children,
	Defines,
	Target,
	Placement,
	Boot_Image,
	Outside_Source,
	Menu,
	Processes,
}

@(private = "file")
DESCRIPTION_FIELD_NAMES := [Description_Field]string {
	.Name           = "name",
	.About          = "about",
	.Form           = "form",
	.Category       = "category",
	.Subjects       = "subjects",
	.Keywords       = "keywords",
	.Imports        = "imports",
	.Children       = "children",
	.Defines        = "defines",
	.Target         = "target",
	.Placement      = "placement",
	.Boot_Image     = "boot_image",
	.Outside_Source = "outside_source",
	.Menu           = "menu",
	.Processes      = "processes",
}

// The words of a kind of value in a sentence.
@(private = "file")
VALUE_TAG_WORDS := [declaration_eval.Value_Tag]string {
	.Integer      = "an Integer",
	.Boolean      = "a Boolean",
	.Text         = "a Text",
	.Hash         = "a Hash",
	.Member       = "a member",
	.Module_Ref   = "a module reference",
	.Recipe_Ref   = "a recipe",
	.Follow_Ref   = "a follow reference",
	.Store_Ref    = "a store reference",
	.List         = "a List",
	.Record       = "a Record",
	.Plan         = "a plan",
	.Lexicon      = "a lexicon",
	.Tree_Ref     = "a tree",
	.Integer_Unit = "an Integer with a unit",
	.Declaration_Ref = "an input value",
	.Entry_Ref       = "an output entry of a recipe",
	.Described       = "a described value",
	.Flag_Set        = "a member set",
}

// The cursor of the reader over one canonical output, which
// lex_evaluate_source has checked whole (output_validate): a damaged
// output still gives a refusal here, never a wrong value.
@(private = "file")
Description_Reader :: struct {
	reader:  declaration_eval.Output_Reader,
	folder:  string,
	problem: Module_Description_Problem,
}

@(private = "file")
reader_fail :: proc(reader: ^Description_Reader, refusal: Module_Description_Refusal, field: string = "", detail: string = "") -> bool {
	if reader.problem.refusal == .None {
		reader.problem = {refusal = refusal, folder = reader.folder, field = field, detail = detail}
	}
	return false
}

// A damaged output names its fault as the cause of a refusal of the
// evaluation, the one place where the bytes were wrong.
@(private = "file")
reader_damaged :: proc(reader: ^Description_Reader, refusal: declaration_eval.Output_Refusal) -> bool {
	return reader_fail(reader, .Not_Evaluated, "", fmt.tprintf("%s/%s: the value of the declaration was not read: its canonical output is damaged (%v)", reader.folder, MODULE_DESCRIPTION_FILE_NAME, refusal))
}

@(private = "file")
read_tag :: proc(reader: ^Description_Reader) -> (tag: declaration_eval.Value_Tag, ok: bool) {
	read, refusal := declaration_eval.output_read_tag(&reader.reader)
	if refusal != .None {
		return .Integer, reader_damaged(reader, refusal)
	}
	return read, true
}

@(private = "file")
read_count :: proc(reader: ^Description_Reader) -> (count: int, ok: bool) {
	read, refusal := declaration_eval.output_read_u32(&reader.reader)
	if refusal != .None {
		return 0, reader_damaged(reader, refusal)
	}
	return int(read), true
}

@(private = "file")
read_string :: proc(reader: ^Description_Reader) -> (text: string, ok: bool) {
	read, refusal := declaration_eval.output_read_string(&reader.reader)
	if refusal != .None {
		return "", reader_damaged(reader, refusal)
	}
	return read, true
}

// read_kind reads the tag of the value of a field and refuses another kind.
@(private = "file")
read_kind :: proc(reader: ^Description_Reader, field: string, wanted: declaration_eval.Value_Tag) -> bool {
	tag := read_tag(reader) or_return
	if tag != wanted {
		words := VALUE_TAG_WORDS
		return reader_fail(reader, .Field_Kind, field, words[tag])
	}
	return true
}

@(private = "file")
read_text :: proc(reader: ^Description_Reader, field: string) -> (text: string, ok: bool) {
	read_kind(reader, field, .Text) or_return
	return read_string(reader)
}

@(private = "file")
read_member :: proc(reader: ^Description_Reader, field: string, $E: typeid) -> (member: E, ok: bool) {
	read_kind(reader, field, .Member) or_return
	word := read_string(reader) or_return
	found: bool
	member, found = member_of_word(E, word)
	if !found {
		return member, reader_fail(reader, .Unknown_Member, field, word)
	}
	return member, true
}

// read_texts reads a List of Text, and refuses one text written two times.
@(private = "file")
read_texts :: proc(reader: ^Description_Reader, field: string, names_of_modules: bool) -> (texts: []string, ok: bool) {
	read_kind(reader, field, .List) or_return
	count := read_count(reader) or_return
	list := make([]string, count)
	for index in 0 ..< count {
		list[index] = read_text(reader, field) or_return
		if names_of_modules && !module_name_is_valid(list[index]) {
			return nil, reader_fail(reader, .Name_Not_Valid, field, list[index])
		}
		if !names_of_modules && strings.trim_space(list[index]) == "" {
			return nil, reader_fail(reader, .Field_Kind, field, "an empty Text")
		}
		if slice.contains(list[:index], list[index]) {
			return nil, reader_fail(reader, .Written_Twice, field, list[index])
		}
	}
	return list, true
}

@(private = "file")
read_subjects :: proc(reader: ^Description_Reader, field: string) -> (subjects: module.Subjects, ok: bool) {
	read_kind(reader, field, .List) or_return
	count := read_count(reader) or_return
	for _ in 0 ..< count {
		subject := read_member(reader, field, module.Subject) or_return
		if subject in subjects {
			return {}, reader_fail(reader, .Written_Twice, field, fmt.tprintf(".%v", subject))
		}
		subjects += {subject}
	}
	return subjects, true
}

// read_defines reads the record of the settings of the compiler: each field
// is one setting, NAME=value, in the order of the names, which the
// canonical output gives.
@(private = "file")
read_defines :: proc(reader: ^Description_Reader, field: string) -> (defines: []string, ok: bool) {
	read_kind(reader, field, .Record) or_return
	count := read_count(reader) or_return
	list := make([]string, count)
	for index in 0 ..< count {
		name := read_string(reader) or_return
		tag := read_tag(reader) or_return
		switch tag {
		case .Boolean:
			value, refusal := declaration_eval.output_read_u8(&reader.reader)
			if refusal != .None {
				return nil, reader_damaged(reader, refusal)
			}
			list[index] = fmt.aprintf("%s=%s", name, value == 1 ? "true" : "false")
		case .Integer:
			value, refusal := declaration_eval.output_read_i64(&reader.reader)
			if refusal != .None {
				return nil, reader_damaged(reader, refusal)
			}
			list[index] = fmt.aprintf("%s=%d", name, value)
		case .Text:
			value := read_string(reader) or_return
			list[index] = fmt.aprintf("%s=%s", name, value)
		case .Integer_Unit, .Hash, .Member, .Flag_Set, .Module_Ref, .Recipe_Ref, .Follow_Ref, .Store_Ref, .List, .Record, .Plan, .Lexicon, .Tree_Ref, .Declaration_Ref, .Entry_Ref, .Described:
			// A setting of the compiler is a constant of Odin: a Boolean,
			// an Integer or a Text.
			words := VALUE_TAG_WORDS
			return nil, reader_fail(reader, .Define_Kind, name, words[tag])
		}
	}
	return list, true
}

// The fields of one description record, read: written says which ones
// the record has.
@(private = "file")
read_description_record :: proc(reader: ^Description_Reader) -> (description: Module_Description, ok: bool) {
	count := read_count(reader) or_return
	written: [Description_Field]bool
	names := DESCRIPTION_FIELD_NAMES
	for _ in 0 ..< count {
		name := read_string(reader) or_return
		field: Description_Field
		known := false
		for candidate in Description_Field {
			if names[candidate] == name {
				field, known = candidate, true
			}
		}
		if !known {
			return {}, reader_fail(reader, .Unknown_Field, name)
		}
		written[field] = true
		switch field {
		case .Name:
			description.name = read_text(reader, name) or_return
			if !module_name_is_valid(description.name) {
				return {}, reader_fail(reader, .Name_Not_Valid, name, description.name)
			}
		case .About:
			description.about = read_text(reader, name) or_return
			if refusal := about_refusal(description.about); refusal != .None {
				return {}, reader_fail(reader, refusal, name)
			}
		case .Form:
			description.form = read_member(reader, name, Module_Form) or_return
		case .Category:
			description.category = read_member(reader, name, module.Module_Category) or_return
			// None is the zero value of the file format, not a category
			// that a module states.
			if description.category == .None {
				return {}, reader_fail(reader, .Unknown_Member, name, "None")
			}
		case .Subjects:
			description.subjects = read_subjects(reader, name) or_return
		case .Keywords:
			description.keywords = read_texts(reader, name, false) or_return
		case .Imports:
			description.imports = read_texts(reader, name, true) or_return
		case .Children:
			description.children = read_texts(reader, name, true) or_return
		case .Defines:
			description.defines = read_defines(reader, name) or_return
		case .Target:
			description.target = read_member(reader, name, Module_Target) or_return
		case .Placement:
			description.placement = read_member(reader, name, Module_Placement) or_return
		case .Boot_Image:
			image := read_text(reader, name) or_return
			path := join(BUILD_FOLDER, "/boot_", image, ".image")
			images := TEST_BOOT_IMAGES
			if !slice.contains(images[:], path) {
				return {}, reader_fail(reader, .Boot_Image_Unknown, name, image)
			}
			description.boot_image = path
		case .Outside_Source:
			work := read_text(reader, name) or_return
			sources := OUTSIDE_SOURCES
			found := false
			for source in sources {
				if source.work == work {
					description.outside_source, found = source, true
				}
			}
			if !found {
				return {}, reader_fail(reader, .Outside_Source_Unknown, name, work)
			}
		case .Menu:
			description.menu = read_member(reader, name, Menu_Presence) or_return
		case .Processes:
			description.processes = read_member(reader, name, module.Module_Processes) or_return
		}
	}
	for field in ([]Description_Field{.Name, .About, .Form}) {
		if !written[field] {
			return {}, reader_fail(reader, .Missing_Field, names[field])
		}
	}
	description.source = reader.folder
	// The rules between fields, after the record is whole.
	if (description.form == .Kernel) != (description.placement == .Boot_Volume) {
		return {}, reader_fail(reader, .Form_Placement, "placement", fmt.tprintf("the form .%v and the placement .%v do not go together: a kernel, and only a kernel, is on the boot volume", description.form, description.placement))
	}
	if description.boot_image != "" && description.placement != .Boot_Images {
		return {}, reader_fail(reader, .Boot_Image_Placement, "boot_image", fmt.tprintf("%v", description.placement))
	}
	// Only a process runs: a library or a kernel that states a count of
	// processes states a rule that nothing reads.
	if written[.Processes] && description.form != .Process {
		return {}, reader_fail(reader, .Processes_Form, "processes", fmt.tprintf("%v", description.form))
	}
	if description.target == .Hex0 {
		if description.form != .Callable {
			return {}, reader_fail(reader, .Form_Placement, "target", fmt.tprintf("target .Hex0 takes the form .Callable only, not .%v", description.form))
		}
		if len(description.imports) != 0 || len(description.children) != 0 || len(description.defines) != 0 || description.outside_source.folder != "" {
			return {}, reader_fail(reader, .Form_Placement, "target", "target .Hex0 takes no imports, children, defines or outside_source")
		}
	}
	category, category_problem := module_category_of_row(description)
	if category_problem != "" {
		return {}, reader_fail(reader, .Category_Not_Allowed, "category", category_problem)
	}
	if written[.Menu] {
		switch category {
		case .Application, .System_Tool, .Developer_Tool, .Demonstration:
		case .None, .Service, .Library, .Test:
			return {}, reader_fail(reader, .Menu_Category, "menu", fmt.tprintf("%v", category))
		}
	}
	return description, true
}

// module_descriptions_of_output reads the canonical output of one
// module.lex: one record, or a list of records, of the folder.
module_descriptions_of_output :: proc(output: []u8, folder: string) -> (descriptions: []Module_Description, problem: Module_Description_Problem) {
	reader := Description_Reader{folder = folder}
	header, start, refusal := declaration_eval.output_read_header(output)
	if refusal != .None {
		reader_damaged(&reader, refusal)
		return nil, reader.problem
	}
	if header.status != .Ok {
		reader_fail(&reader, .Not_Evaluated, "", fmt.tprintf("%s/%s: the value of the declaration was not evaluated (%v)", folder, MODULE_DESCRIPTION_FILE_NAME, header.failure_kind))
		return nil, reader.problem
	}
	reader.reader = start
	list := make([dynamic]Module_Description)
	tag, tag_ok := read_tag(&reader)
	if !tag_ok {
		return nil, reader.problem
	}
	switch tag {
	case .Record:
		description, ok := read_description_record(&reader)
		if !ok {
			return nil, reader.problem
		}
		append(&list, description)
	case .List:
		count, count_ok := read_count(&reader)
		if !count_ok {
			return nil, reader.problem
		}
		if count == 0 {
			reader_fail(&reader, .Empty_List)
			return nil, reader.problem
		}
		for _ in 0 ..< count {
			item_tag, item_ok := read_tag(&reader)
			if !item_ok {
				return nil, reader.problem
			}
			if item_tag != .Record {
				reader_fail(&reader, .Not_A_Description)
				return nil, reader.problem
			}
			description, ok := read_description_record(&reader)
			if !ok {
				return nil, reader.problem
			}
			append(&list, description)
		}
	case .Integer, .Integer_Unit, .Boolean, .Text, .Hash, .Member, .Flag_Set, .Module_Ref, .Recipe_Ref, .Follow_Ref, .Store_Ref, .Plan, .Lexicon, .Tree_Ref, .Declaration_Ref, .Entry_Ref, .Described:
		// A value of another kind describes no module.
		reader_fail(&reader, .Not_A_Description)
		return nil, reader.problem
	}
	if reader.reader.offset != len(output) {
		reader_damaged(&reader, .Trailing_Bytes)
		return nil, reader.problem
	}
	return list[:], {}
}

// module_descriptions_of_text evaluates the text of one module.lex of the
// folder and reads it.
module_descriptions_of_text :: proc(text: string, folder: string) -> (descriptions: []Module_Description, problem: Module_Description_Problem) {
	output, refusal := lex_evaluate_source(join(folder, "/", MODULE_DESCRIPTION_FILE_NAME), text, folder)
	if refusal != "" {
		return nil, {refusal = .Not_Evaluated, folder = folder, detail = refusal}
	}
	return module_descriptions_of_output(output, folder)
}

// module_descriptions_resolve checks the descriptions of one build as a
// whole, and gives them in the order of the build: each module after its
// imports and its children, and among the modules that are ready, the
// order of the bytes of the names, so the order is a function of the
// descriptions alone.
module_descriptions_resolve :: proc(descriptions: []Module_Description) -> (ordered: []Module_Description, problem: Module_Description_Problem) {
	index_of := make(map[string]int, len(descriptions), context.temp_allocator)
	for description, index in descriptions {
		if earlier, twice := index_of[description.name]; twice {
			return nil, {refusal = .Module_Name_Twice, folder = description.source, field = description.name, detail = descriptions[earlier].source}
		}
		index_of[description.name] = index
	}
	for description in descriptions {
		for name in description.imports {
			if name not_in index_of {
				return nil, {refusal = .Unknown_Import, folder = description.source, field = "imports", detail = name}
			}
		}
		for name in description.children {
			if name not_in index_of {
				return nil, {refusal = .Unknown_Child, folder = description.source, field = "children", detail = name}
			}
		}
	}
	// The indexes in the order of the names: the ready module with the
	// smallest name is the next one.
	sorted_indexes := make([]int, len(descriptions), context.temp_allocator)
	for index in 0 ..< len(descriptions) {
		sorted_indexes[index] = index
	}
	names := make([]string, len(descriptions), context.temp_allocator)
	for description, index in descriptions {
		names[index] = description.name
	}
	context.user_ptr = &names
	slice.sort_by(sorted_indexes, proc(left, right: int) -> bool {
		names := (^[]string)(context.user_ptr)^
		return names[left] < names[right]
	})
	placed := make([]bool, len(descriptions), context.temp_allocator)
	result := make([dynamic]Module_Description, 0, len(descriptions))
	for len(result) < len(descriptions) {
		progressed := false
		for index in sorted_indexes {
			if placed[index] {
				continue
			}
			ready := true
			for name in descriptions[index].imports {
				ready &&= placed[index_of[name]]
			}
			for name in descriptions[index].children {
				ready &&= placed[index_of[name]]
			}
			if ready {
				placed[index] = true
				append(&result, descriptions[index])
				progressed = true
				break
			}
		}
		if !progressed {
			// Each module left waits for another module left: follow the
			// first wait of each until a module comes back.
			start := -1
			for index in sorted_indexes {
				if !placed[index] {
					start = index
					break
				}
			}
			chain := make([dynamic]int, context.temp_allocator)
			current := start
			for !slice.contains(chain[:], current) {
				append(&chain, current)
				next := -1
				for name in descriptions[current].imports {
					if !placed[index_of[name]] {
						next = index_of[name]
						break
					}
				}
				if next < 0 {
					for name in descriptions[current].children {
						if !placed[index_of[name]] {
							next = index_of[name]
							break
						}
					}
				}
				current = next
			}
			first, _ := slice.linear_search(chain[:], current)
			words := strings.builder_make(context.temp_allocator)
			for index in chain[first:] {
				fmt.sbprintf(&words, "%s -> ", descriptions[index].name)
			}
			strings.write_string(&words, descriptions[current].name)
			return nil, {refusal = .Import_Cycle, folder = descriptions[current].source, field = "imports", detail = strings.to_string(words)}
		}
	}
	return result[:], {}
}

// module_description_folders gives the folder of each module of the
// system: the kernel, the bootstrap seed, and each folder of each module group.
module_description_folders :: proc() -> (folders: []string, ok: bool) {
	list := make([dynamic]string, context.temp_allocator)
	append(&list, SOURCE_FOLDER_KERNEL, BOOTSTRAP_SEED_FOLDER)
	starts := MODULE_GROUP_SOURCES
	for start in starts {
		group_folder := strings.trim_suffix(start, "/")
		entries, error := os.read_all_directory_by_path(group_folder, context.temp_allocator)
		if error != nil {
			fmt.eprintfln("modustool: cannot read the folder %s: %v", group_folder, error)
			return nil, false
		}
		for entry in entries {
			if entry.type == .Directory {
				append(&list, join(start, entry.name))
			}
		}
	}
	slice.sort(list[:])
	return list[:], true
}

// module_descriptions_of_folder reads the module.lex of one folder, and
// refuses a folder with module.txt or with no module.lex.
module_descriptions_of_folder :: proc(folder: string) -> (descriptions: []Module_Description, problem: Module_Description_Problem) {
	if os.exists(join(folder, "/", MODULE_TEXT_FILE_NAME)) {
		return nil, {refusal = .Module_Text_File, folder = folder}
	}
	path := join(folder, "/", MODULE_DESCRIPTION_FILE_NAME)
	text, error := os.read_entire_file(path, context.temp_allocator)
	if error != nil {
		if !os.exists(path) {
			return nil, {refusal = .No_Description_File, folder = folder}
		}
		return nil, {refusal = .Not_Evaluated, folder = folder, detail = fmt.tprintf("%s: the declaration was not read: %v", path, error)}
	}
	return module_descriptions_of_text(string(text), folder)
}

// module_descriptions_read reads the description of each module of the
// system, and gives them in the order of the build.
module_descriptions_read :: proc() -> (descriptions: []Module_Description, problem: Module_Description_Problem) {
	folders, listed := module_description_folders()
	if !listed {
		return nil, {refusal = .Not_Evaluated, folder = SOURCE_FOLDER_MODULES, detail = "the folders of the modules were not listed"}
	}
	all := make([dynamic]Module_Description)
	for folder in folders {
		read, refused := module_descriptions_of_folder(folder)
		if refused.refusal != .None {
			return nil, refused
		}
		append(&all, ..read)
	}
	return module_descriptions_resolve(all[:])
}

// The descriptions of this process, read at their first use, and the time
// of that read: the build prints it as the measure "the module descriptions".
// They live as long as the process, in an arena of their own: a caller
// frees its allocators (the build frees its temporary allocator between two
// modules, the runner of the host tests frees the allocator of each test),
// and the texts of the descriptions must outlive each of them.
@(private = "file")
module_descriptions_cache: []Module_Description
@(private = "file")
module_descriptions_arena: virtual.Arena
@(private = "file")
module_descriptions_once: sync.Once
module_descriptions_read_duration: time.Duration

// module_descriptions gives the modules of the system in the order of the
// build. A description that is refused stops the process: no command can
// work on a system whose modules it cannot name. The first call reads them,
// one time for all the threads.
module_descriptions :: proc() -> []Module_Description {
	sync.once_do(&module_descriptions_once, proc() {
		if error := virtual.arena_init_growing(&module_descriptions_arena); error != nil {
			fmt.eprintfln("modustool: no memory for the module descriptions: %v", error)
			os.exit(EXIT_FAILURE)
		}
		context.allocator = virtual.arena_allocator(&module_descriptions_arena)
		context.temp_allocator = context.allocator
		started := time.tick_now()
		descriptions, problem := module_descriptions_read()
		if problem.refusal != .None {
			fmt.eprintfln("modustool: %s", module_description_problem_sentence(problem))
			os.exit(EXIT_FAILURE)
		}
		module_descriptions_read_duration = time.tick_since(started)
		module_descriptions_cache = descriptions
	})
	return module_descriptions_cache
}

// module_descriptions_check is the check of modustool check static: each
// module folder of the system has a module.lex that reads, the
// descriptions resolve, no folder under the outside sources holds
// module.txt, and each module.lex there reads as one module whose imports
// are modules of the system.
module_descriptions_check :: proc() -> bool {
	descriptions, problem := module_descriptions_read()
	if problem.refusal != .None {
		fmt.eprintfln("modustool: %s", module_description_problem_sentence(problem))
		return false
	}
	folders := make([dynamic]string, context.temp_allocator)
	kinds, kinds_error := os.read_all_directory_by_path(SOURCE_FOLDER_OUTSIDE, context.temp_allocator)
	if kinds_error != nil {
		fmt.eprintfln("modustool: cannot read the folder %s: %v", SOURCE_FOLDER_OUTSIDE, kinds_error)
		return false
	}
	for kind in kinds {
		if kind.type != .Directory {
			continue
		}
		entries, entries_error := os.read_all_directory_by_path(join(SOURCE_FOLDER_OUTSIDE, "/", kind.name), context.temp_allocator)
		if entries_error != nil {
			fmt.eprintfln("modustool: cannot read the folder %s/%s: %v", SOURCE_FOLDER_OUTSIDE, kind.name, entries_error)
			return false
		}
		for entry in entries {
			folder := join(SOURCE_FOLDER_OUTSIDE, "/", kind.name, "/", entry.name)
			if entry.type == .Directory && (os.exists(join(folder, "/", MODULE_DESCRIPTION_FILE_NAME)) || os.exists(join(folder, "/", MODULE_TEXT_FILE_NAME))) {
				append(&folders, folder)
			}
		}
	}
	slice.sort(folders[:])
	hold := true
	for folder in folders {
		read, refused := module_descriptions_of_folder(folder)
		if refused.refusal != .None {
			fmt.eprintfln("modustool: %s", module_description_problem_sentence(refused))
			hold = false
			continue
		}
		if len(read) != 1 {
			fmt.eprintfln("modustool: %s/%s: the module description was not read: the folder of an outside module gives one module, and its value is a list of %d", folder, MODULE_DESCRIPTION_FILE_NAME, len(read))
			hold = false
			continue
		}
		for name in read[0].imports {
			of_the_system := false
			for description in descriptions {
				of_the_system ||= description.name == name && description.form != .Kernel
			}
			if !of_the_system {
				fmt.eprintfln("modustool: %s/%s: the module description was not read: the import %s is not a module of the system", folder, MODULE_DESCRIPTION_FILE_NAME, name)
				hold = false
			}
		}
	}
	if hold {
		fmt.printfln("modustool: the module descriptions read: %d modules of the system, %d outside modules", len(descriptions), len(folders))
	}
	return hold
}
