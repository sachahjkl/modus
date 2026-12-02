#+build !freestanding
package sbom

import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:testing"
import "modustool:foundation"

@(private = "file")
write_temp_file :: proc(folder, rel: string, data: []u8) {
	full, _ := filepath.join({folder, rel}, context.temp_allocator)
	os.make_directory_all(filepath.dir(full))
	_ = os.write_entire_file(full, data)
}

@(test)
lexicon_sbom_generates_deterministic_cyclonedx_with_vex :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	folder := fmt.tprintf("%s/test_lexicon_sbom_%d", foundation.BUILD_FOLDER, os.get_pid())
	testing.expect(t, foundation.reset_folder(folder))

	square_png := [24]u8{
		0x89, 'P', 'N', 'G', '\r', '\n', 0x1A, '\n',
		0, 0, 0, 13, 'I', 'H', 'D', 'R',
		0, 0, 0, 32, 0, 0, 0, 32,
	}
	write_temp_file(folder, "README.md", transmute([]u8)string("# Demo\n"))
	write_temp_file(folder, "LICENSES/LicenseRef-mine.txt", transmute([]u8)string("Custom terms.\n"))
	write_temp_file(folder, "branding/mark.png", square_png[:])
	write_temp_file(folder, "pins.lex", transmute([]u8)string(`{
  seed = {
    address = "https://example.com/seed.tar.gz",
    commit = "574e1e8a27859a3df6adeb6920856e7ea1616a5f",
    tree = blake3:0101010101010101010101010101010101010101010101010101010101010101,
  },
}
`))
	write_temp_file(folder, "lexicon.lex", transmute([]u8)string(`lexicon {
  about            = "Compresses archives reproducibly.",
  license          = "MIT OR LicenseRef-mine",
  documentation    = "README.md",
  home             = "https://example.com",
  issues           = "https://example.com/issues",
  security_contact = "mailto:security@example.com",
  mark             = "branding/mark.png",
  source           = here(),
  inputs           = {
    seed = archive("https://example.com/seed.tar.gz", provenance = .Native_Code),
  },
  outputs          = {
    default = described(1, {
      about           = "Compresses files quickly.",
      license         = "BSD-3-Clause",
      category        = .Library,
      vulnerabilities = [
        { id = "CVE-2024-3094", state = .Not_Affected, note = "Does not use liblzma." },
        { id = "GHSA-abcd-efgh-1234", state = .Fixed },
      ],
    }),
  },
}
`))

	text1, count1, probs1 := lexicon_sbom_from_folder(folder)
	testing.expectf(t, len(probs1) == 0, "problems: %v", probs1)
	testing.expect_value(t, count1, 2) // 1 output + 1 pinned input

	text2, count2, probs2 := lexicon_sbom_from_folder(folder)
	testing.expect_value(t, len(probs2), 0)
	testing.expect_value(t, count2, count1)
	testing.expect_value(t, text1, text2)

	// Valid CycloneDX 1.6 JSON containing VEX statements, provenance, and security-contact.
	parsed, perr := json.parse_string(text1, allocator = context.temp_allocator)
	testing.expect(t, perr == nil)
	_ = parsed
	testing.expect(t, strings.contains(text1, `"specVersion":"1.6"`))
	testing.expect(t, strings.contains(text1, `"Compresses archives reproducibly."`))
	testing.expect(t, strings.contains(text1, `"MIT OR LicenseRef-mine"`))
	testing.expect(t, strings.contains(text1, `"BSD-3-Clause"`))
	testing.expect(t, strings.contains(text1, `"security-contact"`))
	testing.expect(t, strings.contains(text1, `"Native_Code"`))
	testing.expect(t, strings.contains(text1, `"CVE-2024-3094"`))
	testing.expect(t, strings.contains(text1, `"not_affected"`))
	testing.expect(t, strings.contains(text1, `"Does not use liblzma."`))
	testing.expect(t, strings.contains(text1, `"GHSA-abcd-efgh-1234"`))
	testing.expect(t, strings.contains(text1, `"resolved"`))
}

@(test)
lexicon_sbom_refuses_missing_paths_and_non_square_mark :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)

	// Missing LicenseRef file -> Path_Absent.
	folder1 := fmt.tprintf("%s/test_lexicon_sbom_missing_ref_%d", foundation.BUILD_FOLDER, os.get_pid())
	testing.expect(t, foundation.reset_folder(folder1))
	write_temp_file(folder1, "lexicon.lex", transmute([]u8)string(`lexicon {
  about   = "Tests missing license text.",
  license = "LicenseRef-mine",
  source  = here(),
}
`))
	_, _, probs1 := lexicon_sbom_from_folder(folder1)
	testing.expect(t, len(probs1) > 0 && strings.contains(probs1[0], "Path_Absent"))

	// Missing documentation -> Path_Absent.
	folder2 := fmt.tprintf("%s/test_lexicon_sbom_missing_doc_%d", foundation.BUILD_FOLDER, os.get_pid())
	testing.expect(t, foundation.reset_folder(folder2))
	write_temp_file(folder2, "lexicon.lex", transmute([]u8)string(`lexicon {
  about         = "Tests missing documentation.",
  license       = "MIT",
  documentation = "README.md",
  source        = here(),
}
`))
	_, _, probs2 := lexicon_sbom_from_folder(folder2)
	testing.expect(t, len(probs2) > 0 && strings.contains(probs2[0], "Path_Absent"))

	// Non-square PNG mark -> Mark_Not_Square.
	folder3 := fmt.tprintf("%s/test_lexicon_sbom_rect_mark_%d", foundation.BUILD_FOLDER, os.get_pid())
	testing.expect(t, foundation.reset_folder(folder3))
	rect_png := [24]u8{
		0x89, 'P', 'N', 'G', '\r', '\n', 0x1A, '\n',
		0, 0, 0, 13, 'I', 'H', 'D', 'R',
		0, 0, 0, 64, 0, 0, 0, 32,
	}
	write_temp_file(folder3, "mark.png", rect_png[:])
	write_temp_file(folder3, "lexicon.lex", transmute([]u8)string(`lexicon {
  about   = "Tests rectangular mark.",
  license = "MIT",
  mark    = "mark.png",
  source  = here(),
}
`))
	_, _, probs3 := lexicon_sbom_from_folder(folder3)
	testing.expect(t, len(probs3) > 0 && strings.contains(probs3[0], "Mark_Not_Square"))
}

@(test)
root_lexicon_supplies_modus_about_and_license :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	about, lic, ok := root_lexicon_about_and_license()
	testing.expect(t, ok)
	testing.expect(t, len(about) > 0)
	testing.expect_value(t, lic, "MIT")
}
