package foundation

import "core:fmt"
import "core:mem/virtual"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"
import "core:time"
import module "modus:contract/module"

// A folder of each group, for the rules that read the group from the folder.
@(private = "file")
DEMONSTRATION_FOLDER :: DEMONSTRATION_MODULE_SOURCES + "probe"
@(private = "file")
SYSTEM_FOLDER :: SYSTEM_MODULE_SOURCES + "probe"
@(private = "file")
TEST_FOLDER :: TEST_MODULE_SOURCES + "probe"

@(private = "file")
refusal_of :: proc(text: string, folder := DEMONSTRATION_FOLDER) -> Module_Description_Refusal {
	_, problem := module_descriptions_of_text(text, folder)
	return problem.refusal
}

@(private = "file")
Refused_Text :: struct {
	text:    string,
	folder:  string,
	refusal: Module_Description_Refusal,
	field:   string, // The field that the problem names, when it names one.
}

// Each text that a description must refuse, with the refusal and its
// field. The edges come first: the kinds of value, the members, the names
// and the about sentence at their bounds.
@(test)
module_description_refusals :: proc(t: ^testing.T) {
	name_31 := strings.repeat("a", MODULE_NAME_BYTES_MOST, context.temp_allocator)
	name_32 := strings.repeat("a", MODULE_NAME_BYTES_MOST + 1, context.temp_allocator)
	cases := [?]Refused_Text {
		// The value is no description.
		{text = "{ name = ", refusal = .Not_Evaluated},
		{text = "42", refusal = .Not_A_Description},
		{text = "\"tally\"", refusal = .Not_A_Description},
		{text = ".Process", refusal = .Not_A_Description},
		{text = "[]", refusal = .Empty_List},
		{text = "[1]", refusal = .Not_A_Description},
		{text = "[{ name = \"a\", about = \"A\", form = .Process }, \"b\"]", refusal = .Not_A_Description},
		{text = "lexicon { source = \"x\" }", refusal = .Not_A_Description},
		// The fields.
		{text = "{ name = \"a\", about = \"A\", form = .Process, imports_of = [] }", refusal = .Unknown_Field, field = "imports_of"},
		{text = "{ about = \"A\", form = .Process }", refusal = .Missing_Field, field = "name"},
		{text = "{ name = \"a\", form = .Process }", refusal = .Missing_Field, field = "about"},
		{text = "{ name = \"a\", about = \"A\" }", refusal = .Missing_Field, field = "form"},
		{text = "{}", refusal = .Missing_Field, field = "name"},
		// A value of another kind than the field takes.
		{text = "{ name = 3, about = \"A\", form = .Process }", refusal = .Field_Kind, field = "name"},
		{text = "{ name = \"a\", about = \"A\", form = \"Process\" }", refusal = .Field_Kind, field = "form"},
		{text = "{ name = \"a\", about = \"A\", form = .Process, imports = \"drawing\" }", refusal = .Field_Kind, field = "imports"},
		{text = "{ name = \"a\", about = \"A\", form = .Process, imports = [.drawing] }", refusal = .Field_Kind, field = "imports"},
		{text = "{ name = \"a\", about = \"A\", form = .Process, defines = [] }", refusal = .Field_Kind, field = "defines"},
		{text = "{ name = \"a\", about = \"A\", form = .Process, subjects = .Graphics }", refusal = .Field_Kind, field = "subjects"},
		{text = "{ name = \"a\", about = \"A\", form = .Process, keywords = [\"\"] }", refusal = .Field_Kind, field = "keywords"},
		{text = "{ name = \"a\", about = \"A\", form = .Process, boot_image = .shortage }", refusal = .Field_Kind, field = "boot_image"},
		// A member that its enum does not have.
		{text = "{ name = \"a\", about = \"A\", form = .Daemon }", refusal = .Unknown_Member, field = "form"},
		{text = "{ name = \"a\", about = \"A\", form = .process }", refusal = .Unknown_Member, field = "form"},
		{text = "{ name = \"a\", about = \"A\", form = .Process, category = .None }", folder = SYSTEM_FOLDER, refusal = .Unknown_Member, field = "category"},
		{text = "{ name = \"a\", about = \"A\", form = .Process, category = .Daemon }", folder = SYSTEM_FOLDER, refusal = .Unknown_Member, field = "category"},
		{text = "{ name = \"a\", about = \"A\", form = .Process, subjects = [.Colour] }", refusal = .Unknown_Member, field = "subjects"},
		{text = "{ name = \"a\", about = \"A\", form = .Process, target = .Linux }", refusal = .Unknown_Member, field = "target"},
		{text = "{ name = \"a\", about = \"A\", form = .Process, placement = .Disk }", refusal = .Unknown_Member, field = "placement"},
		{text = "{ name = \"a\", about = \"A\", form = .Process, menu = .Hidden }", refusal = .Unknown_Member, field = "menu"},
		{text = "{ name = \"a\", about = \"A\", form = .Process, processes = .Two }", refusal = .Unknown_Member, field = "processes"},
		{text = "{ name = \"a\", about = \"A\", form = .Process, processes = .one_on_the_machine }", refusal = .Unknown_Member, field = "processes"},
		{text = "{ name = \"a\", about = \"A\", form = .Process, processes = 1 }", refusal = .Field_Kind, field = "processes"},
		// Only a process runs: a count of processes on another form.
		{text = "{ name = \"a\", about = \"A\", form = .Library, processes = .One_On_The_Machine }", folder = LIBRARY_MODULE_SOURCES + "probe", refusal = .Processes_Form, field = "processes"},
		{text = "{ name = \"a\", about = \"A\", form = .Callable, processes = .Any }", refusal = .Processes_Form, field = "processes"},
		// The names of modules, at their bound and past it.
		{text = "{ name = \"Tally\", about = \"A\", form = .Process }", refusal = .Name_Not_Valid, field = "name"},
		{text = "{ name = \"\", about = \"A\", form = .Process }", refusal = .Name_Not_Valid, field = "name"},
		{text = fmt.tprintf("{{ name = \"%s\", about = \"A\", form = .Process }}", name_32), refusal = .Name_Not_Valid, field = "name"},
		{text = "{ name = \"a\", about = \"A\", form = .Process, imports = [\"../b\"] }", refusal = .Name_Not_Valid, field = "imports"},
		{text = "{ name = \"a\", about = \"A\", form = .Process, children = [\"B\"] }", refusal = .Name_Not_Valid, field = "children"},
		// The about sentence.
		{text = "{ name = \"a\", about = \"\", form = .Process }", refusal = .About_Empty, field = "about"},
		{text = "{ name = \"a\", about = \"  \", form = .Process }", refusal = .About_Empty, field = "about"},
		{text = "{ name = \"a\", about = \"Counts the keys.\", form = .Process }", refusal = .About_Full_Stop, field = "about"},
		{text = "{ name = \"a\", about = \"Counts the keys. Shows them\", form = .Process }", refusal = .About_Second_Sentence, field = "about"},
		// The category that the group of the folder allows.
		{text = "{ name = \"a\", about = \"A\", form = .Process }", folder = SYSTEM_FOLDER, refusal = .Category_Not_Allowed, field = "category"},
		{text = "{ name = \"a\", about = \"A\", form = .Process, category = .Application }", refusal = .Category_Not_Allowed, field = "category"},
		{text = "{ name = \"a\", about = \"A\", form = .Kernel, placement = .Boot_Volume, category = .Service }", folder = SOURCE_FOLDER_KERNEL, refusal = .Category_Not_Allowed, field = "category"},
		// One name two times in a list.
		{text = "{ name = \"a\", about = \"A\", form = .Process, imports = [\"b\", \"b\"] }", refusal = .Written_Twice, field = "imports"},
		{text = "{ name = \"a\", about = \"A\", form = .Process, children = [\"b\", \"b\"] }", refusal = .Written_Twice, field = "children"},
		{text = "{ name = \"a\", about = \"A\", form = .Process, subjects = [.Time, .Time] }", refusal = .Written_Twice, field = "subjects"},
		{text = "{ name = \"a\", about = \"A\", form = .Process, keywords = [\"clock\", \"clock\"] }", refusal = .Written_Twice, field = "keywords"},
		// A define of another kind than Boolean, Integer or Text.
		{text = "{ name = \"a\", about = \"A\", form = .Process, defines = { CHECKS = [true] } }", refusal = .Define_Kind, field = "CHECKS"},
		{text = "{ name = \"a\", about = \"A\", form = .Process, defines = { CHECKS = { on = true } } }", refusal = .Define_Kind, field = "CHECKS"},
		{text = "{ name = \"a\", about = \"A\", form = .Process, defines = { CHECKS = .On } }", refusal = .Define_Kind, field = "CHECKS"},
		// The boot image, the outside source and the menu.
		{text = "{ name = \"a\", about = \"A\", form = .Process, boot_image = \"nowhere\" }", refusal = .Boot_Image_Unknown, field = "boot_image"},
		{text = "{ name = \"a\", about = \"A\", form = .Process, boot_image = \"\" }", refusal = .Boot_Image_Unknown, field = "boot_image"},
		{text = "{ name = \"a\", about = \"A\", form = .Process, boot_image = \"shortage\", placement = .Data_Disk }", refusal = .Boot_Image_Placement, field = "boot_image"},
		{text = "{ name = \"a\", about = \"A\", form = .Process, outside_source = \"zlib\" }", refusal = .Outside_Source_Unknown, field = "outside_source"},
		{text = "{ name = \"a\", about = \"A\", form = .Process, menu = .Listed }", folder = TEST_FOLDER, refusal = .Menu_Category, field = "menu"},
		{text = "{ name = \"a\", about = \"A\", form = .Process, category = .Service, menu = .Log_Only }", folder = SYSTEM_FOLDER, refusal = .Menu_Category, field = "menu"},
		// A kernel, and only a kernel, is on the boot volume.
		{text = "{ name = \"a\", about = \"A\", form = .Kernel }", folder = SOURCE_FOLDER_KERNEL, refusal = .Form_Placement, field = "placement"},
		{text = "{ name = \"a\", about = \"A\", form = .Process, placement = .Boot_Volume }", refusal = .Form_Placement, field = "placement"},
		// One refused element of a list refuses the file.
		{text = "let base = { name = \"a\", about = \"A\", form = .Process, defines = {} } in [base, base with { name = \"Bad\" }]", refusal = .Name_Not_Valid, field = "name"},
	}
	for item in cases {
		folder := item.folder == "" ? DEMONSTRATION_FOLDER : item.folder
		read, problem := module_descriptions_of_text(item.text, folder)
		testing.expectf(t, problem.refusal == item.refusal, "%s: refused with %v, not %v (%s)", item.text, problem.refusal, item.refusal, module_description_problem_sentence(problem))
		testing.expectf(t, read == nil, "%s: a refused text gives no description", item.text)
		testing.expectf(t, problem.folder == folder, "%s: the problem names the folder %s, not %s", item.text, problem.folder, folder)
		if item.field != "" {
			testing.expectf(t, problem.field == item.field, "%s: the problem names the field %q, not %q", item.text, problem.field, item.field)
		}
		testing.expectf(t, module_description_problem_sentence(problem) != "", "%s: the refusal has a sentence", item.text)
	}
	// The bounds themselves are taken.
	testing.expect_value(t, refusal_of(fmt.tprintf("{{ name = \"%s\", about = \"A\", form = .Process }}", name_31)), Module_Description_Refusal.None)
	testing.expect_value(t, refusal_of("{ name = \"a\", about = \"Shows 1.5 pages, and e.g. the rest\", form = .Process }"), Module_Description_Refusal.None)
	// A Lex text holds no line break: the reader refuses one all the same,
	// for an output that comes from another writer.
	testing.expect_value(t, refusal_of("{ name = \"a\", about = \"One\\u{a}Two\", form = .Process }"), Module_Description_Refusal.Not_Evaluated)
	testing.expect_value(t, about_refusal("One\nTwo"), Module_Description_Refusal.About_Line_Break)
	testing.expect_value(t, about_refusal("One\rTwo"), Module_Description_Refusal.About_Line_Break)
	testing.expect_value(t, about_refusal("A"), Module_Description_Refusal.None)
}

