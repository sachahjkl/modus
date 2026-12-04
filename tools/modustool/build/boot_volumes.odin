package build

import "modus:contract/blake3"
import "modus:contract/system_description"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:sync"
import "core:time"
import "modustool:foundation"

// The boot volumes of the build: what each one is, how one is built, when
// one is kept, and which ones a command needs
// (docs/TOOLS.md, "The incremental build").
//
// Each boot volume has its own boot program, because the boot program
// holds its boot image and its kernel (`#load`). So each volume has its own
// object folder and its own build record, and the volumes that must be
// built are built at the same time, each in its own process of this tool
// (the command `volume`), as the modules are (parallel_build.odin).
//
// The files of two volume processes never meet. A volume process writes
// only: the folder `build/boot/<name>` (the objects, the boot program, its
// signed copy, the list of the compiler), the boot image of the volume and
// the changed kernel beside the volume, the volume, and the file that says
// which key signed it. Each of these paths holds the name of the volume.
// The variable store of Secure Boot belongs to one volume only. The public
// key of the system, which every boot program loads, is written one time by
// the process that leads the build, before the first volume process starts.
//
// A command builds only the volumes that it boots. A volume that a command
// does not need stays as it is, with its record: the next command that
// needs it compares its record with the inputs of that time, and builds it
// when they differ. A machine starts only from a volume that this process
// built or kept (boot_volume_is_ready).

// One boot volume of the build. Its path is its identity.
Boot_Volume :: struct {
	path:                       string, // The volume file.
	image:                      string, // The boot image of the build that its boot image is made from.
	kernel:                     string, // The module of the table that its boot program holds as the kernel.
	self_test:                  int, // The test of the kernel on itself, or 0.
	change:                     Image_Change, // What a test of a refusal changes.
	// The key number of its boot program is this step above the number of
	// the signing key: a boot program of a newer key, which raises the key
	// floor of the TPM, after which the key of the build is refused. Such a
	// volume holds a key file of its own (boot_volume_system_key_path); the
	// boot program has no setting for it, and a release refuses a volume
	// whose step is not 0 (boot_volume_release_problem).
	key_number_raised:          int,
	firmware_signature:         Firmware_Signature,
	// The build of this volume also writes the variable store of Secure
	// Boot: every machine with Secure Boot on is in the part of this volume.
	with_secure_boot_variables: bool,
	// Build BOOTX64.EFI with Formula (formula:pe) instead of Odin, NASM, and lld-link.
	formula_boot:               bool,
	// Explicit path to a replacement kernel module file (for example a
	// Formula-compiled kernel.module), or "" for foundation.module_path(kernel).
	kernel_module_path:         string,
}

// The file of the boot program in the object folder of a volume.
BOOT_PROGRAM_FILE_NAME :: "BOOTX64.EFI"
BOOT_PROGRAM_SIGNED_FILE_NAME :: "BOOTX64.signed.EFI"
BOOT_PROGRAM_OBJECT_FILE_NAME :: "boot.obj"
// The name of the main volume: the name of its object folder.
MAIN_BOOT_VOLUME_NAME :: "main"

// boot_volumes gives every boot volume of the build: 21 fixed ones and one
// for each test of the kernel on itself. The list is new at each call: the
// path of a self test volume is a text of the temporary memory.
boot_volumes :: proc() -> []Boot_Volume {
	volumes := make([dynamic]Boot_Volume, context.temp_allocator)
	// A start that fails (no start policy), a shortage of frames (no input
	// service), and a start list whose row of the console names no module:
	// three other boot images of the build.
	append(&volumes, Boot_Volume{path = BOOT_VOLUME_FAILS, image = BOOT_IMAGE_FAILS, kernel = "kernel"})
	append(&volumes, Boot_Volume{path = BOOT_VOLUME_SHORTAGE, image = BOOT_IMAGE_SHORTAGE, kernel = "kernel"})
	append(&volumes, Boot_Volume{path = BOOT_VOLUME_MISSING_CONSOLE, image = BOOT_IMAGE_MISSING_CONSOLE, kernel = "kernel"})
	// The image of the test modules of the plan of principal 0 and of the
	// audit of the collector.
	append(&volumes, Boot_Volume{path = BOOT_VOLUME_PLAN_AND_AUDIT, image = BOOT_IMAGE_PLAN_AND_AUDIT, kernel = "kernel"})
	// The operation sequences on the kernel that ships: the image that
	// holds the module operation_fuzzing and its runner.
	append(&volumes, Boot_Volume{path = BOOT_VOLUME_OPERATION_SEQUENCES, image = foundation.BOOT_IMAGE_OPERATION_SEQUENCES, kernel = "kernel"})
	// The same image on the counted kernel, for `fuzz operations`.
	append(&volumes, Boot_Volume{path = BOOT_VOLUME_OPERATION_FUZZING, image = foundation.BOOT_IMAGE_OPERATION_SEQUENCES, kernel = foundation.KERNEL_EDGE_COUNTERS_MODULE})
	// A measure run: the modules of the test, and the resource that tells
	// the root service that the machine runs for a measure.
	append(&volumes, Boot_Volume{path = BOOT_VOLUME_MEASURE, image = BOOT_IMAGE_MEASURE, kernel = "kernel"})
	// The kernel with one check skipped.
	append(&volumes, Boot_Volume{path = BOOT_VOLUME_WITHOUT_RETURN_CHECK, image = BOOT_IMAGE, kernel = "kernel_without_return_check"})
	// The volumes of the trusted boot that the boot program must refuse, and
	// another system that it must accept and measure.
	append(&volumes, Boot_Volume{path = BOOT_VOLUME_CHANGED_MODULE, image = BOOT_IMAGE, kernel = "kernel", change = {module_changed_after_description = CHANGED_MODULE}})
	append(&volumes, Boot_Volume{path = BOOT_VOLUME_WRONG_SIGNATURE, image = BOOT_IMAGE, kernel = "kernel", change = {signature_changed = true}})
	// The other system is signed for Secure Boot too: the machines of the
	// TPM start it with Secure Boot on, for a second PCR 11 under the PCR 7
	// of Secure Boot, and with Secure Boot off, for the same PCR 11 under
	// another PCR 7. The signature changes no byte of the boot image, so no
	// PCR 11.
	append(&volumes, Boot_Volume{path = BOOT_VOLUME_OTHER_SYSTEM, image = BOOT_IMAGE, kernel = "kernel", change = {module_changed_before_description = OTHER_SYSTEM_MODULE}, firmware_signature = .Signed})
	append(&volumes, Boot_Volume{path = BOOT_VOLUME_CHANGED_KERNEL, image = BOOT_IMAGE, kernel = "kernel", change = {kernel_changed_after_description = true}})
	append(&volumes, Boot_Volume{path = BOOT_VOLUME_WITHOUT_DESCRIPTION, image = BOOT_IMAGE, kernel = "kernel", change = {description_left_out = true}})
	append(&volumes, Boot_Volume{path = BOOT_VOLUME_STATED_HASH, image = BOOT_IMAGE, kernel = "kernel", change = {stated_hash_changed_module = CHANGED_MODULE}})
	// A volume that passes each check and asks more memory than the
	// machine has: the boot program stops with its message on the boot
	// display.
	append(&volumes, Boot_Volume{path = BOOT_VOLUME_KERNEL_MEMORY_RAISED, image = BOOT_IMAGE, kernel = "kernel", change = {kernel_memory_raised = true}})
	// Secure Boot: the exact release boot image (zero test modules) with its
	// boot program signed by the firmware signing key (and the variable store
	// that enrols its certificate), and the same with one byte changed.
	append(&volumes, Boot_Volume{path = BOOT_VOLUME_SECURE_BOOT, image = BOOT_IMAGE_RELEASE, kernel = "kernel", firmware_signature = .Signed, with_secure_boot_variables = true})
	append(&volumes, Boot_Volume{path = BOOT_VOLUME_SECURE_BOOT_CHANGED, image = BOOT_IMAGE_RELEASE, kernel = "kernel", firmware_signature = .Signed_Then_Changed})
	// The TPM floors: a newer system, then a newer system with a newer key,
	// each signed for Secure Boot, so that its start raises the floors.
	append(&volumes, Boot_Volume{path = BOOT_VOLUME_NEWER_SYSTEM, image = BOOT_IMAGE, kernel = "kernel", change = {security_version_raised = 1}, firmware_signature = .Signed})
	append(&volumes, Boot_Volume{path = BOOT_VOLUME_NEWER_KEY, image = BOOT_IMAGE, kernel = "kernel", change = {security_version_raised = 1}, key_number_raised = 1, firmware_signature = .Signed})
	// The desktop-free console volume on COM2 (serial_terminal), for `modustool run --console`.
	append(&volumes, Boot_Volume{path = BOOT_VOLUME_CONSOLE, image = BOOT_IMAGE_CONSOLE, kernel = "kernel"})
	// One volume for each test of the kernel on itself.
	for test in self_tests {
		append(&volumes, Boot_Volume{path = fmt.tprintf(BOOT_VOLUME_SELF_TEST, test.number), image = BOOT_IMAGE, kernel = "kernel", self_test = test.number})
	}
	append(&volumes, Boot_Volume{path = BOOT_VOLUME, image = BOOT_IMAGE, kernel = "kernel"})
	return volumes[:]
}

