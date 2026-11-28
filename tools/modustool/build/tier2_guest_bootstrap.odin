// Tier 2 seed-to-Odin guest bootstrap primitives, multi-stage guest_builder
// orchestration, and chibicc multi-unit c_builder recipe constructors
// (src/md/features/bootstrap.md).
//
// Provides:
//   1. An auditable 262-byte x86-64 Linux static ELF `hex0` bootstrap seed
//      alongside its annotated `hex0_x86_64.hex0` source: when executed on
//      Linux x86-64 (host or inside `guest_builder`), `hex0` assembles
//      `hex0_x86_64.hex0` byte-for-byte into itself (`blake3(seed) == blake3(stage1)`).
//   2. A second auditable hex0-authored x86-64 Linux ELF tool (`catm_x86_64.hex0`,
//      a 191-byte streaming concatenator corresponding to stage0-posix's `catm`),
//      assembled by Stage 1 `hex0` to demonstrate chained Tier 2 execution.
//   3. Real `guest_builder` multi-stage recipe builders (`tier2_guest_bootstrap_make`
//      and `tier2_stage3_guest_recipe_make`) producing validated
//      `plans_recipes.Recipe_Spec`, `guest_builder.Guest_Build_Spec`,
//      content-addressed private-store objects, and deterministic expected
//      `MODTREE1` output hashes for the executable `hex0` -> `catm` -> `M2-Planet`
//      stages, paired with an honest readiness table for downstream upstream stages
//      (`mes` -> `tcc` -> `gcc` -> `LLVM 18` -> `Odin` fork).
//   4. End-to-end Stage 3 verification (`tier2_stage3_m2_planet_verify`) running
//      unpatched upstream `stage0-posix` 1.9.1 from its 229-byte `hex0-seed`
//      through `M1` and `M2-Planet` with a stripped environment and no host C
//      compiler, proving upstream SHA-256 hash matches, `M2-Planet` fixed-point
//      self-rebuild, and deterministic C compilation into a runnable x86-64 ELF.
//   5. Real `c_builder` multi-unit recipe encoding (`bootstrap_chibicc_c_builder_recipe_make`)
//      turning the 14 chibicc C sources, `self_host/jump.s`, headers, and
//      `compile_record_at` export into canonical `plans_recipes.Recipe_Spec`
//      records executed by `recipes` through `c_builder`.
package build

import "core:crypto/sha2"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:time"
import "modus:contract/blake3"
import "modus:contract/declaration_eval"
import gb "modus:contract/guest_builder"
import pr "modus:contract/plans_recipes"
import "modus:contract/tree_hash"
import "modustool:foundation"

// Format property: exact byte length of the auditable x86-64 Linux ELF hex0 seed
// (64-byte ELF64 header + 56-byte PT_LOAD header + 142 bytes of machine code).
TIER2_HEX0_SEED_BYTES :: 262

// Format property: exact byte length of the hex0-assembled x86-64 Linux ELF catm
// streaming utility (64-byte ELF64 header + 56-byte PT_LOAD header + 71 bytes code).
TIER2_CATM_ELF_BYTES :: 191

// Plan value: frozen epoch timestamp 0 for deterministic Tier 2 guest stages.
TIER2_FROZEN_EPOCH :: u64(0)

// Plan value: 128 MiB guest RAM and 1 MiB output disk bound for stage0 hex0/catm.
TIER2_STAGE0_MEMORY_PAGES :: u64(32_768)
TIER2_STAGE0_OUTPUT_BYTES :: u64(1024 * 1024)
TIER2_STAGE0_EXITS_MOST :: u64(200_000_000)

// Environment variable exported by flake.nix pointing to unpatched upstream
// stage0-posix 1.9.1 source tree.
STAGE0_POSIX_SOURCE_ENV :: "STAGE0_POSIX_SOURCE"

// Pinned upstream stage0-posix release metadata matching flake.nix (zero patches).
TIER2_STAGE0_POSIX_RELEASE :: "oriansj/stage0-posix@Release_1.9.1"
TIER2_STAGE0_POSIX_ARCHIVE_SHA256_SRI :: "sha256-9P3aZ13pCrA0/TRn70PN3/YbPTcvjg5cLSXRRfIkIm8="

// Format property: exact byte length of upstream stage0-posix 1.9.1 AMD64 hex0-seed.
TIER2_STAGE0_POSIX_HEX0_SEED_BYTES :: 229

// Format property: canonical SHA-256 digests published in upstream
// stage0-posix 1.9.1 amd64.answers for the core AMD64 Stage 3 binaries.
TIER2_STAGE0_POSIX_M1_SHA256 :: "fc68c115384852b827a35b607de382592a475c324e1e11ca7cf5b9e840ce15a9"
TIER2_STAGE0_POSIX_HEX2_SHA256 :: "f782df6d59f7ff930e67f34dde7ea62288b12d6d1a0b036ef465ad06b4a4b97a"
TIER2_STAGE0_POSIX_KAEM_SHA256 :: "6364de59b36f8575fd938779476a9a121878fc0e2d65cc01ae5372aad2d028b5"
TIER2_STAGE0_POSIX_BLOOD_ELF_SHA256 :: "6d1c534225ac7a3e74e29cb17579f5dd720547c19e7eea6bfe742326fb4a0bc7"
TIER2_STAGE0_POSIX_M2_PLANET_SHA256 :: "7cf19de29a4ae63637898f6093d0526b73108040ab3634f11232030439602fc1"

// Plan value: 256 MiB guest RAM, 4 MiB output disk bound, and exit ceiling for
// Stage 3 stage0-posix AMD64 execution inside guest_builder.
TIER2_STAGE3_MEMORY_PAGES :: u64(65_536)
TIER2_STAGE3_OUTPUT_BYTES :: u64(4 * 1024 * 1024)
TIER2_STAGE3_EXITS_MOST :: u64(2_000_000_000)

// Exact guest commands executed by linux_build_init for Stages 1, 2, and 3.
TIER2_STAGE1_HEX0_COMMAND :: "cp hex0 /tmp/hex0 && chmod 755 /tmp/hex0 && /tmp/hex0 < hex0_x86_64.hex0 > /outputs/hex0"
TIER2_STAGE2_CATM_COMMAND :: "cp hex0_stage1/hex0 /tmp/hex0 && chmod 755 /tmp/hex0 && /tmp/hex0 < catm_x86_64.hex0 > /outputs/catm"
TIER2_STAGE3_M2_PLANET_COMMAND :: "cp -r stage0_posix /tmp/s && cd /tmp/s && chmod 755 bootstrap-seeds/POSIX/AMD64/hex0-seed && mkdir -p AMD64/artifact AMD64/bin && ./bootstrap-seeds/POSIX/AMD64/hex0-seed AMD64/hex0_AMD64.hex0 AMD64/artifact/hex0 && ./AMD64/artifact/hex0 AMD64/kaem-minimal.hex0 AMD64/artifact/kaem-0 && ./AMD64/artifact/kaem-0 AMD64/mescc-tools-mini-kaem.kaem && ./AMD64/bin/kaem --strict --file AMD64/kaem.run && cp AMD64/bin/M1 AMD64/bin/M2-Planet AMD64/bin/hex2 /outputs/"

#assert(len(TIER2_STAGE3_M2_PLANET_COMMAND) <= gb.MAX_COMMAND_BYTES)

// Minimal C probe compiled by bootstrapped M2-Planet -> M1 -> hex2 to verify
// runnable x86-64 code generation and deterministic output across two runs.
TIER2_STAGE3_PROBE_C_SOURCE :: `int add(int a, int b) {
	return a + b;
}

int main() {
	int sum = add(19, 23);
	fputs("modus-m2-planet-ok\n", stdout);
	return sum;
}
`
TIER2_STAGE3_PROBE_EXPECTED_STDOUT :: "modus-m2-planet-ok\n"
TIER2_STAGE3_PROBE_EXPECTED_EXIT :: 42

// Pinned upstream commits from flake.nix for the final Tier 2 targets.
TIER2_PINNED_LLVM18_DSE_COMMIT :: "c833746c6c062677a040d18d837c7fad71939171"
TIER2_PINNED_ODIN_FORK_COMMIT :: "746fb85303f7740eb4116af35a994712043fc0e1"

