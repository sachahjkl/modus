#+build !freestanding
#+build !modus
package interface_language_pack

import "core:testing"
import "modus:contract/blake3"
import "modus:contract/format_header"

// Each case of the format header goes through the border of the format:
// the version 0, one before, one after, the largest u32, another magic and
// a header of 11 bytes are each refused; the good bytes read last.
@(test)
the_manifests_and_the_message_table_refuse_each_header_case :: proc(t: ^testing.T) {
	french, _ := cldr_tag_parse("fr")
	language: Language_Pack_Manifest
	language.cldr_version = 49
	language.entry_count = 1
	language.entries[0] = {tag = french, object_hash = blake3.hash(transmute([]u8)string("fr")), byte_size = 1024}
	language_wire: [2048]u8
	language_length, language_refusal := language_pack_manifest_encode(&language, language_wire[:])
	testing.expect_value(t, language_refusal, Pack_Manifest_Refusal.None)
	language_good := language_wire[:language_length]
	for header_case in format_header.Header_Case {
		changed := make([]u8, len(language_good), context.temp_allocator)
		copy(changed, language_good)
		changed = format_header.header_case_write(changed, .Language_Pack_Manifest, header_case)
		decoded: Language_Pack_Manifest
		refused := language_pack_manifest_decode(changed, &decoded) != .None && decoded.entry_count == 0
		testing.expectf(t, refused, "Language_Pack_Manifest, %v: taken", header_case)
	}
	decoded_language: Language_Pack_Manifest
	testing.expect_value(t, language_pack_manifest_decode(language_good, &decoded_language), Pack_Manifest_Refusal.None)

	font: Script_Font_Pack_Manifest
	font.unicode_version = 18
	font.entry_count = 1
	font.entries[0] = {script = .Arabic, object_hash = blake3.hash(transmute([]u8)string("arabic")), byte_size = 4096}
	font_wire: [2048]u8
	font_length, font_refusal := script_font_manifest_encode(&font, font_wire[:])
	testing.expect_value(t, font_refusal, Pack_Manifest_Refusal.None)
	font_good := font_wire[:font_length]
	for header_case in format_header.Header_Case {
		changed := make([]u8, len(font_good), context.temp_allocator)
		copy(changed, font_good)
		changed = format_header.header_case_write(changed, .Script_Font_Manifest, header_case)
		decoded: Script_Font_Pack_Manifest
		refused := script_font_manifest_decode(changed, &decoded) != .None && decoded.entry_count == 0
		testing.expectf(t, refused, "Script_Font_Manifest, %v: taken", header_case)
	}
	decoded_font: Script_Font_Pack_Manifest
	testing.expect_value(t, script_font_manifest_decode(font_good, &decoded_font), Pack_Manifest_Refusal.None)

	table_buffer: [2048]u8
	table_length, table_refusal := english_system_messages_encode(table_buffer[:])
	testing.expect_value(t, table_refusal, Message_Resource_Refusal.None)
	table_good := table_buffer[:table_length]
	for header_case in format_header.Header_Case {
		changed := make([]u8, len(table_good), context.temp_allocator)
		copy(changed, table_good)
		changed = format_header.header_case_write(changed, .Message_Table, header_case)
		_, refusal := message_table_validate(changed)
		refused := refusal != .None
		testing.expectf(t, refused, "Message_Table, %v: taken", header_case)
	}
	_, table_good_refusal := message_table_validate(table_good)
	testing.expect_value(t, table_good_refusal, Message_Resource_Refusal.None)
}
