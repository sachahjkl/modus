// The self-hosting check of the tool, `modustool self-host`
// (src/md/features/bootstrap.md, "Self-hosting of the tool"): the tool
// compiles tools/modustool into stage1/modustool with deterministic flags,
// stage1/modustool compiles the same source into stage2/modustool, and the
// check compares the BLAKE3 hashes of both binaries or names the first
// different byte.
package build

import "core:fmt"
import "core:os"
import "core:strings"
import "core:time"
import "modus:contract/blake3"
import "modustool:foundation"

// Default staging directory under build/ for two-stage self-hosting builds.
SELF_HOST_DEFAULT_STAGING_FOLDER :: foundation.BUILD_FOLDER + "/self_host"
SELF_HOST_USAGE :: "modustool: self-host [--staging-dir <folder>] [--emit-binary <path>]"

// Deterministic flags appended to TOOL_COMPILE_COMMAND so that two builds in
// distinct staging directories emit identical bytes with no embedded directory
// paths, thread-order variation, or linker build identifiers.
TOOL_SELF_HOST_DETERMINISTIC_FLAGS :: [?]string {
	TOOL_NEVER_BUILDS_ITSELF_FLAG,
	"-source-code-locations:filename",
	"-use-single-module",
	"-extra-linker-flags:-Wl,--build-id=none",
}

// Closed set of outcomes from comparing two self-hosted binary outputs.
Self_Host_Comparison_Status :: enum u8 {
	Equal         = 1,
	Empty_Binary  = 2,
	Byte_Mismatch = 3,
	Size_Mismatch = 4,
}

// Result of comparing stage1 and stage2 binaries byte for byte.
Self_Host_Binary_Comparison :: struct {
	status:                      Self_Host_Comparison_Status,
	equal:                       bool,
	stage_one_hash:              blake3.Hash,
	stage_two_hash:              blake3.Hash,
	stage_one_size:              int,
	stage_two_size:              int,
	first_diverging_byte_offset: int,
	stage_one_byte:              u8,
	stage_two_byte:              u8,
	has_byte_values:             bool,
}

// Configuration options for running the two-stage modustool self-hosting check.
Self_Host_Options :: struct {
	repository_root:   string, // Defaults to "." when empty.
	staging_directory: string, // Defaults to SELF_HOST_DEFAULT_STAGING_FOLDER when empty.
	source_folder:     string, // Defaults to foundation.TOOL_SOURCE_FOLDER when empty.
	binary_name:       string, // Defaults to "modustool" when empty.
	extra_flags:       []string,
}

// Complete report produced by bootstrap_self_host_modustool.
Self_Host_Report :: struct {
	ok:                      bool,
	stage_one_binary_path:   string,
	stage_two_binary_path:   string,
	stage_one_elapsed:       time.Duration,
	stage_two_elapsed:       time.Duration,
	total_elapsed:           time.Duration,
	comparison:              Self_Host_Binary_Comparison,
	failure_message:         string,
}

// bootstrap_hash_is_zero reports whether every byte of digest is zero.
bootstrap_hash_is_zero :: proc "contextless" (digest: blake3.Hash) -> bool {
	for value in digest {
		if value != 0 {
			return false
		}
	}
	return true
}

// bootstrap_compare_stage_binaries computes BLAKE3 hashes of both stage binaries
// and verifies exact byte equality. When they differ, first_diverging_byte_offset
// holds the exact 0-based byte index where the two outputs first diverge.
bootstrap_compare_stage_binaries :: proc(stage_one_bytes, stage_two_bytes: []u8) -> Self_Host_Binary_Comparison {
	result := Self_Host_Binary_Comparison {
		stage_one_hash              = blake3.hash(stage_one_bytes),
		stage_two_hash              = blake3.hash(stage_two_bytes),
		stage_one_size              = len(stage_one_bytes),
		stage_two_size              = len(stage_two_bytes),
		first_diverging_byte_offset = -1,
	}
	if len(stage_one_bytes) == 0 || len(stage_two_bytes) == 0 {
		result.status = .Empty_Binary
		result.first_diverging_byte_offset = 0
		return result
	}
	shared_length := min(len(stage_one_bytes), len(stage_two_bytes))
	for offset in 0 ..< shared_length {
		if stage_one_bytes[offset] != stage_two_bytes[offset] {
			result.status = .Byte_Mismatch
			result.first_diverging_byte_offset = offset
			result.stage_one_byte = stage_one_bytes[offset]
			result.stage_two_byte = stage_two_bytes[offset]
			result.has_byte_values = true
			return result
		}
	}
	if len(stage_one_bytes) != len(stage_two_bytes) {
		result.status = .Size_Mismatch
		result.first_diverging_byte_offset = shared_length
		return result
	}
	if result.stage_one_hash != result.stage_two_hash {
		result.status = .Byte_Mismatch
		result.first_diverging_byte_offset = 0
		return result
	}
	result.status = .Equal
	result.equal = true
	return result
}

