// What the tool knows of the modules beyond their descriptions: the rules
// that read a description (its category, its boot images), the outside
// sources, the folders of the module files of a build, and the names of
// the modules that the tool itself uses. The descriptions are the files
// module.lex (module_description_reader.odin).
package foundation

import "core:fmt"
import module "modus:contract/module"

// Module_Target selects the Odin compiler target and runtime environment of a
// module (src/md/infrastructure/odin_core_target.md). Every module of the
// system uses Freestanding (the default of a description); outside modules
// can select Modus to compile against base:runtime and core: on modus.
Module_Target :: enum u8 {
	Freestanding = 0, // -target:freestanding_amd64_sysv, -no-entry-point, -default-to-nil-allocator.
	Modus        = 1, // -target:modus_amd64, -no-crt, base:runtime and core: on modus.
	Hex0         = 2, // Commented hexadecimal source (<name>.hex0), built by the seed reader and checked on itself.
}

// Menu_Presence says whether the start menu lists a module of a category
// that the menu lists. The default lists it: a new module is in the menu
// unless its description says why not, in a comment beside the field.
Menu_Presence :: enum u8 {
	Listed       = 0, // A principal starts it alone, and sees or hears it.
	Partner_Only = 1, // Another process, or the tool, starts it as a part of its own work: alone it does nothing.
	Log_Only     = 2, // It opens no window: its result is lines of the log, which the console shows.
}

// MODULE_GROUP_CATEGORIES gives the categories that a module of each group
// can have: the first is the category of a description that states none.
MODULE_GROUP_CATEGORIES :: [Module_Group][]module.Module_Category {
	.System         = {.Service, .System_Tool, .Developer_Tool},
	.Applications   = {.Application},
	.Libraries      = {.Library},
	.Demonstrations = {.Demonstration},
	.Tests          = {.Test},
}

// module_category_of_row gives the category that the file of a module
// states. A module of a group with one category takes it, a module of
// system states its own, and a kernel, which is in no group, states none.
// problem: a description states a category that its group does not allow,
// or a module of system states none.
module_category_of_row :: proc(row: Module_Description) -> (category: module.Module_Category, problem: string) {
	group, found := module_group_of_source(row.source)
	if !found {
		if row.target == .Hex0 {
			if row.category != .Service {
				return .None, fmt.tprintf("the bootstrap seed %s states the category %v: a bootstrap seed has the category Service", row.name, row.category)
			}
			return .Service, ""
		}
		if row.category != .None {
			return .None, fmt.tprintf("the module %s is in no module group and states the category %v: only a module of a group has one", row.name, row.category)
		}
		return .None, ""
	}
	allowed := MODULE_GROUP_CATEGORIES
	choices := allowed[group]
	if row.category == .None {
		if len(choices) > 1 {
			return .None, fmt.tprintf("the module %s of the group %v states no category: a module of that group is one of %v", row.name, group, choices)
		}
		return choices[0], ""
	}
	for choice in choices {
		if choice == row.category {
			return row.category, ""
		}
	}
	return .None, fmt.tprintf("the module %s of the group %v states the category %v: a module of that group is one of %v", row.name, group, row.category, choices)
}

// A work of others in C whose source is not in the repository. The flake
// fetches its source at one commit, applies the patches of `folder`, copies
// the files of the system of `folder` beside it, and sets `variable` to that
// folder of the store in each shell and in the check. The tool reads the
// folder of the store only through the variable.
Outside_Source :: struct {
	work:     string, // The name of the work: the field outside_source of a description, the folder of its C files in a message and in `__FILE__`.
	folder:   string, // The folder of the repository: LICENSE, patches, system, libc, self_host.
	variable: string, // The environment variable that names the folder of the store.
}

// chibicc, the C compiler of the module c_compiler
// (src/md/features/c_compiler.md).
CHIBICC :: Outside_Source {
	work     = "chibicc",
	folder   = SOURCE_FOLDER_OUTSIDE + "/chibicc",
	variable = "CHIBICC_SOURCE",
}

// doomgeneric, the Doom engine of the module doom
// (src/md/features/doom.md).
DOOMGENERIC :: Outside_Source {
	work     = "doomgeneric",
	folder   = SOURCE_FOLDER_OUTSIDE + "/doomgeneric",
	variable = "DOOMGENERIC_SOURCE",
}

// outside_sources lists each outside source that a module description
// names, once: the reuse list names each one.
outside_sources :: proc(allocator := context.temp_allocator) -> []Outside_Source {
	sources := make([dynamic]Outside_Source, allocator)
	for build in module_descriptions() {
		if build.outside_source.folder == "" {
			continue
		}
		known := false
		for earlier in sources {
			known ||= earlier.folder == build.outside_source.folder
		}
		if !known {
			append(&sources, build.outside_source)
		}
	}
	return sources[:]
}

// The counted kernel and its setting. Each other kernel gets the setting
// false (build/modules.odin, module_compile_command).
KERNEL_EDGE_COUNTERS_MODULE :: "kernel_edge_counters"
KERNEL_EDGE_COUNTERS_SETTING :: "KERNEL_EDGE_COUNTERS"
KERNEL_EDGE_COUNTERS_DEFINE :: KERNEL_EDGE_COUNTERS_SETTING + "=true"

