#+build !freestanding
#+build !modus
package format_header

import "core:testing"

// Each row: a magic of 8 bytes that no other row has, a version of 1 or
// more and a name with its article.
@(test)
table_rows_are_whole_and_unique :: proc(t: ^testing.T) {
	testing.expect_value(t, format_identities[.None], Format_Identity{})
	for format in Format {
		if format == .None {
			continue
		}
		row := format_identities[format]
		testing.expectf(t, len(row.magic) == MAGIC_SIZE, "%v: the magic has %d bytes", format, len(row.magic))
		testing.expectf(t, row.version >= 1, "%v: the version is 0", format)
		testing.expectf(t, len(row.name) > 4 && row.name[:4] == "the ", "%v: the name %q has no article", format, row.name)
		for other in Format {
			if other != .None && other != format {
				testing.expectf(t, format_identities[other].magic != row.magic, "%v and %v have one magic %q", format, other, row.magic)
			}
		}
	}
}

// Zero-initialized Format(0) (.None), out-of-range Format values, and zero
// Header_Reading{} are refused cleanly without OOB reads.
@(test)
format_none_and_zero_reading_are_refused :: proc(t: ^testing.T) {
	zero_reading: Header_Reading
	testing.expect(t, !accepted(zero_reading))
	buf: [REFUSAL_TEXT_CAPACITY]u8
	testing.expect_value(t, refusal_text(zero_reading, buf[:]), "The format header is not read: no format is named")
	for bad in ([?]Format{Format(0), .None, Format(u16(max(Format)) + 1), Format(max(u16))}) {
		testing.expect_value(t, identity(bad), Format_Identity{})
		testing.expect_value(t, header_of(bad), Header{})
		out: [HEADER_SIZE]u8
		testing.expect(t, !header_write(out[:], bad))
		testing.expect_value(t, out, [HEADER_SIZE]u8{})
		check_r := header_check(Header{}, bad)
		testing.expect(t, !accepted(check_r))
		testing.expect_value(t, check_r.refusal, Header_Refusal.Other_Magic)
		read_r := header_read(out[:], bad)
		testing.expect(t, !accepted(read_r))
		testing.expect_value(t, read_r.refusal, Header_Refusal.Other_Magic)
		read_short := header_read(out[:3], bad)
		testing.expect(t, !accepted(read_short))
		testing.expect_value(t, refusal_text(check_r, buf[:]), "The format header is not read: no format is named")
	}
}

// The edges of each border: no byte, one byte, one byte short, a byte of
// the magic changed, version 0, the version one past and one before, the
// largest u32, then the header of the format.
@(test)
each_format_refuses_each_broken_header :: proc(t: ^testing.T) {
	for format in Format {
		if format == .None {
			continue
		}
		row := format_identities[format]
		bytes: [HEADER_SIZE + 4]u8
		testing.expect(t, header_write(bytes[:], format))

		for length in ([]int{0, 1, MAGIC_SIZE, HEADER_SIZE - 1}) {
			reading := header_read(bytes[:length], format)
			testing.expectf(t, reading.refusal == .Truncated, "%v: %d bytes gave %v", format, length, reading.refusal)
			testing.expect_value(t, reading.byte_count, length)
		}

		for place in 0 ..< MAGIC_SIZE {
			broken := bytes
			broken[place] ~= 0x20
			reading := header_read(broken[:], format)
			testing.expectf(t, reading.refusal == .Other_Magic, "%v: a changed byte %d gave %v", format, place, reading.refusal)
			testing.expect_value(t, reading.found_version, 0)
		}

		for version in ([]u32{0, row.version + 1, row.version - 1, max(u32)}) {
			broken := bytes
			broken[8] = u8(version)
			broken[9] = u8(version >> 8)
			broken[10] = u8(version >> 16)
			broken[11] = u8(version >> 24)
			reading := header_read(broken[:], format)
			testing.expectf(t, reading.refusal == .Other_Version, "%v: version %d gave %v", format, version, reading.refusal)
			testing.expect_value(t, reading.found_version, version)
		}

		reading := header_read(bytes[:HEADER_SIZE], format)
		testing.expectf(t, accepted(reading), "%v: its own header gave %v", format, reading.refusal)
		testing.expect_value(t, header_check(header_of(format), format).refusal, Header_Refusal.Accepted)
	}
}