// bootstrap_self_host_compile_command constructs the deterministic `odin build`
// command line shared identically by both Stage 1 and Stage 2 builds.
bootstrap_self_host_compile_command :: proc(output_path: string, source_folder := foundation.TOOL_SOURCE_FOLDER, extra_flags: []string = nil, allocator := context.temp_allocator) -> []string {
	command := make([dynamic]string, allocator)
	if source_folder == foundation.TOOL_SOURCE_FOLDER {
		base := TOOL_COMPILE_COMMAND
		append(&command, ..base[:])
	} else {
		append(
			&command,
			"odin",
			"build",
			source_folder,
			"-vet",
			foundation.SOURCE_LIBRARY_FLAG,
			foundation.DRIVER_LIBRARY_FLAG,
			foundation.LEX_LIBRARY_FLAG,
			foundation.INTERNAL_LIBRARY_FLAG,
			foundation.KERNEL_LIBRARY_FLAG,
			foundation.TOOL_LIBRARY_FLAG,
			foundation.CUSTOM_ATTRIBUTES_FLAG,
		)
	}
	deterministic := TOOL_SELF_HOST_DETERMINISTIC_FLAGS
	append(&command, ..deterministic[:])
	for flag in extra_flags {
		append(&command, flag)
	}
	append(&command, strings.concatenate({"-out:", output_path}, allocator))
	return command[:]
}

// bootstrap_compile_tool_binary runs the deterministic Odin compile command
// into output_path with NIX_LDFLAGS unset and SOURCE_DATE_EPOCH frozen to 0.
bootstrap_compile_tool_binary :: proc(
	repository_root: string,
	output_path: string,
	source_folder := foundation.TOOL_SOURCE_FOLDER,
	extra_flags: []string = nil,
) -> (elapsed: time.Duration, ok: bool) {
	parent_end := strings.last_index_byte(output_path, '/')
	if parent_end > 0 {
		parent_dir := output_path[:parent_end]
		if !foundation.make_folder(parent_dir) {
			fmt.eprintfln("modustool: self-host: cannot create directory %s", parent_dir)
			return 0, false
		}
	}
	_ = os.unset_env("NIX_LDFLAGS")
	_ = os.set_env("SOURCE_DATE_EPOCH", "0")

	command := bootstrap_self_host_compile_command(output_path, source_folder, extra_flags, context.temp_allocator)
	started := time.tick_now()
	child, start_error := os.process_start({
		command     = command,
		working_dir = repository_root,
		stdin       = os.stdin,
		stdout      = os.stderr,
		stderr      = os.stderr,
	})
	if start_error != nil {
		fmt.eprintfln("modustool: self-host: cannot start %s: %v", command[0], start_error)
		return 0, false
	}
	state, wait_error := os.process_wait(child)
	elapsed = time.tick_since(started)
	if wait_error != nil || !state.success {
		fmt.eprintfln("modustool: self-host: compile into %s failed", output_path)
		return elapsed, false
	}
	return elapsed, true
}

