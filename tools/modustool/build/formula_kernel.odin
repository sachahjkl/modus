package build

import info "modus:contract/boot_info"
import module "modus:contract/module"
import "modus:contract/system_description"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:time"
import "modustool:foundation"

// Formula compiler integration for compiling Modus's kernel (`src/modulus/` ->
// `kernel.module`) with zero Odin or LLVM on the kernel code path:
//   1. Translates Modus sources via Formula's translator (`formula_boot_prepare`).
//   2. Compiles `modulus` with `formula --no-simd` (`TARGET_OS=Freestanding`)
//      into a relocatable ELF64 `ET_REL` object (`kernel_formula.o`) with:
//        - `.text`, `.data.rel.ro` (`PT_GNU_RELRO`), `.data`,
//        - `.stack_sizes` + `.rela.stack_sizes` (decoded from Formula prologues),
//        - `SHN_UNDEF` relocations for all `processor.asm` foreign procedures and
//          foreign assembly variables/labels (`interrupt_stubs`, `user_access_guard`,
//          `resume_return`, `ap_start_begin`, `ap_start_end`, and the register-trial
//          instruction/refusal labels).
//   3. Assembles `src/modulus/processor.asm` and `src/runtime/memory.asm`
//      (`-DWITHOUT_VECTOR_REGISTERS`) with `nasm -f elf64`.
//   4. Links `kernel_formula.o` + `processor.asm.o` + `memory.asm.o` with Modus's
//      `module_objects_link` (`ld.lld -shared -Bsymbolic --gc-sections -z now -z relro`).
//   5. Runs Modus's real kernel safety proofs on the linked ELF:
//        - `kernel_has_no_vector_instruction(listing)` (proving 0 forbidden x87/MMX/SSE/AVX
//          instructions across the entire linked kernel),
//        - `kernel_stack_frames_read` + `kernel_stack_measure` (measuring exact call-graph
//          stack depth from `.stack_sizes`).
//   6. Converts the linked ELF to `kernel.module` via Modus's existing `convert`
//      and validates it with `module.validate`.

// Flag for `modustool build --formula-kernel`.
BUILD_FORMULA_KERNEL_FLAG :: "--formula-kernel"

// Working folders and outputs under `build/formula/` for the Formula kernel build.
FORMULA_KERNEL_FOLDER :: FORMULA_BUILD_FOLDER + "/kernel"
FORMULA_KERNEL_OBJECTS_FOLDER :: FORMULA_KERNEL_FOLDER + "/objects"
FORMULA_KERNEL_LINKED_FILE :: FORMULA_KERNEL_FOLDER + "/linked.elf"
FORMULA_KERNEL_OUTPUT_FILE :: FORMULA_KERNEL_FOLDER + "/kernel.module"
FORMULA_KERNEL_STACK_MEASURE_FILE :: FORMULA_KERNEL_FOLDER + "/kernel_stack.measure"
FORMULA_KERNEL_BUILD_FILE :: FORMULA_MODUS_TREE_FOLDER + "/modus_kernel_build.fm"

// When true, `modustool build` compiles the main `kernel` module with Formula
// instead of Odin and LLVM. Opt-in via `--formula-kernel`.
build_formula_kernel := false

// Measured result of compiling Modus's kernel with Formula.
Formula_Kernel_Result :: struct {
	module_path:                 string,
	linked_path:                 string,
	module_bytes:                []u8,
	compile_time:                time.Duration,
	total_time:                  time.Duration,
	vector_instructions_scanned: int,
	vector_instructions_refused: int,
	stack_deepest_bytes:         int,
	stack_problems:              []string,
	stack_lines:                 []string,
	odin_bytes:                  int,
}