// boot_volume_name gives the short name of a volume, from its path:
// "main" for `boot_volume.img`, "self_test_3" for
// `boot_volume_self_test_3.img`. It names the object folder and the build
// record of the volume, and it is the argument of the command `volume`.
boot_volume_name :: proc(path: string) -> string {
	name := strings.trim_suffix(path[strings.last_index_byte(path, '/') + 1:], ".img")
	name = strings.trim_prefix(name, "boot_volume")
	name = strings.trim_prefix(name, "_")
	return name == "" ? MAIN_BOOT_VOLUME_NAME : name
}

// boot_volume_path_of_name gives the volume file path of a short volume name
// (such as "main" or "shortage"), or "", false when no volume has that name.
boot_volume_path_of_name :: proc(name: string) -> (path: string, found: bool) {
	if name == "" {
		return "", false
	}
	for volume in boot_volumes() {
		if boot_volume_name(volume.path) == name {
			return volume.path, true
		}
	}
	return "", false
}

// boot_volume_names gives the short names of every boot volume of the build,
// in the order of boot_volumes(), separated by ", ".
boot_volume_names :: proc() -> string {
	names := strings.builder_make(context.temp_allocator)
	for volume, index in boot_volumes() {
		fmt.sbprintf(&names, "%s%s", index > 0 ? ", " : "", boot_volume_name(volume.path))
	}
	return strings.to_string(names)
}

// The object folder of a volume: no other volume writes in it.
boot_volume_folder :: proc(volume: Boot_Volume) -> string {
	return foundation.join(BOOT_OBJECT_FOLDER, "/", boot_volume_name(volume.path))
}

boot_volume_program_path :: proc(volume: Boot_Volume) -> string {
	return foundation.join(boot_volume_folder(volume), "/", BOOT_PROGRAM_FILE_NAME)
}

boot_volume_signed_program_path :: proc(volume: Boot_Volume) -> string {
	return foundation.join(boot_volume_folder(volume), "/", BOOT_PROGRAM_SIGNED_FILE_NAME)
}

boot_volume_object_path :: proc(volume: Boot_Volume) -> string {
	return foundation.join(boot_volume_folder(volume), "/", BOOT_PROGRAM_OBJECT_FILE_NAME)
}

// The list of the files that the compiler of the boot program read.
boot_volume_dependency_file :: proc(volume: Boot_Volume) -> string {
	return foundation.join(boot_volume_folder(volume), "/", DEPENDENCY_FILE_NAME)
}

// The build record is beside the object folder, not in it: the build of
// the volume empties the folder.
boot_volume_record_path :: proc(volume: Boot_Volume) -> string {
	return foundation.join(boot_volume_folder(volume), BUILD_RECORD_SUFFIX)
}

// boot_volume_kernel_module_path gives the kernel module that the boot
// program of a volume holds: the module of the build, or the copy with one
// byte changed or with its memory raised that boot_image_signed_write
// writes beside the volume.
boot_volume_kernel_module_path :: proc(volume: Boot_Volume) -> string {
	if volume.change.kernel_changed_after_description || volume.change.kernel_memory_raised {
		return foundation.join(strings.trim_suffix(signed_image_path(volume.path), ".image"), "_kernel.module")
	}
	if volume.kernel_module_path != "" {
		return volume.kernel_module_path
	}
	return foundation.module_path(volume.kernel)
}

// boot_volume_system_key_path gives the key file that the boot program of a
// volume holds: the key file of the build, or, for a volume whose key
// number is raised, a copy with the raised number beside its object folder
// (boot_volume_system_key_write). The volume writes it; no other does.
boot_volume_system_key_path :: proc(volume: Boot_Volume) -> string {
	if volume.key_number_raised == 0 {
		return SYSTEM_KEY_FILE
	}
	return foundation.join(boot_volume_folder(volume), "_system_key.bin")
}

// boot_volume_system_key_write writes the key file of a volume whose key
// number is raised: the key file of the build with the number plus the
// step.
boot_volume_system_key_write :: proc(volume: Boot_Volume) -> bool {
	if volume.key_number_raised == 0 {
		return true
	}
	key := foundation.read_file(SYSTEM_KEY_FILE) or_return
	if len(key) != system_description.PUBLIC_KEY_SIZE + 8 {
		fmt.eprintfln("modustool: %s is not a public key with its key number", SYSTEM_KEY_FILE)
		return false
	}
	raised := make([]u8, len(key), context.temp_allocator)
	copy(raised, key)
	key_number: u64
	for index in 0 ..< 8 {
		key_number |= u64(key[system_description.PUBLIC_KEY_SIZE + index]) << (8 * u64(index))
	}
	key_number += u64(volume.key_number_raised)
	for index in 0 ..< 8 {
		raised[system_description.PUBLIC_KEY_SIZE + index] = u8(key_number >> (8 * u64(index)))
	}
	if err := os.write_entire_file(boot_volume_system_key_path(volume), raised); err != nil {
		fmt.eprintfln("modustool: cannot write %s: %v", boot_volume_system_key_path(volume), err)
		return false
	}
	return true
}

