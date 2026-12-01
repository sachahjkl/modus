#+build !freestanding
package build

import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:testing"

// A recipe of the form of lexpkgs, with each key once and its files named
// in the folder of the package.
@(private = "file")
TEST_RECIPE :: `# A comment.
recipe: sample
version: 1.0
license: MIT
source: https://example.org/sample-1.0.tar.gz
source_hash: sha256-6zPlH0mhXgI5UM14Jcp0pKK0Pbg1SCWsJPwbfuCeb6M=
unpack: tar.gz
root: sample-1.0/lib
runtime: thin_libc
patch: patches/0001-change.patch
force_include: sample_conf.h
compile: a.c
compile: sub/b.c
adapter: sample_entry.c
manifest: sample.manifest
include: headers
define: SAMPLE_ONE=1
flag: -fno-builtin
test: run the sample
`

@(private = "file")
test_replace :: proc(text, old, new: string) -> string {
	result, _ := strings.replace(text, old, new, 1, context.temp_allocator)
	return result
}

@(test)
c_recipe_parse_refuses_a_bad_recipe :: proc(t: ^testing.T) {
	Case :: struct {
		text:    string,
		problem: string,
	}
	without :: proc(text, line: string) -> string {
		return test_replace(text, strings.concatenate({line, "\n"}, context.temp_allocator), "")
	}
	cases := [?]Case {
		{"", "the key recipe is missing"},
		{test_replace(TEST_RECIPE, "unpack: tar.gz", "unpack: rar"), "line 7: the form \"rar\" is not tar.gz or zip"},
		{test_replace(TEST_RECIPE, "runtime: thin_libc", "runtime: glibc"), "line 9: the runtime \"glibc\" is not thin_libc"},
		{test_replace(TEST_RECIPE, "source_hash: sha256-6zPlH0mhXgI5UM14Jcp0pKK0Pbg1SCWsJPwbfuCeb6M=", "source_hash: sha256-6zPlH0mhXgI5UM14Jcp0pKK0Pbg1SCWsJPwbfuCeb6M"), "line 6: the hash \"sha256-6zPlH0mhXgI5UM14Jcp0pKK0Pbg1SCWsJPwbfuCeb6M\" is not the SRI form of a SHA-256"},
		{test_replace(TEST_RECIPE, "source_hash: sha256-6zPlH0mhXgI5UM14Jcp0pKK0Pbg1SCWsJPwbfuCeb6M=", "source_hash: sha256-!zPlH0mhXgI5UM14Jcp0pKK0Pbg1SCWsJPwbfuCeb6M="), "line 6: the hash \"sha256-!zPlH0mhXgI5UM14Jcp0pKK0Pbg1SCWsJPwbfuCeb6M=\" is not 32 bytes of base64"},
		{test_replace(TEST_RECIPE, "source_hash: sha256-", "source_hash: md5-"), "line 6: the hash \"md5-6zPlH0mhXgI5UM14Jcp0pKK0Pbg1SCWsJPwbfuCeb6M=\" is not the SRI form of a SHA-256"},
		{test_replace(TEST_RECIPE, "source: https://", "source: http://"), "line 5: the source \"http://example.org/sample-1.0.tar.gz\" is not fetched over https"},
		{test_replace(TEST_RECIPE, "recipe: sample", "recipe: other"), "line 2: the recipe \"other\" is in the file of \"sample\""},
		{strings.concatenate({TEST_RECIPE, "colour: blue\n"}, context.temp_allocator), "line 20: the key \"colour\" is unknown"},
		{strings.concatenate({TEST_RECIPE, "no key here\n"}, context.temp_allocator), "line 20: the line has no key"},
		{strings.concatenate({TEST_RECIPE, "test:\n"}, context.temp_allocator), "line 20: the line has no key"},
		{strings.concatenate({TEST_RECIPE, "license: GPL-3.0\n"}, context.temp_allocator), "line 20: the key license is written twice"},
		{strings.concatenate({TEST_RECIPE, "runtime: thin_libc\n"}, context.temp_allocator), "line 20: the key runtime is written twice"},
		{test_replace(TEST_RECIPE, "define: SAMPLE_ONE=1", "define: SAMPLE_ONE"), "line 17: the definition \"SAMPLE_ONE\" is not NAME=VALUE"},
		{test_replace(TEST_RECIPE, "define: SAMPLE_ONE=1", "define: =1"), "line 17: the definition \"=1\" is not NAME=VALUE"},
		{test_replace(TEST_RECIPE, "adapter: sample_entry.c", "adapter: ../../flake.nix"), "line 14: the path \"../../flake.nix\" leaves its folder"},
		{test_replace(TEST_RECIPE, "compile: a.c", "compile: /etc/passwd"), "line 12: the path \"/etc/passwd\" is absolute"},
		{test_replace(TEST_RECIPE, "patch: patches/0001-change.patch", "patch: patches/../../x.patch"), "line 10: the path \"patches/../../x.patch\" leaves its folder"},
		{test_replace(TEST_RECIPE, "root: sample-1.0/lib", "root: .."), "line 8: the path \"..\" leaves its folder"},
		{without(TEST_RECIPE, "license: MIT"), "the key license is missing"},
		{without(TEST_RECIPE, "runtime: thin_libc"), "the key runtime is missing"},
		{without(TEST_RECIPE, "manifest: sample.manifest"), "the key manifest is missing"},
		{without(TEST_RECIPE, "adapter: sample_entry.c"), "the key adapter is missing"},
		{without(TEST_RECIPE, "test: run the sample"), "the key test is missing"},
		{without(without(TEST_RECIPE, "compile: a.c"), "compile: sub/b.c"), "the key compile is missing"},
	}
	for test_case in cases {
		recipe, problem := c_recipe_parse("sample", test_case.text)
		testing.expectf(t, problem == test_case.problem, "the recipe must be refused with %q, it gave %q", test_case.problem, problem)
		testing.expect_value(t, recipe.name, "")
	}
}