// bootstrap_self_host_modustool compiles tools/modustool into stage1/modustool
// with deterministic flags, invokes stage1/modustool to compile stage2/modustool
// with identical flags, computes BLAKE3 hashes of both binaries, and verifies
// exact fixed-point equality.
bootstrap_self_host_modustool :: proc(options := Self_Host_Options{}) -> Self_Host_Report {
	total_started := time.tick_now()
	report := Self_Host_Report{}

	root := options.repository_root
	if root == "" {
		cwd, cwd_err := os.get_working_directory(context.temp_allocator)
		if cwd_err != nil {
			report.failure_message = "cannot read current working directory"
			return report
		}
		root = cwd
	}
	staging_root := options.staging_directory
	if staging_root == "" {
		staging_root = foundation.join(root, "/", SELF_HOST_DEFAULT_STAGING_FOLDER)
	} else if !os.is_absolute_path(staging_root) {
		staging_root = foundation.join(root, "/", staging_root)
	}
	source_folder := options.source_folder
	if source_folder == "" {
		source_folder = foundation.TOOL_SOURCE_FOLDER
	}
	binary_name := options.binary_name
	if binary_name == "" {
		binary_name = "modustool"
	}

	stage_one_dir := foundation.join(staging_root, "/stage1")
	stage_two_dir := foundation.join(staging_root, "/stage2")
	stage_one_path := foundation.join(stage_one_dir, "/", binary_name)
	stage_two_path := foundation.join(stage_two_dir, "/", binary_name)
	report.stage_one_binary_path = stage_one_path
	report.stage_two_binary_path = stage_two_path

	// Clean both staging directories so no stale binary can satisfy equality.
	_ = os.remove_all(stage_one_dir)
	_ = os.remove_all(stage_two_dir)
	if !foundation.make_folder(stage_one_dir) {
		report.failure_message = fmt.tprintf("cannot create stage1 directory %s", stage_one_dir)
		return report
	}
	if !foundation.make_folder(stage_two_dir) {
		report.failure_message = fmt.tprintf("cannot create stage2 directory %s", stage_two_dir)
		return report
	}

	// Stage 1: current tool compiles stage1/modustool.
	stage_one_elapsed, stage_one_ok := bootstrap_compile_tool_binary(root, stage_one_path, source_folder, options.extra_flags)
	report.stage_one_elapsed = stage_one_elapsed
	if !stage_one_ok {
		report.total_elapsed = time.tick_since(total_started)
		report.failure_message = "stage1 compilation failed"
		return report
	}

	// Stage 2: stage1/modustool itself compiles stage2/modustool with the exact
	// same deterministic flags.
	stage_two_started := time.tick_now()
	stage_two_ok := false
	if source_folder == foundation.TOOL_SOURCE_FOLDER && len(options.extra_flags) == 0 {
		_ = os.unset_env("NIX_LDFLAGS")
		_ = os.set_env("SOURCE_DATE_EPOCH", "0")
		stage_two_command := [?]string{stage_one_path, "self-host", "--emit-binary", stage_two_path}
		child, start_error := os.process_start({
			command     = stage_two_command[:],
			working_dir = root,
			stdin       = os.stdin,
			stdout      = os.stderr,
			stderr      = os.stderr,
		})
		if start_error != nil {
			report.stage_two_elapsed = time.tick_since(stage_two_started)
			report.total_elapsed = time.tick_since(total_started)
			report.failure_message = fmt.tprintf("cannot start stage1 binary %s: %v", stage_one_path, start_error)
			return report
		}
		state, wait_error := os.process_wait(child)
		report.stage_two_elapsed = time.tick_since(stage_two_started)
		stage_two_ok = wait_error == nil && state.success
	} else {
		// Custom minimal tool packages in host tests invoke stage1 directly with
		// `--emit-binary <stage2_path>` so stage1 still builds stage2.
		_ = os.unset_env("NIX_LDFLAGS")
		_ = os.set_env("SOURCE_DATE_EPOCH", "0")
		stage_two_command := [?]string{stage_one_path, "--emit-binary", stage_two_path}
		child, start_error := os.process_start({
			command     = stage_two_command[:],
			working_dir = root,
			stdin       = os.stdin,
			stdout      = os.stderr,
			stderr      = os.stderr,
		})
		if start_error != nil {
			report.stage_two_elapsed = time.tick_since(stage_two_started)
			report.total_elapsed = time.tick_since(total_started)
			report.failure_message = fmt.tprintf("cannot start stage1 binary %s: %v", stage_one_path, start_error)
			return report
		}
		state, wait_error := os.process_wait(child)
		report.stage_two_elapsed = time.tick_since(stage_two_started)
		stage_two_ok = wait_error == nil && state.success
	}
	if !stage_two_ok {
		report.total_elapsed = time.tick_since(total_started)
		report.failure_message = "stage2 compilation by stage1 binary failed"
		return report
	}

	stage_one_bytes, read_one_err := os.read_entire_file(stage_one_path, context.allocator)
	if read_one_err != nil {
		report.total_elapsed = time.tick_since(total_started)
		report.failure_message = fmt.tprintf("cannot read stage1 binary %s: %v", stage_one_path, read_one_err)
		return report
	}
	defer delete(stage_one_bytes)

	stage_two_bytes, read_two_err := os.read_entire_file(stage_two_path, context.allocator)
	if read_two_err != nil {
		report.total_elapsed = time.tick_since(total_started)
		report.failure_message = fmt.tprintf("cannot read stage2 binary %s: %v", stage_two_path, read_two_err)
		return report
	}
	defer delete(stage_two_bytes)

	report.comparison = bootstrap_compare_stage_binaries(stage_one_bytes, stage_two_bytes)
	report.total_elapsed = time.tick_since(total_started)
	report.ok = report.comparison.equal
	if !report.ok {
		switch report.comparison.status {
		case .Equal:
			report.ok = true
		case .Empty_Binary:
			report.failure_message = fmt.tprintf("empty stage binary (stage1=%d bytes, stage2=%d bytes)", report.comparison.stage_one_size, report.comparison.stage_two_size)
		case .Byte_Mismatch:
			report.failure_message = fmt.tprintf(
				"stage1 and stage2 diverge at byte offset %d (0x%02x != 0x%02x; sizes %d and %d)",
				report.comparison.first_diverging_byte_offset,
				report.comparison.stage_one_byte,
				report.comparison.stage_two_byte,
				report.comparison.stage_one_size,
				report.comparison.stage_two_size,
			)
		case .Size_Mismatch:
			report.failure_message = fmt.tprintf(
				"stage1 and stage2 diverge in size at byte offset %d (stage1=%d bytes, stage2=%d bytes)",
				report.comparison.first_diverging_byte_offset,
				report.comparison.stage_one_size,
				report.comparison.stage_two_size,
			)
		}
	}
	return report
}

