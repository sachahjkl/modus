// The folders of the sources of the system: the one place of the tool that
// writes where each is (src/md/infrastructure/repository_layout.md). Each
// other path of a source in the tool is made from these constants, so the
// move of a folder is a change of one line of this file. A path that is
// written as text in another file is a folder that a check no longer reads
// after a move, with no error.
package foundation

import "core:os"
import "core:strings"

SOURCE_FOLDER_KERNEL :: "src/modulus" // The kernel.
SOURCE_FOLDER_BOOT :: "src/boot" // The boot program.
SOURCE_FOLDER_RUNTIME :: "src/runtime" // The memory procedures in assembly.
SOURCE_FOLDER_MODULES :: "src/modules" // Each module of the system: one folder for each, in the folder of its module group.
SOURCE_FOLDER_LIBRARY :: "src/library" // The four source libraries of the modules: modus, driver, lex, and internal.
SOURCE_FOLDER_PUBLIC :: SOURCE_FOLDER_LIBRARY + "/" + SOURCE_LIBRARY_NAME // The public library: contracts and public app SDK packages.
SOURCE_FOLDER_CONTRACT :: SOURCE_FOLDER_PUBLIC + "/" + LIBRARY_PART_CONTRACT // The contract packages.
SOURCE_FOLDER_DRIVER :: SOURCE_FOLDER_LIBRARY + "/" + DRIVER_LIBRARY_NAME // Hardware, boot, and privileged system support (excluded from SDK).
SOURCE_FOLDER_LEX :: SOURCE_FOLDER_LIBRARY + "/" + LEX_LIBRARY_NAME // Self-contained extractable Lex language subsystem (excluded from SDK).
SOURCE_FOLDER_INTERNAL :: SOURCE_FOLDER_LIBRARY + "/" + INTERNAL_LIBRARY_NAME // The internal parts: one folder for each module that has one, named by the module.

// The works of others in C that a module compiles in: one folder for each
// work, with its license, the patches of the system, its entry and the thin
// libc (src/md/infrastructure/outside_source.md). It is not in
// SOURCE_FOLDERS: each reader of that list reads Odin sources, and this
// folder has none; the C files reach the build through the flake.
SOURCE_FOLDER_OUTSIDE :: "src/outside"
// The bootstrap seed in commented hexadecimal, and the ported stages of
// the native chain (src/md/features/bootstrap.md). It is not in
// SOURCE_FOLDERS: each reader of that list reads Odin sources, and this
// folder has none.
SOURCE_FOLDER_BOOTSTRAP :: "src/bootstrap"
BOOTSTRAP_SEED_FOLDER :: SOURCE_FOLDER_BOOTSTRAP + "/hex0"

// The programs of the system that run inside a guest of Linux, not on
// modus: the init of a guest build (src/md/features/guest_build_image.md).
// The check of the imports reads them with the rule of a source of the
// system: base: and modus: only, so they reach Linux by its system calls.
SOURCE_FOLDER_GUEST :: "src/guest"

// Each folder of the sources of the system. A list of the tool that reads
// a part of them names its folders by their constants, in its own order:
// the order of a list can be the order of an output.
SOURCE_FOLDERS :: [?]string{SOURCE_FOLDER_KERNEL, SOURCE_FOLDER_BOOT, SOURCE_FOLDER_RUNTIME, SOURCE_FOLDER_MODULES, SOURCE_FOLDER_PUBLIC, SOURCE_FOLDER_DRIVER, SOURCE_FOLDER_LEX, SOURCE_FOLDER_INTERNAL, SOURCE_FOLDER_GUEST}

// The folder of the programs of the host that build, test and tell the
// system: this tool. It is not a folder of the sources of the system, but
// a document names its files, and the check of the source paths reads
// such a span, so a move of a file of the tool cannot leave a dead
// pointer in silence.
TOOLS_FOLDER :: "tools"

// The folders of the sources that a move removed. The check of the source
// paths in the documents reads a code span that starts with one of them,
// and refuses it: a document that still names the old place is stale.
SOURCE_FOLDERS_GONE :: [?]string{"src/programs", "src/library/support", "src/library/contract", "src/library/private", "src/kernel"}