// The rules over the descriptions of one build: a name two times, an
// import or a child that no description has, and a cycle, before any build.
@(test)
module_descriptions_resolve_refusals :: proc(t: ^testing.T) {
	description :: proc(name, folder: string, imports: []string = nil, children: []string = nil) -> Module_Description {
		return {name = name, source = folder, form = .Process, imports = imports, children = children}
	}
	twice := []Module_Description{description("a", "src/one"), description("a", "src/two")}
	_, problem := module_descriptions_resolve(twice)
	testing.expect_value(t, problem.refusal, Module_Description_Refusal.Module_Name_Twice)
	testing.expect(t, problem.folder == "src/two" && problem.detail == "src/one", "the problem names both folders")
	_, problem = module_descriptions_resolve([]Module_Description{description("a", "src/a", {"b"})})
	testing.expect(t, problem.refusal == .Unknown_Import && problem.detail == "b", "an import of no module is refused with its name")
	_, problem = module_descriptions_resolve([]Module_Description{description("a", "src/a", nil, {"b"})})
	testing.expect(t, problem.refusal == .Unknown_Child && problem.detail == "b", "a child of no module is refused with its name")
	_, problem = module_descriptions_resolve([]Module_Description{description("a", "src/a", {"a"})})
	testing.expect(t, problem.refusal == .Import_Cycle && problem.detail == "a -> a", fmt.tprintf("a module that imports itself: %v %s", problem.refusal, problem.detail))
	cycle := []Module_Description{description("c", "src/c"), description("a", "src/a", {"b"}), description("b", "src/b", {"a"})}
	_, problem = module_descriptions_resolve(cycle)
	testing.expect(t, problem.refusal == .Import_Cycle && problem.detail == "a -> b -> a", fmt.tprintf("a cycle of two: %v %s", problem.refusal, problem.detail))
	through_a_child := []Module_Description{description("a", "src/a", {"b"}), description("b", "src/b", nil, {"a"})}
	_, problem = module_descriptions_resolve(through_a_child)
	testing.expect_value(t, problem.refusal, Module_Description_Refusal.Import_Cycle)
	// No description is no module, and no problem.
	empty, empty_problem := module_descriptions_resolve(nil)
	testing.expect(t, len(empty) == 0 && empty_problem.refusal == .None)
}

