package checks

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"
import "modus:contract/format_header"
import "modustool:foundation"

// The check of the format headers (src/md/data/format_headers.md, "The
// check"). One table, format_header.format_identities, holds the magic and
// the version of each binary format of the system that crosses time or
// machines. The check refuses two rows with one magic, a magic that is not
// 8 bytes, a version 0 and a name with no article; then it reads each
// source of the system and of the tool that is not a test, and refuses a
// constant whose name holds MAGIC outside the package of the table: a
// format of the system that declares its own magic has no row, and nothing
// keeps its magic unique. A format that another body defines keeps its own
// magic; the list below names each of its constants with the standard.

FORMAT_HEADER_CHECKED_FOLDERS :: [?]string {
	foundation.SOURCE_FOLDER_KERNEL,
	foundation.SOURCE_FOLDER_BOOT,
	foundation.SOURCE_FOLDER_MODULES,
	foundation.SOURCE_FOLDER_LIBRARY,
	foundation.SOURCE_FOLDER_OUTSIDE,
	foundation.TOOL_SOURCE_FOLDER,
}

// The package of the table: its constants name the header itself.
FORMAT_HEADER_PACKAGE_FOLDER :: foundation.SOURCE_FOLDER_CONTRACT + "/format_header/"

// A magic constant of a format that another body defines.
Foreign_Format_Magic :: struct {
	file:     string,
	name:     string,
	standard: string,
}

FOREIGN_FORMAT_CONSTANTS :: [?]Foreign_Format_Magic {
	{file = foundation.SOURCE_FOLDER_INTERNAL + "/network/dhcp_client/dhcp_client.odin", name = "MAGIC_COOKIE", standard = "DHCP, RFC 2131"},
	{file = foundation.SOURCE_FOLDER_CONTRACT + "/guest_os/guest_os.odin", name = "LINUX_BOOT_HEADER_MAGIC", standard = "the boot protocol of Linux"},
	{file = foundation.SOURCE_FOLDER_CONTRACT + "/guest_os/guest_os.odin", name = "PE_DOS_MAGIC", standard = "the PE format"},
	{file = foundation.SOURCE_FOLDER_CONTRACT + "/guest_os/guest_os.odin", name = "PE_OPT_MAGIC_PE32_PLUS", standard = "the PE format"},
	{file = foundation.SOURCE_FOLDER_MODULES + "/applications/doom/wad_header.odin", name = "IWAD_MAGIC", standard = "the WAD file of Doom"},
	{file = foundation.SOURCE_FOLDER_CONTRACT + "/guest_os/linux_boot.odin", name = "SETUP_HEADER_MAGIC", standard = "the boot protocol of Linux"},
	{file = foundation.SOURCE_FOLDER_CONTRACT + "/guest_os/virtio_mmio.odin", name = "VIRTIO_MAGIC", standard = "virtio MMIO"},
	{file = foundation.SOURCE_FOLDER_CONTRACT + "/venus_vulkan/venus_vulkan.odin", name = "SPIRV_MAGIC", standard = "SPIR-V"},
	{file = foundation.SOURCE_FOLDER_CONTRACT + "/webgpu_subset/webgpu_subset.odin", name = "SPIRV_MAGIC", standard = "SPIR-V"},
	{file = foundation.SOURCE_FOLDER_CONTRACT + "/wasm_runtime/wasm_runtime.odin", name = "WASM_MAGIC", standard = "the WebAssembly module"},
	{file = foundation.TOOL_SOURCE_FOLDER + "/build/browser_machine.odin", name = "WEBASSEMBLY_MAGIC", standard = "the WebAssembly module"},
	{file = foundation.TOOL_SOURCE_FOLDER + "/build/elf.odin", name = "ELF_MAGIC", standard = "ELF"},
	{file = foundation.TOOL_SOURCE_FOLDER + "/machine/network_block_device.odin", name = "NBD_MAGIC", standard = "NBD"},
	{file = foundation.TOOL_SOURCE_FOLDER + "/machine/network_block_device.odin", name = "NBD_OPTION_MAGIC", standard = "NBD"},
	{file = foundation.TOOL_SOURCE_FOLDER + "/machine/network_block_device.odin", name = "NBD_REPLY_MAGIC", standard = "NBD"},
	{file = foundation.TOOL_SOURCE_FOLDER + "/machine/network_block_device.odin", name = "NBD_REQUEST_MAGIC", standard = "NBD"},
	{file = foundation.TOOL_SOURCE_FOLDER + "/machine/network_block_device.odin", name = "NBD_SIMPLE_REPLY_MAGIC", standard = "NBD"},
	{file = foundation.TOOL_SOURCE_FOLDER + "/machine/peer_dhcp.odin", name = "DHCP_MAGIC_COOKIE", standard = "DHCP, RFC 2131"},
	{file = foundation.TOOL_SOURCE_FOLDER + "/resources/freedoom.odin", name = "IWAD_MAGIC", standard = "the WAD file of Doom"},
	{file = foundation.TOOL_SOURCE_FOLDER + "/resources/pointers.odin", name = "XCURSOR_MAGIC", standard = "Xcursor"},
}

