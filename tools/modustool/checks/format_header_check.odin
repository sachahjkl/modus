package checks

import "core:fmt"
import "core:os"
import "core:slice"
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

FOREIGN_FORMAT_MAGICS :: [?]Foreign_Format_Magic {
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
	for format in format_header.Format {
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

// format_magic_declaration_foreign says if a declaration is a constant of
// a format that another body defines.
format_magic_declaration_foreign :: proc(declaration: Format_Magic_Declaration) -> bool {
	foreign_magics := FOREIGN_FORMAT_MAGICS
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
	}
	if len(problems) > 0 || refused > 0 {
		fmt.eprintfln("modustool: test failed: %d faults of the table of the format headers, and %d magic constants outside it", len(problems), refused)
		return false
	}
	foundation.test_passed_print("the %d formats of the table have %d different magics, and none of the %d source files that are not tests declares another magic of the system", len(format_header.Format), len(format_header.Format), file_count)
	return true
}
