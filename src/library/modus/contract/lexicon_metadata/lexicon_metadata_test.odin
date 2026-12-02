#+build !freestanding
#+build !modus
package lexicon_metadata

import "core:strings"
import "core:testing"

@(test)
spdx_tables_are_strictly_sorted :: proc(t: ^testing.T) {
	for index in 1 ..< len(SPDX_LICENSES) {
		testing.expectf(t, SPDX_LICENSES[index - 1] < SPDX_LICENSES[index], "SPDX_LICENSES out of order at %d: %s >= %s", index, SPDX_LICENSES[index - 1], SPDX_LICENSES[index])
	}
	for index in 1 ..< len(SPDX_EXCEPTIONS) {
		testing.expectf(t, SPDX_EXCEPTIONS[index - 1] < SPDX_EXCEPTIONS[index], "SPDX_EXCEPTIONS out of order at %d: %s >= %s", index, SPDX_EXCEPTIONS[index - 1], SPDX_EXCEPTIONS[index])
	}
}

@(test)
about_validation_rules :: proc(t: ^testing.T) {
	testing.expect_value(t, about_validate(""), Metadata_Refusal.About_Empty)
	testing.expect_value(t, about_validate("Counts words"), Metadata_Refusal.About_No_Full_Stop)
	testing.expect_value(t, about_validate("Counts words.\nMore."), Metadata_Refusal.About_Line_Break)
	testing.expect_value(t, about_validate("Counts words.\tMore."), Metadata_Refusal.About_Line_Break)
	testing.expect_value(t, about_validate("Counts words. Second sentence."), Metadata_Refusal.Second_Sentence)

	// 160 bytes accepted; 161 bytes refused.
	exact := strings.concatenate({strings.repeat("a", 159, context.temp_allocator), "."}, context.temp_allocator)
	testing.expect_value(t, len(exact), ABOUT_BYTES_MOST)
	testing.expect_value(t, about_validate(exact), Metadata_Refusal.None)

	too_long := strings.concatenate({strings.repeat("a", 160, context.temp_allocator), "."}, context.temp_allocator)
	testing.expect_value(t, len(too_long), ABOUT_BYTES_MOST + 1)
	testing.expect_value(t, about_validate(too_long), Metadata_Refusal.About_Too_Long)

	testing.expect_value(t, about_validate("Compresses and unpacks files and streams."), Metadata_Refusal.None)
}

@(test)
spdx_expression_rules :: proc(t: ^testing.T) {
	testing.expect_value(t, spdx_validate("MIT"), Metadata_Refusal.None)
	testing.expect_value(t, spdx_validate("Apache-2.0 WITH LLVM-exception"), Metadata_Refusal.None)
	testing.expect_value(t, spdx_validate("BSD-3-Clause OR GPL-2.0-only"), Metadata_Refusal.None)
	testing.expect_value(t, spdx_validate("(MIT OR Apache-2.0) AND Zlib"), Metadata_Refusal.None)
	testing.expect_value(t, spdx_validate("GPL-2.0-only+"), Metadata_Refusal.None)
	testing.expect_value(t, spdx_validate("LicenseRef-mine"), Metadata_Refusal.None)
	testing.expect_value(t, spdx_validate("blessing"), Metadata_Refusal.None)
	testing.expect_value(t, spdx_validate("OFL-1.1"), Metadata_Refusal.None)

	// Required refusals from lexicon_metadata.md.
	testing.expect_value(t, spdx_validate("MIT OR"), Metadata_Refusal.License_Malformed)
	testing.expect_value(t, spdx_validate("GPL-2.0-only WITH Nonexistent-exception"), Metadata_Refusal.Unknown_License)
	testing.expect_value(t, spdx_validate("Not-A-License"), Metadata_Refusal.Unknown_License)
	testing.expect_value(t, spdx_validate("NOASSERTION"), Metadata_Refusal.License_Disallowed)
	testing.expect_value(t, spdx_validate("NONE"), Metadata_Refusal.License_Disallowed)
	testing.expect_value(t, spdx_validate("(MIT OR NONE)"), Metadata_Refusal.License_Disallowed)
	testing.expect_value(t, spdx_validate(""), Metadata_Refusal.License_Malformed)
	testing.expect_value(t, spdx_validate("(MIT"), Metadata_Refusal.License_Malformed)
	testing.expect_value(t, spdx_validate("MIT)"), Metadata_Refusal.License_Malformed)
	testing.expect_value(t, spdx_validate("LicenseRef-"), Metadata_Refusal.License_Malformed)
	testing.expect_value(t, spdx_validate("LicenseRef-bad..name"), Metadata_Refusal.License_Malformed)

	// LicenseRef extraction callback.
	seen: [4]string
	count := 0
	Capture :: struct {
		seen:  ^[4]string,
		count: ^int,
	}
	cap := Capture{seen = &seen, count = &count}
	refusal := spdx_validate_with_refs("MIT OR LicenseRef-custom-1 AND LicenseRef-two", &cap, proc "contextless" (data: rawptr, ref_name: string) -> bool {
		c := (^Capture)(data)
		if c.count^ < len(c.seen) {
			c.seen[c.count^] = ref_name
			c.count^ += 1
		}
		return true
	})
	testing.expect_value(t, refusal, Metadata_Refusal.None)
	testing.expect_value(t, count, 2)
	testing.expect_value(t, seen[0], "custom-1")
	testing.expect_value(t, seen[1], "two")
}