// The module groups (src/md/infrastructure/repository_layout.md, "The
// module groups"): the folder of src/modules that holds a module says what
// it is for. The group is not in the module file, and no loader reads it:
// it says where a source lives, and whether a release ships it.
Module_Group :: enum {
	System, // The root service, the services, the desktop, the tools of a principal.
	Applications, // The programs of a principal, each a window for the work of the principal.
	Libraries, // The modules that export functions and have no entry, which other modules import.
	Demonstrations, // The demonstration modules, which each show a property to a principal.
	Tests, // The test modules, which only a machine test starts or imports.
}

// The start of the source of a row of the module descriptions, one for
// each group: a row names its folder as SYSTEM_MODULE_SOURCES + "root".
SYSTEM_MODULE_SOURCES :: SOURCE_FOLDER_MODULES + "/system/"
APPLICATION_MODULE_SOURCES :: SOURCE_FOLDER_MODULES + "/applications/"
LIBRARY_MODULE_SOURCES :: SOURCE_FOLDER_MODULES + "/libraries/"
DEMONSTRATION_MODULE_SOURCES :: SOURCE_FOLDER_MODULES + "/demonstrations/"
TEST_MODULE_SOURCES :: SOURCE_FOLDER_MODULES + "/tests/"

// The start of the source of each group, as the procedure below reads it.
MODULE_GROUP_SOURCES :: [Module_Group]string {
	.System         = SYSTEM_MODULE_SOURCES,
	.Applications   = APPLICATION_MODULE_SOURCES,
	.Libraries      = LIBRARY_MODULE_SOURCES,
	.Demonstrations = DEMONSTRATION_MODULE_SOURCES,
	.Tests          = TEST_MODULE_SOURCES,
}

// module_group_of_source gives the group of the source folder of a module,
// from the folder that holds it. found is false for a folder in no group:
// the kernel, and a folder outside src/modules.
module_group_of_source :: proc(source: string) -> (group: Module_Group, found: bool) {
	starts := MODULE_GROUP_SOURCES
	for start, candidate in starts {
		if len(source) > len(start) && strings.has_prefix(source, start) {
			return candidate, true
		}
	}
	return .System, false
}

// The public source library of the system: the word before the ":" of an
// import line (docs/glossary/communication.md, "Source library"). Its
// folder is SOURCE_FOLDER_PUBLIC (src/library/modus), which holds the
// contract packages under contract/ and the support packages at its top.
SOURCE_LIBRARY_NAME :: "modus"
LIBRARY_PART_CONTRACT :: "contract" // What two parties agree on.

// The start of the path of an import of the public library:
// "modus:contract/ring", "modus:system".
SOURCE_LIBRARY_IMPORT_START :: SOURCE_LIBRARY_NAME + ":"
CONTRACT_IMPORT_START :: SOURCE_LIBRARY_IMPORT_START + LIBRARY_PART_CONTRACT + "/"

// The flag of the compiler for the public library. Each compile of the
// system, each host test, the build of an outside module, and the tool
// give it.
SOURCE_LIBRARY_FLAG :: "-collection:" + SOURCE_LIBRARY_NAME + "=" + SOURCE_FOLDER_PUBLIC

// The driver and platform source library: hardware drivers, boot display,
// hypervisor plumbing, and privileged system support ("driver:pci",
// "driver:tpm2"). Excluded from the SDK, the kernel, applications,
// demonstrations, and library modules.
DRIVER_LIBRARY_NAME :: "driver"
DRIVER_IMPORT_START :: DRIVER_LIBRARY_NAME + ":"
DRIVER_LIBRARY_FLAG :: "-collection:" + DRIVER_LIBRARY_NAME + "=" + SOURCE_FOLDER_DRIVER

// The extractable Lex source library: pure freestanding Lex scanner,
// condition checker, parser, evaluator, and formatting tools ("lex:lex_parser").
// Excluded from the SDK, the kernel, and driver packages.
LEX_LIBRARY_NAME :: "lex"
LEX_IMPORT_START :: LEX_LIBRARY_NAME + ":"
LEX_LIBRARY_FLAG :: "-collection:" + LEX_LIBRARY_NAME + "=" + SOURCE_FOLDER_LEX

