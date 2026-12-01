package site

import "core:strings"
import "core:testing"
import "modus:contract/blake3"
import "modus:contract/format_header"
import "modustool:build"

// The license page reads the entries of a boot image that the writer of the
// build makes: each name, hash, size and kind. A refused header, another
// version, a header cut short and a table past the bytes give a problem and
// no entry; the image of the writer reads last.
@(test)
the_license_page_reads_the_entries_of_a_real_boot_image :: proc(t: ^testing.T) {
	files := [?]build.Image_File{
		{name = "console", file = transmute([]u8)string("the module console")},
		{name = "root", file = transmute([]u8)string("the root service")},
		{name = "start_list", file = transmute([]u8)string("a resource")},
	}
	image := build.boot_image_encode(files[:], 2)

	other_magic := make([]u8, len(image), context.temp_allocator)
	copy(other_magic, image)
	other_magic[0] ~= 0x20
	entries, problem := site_boot_image_entries(other_magic, "boot.image")
	testing.expect(t, entries == nil && strings.contains(problem, "its magic is"), problem)

	for version in ([?]u32{0, format_header.identity(.Boot_Image).version + 1, max(u32)}) {
		other_version := make([]u8, len(image), context.temp_allocator)
		copy(other_version, image)
		(^u32)(&other_version[format_header.VERSION_OFFSET])^ = version
		entries, problem = site_boot_image_entries(other_version, "boot.image")
		testing.expectf(t, entries == nil && strings.contains(problem, "its version is"), "version %d: %s", version, problem)
	}
	entries, problem = site_boot_image_entries(image[:format_header.HEADER_SIZE - 1], "boot.image")
	testing.expect(t, entries == nil && problem != "", "a header cut to 11 bytes")
	entries, problem = site_boot_image_entries(image[:40], "boot.image")
	testing.expect(t, entries == nil && problem != "", "a table past the bytes")

	entries, problem = site_boot_image_entries(image, "boot.image")
	testing.expect_value(t, problem, "")
	if testing.expect_value(t, len(entries), 3) {
		for file, index in files {
			testing.expect_value(t, entries[index].name, file.name)
			testing.expect_value(t, entries[index].hash, blake3.hash(file.file))
			testing.expect_value(t, entries[index].size, u64(len(file.file)))
			testing.expect_value(t, entries[index].resource, index == 2)
		}
	}
}