// Closed set describing whether a Tier 2 bootstrap stage currently executes
// end-to-end inside guest_builder or awaits pinned upstream source archives.
Tier2_Stage_Readiness :: enum u8 {
	None                          = 0,
	Executable_In_Guest           = 1,
	Gated_Upstream_Archive_Pin    = 2,
	Gated_Multi_Hour_Guest_Budget = 3,
}

// Honest status descriptor for each stage in the Tier 2 seed-to-Odin chain.
Tier2_Stage_Status :: struct {
	name:           string,
	upstream_stage: string,
	readiness:      Tier2_Stage_Readiness,
	pinned_ref:     string,
	command:        string,
}

// Packaged store objects and cryptographic hashes for one executable Tier 2
// guest_builder stage.
Tier2_Guest_Stage_Bundle :: struct {
	name:            string,
	recipe_hash:     blake3.Hash,
	expected_output: blake3.Hash,
	expected_binary: []u8,
	expected_hash:   blake3.Hash,
}

// Complete multi-stage Tier 2 guest_builder bundle ready for private-store packing.
Tier2_Guest_Bootstrap_Bundle :: struct {
	objects:       [dynamic]Module_File,
	hex0_seed:     []u8,
	hex0_hash:     blake3.Hash,
	stage1_hex0:   Tier2_Guest_Stage_Bundle,
	stage2_catm:   Tier2_Guest_Stage_Bundle,
}

// Annotated hex0 source for the 262-byte x86-64 Linux static ELF `hex0` seed.
// Reads hex0 source from stdin (fd 0), skips `#`/`;` line comments and non-hex
// whitespace, packs each pair of hex digits into one byte on stdout (fd 1),
// and exits with code 0 on EOF. Assembling this text with `hex0` reproduces
// the exact 262-byte seed binary.
TIER2_HEX0_X86_64_SOURCE :: `# Auditable x86-64 Linux static ELF hex0 bootstrap seed (262 bytes)
# Base load address: 0x00400000; entry point: 0x00400078

# ---- ELF64 Header (64 bytes, 0x00..0x3F) ----
7F 45 4C 46             # e_ident[0..3]: ELF magic
02 01 01 00             # ELFCLASS64, ELFDATA2LSB, EV_CURRENT, ELFOSABI_NONE
00 00 00 00 00 00 00 00 # e_ident padding
02 00                   # e_type: ET_EXEC
3E 00                   # e_machine: EM_X86_64
01 00 00 00             # e_version: 1
78 00 40 00 00 00 00 00 # e_entry: 0x00400078
40 00 00 00 00 00 00 00 # e_phoff: 64
00 00 00 00 00 00 00 00 # e_shoff: 0
00 00 00 00             # e_flags: 0
40 00                   # e_ehsize: 64
38 00                   # e_phentsize: 56
01 00                   # e_phnum: 1
00 00 00 00 00 00       # e_shentsize, e_shnum, e_shstrndx

# ---- ELF64 Program Header (56 bytes, 0x40..0x77) ----
01 00 00 00             # p_type: PT_LOAD
05 00 00 00             # p_flags: PF_R | PF_X
00 00 00 00 00 00 00 00 # p_offset: 0
00 00 40 00 00 00 00 00 # p_vaddr: 0x00400000
00 00 40 00 00 00 00 00 # p_paddr: 0x00400000
06 01 00 00 00 00 00 00 # p_filesz: 262 (0x106)
06 01 00 00 00 00 00 00 # p_memsz: 262 (0x106)
00 10 00 00 00 00 00 00 # p_align: 0x1000

# ---- Machine Code (142 bytes, 0x78..0x105) ----
48 83 EC 10             # +00: sub $16, %rsp
45 31 E4                # +04: xor %r12d, %r12d       ; toggle = 0
45 31 ED                # +07: xor %r13d, %r13d       ; accum = 0

# loop (+0A): read 1 byte from stdin
31 C0                   # +0A: xor %eax, %eax         ; SYS_read = 0
31 FF                   # +0C: xor %edi, %edi         ; fd = 0
48 89 E6                # +0E: mov %rsp, %rsi         ; buf = rsp
BA 01 00 00 00          # +11: mov $1, %edx           ; count = 1
0F 05                   # +16: syscall
48 85 C0                # +18: test %rax, %rax
7E 68                   # +1B: jle done (+85)
0F B6 04 24             # +1D: movzbl (%rsp), %eax
3C 23                   # +21: cmp $0x23, %al         ; '#'
74 45                   # +23: je comment (+6A)
3C 3B                   # +25: cmp $0x3B, %al         ; ';'
74 41                   # +27: je comment (+6A)
2C 30                   # +29: sub $0x30, %al         ; '0'..'9'
3C 0A                   # +2B: cmp $10, %al
72 0E                   # +2D: jb got_nibble (+3D)
2C 11                   # +2F: sub $0x11, %al         ; 'A'..'F'
3C 06                   # +31: cmp $6, %al
72 06                   # +33: jb got_alpha (+3B)
2C 20                   # +35: sub $0x20, %al         ; 'a'..'f'
3C 06                   # +37: cmp $6, %al
73 CF                   # +39: jae loop (+0A)

# got_alpha (+3B)
04 0A                   # +3B: add $10, %al

# got_nibble (+3D)
41 C1 E5 04             # +3D: shl $4, %r13d
41 09 C5                # +41: or %eax, %r13d
41 83 F4 01             # +44: xor $1, %r12d
75 C0                   # +48: jnz loop (+0A)
44 88 6C 24 01          # +4A: mov %r13b, 1(%rsp)
B8 01 00 00 00          # +4F: mov $1, %eax           ; SYS_write = 1
BF 01 00 00 00          # +54: mov $1, %edi           ; fd = 1
48 8D 74 24 01          # +59: lea 1(%rsp), %rsi
BA 01 00 00 00          # +5E: mov $1, %edx
0F 05                   # +63: syscall
45 31 ED                # +65: xor %r13d, %r13d
EB A0                   # +68: jmp loop (+0A)

# comment (+6A): skip bytes until '\n' (0x0A) or EOF
31 C0                   # +6A: xor %eax, %eax
31 FF                   # +6C: xor %edi, %edi
48 89 E6                # +6E: mov %rsp, %rsi
BA 01 00 00 00          # +71: mov $1, %edx
0F 05                   # +76: syscall
48 85 C0                # +78: test %rax, %rax
7E 08                   # +7B: jle done (+85)
80 3C 24 0A             # +7D: cmpb $0x0A, (%rsp)
75 E7                   # +81: jne comment (+6A)
EB 85                   # +83: jmp loop (+0A)

# done (+85): exit(0)
B8 3C 00 00 00          # +85: mov $60, %eax          ; SYS_exit = 60
31 FF                   # +8A: xor %edi, %edi
0F 05                   # +8C: syscall
`