@(test)
path_and_png_validation_rules :: proc(t: ^testing.T) {
	testing.expect_value(t, relative_path_validate("README.md", ".md"), Metadata_Refusal.None)
	testing.expect_value(t, relative_path_validate("docs/guide.md", ".md"), Metadata_Refusal.None)
	testing.expect_value(t, relative_path_validate("../README.md", ".md"), Metadata_Refusal.Path_Not_Valid)
	testing.expect_value(t, relative_path_validate("/README.md", ".md"), Metadata_Refusal.Path_Not_Valid)
	testing.expect_value(t, relative_path_validate("docs//guide.md", ".md"), Metadata_Refusal.Path_Not_Valid)
	testing.expect_value(t, relative_path_validate("README.txt", ".md"), Metadata_Refusal.Path_Not_Markdown)
	testing.expect_value(t, relative_path_validate("branding/mark.png", ".png"), Metadata_Refusal.None)
	testing.expect_value(t, relative_path_validate("branding/mark.svg", ".png"), Metadata_Refusal.Path_Not_Png)

	square_png := [24]u8{
		0x89, 'P', 'N', 'G', '\r', '\n', 0x1A, '\n',
		0, 0, 0, 13, 'I', 'H', 'D', 'R',
		0, 0, 0, 64, 0, 0, 0, 64,
	}
	ok_png, ok_sq := png_is_square(square_png[:])
	testing.expect(t, ok_png && ok_sq)

	rect_png := [24]u8{
		0x89, 'P', 'N', 'G', '\r', '\n', 0x1A, '\n',
		0, 0, 0, 13, 'I', 'H', 'D', 'R',
		0, 0, 0, 64, 0, 0, 0, 32,
	}
	r_png, r_sq := png_is_square(rect_png[:])
	testing.expect(t, r_png && !r_sq)
}

@(test)
address_validation_rules :: proc(t: ^testing.T) {
	testing.expect_value(t, address_validate("https://modus.systems", false), Metadata_Refusal.None)
	testing.expect_value(t, address_validate("https://github.com/example/repo/issues", false), Metadata_Refusal.None)
	testing.expect_value(t, address_validate("http://modus.systems", false), Metadata_Refusal.Address_Not_Https)
	testing.expect_value(t, address_validate("https://user:pass@modus.systems", false), Metadata_Refusal.Address_Has_Userinfo)
	testing.expect_value(t, address_validate("https://modus.systems/page#top", false), Metadata_Refusal.Address_Has_Fragment)
	testing.expect_value(t, address_validate("mailto:security@modus.systems", true), Metadata_Refusal.None)
	testing.expect_value(t, address_validate("https://modus.systems/security", true), Metadata_Refusal.None)
	testing.expect_value(t, address_validate("ftp://modus.systems", true), Metadata_Refusal.Address_Not_Security)
}

@(test)
keyword_and_vulnerability_validation_rules :: proc(t: ^testing.T) {
	testing.expect_value(t, keyword_validate("compression"), Metadata_Refusal.None)
	testing.expect_value(t, keyword_validate("zstd_2"), Metadata_Refusal.None)
	testing.expect_value(t, keyword_validate("Image"), Metadata_Refusal.Keyword_Not_Valid)
	testing.expect_value(t, keyword_validate("image-tools"), Metadata_Refusal.Keyword_Not_Valid)
	testing.expect_value(t, keyword_validate("_leading"), Metadata_Refusal.Keyword_Not_Valid)
	testing.expect_value(t, keyword_validate("double__under"), Metadata_Refusal.Keyword_Not_Valid)
	testing.expect_value(t, keyword_validate(""), Metadata_Refusal.Keyword_Empty)
	testing.expect_value(t, keyword_validate("graphics"), Metadata_Refusal.Keyword_Is_A_Subject)
	testing.expect_value(t, keyword_validate("kernel"), Metadata_Refusal.Keyword_Is_A_Subject)

	testing.expect_value(t, vulnerability_id_validate("CVE-2024-3094"), Metadata_Refusal.None)
	testing.expect_value(t, vulnerability_id_validate("CVE-2024-12345"), Metadata_Refusal.None)
	testing.expect_value(t, vulnerability_id_validate("GHSA-abcd-efgh-1234"), Metadata_Refusal.None)
	testing.expect_value(t, vulnerability_id_validate("RUSTSEC-2024-0001"), Metadata_Refusal.None)
	testing.expect_value(t, vulnerability_id_validate("CVE-24-1"), Metadata_Refusal.Vulnerability_Id_Invalid)
	testing.expect_value(t, vulnerability_id_validate("CVE-2024-123"), Metadata_Refusal.Vulnerability_Id_Invalid)
	testing.expect_value(t, vulnerability_id_validate("not-an-id"), Metadata_Refusal.Vulnerability_Id_Invalid)
}