// The internal source library: the packages that one module of the system
// alone compiles in ("internal:storage/storage_tree"). Only the modules of
// the system, the boot program, the non-kernel host tests and the tool get
// its flag: the compiler refuses internal: in the kernel and in an outside
// module.
INTERNAL_LIBRARY_NAME :: "internal"
INTERNAL_IMPORT_START :: INTERNAL_LIBRARY_NAME + ":"
INTERNAL_LIBRARY_FLAG :: "-collection:" + INTERNAL_LIBRARY_NAME + "=" + SOURCE_FOLDER_INTERNAL

// The name of the attribute of a fact type, on a record type of the source
// (src/md/features/log_facts.md, "The fact type in the source"). The
// compiler refuses an attribute that it does not know, and accepts this one
// and ignores it with the flag below; the tool reads it from the syntax
// tree.
LOG_FACT_ATTRIBUTE_NAME :: "log_fact"
// The name of the attribute of an export that names the getter of each
// Enum parameter (src/md/features/enum_parameters.md). The tool reads it as
// it reads the attribute of a fact type.
ENUM_GETTERS_ATTRIBUTE_NAME :: "enum_getters"
// The names of the attributes of an export that give the settings of its
// parameters (src/md/features/module_settings.md, "The description of a
// parameter"): the range of an Integer, the export that gives its choices,
// and the export that gives the instances that its first parameter names.
PARAMETER_RANGES_ATTRIBUTE_NAME :: "parameter_ranges"
PARAMETER_CHOICES_ATTRIBUTE_NAME :: "parameter_choices"
PARAMETER_INSTANCES_ATTRIBUTE_NAME :: "parameter_instances"
// The name of the attribute of a declared table of display texts of the
// members of an enum, whose value is the language of the texts
// (src/md/features/enum_parameters.md, "The display text of a member").
MEMBER_TEXTS_ATTRIBUTE_NAME :: "member_texts"
// The flag of the compiler that accepts the attributes that the tool reads.
// Each command of the tool that compiles a package of src/ gives it, with
// the flag of the library: the compile of a module, of the kernel and of
// the boot program, each host test, and each compile and check of this
// tool, which compiles packages of src/ in. flake.nix gives the same flag
// when it builds this tool.
CUSTOM_ATTRIBUTES_FLAG :: "-custom-attribute:" + LOG_FACT_ATTRIBUTE_NAME + "," + ENUM_GETTERS_ATTRIBUTE_NAME + "," + MEMBER_TEXTS_ATTRIBUTE_NAME + "," + PARAMETER_RANGES_ATTRIBUTE_NAME + "," + PARAMETER_CHOICES_ATTRIBUTE_NAME + "," + PARAMETER_INSTANCES_ATTRIBUTE_NAME

// The source library of the kernel, modulus: the pure kernel parts in the
// folders under src/modulus that the kernel alone compiles in
// (src/md/infrastructure/repository_layout.md, "The kernel parts and the
// second source library"). Its folder is the folder of the kernel:
// "modulus:iommu" is the folder iommu of src/modulus. Only the compile of
// the kernel, the host tests of the folders under src/modulus and the
// compile of this tool get its flag, so the compiler refuses the import in
// each module and in each host test of the libraries. The check of the
// imports refuses it in each other file of src/ too, because a language
// server gives one set of source libraries to every folder.
KERNEL_LIBRARY_NAME :: "modulus"
KERNEL_IMPORT_START :: KERNEL_LIBRARY_NAME + ":"
KERNEL_LIBRARY_FLAG :: "-collection:" + KERNEL_LIBRARY_NAME + "=" + SOURCE_FOLDER_KERNEL

// source_folder_takes_kernel_library says if the compile or the host test
// of a folder gets the flag of the kernel parts: the kernel, each folder
// under it, and this tool with each of its packages, because a package of
// the tool that imports another one compiles in the kernel parts that the
// other one imports.
source_folder_takes_kernel_library :: proc(folder: string) -> bool {
	return folder == SOURCE_FOLDER_KERNEL || strings.has_prefix(folder, SOURCE_FOLDER_KERNEL + "/") || source_folder_is_of_the_tool(folder)
}