// Annotated hex0 source for a minimal 191-byte x86-64 Linux static ELF
// streaming copy/concatenation utility (`catm`), assembled by Stage 1 `hex0`.
// Copies stdin to stdout in 1 KiB chunks (handling short writes) and exits 0.
TIER2_CATM_X86_64_SOURCE :: `# Auditable x86-64 Linux static ELF catm stream utility (191 bytes)
# Base load address: 0x00400000; entry point: 0x00400078

# ---- ELF64 Header (64 bytes, 0x00..0x3F) ----
7F 45 4C 46 02 01 01 00 00 00 00 00 00 00 00 00
02 00 3E 00 01 00 00 00
78 00 40 00 00 00 00 00 # e_entry: 0x00400078
40 00 00 00 00 00 00 00 # e_phoff: 64
00 00 00 00 00 00 00 00
00 00 00 00
40 00 38 00 01 00 00 00 00 00 00 00

# ---- ELF64 Program Header (56 bytes, 0x40..0x77) ----
01 00 00 00 05 00 00 00
00 00 00 00 00 00 00 00
00 00 40 00 00 00 00 00
00 00 40 00 00 00 00 00
BF 00 00 00 00 00 00 00 # p_filesz: 191 (0xBF)
BF 00 00 00 00 00 00 00 # p_memsz: 191 (0xBF)
00 10 00 00 00 00 00 00

# ---- Machine Code (71 bytes, 0x78..0xBE) ----
48 81 EC 00 04 00 00    # +00: sub $1024, %rsp

# copy_loop (+07): read(0, rsp, 1024)
31 C0                   # +07: xor %eax, %eax         ; SYS_read = 0
31 FF                   # +09: xor %edi, %edi         ; fd = 0
48 89 E6                # +0B: mov %rsp, %rsi
BA 00 04 00 00          # +0E: mov $1024, %edx
0F 05                   # +13: syscall
48 85 C0                # +15: test %rax, %rax
7E 24                   # +18: jle done (+3E)
49 89 C4                # +1A: mov %rax, %r12         ; remaining
48 89 E6                # +1D: mov %rsp, %rsi

# write_loop (+20): write(1, rsi, r12)
B8 01 00 00 00          # +20: mov $1, %eax           ; SYS_write = 1
BF 01 00 00 00          # +25: mov $1, %edi           ; fd = 1
4C 89 E2                # +2A: mov %r12, %rdx
0F 05                   # +2D: syscall
48 85 C0                # +2F: test %rax, %rax
7E 0A                   # +32: jle done (+3E)
48 01 C6                # +34: add %rax, %rsi
49 29 C4                # +37: sub %rax, %r12
75 E4                   # +3A: jnz write_loop (+20)
EB C9                   # +3C: jmp copy_loop (+07)

# done (+3E): exit(0)
B8 3C 00 00 00          # +3E: mov $60, %eax          ; SYS_exit = 60
31 FF                   # +43: xor %edi, %edi
0F 05                   # +45: syscall
`

// Honest readiness table for the full Tier 2 seed-to-Odin chain.
@(rodata)
TIER2_BOOTSTRAP_STAGES := [?]Tier2_Stage_Status {
	{
		name           = "hex0_self_host",
		upstream_stage = "hex0_seed",
		readiness      = .Executable_In_Guest,
		pinned_ref     = "auditable-262B-x86_64-elf-seed",
		command        = TIER2_STAGE1_HEX0_COMMAND,
	},
	{
		name           = "stage0_catm",
		upstream_stage = "hex0_self_host",
		readiness      = .Executable_In_Guest,
		pinned_ref     = "auditable-191B-x86_64-elf-catm",
		command        = TIER2_STAGE2_CATM_COMMAND,
	},
	{
		name           = "m2_planet",
		upstream_stage = "stage0_catm",
		readiness      = .Executable_In_Guest,
		pinned_ref     = TIER2_STAGE0_POSIX_RELEASE + " (" + TIER2_STAGE0_POSIX_ARCHIVE_SHA256_SRI + ")",
		command        = TIER2_STAGE3_M2_PLANET_COMMAND,
	},
	{
		name           = "mes",
		upstream_stage = "m2_planet",
		readiness      = .Gated_Upstream_Archive_Pin,
		pinned_ref     = "gnu-mes (pending flake.nix source archive pin)",
		command        = "/inputs/m2_planet/M2-Planet --build-mes",
	},
	{
		name           = "tcc",
		upstream_stage = "mes",
		readiness      = .Gated_Upstream_Archive_Pin,
		pinned_ref     = "tinycc (pending flake.nix source archive pin)",
		command        = "/inputs/mes/mescc --build-tcc",
	},
	{
		name           = "gcc",
		upstream_stage = "tcc",
		readiness      = .Gated_Multi_Hour_Guest_Budget,
		pinned_ref     = "gcc-4.7 -> gcc-14 (pending flake.nix archive pin and multi-hour guest budget)",
		command        = "/inputs/tcc/tcc --build-gcc-chain",
	},
	{
		name           = "llvm_18",
		upstream_stage = "gcc",
		readiness      = .Gated_Multi_Hour_Guest_Budget,
		pinned_ref     = "llvm-18 + DSE commit " + TIER2_PINNED_LLVM18_DSE_COMMIT,
		command        = "/inputs/gcc/g++ --build-llvm18-pinned",
	},
	{
		name           = "odin_fork",
		upstream_stage = "llvm_18",
		readiness      = .Gated_Multi_Hour_Guest_Budget,
		pinned_ref     = "sachahjkl/Odin@" + TIER2_PINNED_ODIN_FORK_COMMIT,
		command        = "/inputs/llvm_18/clang++ --build-odin-fork",
	},
}

// Pure reference hex0 decoder used on the host to verify the auditable seed
// source matches its binary byte-for-byte. Refuses empty input or an odd nibble.
tier2_hex0_assemble_reference :: proc(source: string, allocator := context.allocator) -> (output: []u8, ok: bool) {
	out := make([dynamic]u8, allocator)
	in_comment := false
	has_high := false
	high: u8 = 0

	for i in 0 ..< len(source) {
		ch := source[i]
		if in_comment {
			if ch == '\n' {
				in_comment = false
			}
			continue
		}
		if ch == '#' || ch == ';' {
			in_comment = true
			continue
		}
		nibble: u8
		is_hex := false
		switch ch {
		case '0' ..= '9':
			nibble = ch - '0'
			is_hex = true
		case 'A' ..= 'F':
			nibble = ch - 'A' + 10
			is_hex = true
		case 'a' ..= 'f':
			nibble = ch - 'a' + 10
			is_hex = true
		}
		if !is_hex {
			continue
		}
		if !has_high {
			high = nibble
			has_high = true
		} else {
			append(&out, (high << 4) | nibble)
			has_high = false
		}
	}
	if has_high || len(out) == 0 {
		delete(out)
		return nil, false
	}
	return out[:], true
}

// Compute the canonical MODTREE1 output tree hash produced by guest_builder
// when a guest stage writes `files` into `/outputs` under TIER2_FROZEN_EPOCH.
tier2_expected_output_tree_hash :: proc(files: []gb.Disk_File_Input) -> (root_hash: blake3.Hash, ok: bool) {
	image := make([]u8, 16 * 1024, context.temp_allocator)
	if _, refusal := gb.pack_disk_image(.Output_Writable, files, TIER2_FROZEN_EPOCH, image); refusal != .None {
		return {}, false
	}
	workspace := new(gb.Disk_Unpack_Workspace, context.temp_allocator)
	tree := make([]u8, tree_hash.MAX_ENCODED_TREE_BYTES, context.temp_allocator)
	_, unpacked, refusal := gb.unpack_output_disk(image, u64(len(image)), workspace, tree)
	return unpacked, refusal == .None
}