@(test)
c_recipe_parse_reads_each_key :: proc(t: ^testing.T) {
	recipe, problem := c_recipe_parse("sample", TEST_RECIPE)
	if !testing.expectf(t, problem == "", "the recipe was refused: %s", problem) {
		return
	}
	testing.expect_value(t, recipe.name, "sample")
	testing.expect_value(t, recipe.version, "1.0")
	testing.expect_value(t, recipe.license, "MIT")
	testing.expect_value(t, recipe.unpack, C_Recipe_Unpack.Tar_Gz)
	testing.expect_value(t, recipe.runtime, C_Recipe_Runtime.Thin_Libc)
	testing.expect_value(t, recipe.root, "sample-1.0/lib")
	testing.expect_value(t, recipe.manifest, "sample.manifest")
	testing.expect_value(t, len(recipe.compiles), 2)
	testing.expect_value(t, recipe.compiles[1], "sub/b.c")
	testing.expect_value(t, len(recipe.adapters), 1)
	testing.expect_value(t, len(recipe.patches), 1)
	testing.expect_value(t, len(recipe.force_includes), 1)
	testing.expect_value(t, len(recipe.includes), 1)
	testing.expect_value(t, recipe.defines[0], "SAMPLE_ONE=1")
	testing.expect_value(t, recipe.flags[0], "-fno-builtin")
	testing.expect_value(t, len(recipe.tests), 1)
	zip, zip_problem := c_recipe_parse("sample", test_replace(TEST_RECIPE, "unpack: tar.gz", "unpack: zip"))
	testing.expect_value(t, zip_problem, "")
	testing.expect_value(t, zip.unpack, C_Recipe_Unpack.Zip)
}

// The recipes of the C packages of the pinned lexpkgs pass the one reader,
// and each file that they name exists.
@(test)
c_recipes_of_lexpkgs_pass_the_reader :: proc(t: ^testing.T) {
	if os.get_env(LEXPKGS_SOURCE_VARIABLE, context.temp_allocator) == "" {
		return
	}
	for program in C_World_Program {
		spec := C_WORLD_PROGRAM_SPECS[program]
		path := c_world_recipe_path(program)
		recipe, problem := c_recipe_read(spec.name, path)
		if !testing.expectf(t, problem == "", "%s: %s", spec.name, problem) {
			continue
		}
		source_root := os.get_env(spec.env_var, context.temp_allocator)
		if source_root == "" {
			continue
		}
		temp_root, _ := os.temp_dir(context.temp_allocator)
		work := fmt.tprintf("%s/modus_c_recipe_test_%s_%d", strings.trim_right(temp_root, "/"), spec.name, os.get_pid())
		defer os.remove_all(work)
		_, folders, folders_problem := c_package_folders(path, source_root, work)
		if !testing.expectf(t, folders_problem == "", "%s: %s", spec.name, folders_problem) {
			continue
		}
		plan, plan_problem := c_recipe_module_plan(recipe, folders)
		testing.expectf(t, plan_problem == "", "%s: %s", spec.name, plan_problem)
		testing.expect_value(t, len(plan.units), len(recipe.compiles) + len(recipe.adapters) + len(C_THIN_LIBC_FILES))
	}
}