// Formula build program that compiles `modulus` (`src/modulus/`) and emits a
// relocatable ELF64 `ET_REL` object (`kernel_formula.o`) compatible with
// `nasm -f elf64` objects and Modus's `module_objects_link` + `convert`:
//   - Redirects Formula's `.data` allocations of the 8 `foreign _` assembly
//     variables/labels (`processor.asm`) to `SHN_UNDEF` global symbols.
//   - Places Formula's `.rodata` (which carries internal `R_X86_64_64` rebases)
//     in `.data.rel.ro` (`SHF_ALLOC | SHF_WRITE`) so `ld.lld -z relro` marks it
//     `PT_GNU_RELRO` and `convert` emits `{.Read, .Write, .Read_Only_After_Load}`.
//   - Emits `.stack_sizes` + `.rela.stack_sizes` by decoding every compiled
//     procedure's prologue frame size for Modus's `kernel_stack_frames_read`.
FORMULA_KERNEL_BUILD_SOURCE :: `module build

import "base:compiler"
import "formula:elf"

#run build()

Foreign_Global :: struct {
	name: string,
	size: int,
}

FOREIGN_GLOBALS :: [11]Foreign_Global{
	{"interrupt_stubs", 80 * 8},
	{"user_access_guard", 1},
	{"model_specific_register_trial_read_instruction", 1},
	{"model_specific_register_trial_write_instruction", 1},
	{"model_specific_register_trial_refused", 1},
	{"resume_return", 1},
	{"ap_start_begin", 1},
	{"ap_start_end", 1},
	{"edge_counting", 1},
	{"edge_counters", 1},
	{"edge_counter_count", 8},
}

KERNEL_SHSTRTAB :: [?]u8{
	0,                                                                              // 0
	'.', 't', 'e', 'x', 't', 0,                                                     // 1
	'.', 'd', 'a', 't', 'a', '.', 'r', 'e', 'l', '.', 'r', 'o', 0,                  // 7
	'.', 'd', 'a', 't', 'a', 0,                                                     // 20
	'.', 's', 't', 'a', 'c', 'k', '_', 's', 'i', 'z', 'e', 's', 0,                  // 26
	'.', 'r', 'e', 'l', 'a', '.', 't', 'e', 'x', 't', 0,                            // 39
	'.', 'r', 'e', 'l', 'a', '.', 'd', 'a', 't', 'a', '.', 'r', 'e', 'l', '.', 'r', 'o', 0, // 50
	'.', 'r', 'e', 'l', 'a', '.', 'd', 'a', 't', 'a', 0,                            // 68
	'.', 'r', 'e', 'l', 'a', '.', 's', 't', 'a', 'c', 'k', '_', 's', 'i', 'z', 'e', 's', 0, // 79
	'.', 'n', 'o', 't', 'e', '.', 'G', 'N', 'U', '-', 's', 't', 'a', 'c', 'k', 0,   // 97
	'.', 's', 'y', 'm', 't', 'a', 'b', 0,                                           // 113
	'.', 's', 't', 'r', 't', 'a', 'b', 0,                                           // 121
	'.', 's', 'h', 's', 't', 'r', 't', 'a', 'b', 0,                                 // 129
}

decode_prologue_frame :: proc(image: []u8, start: int, size: int) -> int {
	pos := start
	end := start + size
	frame := 0
	if pos + 4 <= end && image[pos] == 0x55 && image[pos + 1] == 0x48 && image[pos + 2] == 0x89 && image[pos + 3] == 0xE5 {
		frame += 8
		pos += 4
	}
	for pos < end {
		b := image[pos]
		if b >= 0x50 && b <= 0x57 {
			frame += 8
			pos += 1
		} else if b == 0x41 && pos + 1 < end && image[pos + 1] >= 0x50 && image[pos + 1] <= 0x57 {
			frame += 8
			pos += 2
		} else {
			break
		}
	}
	if pos + 4 <= end && image[pos] == 0x48 && image[pos + 1] == 0x83 && image[pos + 2] == 0xEC {
		frame += int(image[pos + 3])
	} else if pos + 7 <= end && image[pos] == 0x48 && image[pos + 1] == 0x81 && image[pos + 2] == 0xEC {
		imm := int(image[pos + 3]) | (int(image[pos + 4]) << 8) | (int(image[pos + 5]) << 16) | (int(image[pos + 6]) << 24)
		frame += imm
	}
	return frame
}

uleb128_size :: proc(value: int) -> int {
	v := value
	n := 1
	for v >= 0x80 {
		v >>= 7
		n += 1
	}
	return n
}

put_uleb128 :: proc(buf: []u8, at: int, value: int) -> int {
	v := value
	cursor := at
	for {
		b := u8(v & 0x7F)
		v >>= 7
		if v != 0 do b |= 0x80
		buf[cursor] = b
		cursor += 1
		if v == 0 do break
	}
	return cursor
}

write_kernel_object :: proc(w: compiler.Workspace, out_name: string) -> bool {
	image := compiler.output_image(w)
	rebases := compiler.output_rebases(w)
	code_refs := compiler.output_code_references(w)
	rodata_start := compiler.output_rodata_start(w)
	data_start := compiler.output_data_start(w)
	proc_count := compiler.procedure_count(w)
	foreign_total := compiler.foreign_count(w)

	assert(rodata_start >= 0 && data_start >= rodata_start && len(image) >= data_start && len(code_refs) % 3 == 0)

	fg_defs := FOREIGN_GLOBALS
	fg_data_off: [11]int
	fg_sym_idx: [11]int
	fg_present: [11]bool
	for i in 0 ..< len(fg_defs) {
		place := compiler.global_place(w, fg_defs[i].name)
		if place >= data_start {
			fg_data_off[i] = place - data_start
			fg_present[i] = true
		}
	}

	text_size := 0
	compiled_proc_count := 0
	stack_sizes_bytes := 0
	for index in 0 ..< proc_count {
		pstart := compiler.procedure_start(w, index)
		psize := compiler.procedure_size(w, index)
		if pstart + psize > text_size do text_size = pstart + psize
		if !compiler.procedure_is_foreign(w, index) && psize > 0 {
			compiled_proc_count += 1
			frame := decode_prologue_frame(image, pstart, psize)
			stack_sizes_bytes += 8 + uleb128_size(frame)
		}
	}
	// Each foreign jump stub is a 0-byte tail-call trampoline in the text section.
	compiled_proc_count += foreign_total
	stack_sizes_bytes += foreign_total * 9
	code_ref_count := len(code_refs) / 3
	for ref_index in 0 ..< code_ref_count {
		code_offset := int(code_refs[3 * ref_index + 0])
		if code_offset + 4 > text_size do text_size = code_offset + 4
	}
	for place in rebases {
		target := elf.get_u64(image, int(place))
		if target < rodata_start && target > text_size do text_size = target
	}
	assert(text_size > 0 && text_size <= rodata_start)

	rodata_size := data_start - rodata_start
	data_size := len(image) - data_start

	rela_text_count := code_ref_count + foreign_total
	rela_rodata_count := 0
	rela_data_count := 0
	for place in rebases {
		p := int(place)
		if p >= rodata_start && p + 8 <= data_start {
			rela_rodata_count += 1
		} else {
			assert(p >= data_start && p + 8 <= len(image))
			rela_data_count += 1
		}
	}
	rela_stack_count := compiled_proc_count

	section_count := 1
	text_shndx := section_count; section_count += 1
	rodata_shndx := 0
	if rodata_size > 0 { rodata_shndx = section_count; section_count += 1 }
	data_shndx := 0
	if data_size > 0 { data_shndx = section_count; section_count += 1 }
	stack_shndx := 0
	if stack_sizes_bytes > 0 { stack_shndx = section_count; section_count += 1 }
	rela_text_shndx := 0
	if rela_text_count > 0 { rela_text_shndx = section_count; section_count += 1 }
	rela_rodata_shndx := 0
	if rela_rodata_count > 0 { rela_rodata_shndx = section_count; section_count += 1 }
	rela_data_shndx := 0
	if rela_data_count > 0 { rela_data_shndx = section_count; section_count += 1 }
	rela_stack_shndx := 0
	if rela_stack_count > 0 { rela_stack_shndx = section_count; section_count += 1 }
	gnu_stack_shndx := section_count; section_count += 1
	symtab_shndx := section_count; section_count += 1
	strtab_shndx := section_count; section_count += 1
	shstrtab_shndx := section_count; section_count += 1

	max_symbols := 6 + proc_count + 2 * foreign_total + len(fg_defs) + 2
	symbols_bytes := compiler.bytes_new(max_symbols * size_of(elf.Object_Symbol))
	symbols := ([^]elf.Object_Symbol)(raw_data(symbols_bytes))[:max_symbols]
	proc_global_bytes := compiler.bytes_new(proc_count + 1)
	foreign_sym_bytes := compiler.bytes_new((foreign_total + 1) * size_of(int))
	foreign_sym_indices := ([^]int)(raw_data(foreign_sym_bytes))[:foreign_total + 1]

	sym_count := 1
	text_sym := sym_count
	symbols[sym_count] = elf.Object_Symbol{info = 0x03, section = text_shndx}
	sym_count += 1
	rodata_sym := 0
	if rodata_shndx > 0 {
		rodata_sym = sym_count
		symbols[sym_count] = elf.Object_Symbol{info = 0x03, section = rodata_shndx}
		sym_count += 1
	}
	data_sym := 0
	if data_shndx > 0 {
		data_sym = sym_count
		symbols[sym_count] = elf.Object_Symbol{info = 0x03, section = data_shndx}
		sym_count += 1
	}

	for index in 0 ..< proc_count {
		if compiler.procedure_is_foreign(w, index) do continue
		if compiler.procedure_size(w, index) <= 0 do continue
		pname := compiler.procedure_name(w, index)
		if elf.strings_equal(pname, "entry") || elf.strings_equal(pname, "kernel_interrupt") {
			proc_global_bytes[index] = 1
		}
	}

	for index in 0 ..< proc_count {
		if compiler.procedure_is_foreign(w, index) || proc_global_bytes[index] != 0 do continue
		psize := compiler.procedure_size(w, index)
		if psize <= 0 do continue
		pname := compiler.procedure_name(w, index)
		if len(pname) == 0 || elf.strings_equal(pname, "(literal)") do continue
		symbols[sym_count] = elf.Object_Symbol{
			name    = pname,
			info    = 0x02,
			section = text_shndx,
			value   = compiler.procedure_start(w, index),
			size    = psize,
		}
		sym_count += 1
	}
	for foreign_index in 0 ..< foreign_total {
		stub_place := compiler.foreign_place(w, foreign_index)
		symbols[sym_count] = elf.Object_Symbol{
			name    = "foreign_stub",
			info    = 0x02,
			section = text_shndx,
			value   = stub_place,
			size    = 6,
		}
		sym_count += 1
	}

	first_global_sym := sym_count

	for index in 0 ..< proc_count {
		if proc_global_bytes[index] == 0 do continue
		symbols[sym_count] = elf.Object_Symbol{
			name    = compiler.procedure_name(w, index),
			info    = 0x12,
			section = text_shndx,
			value   = compiler.procedure_start(w, index),
			size    = compiler.procedure_size(w, index),
		}
		sym_count += 1
	}

	first_undef_sym := sym_count
	for foreign_index in 0 ..< foreign_total {
		fname := compiler.foreign_name(w, foreign_index)
		existing := -1
		for sym_index in first_undef_sym ..< sym_count {
			if elf.strings_equal(symbols[sym_index].name, fname) {
				existing = sym_index
				break
			}
		}
		if existing >= 0 {
			foreign_sym_indices[foreign_index] = existing
		} else {
			foreign_sym_indices[foreign_index] = sym_count
			symbols[sym_count] = elf.Object_Symbol{
				name    = fname,
				info    = 0x10,
				section = 0,
			}
			sym_count += 1
		}
	}

	for i in 0 ..< len(fg_defs) {
		if !fg_present[i] do continue
		fg_sym_idx[i] = sym_count
		symbols[sym_count] = elf.Object_Symbol{
			name    = fg_defs[i].name,
			info    = 0x10,
			section = 0,
		}
		sym_count += 1
	}

	strtab_size := 1
	for sym_index in 1 ..< sym_count {
		if len(symbols[sym_index].name) > 0 do strtab_size += len(symbols[sym_index].name) + 1
	}
	shstrtab := KERNEL_SHSTRTAB

	sections: [16]elf.Object_Section
	cursor := 64

	text_offset := elf.align_up(cursor, 16)
	sections[text_shndx] = elf.Object_Section{name_offset = 1, kind = elf.SHT_PROGBITS, flags = elf.SHF_ALLOC | elf.SHF_EXECINSTR, offset = text_offset, size = text_size, align = 4096}
	cursor = text_offset + text_size

	rodata_offset := 0
	if rodata_shndx > 0 {
		rodata_offset = elf.align_up(cursor, 16)
		sections[rodata_shndx] = elf.Object_Section{name_offset = 7, kind = elf.SHT_PROGBITS, flags = elf.SHF_ALLOC | elf.SHF_WRITE, offset = rodata_offset, size = rodata_size, align = 4096}
		cursor = rodata_offset + rodata_size
	}

	data_offset := 0
	if data_shndx > 0 {
		data_offset = elf.align_up(cursor, 16)
		sections[data_shndx] = elf.Object_Section{name_offset = 20, kind = elf.SHT_PROGBITS, flags = elf.SHF_ALLOC | elf.SHF_WRITE, offset = data_offset, size = data_size, align = 4096}
		cursor = data_offset + data_size
	}

	stack_offset := 0
	if stack_shndx > 0 {
		stack_offset = elf.align_up(cursor, 8)
		sections[stack_shndx] = elf.Object_Section{name_offset = 26, kind = elf.SHT_PROGBITS, flags = 0, offset = stack_offset, size = stack_sizes_bytes, align = 1}
		cursor = stack_offset + stack_sizes_bytes
	}

	rela_text_offset := 0
	if rela_text_shndx > 0 {
		rela_text_offset = elf.align_up(cursor, 8)
		rela_text_size := rela_text_count * 24
		sections[rela_text_shndx] = elf.Object_Section{name_offset = 39, kind = elf.SHT_RELA, flags = elf.SHF_INFO_LINK, offset = rela_text_offset, size = rela_text_size, link = symtab_shndx, info = text_shndx, align = 8, entsize = 24}
		cursor = rela_text_offset + rela_text_size
	}

	rela_rodata_offset := 0
	if rela_rodata_shndx > 0 {
		rela_rodata_offset = elf.align_up(cursor, 8)
		rela_rodata_size := rela_rodata_count * 24
		sections[rela_rodata_shndx] = elf.Object_Section{name_offset = 50, kind = elf.SHT_RELA, flags = elf.SHF_INFO_LINK, offset = rela_rodata_offset, size = rela_rodata_size, link = symtab_shndx, info = rodata_shndx, align = 8, entsize = 24}
		cursor = rela_rodata_offset + rela_rodata_size
	}

	rela_data_offset := 0
	if rela_data_shndx > 0 {
		rela_data_offset = elf.align_up(cursor, 8)
		rela_data_size := rela_data_count * 24
		sections[rela_data_shndx] = elf.Object_Section{name_offset = 68, kind = elf.SHT_RELA, flags = elf.SHF_INFO_LINK, offset = rela_data_offset, size = rela_data_size, link = symtab_shndx, info = data_shndx, align = 8, entsize = 24}
		cursor = rela_data_offset + rela_data_size
	}

	rela_stack_offset := 0
	if rela_stack_shndx > 0 {
		rela_stack_offset = elf.align_up(cursor, 8)
		rela_stack_size := rela_stack_count * 24
		sections[rela_stack_shndx] = elf.Object_Section{name_offset = 79, kind = elf.SHT_RELA, flags = elf.SHF_INFO_LINK, offset = rela_stack_offset, size = rela_stack_size, link = symtab_shndx, info = stack_shndx, align = 8, entsize = 24}
		cursor = rela_stack_offset + rela_stack_size
	}

	sections[gnu_stack_shndx] = elf.Object_Section{name_offset = 97, kind = elf.SHT_PROGBITS, flags = 0, offset = cursor, size = 0, align = 1}

	symtab_offset := elf.align_up(cursor, 8)
	symtab_size := sym_count * 24
	sections[symtab_shndx] = elf.Object_Section{name_offset = 113, kind = elf.SHT_SYMTAB, flags = 0, offset = symtab_offset, size = symtab_size, link = strtab_shndx, info = first_global_sym, align = 8, entsize = 24}
	cursor = symtab_offset + symtab_size

	strtab_offset := cursor
	sections[strtab_shndx] = elf.Object_Section{name_offset = 121, kind = elf.SHT_STRTAB, flags = 0, offset = strtab_offset, size = strtab_size, align = 1}
	cursor = strtab_offset + strtab_size

	shstrtab_offset := cursor
	sections[shstrtab_shndx] = elf.Object_Section{name_offset = 129, kind = elf.SHT_STRTAB, flags = 0, offset = shstrtab_offset, size = len(shstrtab), align = 1}
	cursor = shstrtab_offset + len(shstrtab)

	section_headers_offset := elf.align_up(cursor, 8)
	total_size := section_headers_offset + section_count * 64
	result := compiler.bytes_new(total_size)

	copy(result[text_offset:text_offset + text_size], image[0:text_size])
	if rodata_shndx > 0 do copy(result[rodata_offset:rodata_offset + rodata_size], image[rodata_start:data_start])
	if data_shndx > 0 do copy(result[data_offset:data_offset + data_size], image[data_start:len(image)])

	if stack_shndx > 0 {
		s_cursor := 0
		r_cursor := rela_stack_offset
		for index in 0 ..< proc_count {
			if compiler.procedure_is_foreign(w, index) do continue
			psize := compiler.procedure_size(w, index)
			if psize <= 0 do continue
			pstart := compiler.procedure_start(w, index)
			frame := decode_prologue_frame(image, pstart, psize)
			elf.put_u64(result, stack_offset + s_cursor, 0)
			elf.put_rela(result, r_cursor, s_cursor, text_sym, elf.R_X86_64_64, pstart)
			r_cursor += 24
			s_cursor += 8
			s_cursor = put_uleb128(result, stack_offset + s_cursor, frame) - stack_offset
		}
		for foreign_index in 0 ..< foreign_total {
			stub_place := compiler.foreign_place(w, foreign_index)
			elf.put_u64(result, stack_offset + s_cursor, 0)
			elf.put_rela(result, r_cursor, s_cursor, text_sym, elf.R_X86_64_64, stub_place)
			r_cursor += 24
			s_cursor += 8
			s_cursor = put_uleb128(result, stack_offset + s_cursor, 0) - stack_offset
		}
	}

	rela_text_cursor := rela_text_offset
	for foreign_index in 0 ..< foreign_total {
		stub_place := compiler.foreign_place(w, foreign_index)
		result[text_offset + stub_place + 0] = 0xE9
		elf.put_u32(result, text_offset + stub_place + 1, 0)
		if stub_place + 5 < text_size do result[text_offset + stub_place + 5] = 0xCC
		elf.put_rela(result, rela_text_cursor, stub_place + 1, foreign_sym_indices[foreign_index], elf.R_X86_64_PLT32, -4)
		rela_text_cursor += 24
	}
	for ref_index in 0 ..< code_ref_count {
		code_offset := int(code_refs[3 * ref_index + 0])
		target_section := int(code_refs[3 * ref_index + 1])
		target_offset := int(code_refs[3 * ref_index + 2])
		target_sym := 0
		rel_addend := target_offset - 4
		if target_section == 1 {
			target_sym = rodata_sym
		} else if target_section == 2 {
			target_sym = data_sym
			for i in 0 ..< len(fg_defs) {
				if fg_present[i] && target_offset >= fg_data_off[i] && target_offset < fg_data_off[i] + fg_defs[i].size {
					target_sym = fg_sym_idx[i]
					rel_addend = (target_offset - fg_data_off[i]) - 4
					break
				}
			}
		}
		assert(target_sym != 0)
		elf.put_u32(result, text_offset + code_offset, 0)
		elf.put_rela(result, rela_text_cursor, code_offset, target_sym, elf.R_X86_64_PC32, rel_addend)
		rela_text_cursor += 24
	}

	rela_rodata_cursor := rela_rodata_offset
	rela_data_cursor := rela_data_offset
	for place in rebases {
		p := int(place)
		target := elf.get_u64(image, p)
		target_sym := 0
		addend := 0
		if target < rodata_start {
			target_sym = text_sym
			addend = target
		} else if target < data_start {
			target_sym = rodata_sym
			addend = target - rodata_start
		} else {
			target_sym = data_sym
			addend = target - data_start
			for i in 0 ..< len(fg_defs) {
				if fg_present[i] && addend >= fg_data_off[i] && addend < fg_data_off[i] + fg_defs[i].size {
					target_sym = fg_sym_idx[i]
					addend = addend - fg_data_off[i]
					break
				}
			}
		}
		assert(target_sym != 0)
		if p >= rodata_start && p + 8 <= data_start {
			sec_off := p - rodata_start
			elf.put_u64(result, rodata_offset + sec_off, 0)
			elf.put_rela(result, rela_rodata_cursor, sec_off, target_sym, elf.R_X86_64_64, addend)
			rela_rodata_cursor += 24
		} else {
			sec_off := p - data_start
			elf.put_u64(result, data_offset + sec_off, 0)
			elf.put_rela(result, rela_data_cursor, sec_off, target_sym, elf.R_X86_64_64, addend)
			rela_data_cursor += 24
		}
	}

	str_cursor := 1
	for sym_index in 1 ..< sym_count {
		sym := symbols[sym_index]
		name_off := 0
		if len(sym.name) > 0 {
			name_off = str_cursor
			str_cursor = elf.put_cstring(result, strtab_offset + str_cursor, sym.name) - strtab_offset
		}
		entry_at := symtab_offset + sym_index * 24
		elf.put_u32(result, entry_at + 0, name_off)
		result[entry_at + 4] = sym.info
		result[entry_at + 5] = 0
		elf.put_u16(result, entry_at + 6, sym.section)
		elf.put_u64(result, entry_at + 8, sym.value)
		elf.put_u64(result, entry_at + 16, sym.size)
	}
	for index in 0 ..< len(shstrtab) do result[shstrtab_offset + index] = shstrtab[index]
	for index in 0 ..< section_count {
		s := sections[index]
		elf.section_header(result, section_headers_offset + index * 64, s.name_offset, s.kind, s.flags, 0, s.offset, s.size, s.link, s.info, s.align, s.entsize)
	}
	result[0] = 0x7F; result[1] = u8('E'); result[2] = u8('L'); result[3] = u8('F')
	result[4] = 2; result[5] = 1; result[6] = 1
	elf.put_u16(result, 16, elf.ET_REL)
	elf.put_u16(result, 18, 0x3E)
	elf.put_u32(result, 20, 1)
	elf.put_u64(result, 40, section_headers_offset)
	elf.put_u16(result, 52, 64)
	elf.put_u16(result, 58, 64)
	elf.put_u16(result, 60, section_count)
	elf.put_u16(result, 62, shstrtab_shndx)
	return compiler.output_write(out_name, result, false)
}

build :: proc() {
	w := compiler.workspace_create()
	assert(compiler.workspace_compile(w, "modulus"))
	assert(write_kernel_object(w, "kernel_formula.o"))
}
`