// boot_volume_release_problem says why a volume of the table can never be a
// release volume, or "": a volume that a test changed, with a raised
// security version or key number, would ship numbers that no line of the
// repository gives.
boot_volume_release_problem :: proc(volume: Boot_Volume) -> string {
	// A test kernel, such as the counted kernel, is another module of the
	// table: the release ships the module kernel only.
	if volume.kernel != system_description.KERNEL_ENTRY_NAME {
		return fmt.tprintf("%s holds the kernel %s, a kernel of a test: a release holds the module %s", volume.path, volume.kernel, system_description.KERNEL_ENTRY_NAME)
	}
	if volume.key_number_raised != 0 {
		return fmt.tprintf("%s has a key number raised by %d for a test", volume.path, volume.key_number_raised)
	}
	if volume.change != (Image_Change{}) {
		return fmt.tprintf("%s is a volume that a test changed: %v", volume.path, volume.change)
	}
	if volume.self_test != 0 {
		return fmt.tprintf("%s runs a test of the kernel on itself", volume.path)
	}
	return ""
}

// boot_program_compile_command gives the command of the compiler for the
// boot program of a volume. Each flag is an input of the build key.
boot_program_compile_command :: proc(volume: Boot_Volume) -> []string {
	command := make([dynamic]string, context.temp_allocator)
	// The compiler reads the file of a `#load` from the folder of the boot
	// program; the tool names each file from the root of the repository.
	to_root := foundation.path_from_folder_to_root(foundation.SOURCE_FOLDER_BOOT)
	append(
		&command,
		"odin",
		"build",
		foundation.SOURCE_FOLDER_BOOT,
		"-target:freestanding_amd64_win64",
		"-build-mode:obj",
		"-no-entry-point",
		"-default-to-nil-allocator",
		"-disable-red-zone",
		"-o:speed",
		"-vet",
		"-source-code-locations:filename", // No path of the folder of the build in the boot program.
		// The list of the files that the compiler read: the inputs of the
		// build key of the volume.
		"-export-dependencies:json",
		foundation.join("-export-dependencies-file:", boot_volume_dependency_file(volume)),
		foundation.SOURCE_LIBRARY_FLAG,
		foundation.DRIVER_LIBRARY_FLAG,
		foundation.INTERNAL_LIBRARY_FLAG,
		foundation.CUSTOM_ATTRIBUTES_FLAG,
		foundation.join("-define:BOOT_IMAGE=", to_root, signed_image_path(volume.path)),
		foundation.join("-define:SYSTEM_KEY=", to_root, boot_volume_system_key_path(volume)),
		fmt.tprintf("-define:SELF_TEST=%d", volume.self_test),
		foundation.join("-define:KERNEL_MODULE=", to_root, boot_volume_kernel_module_path(volume)),
		foundation.join("-out:", boot_volume_object_path(volume)),
	)
	return command[:]
}

// The assembly file of the boot program: the jump to the kernel.
BOOT_PROGRAM_JUMP_SOURCE :: foundation.SOURCE_FOLDER_BOOT + "/jump.asm"

// The two assembly files of the boot program, and the object of each.
boot_program_jump_command :: proc(volume: Boot_Volume) -> []string {
	command := make([dynamic]string, context.temp_allocator)
	append(&command, "nasm", "-f", "win64", "-o", foundation.join(boot_volume_folder(volume), "/jump.obj"), BOOT_PROGRAM_JUMP_SOURCE)
	return command[:]
}

boot_program_memory_command :: proc(volume: Boot_Volume) -> []string {
	command := make([dynamic]string, context.temp_allocator)
	append(&command, "nasm", "-f", "win64", "-DWIN64", "-o", foundation.join(boot_volume_folder(volume), "/memory.obj"), RUNTIME_MEMORY)
	return command[:]
}

// boot_program_link_command gives the command of the linker with no
// object: the build adds the objects of the folder.
boot_program_link_command :: proc(volume: Boot_Volume) -> [dynamic]string {
	command := make([dynamic]string, context.temp_allocator)
	append(&command, "lld-link", "/subsystem:efi_application", "/entry:efi_main", "/nodefaultlib", foundation.join("/out:", boot_volume_program_path(volume)))
	return command
}

// boot_volume_recorded_outputs gives the files of a volume that a machine
// or a test reads: the volume, its boot image (the test of the measure
// reads its system description), the file that says which key signed it,
// and the variable store of Secure Boot. The build record holds the hash of
// each one. The boot program, its object and the changed kernel in the
// object folder are read only by the build of the volume itself, and by the
// checks that compare two whole builds: as for the object of a module, the
// record does not hold them, and a kept volume does not prove them.
boot_volume_recorded_outputs :: proc(volume: Boot_Volume) -> []string {
	outputs := make([dynamic]string, context.temp_allocator)
	append(&outputs, volume.path, signed_image_path(volume.path), signed_by_file_path(volume.path))
	if volume.with_secure_boot_variables {
		append(&outputs, SECURE_BOOT_VARIABLES)
	}
	return outputs[:]
}

// file_write_with_a_hole_at_its_end writes a file whose last bytes are
// zero without those bytes: it writes up to the last byte that is not zero,
// then gives the file its whole size. The file system stores no block for
// the end, and a read of it gives zero bytes: a reader, QEMU with a raw
// disk too, sees the same bytes as with a whole write, and so does the hash
// of the build record, which reads the content. A boot volume is 64 MiB,
// and its files fill only its start.
file_write_with_a_hole_at_its_end :: proc(path: string, data: []u8) -> bool {
	used := len(data)
	for used > 0 && data[used - 1] == 0 {
		used -= 1
	}
	file, open_error := os.open(path, {.Write, .Create, .Trunc}, os.Permissions_Default_File)
	if open_error != nil {
		fmt.eprintfln("modustool: cannot write %s: %v", path, open_error)
		return false
	}
	written, write_error := os.write(file, data[:used])
	size_error := os.truncate(file, i64(len(data)))
	close_error := os.close(file)
	if write_error != nil || size_error != nil || close_error != nil || written != used {
		fmt.eprintfln("modustool: cannot write %s", path)
		return false
	}
	return true
}

// boot_uses_formula reports whether a boot volume compiles BOOTX64.EFI with
// Formula (formula:pe). True whenever `src/boot/` has been migrated to native
// `.fm` sources, or when opted in via `volume.formula_boot` / `--formula-boot`.
boot_uses_formula :: proc(volume: Boot_Volume) -> bool {
	return volume.formula_boot || build_formula_boot || formula_folder_is_native(foundation.SOURCE_FOLDER_BOOT)
}

