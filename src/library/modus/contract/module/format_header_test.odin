#+build !freestanding
#+build !modus
package module

import "core:testing"
import "modus:contract/format_header"

// The border of the format header of a module file: a file shorter than a
// header, each byte of the magic changed, version 0, the next version, the
// largest u32, then the header of this format. header_reading names the
// found version for the text of the loader.
@(test)
a_module_header_of_another_format_or_version_is_refused :: proc(t: ^testing.T) {
	good: Header = {format = file_format_header(), header_size = size_of(Header), machine = .X86_64, table_count = TABLE_COUNT}
	bytes := transmute([size_of(Header)]u8)good

	for length in ([]int{0, 1, format_header.HEADER_SIZE - 1, size_of(Header) - 1}) {
		_, error := header(bytes[:length])
		testing.expectf(t, error == .Too_Small, "%d bytes gave %v", length, error)
	}
	for place in 0 ..< format_header.MAGIC_SIZE {
		changed := bytes
		changed[place] ~= 0x20
		_, error := header(changed[:])
		testing.expectf(t, error == .Bad_Magic, "a changed byte %d gave %v", place, error)
	}
	for version in ([]u32{0, file_format_header().version + 1, max(u32)}) {
		changed := good
		changed.format.version = version
		changed_bytes := transmute([size_of(Header)]u8)changed
		_, error := header(changed_bytes[:])
		testing.expectf(t, error == .Unknown_Version, "version %d gave %v", version, error)
		testing.expect_value(t, header_reading(changed_bytes[:]).found_version, version)
	}
	_, error := header(bytes[:])
	testing.expect_value(t, error, Error.None)
}