// One constant whose name holds MAGIC, outside the table.
Format_Magic_Declaration :: struct {
	file: string,
	line: int,
	name: string,
}

// format_header_table_problems gives a sentence for each fault of the table.
format_header_table_problems :: proc(rows: [format_header.Format]format_header.Format_Identity) -> []string {
	problems := make([dynamic]string, context.temp_allocator)
	if rows[.None] != {} {
		append(&problems, "the format None must have an empty identity row")
	}
	for format in format_header.Format {
		if format == .None {
			continue
		}
		row := rows[format]
		if len(row.magic) != format_header.MAGIC_SIZE {
			append(&problems, fmt.tprintf("the format %v has a magic of %d bytes; a magic has %d bytes", format, len(row.magic), format_header.MAGIC_SIZE))
		}
		if row.version == 0 {
			append(&problems, fmt.tprintf("the format %v has the version 0; a version is 1 or more", format))
		}
		if !strings.has_prefix(row.name, "the ") {
			append(&problems, fmt.tprintf("the format %v has the name %q; a name starts with its article", format, row.name))
		}
		for other in format_header.Format {
			if other > format && rows[other].magic == row.magic {
				append(&problems, fmt.tprintf("the formats %v and %v have one magic %q; a magic names one format", format, other, row.magic))
			}
		}
	}
	return problems[:]
}

// format_magic_declarations_of_source finds each constant declaration whose
// name holds MAGIC in one source, past its comments.
format_magic_declarations_of_source :: proc(file, source: string) -> []Format_Magic_Declaration {
	found := make([dynamic]Format_Magic_Declaration, context.temp_allocator)
	rest := source
	line_number := 0
	for line in strings.split_lines_iterator(&rest) {
		line_number += 1
		code := line
		if comment := strings.index(code, "//"); comment >= 0 {
			code = code[:comment]
		}
		separator := strings.index(code, "::")
		if separator < 0 {
			continue
		}
		name := strings.trim_space(code[:separator])
		if name == "" || !strings.contains(name, "MAGIC") {
			continue
		}
		whole_name := true
		for character in transmute([]u8)name {
			if !is_name_byte(character) && character != '_' {
				whole_name = false
			}
		}
		if whole_name {
			append(&found, Format_Magic_Declaration{file = file, line = line_number, name = name})
		}
	}
	return found[:]
}

// A literal of the bytes of a magic of the table, outside the table: a
// string, a u64 written in hexadecimal (its bytes in little-endian order)
// or a run of character literals.
Format_Magic_Literal :: struct {
	file:    string,
	line:    int,
	format:  format_header.Format,
	literal: string,
}