// boot_volume_build builds one boot volume in this process: the boot image
// of the volume with its system description and its description signature
// (system_description.odin), the boot program that holds it, and the volume
// file. It writes only files of this volume. The key of the system is there
// before: system_key_write.
boot_volume_build :: proc(volume: Boot_Volume) -> bool {
	seconds :: proc(duration: time.Duration) -> f64 {
		return time.duration_seconds(duration)
	}
	folder := boot_volume_folder(volume)
	step_started := time.tick_now()
	signed_image := signed_image_path(volume.path)
	signed := boot_image_signed_write(volume.image, volume.kernel, signed_image, volume.change, volume.kernel_module_path) or_return
	if signed.kernel_module_path != boot_volume_kernel_module_path(volume) {
		// The build key names the kernel module of the volume by this path.
		fmt.eprintfln("modustool: the kernel module of %s is %s, and the build key expects %s", volume.path, signed.kernel_module_path, boot_volume_kernel_module_path(volume))
		return false
	}
	// The floors of the lists of the image fit in the least machine, with
	// the page tables of the image that runs, whose size is known now.
	start_list_floors_check(volume.image, image_modules_of_entries(signed.module_names), signed.image_pages) or_return
	signed_image_time := time.tick_since(step_started)
	step_started = time.tick_now()
	foundation.reset_folder(folder) or_return
	boot_volume_system_key_write(volume) or_return
	use_formula := boot_uses_formula(volume)
	compile_time: time.Duration
	if use_formula {
		toolchain, problem := formula_toolchain_find()
		if problem != "" {
			fmt.eprintfln("modustool: %s", problem)
			return false
		}
		formula_boot_program_build(toolchain, volume, release = true) or_return
		compile_time = time.tick_since(step_started)
		step_started = time.tick_now()
	} else {
		foundation.run(boot_program_compile_command(volume)) or_return
		compile_time = time.tick_since(step_started)
		step_started = time.tick_now()
		foundation.run(boot_program_jump_command(volume)) or_return
		foundation.run(boot_program_memory_command(volume)) or_return
		objects := foundation.files_with_suffix(folder, ".obj") or_return
		link := boot_program_link_command(volume)
		append(&link, ..objects)
		foundation.run(link[:]) or_return
	}
	process_path := boot_volume_program_path(volume)
	if volume.firmware_signature != .None {
		boot_program_sign(volume.firmware_signature, process_path, boot_volume_signed_program_path(volume)) or_return
		process_path = boot_volume_signed_program_path(volume)
	}
	if volume.with_secure_boot_variables {
		secure_boot_variables_write() or_return
	}
	link_time := time.tick_since(step_started)
	step_started = time.tick_now()
	process := foundation.read_file(process_path) or_return
	// The debug image is a file of its own beside the boot program: the boot
	// program and the boot image are the same bytes with and without it.
	debug_image := foundation.read_file(DEBUG_IMAGE) or_return
	files := make([]Volume_File, 2, context.temp_allocator)
	files[0] = {
		path = BOOT_PROGRAM_PATH,
		data = process,
	}
	files[1] = {
		path = DEBUG_IMAGE_VOLUME_PATH,
		data = debug_image,
	}
	volume_bytes, fits := volume_encode(files, context.temp_allocator)
	if !fits {
		fmt.eprintln("modustool: the boot program and the debug image do not fit in the boot volume")
		return false
	}
	file_write_with_a_hole_at_its_end(volume.path, volume_bytes) or_return
	// Beside the volume: which key signed it. A volume that the test keys
	// signed is for a test machine only.
	signed_by := signed.signed_by_test_key ? SIGNED_BY_TEST_KEY_TEXT : SIGNED_BY_PUBLISHER_KEY_TEXT
	if write_err := os.write_entire_file(signed_by_file_path(volume.path), signed_by); write_err != nil {
		fmt.eprintfln("modustool: cannot write %s: %v", signed_by_file_path(volume.path), write_err)
		return false
	}
	write_time := time.tick_since(step_started)
	fmt.printfln("modustool: measure: the build of the boot volume %s: the signed boot image %.2f s, the compiler of the boot program %.2f s, the assembler, the link and the firmware signature %.2f s, the volume file %.2f s", boot_volume_name(volume.path), seconds(signed_image_time), seconds(compile_time), seconds(link_time), seconds(write_time))
	return true
}

// main_boot_volume_build builds the main boot volume in this process, with
// no build record read: the checks that compare two builds run the compiler
// of the boot program again (repeat.odin).
main_boot_volume_build :: proc() -> bool {
	foundation.make_folder(BOOT_OBJECT_FOLDER) or_return
	system_key_write() or_return
	for volume in boot_volumes() {
		if volume.path == BOOT_VOLUME {
			return boot_volume_build(volume)
		}
	}
	return false
}

// volume_arguments_parse reads the arguments of `modustool volume`:
// `<name> [speed|none] [--formula-boot]`. Unknown options or duplicate flags
// are refused.
volume_arguments_parse :: proc(args: []string) -> (name: string, optimization: Optimization_Mode, formula_boot: bool, ok: bool) {
	if len(args) < 1 || len(args) > 3 {
		return "", .Speed, false, false
	}
	if args[0] == "" || strings.has_prefix(args[0], "-") {
		return "", .Speed, false, false
	}
	name = args[0]
	optimization = .Speed
	has_optimization := false
	for argument in args[1:] {
		if argument == BUILD_FORMULA_BOOT_FLAG {
			if formula_boot {
				return "", .Speed, false, false
			}
			formula_boot = true
			continue
		}
		if has_optimization {
			return "", .Speed, false, false
		}
		mode_ok: bool
		optimization, mode_ok = optimization_mode_of_argument(argument)
		if !mode_ok {
			return "", .Speed, false, false
		}
		has_optimization = true
	}
	return name, optimization, formula_boot, true
}

// The command volume: build one boot volume in this process. The build
// runs it for each volume that it must build; a developer can run it to
// see the errors of one volume alone, after a build wrote the modules, the
// boot images and the public key of the system.
run_volume :: proc(args: []string) -> int {
	if name, optimization, formula_boot, parsed := volume_arguments_parse(args); parsed {
		for volume in boot_volumes() {
			if boot_volume_name(volume.path) == name {
				// The process that leads the build said which key signs.
				signing_key_said = true
				build_optimization_mode = optimization
				build_formula_boot = formula_boot
				return boot_volume_build(volume) ? 0 : foundation.EXIT_FAILURE
			}
		}
	}
	fmt.eprintfln("modustool: volume <name> [speed|none] [%s]; the names: %s", BUILD_FORMULA_BOOT_FLAG, boot_volume_names())
	return foundation.EXIT_USAGE
}

// What the build keys of all the volumes of one build share: read one time,
// after the modules and the boot images were written and before the first
// volume process starts.
Boot_Volume_Shared_Inputs :: struct {
	tool_identity: blake3.Hash,
	// The host programs that build and sign, and the values of the environment
	// that the build of a volume reads.
	settings:      []string,
	// The outputs of the earlier steps of the build that a volume reads:
	// each boot image, the debug image, each kernel, the public key of the
	// system. A file that cannot be read is not in the list.
	built_files:   []Record_Output,
}