// internal_owner_of_folder gives the owner name from "src/library/internal/<owner>/...".
@(private = "file")
internal_owner_of_folder :: proc(folder: string) -> (owner: string, ok: bool) {
	prefix := SOURCE_FOLDER_INTERNAL + "/"
	if !strings.has_prefix(folder, prefix) {
		return "", false
	}
	rest := folder[len(prefix):]
	if slash := strings.index_byte(rest, '/'); slash > 0 {
		return rest[:slash], true
	}
	return rest, len(rest) > 0
}

// module_group_of_name finds the module group of a non-kernel module by name.
@(private = "file")
module_group_of_name :: proc(name: string) -> (group: Module_Group, found: bool) {
	for build in module_descriptions() {
		if build.form != .Kernel && build.name == name {
			return module_group_of_source(build.source)
		}
	}
	return .System, false
}

// source_folder_takes_driver_library says if the compile or host test of a
// folder gets the driver: collection flag: driver packages, src/boot, system
// and test modules, their internal parts, and this tool.
source_folder_takes_driver_library :: proc(folder: string) -> bool {
	if folder == SOURCE_FOLDER_DRIVER || strings.has_prefix(folder, SOURCE_FOLDER_DRIVER + "/") {
		return true
	}
	if folder == SOURCE_FOLDER_BOOT || strings.has_prefix(folder, SOURCE_FOLDER_BOOT + "/") {
		return true
	}
	if strings.has_prefix(folder, SYSTEM_MODULE_SOURCES) || strings.has_prefix(folder, TEST_MODULE_SOURCES) {
		return true
	}
	if source_folder_is_of_the_tool(folder) {
		return true
	}
	if owner, ok := internal_owner_of_folder(folder); ok {
		if owner == "boot_program" {
			return true
		}
		if group, found := module_group_of_name(owner); found {
			return group == .System || group == .Tests
		}
	}
	return false
}

// source_folder_takes_lex_library says if the compile or host test of a
// folder gets the lex: collection flag: lex packages, system/application/test
// modules, their internal parts, and this tool.
source_folder_takes_lex_library :: proc(folder: string) -> bool {
	if folder == SOURCE_FOLDER_LEX || strings.has_prefix(folder, SOURCE_FOLDER_LEX + "/") {
		return true
	}
	if strings.has_prefix(folder, SYSTEM_MODULE_SOURCES) || strings.has_prefix(folder, APPLICATION_MODULE_SOURCES) || strings.has_prefix(folder, TEST_MODULE_SOURCES) {
		return true
	}
	if source_folder_is_of_the_tool(folder) {
		return true
	}
	if owner, ok := internal_owner_of_folder(folder); ok {
		if group, found := module_group_of_name(owner); found {
			return group == .System || group == .Applications || group == .Tests
		}
	}
	return false
}

// source_folder_takes_internal_library says if the host test of a folder
// gets the flag of the internal parts: every folder except the kernel and
// its kernel parts.
source_folder_takes_internal_library :: proc(folder: string) -> bool {
	return folder != SOURCE_FOLDER_KERNEL && !strings.has_prefix(folder, SOURCE_FOLDER_KERNEL + "/")
}

// source_folder_is_of_the_tool says if a folder is the folder of the
// command of the tool or of one of its packages: its compile and its host
// test get the flag of the source library of the tool.
source_folder_is_of_the_tool :: proc(folder: string) -> bool {
	return folder == TOOL_SOURCE_FOLDER || strings.has_prefix(folder, TOOL_SOURCE_FOLDER + "/")
}

// Thread-local override for the root of the public source library `modus:`.
// Empty in normal checkout runs (resolving to SOURCE_FOLDER_PUBLIC); SDK builds
// set it only on the current thread so concurrent callers never race.
@(thread_local)
source_library_public_folder: string

// active_source_library_public_folder returns the active root folder of the
// public source library `modus:` for the current thread.
active_source_library_public_folder :: proc() -> string {
	if source_library_public_folder != "" {
		return source_library_public_folder
	}
	return SOURCE_FOLDER_PUBLIC
}