// The header of one format is refused by the border of every other one.
@(test)
a_header_of_another_format_is_refused :: proc(t: ^testing.T) {
	for writer in Format {
		if writer == .None {
			continue
		}
		bytes: [HEADER_SIZE]u8
		header_write(bytes[:], writer)
		for reader in Format {
			if reader != writer {
				testing.expectf(t, header_read(bytes[:], reader).refusal == .Other_Magic, "%v read the header of %v", reader, writer)
			}
		}
	}
}

@(test)
write_refuses_a_short_buffer_and_writes_nothing :: proc(t: ^testing.T) {
	bytes: [HEADER_SIZE - 1]u8
	testing.expect(t, !header_write(bytes[:], .Module_File))
	for value in bytes {
		testing.expect_value(t, value, 0)
	}
}

@(test)
refusal_text_names_both_values :: proc(t: ^testing.T) {
	buffer: [REFUSAL_TEXT_CAPACITY]u8
	bytes: [HEADER_SIZE]u8
	header_write(bytes[:], .Module_File)
	bytes[8] = 3
	testing.expect_value(t, refusal_text(header_read(bytes[:], .Module_File), buffer[:]), "The module file is not read: its version is 3, and this system reads version 9 only")

	header_write(bytes[:], .Boot_Image)
	testing.expect_value(t, refusal_text(header_read(bytes[:], .Module_File), buffer[:]), "The module file is not read: its magic is \"BOTIMAGE\", and the magic of this format is \"MODULE\\x00\\x00\"")

	testing.expect_value(t, refusal_text(header_read(bytes[:5], .Store_Root), buffer[:]), "The root block of the data disk is not read: it has 5 bytes, and its header has 12")

	bytes[8] = 0xFF
	bytes[9] = 0xFF
	bytes[10] = 0xFF
	bytes[11] = 0xFF
	testing.expect_value(t, refusal_text(header_read(bytes[:], .Boot_Image), buffer[:]), "The boot image is not read: its version is 4294967295, and this system reads version 2 only")
}

// The longest sentence of each format fits REFUSAL_TEXT_CAPACITY, and a
// short buffer cuts the sentence and writes no byte past it.
@(test)
refusal_text_fits_its_capacity :: proc(t: ^testing.T) {
	for format in Format {
		if format == .None {
			continue
		}
		reading := Header_Reading {
			refusal       = .Other_Magic,
			format        = format,
			found_magic   = {0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF},
			found_version = max(u32),
		}
		buffer: [REFUSAL_TEXT_CAPACITY + 1]u8
		text := refusal_text(reading, buffer[:])
		testing.expectf(t, len(text) < REFUSAL_TEXT_CAPACITY, "%v: %d bytes", format, len(text))
	}
	short: [8]u8
	guard: [4]u8
	testing.expect_value(t, refusal_text({refusal = .Other_Version, format = .Module_File, found_version = 3}, short[:]), "The modu")
	testing.expect_value(t, guard, [4]u8{})
}

// Each case of header_case_write is refused by header_read of its format,
// for each format: the version 0, one before, one after, the largest u32,
// another magic and 11 bytes; the bytes of the writer are taken last.
@(test)
each_header_case_is_refused_for_each_format :: proc(t: ^testing.T) {
	for format in Format {
		if format == .None {
			continue
		}
		for header_case in Header_Case {
			bytes: [HEADER_SIZE]u8
			header_write(bytes[:], format)
			changed := header_case_write(bytes[:], format, header_case)
			if header_case == .Version_Before && format_identities[format].version == 1 {
				testing.expect_value(t, header_read(changed, format).found_version, 0)
			}
			testing.expectf(t, !accepted(header_read(changed, format)), "%v, %v: taken", format, header_case)
		}
		good: [HEADER_SIZE]u8
		header_write(good[:], format)
		testing.expect(t, accepted(header_read(good[:], format)))
	}
}