// Build the canonical multi-stage Tier 2 guest_builder recipes (Stage 1
// hex0 self-assembly -> Stage 2 catm assembly) and their content-addressed
// store objects for execution in `recipes` / `guest_builder`.
tier2_guest_bootstrap_make :: proc(kernel: []u8, archive: []u8, allocator := context.temp_allocator) -> (bundle: Tier2_Guest_Bootstrap_Bundle, ok: bool) {
	if len(kernel) == 0 || len(archive) == 0 {
		return {}, false
	}
	hex0_bin, hex0_ok := tier2_hex0_assemble_reference(TIER2_HEX0_X86_64_SOURCE, allocator)
	if !hex0_ok || len(hex0_bin) != TIER2_HEX0_SEED_BYTES {
		return {}, false
	}
	catm_bin, catm_ok := tier2_hex0_assemble_reference(TIER2_CATM_X86_64_SOURCE, allocator)
	if !catm_ok || len(catm_bin) != TIER2_CATM_ELF_BYTES {
		return {}, false
	}

	bundle.objects = make([dynamic]Module_File, allocator)
	bundle.hex0_seed = hex0_bin
	bundle.hex0_hash = blake3.hash(hex0_bin)

	seen := make(map[string]bool, 16, context.temp_allocator)
	blob_add :: proc(bundle: ^Tier2_Guest_Bootstrap_Bundle, seen: ^map[string]bool, bytes: []u8, alloc := context.temp_allocator) -> blake3.Hash {
		h := blake3.hash(bytes)
		name_rec := pr.blob_object_name(h)
		name := strings.clone(pr.private_object_name_text(&name_rec), alloc)
		if !seen[name] {
			seen[name] = true
			append(&bundle.objects, Module_File{name = name, bytes = bytes})
		}
		return h
	}

	kernel_hash := blob_add(&bundle, &seen, kernel, allocator)
	_ = blob_add(&bundle, &seen, archive, allocator)
	hex0_src_bytes := transmute([]u8)string(TIER2_HEX0_X86_64_SOURCE)
	catm_src_bytes := transmute([]u8)string(TIER2_CATM_X86_64_SOURCE)
	hex0_bin_hash := blob_add(&bundle, &seen, hex0_bin, allocator)
	hex0_src_hash := blob_add(&bundle, &seen, hex0_src_bytes, allocator)
	catm_src_hash := blob_add(&bundle, &seen, catm_src_bytes, allocator)

	// Stage 1: hex0 seed assembles hex0_x86_64.hex0 into /outputs/hex0.
	stage1_out_files := [1]gb.Disk_File_Input{{path = "hex0", content = hex0_bin}}
	stage1_expected_tree := tier2_expected_output_tree_hash(stage1_out_files[:]) or_return

	make_stage_recipe :: proc(
		bundle: ^Tier2_Guest_Bootstrap_Bundle,
		seen: ^map[string]bool,
		kernel_hash: blake3.Hash,
		archive: []u8,
		command: string,
		inputs: []pr.Recipe_Input,
		alloc := context.temp_allocator,
	) -> (recipe_hash: blake3.Hash, ok: bool) {
		guest: gb.Guest_Build_Spec
		guest.kernel_hash = kernel_hash
		guest.root_image_hash = kernel_hash
		guest.frozen_epoch_seconds = TIER2_FROZEN_EPOCH
		guest.memory_pages = TIER2_STAGE0_MEMORY_PAGES
		guest.output_size_bound = TIER2_STAGE0_OUTPUT_BYTES
		guest.max_guest_exits = TIER2_STAGE0_EXITS_MOST
		guest.allow_network = false
		guest.allow_real_clock = false
		guest.allow_writable_inputs = false
		if gb.build_spec_set_command(&guest, command) != .None {
			return {}, false
		}
		if gb.build_spec_set_initial_archive(&guest, archive) != .None {
			return {}, false
		}

		spec := new(pr.Recipe_Spec, context.temp_allocator)
		spec.builder_hash = pr.guest_builder_hash()
		spec.output_kind = .Tree
		spec.source_date_unix = TIER2_FROZEN_EPOCH
		spec.output_block_limit = TIER2_STAGE0_OUTPUT_BYTES / gb.GUEST_PAGE_BYTES
		spec.input_count = u32(len(inputs))
		for inp, idx in inputs {
			spec.inputs[idx] = inp
		}
		written, spec_refusal := gb.encode_build_spec(&guest, spec.arguments[:])
		if spec_refusal != .None {
			return {}, false
		}
		spec.arguments_length = u32(written)
		rh, hash_ref := pr.recipe_hash(spec)
		if hash_ref != .None {
			return {}, false
		}
		recipe_buf := make([]u8, pr.MAX_RECIPE_OBJECT_BYTES, alloc)
		rec_written, enc_ref := pr.recipe_object_encode(spec, recipe_buf)
		if enc_ref != .None {
			return {}, false
		}
		rec_name_rec := pr.recipe_object_name(rh)
		rec_name := strings.clone(pr.private_object_name_text(&rec_name_rec), alloc)
		if !seen[rec_name] {
			seen[rec_name] = true
			append(&bundle.objects, Module_File{name = rec_name, bytes = recipe_buf[:rec_written]})
		}
		return rh, true
	}

	s1_in0, r0 := pr.recipe_input_make("hex0", .Blob, hex0_bin_hash)
	s1_in1, r1 := pr.recipe_input_make("hex0_x86_64.hex0", .Blob, hex0_src_hash)
	if r0 != .None || r1 != .None {
		return {}, false
	}
	s1_inputs := [2]pr.Recipe_Input{s1_in0, s1_in1}
	s1_recipe_hash := make_stage_recipe(&bundle, &seen, kernel_hash, archive, TIER2_STAGE1_HEX0_COMMAND, s1_inputs[:], allocator) or_return

	bundle.stage1_hex0 = Tier2_Guest_Stage_Bundle{
		name            = "hex0_self_host",
		recipe_hash     = s1_recipe_hash,
		expected_output = stage1_expected_tree,
		expected_binary = hex0_bin,
		expected_hash   = blake3.hash(hex0_bin),
	}

	// Stage 2: Stage 1's output tree (cryptographically bound by stage1_expected_tree)
	// assembles catm_x86_64.hex0 into /outputs/catm.
	stage2_out_files := [1]gb.Disk_File_Input{{path = "catm", content = catm_bin}}
	stage2_expected_tree := tier2_expected_output_tree_hash(stage2_out_files[:]) or_return

	s2_in0, r2 := pr.recipe_input_make("hex0_stage1", .Tree, stage1_expected_tree)
	s2_in1, r3 := pr.recipe_input_make("catm_x86_64.hex0", .Blob, catm_src_hash)
	if r2 != .None || r3 != .None {
		return {}, false
	}
	s2_inputs := [2]pr.Recipe_Input{s2_in0, s2_in1}
	s2_recipe_hash := make_stage_recipe(&bundle, &seen, kernel_hash, archive, TIER2_STAGE2_CATM_COMMAND, s2_inputs[:], allocator) or_return

	bundle.stage2_catm = Tier2_Guest_Stage_Bundle{
		name            = "stage0_catm",
		recipe_hash     = s2_recipe_hash,
		expected_output = stage2_expected_tree,
		expected_binary = catm_bin,
		expected_hash   = blake3.hash(catm_bin),
	}
	return bundle, true
}

// Encode the canonical declaration_eval argument record consumed by
// `src/modules/system/c_builder` in multi-unit mode (`assembly`, `exports`,
// `headers`, `units` in sorted field order) for a real multi-file C program such as chibicc.
c_builder_multi_unit_arguments_encode :: proc(
	program: C_Program,
	out_buffer: []u8,
) -> (written: int, ok: bool) {
	if len(program.sources) == 0 {
		return 0, false
	}
	exp_b := strings.builder_make(context.temp_allocator)
	for exp, idx in program.export_names {
		if idx > 0 {
			strings.write_byte(&exp_b, ' ')
		}
		strings.write_string(&exp_b, string(exp))
	}

	w := declaration_eval.Output_Writer{buffer = out_buffer}
	declaration_eval.output_write_u8(&w, u8(declaration_eval.Value_Tag.Record))
	declaration_eval.output_write_u32(&w, 4)

	// Fields written in canonical ascending lexicographical order:
	// "assembly", "exports", "headers", "units".
	declaration_eval.output_write_string(&w, "assembly")
	declaration_eval.output_write_u8(&w, u8(declaration_eval.Value_Tag.List))
	declaration_eval.output_write_u32(&w, u32(len(program.assembly)))
	for unit in program.assembly {
		declaration_eval.output_write_text(&w, unit.name)
	}

	declaration_eval.output_write_string(&w, "exports")
	declaration_eval.output_write_text(&w, strings.to_string(exp_b))

	declaration_eval.output_write_string(&w, "headers")
	declaration_eval.output_write_u8(&w, u8(declaration_eval.Value_Tag.List))
	declaration_eval.output_write_u32(&w, u32(len(program.headers)))
	for hdr in program.headers {
		declaration_eval.output_write_text(&w, string(hdr.name))
	}

	declaration_eval.output_write_string(&w, "units")
	declaration_eval.output_write_u8(&w, u8(declaration_eval.Value_Tag.List))
	declaration_eval.output_write_u32(&w, u32(len(program.sources)))
	for src in program.sources {
		declaration_eval.output_write_text(&w, src.name)
	}

	if w.overflow || w.written == 0 {
		return 0, false
	}
	return w.written, true
}