// source_library_package_folder gives the folder of the package that the
// path of an import line names in one of the three source libraries of the
// system: "modus:contract/ring" is src/library/modus/contract/ring,
// "modus:system" is src/library/modus/system, "internal:storage/storage_tree"
// is src/library/internal/storage/storage_tree, and "modulus:iommu" is
// src/modulus/iommu. A path of another library ("core:fmt") and a relative
// path are not found.
source_library_package_folder :: proc(import_path: string, allocator := context.temp_allocator) -> (folder: string, found: bool) {
	if len(import_path) > len(SOURCE_LIBRARY_IMPORT_START) && strings.has_prefix(import_path, SOURCE_LIBRARY_IMPORT_START) {
		return strings.concatenate({active_source_library_public_folder(), "/", import_path[len(SOURCE_LIBRARY_IMPORT_START):]}, allocator), true
	}
	if len(import_path) > len(DRIVER_IMPORT_START) && strings.has_prefix(import_path, DRIVER_IMPORT_START) {
		return strings.concatenate({SOURCE_FOLDER_DRIVER, "/", import_path[len(DRIVER_IMPORT_START):]}, allocator), true
	}
	if len(import_path) > len(LEX_IMPORT_START) && strings.has_prefix(import_path, LEX_IMPORT_START) {
		return strings.concatenate({SOURCE_FOLDER_LEX, "/", import_path[len(LEX_IMPORT_START):]}, allocator), true
	}
	if len(import_path) > len(INTERNAL_IMPORT_START) && strings.has_prefix(import_path, INTERNAL_IMPORT_START) {
		return strings.concatenate({SOURCE_FOLDER_INTERNAL, "/", import_path[len(INTERNAL_IMPORT_START):]}, allocator), true
	}
	if len(import_path) > len(KERNEL_IMPORT_START) && strings.has_prefix(import_path, KERNEL_IMPORT_START) {
		return strings.concatenate({SOURCE_FOLDER_KERNEL, "/", import_path[len(KERNEL_IMPORT_START):]}, allocator), true
	}
	return "", false
}

// The source library of the tool: each package of the tool under
// tools/modustool imports another one by one line, "modustool:foundation",
// in each file that imports it
// (src/md/infrastructure/repository_layout.md, "The tool in packages"). It
// is a library of the tool, not of the system: no source of src/ may name
// it, and the readers of the system sources do not resolve it.
TOOL_LIBRARY_NAME :: "modustool"
TOOL_IMPORT_START :: TOOL_LIBRARY_NAME + ":"
// The flag of the compiler for the source library of the tool. Each
// compile of the tool and each host test of a folder of the tool gives
// it: flake.nix gives the same words for the first binary and for the
// derivation of the check.
TOOL_LIBRARY_FLAG :: "-collection:" + TOOL_LIBRARY_NAME + "=" + TOOL_SOURCE_FOLDER

// tool_library_package_folder gives the folder of the package of the tool
// that the path of an import line names: "modustool:build" is the folder
// build of the tool. The identity of the tool follows these imports, so a
// change of a file of a package of the tool builds each module again. A
// path of another library and a path with no package are not found.
tool_library_package_folder :: proc(import_path: string, allocator := context.temp_allocator) -> (folder: string, found: bool) {
	if len(import_path) > len(TOOL_IMPORT_START) && strings.has_prefix(import_path, TOOL_IMPORT_START) {
		return strings.concatenate({TOOL_SOURCE_FOLDER, "/", import_path[len(TOOL_IMPORT_START):]}, allocator), true
	}
	return "", false
}

// path_from_folder_to_root gives the relative path from a folder of the
// repository to its root: "../" for each part of the path of the folder.
// The compiler reads the path of a `#load` from the folder of the source
// that holds it, and the tool names a file from the root.
path_from_folder_to_root :: proc(folder: string) -> string {
	parts := strings.count(strings.trim_suffix(folder, "/"), "/") + 1
	path := strings.builder_make(context.temp_allocator)
	for _ in 0 ..< parts {
		strings.write_string(&path, "../")
	}
	return strings.to_string(path)
}