// module_counts_kernel_edges says if a module is a counted kernel: a
// kernel with the setting of the edge counters.
module_counts_kernel_edges :: proc(build: Module_Description) -> bool {
	if build.form != .Kernel {
		return false
	}
	for define in build.defines {
		if define == KERNEL_EDGE_COUNTERS_DEFINE {
			return true
		}
	}
	return false
}

// module_in_boot_image says if the boot image holds the file of a module.
module_in_boot_image :: proc(build: Module_Description) -> bool {
	return build.placement == .Boot_Images && build.boot_image == ""
}

// module_in_a_boot_image says if some boot image of the build holds the
// file of a module: the boot image, or the one image of a test.
module_in_a_boot_image :: proc(build: Module_Description) -> bool {
	return build.placement == .Boot_Images
}

// module_links_the_system_library says if a module links the assembly
// files of the system library: each module that a boot image or a data
// disk holds, as a process of the system loads it. A kernel and a module
// of a host test do not.
module_links_the_system_library :: proc(build: Module_Description) -> bool {
	if build.target == .Hex0 {
		return false
	}
	switch build.placement {
	case .Boot_Images, .Data_Disk:
		return true
	case .Boot_Volume, .Host_Test:
		return false
	}
	return false
}

module_path :: proc(name: string) -> string {
	return join(module_build_folder, "/", name, ".module")
}

// module_import_path gives the path of the module file of an import.
module_import_path :: proc(name: string) -> string {
	if module_import_folder == "" {
		return module_path(name)
	}
	return join(module_import_folder, "/", name, ".module")
}

// The folder of the modules of this build, and whether the compiler writes
// debug information: a module process receives both from its command.
module_build_folder := MODULE_BUILD_FOLDER

// The folder of the module file of each import of a module. "": the folder
// of the modules of this build, where the import was written before its
// importer. A module from a source outside the repository is written to a
// folder of its developer, and its imports are modules of the system, in
// the folder of the build of the system (outside_module.odin).
module_import_folder := ""

MODULE_BUILD_FOLDER :: BUILD_FOLDER + "/modules"

SYSTEM_LIBRARY_FOLDER :: SOURCE_FOLDER_PUBLIC + "/system"

// The boot image of the operation sequences: the modules of the boot image,
// and the two modules that only it holds (src/md/infrastructure/kernel_fuzzing.md).
BOOT_IMAGE_OPERATION_SEQUENCES :: BUILD_FOLDER + "/boot_operation_sequences.image"

// The boot image of the shortage of frames: no input service, and the
// module shortage, which only it holds.
BOOT_IMAGE_SHORTAGE :: BUILD_FOLDER + "/boot_shortage.image"

// The boot image of the test of the rescue and of the restarts: the
// modules of the boot image, and the two modules of the test of the
// restarts, which only it holds.
BOOT_IMAGE_MISSING_CONSOLE :: BUILD_FOLDER + "/boot_missing_console.image"

// The boot image of the test of the plan of principal 0 and of the audit of
// the collector: the modules of the boot image, and the three test modules
// of that test, which only it holds, so a release never holds a plan
// applier, a stand-in holder of Settings or their grants.
BOOT_IMAGE_PLAN_AND_AUDIT :: BUILD_FOLDER + "/boot_plan_and_audit.image"

OPERATION_FUZZING_MODULE :: "operation_fuzzing"

// The module that holds the role Display in each boot image: the row of
// the role in the table of the root service (src/modules/system/root,
// role_holder_names). A start list names the role "display", and the check
// of a list finds this module in the image in its place.
DISPLAY_HOLDER_MODULE :: "compositor"

// The module of the start policy, which the boot image of a start that
// fails leaves out, and whose source the tool checks (start_lists.odin).
START_POLICY_MODULE :: "start_policy"

OPERATION_SEQUENCE_RUNNER_MODULE :: "operation_sequence_runner"

// The drawing module, and the setting of a module that draws its window
// through it (src/library/modus/interface, window_drawing.odin). A module with the
// setting imports the module: a host test checks it
// (import_declarations_test.odin).
DRAWING_MODULE :: "drawing"
// The library module of the written part of the text, and the define of a
// module that compiles that part in (src/md/features/text_rendering.md,
// "Where the written shaping lives").
TEXT_RENDERING_MODULE :: "text_rendering"
WRITTEN_SHAPING_COMPILED_IN :: "WRITTEN_SHAPING_COMPILED_IN=true"

DRAWING_THROUGH_MODULE :: "DRAWING_THROUGH_MODULE=true"

// The module that the tool writes on the disk of the test: a module whose
// placement is a data disk.
DISK_MODULE_NAME :: "visitor"

// A library module and a module that imports it, both on a data disk. The
// root service finds the import
// in the store `module_files` by the hash of its bytes.
STORE_LIBRARY_MODULE :: "store_library"

STORE_IMPORTER_MODULE :: "store_importer"

// The start policy that the tool writes in the store `module_files` of the
// disk of the start policy from the disk: a module whose placement is a
// data disk.
DISK_START_POLICY_MODULE :: "disk_start_policy"