// Construct a real `plans_recipes.Recipe_Spec` targeting `c_builder` in
// multi-unit mode for compiling `program` (e.g., chibicc Stage 1 or Stage 2).
bootstrap_chibicc_c_builder_recipe_make :: proc(
	spec: ^pr.Recipe_Spec,
	c_builder_module_hash: blake3.Hash,
	source_tree_hash: blake3.Hash,
	compiler_module_hash: blake3.Hash,
	assembler_module_hash: blake3.Hash,
	host_module_hash: blake3.Hash,
	program: C_Program,
) -> (recipe_hash: blake3.Hash, ok: bool) {
	spec^ = {}
	if bootstrap_hash_is_zero(c_builder_module_hash) ||
		bootstrap_hash_is_zero(source_tree_hash) ||
		bootstrap_hash_is_zero(compiler_module_hash) ||
		bootstrap_hash_is_zero(assembler_module_hash) ||
		bootstrap_hash_is_zero(host_module_hash) {
		return {}, false
	}
	arg_len, encoded_ok := c_builder_multi_unit_arguments_encode(program, spec.arguments[:])
	if !encoded_ok {
		return {}, false
	}
	in_src, r0 := pr.recipe_input_make("source", .Tree, source_tree_hash)
	in_cc, r1 := pr.recipe_input_make("compiler", .Blob, compiler_module_hash)
	in_asm, r2 := pr.recipe_input_make("assembler", .Blob, assembler_module_hash)
	in_host, r3 := pr.recipe_input_make("host", .Blob, host_module_hash)
	if r0 != .None || r1 != .None || r2 != .None || r3 != .None {
		spec^ = {}
		return {}, false
	}
	spec.builder_hash = c_builder_module_hash
	spec.output_kind = .Tree
	spec.source_date_unix = TIER2_FROZEN_EPOCH
	spec.output_block_limit = 4096
	spec.input_count = 4
	spec.inputs[0] = in_src
	spec.inputs[1] = in_cc
	spec.inputs[2] = in_asm
	spec.inputs[3] = in_host
	spec.arguments_length = u32(arg_len)

	if val_ref, _ := pr.recipe_validate(spec); val_ref != .None {
		spec^ = {}
		return {}, false
	}
	rh, hash_ref := pr.recipe_hash(spec)
	if hash_ref != .None {
		spec^ = {}
		return {}, false
	}
	return rh, true
}

// Closed set of refusals returned by Stage 3 (stage0-posix M2-Planet + M1)
// source validation and end-to-end verification.
Tier2_Stage3_Refusal :: enum u8 {
	None                         = 0,
	Empty_Source_Path            = 1,
	Missing_Source_Directory     = 2,
	Missing_Required_File        = 3,
	Hex0_Seed_Mismatch           = 4,
	Unsupported_Host             = 5,
	Workspace_Setup_Refused      = 6,
	Bootstrap_Step_Nonzero       = 7,
	Output_Hash_Mismatch         = 8,
	M2_Planet_Self_Host_Mismatch = 9,
	Probe_Compile_Nonzero        = 10,
	Probe_Determinism_Mismatch   = 11,
	Probe_Execution_Mismatch     = 12,
}

// End-to-end verification result for Tier 2 Stage 3 (stage0-posix 1.9.1 AMD64).
Tier2_Stage3_Verify_Result :: struct {
	refusal:               Tier2_Stage3_Refusal,
	detail:                string,
	hex0_seed_hash:        blake3.Hash,
	m1_hash:               blake3.Hash,
	hex2_hash:             blake3.Hash,
	kaem_hash:             blake3.Hash,
	blood_elf_hash:        blake3.Hash,
	m2_planet_hash:        blake3.Hash,
	m2_planet_stage2_hash: blake3.Hash,
	probe_elf_run1_hash:   blake3.Hash,
	probe_elf_run2_hash:   blake3.Hash,
	m1_bytes:              int,
	hex2_bytes:            int,
	m2_planet_bytes:       int,
	probe_elf_bytes:       int,
	probe_exit_code:       int,
	probe_stdout:          string,
	elapsed_milliseconds:  i64,
}

// Validated guest_builder Recipe_Spec and Guest_Build_Spec bundle for Stage 3
// (M2-Planet + M1 from pinned unpatched upstream stage0-posix 1.9.1).
Tier2_Stage3_Guest_Recipe :: struct {
	recipe_spec:        pr.Recipe_Spec,
	guest_spec:         gb.Guest_Build_Spec,
	recipe_hash:        blake3.Hash,
	recipe_object:      []u8,
	stage0_source_hash: blake3.Hash,
	upstream_catm_hash: blake3.Hash,
}

// Files required inside STAGE0_POSIX_SOURCE for the AMD64 Stage 3 chain.
@(rodata)
TIER2_STAGE3_REQUIRED_FILES := [?]string {
	"bootstrap-seeds/POSIX/AMD64/hex0-seed",
	"AMD64/hex0_AMD64.hex0",
	"AMD64/kaem-minimal.hex0",
	"AMD64/mescc-tools-mini-kaem.kaem",
	"AMD64/mescc-tools-full-kaem.kaem",
	"AMD64/kaem.run",
	"AMD64/amd64_defs.M1",
	"AMD64/libc-core.M1",
	"AMD64/ELF-amd64.hex2",
	"M2-Planet/cc.c",
	"M2libc/amd64/linux/bootstrap.c",
	"mescc-tools/M1-macro.c",
	"amd64.answers",
}

// Subdirectories of STAGE0_POSIX_SOURCE copied into the isolated workspace.
@(rodata)
TIER2_STAGE3_WORKSPACE_SUBDIRS := [?]string {
	"bootstrap-seeds/POSIX/AMD64",
	"AMD64",
	"M2-Planet",
	"M2-Mesoplanet",
	"M2libc",
	"mescc-tools",
}

// Validate that source_dir exists and holds every upstream stage0-posix 1.9.1
// AMD64 file required to run hex0-seed through M1 and M2-Planet.
tier2_stage3_source_dir_validate :: proc(source_dir: string) -> (refusal: Tier2_Stage3_Refusal, missing_path: string) {
	if len(strings.trim_space(source_dir)) == 0 {
		return .Empty_Source_Path, ""
	}
	if !os.is_dir(source_dir) {
		return .Missing_Source_Directory, source_dir
	}
	for rel in TIER2_STAGE3_REQUIRED_FILES {
		full := foundation.join(source_dir, "/", rel)
		if !os.is_file(full) {
			return .Missing_Required_File, rel
		}
	}
	return .None, ""
}

// Read env_var (default STAGE0_POSIX_SOURCE) from the environment and validate its contents.
tier2_stage3_source_from_env :: proc(allocator := context.temp_allocator, env_var := STAGE0_POSIX_SOURCE_ENV) -> (source_dir: string, refusal: Tier2_Stage3_Refusal) {
	val := os.get_env(env_var, allocator)
	val_refusal, _ := tier2_stage3_source_dir_validate(val)
	if val_refusal != .None {
		return "", val_refusal
	}
	return val, .None
}

// Compute lowercase hexadecimal SHA-256 of data to check upstream amd64.answers.
@(private = "file")
tier2_sha256_hex :: proc(data: []u8, allocator := context.temp_allocator) -> string {
	ctx: sha2.Context_256
	sha2.init_256(&ctx)
	sha2.update(&ctx, data)
	digest: [sha2.DIGEST_SIZE_256]u8
	sha2.final(&ctx, digest[:])
	b := strings.builder_make(allocator)
	for byte_val in digest {
		fmt.sbprintf(&b, "%02x", byte_val)
	}
	return strings.to_string(b)
}

// Recursively copy a read-only upstream directory tree into a writable workspace
// using Odin file I/O alone, with no host shell command.
@(private = "file")
tier2_copy_tree :: proc(src_dir: string, dst_dir: string) -> bool {
	if !foundation.make_folder(dst_dir) {
		return false
	}
	entries, list_err := os.read_directory_by_path(src_dir, -1, context.temp_allocator)
	if list_err != nil {
		return false
	}
	for entry in entries {
		src_path := foundation.join(src_dir, "/", entry.name)
		dst_path := foundation.join(dst_dir, "/", entry.name)
		if entry.type == .Directory {
			if !tier2_copy_tree(src_path, dst_path) {
				return false
			}
		} else if entry.type == .Regular {
			data, read_err := os.read_entire_file(src_path, context.temp_allocator)
			if read_err != nil {
				return false
			}
			if os.write_entire_file(dst_path, data) != nil {
				return false
			}
		}
	}
	return true
}