// boot_volume_shared_inputs_read hashes each built file that a volume of
// the table reads, one time for all the volumes.
boot_volume_shared_inputs_read :: proc(volumes: []Boot_Volume) -> Boot_Volume_Shared_Inputs {
	paths := make([dynamic]string, context.temp_allocator)
	append(&paths, DEBUG_IMAGE, SYSTEM_KEY_FILE)
	for volume in volumes {
		for path in ([]string{volume.image, foundation.module_path(volume.kernel)}) {
			known := false
			for earlier in paths {
				known = known || earlier == path
			}
			if !known {
				append(&paths, path)
			}
		}
	}
	contents := file_contents_read_in_parallel(paths[:], context.temp_allocator)
	built_files := make([dynamic]Record_Output, context.temp_allocator)
	for path, index in paths {
		if contents[index].readable {
			append(&built_files, Record_Output{path = path, hash = contents[index].hash})
		}
	}
	settings := make([dynamic]string, context.temp_allocator)
	append(&settings, ..build_inputs.volume_programs[:])
	append(&settings, foundation.join("OVMF_FULL_VARS=", os.get_env("OVMF_FULL_VARS", context.temp_allocator)))
	return {tool_identity = build_inputs.tool_identity, settings = settings[:], built_files = built_files[:]}
}

// boot_volume_key_inputs gives the inputs of the build key of one volume:
// the boot image of the build that it is made from, its kernel, the debug
// image and the public key of the system as they are now, each command of
// its build with each flag, what the volume is (its self test, its change,
// its firmware signature), the assembly files, the test keys, the host programs
// that build and sign, the tool, and the sources of the boot program (the
// list of its compiler). ok is false when a built file cannot be read.
boot_volume_key_inputs :: proc(volume: Boot_Volume, shared: Boot_Volume_Shared_Inputs, source_files, load_files: []string, optimization: Optimization_Mode = build_optimization_mode) -> (inputs: Build_Key_Inputs, ok: bool) {
	settings := make([dynamic]string, context.temp_allocator)
	append(&settings, ..shared.settings)
	append(&settings, "optimization", optimization_mode_argument(optimization))
	if boot_uses_formula(volume) {
		append(&settings, "boot compiler", "formula")
		toolchain, problem := formula_toolchain_find()
		if problem == "" {
			append(&settings, ..formula_boot_compile_command(toolchain, volume, release = true))
		} else {
			append(&settings, ..formula_boot_compile_command({compiler_path = "formula"}, volume, release = true))
		}
	} else {
		append(&settings, "the compiler")
		append(&settings, ..boot_program_compile_command(volume))
		append(&settings, "the assembler")
		append(&settings, ..boot_program_jump_command(volume))
		append(&settings, ..boot_program_memory_command(volume))
		append(&settings, "the linker")
		link := boot_program_link_command(volume)
		append(&settings, ..link[:])
	}
	append(&settings, "the volume", volume.path, volume.image, volume.kernel)
	append(&settings, fmt.tprintf("self test %d", volume.self_test))
	append(&settings, fmt.tprintf("change %v", volume.change))
	append(&settings, fmt.tprintf("key number raised %d", volume.key_number_raised))
	append(&settings, fmt.tprintf("firmware signature %v", volume.firmware_signature))
	append(&settings, volume.with_secure_boot_variables ? "with the variable store of Secure Boot" : "with no variable store")
	fixed_files := make([dynamic]string, context.temp_allocator)
	append(&fixed_files, BOOT_PROGRAM_JUMP_SOURCE, RUNTIME_MEMORY, TEST_SIGNING_KEY_FILE)
	if volume.firmware_signature != .None || volume.with_secure_boot_variables {
		append(&fixed_files, TEST_FIRMWARE_SIGNING_KEY_FILE, TEST_FIRMWARE_CERTIFICATE_FILE)
	}
	built_files := make([dynamic]Record_Output, context.temp_allocator)
	for path in ([]string{volume.image, foundation.module_path(volume.kernel), DEBUG_IMAGE, SYSTEM_KEY_FILE}) {
		found := false
		for file in shared.built_files {
			if file.path == path {
				append(&built_files, file)
				found = true
				break
			}
		}
		if !found {
			return {}, false
		}
	}
	inputs = {
		subject            = foundation.join("boot volume ", boot_volume_name(volume.path)),
		tool_identity      = shared.tool_identity,
		settings           = settings[:],
		fixed_files        = fixed_files[:],
		hashed_built_files = built_files[:],
		source_files       = source_files,
		load_files         = load_files,
	}
	return inputs, true
}

// The refusal to keep a volume that the signing key of the publisher of
// the system signs: the tool never hashes that key, so it cannot prove the
// inputs of such a volume.
SIGNING_KEY_REASON :: "the signing key of the publisher of the system signs: its volumes are never kept"

// boot_volumes_kept says, for each volume of a list, if its files are
// those of this build with no build: its record has the build key of its
// inputs as they are now, and each output is there with its recorded hash.
// The outputs of all the volumes whose key is the same are read and hashed
// at once, on several threads: a volume is 64 MiB, and one volume after the
// other costs the hash of each one on one thread. reasons says why a volume
// is built.
boot_volumes_kept :: proc(volumes: []Boot_Volume, shared: Boot_Volume_Shared_Inputs) -> (kept: []bool, reasons: []string) {
	kept = make([]bool, len(volumes), context.temp_allocator)
	reasons = make([]string, len(volumes), context.temp_allocator)
	refusal := ""
	switch {
	case build_whole:
		refusal = "a whole build"
	case build_inputs.table == nil || !build_inputs.usable:
		refusal = "a source of the tool cannot be read"
	case os.get_env(SIGNING_KEY_VARIABLE, context.temp_allocator) != "":
		refusal = SIGNING_KEY_REASON
	}
	if refusal != "" {
		for &reason in reasons {
			reason = refusal
		}
		return
	}
	// The volumes whose record has the key of now, and the paths of their
	// outputs, in the order of the volumes.
	records := make([]Build_Record, len(volumes), context.temp_allocator)
	paths := make([dynamic]string, context.temp_allocator)
	for volume, index in volumes {
		inputs, readable := boot_volume_key_inputs(volume, shared, nil, nil)
		if !readable {
			reasons[index] = "an input cannot be read"
			continue
		}
		records[index], kept[index], reasons[index] = recorded_build_has_its_key(boot_volume_record_path(volume), inputs, build_inputs.table, build_optimization_mode)
		if kept[index] && !record_names_each_output(records[index], boot_volume_recorded_outputs(volume)) {
			kept[index] = false
			reasons[index] = OUTPUT_CHANGED_REASON
		}
		if kept[index] {
			for output in records[index].outputs {
				append(&paths, output.path)
			}
		}
	}
	contents := file_contents_read_in_parallel(paths[:], context.temp_allocator)
	first := 0
	for index in 0 ..< len(volumes) {
		if !kept[index] {
			continue
		}
		count := len(records[index].outputs)
		if !record_outputs_have_their_hashes(records[index], contents[first:][:count]) {
			kept[index] = false
			reasons[index] = OUTPUT_CHANGED_REASON
		}
		first += count
	}
	return
}