// Stack measurement rules matching `kernel_stack_rules` in `kernel_stack.odin`,
// using Formula's unmangled procedure symbol names so `kernel_stack_measure`
// measures the Formula-linked kernel call graph directly.
formula_kernel_stack_rules := Kernel_Stack_Rules {
	entries = {
		{"kernel_interrupt", KERNEL_ENTRY_FRAME_BYTES + RETURN_ADDRESS_BYTES, "an entry from a process"},
		{"kernel_interrupt", REFUSED_RETURN_BYTES_ABOVE + KERNEL_ENTRY_FRAME_BYTES + RETURN_ADDRESS_BYTES, "a return that the processor refused"},
		{"first_run", RETURN_ADDRESS_BYTES, "the first run after the boot"},
		{"schedule_from_the_top", RETURN_ADDRESS_BYTES, "a fresh stack after a refused return"},
		{"processor_entry", RETURN_ADDRESS_BYTES, "the start of another processor"},
	},
	other_stack_entries = {"entry"},
	assembly_frames = {
		{"processor_stop", 0},
		{"idle_wait", 0},
		{"interrupt_window", 0},
		{"gdt_load", 8},
		{"kernel_enter", 0},
		{"resume", 0},
		{"stack_switch", 0},
		{"extended_state_save", 0},
		{"extended_state_restore", 0},
		{"extended_state_restore_and_read", 0},
		{"guest_enter", 64},
		{"model_specific_register_trial_read", 0},
		{"model_specific_register_trial_write", 0},
		{"copy_bytes_without_overlap", 8},
		{"memcpy", 8},
		{"copy_bytes_with_overlap", 0},
		{"memmove", 0},
		{"fill_bytes_with_value", 0},
		{"memset", 0},
		{"__sanitizer_cov_trace_pc_guard", 0},
	},
	recursions = {
		{"execute", 2},
		{"overflow", 0},
		{"tables_free", IOMMU_DOMAIN_TABLE_LEVELS_MOST},
		{"walk", info.PAGE_TABLE_LEVELS},
	},
	indirect_calls = {
		{"self_test", {}},
	},
	cycle_breaks = {
		{"lock_order_broken", "lock_take"},
		{"queue_push", "word_wake"},
		{"process_stop", "process_stop"},
	},
	not_run = {
		"foreign_stub",
		"bounds_failed",
		"bounds_text",
		"bounds_number",
		"iommu_windows_wanted",
		"ecam_target_read_32",
		"bridge_read",
		"stolen_time_record_load",
		"window_table_full",
	},
	interrupt_entry = "kernel_interrupt",
	idle_wait = "idle_wait",
	interrupt_windows = {"interrupt_window"},
	stack_bytes = KERNEL_STACK_BYTES,
	least_free_bytes = KERNEL_STACK_BYTES / STACK_LEAST_FREE_PART,
	interrupt_stacks = {
		{"the double fault", 4 * info.PAGE_SIZE, 4 * info.PAGE_SIZE / STACK_LEAST_FREE_PART, true},
		{"the non-maskable interrupt", 2 * info.PAGE_SIZE, 2 * info.PAGE_SIZE / STACK_LEAST_FREE_PART, true},
		{"the machine check", 2 * info.PAGE_SIZE, 2 * info.PAGE_SIZE / STACK_LEAST_FREE_PART, true},
		{"the debug exception", 2 * info.PAGE_SIZE, 2 * info.PAGE_SIZE / STACK_LEAST_FREE_PART, false},
	},
	report_callees = {
		"fault_report_begin",
		"log",
		"log_with_level",
		"fault_reason",
		"machine_stop_with_code",
		"bounds_failed",
	},
	nested_report_callees = {"fault_report_begin"},
	report_never_reaches = {"lock_take", "word_wake"},
	register_trials = {"model_specific_register_trial_read", "model_specific_register_trial_write"},
	refusal_callee = "register_trial_refusal_address",
}