// format_magic_literals_of_source finds each literal of one source, past
// its comments, whose bytes are the magic of a row of the table: a reader
// or a writer that does not go through the border of its format.
format_magic_literals_of_source :: proc(file, source: string, rows: [format_header.Format]format_header.Format_Identity) -> []Format_Magic_Literal {
	found := make([dynamic]Format_Magic_Literal, context.temp_allocator)
	rest := source
	line_number := 0
	for line in strings.split_lines_iterator(&rest) {
		line_number += 1
		code := line
		if comment := strings.index(code, "//"); comment >= 0 {
			code = code[:comment]
		}
		candidates := make([dynamic][]u8, context.temp_allocator)
		characters := make([dynamic]u8, context.temp_allocator)
		index := 0
		for index < len(code) {
			switch {
			case code[index] == '"':
				// A string literal, with its escapes decoded.
				bytes := make([dynamic]u8, context.temp_allocator)
				index += 1
				for index < len(code) && code[index] != '"' {
					if code[index] == '\\' && index + 1 < len(code) {
						escape := code[index + 1]
						if escape == 'x' && index + 3 < len(code) {
							value, value_ok := strconv.parse_u64_of_base(code[index + 2:index + 4], 16)
							append(&bytes, value_ok ? u8(value) : 0)
							index += 4
							continue
						}
						append(&bytes, escape == '0' ? 0 : escape)
						index += 2
						continue
					}
					append(&bytes, code[index])
					index += 1
				}
				append(&candidates, bytes[:])
				index += 1
			case code[index] == '\'' && index + 2 < len(code) && code[index + 2] == '\'':
				append(&characters, code[index + 1])
				index += 3
			case code[index] == '0' && index + 1 < len(code) && (code[index + 1] == 'x' || code[index + 1] == 'X') && (index == 0 || !is_name_byte(code[index - 1])):
				end := index + 2
				digits := make([dynamic]u8, context.temp_allocator)
				for end < len(code) && (is_name_byte(code[end]) || code[end] == '_') {
					if code[end] != '_' {
						append(&digits, code[end])
					}
					end += 1
				}
				if value, value_ok := strconv.parse_u64_of_base(string(digits[:]), 16); value_ok && len(digits) <= 16 {
					word := transmute([8]u8)value
					append(&candidates, slice.clone(word[:], context.temp_allocator))
				}
				index = end
			case:
				index += 1
			}
		}
		// A string and a word are the magic when they are equal to it; a run
		// of characters, when it holds it.
		character_run := len(candidates)
		append(&candidates, characters[:])
		for candidate, place in candidates {
			for format in format_header.Format {
				if format == .None {
					continue
				}
				magic := rows[format].magic
				if place == character_run ? strings.contains(string(candidate), magic) : string(candidate) == magic {
					append(&found, Format_Magic_Literal{file = file, line = line_number, format = format, literal = strings.trim_space(code)})
				}
			}
		}
	}
	return found[:]
}

// format_magic_declaration_foreign says if a declaration is a constant of
// a format that another body defines.
format_magic_declaration_foreign :: proc(declaration: Format_Magic_Declaration) -> bool {
	foreign_magics := FOREIGN_FORMAT_CONSTANTS
	for foreign_magic in foreign_magics {
		if foreign_magic.file == declaration.file && foreign_magic.name == declaration.name {
			return true
		}
	}
	return false
}

// format_header_check runs the check on the table and on the sources.
format_header_check :: proc() -> bool {
	problems := format_header_table_problems(format_header.format_identities)
	for problem in problems {
		fmt.eprintfln("modustool: %s: %s", FORMAT_HEADER_PACKAGE_FOLDER, problem)
	}

	files := make([dynamic]string, context.temp_allocator)
	folders := FORMAT_HEADER_CHECKED_FOLDERS
	for folder in folders {
		if os.is_dir(folder) {
			foundation.source_files_of_a_folder(folder, &files) or_return
		}
	}
	slice.sort(files[:])
	file_count := 0
	refused := 0
	for file in files {
		if source_is_a_test(file) || strings.has_prefix(file, FORMAT_HEADER_PACKAGE_FOLDER) {
			continue
		}
		source, read_ok := foundation.read_text_file_quiet(file)
		if !read_ok {
			fmt.eprintfln("modustool: %s cannot be read", file)
			return false
		}
		file_count += 1
		for declaration in format_magic_declarations_of_source(file, source) {
			if format_magic_declaration_foreign(declaration) {
				continue
			}
			fmt.eprintfln("modustool: %s:%d: the constant %s is a magic outside the table of the format headers: give its format a row in %s, and read its header with format_header.header_read", declaration.file, declaration.line, declaration.name, FORMAT_HEADER_PACKAGE_FOLDER)
			refused += 1
		}
		for literal in format_magic_literals_of_source(file, source, format_header.format_identities) {
			fmt.eprintfln("modustool: %s:%d: a literal holds the magic of the format %v outside %s: read and write it with format_header.header_read and format_header.header_write (%s)", literal.file, literal.line, literal.format, FORMAT_HEADER_PACKAGE_FOLDER, literal.literal)
			refused += 1
		}
	}
	if len(problems) > 0 || refused > 0 {
		fmt.eprintfln("modustool: test failed: %d faults of the table of the format headers, and %d magic constants or literals outside it", len(problems), refused)
		return false
	}
	format_count := len(format_header.Format) - 1
	foundation.test_passed_print("the %d formats of the table have %d different magics, and none of the %d source files that are not tests declares another magic of the system or writes a magic of the table as a literal", format_count, format_count, file_count)
	return true
}