// boot_volume_record_write writes the build record of a volume that was
// just built. output_contents is what the caller read of the recorded
// outputs of the volume, in their order. With no list of the compiler,
// with an input that changed during the build, or with the signing key of
// the publisher of the system, it writes none.
boot_volume_record_write :: proc(volume: Boot_Volume, shared: Boot_Volume_Shared_Inputs, output_contents: []File_Content) -> bool {
	record_path := boot_volume_record_path(volume)
	_ = os.remove(record_path)
	if build_inputs.table == nil || !build_inputs.usable || os.get_env(SIGNING_KEY_VARIABLE, context.temp_allocator) != "" {
		return false
	}
	source_files, load_files, listed := dependency_list_read(boot_volume_dependency_file(volume))
	if !listed {
		return false
	}
	// The files of `#load` are outputs of this build: the key holds them as
	// built files.
	inputs, readable := boot_volume_key_inputs(volume, shared, paths_outside_the_build_folder(source_files), paths_outside_the_build_folder(load_files))
	if !readable {
		return false
	}
	key, complete := build_key(inputs, build_inputs.table, true)
	if !complete {
		return false
	}
	return build_record_write_of_contents(record_path, key, boot_volume_recorded_outputs(volume), output_contents, inputs.source_files, inputs.load_files, build_optimization_mode)
}

// The boot volumes that this process built or kept in its last build: a
// machine starts only from one of them. A volume that the command did not
// ask for can be the volume of older sources.
// The parts of the test read it at once, and the part of the release image
// adds its disk: the lock holds each read and each change.
boot_volumes_ready: [dynamic]string
boot_volumes_ready_lock: sync.Mutex

boot_volumes_ready_forget :: proc() {
	sync.mutex_lock(&boot_volumes_ready_lock)
	defer sync.mutex_unlock(&boot_volumes_ready_lock)
	for path in boot_volumes_ready {
		delete(path)
	}
	delete(boot_volumes_ready)
	boot_volumes_ready = nil
}

boot_volume_ready_note :: proc(path: string) {
	sync.mutex_lock(&boot_volumes_ready_lock)
	defer sync.mutex_unlock(&boot_volumes_ready_lock)
	if !boot_volume_is_ready_with_the_lock(path) {
		append(&boot_volumes_ready, strings.clone(path))
	}
}

boot_volume_is_ready :: proc(path: string) -> bool {
	sync.mutex_lock(&boot_volumes_ready_lock)
	defer sync.mutex_unlock(&boot_volumes_ready_lock)
	return boot_volume_is_ready_with_the_lock(path)
}

@(private = "file")
boot_volume_is_ready_with_the_lock :: proc(path: string) -> bool {
	for ready in boot_volumes_ready {
		if ready == path {
			return true
		}
	}
	return false
}

// The most volume processes at once when the command gives no count. Each
// volume process runs one compiler with `-o:speed` on a boot program that
// holds a boot image of 11 MB and a kernel, and holds the volume of 64 MiB
// in its own memory; the compiler also starts its own threads for the
// packages of the boot program. The work of one process is mostly on one
// thread (the one LLVM module that holds the image), so one process for
// each processor is the right count on a small host; the bound keeps the
// memory of all the processes under a few gigabytes on a large one.
MOST_BOOT_VOLUME_HOST_PROCESSES :: 8

// boot_volume_host_processes gives the count of volume processes at once: the
// count of `build <host_processes>`, or the count of the processors, at most
// MOST_BOOT_VOLUME_HOST_PROCESSES.
boot_volume_host_processes :: proc(volume_count: int, asked: int, processors: int) -> int {
	host_processes := asked
	if host_processes <= 0 {
		host_processes = min(processors, MOST_BOOT_VOLUME_HOST_PROCESSES)
	}
	return max(1, min(host_processes, volume_count))
}

// The names of the built volumes that the line of the kept volumes prints.
BUILT_VOLUME_NAMES_MOST :: 19

// boot_volumes_build builds or keeps each boot volume that a command
// needs. needed_paths names them by their paths; nil is every volume. A
// volume whose build record has the build key of its inputs, and whose
// outputs have their recorded hashes, is kept: it starts no process. The
// others are built at the same time, each in its own process.
boot_volumes_build :: proc(needed_paths: []string) -> bool {
	boot_volumes_ready_forget()
	foundation.make_folder(BOOT_OBJECT_FOLDER) or_return
	// Every boot program loads this file: it is written before the first
	// volume process starts, and no volume process writes it.
	system_key_write() or_return
	all := boot_volumes()
	needed := make([dynamic]Boot_Volume, context.temp_allocator)
	if needed_paths == nil {
		append(&needed, ..all)
	} else {
		for path in needed_paths {
			found := false
			for volume in all {
				if volume.path == path {
					append(&needed, volume)
					found = true
				}
			}
			if !found {
				fmt.eprintfln("modustool: %s is not a boot volume of the build", path)
				return false
			}
		}
	}
	checks_started := time.tick_now()
	shared := boot_volume_shared_inputs_read(needed[:])
	to_build := make([dynamic]Boot_Volume, context.temp_allocator)
	built_names := strings.builder_make(context.temp_allocator)
	kept_count := 0
	kept, reasons := boot_volumes_kept(needed[:], shared)
	for volume, index in needed {
		if kept[index] {
			kept_count += 1
			boot_volume_ready_note(volume.path)
			continue
		}
		append(&to_build, volume)
		if len(to_build) <= BUILT_VOLUME_NAMES_MOST {
			fmt.sbprintf(&built_names, "%s%s (%s)", len(to_build) > 1 ? ", " : "", boot_volume_name(volume.path), reasons[index])
		}
		// The record of the last build does not stay beside files that a
		// build is about to change.
		_ = os.remove(boot_volume_record_path(volume))
	}
	build_measure_step("the checks of the build records of the boot volumes, with the hash of each kept volume", checks_started)
	not_needed := len(all) - len(needed)
	not_needed_text := not_needed > 0 ? fmt.tprintf("; %d not needed by this command, and not checked", not_needed) : ""
	if len(to_build) == 0 {
		fmt.printfln("modustool: %d of %d boot volumes kept: the inputs of each one are the same, and its files have their recorded hashes%s", kept_count, len(all), not_needed_text)
	} else if kept_count > 0 || not_needed > 0 || !build_whole {
		fmt.printfln("modustool: %d of %d boot volumes kept, %d built: %s%s", kept_count, len(all), len(to_build), strings.to_string(built_names), not_needed_text)
	}
	build_measure.volumes_kept = kept_count
	build_measure.volumes_not_needed = not_needed
	if len(to_build) == 0 {
		return true
	}
	any_formula_boot := build_formula_boot || formula_folder_is_native(foundation.SOURCE_FOLDER_BOOT)
	for volume in to_build {
		any_formula_boot = any_formula_boot || volume.formula_boot
	}
	if any_formula_boot {
		toolchain, problem := formula_toolchain_find()
		if problem != "" {
			fmt.eprintfln("modustool: %s", problem)
			return false
		}
		formula_boot_prepare(toolchain) or_return
	}
	// The binary of this process, not its first argument (parallel_build.odin).
	tool_path := foundation.tool_executable_path() or_return
	commands := make([][]string, len(to_build), context.temp_allocator)
	for volume, place in to_build {
		use_formula := boot_uses_formula(volume)
		command := make([dynamic]string, context.temp_allocator)
		append(&command, tool_path, "volume", boot_volume_name(volume.path), optimization_mode_argument(build_optimization_mode))
		if use_formula {
			append(&command, BUILD_FORMULA_BOOT_FLAG)
		}
		commands[place] = command[:]
	}
	host_processes := boot_volume_host_processes(len(to_build), module_build_host_processes, os.get_processor_core_count())
	build_measure.volume_host_processes = host_processes
	outcomes := foundation.build_host_processes_run(commands, host_processes, context.temp_allocator)
	defer {
		for outcome in outcomes {
			delete(outcome.output)
		}
	}
	failed := false
	not_started := 0
	for volume, place in to_build {
		outcome := outcomes[place]
		if len(outcome.output) > 0 {
			os.write(os.stdout, outcome.output)
		}
		if !outcome.started {
			not_started += 1
		} else if !outcome.success {
			fmt.eprintfln("modustool: the build of the boot volume %s failed", boot_volume_name(volume.path))
			failed = true
		}
	}
	if failed || not_started > 0 {
		fmt.eprintfln("modustool: %d of %d boot volumes did not start, because a volume failed", not_started, len(to_build))
		return false
	}
	writes_started := time.tick_now()
	// The recorded outputs of all the built volumes are read and hashed at
	// once, on several threads.
	output_paths := make([dynamic]string, context.temp_allocator)
	for volume in to_build {
		append(&output_paths, ..boot_volume_recorded_outputs(volume))
	}
	output_contents := file_contents_read_in_parallel(output_paths[:], context.temp_allocator)
	first_output := 0
	for volume, place in to_build {
		build_measure.volumes_built += 1
		append(&build_measure.volume_times, Build_Step_Time{name = strings.clone(boot_volume_name(volume.path)), duration = outcomes[place].duration})
		output_count := len(boot_volume_recorded_outputs(volume))
		volume_contents := output_contents[first_output:][:output_count]
		first_output += output_count
		if !boot_volume_record_write(volume, shared, volume_contents) && build_inputs.usable && os.get_env(SIGNING_KEY_VARIABLE, context.temp_allocator) == "" {
			fmt.printfln("modustool: no build record for the boot volume %s: the compiler gave no list of its files, or an input changed during the build; the next build builds it again", boot_volume_name(volume.path))
		}
		// The volume is the volume of this build, with or without a record.
		boot_volume_ready_note(volume.path)
	}
	build_measure_step("the build records of the built boot volumes, with the hash of each volume", writes_started)
	return true
}