// formula_kernel_description returns the `Module_Description` of the main
// kernel (`"kernel"`).
formula_kernel_description :: proc() -> (desc: foundation.Module_Description, found: bool) {
	for item in foundation.module_descriptions() {
		if item.form == .Kernel && item.name == system_description.KERNEL_ENTRY_NAME {
			return item, true
		}
	}
	return {}, false
}

// formula_kernel_compile_command returns the exact Formula compiler command
// that compiles `src/modulus/` (`--no-simd`, `TARGET_OS=Freestanding`) into
// `kernel_formula.o` inside `objects_folder`.
formula_kernel_compile_command :: proc(
	toolchain: Formula_Toolchain,
	objects_folder: string = FORMULA_KERNEL_OBJECTS_FOLDER,
	release := false,
	defines: []string = nil,
) -> []string {
	command := make([dynamic]string, context.temp_allocator)
	append(&command, toolchain.compiler_path, "--no-simd")
	if release {
		append(&command, "--release")
	}
	if toolchain.library_folder != "" {
		append(&command, "--collection", foundation.join("formula=", toolchain.library_folder))
	}
	append(&command,
		"--collection", foundation.join("modus=", FORMULA_MODUS_TREE_FOLDER, "/library/modus"),
		"--collection", foundation.join("internal=", FORMULA_MODUS_TREE_FOLDER, "/library/internal"),
		"--collection", foundation.join("modulus=", FORMULA_MODUS_TREE_FOLDER, "/modulus"),
		"--define", "TARGET_OS=Freestanding",
		"--define", test_build_checks ? "TEST_BUILD_CHECKS_LOCK_ORDER=true" : "TEST_BUILD_CHECKS_LOCK_ORDER=false",
		"--define", test_build_checks ? "TEST_BUILD_CHECKS_FRAME_SUMS=true" : "TEST_BUILD_CHECKS_FRAME_SUMS=false",
		"--define", test_build_checks ? "TEST_BUILD_CHECKS_PLACEMENT=true" : "TEST_BUILD_CHECKS_PLACEMENT=false",
	)
	has_edge_define := false
	edge_prefix := foundation.KERNEL_EDGE_COUNTERS_SETTING + "="
	for define in defines {
		if strings.has_prefix(define, edge_prefix) {
			has_edge_define = true
			break
		}
	}
	if !has_edge_define {
		append(&command, "--define", foundation.KERNEL_EDGE_COUNTERS_SETTING + "=false")
	}
	for define in defines {
		append(&command, "--define", define)
	}
	append(&command,
		"--out", objects_folder,
		"build", FORMULA_KERNEL_BUILD_FILE,
	)
	return command[:]
}

