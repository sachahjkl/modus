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

@(test)
format_magic_declaration_foreign_names_the_file_and_the_name :: proc(t: ^testing.T) {
	testing.expect(t, format_magic_declaration_foreign({file = "tools/modustool/build/elf.odin", name = "ELF_MAGIC"}))
	testing.expect(t, !format_magic_declaration_foreign({file = "tools/modustool/build/other.odin", name = "ELF_MAGIC"}))
	testing.expect(t, !format_magic_declaration_foreign({file = "tools/modustool/build/elf.odin", name = "ELF_MAGIC_TWO"}))
}