// Run one Stage 3 executable with an explicit stripped environment (no host
// PATH or compiler variables) and capture stdout/stderr to log_path.
@(private = "file")
tier2_stage3_run_exec :: proc(
	command: []string,
	working_dir: string,
	env: []string,
	log_path: string,
) -> (exit_code: int, ok: bool) {
	log_fd, open_err := os.open(log_path, {.Read, .Write, .Create, .Trunc}, os.Permissions_Default_File)
	if open_err != nil {
		return -1, false
	}
	defer os.close(log_fd)

	child, start_err := os.process_start({
		command     = command,
		working_dir = working_dir,
		env         = env,
		stdout      = log_fd,
		stderr      = log_fd,
	})
	if start_err != nil {
		return -1, false
	}
	state, wait_err := os.process_wait(child)
	if wait_err != nil || !state.exited {
		return -1, false
	}
	return state.exit_code, true
}

// Compile a single C probe through the freshly bootstrapped Stage 3 M2-Planet,
// M1 assembler, and hex2 linker inside run_dir and return the linked ELF bytes.
@(private = "file")
tier2_stage3_compile_probe :: proc(
	work_dir: string,
	run_dir: string,
	source_path: string,
	env: []string,
	allocator := context.temp_allocator,
) -> (elf_bytes: []u8, elf_path: string, ok: bool) {
	if !foundation.make_folder(run_dir) {
		return nil, "", false
	}
	m2_bin := foundation.join(work_dir, "/AMD64/bin/M2-Planet")
	m1_bin := foundation.join(work_dir, "/AMD64/bin/M1")
	hex2_bin := foundation.join(work_dir, "/AMD64/bin/hex2")

	bootstrap_c := foundation.join(work_dir, "/M2libc/amd64/linux/bootstrap.c")
	defs_m1 := foundation.join(work_dir, "/M2libc/amd64/amd64_defs.M1")
	libc_core_m1 := foundation.join(work_dir, "/M2libc/amd64/libc-core.M1")
	elf_hex2 := foundation.join(work_dir, "/M2libc/amd64/ELF-amd64.hex2")

	probe_m1 := foundation.join(run_dir, "/probe.M1")
	probe_hex2 := foundation.join(run_dir, "/probe.hex2")
	probe_elf := foundation.join(run_dir, "/probe")
	log_path := foundation.join(run_dir, "/compile.log")

	m2_cmd := [?]string {
		m2_bin,
		"--architecture",
		"amd64",
		"-f",
		bootstrap_c,
		"-f",
		source_path,
		"--bootstrap-mode",
		"-o",
		probe_m1,
	}
	if rc, ran := tier2_stage3_run_exec(m2_cmd[:], work_dir, env, log_path); !ran || rc != 0 {
		return nil, "", false
	}

	m1_cmd := [?]string {
		m1_bin,
		"--architecture",
		"amd64",
		"--little-endian",
		"-f",
		defs_m1,
		"-f",
		libc_core_m1,
		"-f",
		probe_m1,
		"-o",
		probe_hex2,
	}
	if rc, ran := tier2_stage3_run_exec(m1_cmd[:], work_dir, env, log_path); !ran || rc != 0 {
		return nil, "", false
	}

	hex2_cmd := [?]string {
		hex2_bin,
		"--architecture",
		"amd64",
		"--little-endian",
		"--base-address",
		"0x00600000",
		"-f",
		elf_hex2,
		"-f",
		probe_hex2,
		"-o",
		probe_elf,
	}
	if rc, ran := tier2_stage3_run_exec(hex2_cmd[:], work_dir, env, log_path); !ran || rc != 0 {
		return nil, "", false
	}

	data, read_err := os.read_entire_file(probe_elf, allocator)
	if read_err != nil || len(data) == 0 {
		return nil, "", false
	}
	return data, probe_elf, true
}