// A folder with no module.lex, and a folder that still holds module.txt.
@(test)
module_description_folder_refusals :: proc(t: ^testing.T) {
	folder := join(BUILD_FOLDER, "/module_description_test")
	_ = os.remove_all(folder)
	_ = os.make_directory_all(folder)
	_, problem := module_descriptions_of_folder(folder)
	testing.expect_value(t, problem.refusal, Module_Description_Refusal.No_Description_File)
	_ = os.write_entire_file(join(folder, "/", MODULE_TEXT_FILE_NAME), "name: probe\n")
	_ = os.write_entire_file(join(folder, "/", MODULE_DESCRIPTION_FILE_NAME), "{ name = \"probe\", about = \"A\", form = .Process }")
	_, problem = module_descriptions_of_folder(folder)
	testing.expect_value(t, problem.refusal, Module_Description_Refusal.Module_Text_File)
	testing.expect(t, strings.contains(module_description_problem_sentence(problem), MODULE_DESCRIPTION_FILE_NAME), "the sentence names module.lex")
	_ = os.remove(join(folder, "/", MODULE_TEXT_FILE_NAME))
	read, read_problem := module_descriptions_of_folder(folder)
	testing.expect(t, read_problem.refusal == .None && len(read) == 1 && read[0].source == folder)
}