// run_self_host implements the CLI command `modustool self-host`.
run_self_host :: proc(args: []string) -> int {
	options := Self_Host_Options{}
	emit_binary_path := ""

	for index := 0; index < len(args); index += 1 {
		arg := args[index]
		switch arg {
		case "--staging-dir":
			if index + 1 >= len(args) {
				fmt.eprintln(SELF_HOST_USAGE)
				return foundation.EXIT_USAGE
			}
			index += 1
			options.staging_directory = args[index]
		case "--emit-binary":
			if index + 1 >= len(args) {
				fmt.eprintln(SELF_HOST_USAGE)
				return foundation.EXIT_USAGE
			}
			index += 1
			emit_binary_path = args[index]
		case:
			fmt.eprintfln("modustool: self-host: unknown option %s", arg)
			fmt.eprintln(SELF_HOST_USAGE)
			return foundation.EXIT_USAGE
		}
	}

	if emit_binary_path != "" {
		cwd, cwd_err := os.get_working_directory(context.temp_allocator)
		if cwd_err != nil {
			fmt.eprintfln("modustool: self-host: cannot read working directory: %v", cwd_err)
			return foundation.EXIT_FAILURE
		}
		_, compiled := bootstrap_compile_tool_binary(cwd, emit_binary_path)
		return compiled ? 0 : foundation.EXIT_FAILURE
	}

	report := bootstrap_self_host_modustool(options)
	stage_one_hex := sdk_lowercase_hex_encode(report.comparison.stage_one_hash[:], context.temp_allocator)
	stage_two_hex := sdk_lowercase_hex_encode(report.comparison.stage_two_hash[:], context.temp_allocator)

	if !report.ok {
		fmt.eprintfln("modustool: self-host failed: %s", report.failure_message)
		fmt.eprintfln("modustool: self-host stage1: %s (%d bytes, blake3 %s, %.2f s)", report.stage_one_binary_path, report.comparison.stage_one_size, stage_one_hex, time.duration_seconds(report.stage_one_elapsed))
		fmt.eprintfln("modustool: self-host stage2: %s (%d bytes, blake3 %s, %.2f s)", report.stage_two_binary_path, report.comparison.stage_two_size, stage_two_hex, time.duration_seconds(report.stage_two_elapsed))
		return foundation.EXIT_FAILURE
	}

	fmt.printfln("modustool: self-host fixed point verified: blake3(stage1) == blake3(stage2) == %s", stage_one_hex)
	fmt.printfln("modustool: self-host stage1: %s (%d bytes, %.2f s)", report.stage_one_binary_path, report.comparison.stage_one_size, time.duration_seconds(report.stage_one_elapsed))
	fmt.printfln("modustool: self-host stage2: %s (%d bytes, %.2f s)", report.stage_two_binary_path, report.comparison.stage_two_size, time.duration_seconds(report.stage_two_elapsed))
	fmt.printfln("modustool: measure: self-host total elapsed: %.2f s", time.duration_seconds(report.total_elapsed))

	return 0
}