// The C build takes a work folder relative to the folder of the tool, as the
// machine parts give it: each tool runs inside the work folder.
@(test)
c_module_build_takes_a_relative_work_folder :: proc(t: ^testing.T) {
	temp_root, _ := os.temp_dir(context.temp_allocator)
	folder := fmt.tprintf("%s/modus_c_relative_work_%d", strings.trim_right(temp_root, "/"), os.get_pid())
	defer os.remove_all(folder)
	testing.expect(t, os.make_directory_all(folder) == nil)
	source := fmt.tprintf("%s/one.c", folder)
	testing.expect(t, os.write_entire_file(source, transmute([]u8)string("long one(void) { return 1; }\n")) == nil)
	plan := C_Module_Plan {
		name           = "one",
		units          = {{source, c_compile_flags[:]}},
		manifest_text  = "module: one\nabout: One.\nexport one\n  about: Give 1.\n  result: integer\n",
		header_folders = {folder},
	}
	working_folder, _ := os.get_working_directory(context.temp_allocator)
	relative, relative_error := filepath.rel(working_folder, folder, context.temp_allocator)
	testing.expect(t, relative_error == .None)
	built := c_module_build(plan, relative, context.temp_allocator)
	testing.expect_value(t, c_module_build_problem(built), "")
}

// The folders of a recipe: a path that is not pkgs/<name>/<name>.recipe of
// a catalog with a glue folder is refused.
@(test)
c_package_folders_refuse_a_recipe_outside_a_catalog :: proc(t: ^testing.T) {
	temp_root, _ := os.temp_dir(context.temp_allocator)
	catalog := fmt.tprintf("%s/modus_c_catalog_test_%d", strings.trim_right(temp_root, "/"), os.get_pid())
	defer os.remove_all(catalog)
	testing.expect(t, os.make_directory_all(fmt.tprintf("%s/pkgs/sample", catalog)) == nil)
	testing.expect(t, os.write_entire_file(fmt.tprintf("%s/pkgs/sample/sample.recipe", catalog), transmute([]u8)string(TEST_RECIPE)) == nil)
	testing.expect(t, os.write_entire_file(fmt.tprintf("%s/pkgs/sample/other.recipe", catalog), transmute([]u8)string(TEST_RECIPE)) == nil)
	work := fmt.tprintf("%s/work", catalog)

	_, _, no_glue := c_package_folders(fmt.tprintf("%s/pkgs/sample/sample.recipe", catalog), catalog, work)
	testing.expect(t, strings.contains(no_glue, "has no folder glue"), no_glue)
	testing.expect(t, os.make_directory_all(fmt.tprintf("%s/glue", catalog)) == nil)

	_, _, wrong_name := c_package_folders(fmt.tprintf("%s/pkgs/sample/other.recipe", catalog), catalog, work)
	testing.expect(t, strings.contains(wrong_name, "is not at pkgs/<name>/<name>.recipe"), wrong_name)
	_, _, missing := c_package_folders(fmt.tprintf("%s/pkgs/missing/missing.recipe", catalog), catalog, work)
	testing.expect(t, strings.contains(missing, "does not exist"), missing)
	_, _, no_source := c_package_folders(fmt.tprintf("%s/pkgs/sample/sample.recipe", catalog), fmt.tprintf("%s/no_source", catalog), work)
	testing.expect(t, strings.contains(no_source, "is not a folder"), no_source)

	name, folders, problem := c_package_folders(fmt.tprintf("%s/pkgs/sample/sample.recipe", catalog), catalog, work)
	if !testing.expectf(t, problem == "", "refused: %s", problem) {
		return
	}
	testing.expect_value(t, name, "sample")
	testing.expect(t, strings.has_suffix(folders.package_folder, "/pkgs/sample"))
	testing.expect(t, strings.has_suffix(folders.glue, "/glue"))
	testing.expect(t, os.is_file(fmt.tprintf("%s/modus_call_outcome.h", folders.contract_headers)))

	// A file of the package that does not exist is refused by the plan.
	recipe, _ := c_recipe_parse("sample", TEST_RECIPE)
	_, plan_problem := c_recipe_module_plan(recipe, folders)
	testing.expect_value(t, plan_problem, "the file \"sample.manifest\" of the package sample does not exist")
}
