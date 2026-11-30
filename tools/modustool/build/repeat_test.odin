package build

import "core:testing"

// The first difference of two LLVM IR files is a line, with both texts.
@(test)
first_difference_names_the_line_of_the_ir :: proc(t: ^testing.T) {
	first := "; module\n%a = type { i64 }\n@x = global i32 1\n"
	other := "; module\n%a = type { i64 }\n@y = global i32 1\n"
	testing.expect_value(t, first_difference("LLVM IR", transmute([]u8)first, transmute([]u8)other), "line 3 is\n    first: @x = global i32 1\n    this:  @y = global i32 1")
	testing.expect_value(t, first_difference("object", transmute([]u8)first, transmute([]u8)other), "byte 28 of 45 and 45 bytes")
}

// The summary gives the count of builds of each distinct result, in the
// order of their first build.
@(test)
summary_counts_the_builds_of_each_result :: proc(t: ^testing.T) {
	one := Distinct_Results{}
	append(&one.builds_of_each, 30)
	append(&one.contents, nil)
	defer free_results(&one)
	testing.expect_value(t, summary_of_results(one), "1 distinct in 30 builds")
	three := Distinct_Results{}
	append(&three.builds_of_each, 27, 2, 1)
	append(&three.contents, nil, nil, nil)
	defer free_results(&three)
	testing.expect_value(t, summary_of_results(three), "3 distinct in 30 builds: 27, 2, 1")
}

// repro_hashes_compare refuses empty, malformed, duplicate, missing, extra,
// and mismatched manifests before accepting an identical pair.
@(test)
repro_hashes_compare_refuses_bad_and_mismatched_manifests :: proc(t: ^testing.T) {
	h1 :: "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
	h2 :: "fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210"
	good := h1 + "\tmodule\tkernel\tbuild/modules/kernel.module\n" + h2 + "\tpointer theme file\tpointers\tbuild/pointers/system.pointers\n"

	// Refusals first: empty, malformed hex, wrong columns, duplicate path,
	// missing entry, extra entry, mismatched digest.
	_, _, ok := repro_hashes_compare("", good)
	testing.expect(t, !ok, "empty expected manifest refused")
	_, _, ok = repro_hashes_compare(good, "")
	testing.expect(t, !ok, "empty actual manifest refused")
	_, _, ok = repro_hashes_compare("badhex\tmodule\tkernel\tbuild/modules/kernel.module\n", good)
	testing.expect(t, !ok, "short/non-hex digest refused")
	_, _, ok = repro_hashes_compare(h1 + "\tmodule\tkernel\n", good)
	testing.expect(t, !ok, "3-column line refused")
	dup := h1 + "\tmodule\tkernel\tbuild/modules/kernel.module\n" + h1 + "\tmodule\tkernel\tbuild/modules/kernel.module\n"
	_, _, ok = repro_hashes_compare(dup, good)
	testing.expect(t, !ok, "duplicate path refused")
	missing := h1 + "\tmodule\tkernel\tbuild/modules/kernel.module\n"
	probs, _, ok_missing := repro_hashes_compare(good, missing)
	testing.expect(t, !ok_missing && len(probs) == 1, "missing output refused")
	probs_extra, _, ok_extra := repro_hashes_compare(missing, good)
	testing.expect(t, !ok_extra && len(probs_extra) == 1, "extra output refused")
	diff := h2 + "\tmodule\tkernel\tbuild/modules/kernel.module\n" + h2 + "\tpointer theme file\tpointers\tbuild/pointers/system.pointers\n"
	probs_diff, _, ok_diff := repro_hashes_compare(good, diff)
	testing.expect(t, !ok_diff && len(probs_diff) == 1, "hash mismatch refused")

	// Exact match passes and reports theme count.
	probs_ok, themes, ok_match := repro_hashes_compare(good, good)
	testing.expect(t, ok_match && len(probs_ok) == 0 && themes == 1, "identical manifests pass")
}