// The boot volumes of one command that starts a machine outside the
// machine test, whose parts have their volumes in test_parts
// (test_parts.odin). procedures names each procedure of the tool that
// starts a machine of the command: a host test reads the sources and checks
// that each volume that such a procedure names is in volumes
// (boot_volumes_test.odin).
Volumes_Of_Part :: struct {
	part:       string,
	procedures: []string,
	volumes:    []string, // The paths of the volumes.
}

// The other commands that start a machine, and their volumes. Each form
// of `measure` boots the volume of a measure run, but `measure shortage`,
// which boots the volume of the shortage of frames. `screenshots` takes
// the machine test from the check of the flake: its row names the volume of
// the measure runs that it starts on the host.
MEASURE_COMMAND :: "measure"
MEASURE_SHORTAGE_COMMAND :: "measure shortage"
RUN_CONSOLE_COMMAND :: "run --console"
command_volumes := [?]Volumes_Of_Part {
	{part = "run", procedures = {"run_machine", "remote_display_run"}, volumes = {BOOT_VOLUME}},
	{part = RUN_CONSOLE_COMMAND, procedures = {"console_machine_run"}, volumes = {BOOT_VOLUME_CONSOLE}},
	{part = MEASURE_COMMAND, procedures = {"run_measure", "measure_windows", "measure_process_run"}, volumes = {BOOT_VOLUME_MEASURE}},
	{part = MEASURE_SHORTAGE_COMMAND, procedures = {"shortage_tests_run"}, volumes = {BOOT_VOLUME_SHORTAGE}},
	{part = "screenshots", procedures = {"measure_runs_of_the_record", "measure_process_run"}, volumes = {BOOT_VOLUME_MEASURE}},
	{part = "film", procedures = {"run_film"}, volumes = {BOOT_VOLUME}},
	// No machine: the build of the main volume gives the module files whose
	// fact templates the check of the fact waits reads.
	{part = "fact_waits", procedures = {"run_fact_waits"}, volumes = {BOOT_VOLUME}},
	{part = OPERATION_REPLAY_COMMAND, procedures = {"operation_sequences_replay"}, volumes = {BOOT_VOLUME_OPERATION_SEQUENCES}},
	{part = OPERATION_FUZZING_COMMAND, procedures = {"operation_fuzzing_run"}, volumes = {BOOT_VOLUME_OPERATION_FUZZING}},
	{part = OPERATION_REGRESSION_COMMAND, procedures = {"operation_regression_add"}, volumes = {BOOT_VOLUME_OPERATION_SEQUENCES}},
	{part = "boot-snapshot", procedures = {"boot_snapshot_capture"}, volumes = {BOOT_VOLUME}},
}

// boot_volumes_of_command gives the volumes that a command of
// command_volumes boots; nil, every volume, for a command with no row.
boot_volumes_of_command :: proc(command: string) -> []string {
	for &row in command_volumes {
		if row.part == command {
			return row.volumes
		}
	}
	return nil
}

// The exit status of QEMU when the kernel stops the machine with code 0.
MACHINE_STOP_OK :: 1

// A test of the kernel on itself (boot_info.Self_Test): the kernel does one
// thing that the processor must refuse. For a test of the page tables, the
// processor refuses, and the kernel reports the fault and stops the machine
// with code 2. For the register trial, the kernel goes on after the
// refusal, says so, and stops the machine with code 0.
Self_Test :: struct {
	number:  int, // boot_info.Self_Test.
	does:    string,
	reports: []string, // Parts of the report of the fault, or the line of the kernel after the refusal.
	stop:    int, // The status of QEMU at the stop of the machine.
}

MACHINE_STOP_FAULT :: 2 << 1 | 1 // The status of QEMU for the code 2.

