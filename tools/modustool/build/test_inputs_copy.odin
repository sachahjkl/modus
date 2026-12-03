package build

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "modustool:foundation"

// The suffixes of the files of a build that are no test inputs. The LLVM IR,
// the objects and the linked files name the compiler in the store, and a
// fixed-output derivation must hold no path of the store. The build records,
// the lists of the compiler and the logs hold the sources and the times of
// one build, so they would make the hash new at each build.
TEST_INPUT_REFUSED_SUFFIXES :: [?]string{".build_record", ".json", ".ll", ".bc", ".o", ".obj", ".lib", ".elf", ".txt", ".log"}

// The folders of a build that hold no test input: the parts of the build of
// a module that name the compiler, and the folders of the other commands.
TEST_INPUT_REFUSED_FOLDERS :: [?]string{"llvm_ir", "objects", "tool", "screenshots", "host_tests", "fuzzing", "different_builds", "modules_without_debug_information", "flake_check", "site", "films", "similarity", "part_cache", "formula"}

// test_input_kept_path says if a file of the build folder, by its path
// relative to that folder, is a test input. A path that leaves the folder,
// or that names no file, is refused.
test_input_kept_path :: proc(relative_path: string) -> bool {
	if relative_path == "" || strings.has_prefix(relative_path, "/") {
		return false
	}
	parts := strings.split(relative_path, "/", context.temp_allocator)
	for part in parts {
		if part == "" || part == "." || part == ".." {
			return false
		}
	}
	refused_folders := TEST_INPUT_REFUSED_FOLDERS
	for folder in parts[:len(parts) - 1] {
		if slice.contains(refused_folders[:], folder) {
			return false
		}
	}
	refused_suffixes := TEST_INPUT_REFUSED_SUFFIXES
	for suffix in refused_suffixes {
		if strings.has_suffix(relative_path, suffix) {
			return false
		}
	}
	return true
}

@(private = "file")
test_inputs_folder_of_path :: proc(path: string) -> string {
	slash := strings.last_index_byte(path, '/')
	return slash < 0 ? "." : path[:slash]
}

@(private = "file")
test_inputs_relative_files_collect :: proc(root, relative: string, paths: ^[dynamic]string) -> bool {
	folder := relative == "" ? root : foundation.join(root, "/", relative)
	entries, list_error := os.read_all_directory_by_path(folder, context.temp_allocator)
	if list_error != nil {
		fmt.eprintfln("modustool: cannot list %s: %v", folder, list_error)
		return false
	}
	for entry in entries {
		path := relative == "" ? strings.clone(entry.name, context.temp_allocator) : foundation.join(relative, "/", entry.name)
		#partial switch entry.type {
		case .Directory:
			test_inputs_relative_files_collect(root, path, paths) or_return
		case .Regular, .Symlink:
			append(paths, path)
		}
	}
	return true
}

// test_inputs_copy_to_folder copies every kept test input of build/ into
// inputs_folder (a new directory), returning the map of kept relative paths
// and the counts copied.
test_inputs_copy_to_folder :: proc(inputs_folder: string) -> (kept: map[string]bool, copied: int, copied_bytes: i64, ok: bool) {
	if inputs_folder == "" || os.exists(inputs_folder) {
		fmt.eprintfln("modustool: %s exists or is empty: the test inputs go to a new folder", inputs_folder)
		return nil, 0, 0, false
	}
	paths := make([dynamic]string, context.temp_allocator)
	test_inputs_relative_files_collect(foundation.BUILD_FOLDER, "", &paths) or_return
	slice.sort(paths[:])
	kept = make(map[string]bool, allocator = context.temp_allocator)
	for path in paths {
		if !test_input_kept_path(path) {
			continue
		}
		source := foundation.join(foundation.BUILD_FOLDER, "/", path)
		copy_target := foundation.join(inputs_folder, "/", path)
		foundation.make_folder(test_inputs_folder_of_path(copy_target)) or_return
		if copy_error := os.copy_file(copy_target, source); copy_error != nil {
			fmt.eprintfln("modustool: cannot copy %s to %s: %v", source, copy_target, copy_error)
			return nil, 0, 0, false
		}
		if information, stat_error := os.stat(copy_target, context.temp_allocator); stat_error == nil {
			copied_bytes += information.size
		}
		kept[path] = true
		copied += 1
	}
	return kept, copied, copied_bytes, true
}