// formula_kernel_build compiles Modus's real kernel (`src/modulus/`) with
// Formula (`--no-simd`, zero Odin/LLVM), links it with `processor.asm` and
// `memory.asm -DWITHOUT_VECTOR_REGISTERS`, enforces Modus's real
// `kernel_has_no_vector_instruction` proof, measures stack depth via
// `kernel_stack_frames_read` + `kernel_stack_measure`, converts the linked ELF
// to `kernel.module` via `convert`, validates with `module.validate`, and
// writes `FORMULA_KERNEL_OUTPUT_FILE`.
formula_kernel_build :: proc(
	toolchain: Formula_Toolchain,
	desc: foundation.Module_Description,
	release := true,
	allocator := context.allocator,
	work_folder: string = FORMULA_KERNEL_FOLDER,
) -> (result: Formula_Kernel_Result, ok: bool) {
	if desc.form != .Kernel || desc.target != .Freestanding {
		fmt.eprintfln("modustool: formula_kernel_build: %s is not a freestanding kernel module", desc.name)
		return {}, false
	}
	total_started := time.tick_now()
	if !os.is_dir(FORMULA_MODUS_TREE_FOLDER + "/modulus") {
		formula_boot_prepare(toolchain) or_return
	}
	objects_folder := work_folder == FORMULA_KERNEL_FOLDER ? FORMULA_KERNEL_OBJECTS_FOLDER : foundation.join(work_folder, "/objects")
	linked_file := work_folder == FORMULA_KERNEL_FOLDER ? FORMULA_KERNEL_LINKED_FILE : foundation.join(work_folder, "/linked.elf")
	output_file := work_folder == FORMULA_KERNEL_FOLDER ? FORMULA_KERNEL_OUTPUT_FILE : foundation.join(work_folder, "/kernel.module")
	stack_measure_file := work_folder == FORMULA_KERNEL_FOLDER ? FORMULA_KERNEL_STACK_MEASURE_FILE : foundation.join(work_folder, "/kernel_stack.measure")

	foundation.make_folder(work_folder) or_return
	foundation.reset_folder(objects_folder) or_return

	if err := os.write_entire_file(FORMULA_KERNEL_BUILD_FILE, FORMULA_KERNEL_BUILD_SOURCE); err != nil {
		fmt.eprintfln("modustool: cannot write %s: %v", FORMULA_KERNEL_BUILD_FILE, err)
		return {}, false
	}

	// 1. Compile `src/modulus/` with Formula (`--no-simd`) -> `kernel_formula.o`.
	compile_started := time.tick_now()
	foundation.run(formula_kernel_compile_command(toolchain, objects_folder, release, desc.defines)) or_return
	compile_time := time.tick_since(compile_started)

	// 2. Assemble `processor.asm` and `memory.asm -DWITHOUT_VECTOR_REGISTERS` (identical to modules.odin).
	assembly := module_assembly_files(desc) or_return
	for source in assembly {
		name := source[strings.last_index(source, "/") + 1:]
		if source == RUNTIME_MEMORY {
			foundation.run({"nasm", "-f", "elf64", "-DWITHOUT_VECTOR_REGISTERS", "-o", foundation.join(objects_folder, "/", name, ".o"), source}) or_return
		} else if source == KERNEL_EDGE_COUNTERS_ASSEMBLY {
			foundation.run({"nasm", "-f", "elf64", "-DEDGE_COUNT=1", "-o", foundation.join(objects_folder, "/", name, ".o"), source}) or_return
		} else {
			foundation.run({"nasm", "-f", "elf64", "-o", foundation.join(objects_folder, "/", name, ".o"), source}) or_return
		}
	}

	// 3. Link `kernel_formula.o` + `processor.asm.o` + `memory.asm.o` with Modus's `module_objects_link`.
	description := describe_package_for_target(desc.source, desc.target, false) or_return
	export_names := make([dynamic]string, context.temp_allocator)
	for export in description.exports {
		append(&export_names, export.name)
	}
	module_objects_link(work_folder, objects_folder, export_names[:], linked_file) or_return

	// 4. Enforce Modus's real vector-instruction proof on the Formula-linked kernel.
	listing := kernel_listing(linked_file) or_return
	vec_check := vector_check_listing(listing)
	if !kernel_has_no_vector_instruction(listing) {
		return {}, false
	}

	// 5. Measure stack depth via `.stack_sizes` and `kernel_stack_measure`.
	elf_bytes := foundation.read_file(linked_file) or_return
	frames, frames_problem := kernel_stack_frames_read(elf_bytes)
	if frames_problem != "" {
		fmt.eprintfln("modustool: Formula kernel %s: cannot read .stack_sizes: %s", desc.name, frames_problem)
		return {}, false
	}
	stack_measure := kernel_stack_measure(desc.name, listing, frames, formula_kernel_stack_rules)
	if len(stack_measure.lines) > 0 {
		text := strings.join(stack_measure.lines[:], "\n", context.temp_allocator)
		_ = os.write_entire_file(stack_measure_file, text)
	} else if len(stack_measure.problems) > 0 {
		text := strings.join(stack_measure.problems[:], "\n", context.temp_allocator)
		_ = os.write_entire_file(stack_measure_file, text)
	}

	// 6. Convert linked ELF -> `kernel.module` using Modus's existing `convert`.
	description.about = desc.about
	category_problem: string
	description.category, category_problem = foundation.module_category_of_row(desc)
	if category_problem != "" {
		fmt.eprintfln("modustool: %s", category_problem)
		return {}, false
	}
	description.subjects = desc.subjects
	description.processes = desc.processes
	sources := formula_module_sources_collect(desc.source) or_return
	outputs, inputs := record_streams_of_sources(desc.source, sources) or_return
	record_streams_merge(&description, outputs, inputs) or_return
	description.budget.has_entry = description_has_entry(description)
	if description.budget.has_entry || description.budget.stated {
		description.budget.start_objects = start_objects_of_sources(desc.source, sources) or_return
		description.budget.start_budgets = start_budgets_of_sources(desc.source, sources) or_return
		description.budget.wiring_derived = floor_wiring_derived(desc.name, desc.source, sources) or_return
	}

	import_slot_symbols := make([dynamic]string, context.temp_allocator)
	module_file := convert(desc.name, elf_bytes, description, nil, &import_slot_symbols) or_return
	defer delete(module_file)
	if validation_error := module.validate(module_file); validation_error != .None {
		fmt.eprintfln("modustool: Formula kernel %s failed module.validate: %v", desc.name, validation_error)
		return {}, false
	}
	if err := os.write_entire_file(output_file, module_file); err != nil {
		fmt.eprintfln("modustool: cannot write %s: %v", output_file, err)
		return {}, false
	}

	odin_bytes := 0
	if existing, exists := os.read_entire_file(foundation.module_path(desc.name), context.temp_allocator); exists == nil {
		odin_bytes = len(existing)
	}

	stack_problems := make([]string, len(stack_measure.problems), allocator)
	for item, idx in stack_measure.problems {
		stack_problems[idx] = strings.clone(item, allocator)
	}
	stack_lines := make([]string, len(stack_measure.lines), allocator)
	for item, idx in stack_measure.lines {
		stack_lines[idx] = strings.clone(item, allocator)
	}

	return Formula_Kernel_Result{
		module_path                 = output_file,
		linked_path                 = linked_file,
		module_bytes                = slice.clone(module_file, allocator),
		compile_time                = compile_time,
		total_time                  = time.tick_since(total_started),
		vector_instructions_scanned = vec_check.instructions,
		vector_instructions_refused = len(vec_check.refused),
		stack_deepest_bytes         = stack_measure.deepest,
		stack_problems              = stack_problems,
		stack_lines                 = stack_lines,
		odin_bytes                  = odin_bytes,
	}, true
}

