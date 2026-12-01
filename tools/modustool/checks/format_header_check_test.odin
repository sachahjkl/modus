package checks

import "core:testing"
import "modus:contract/format_header"

@(test)
format_header_table_of_the_system_has_no_fault :: proc(t: ^testing.T) {
	testing.expect_value(t, len(format_header_table_problems(format_header.format_identities)), 0)
}

@(test)
format_header_table_refuses_each_fault :: proc(t: ^testing.T) {
	rows := format_header.format_identities
	rows[.Boot_Image].magic = rows[.Module_File].magic
	testing.expect_value(t, len(format_header_table_problems(rows)), 1)

	rows = format_header.format_identities
	rows[.Boot_Image].magic = "BOTIMAG"
	testing.expect_value(t, len(format_header_table_problems(rows)), 1)

	rows = format_header.format_identities
	rows[.Boot_Image].magic = "BOTIMAGE9"
	testing.expect_value(t, len(format_header_table_problems(rows)), 1)

	rows = format_header.format_identities
	rows[.Boot_Image].version = 0
	testing.expect_value(t, len(format_header_table_problems(rows)), 1)

	rows = format_header.format_identities
	rows[.Boot_Image].name = "boot image"
	testing.expect_value(t, len(format_header_table_problems(rows)), 1)
}

@(test)
format_magic_declarations_are_found_past_comments :: proc(t: ^testing.T) {
	source := "package p\n// OLD_MAGIC :: 1\nFILE_MAGIC :: \"MPIC\"\n\tHEADER_MAGIC :: [8]u8{}\nmagic := HEADER_MAGIC\nMAGIC_SIZE :: 8 // a size\nx :: 3 // MAGIC\n"
	found := format_magic_declarations_of_source("p.odin", source)
	testing.expect_value(t, len(found), 3)
	if len(found) == 3 {
		testing.expect_value(t, found[0].name, "FILE_MAGIC")
		testing.expect_value(t, found[0].line, 3)
		testing.expect_value(t, found[1].name, "HEADER_MAGIC")
		testing.expect_value(t, found[2].name, "MAGIC_SIZE")
	}
}

// A literal of a magic of the table is found as a string with escapes, as
// a u64 in hexadecimal with underscores, and as a run of characters; a
// comment, another word, a magic of 7 bytes and a name are not.
@(test)
format_magic_literals_are_found_in_each_form :: proc(t: ^testing.T) {
	rows := format_header.format_identities
	source := `package p
// "BOTIMAGE" in a comment
a := 0x4547414D49544F42
b := 0x4547_414D_4954_4F42 // the old reader of the license page
c := "MODULE\x00\x00"
d :: [8]u8{'M', 'O', 'D', 'R', 'E', 'M', 'S', 'T'}
e := "BOTIMAG"
f := 0x4547414D49544F41
BOTIMAGE_SIZE :: 8
`
	found := format_magic_literals_of_source("p.odin", source, rows)
	if testing.expect_value(t, len(found), 4) {
		testing.expect_value(t, found[0].line, 3)
		testing.expect_value(t, found[0].format, format_header.Format.Boot_Image)
		testing.expect_value(t, found[1].line, 4)
		testing.expect_value(t, found[2].format, format_header.Format.Module_File)
		testing.expect_value(t, found[3].format, format_header.Format.Remote_Stream)
	}
	testing.expect_value(t, len(format_magic_literals_of_source("p.odin", "package p\nx := 3\n", rows)), 0)
}

@(test)
format_magic_declaration_foreign_names_the_file_and_the_name :: proc(t: ^testing.T) {
	testing.expect(t, format_magic_declaration_foreign({file = "tools/modustool/build/elf.odin", name = "ELF_MAGIC"}))
	testing.expect(t, !format_magic_declaration_foreign({file = "tools/modustool/build/other.odin", name = "ELF_MAGIC"}))
	testing.expect(t, !format_magic_declaration_foreign({file = "tools/modustool/build/elf.odin", name = "ELF_MAGIC_TWO"}))
}