// Each field read back, the defaults of the fields that are absent, an
// empty list as an absent one, and a list with `with`. Last: the
// order of the build is computed from the imports and the names.
@(test)
module_description_round_trip :: proc(t: ^testing.T) {
	whole := `{
  name           = "probe",
  about          = "Shows the clock",
  form           = .Process,
  category       = .System_Tool,
  subjects       = [.Time, .Graphics],
  keywords       = ["clock", "hour"],
  imports        = ["drawing", "text_rendering"],
  children       = ["console"],
  defines        = { ZETA = "on", ALPHA = true, SIZE = 4, NEGATIVE = -1 },
  target         = .Modus,
  placement      = .Boot_Images,
  boot_image     = "plan_and_audit",
  outside_source = "chibicc",
  menu           = .Listed,
  processes      = .One_On_The_Machine,
}`
	read, problem := module_descriptions_of_text(whole, SYSTEM_FOLDER)
	testing.expectf(t, problem.refusal == .None, "%s", module_description_problem_sentence(problem))
	testing.expect_value(t, len(read), 1)
	if len(read) != 1 {
		return
	}
	probe := read[0]
	testing.expect_value(t, probe.name, "probe")
	testing.expect_value(t, probe.about, "Shows the clock")
	testing.expect_value(t, probe.source, SYSTEM_FOLDER)
	testing.expect_value(t, probe.form, Module_Form.Process)
	testing.expect_value(t, probe.category, module.Module_Category.System_Tool)
	testing.expect(t, probe.subjects == {.Time, .Graphics})
	testing.expect(t, slice.equal(probe.keywords, []string{"clock", "hour"}))
	testing.expect(t, slice.equal(probe.imports, []string{"drawing", "text_rendering"}), "the imports keep their order")
	testing.expect(t, slice.equal(probe.children, []string{"console"}))
	// The canonical output gives the fields of a record in the order of
	// their names: the defines follow it.
	testing.expectf(t, slice.equal(probe.defines, []string{"ALPHA=true", "NEGATIVE=-1", "SIZE=4", "ZETA=on"}), "%v", probe.defines)
	testing.expect_value(t, probe.target, Module_Target.Modus)
	testing.expect_value(t, probe.placement, Module_Placement.Boot_Images)
	testing.expect_value(t, probe.boot_image, BOOT_IMAGE_PLAN_AND_AUDIT)
	testing.expect_value(t, probe.outside_source.folder, CHIBICC.folder)
	testing.expect_value(t, probe.menu, Menu_Presence.Listed)
	testing.expect_value(t, probe.processes, module.Module_Processes.One_On_The_Machine)

	// The defaults, and an empty list as an absent one.
	absent, absent_problem := module_descriptions_of_text("{ name = \"probe\", about = \"A\", form = .Callable }", DEMONSTRATION_FOLDER)
	empty, empty_problem := module_descriptions_of_text("{ name = \"probe\", about = \"A\", form = .Callable, imports = [], children = [], keywords = [], subjects = [], defines = {} }", DEMONSTRATION_FOLDER)
	testing.expect(t, absent_problem.refusal == .None && empty_problem.refusal == .None)
	if len(absent) == 1 && len(empty) == 1 {
		for item in ([]Module_Description{absent[0], empty[0]}) {
			testing.expect(t, len(item.imports) == 0 && len(item.children) == 0 && len(item.keywords) == 0 && len(item.defines) == 0 && item.subjects == {})
			testing.expect(t, item.target == .Freestanding && item.placement == .Boot_Images && item.boot_image == "" && item.outside_source.folder == "" && item.menu == .Listed && item.category == .None && item.processes == .Any)
		}
	}

	// One source, two modules: the second changes the fields that it names.
	pair, pair_problem := module_descriptions_of_text("let base = { name = \"planner\", about = \"Plans\", form = .Process, defines = {} } in [base, base with { name = \"cut_planner\", defines = { CUT = true } }]", TEST_FOLDER)
	testing.expect(t, pair_problem.refusal == .None && len(pair) == 2)
	if len(pair) == 2 {
		testing.expect(t, pair[0].name == "planner" && len(pair[0].defines) == 0)
		testing.expect(t, pair[1].name == "cut_planner" && pair[1].about == "Plans" && slice.equal(pair[1].defines, []string{"CUT=true"}))
	}

	// The order of the build: each module after its imports and its
	// children, and among the ready ones the order of the names.
	listed := []Module_Description {
		{name = "zeta", source = "src/z", imports = {"beta"}},
		{name = "alpha", source = "src/a", children = {"gamma"}},
		{name = "gamma", source = "src/g"},
		{name = "beta", source = "src/b"},
	}
	ordered, order_problem := module_descriptions_resolve(listed)
	testing.expect_value(t, order_problem.refusal, Module_Description_Refusal.None)
	names := make([]string, len(ordered), context.temp_allocator)
	for item, index in ordered {
		names[index] = item.name
	}
	testing.expectf(t, slice.equal(names, []string{"beta", "gamma", "alpha", "zeta"}), "the order of the build is %v", names)
}