// formula_kernel_install builds the Formula kernel and installs it at
// `foundation.module_path(desc.name)` for `modustool build --formula-kernel`
// and `modustool build --formula-all`.
formula_kernel_install :: proc(toolchain: Formula_Toolchain, desc: foundation.Module_Description, release := true) -> (result: Formula_Kernel_Result, ok: bool) {
	work_folder := desc.name == system_description.KERNEL_ENTRY_NAME ? FORMULA_KERNEL_FOLDER : foundation.join(FORMULA_KERNEL_FOLDER, "/", desc.name)
	result = formula_kernel_build(toolchain, desc, release, work_folder = work_folder) or_return
	module_folder := foundation.join(foundation.module_build_folder, "/", desc.name)
	foundation.make_folder(module_folder) or_return
	if err := os.write_entire_file(foundation.module_path(desc.name), result.module_bytes); err != nil {
		fmt.eprintfln("modustool: cannot install Formula kernel %s: %v", foundation.module_path(desc.name), err)
		return {}, false
	}
	if debug_information {
		formula_module_debug_object_write(desc.name, desc.source, result.module_bytes, nil) or_return
	}
	_ = os.remove(module_compile_record_path(desc.name))
	_ = os.remove(module_convert_record_path(desc.name))
	_ = module_reached_facts_write(desc.name, nil)
	return result, true
}

// formula_kernel_volume_build builds one signed boot volume embedding the
// Formula-compiled `kernel.module` at `kernel_module_path` and a Formula-built
// `BOOTX64.EFI` (`formula_boot = true`).
formula_kernel_volume_build :: proc(
	toolchain: Formula_Toolchain,
	volume_path: string,
	image_path: string,
	kernel_module_path: string,
) -> bool {
	foundation.make_folder(BOOT_OBJECT_FOLDER) or_return
	system_key_write() or_return
	if !os.is_file(FORMULA_BOOT_BUILD_FILE) {
		formula_boot_prepare(toolchain) or_return
	}
	volume := Boot_Volume{
		path               = volume_path,
		image              = image_path,
		kernel             = system_description.KERNEL_ENTRY_NAME,
		kernel_module_path = kernel_module_path,
		formula_boot       = true,
	}
	return boot_volume_build(volume)
}