// Execute the unpatched upstream stage0-posix 1.9.1 AMD64 bootstrap chain on
// Linux x86-64 starting from the 229-byte hex0-seed with a stripped environment
// and zero host C compilers:
//   hex0-seed -> hex0 -> kaem-0 -> hex1 -> hex2-0 -> catm -> M0 -> cc_amd64
//   -> M2 -> blood-elf-0 -> M1-0 -> hex2-1 -> M1 -> hex2 -> kaem
//   -> M2-Mesoplanet -> blood-elf -> get_machine -> M2-Planet.
// Verifies upstream amd64.answers SHA-256 digests, a Stage 3 M2-Planet
// self-rebuild fixed point, and deterministic C compilation into a runnable ELF.
tier2_stage3_m2_planet_verify :: proc(source_dir: string, allocator := context.allocator) -> Tier2_Stage3_Verify_Result {
	result := Tier2_Stage3_Verify_Result{}
	started := time.tick_now()

	src_refusal, missing := tier2_stage3_source_dir_validate(source_dir)
	if src_refusal != .None {
		result.refusal = src_refusal
		result.detail = strings.clone(missing, allocator)
		return result
	}

	// Verify upstream 229-byte hex0-seed matches hex0_AMD64.hex0 byte-for-byte.
	seed_bytes, seed_read_err := os.read_entire_file(foundation.join(source_dir, "/bootstrap-seeds/POSIX/AMD64/hex0-seed"), context.temp_allocator)
	if seed_read_err != nil || len(seed_bytes) != TIER2_STAGE0_POSIX_HEX0_SEED_BYTES {
		result.refusal = .Hex0_Seed_Mismatch
		result.detail = strings.clone("upstream hex0-seed length does not match 229 bytes", allocator)
		return result
	}
	hex0_src_bytes, hex0_src_err := os.read_entire_file(foundation.join(source_dir, "/AMD64/hex0_AMD64.hex0"), context.temp_allocator)
	if hex0_src_err != nil {
		result.refusal = .Hex0_Seed_Mismatch
		result.detail = strings.clone("cannot read AMD64/hex0_AMD64.hex0", allocator)
		return result
	}
	ref_seed, ref_ok := tier2_hex0_assemble_reference(string(hex0_src_bytes), context.temp_allocator)
	if !ref_ok || !slice.equal(seed_bytes, ref_seed) {
		result.refusal = .Hex0_Seed_Mismatch
		result.detail = strings.clone("upstream hex0-seed differs from hex0_AMD64.hex0 reference assembly", allocator)
		return result
	}
	result.hex0_seed_hash = blake3.hash(seed_bytes)

	when ODIN_OS != .Linux || ODIN_ARCH != .amd64 {
		result.refusal = .Unsupported_Host
		result.detail = strings.clone("Stage 3 execution requires Linux x86-64", allocator)
		return result
	} else {
		temp_base, _ := os.temp_dir(context.temp_allocator)
		if temp_base == "" {
			temp_base = "/tmp"
		}
		work := fmt.tprintf("%s/modus_tier2_stage3_%d_%d", strings.trim_right(temp_base, "/"), os.get_pid(), time.tick_now()._nsec)
		_ = os.remove_all(work)
		if !foundation.make_folder(work) {
			result.refusal = .Workspace_Setup_Refused
			result.detail = strings.clone("cannot create temporary Stage 3 workspace", allocator)
			return result
		}
		defer os.remove_all(work)

		for sub in TIER2_STAGE3_WORKSPACE_SUBDIRS {
			if !tier2_copy_tree(foundation.join(source_dir, "/", sub), foundation.join(work, "/", sub)) {
				result.refusal = .Workspace_Setup_Refused
				result.detail = fmt.aprintf("cannot copy upstream directory %s", sub, allocator = allocator)
				return result
			}
		}
		if !foundation.make_folder(foundation.join(work, "/AMD64/artifact")) ||
			!foundation.make_folder(foundation.join(work, "/AMD64/bin")) {
			result.refusal = .Workspace_Setup_Refused
			result.detail = strings.clone("cannot create AMD64 artifact and bin directories", allocator)
			return result
		}
		hex0_seed_path := foundation.join(work, "/bootstrap-seeds/POSIX/AMD64/hex0-seed")
		if os.chmod(hex0_seed_path, {.Read_User, .Write_User, .Execute_User}) != nil {
			result.refusal = .Workspace_Setup_Refused
			result.detail = strings.clone("cannot mark hex0-seed executable", allocator)
			return result
		}

		// Explicit stripped environment with zero PATH and zero host C compilers.
		stripped_env := [1]string{"SOURCE_DATE_EPOCH=0"}
		log_path := foundation.join(work, "/stage3_step.log")

		// Phase 0: hex0-seed self-assembles AMD64/hex0_AMD64.hex0 into artifact/hex0.
		phase0_cmd := [3]string{hex0_seed_path, "./AMD64/hex0_AMD64.hex0", "./AMD64/artifact/hex0"}
		if rc, ran := tier2_stage3_run_exec(phase0_cmd[:], work, stripped_env[:], log_path); !ran || rc != 0 {
			result.refusal = .Bootstrap_Step_Nonzero
			result.detail = fmt.aprintf("hex0-seed self-assembly exited %d", rc, allocator = allocator)
			return result
		}
		hex0_built, hex0_built_err := os.read_entire_file(foundation.join(work, "/AMD64/artifact/hex0"), context.temp_allocator)
		if hex0_built_err != nil || !slice.equal(hex0_built, seed_bytes) {
			result.refusal = .Hex0_Seed_Mismatch
			result.detail = strings.clone("AMD64/artifact/hex0 differs from hex0-seed", allocator)
			return result
		}

		// Phase 0b: artifact/hex0 assembles kaem-minimal.hex0 into artifact/kaem-0.
		hex0_art_path := foundation.join(work, "/AMD64/artifact/hex0")
		phase0b_cmd := [3]string{hex0_art_path, "./AMD64/kaem-minimal.hex0", "./AMD64/artifact/kaem-0"}
		if rc, ran := tier2_stage3_run_exec(phase0b_cmd[:], work, stripped_env[:], log_path); !ran || rc != 0 {
			result.refusal = .Bootstrap_Step_Nonzero
			result.detail = fmt.aprintf("kaem-0 assembly exited %d", rc, allocator = allocator)
			return result
		}

		// Phases 1..11: kaem-0 runs mescc-tools-mini-kaem.kaem to build M1, hex2, kaem.
		kaem0_path := foundation.join(work, "/AMD64/artifact/kaem-0")
		mini_cmd := [2]string{kaem0_path, "./AMD64/mescc-tools-mini-kaem.kaem"}
		if rc, ran := tier2_stage3_run_exec(mini_cmd[:], work, stripped_env[:], log_path); !ran || rc != 0 {
			result.refusal = .Bootstrap_Step_Nonzero
			result.detail = fmt.aprintf("mescc-tools-mini-kaem.kaem exited %d", rc, allocator = allocator)
			return result
		}

		// Phases 12..15: kaem runs mescc-tools-full-kaem.kaem with the upstream
		// AMD64/kaem.run variables (still zero PATH and zero host tools) to build
		// M2-Mesoplanet, blood-elf, get_machine, and M2-Planet.
		full_env := [?]string {
			"SOURCE_DATE_EPOCH=0",
			"ARCH=amd64",
			"ARCH_DIR=AMD64",
			"M2LIBC=../M2libc",
			"TOOLS=../AMD64/bin",
			"BLOOD_FLAG=--64",
			"BASE_ADDRESS=0x00600000",
			"ENDIAN_FLAG=--little-endian",
			"BINDIR=../AMD64/bin",
			"BUILDDIR=../AMD64/artifact",
			"TMPDIR=../AMD64/artifact",
			"OPERATING_SYSTEM=Linux",
		}
		kaem_bin_path := foundation.join(work, "/AMD64/bin/kaem")
		full_cmd := [4]string{kaem_bin_path, "--strict", "--file", "./AMD64/mescc-tools-full-kaem.kaem"}
		if rc, ran := tier2_stage3_run_exec(full_cmd[:], work, full_env[:], log_path); !ran || rc != 0 {
			result.refusal = .Bootstrap_Step_Nonzero
			result.detail = fmt.aprintf("mescc-tools-full-kaem.kaem exited %d", rc, allocator = allocator)
			return result
		}

		// Check every core Stage 3 binary against upstream amd64.answers SHA-256.
		Expected_Artifact :: struct {
			rel_path:    string,
			sha256_hex:  string,
			out_hash:    ^blake3.Hash,
			out_bytes:   ^int,
		}
		kaem_bytes_count := 0
		blood_bytes_count := 0
		artifacts := [5]Expected_Artifact {
			{"AMD64/bin/M1", TIER2_STAGE0_POSIX_M1_SHA256, &result.m1_hash, &result.m1_bytes},
			{"AMD64/bin/hex2", TIER2_STAGE0_POSIX_HEX2_SHA256, &result.hex2_hash, &result.hex2_bytes},
			{"AMD64/bin/kaem", TIER2_STAGE0_POSIX_KAEM_SHA256, &result.kaem_hash, &kaem_bytes_count},
			{"AMD64/bin/blood-elf", TIER2_STAGE0_POSIX_BLOOD_ELF_SHA256, &result.blood_elf_hash, &blood_bytes_count},
			{"AMD64/bin/M2-Planet", TIER2_STAGE0_POSIX_M2_PLANET_SHA256, &result.m2_planet_hash, &result.m2_planet_bytes},
		}
		m2_planet_bin_bytes: []u8
		for item in artifacts {
			bytes, read_err := os.read_entire_file(foundation.join(work, "/", item.rel_path), context.temp_allocator)
			if read_err != nil || len(bytes) == 0 {
				result.refusal = .Output_Hash_Mismatch
				result.detail = fmt.aprintf("missing output binary %s", item.rel_path, allocator = allocator)
				return result
			}
			got_sha := tier2_sha256_hex(bytes)
			if got_sha != item.sha256_hex {
				result.refusal = .Output_Hash_Mismatch
				result.detail = fmt.aprintf("%s sha256 mismatch: got %s expected %s", item.rel_path, got_sha, item.sha256_hex, allocator = allocator)
				return result
			}
			item.out_hash^ = blake3.hash(bytes)
			item.out_bytes^ = len(bytes)
			if item.rel_path == "AMD64/bin/M2-Planet" {
				m2_planet_bin_bytes = bytes
			}
		}

		// Self-hosting fixed-point verification: rebuild M2-Planet from C sources
		// using the newly built bin/M2-Planet, bin/blood-elf, bin/M1, and bin/hex2.
		amd64_dir := foundation.join(work, "/AMD64")
		m2_self_cmd := [?]string {
			foundation.join(amd64_dir, "/bin/M2-Planet"),
			"--architecture",
			"amd64",
			"-f", "../M2libc/sys/types.h",
			"-f", "../M2libc/stddef.h",
			"-f", "../M2libc/sys/utsname.h",
			"-f", "../M2libc/amd64/linux/unistd.c",
			"-f", "../M2libc/amd64/linux/fcntl.c",
			"-f", "../M2libc/fcntl.c",
			"-f", "../M2libc/ctype.c",
			"-f", "../M2libc/stdlib.c",
			"-f", "../M2libc/stdarg.h",
			"-f", "../M2libc/stdio.h",
			"-f", "../M2libc/stdio.c",
			"-f", "../M2libc/bootstrappable.c",
			"-f", "../M2-Planet/cc.h",
			"-f", "../M2-Planet/cc_globals.c",
			"-f", "../M2-Planet/cc_reader.c",
			"-f", "../M2-Planet/cc_strings.c",
			"-f", "../M2-Planet/cc_types.c",
			"-f", "../M2-Planet/cc_emit.c",
			"-f", "../M2-Planet/cc_core.c",
			"-f", "../M2-Planet/cc_macro.c",
			"-f", "../M2-Planet/cc.c",
			"--debug",
			"-o", "./artifact/M2-2.M1",
		}
		if rc, ran := tier2_stage3_run_exec(m2_self_cmd[:], amd64_dir, stripped_env[:], log_path); !ran || rc != 0 {
			result.refusal = .M2_Planet_Self_Host_Mismatch
			result.detail = fmt.aprintf("M2-Planet self-rebuild compile exited %d", rc, allocator = allocator)
			return result
		}
		be_self_cmd := [?]string {
			foundation.join(amd64_dir, "/bin/blood-elf"),
			"--little-endian", "--64",
			"-f", "./artifact/M2-2.M1",
			"-o", "./artifact/M2-2-footer.M1",
		}
		if rc, ran := tier2_stage3_run_exec(be_self_cmd[:], amd64_dir, stripped_env[:], log_path); !ran || rc != 0 {
			result.refusal = .M2_Planet_Self_Host_Mismatch
			result.detail = fmt.aprintf("M2-Planet self-rebuild blood-elf exited %d", rc, allocator = allocator)
			return result
		}
		m1_self_cmd := [?]string {
			foundation.join(amd64_dir, "/bin/M1"),
			"--architecture", "amd64",
			"--little-endian",
			"-f", "../M2libc/amd64/amd64_defs.M1",
			"-f", "../M2libc/amd64/libc-full.M1",
			"-f", "./artifact/M2-2.M1",
			"-f", "./artifact/M2-2-footer.M1",
			"-o", "./artifact/M2-2.hex2",
		}
		if rc, ran := tier2_stage3_run_exec(m1_self_cmd[:], amd64_dir, stripped_env[:], log_path); !ran || rc != 0 {
			result.refusal = .M2_Planet_Self_Host_Mismatch
			result.detail = fmt.aprintf("M2-Planet self-rebuild M1 exited %d", rc, allocator = allocator)
			return result
		}
		hex2_self_cmd := [?]string {
			foundation.join(amd64_dir, "/bin/hex2"),
			"--architecture", "amd64",
			"--little-endian",
			"--base-address", "0x00600000",
			"-f", "../M2libc/amd64/ELF-amd64-debug.hex2",
			"-f", "./artifact/M2-2.hex2",
			"-o", "./artifact/M2-Planet-stage2",
		}
		if rc, ran := tier2_stage3_run_exec(hex2_self_cmd[:], amd64_dir, stripped_env[:], log_path); !ran || rc != 0 {
			result.refusal = .M2_Planet_Self_Host_Mismatch
			result.detail = fmt.aprintf("M2-Planet self-rebuild hex2 exited %d", rc, allocator = allocator)
			return result
		}
		m2_stage2_bytes, m2_s2_err := os.read_entire_file(foundation.join(amd64_dir, "/artifact/M2-Planet-stage2"), context.temp_allocator)
		if m2_s2_err != nil || !slice.equal(m2_planet_bin_bytes, m2_stage2_bytes) {
			result.refusal = .M2_Planet_Self_Host_Mismatch
			result.detail = strings.clone("M2-Planet Stage 2 self-rebuild bytes diverge from Stage 1", allocator)
			return result
		}
		result.m2_planet_stage2_hash = blake3.hash(m2_stage2_bytes)

		// Compile minimal C probe twice in separate directories to prove real
		// C -> M1 -> hex2 ELF generation and byte-for-byte determinism across runs.
		probe_src_path := foundation.join(work, "/probe.c")
		if os.write_entire_file(probe_src_path, transmute([]u8)string(TIER2_STAGE3_PROBE_C_SOURCE)) != nil {
			result.refusal = .Probe_Compile_Nonzero
			result.detail = strings.clone("cannot write C probe source", allocator)
			return result
		}
		probe_elf1, probe_path1, ok1 := tier2_stage3_compile_probe(work, foundation.join(work, "/probe_run1"), probe_src_path, stripped_env[:])
		probe_elf2, _, ok2 := tier2_stage3_compile_probe(work, foundation.join(work, "/probe_run2"), probe_src_path, stripped_env[:])
		if !ok1 || !ok2 {
			result.refusal = .Probe_Compile_Nonzero
			result.detail = strings.clone("M2-Planet -> M1 -> hex2 probe compile did not succeed", allocator)
			return result
		}
		result.probe_elf_run1_hash = blake3.hash(probe_elf1)
		result.probe_elf_run2_hash = blake3.hash(probe_elf2)
		result.probe_elf_bytes = len(probe_elf1)
		if !slice.equal(probe_elf1, probe_elf2) || result.probe_elf_run1_hash != result.probe_elf_run2_hash {
			result.refusal = .Probe_Determinism_Mismatch
			result.detail = strings.clone("compiled probe ELF bytes differ across two runs", allocator)
			return result
		}

		// Execute the compiled x86-64 ELF probe and verify stdout and exit code.
		probe_out_path := foundation.join(work, "/probe_stdout.txt")
		probe_cmd := [1]string{probe_path1}
		probe_rc, probe_ran := tier2_stage3_run_exec(probe_cmd[:], work, stripped_env[:], probe_out_path)
		stdout_bytes, stdout_err := os.read_entire_file(probe_out_path, context.temp_allocator)
		result.probe_exit_code = probe_rc
		if stdout_err == nil {
			result.probe_stdout = strings.clone(string(stdout_bytes), allocator)
		}
		if !probe_ran || probe_rc != TIER2_STAGE3_PROBE_EXPECTED_EXIT || result.probe_stdout != TIER2_STAGE3_PROBE_EXPECTED_STDOUT {
			result.refusal = .Probe_Execution_Mismatch
			result.detail = fmt.aprintf("probe exited %d with stdout %q", probe_rc, result.probe_stdout, allocator = allocator)
			return result
		}

		result.elapsed_milliseconds = i64(time.duration_milliseconds(time.tick_since(started)))
		return result
	}
}