ROOT_MARK :: "flake.nix"

BUILD_FOLDER :: "build"

// The pictures and other files of the repository that a build reads.
RESOURCE_FOLDER :: "resources"

DOCUMENT_SCREENSHOT_FOLDER :: "docs/screenshots"

// The development log: one folder of pictures per run of `screenshots`. It
// is beside the repository, not in it: no run replaces the pictures of
// another run. It is beside the main working tree: a run in a worktree
// writes there too, not beside the worktree.
DEVELOPMENT_LOG_NAME :: "kernel-devlog"

// development_log_folder gives the development log beside the main
// working tree.
development_log_folder :: proc() -> string {
	if !os.is_file(".git") {
		return "../" + DEVELOPMENT_LOG_NAME // The main working tree: .git is a folder.
	}
	content, _ := read_file(".git")
	return development_log_folder_of(string(content))
}

// development_log_folder_of gives the development log for the content of
// the file .git. In a worktree, it is "gitdir: <main>/.git/worktrees/<name>".
development_log_folder_of :: proc(git_file: string) -> string {
	text := strings.trim_space(git_file)
	if strings.has_prefix(text, "gitdir: ") {
		if at := strings.index(text, "/.git/worktrees/"); at > len("gitdir: ") {
			return join(text[len("gitdir: "):at], "/../", DEVELOPMENT_LOG_NAME)
		}
	}
	return "../" + DEVELOPMENT_LOG_NAME
}

// The file that declares the kernel operations: the check of their count
// reads it, and so do the fuzzing and the site.
OPERATION_SOURCE :: SOURCE_FOLDER_CONTRACT + "/operation/operation.odin"

TOOL_SOURCE_FOLDER :: "tools/modustool"

FONT_OUTPUT :: SOURCE_FOLDER_PUBLIC + "/graphics/font.odin"
// The sizes 12x24, 16x32 and 32x64 of Spleen, which only the boot display draws.
BOOT_DISPLAY_FONT_OUTPUT :: SOURCE_FOLDER_DRIVER + "/bootscreen/spleen_sizes.odin"

// The table of the start grant sets of the root service (start_grant_sets_check.odin).
ROOT_START_GRANT_SETS_FILE :: SYSTEM_MODULE_SOURCES + "root/start_grant_sets.odin"

SYSTEM_GRANTS_FILE :: SYSTEM_LIBRARY_FOLDER + "/grants.odin"

// git_commit_read reads the commit of the work tree from the files of git,
// with no host process: .git is a folder, or a file "gitdir: <folder>" in a
// work tree; HEAD names a reference, which is a file or a line of
// packed-refs in the common folder.
git_commit_read :: proc() -> string {
	read_trimmed :: proc(path: string) -> string {
		data, err := os.read_entire_file(path, context.temp_allocator)
		if err != nil {
			return ""
		}
		return strings.trim_space(string(data))
	}
	git_folder := ".git"
	if !os.is_dir(git_folder) {
		pointer := read_trimmed(".git")
		if !strings.has_prefix(pointer, "gitdir: ") {
			return ""
		}
		git_folder = pointer[len("gitdir: "):]
	}
	head := read_trimmed(strings.concatenate({git_folder, "/HEAD"}, context.temp_allocator))
	if !strings.has_prefix(head, "ref: ") {
		return len(head) == 40 ? head : ""
	}
	reference := head[len("ref: "):]
	common := git_folder
	if relative := read_trimmed(strings.concatenate({git_folder, "/commondir"}, context.temp_allocator)); relative != "" {
		common = os.is_absolute_path(relative) ? relative : strings.concatenate({git_folder, "/", relative}, context.temp_allocator)
	}
	for folder in ([]string{git_folder, common}) {
		if commit := read_trimmed(strings.concatenate({folder, "/", reference}, context.temp_allocator)); len(commit) == 40 {
			return commit
		}
	}
	for line in lines_of_text(read_trimmed(strings.concatenate({common, "/packed-refs"}, context.temp_allocator))) {
		if strings.has_suffix(line, strings.concatenate({" ", reference}, context.temp_allocator)) && len(line) > 40 {
			return line[:40]
		}
	}
	return ""
}