// The descriptions of the repository read whole: one name each, each
// folder of a module group with its module.lex. The time of the read is a
// measure, printed; no test asserts a time.
@(test)
module_descriptions_of_the_repository :: proc(t: ^testing.T) {
	started := time.tick_now()
	descriptions, problem := module_descriptions_read()
	duration := time.tick_since(started)
	testing.expectf(t, problem.refusal == .None, "%s", module_description_problem_sentence(problem))
	folders, listed := module_description_folders()
	testing.expect(t, listed)
	for folder in folders {
		testing.expectf(t, os.exists(join(folder, "/", MODULE_DESCRIPTION_FILE_NAME)), "%s has no module.lex", folder)
	}
	for item, index in descriptions {
		for earlier in descriptions[:index] {
			testing.expectf(t, earlier.name != item.name, "%s twice", item.name)
		}
		for name in item.imports {
			placed := false
			for earlier in descriptions[:index] {
				placed ||= earlier.name == name
			}
			testing.expectf(t, placed, "%s comes before its import %s", item.name, name)
		}
	}
	fmt.printfln("modustool: measure: the module descriptions: %d files, %d modules, %.1f ms", len(folders), len(descriptions), time.duration_milliseconds(duration))
}

// The pool memory that a thread keeps outlives the allocator of its caller:
// a caller that frees its allocator after an evaluation, as the runner of
// the host tests does at the end of a test, leaves the next evaluation of
// the thread whole. With the pools in the allocator of the caller, the
// second evaluation writes into freed memory.
@(test)
module_description_read_after_the_caller_frees_its_allocator :: proc(t: ^testing.T) {
	text :: "{ name = \"probe\", about = \"Probes\", form = .Process, imports = [\"drawing\"] }"
	for round in 0 ..< 3 {
		arena: virtual.Arena
		if virtual.arena_init_growing(&arena) != nil {
			testing.expect(t, false, "no memory for the arena of the test")
			return
		}
		{
			context.allocator = virtual.arena_allocator(&arena)
			read, problem := module_descriptions_of_text(text, DEMONSTRATION_FOLDER)
			testing.expectf(t, problem.refusal == .None && len(read) == 1 && read[0].name == "probe", "round %d: %s", round, module_description_problem_sentence(problem))
		}
		// The memory of the arena goes back to the system.
		virtual.arena_destroy(&arena)
	}
}