self_tests := [?]Self_Test {
	{1, "use more than the kernel stack", {" vector 8 ", ": the kernel stack of the processor is full"}, MACHINE_STOP_FAULT},
	{2, "write to the code of the kernel", {" vector 14 ", ": write to a read-only page"}, MACHINE_STOP_FAULT},
	{3, "write to the code of the kernel through the direct map", {" vector 14 ", ": write to a read-only page"}, MACHINE_STOP_FAULT},
	{4, "execute the data of the kernel", {" vector 14 ", ": execute of a page that is not code"}, MACHINE_STOP_FAULT},
	{5, "read the memory of a process outside a copy", {" vector 14 ", ": the kernel used memory of a process outside a copy"}, MACHINE_STOP_FAULT},
	{6, "execute the code of a process", {" vector 14 ", ": the kernel executed memory of a process"}, MACHINE_STOP_FAULT},
	// The way back from a register that the processor refuses
	// (src/modulus/register_trial.odin): the kernel writes an address that is
	// not canonical to the gs base of a process, IA32_KERNEL_GS_BASE.
	{7, "write an address that is not canonical to a register in a register trial", {"kernel: self test: the processor refused the write to the register 00000000c0000102 in a register trial, and the kernel went on after it: as it must"}, MACHINE_STOP_OK},
}

BOOT_OBJECT_FOLDER :: foundation.BUILD_FOLDER + "/boot"

// The boot program of the main boot volume, and its object: each boot
// volume has its own object folder (boot_volumes.odin).
BOOT_PROGRAM :: BOOT_OBJECT_FOLDER + "/" + MAIN_BOOT_VOLUME_NAME + "/" + BOOT_PROGRAM_FILE_NAME

BOOT_PROGRAM_OBJECT :: BOOT_OBJECT_FOLDER + "/" + MAIN_BOOT_VOLUME_NAME + "/" + BOOT_PROGRAM_OBJECT_FILE_NAME

BOOT_VOLUME :: foundation.BUILD_FOLDER + "/boot_volume.img"

BOOT_VOLUME_FAILS :: foundation.BUILD_FOLDER + "/boot_volume_fails.img"

BOOT_VOLUME_SHORTAGE :: foundation.BUILD_FOLDER + "/boot_volume_shortage.img"

// The volume of the test of the rescue: its start list names a console
// that does not exist (start_lists.odin).
BOOT_VOLUME_MISSING_CONSOLE :: foundation.BUILD_FOLDER + "/boot_volume_missing_console.img"

// The volume of the test of the plan of principal 0 and of the audit of
// the collector (plan_and_audit_scenario.odin).
BOOT_VOLUME_PLAN_AND_AUDIT :: foundation.BUILD_FOLDER + "/boot_volume_plan_and_audit.img"

BOOT_VOLUME_MEASURE :: foundation.BUILD_FOLDER + "/boot_volume_measure.img" // The boot image of a measure run: `modustool measure`.

BOOT_VOLUME_WITHOUT_RETURN_CHECK :: foundation.BUILD_FOLDER + "/boot_volume_without_return_check.img" // The kernel kernel_without_return_check: one machine of `test return_fault` only.

// The machine of the operation sequences (operation_sequences.odin), with
// the kernel that ships.
BOOT_VOLUME_OPERATION_SEQUENCES :: foundation.BUILD_FOLDER + "/boot_volume_operation_sequences.img"

// The machine of `fuzz operations`: the image of the operation sequences on
// the counted kernel (src/md/infrastructure/kernel_fuzzing.md).
BOOT_VOLUME_OPERATION_FUZZING :: foundation.BUILD_FOLDER + "/boot_volume_operation_fuzzing.img"

BOOT_VOLUME_SELF_TEST :: foundation.BUILD_FOLDER + "/boot_volume_self_test_%d.img"

// The volumes of `test trusted_boot` (trusted_boot_scenario.odin): one byte
// of a module changed after the system description was made; one bit of the
// description signature changed; one byte of a module changed before it was
// made (another system, signed, measured).
BOOT_VOLUME_CHANGED_MODULE :: foundation.BUILD_FOLDER + "/boot_volume_changed_module.img"

BOOT_VOLUME_WRONG_SIGNATURE :: foundation.BUILD_FOLDER + "/boot_volume_wrong_signature.img"

BOOT_VOLUME_OTHER_SYSTEM :: foundation.BUILD_FOLDER + "/boot_volume_other_system.img"

// More volumes that the boot program must refuse: one byte of the kernel
// changed; no system description; an entry that states another hash.
BOOT_VOLUME_CHANGED_KERNEL :: foundation.BUILD_FOLDER + "/boot_volume_changed_kernel.img"

BOOT_VOLUME_WITHOUT_DESCRIPTION :: foundation.BUILD_FOLDER + "/boot_volume_without_description.img"

BOOT_VOLUME_STATED_HASH :: foundation.BUILD_FOLDER + "/boot_volume_stated_hash.img"

// A volume that the boot program cannot start: its kernel asks more memory
// than the machine has (Image_Change.kernel_memory_raised).
BOOT_VOLUME_KERNEL_MEMORY_RAISED :: foundation.BUILD_FOLDER + "/boot_volume_kernel_memory_raised.img"

// The boot program signed for Secure Boot, and the same with one byte
// changed after the signature (secure_boot.odin).
BOOT_VOLUME_SECURE_BOOT :: foundation.BUILD_FOLDER + "/boot_volume_secure_boot.img"

BOOT_VOLUME_SECURE_BOOT_CHANGED :: foundation.BUILD_FOLDER + "/boot_volume_secure_boot_changed.img"

// The volumes of the TPM floors, signed for Secure Boot: a newer system (a
// security version one above the repository), and a newer system whose
// boot program has a newer key (a key number one above too).
BOOT_VOLUME_NEWER_SYSTEM :: foundation.BUILD_FOLDER + "/boot_volume_newer_system.img"

BOOT_VOLUME_NEWER_KEY :: foundation.BUILD_FOLDER + "/boot_volume_newer_key.img"

// The desktop-free console boot volume for QEMU (`modustool run --console`).
BOOT_VOLUME_CONSOLE :: foundation.BUILD_FOLDER + "/boot_volume_console.img"

// The path where the firmware looks for the boot program of a disk.
BOOT_PROGRAM_PATH :: "EFI/BOOT/BOOTX64.EFI"

DATA_DISK_SIZE :: 64 << 20

// The command `fuzz operations`, as the table of the volumes of the
// commands names it.
OPERATION_FUZZING_COMMAND :: "operation_fuzzing"

// The command `fuzz replay operations`, as the table of the volumes of the
// commands names it.
OPERATION_REPLAY_COMMAND :: "operation_replay"

// The command `fuzz regression operations`, as the table of the volumes of
// the commands names it: a regression input holds the answers of the kernel
// that ships.
OPERATION_REGRESSION_COMMAND :: "operation_regression"

// boot_volume_counts_kernel_edges says if the kernel of a volume of the
// table is a counted kernel.
boot_volume_counts_kernel_edges :: proc(path: string) -> bool {
	for volume in boot_volumes() {
		if volume.path != path {
			continue
		}
		for row in foundation.module_descriptions() {
			if row.name == volume.kernel {
				return foundation.module_counts_kernel_edges(row)
			}
		}
	}
	return false
}

// The module that the volumes of machines 1 and 5 change: the root service
// starts it at each boot: with no check, the machine runs it.
CHANGED_MODULE :: "console"

// The module that the volume of machine 7 changes: no process of that
// machine loads it.
OTHER_SYSTEM_MODULE :: "lonely"