// Package a validated plans_recipes.Recipe_Spec and guest_builder.Guest_Build_Spec
// for Tier 2 Stage 3 (M2-Planet + M1 from pinned unpatched stage0-posix 1.9.1),
// cryptographically linked to Stage 2 catm output and read-only stage0-posix source,
// with zero network, read-only inputs, and frozen epoch 0.
tier2_stage3_guest_recipe_make :: proc(
	kernel: []u8,
	archive: []u8,
	stage2_catm_output_tree: blake3.Hash,
	stage0_posix_source_tree: blake3.Hash,
	allocator := context.temp_allocator,
) -> (result: Tier2_Stage3_Guest_Recipe, ok: bool) {
	if len(kernel) == 0 ||
		len(archive) == 0 ||
		bootstrap_hash_is_zero(stage2_catm_output_tree) ||
		bootstrap_hash_is_zero(stage0_posix_source_tree) {
		return {}, false
	}

	kernel_hash := blake3.hash(kernel)
	guest: gb.Guest_Build_Spec
	guest.kernel_hash = kernel_hash
	guest.root_image_hash = kernel_hash
	guest.frozen_epoch_seconds = TIER2_FROZEN_EPOCH
	guest.memory_pages = TIER2_STAGE3_MEMORY_PAGES
	guest.output_size_bound = TIER2_STAGE3_OUTPUT_BYTES
	guest.max_guest_exits = TIER2_STAGE3_EXITS_MOST
	guest.allow_network = false
	guest.allow_real_clock = false
	guest.allow_writable_inputs = false
	if gb.build_spec_set_command(&guest, TIER2_STAGE3_M2_PLANET_COMMAND) != .None {
		return {}, false
	}
	if gb.build_spec_set_initial_archive(&guest, archive) != .None {
		return {}, false
	}
	if gb.validate_build_spec(&guest) != .None {
		return {}, false
	}

	in_catm, r0 := pr.recipe_input_make("stage0_catm", .Tree, stage2_catm_output_tree)
	in_src, r1 := pr.recipe_input_make("stage0_posix", .Tree, stage0_posix_source_tree)
	if r0 != .None || r1 != .None {
		return {}, false
	}

	spec: pr.Recipe_Spec
	spec.builder_hash = pr.guest_builder_hash()
	spec.output_kind = .Tree
	spec.source_date_unix = TIER2_FROZEN_EPOCH
	spec.output_block_limit = TIER2_STAGE3_OUTPUT_BYTES / gb.GUEST_PAGE_BYTES
	spec.input_count = 2
	spec.inputs[0] = in_catm
	spec.inputs[1] = in_src

	written, spec_refusal := gb.encode_build_spec(&guest, spec.arguments[:])
	if spec_refusal != .None {
		return {}, false
	}
	spec.arguments_length = u32(written)

	if val_ref, _ := pr.recipe_validate(&spec); val_ref != .None {
		return {}, false
	}
	rh, hash_ref := pr.recipe_hash(&spec)
	if hash_ref != .None {
		return {}, false
	}
	rec_buf := make([]u8, pr.MAX_RECIPE_OBJECT_BYTES, allocator)
	rec_written, enc_ref := pr.recipe_object_encode(&spec, rec_buf)
	if enc_ref != .None {
		return {}, false
	}

	result.recipe_spec = spec
	result.guest_spec = guest
	result.recipe_hash = rh
	result.recipe_object = rec_buf[:rec_written]
	result.stage0_source_hash = stage0_posix_source_tree
	result.upstream_catm_hash = stage2_catm_output_tree
	return result, true
}
