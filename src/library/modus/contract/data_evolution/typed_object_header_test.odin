#+build !freestanding
#+build !modus
package data_evolution

import "core:testing"
import "modus:contract/byte_order"
import "modus:contract/format_header"

// The format header of a typed object at its border: each byte of the
// magic changed, version 0, the version before, the next version and the
// largest u32 are refused, and the object that the encoder wrote is read.
@(test)
a_typed_object_of_another_format_or_version_is_refused :: proc(t: ^testing.T) {
	desc: Stored_Type_Description
	testing.expect(t, stored_type_init(&desc, "Item", 8))
	testing.expect(t, stored_type_add_field(&desc, "count", 0, 8, .Unsigned_Int))
	rows: [8]u8
	tables := []Typed_Table_Input{{description = &desc, record_count = 1, records = rows[:]}}
	object: [512]u8
	written, encoded := typed_object_encode(tables, object[:])
	testing.expect_value(t, encoded.err, Object_Error.None)

	for place in 0 ..< format_header.MAGIC_SIZE {
		changed := object
		changed[place] ~= 0x20
		_, result := typed_object_validate(changed[:written])
		testing.expectf(t, result.err == .Bad_Magic, "a changed byte %d gave %v", place, result.err)
	}
	expected := format_header.identity(.Typed_Object).version
	for version in ([]u32{0, expected - 1, expected + 1, max(u32)}) {
		changed := object
		byte_order.write_u32_little_endian(changed[:], format_header.VERSION_OFFSET, version)
		_, result := typed_object_validate(changed[:written])
		testing.expectf(t, result.err == .Unsupported_Version, "version %d gave %v", version, result.err)
	}
	for header_case in format_header.Header_Case {
		changed := object
		_, case_result := typed_object_validate(format_header.header_case_write(changed[:written], .Typed_Object, header_case))
		testing.expectf(t, case_result.err != .None, "%v: taken", header_case)
	}
	_, result := typed_object_validate(object[:written])
	testing.expect_value(t, result.err, Object_Error.None)
}
