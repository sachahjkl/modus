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
//   3. Real `guest_builder` multi-stage recipe builders (`tier2_guest_bootstrap_make`,
//      `tier2_stage3_guest_recipe_make`, `tier2_stage4_guest_recipe_make`, and
//      `tier2_stage5_guest_recipe_make`) producing validated `plans_recipes.Recipe_Spec`,
//      `guest_builder.Guest_Build_Spec`, content-addressed private-store objects,
//      and deterministic expected `MODTREE1` output hashes for the executable
//      `hex0` -> `catm` -> `M2-Planet` -> `mes` -> `tcc` stages, paired with an honest
//      readiness table for downstream upstream stages (`gcc` -> `LLVM 18` ->
//      `Odin` fork).
//   4. End-to-end Stage 3 verification (`tier2_stage3_m2_planet_verify`) running
//      unpatched upstream `stage0-posix` 1.9.1 from its 229-byte `hex0-seed`
//      through `M1` and `M2-Planet` with a stripped environment and no host C
//      compiler, proving upstream SHA-256 hash matches, `M2-Planet` fixed-point
//      self-rebuild, and deterministic C compilation into a runnable x86-64 ELF.
//   5. End-to-end Stage 4 verification (`tier2_stage4_mes_verify`) building
//      unpatched upstream `mes-0.28` (`bin/mes-m2`) natively on x86-64 using
//      only Stage 3 outputs (`kaem`, `M2-Planet`, `blood-elf`, `M1`, `hex2`,
//      `mkdir`, `cp`), verifying byte-for-byte `mes-m2` determinism and Scheme
//      evaluation, and compiling a minimal C probe twice through `mes-m2` +
//      `mescc.scm` + `nyacc-1.00.2-lb1` -> `M1` -> `hex2` into identical
//      runnable x86-64 ELF binaries.
//   6. End-to-end Stage 5 verification (`tier2_stage5_tcc_verify` and fast
//      `tier2_stage5_tcc_smoke_verify`) compiling unpatched upstream TinyCC
//      `0.9.26-1147-gee75a10c` through Stage 3 and Stage 4 (`mes-m2` +
//      `mescc.scm --arch=x86 -m 32` + `nyacc-1.00.2-lb1`) into `tcc-mes`,
//      rebuilding `crt*.o`, `libc.a`, and `libtcc1.a`, self-hosting `tcc-boot0`
//      through `tcc-boot5 == tcc-boot6`, compiling a C99 probe twice to identical
//      runnable ELFs, and verifying `tcc-x86_64` `ELF64` object emission.
//   7. Real `c_builder` multi-unit recipe encoding (`bootstrap_chibicc_c_builder_recipe_make`)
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

// Environment variables exported by flake.nix pointing to unpatched upstream
// GNU Mes 0.28 and NYACC 1.00.2-lb1 source trees.
MES_SOURCE_ENV :: "MES_SOURCE"
NYACC_SOURCE_ENV :: "NYACC_SOURCE"

// Pinned upstream GNU Mes and NYACC release metadata matching flake.nix (zero patches).
TIER2_MES_RELEASE :: "gnu/mes@0.28"
TIER2_MES_ARCHIVE_SHA256_SRI :: "sha256-ItkuC3bUE9rNLqptuGQJOSbxETiapRWkR1VdSi/weEI="
TIER2_NYACC_RELEASE :: "nyacc@1.00.2-lb1"
TIER2_NYACC_ARCHIVE_SHA256_SRI :: "sha256-cIyUP4nJcpEOlUTuB3dxrL0KLA/G0zSW/hWCZN22Uyc="

// Format property: exact deterministic byte length and SHA-256 digest of
// x86-64 bin/mes-m2 built from unpatched mes-0.28 using Stage 3 tools.
TIER2_MES_M2_BYTES :: 325_504
TIER2_MES_M2_SHA256 :: "f7e324bc29e8666041b78dcc525c9e876a53b3d933ed08609e32fc77c33d064c"

// Plan value: 512 MiB guest RAM, 8 MiB output disk bound, and VM exit ceiling
// for Stage 4 GNU Mes 0.28 and mescc execution inside guest_builder; defaults
// hold the 20M-cell Mes arena, NYACC C99 parser tables, and mes-m2 binary.
TIER2_STAGE4_MEMORY_PAGES :: u64(131_072)
TIER2_STAGE4_OUTPUT_BYTES :: u64(8 * 1024 * 1024)
TIER2_STAGE4_EXITS_MOST :: u64(4_000_000_000)

// Plan value: upstream GNU Mes scripts/mescc.in defaults for the Scheme cell
// arena and evaluation stack when executing mescc with the NYACC C99 parser.
TIER2_STAGE4_MES_ARENA :: "20000000"
TIER2_STAGE4_MES_STACK :: "60000"

// Exact guest command executed by linux_build_init for Stage 4 (mes-0.28).
TIER2_STAGE4_MES_COMMAND :: "cp -r m2_planet /tmp/b && chmod 755 /tmp/b/* && cp -r mes_source /tmp/m && cd /tmp/m && printf '#undef SYSTEM_LIBC\\n#define MES_VERSION \"0.28\"\\n' > include/mes/config.h && mkdir -p include/arch && cp include/linux/x86_64/*.h include/arch/ && S=mes/module/srfi && cp $S/srfi-9-struct.mes $S/srfi-9.mes && cp $S/srfi-9/gnu-struct.mes $S/srfi-9/gnu.mes && PATH=/tmp/b /tmp/b/kaem --strict --file kaem.x86_64 && cp bin/mes-m2 /outputs/"

#assert(len(TIER2_STAGE4_MES_COMMAND) <= gb.MAX_COMMAND_BYTES)

// Scheme evaluation check and minimal C probe compiled by bootstrapped
// mes-m2 + mescc.scm + nyacc -> M1 -> hex2 to verify runnable x86-64 ELF
// generation and byte-for-byte determinism across two independent runs.
TIER2_STAGE4_SCHEME_VERSION_PREFIX :: "mes (GNU Mes) 0.28"
TIER2_STAGE4_SCHEME_EXPR :: "(display \"modus-mes-ok\\n\")"
TIER2_STAGE4_SCHEME_EXPECTED_STDOUT :: "modus-mes-ok\n"

TIER2_STAGE4_PROBE_C_SOURCE :: `void
_write (int fd, char *buf, int len)
{
  asm ("mov____0x8(%rbp),%rdi !0x10");
  asm ("mov____0x8(%rbp),%rsi !0x18");
  asm ("mov____0x8(%rbp),%rdx !0x20");
  asm ("mov____$i32,%rax %0x01");
  asm ("syscall");
}

int
add (int a, int b)
{
  return a + b;
}

int
main (void)
{
  _write (1, "modus-mescc-ok\n", 15);
  return add (19, 23);
}

int
_start (void)
{
  main ();
  asm ("mov____%rax,%rdi");
  asm ("mov____$i32,%rax %0x3c");
  asm ("syscall");
  asm ("hlt");
}
`
TIER2_STAGE4_PROBE_EXPECTED_STDOUT :: "modus-mescc-ok\n"
TIER2_STAGE4_PROBE_EXPECTED_EXIT :: 42

// Environment variable exported by flake.nix pointing to unpatched upstream
// TinyCC 0.9.26-1147-gee75a10c source tree.
TCC_SOURCE_ENV :: "TCC_SOURCE"

// Opt-in environment variable enabling the full multi-minute Stage 5 self-host
// chain inside tier2_stage5_tcc_end_to_end_linux_amd64.
TIER2_STAGE5_FULL_ENV :: "MODUS_TIER2_STAGE5_FULL"

// Pinned upstream TinyCC release metadata matching flake.nix (zero patches).
TIER2_TCC_RELEASE :: "tinycc@0.9.26-1147-gee75a10c"
TIER2_TCC_ARCHIVE_SHA256_SRI :: "sha256-a4y9Cl/tBjbU8PdjpgMke8GTXiBuHMW9pqKBi6tugZ8="
TIER2_TCC_VERSION_PREFIX :: "tcc version 0.9.26"

// Format property: exact deterministic byte length and SHA-256 digest of
// tcc-mes built from unpatched tcc-0.9.26-1147-gee75a10c and mes-0.28 using
// Stage 3 and Stage 4 tools (zero host C compilers, zero patches).
TIER2_TCC_MES_BYTES :: 439_580
TIER2_TCC_MES_SHA256 :: "b3fe437e91979d1b5972aab3aa69846fa55916abe2569feadf3f9c3ff9991239"

// Format property: exact deterministic byte length and SHA-256 digest of the
// self-hosted TinyCC fixed point (tcc-boot5 == tcc-boot6).
TIER2_TCC_BOOT_BYTES :: 246_060
TIER2_TCC_BOOT_SHA256 :: "ee11eda0cd2d228d0dd94792f51fb0fd5c5f391909315587cffc7487b914651b"

// Plan value: 1 GiB guest RAM, 16 MiB output disk bound, and VM exit ceiling
// for Stage 5 TinyCC bootstrap inside guest_builder; defaults hold the 40M-cell
// Mes arena compiling tccgen.c plus the TinyCC self-hosting output artifacts.
TIER2_STAGE5_MEMORY_PAGES :: u64(262_144)
TIER2_STAGE5_OUTPUT_BYTES :: u64(16 * 1024 * 1024)
TIER2_STAGE5_EXITS_MOST :: u64(8_000_000_000)

// Plan value: 40M-cell Mes arena and 60000-slot evaluation stack chosen from
// live measurement of tccgen.c so mes-m2 completes without exhausting cells
// while staying below Mes src/gc.c STACK_SIZE < (2 << 16).
TIER2_STAGE5_MES_ARENA :: "40000000"
TIER2_STAGE5_MES_STACK :: "60000"

// Plan value: maximum concurrent mes-m2 child processes during Stage 5 host
// verification; default bounds peak memory while keeping multi-core utilization.
TIER2_STAGE5_MAX_WORKERS :: 8

// Exact guest command executed by linux_build_init for Stage 5 (tcc).
TIER2_STAGE5_TCC_COMMAND :: "cp -r m2_planet /tmp/b && cp -r mes /tmp/mb && chmod 755 /tmp/b/* /tmp/mb/* && cp -r mes_source /tmp/m && cp -r tcc_source /tmp/t && mkdir -p /tmp/m/include/arch && cp /tmp/m/include/linux/x86/*.h /tmp/m/include/arch/ && touch /tmp/t/config.h && cd /tmp/t && MES=/tmp/mb/mes-m2 M1=/tmp/b/M1 HEX2=/tmp/b/hex2 MES_PREFIX=/tmp/m GUILE_LOAD_PATH=/tmp/m/mes/module:/tmp/m/module:/inputs/nyacc_source/module MES_ARENA=40000000 MES_STACK=60000 sh bootstrap.sh && cp tcc /outputs/tcc"

#assert(len(TIER2_STAGE5_TCC_COMMAND) <= gb.MAX_COMMAND_BYTES)

// C99 probe (structs, 64-bit integers, stdio.h, loops) compiled twice by the
// self-hosted TinyCC compiler to verify deterministic ELF output and execution.
TIER2_STAGE5_PROBE_C_SOURCE :: `#include <stdio.h>
#include <stdint.h>

typedef struct {
  int64_t a;
  int64_t b;
} Pair;

static int64_t fib(int n) {
  Pair p = { .a = 0, .b = 1 };
  for (int i = 0; i < n; i++) {
    int64_t next = p.a + p.b;
    p.a = p.b;
    p.b = next;
  }
  return p.a;
}

int main(void) {
  int64_t v = fib(10);
  int iv = (int)v;
  printf("modus-tcc-ok:%d\n", iv);
  return iv - 13;
}
`
TIER2_STAGE5_PROBE_EXPECTED_STDOUT :: "modus-tcc-ok:55\n"
TIER2_STAGE5_PROBE_EXPECTED_EXIT :: 42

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
		readiness      = .Executable_In_Guest,
		pinned_ref     = TIER2_MES_RELEASE + " (" + TIER2_MES_ARCHIVE_SHA256_SRI + ") + " + TIER2_NYACC_RELEASE + " (" + TIER2_NYACC_ARCHIVE_SHA256_SRI + ")",
		command        = TIER2_STAGE4_MES_COMMAND,
	},
	{
		name           = "tcc",
		upstream_stage = "mes",
		readiness      = .Executable_In_Guest,
		pinned_ref     = TIER2_TCC_RELEASE + " (" + TIER2_TCC_ARCHIVE_SHA256_SRI + ")",
		command        = TIER2_STAGE5_TCC_COMMAND,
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

// Shared Stage 3 bootstrap workspace runner used by both Stage 3 and Stage 4
// verification: validates the 229-byte upstream hex0-seed, copies the upstream
// stage0-posix subtrees into work, runs hex0-seed through M1, hex2, kaem,
// blood-elf, M2-Mesoplanet, and M2-Planet with a stripped environment and zero
// host C compilers, and checks all five upstream amd64.answers SHA-256 digests.
@(private = "file")
tier2_stage3_bootstrap_workspace :: proc(
	source_dir: string,
	work: string,
	copy_extra_sources: bool,
	result: ^Tier2_Stage3_Verify_Result,
	allocator := context.allocator,
) -> (m2_planet_bin_bytes: []u8, ok: bool) {
	// Verify upstream 229-byte hex0-seed matches hex0_AMD64.hex0 byte-for-byte.
	seed_bytes, seed_read_err := os.read_entire_file(foundation.join(source_dir, "/bootstrap-seeds/POSIX/AMD64/hex0-seed"), context.temp_allocator)
	if seed_read_err != nil || len(seed_bytes) != TIER2_STAGE0_POSIX_HEX0_SEED_BYTES {
		result.refusal = .Hex0_Seed_Mismatch
		result.detail = strings.clone("upstream hex0-seed length does not match 229 bytes", allocator)
		return nil, false
	}
	hex0_src_bytes, hex0_src_err := os.read_entire_file(foundation.join(source_dir, "/AMD64/hex0_AMD64.hex0"), context.temp_allocator)
	if hex0_src_err != nil {
		result.refusal = .Hex0_Seed_Mismatch
		result.detail = strings.clone("cannot read AMD64/hex0_AMD64.hex0", allocator)
		return nil, false
	}
	ref_seed, ref_ok := tier2_hex0_assemble_reference(string(hex0_src_bytes), context.temp_allocator)
	if !ref_ok || !slice.equal(seed_bytes, ref_seed) {
		result.refusal = .Hex0_Seed_Mismatch
		result.detail = strings.clone("upstream hex0-seed differs from hex0_AMD64.hex0 reference assembly", allocator)
		return nil, false
	}
	result.hex0_seed_hash = blake3.hash(seed_bytes)

	if !foundation.make_folder(work) {
		result.refusal = .Workspace_Setup_Refused
		result.detail = strings.clone("cannot create temporary Stage 3 workspace", allocator)
		return nil, false
	}

	for sub in TIER2_STAGE3_WORKSPACE_SUBDIRS {
		if !tier2_copy_tree(foundation.join(source_dir, "/", sub), foundation.join(work, "/", sub)) {
			result.refusal = .Workspace_Setup_Refused
			result.detail = fmt.aprintf("cannot copy upstream directory %s", sub, allocator = allocator)
			return nil, false
		}
	}
	if copy_extra_sources {
		if !tier2_copy_tree(foundation.join(source_dir, "/mescc-tools-extra"), foundation.join(work, "/mescc-tools-extra")) {
			result.refusal = .Workspace_Setup_Refused
			result.detail = strings.clone("cannot copy upstream directory mescc-tools-extra", allocator)
			return nil, false
		}
	}
	if !foundation.make_folder(foundation.join(work, "/AMD64/artifact")) ||
		!foundation.make_folder(foundation.join(work, "/AMD64/bin")) {
		result.refusal = .Workspace_Setup_Refused
		result.detail = strings.clone("cannot create AMD64 artifact and bin directories", allocator)
		return nil, false
	}
	hex0_seed_path := foundation.join(work, "/bootstrap-seeds/POSIX/AMD64/hex0-seed")
	if os.chmod(hex0_seed_path, {.Read_User, .Write_User, .Execute_User}) != nil {
		result.refusal = .Workspace_Setup_Refused
		result.detail = strings.clone("cannot mark hex0-seed executable", allocator)
		return nil, false
	}

	// Explicit stripped environment with zero PATH and zero host C compilers.
	stripped_env := [1]string{"SOURCE_DATE_EPOCH=0"}
	log_path := foundation.join(work, "/stage3_step.log")

	// Phase 0: hex0-seed self-assembles AMD64/hex0_AMD64.hex0 into artifact/hex0.
	phase0_cmd := [3]string{hex0_seed_path, "./AMD64/hex0_AMD64.hex0", "./AMD64/artifact/hex0"}
	if rc, ran := tier2_stage3_run_exec(phase0_cmd[:], work, stripped_env[:], log_path); !ran || rc != 0 {
		result.refusal = .Bootstrap_Step_Nonzero
		result.detail = fmt.aprintf("hex0-seed self-assembly exited %d", rc, allocator = allocator)
		return nil, false
	}
	hex0_built, hex0_built_err := os.read_entire_file(foundation.join(work, "/AMD64/artifact/hex0"), context.temp_allocator)
	if hex0_built_err != nil || !slice.equal(hex0_built, seed_bytes) {
		result.refusal = .Hex0_Seed_Mismatch
		result.detail = strings.clone("AMD64/artifact/hex0 differs from hex0-seed", allocator)
		return nil, false
	}

	// Phase 0b: artifact/hex0 assembles kaem-minimal.hex0 into artifact/kaem-0.
	hex0_art_path := foundation.join(work, "/AMD64/artifact/hex0")
	phase0b_cmd := [3]string{hex0_art_path, "./AMD64/kaem-minimal.hex0", "./AMD64/artifact/kaem-0"}
	if rc, ran := tier2_stage3_run_exec(phase0b_cmd[:], work, stripped_env[:], log_path); !ran || rc != 0 {
		result.refusal = .Bootstrap_Step_Nonzero
		result.detail = fmt.aprintf("kaem-0 assembly exited %d", rc, allocator = allocator)
		return nil, false
	}

	// Phases 1..11: kaem-0 runs mescc-tools-mini-kaem.kaem to build M1, hex2, kaem.
	kaem0_path := foundation.join(work, "/AMD64/artifact/kaem-0")
	mini_cmd := [2]string{kaem0_path, "./AMD64/mescc-tools-mini-kaem.kaem"}
	if rc, ran := tier2_stage3_run_exec(mini_cmd[:], work, stripped_env[:], log_path); !ran || rc != 0 {
		result.refusal = .Bootstrap_Step_Nonzero
		result.detail = fmt.aprintf("mescc-tools-mini-kaem.kaem exited %d", rc, allocator = allocator)
		return nil, false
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
		return nil, false
	}

	// Check every core Stage 3 binary against upstream amd64.answers SHA-256.
	Expected_Artifact :: struct {
		rel_path:   string,
		sha256_hex: string,
		out_hash:   ^blake3.Hash,
		out_bytes:  ^int,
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
	for item in artifacts {
		bytes, read_err := os.read_entire_file(foundation.join(work, "/", item.rel_path), context.temp_allocator)
		if read_err != nil || len(bytes) == 0 {
			result.refusal = .Output_Hash_Mismatch
			result.detail = fmt.aprintf("missing output binary %s", item.rel_path, allocator = allocator)
			return nil, false
		}
		got_sha := tier2_sha256_hex(bytes)
		if got_sha != item.sha256_hex {
			result.refusal = .Output_Hash_Mismatch
			result.detail = fmt.aprintf("%s sha256 mismatch: got %s expected %s", item.rel_path, got_sha, item.sha256_hex, allocator = allocator)
			return nil, false
		}
		item.out_hash^ = blake3.hash(bytes)
		item.out_bytes^ = len(bytes)
		if item.rel_path == "AMD64/bin/M2-Planet" {
			m2_planet_bin_bytes = bytes
		}
	}
	return m2_planet_bin_bytes, true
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
		defer os.remove_all(work)

		m2_planet_bin_bytes, boot_ok := tier2_stage3_bootstrap_workspace(source_dir, work, false, &result, allocator)
		if !boot_ok {
			return result
		}

		// Explicit stripped environment with zero PATH and zero host C compilers.
		stripped_env := [1]string{"SOURCE_DATE_EPOCH=0"}
		log_path := foundation.join(work, "/stage3_step.log")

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

// Closed set of refusals returned by Stage 4 (GNU Mes 0.28 + mescc + NYACC)
// source validation and end-to-end verification.
Tier2_Stage4_Refusal :: enum u8 {
	None                             = 0,
	Empty_Source_Path                = 1,
	Missing_Source_Directory         = 2,
	Missing_Required_File            = 3,
	Stage3_Bootstrap_Refused         = 4,
	Unsupported_Host                 = 5,
	Workspace_Setup_Refused          = 6,
	Stage3_Extra_Tool_Nonzero        = 7,
	Mes_Build_Nonzero                = 8,
	Mes_Output_Hash_Mismatch         = 9,
	Mes_Determinism_Mismatch         = 10,
	Mes_Scheme_Eval_Mismatch         = 11,
	Mescc_Probe_Compile_Nonzero      = 12,
	Mescc_Probe_Determinism_Mismatch = 13,
	Mescc_Probe_Execution_Mismatch   = 14,
}

// Validated upstream source directories required for Tier 2 Stage 4.
Tier2_Stage4_Sources :: struct {
	stage0_posix_dir: string,
	mes_dir:          string,
	nyacc_dir:        string,
}

// End-to-end verification result for Tier 2 Stage 4 (mes-0.28 + mescc on x86-64).
Tier2_Stage4_Verify_Result :: struct {
	refusal:                  Tier2_Stage4_Refusal,
	detail:                   string,
	m2_planet_hash:           blake3.Hash,
	mes_m2_run1_hash:         blake3.Hash,
	mes_m2_run2_hash:         blake3.Hash,
	mes_m2_sha256:            string,
	mes_m2_bytes:             int,
	scheme_version_stdout:    string,
	scheme_eval_stdout:       string,
	probe_elf_run1_hash:      blake3.Hash,
	probe_elf_run2_hash:      blake3.Hash,
	probe_elf_bytes:          int,
	probe_exit_code:          int,
	probe_stdout:             string,
	stage3_elapsed_ms:        i64,
	mes_build_elapsed_ms:     i64,
	scheme_eval_elapsed_ms:   i64,
	mescc_compile_elapsed_ms: i64,
	elapsed_milliseconds:     i64,
}

// Validated guest_builder Recipe_Spec and Guest_Build_Spec bundle for Stage 4
// (mes-0.28 + mescc from pinned unpatched upstream mes-0.28 and nyacc-1.00.2-lb1).
Tier2_Stage4_Guest_Recipe :: struct {
	recipe_spec:             pr.Recipe_Spec,
	guest_spec:              gb.Guest_Build_Spec,
	recipe_hash:             blake3.Hash,
	recipe_object:           []u8,
	upstream_m2_planet_hash: blake3.Hash,
	mes_source_hash:         blake3.Hash,
	nyacc_source_hash:       blake3.Hash,
}

// Extra stage0-posix sources needed to build Stage 3 mkdir and cp with M2-Mesoplanet
// so kaem.run executes with zero host binaries in PATH.
@(rodata)
TIER2_STAGE4_STAGE0_EXTRA_FILES := [?]string {
	"mescc-tools-extra/mkdir.c",
	"mescc-tools-extra/cp.c",
}

// Files required inside MES_SOURCE for x86-64 mes-m2 bootstrap and mescc compilation.
@(rodata)
TIER2_STAGE4_MES_REQUIRED_FILES := [?]string {
	"kaem.x86_64",
	"kaem.run",
	"scripts/mescc.scm.in",
	"include/linux/x86_64/kernel-stat.h",
	"include/linux/x86_64/signal.h",
	"include/linux/x86_64/syscall.h",
	"mes/module/srfi/srfi-9-struct.mes",
	"mes/module/srfi/srfi-9/gnu-struct.mes",
	"module/mescc.scm",
	"module/mescc/mescc.scm",
	"lib/linux/x86_64-mes/elf64-header.hex2",
	"lib/linux/x86_64-mes/elf64-footer-single-main.hex2",
	"lib/x86_64-mes/x86_64.M1",
	"src/mes.c",
}

// Subdirectories of MES_SOURCE copied into each isolated Mes build workspace.
@(rodata)
TIER2_STAGE4_MES_WORKSPACE_SUBDIRS := [?]string {
	"include",
	"lib",
	"mes",
	"module",
	"scripts",
	"src",
}

// Files required inside NYACC_SOURCE for mescc C99 parsing.
@(rodata)
TIER2_STAGE4_NYACC_REQUIRED_FILES := [?]string {
	"module/nyacc/lang/c99/parser.scm",
	"module/nyacc/lang/c99/cpp.scm",
	"module/nyacc/lang/c99/mach.d/c99-tab.scm",
	"module/nyacc/lang/c99/mach.d/c99-act.scm",
}

// Validate that stage0_posix_dir, mes_dir, and nyacc_dir exist and hold every
// upstream file required for Stage 4 (mes-m2 build and mescc compilation).
tier2_stage4_sources_validate :: proc(
	stage0_posix_dir: string,
	mes_dir: string,
	nyacc_dir: string,
) -> (refusal: Tier2_Stage4_Refusal, detail: string) {
	s3_refusal, s3_missing := tier2_stage3_source_dir_validate(stage0_posix_dir)
	switch s3_refusal {
	case .None:
	case .Empty_Source_Path:
		return .Empty_Source_Path, STAGE0_POSIX_SOURCE_ENV
	case .Missing_Source_Directory:
		return .Missing_Source_Directory, stage0_posix_dir
	case .Missing_Required_File:
		return .Missing_Required_File, s3_missing
	case .Hex0_Seed_Mismatch,
	     .Unsupported_Host,
	     .Workspace_Setup_Refused,
	     .Bootstrap_Step_Nonzero,
	     .Output_Hash_Mismatch,
	     .M2_Planet_Self_Host_Mismatch,
	     .Probe_Compile_Nonzero,
	     .Probe_Determinism_Mismatch,
	     .Probe_Execution_Mismatch:
		return .Stage3_Bootstrap_Refused, s3_missing
	}
	for rel in TIER2_STAGE4_STAGE0_EXTRA_FILES {
		if !os.is_file(foundation.join(stage0_posix_dir, "/", rel)) {
			return .Missing_Required_File, rel
		}
	}

	if len(strings.trim_space(mes_dir)) == 0 {
		return .Empty_Source_Path, MES_SOURCE_ENV
	}
	if !os.is_dir(mes_dir) {
		return .Missing_Source_Directory, mes_dir
	}
	for rel in TIER2_STAGE4_MES_REQUIRED_FILES {
		if !os.is_file(foundation.join(mes_dir, "/", rel)) {
			return .Missing_Required_File, rel
		}
	}

	if len(strings.trim_space(nyacc_dir)) == 0 {
		return .Empty_Source_Path, NYACC_SOURCE_ENV
	}
	if !os.is_dir(nyacc_dir) {
		return .Missing_Source_Directory, nyacc_dir
	}
	for rel in TIER2_STAGE4_NYACC_REQUIRED_FILES {
		if !os.is_file(foundation.join(nyacc_dir, "/", rel)) {
			return .Missing_Required_File, rel
		}
	}

	return .None, ""
}

// Read STAGE0_POSIX_SOURCE, MES_SOURCE, and NYACC_SOURCE from the environment
// and validate their contents.
tier2_stage4_sources_from_env :: proc(
	allocator := context.temp_allocator,
	stage0_env := STAGE0_POSIX_SOURCE_ENV,
	mes_env := MES_SOURCE_ENV,
	nyacc_env := NYACC_SOURCE_ENV,
) -> (sources: Tier2_Stage4_Sources, refusal: Tier2_Stage4_Refusal, detail: string) {
	s0 := os.get_env(stage0_env, allocator)
	mes := os.get_env(mes_env, allocator)
	nyacc := os.get_env(nyacc_env, allocator)
	val_refusal, val_detail := tier2_stage4_sources_validate(s0, mes, nyacc)
	if val_refusal != .None {
		return {}, val_refusal, val_detail
	}
	return Tier2_Stage4_Sources{
		stage0_posix_dir = s0,
		mes_dir          = mes,
		nyacc_dir        = nyacc,
	}, .None, ""
}

// Copy one regular file from src_path to dst_path using Odin file I/O alone.
@(private = "file")
tier2_copy_file :: proc(src_path: string, dst_path: string) -> bool {
	data, read_err := os.read_entire_file(src_path, context.temp_allocator)
	if read_err != nil {
		return false
	}
	return os.write_entire_file(dst_path, data) == nil
}

// Prepare an isolated writable GNU Mes 0.28 workspace for x86-64 kaem build:
// writes include/mes/config.h, copies x86_64 arch headers into include/arch/,
// materializes srfi-9 struct modules, and copies kaem.x86_64 and kaem.run.
@(private = "file")
tier2_stage4_prepare_mes_workspace :: proc(mes_dir: string, dst_dir: string) -> bool {
	if !foundation.make_folder(dst_dir) {
		return false
	}
	for sub in TIER2_STAGE4_MES_WORKSPACE_SUBDIRS {
		if !tier2_copy_tree(foundation.join(mes_dir, "/", sub), foundation.join(dst_dir, "/", sub)) {
			return false
		}
	}
	if !tier2_copy_file(foundation.join(mes_dir, "/kaem.x86_64"), foundation.join(dst_dir, "/kaem.x86_64")) ||
		!tier2_copy_file(foundation.join(mes_dir, "/kaem.run"), foundation.join(dst_dir, "/kaem.run")) {
		return false
	}

	config_h := "#undef SYSTEM_LIBC\n#define MES_VERSION \"0.28\"\n"
	if os.write_entire_file(foundation.join(dst_dir, "/include/mes/config.h"), transmute([]u8)config_h) != nil {
		return false
	}

	arch_dir := foundation.join(dst_dir, "/include/arch")
	if !foundation.make_folder(arch_dir) {
		return false
	}
	arch_headers := [3]string{"kernel-stat.h", "signal.h", "syscall.h"}
	for hdr in arch_headers {
		if !tier2_copy_file(
			foundation.join(dst_dir, "/include/linux/x86_64/", hdr),
			foundation.join(arch_dir, "/", hdr),
		) {
			return false
		}
	}

	// Upstream mes-0.28 stores srfi-9.mes and srfi-9/gnu.mes as symlinks to
	// their -struct.mes files; materialize them as regular files in the copy.
	if !tier2_copy_file(
		foundation.join(dst_dir, "/mes/module/srfi/srfi-9-struct.mes"),
		foundation.join(dst_dir, "/mes/module/srfi/srfi-9.mes"),
	) || !tier2_copy_file(
		foundation.join(dst_dir, "/mes/module/srfi/srfi-9/gnu-struct.mes"),
		foundation.join(dst_dir, "/mes/module/srfi/srfi-9/gnu.mes"),
	) {
		return false
	}

	return true
}

// Compile one C probe through bootstrapped mes-m2 + mescc.scm + NYACC -> M1 ->
// hex2 inside run_dir with zero PATH and return the linked x86-64 ELF bytes.
@(private = "file")
tier2_stage4_compile_mescc_probe :: proc(
	mes_work_dir: string,
	nyacc_dir: string,
	stage3_bin_dir: string,
	run_dir: string,
	allocator := context.temp_allocator,
) -> (elf_bytes: []u8, elf_path: string, ok: bool) {
	if !foundation.make_folder(run_dir) {
		return nil, "", false
	}
	probe_src := foundation.join(run_dir, "/probe.c")
	probe_elf := foundation.join(run_dir, "/probe_elf")
	log_path := foundation.join(run_dir, "/mescc.log")
	if os.write_entire_file(probe_src, transmute([]u8)string(TIER2_STAGE4_PROBE_C_SOURCE)) != nil {
		return nil, "", false
	}

	mes_m2_bin := foundation.join(mes_work_dir, "/bin/mes-m2")
	mescc_scm := foundation.join(mes_work_dir, "/scripts/mescc.scm")
	guile_path := fmt.tprintf("%s/mes/module:%s/module:%s/module", mes_work_dir, mes_work_dir, nyacc_dir)
	mescc_env := [?]string {
		"SOURCE_DATE_EPOCH=0",
		"MES_ARENA=" + TIER2_STAGE4_MES_ARENA,
		"MES_STACK=" + TIER2_STAGE4_MES_STACK,
		fmt.tprintf("MES_PREFIX=%s", mes_work_dir),
		fmt.tprintf("includedir=%s/include", mes_work_dir),
		fmt.tprintf("libdir=%s/lib", mes_work_dir),
		fmt.tprintf("GUILE_LOAD_PATH=%s", guile_path),
		fmt.tprintf("M1=%s/M1", stage3_bin_dir),
		fmt.tprintf("HEX2=%s/hex2", stage3_bin_dir),
		fmt.tprintf("BLOOD_ELF=%s/blood-elf", stage3_bin_dir),
	}
	mescc_cmd := [?]string {
		mes_m2_bin,
		"--no-auto-compile",
		"-e",
		"main",
		mescc_scm,
		"--",
		"-L",
		"lib",
		"-m",
		"64",
		"-nostdlib",
		"-I",
		"include",
		"-I",
		"include/linux/x86_64",
		"-o",
		probe_elf,
		probe_src,
	}
	if rc, ran := tier2_stage3_run_exec(mescc_cmd[:], mes_work_dir, mescc_env[:], log_path); !ran || rc != 0 {
		return nil, "", false
	}
	data, read_err := os.read_entire_file(probe_elf, allocator)
	if read_err != nil || len(data) == 0 {
		return nil, "", false
	}
	return data, probe_elf, true
}

// Execute Tier 2 Stage 4 on Linux x86-64 from the 229-byte hex0-seed with zero
// host C compilers and zero host binaries in PATH:
//   1. Runs Stage 3 stage0-posix 1.9.1 (hex0-seed -> M1, hex2, kaem, blood-elf,
//      M2-Mesoplanet, M2-Planet) plus Stage 3 mkdir and cp via M2-Mesoplanet.
//   2. Builds bin/mes-m2 from unpatched mes-0.28 twice in separate workspaces
//      using only Stage 3 binaries (kaem --strict --file kaem.x86_64) and
//      verifies exact byte length, SHA-256 digest, and byte-for-byte equality.
//   3. Runs Scheme evaluation in bin/mes-m2 (--version and -c expression).
//   4. Compiles a minimal C probe twice in separate directories through
//      mes-m2 + mescc.scm + nyacc-1.00.2-lb1 -> M1 -> hex2, verifies
//      byte-for-byte ELF equality, and executes the ELF checking stdout and exit.
tier2_stage4_mes_verify :: proc(
	stage0_posix_dir: string,
	mes_dir: string,
	nyacc_dir: string,
	allocator := context.allocator,
) -> Tier2_Stage4_Verify_Result {
	result := Tier2_Stage4_Verify_Result{}
	started := time.tick_now()

	src_refusal, src_detail := tier2_stage4_sources_validate(stage0_posix_dir, mes_dir, nyacc_dir)
	if src_refusal != .None {
		result.refusal = src_refusal
		result.detail = strings.clone(src_detail, allocator)
		return result
	}

	when ODIN_OS != .Linux || ODIN_ARCH != .amd64 {
		result.refusal = .Unsupported_Host
		result.detail = strings.clone("Stage 4 execution requires Linux x86-64", allocator)
		return result
	} else {
		temp_base, _ := os.temp_dir(context.temp_allocator)
		if temp_base == "" {
			temp_base = "/tmp"
		}
		work := fmt.tprintf("%s/modus_tier2_stage4_%d_%d", strings.trim_right(temp_base, "/"), os.get_pid(), time.tick_now()._nsec)
		_ = os.remove_all(work)
		if !foundation.make_folder(work) {
			result.refusal = .Workspace_Setup_Refused
			result.detail = strings.clone("cannot create temporary Stage 4 workspace", allocator)
			return result
		}
		defer os.remove_all(work)

		// Step 1: Run Stage 3 stage0-posix AMD64 bootstrap from 229-byte hex0-seed.
		s3_started := time.tick_now()
		stage3_dir := foundation.join(work, "/stage3")
		stage3_res := Tier2_Stage3_Verify_Result{}
		_, s3_ok := tier2_stage3_bootstrap_workspace(stage0_posix_dir, stage3_dir, true, &stage3_res, context.temp_allocator)
		if !s3_ok {
			result.refusal = .Stage3_Bootstrap_Refused
			result.detail = fmt.aprintf("Stage 3 refused (%v): %s", stage3_res.refusal, stage3_res.detail, allocator = allocator)
			return result
		}
		result.m2_planet_hash = stage3_res.m2_planet_hash

		// Build Stage 3 mkdir and cp using M2-Mesoplanet so mes-0.28 kaem.run
		// executes using only Stage 3 binaries and zero host PATH entries.
		extra_dir := foundation.join(stage3_dir, "/mescc-tools-extra")
		extra_log := foundation.join(work, "/stage3_extra.log")
		extra_env := [?]string {
			"SOURCE_DATE_EPOCH=0",
			"M2LIBC_PATH=../M2libc",
			"PATH=../AMD64/bin",
			"TMPDIR=../AMD64/artifact",
		}
		meso_bin := foundation.join(stage3_dir, "/AMD64/bin/M2-Mesoplanet")
		extra_tools := [2]string{"mkdir", "cp"}
		for tool_name in extra_tools {
			src_c := fmt.tprintf("%s.c", tool_name)
			out_bin := fmt.tprintf("../AMD64/bin/%s", tool_name)
			cmd := [?]string {
				meso_bin,
				"--operating-system",
				"Linux",
				"--architecture",
				"amd64",
				"-f",
				src_c,
				"-o",
				out_bin,
			}
			if rc, ran := tier2_stage3_run_exec(cmd[:], extra_dir, extra_env[:], extra_log); !ran || rc != 0 {
				result.refusal = .Stage3_Extra_Tool_Nonzero
				result.detail = fmt.aprintf("M2-Mesoplanet failed building %s (exit %d)", tool_name, rc, allocator = allocator)
				return result
			}
		}
		result.stage3_elapsed_ms = i64(time.duration_milliseconds(time.tick_since(s3_started)))

		// Step 2: Build bin/mes-m2 twice in independent workspaces using ONLY
		// Stage 3 binaries (PATH restricted exclusively to stage3/AMD64/bin).
		mes_started := time.tick_now()
		stage3_bin_dir := foundation.join(stage3_dir, "/AMD64/bin")
		kaem_bin := foundation.join(stage3_bin_dir, "/kaem")
		mes_env := [?]string {
			"SOURCE_DATE_EPOCH=0",
			fmt.tprintf("PATH=%s", stage3_bin_dir),
		}
		mes_run1 := foundation.join(work, "/mes_run1")
		mes_run2 := foundation.join(work, "/mes_run2")
		if !tier2_stage4_prepare_mes_workspace(mes_dir, mes_run1) ||
			!tier2_stage4_prepare_mes_workspace(mes_dir, mes_run2) {
			result.refusal = .Workspace_Setup_Refused
			result.detail = strings.clone("cannot prepare Mes 0.28 build workspaces", allocator)
			return result
		}

		kaem_cmd := [4]string{kaem_bin, "--strict", "--file", "kaem.x86_64"}
		if rc, ran := tier2_stage3_run_exec(kaem_cmd[:], mes_run1, mes_env[:], foundation.join(work, "/mes_run1.log")); !ran || rc != 0 {
			result.refusal = .Mes_Build_Nonzero
			result.detail = fmt.aprintf("mes-m2 run 1 kaem.x86_64 exited %d", rc, allocator = allocator)
			return result
		}
		if rc, ran := tier2_stage3_run_exec(kaem_cmd[:], mes_run2, mes_env[:], foundation.join(work, "/mes_run2.log")); !ran || rc != 0 {
			result.refusal = .Mes_Build_Nonzero
			result.detail = fmt.aprintf("mes-m2 run 2 kaem.x86_64 exited %d", rc, allocator = allocator)
			return result
		}
		result.mes_build_elapsed_ms = i64(time.duration_milliseconds(time.tick_since(mes_started)))

		mes_bin1, err1 := os.read_entire_file(foundation.join(mes_run1, "/bin/mes-m2"), context.temp_allocator)
		mes_bin2, err2 := os.read_entire_file(foundation.join(mes_run2, "/bin/mes-m2"), context.temp_allocator)
		if err1 != nil || err2 != nil || len(mes_bin1) != TIER2_MES_M2_BYTES || len(mes_bin2) != TIER2_MES_M2_BYTES {
			result.refusal = .Mes_Output_Hash_Mismatch
			result.detail = fmt.aprintf("bin/mes-m2 length mismatch: run1=%d run2=%d expected=%d", len(mes_bin1), len(mes_bin2), TIER2_MES_M2_BYTES, allocator = allocator)
			return result
		}
		got_sha := tier2_sha256_hex(mes_bin1, context.temp_allocator)
		result.mes_m2_sha256 = strings.clone(got_sha, allocator)
		result.mes_m2_bytes = len(mes_bin1)
		result.mes_m2_run1_hash = blake3.hash(mes_bin1)
		result.mes_m2_run2_hash = blake3.hash(mes_bin2)
		if got_sha != TIER2_MES_M2_SHA256 {
			result.refusal = .Mes_Output_Hash_Mismatch
			result.detail = fmt.aprintf("bin/mes-m2 sha256 mismatch: got %s expected %s", got_sha, TIER2_MES_M2_SHA256, allocator = allocator)
			return result
		}
		if !slice.equal(mes_bin1, mes_bin2) || result.mes_m2_run1_hash != result.mes_m2_run2_hash {
			result.refusal = .Mes_Determinism_Mismatch
			result.detail = strings.clone("bin/mes-m2 bytes diverge across two independent builds", allocator)
			return result
		}

		// Step 3: Verify Scheme evaluation in bin/mes-m2 with zero PATH.
		scheme_started := time.tick_now()
		mes_m2_path := foundation.join(mes_run1, "/bin/mes-m2")
		scheme_env := [2]string {
			"SOURCE_DATE_EPOCH=0",
			"GUILE_LOAD_PATH=mes/module:module",
		}
		ver_out := foundation.join(work, "/mes_version.txt")
		ver_cmd := [2]string{mes_m2_path, "--version"}
		ver_rc, ver_ran := tier2_stage3_run_exec(ver_cmd[:], mes_run1, scheme_env[:], ver_out)
		ver_bytes, ver_err := os.read_entire_file(ver_out, context.temp_allocator)
		if ver_err == nil {
			result.scheme_version_stdout = strings.clone(string(ver_bytes), allocator)
		}
		if !ver_ran || ver_rc != 0 || !strings.has_prefix(result.scheme_version_stdout, TIER2_STAGE4_SCHEME_VERSION_PREFIX) {
			result.refusal = .Mes_Scheme_Eval_Mismatch
			result.detail = fmt.aprintf("mes-m2 --version exited %d with output %q", ver_rc, result.scheme_version_stdout, allocator = allocator)
			return result
		}

		eval_out := foundation.join(work, "/mes_eval.txt")
		eval_cmd := [3]string{mes_m2_path, "-c", TIER2_STAGE4_SCHEME_EXPR}
		eval_rc, eval_ran := tier2_stage3_run_exec(eval_cmd[:], mes_run1, scheme_env[:], eval_out)
		eval_bytes, eval_err := os.read_entire_file(eval_out, context.temp_allocator)
		if eval_err == nil {
			result.scheme_eval_stdout = strings.clone(string(eval_bytes), allocator)
		}
		result.scheme_eval_elapsed_ms = i64(time.duration_milliseconds(time.tick_since(scheme_started)))
		if !eval_ran || eval_rc != 0 || result.scheme_eval_stdout != TIER2_STAGE4_SCHEME_EXPECTED_STDOUT {
			result.refusal = .Mes_Scheme_Eval_Mismatch
			result.detail = fmt.aprintf("mes-m2 -c exited %d with output %q", eval_rc, result.scheme_eval_stdout, allocator = allocator)
			return result
		}

		// Step 4: Instantiate scripts/mescc.scm from scripts/mescc.scm.in and
		// compile a minimal C probe twice in independent directories through
		// mes-m2 + mescc.scm + nyacc -> M1 -> hex2 with zero PATH.
		mescc_started := time.tick_now()
		mescc_in_bytes, mescc_in_err := os.read_entire_file(foundation.join(mes_run1, "/scripts/mescc.scm.in"), context.temp_allocator)
		if mescc_in_err != nil {
			result.refusal = .Workspace_Setup_Refused
			result.detail = strings.clone("cannot read scripts/mescc.scm.in", allocator)
			return result
		}
		mescc_txt := string(mescc_in_bytes)
		mescc_txt, _ = strings.replace_all(mescc_txt, "@prefix@", mes_run1, context.temp_allocator)
		mescc_txt, _ = strings.replace_all(mescc_txt, "@VERSION@", "0.28", context.temp_allocator)
		mescc_txt, _ = strings.replace_all(mescc_txt, "@mes_cpu@", "x86_64", context.temp_allocator)
		mescc_txt, _ = strings.replace_all(mescc_txt, "@mes_kernel@", "linux", context.temp_allocator)
		if os.write_entire_file(foundation.join(mes_run1, "/scripts/mescc.scm"), transmute([]u8)mescc_txt) != nil {
			result.refusal = .Workspace_Setup_Refused
			result.detail = strings.clone("cannot write scripts/mescc.scm", allocator)
			return result
		}

		probe_elf1, probe_path1, p1_ok := tier2_stage4_compile_mescc_probe(
			mes_run1, nyacc_dir, stage3_bin_dir, foundation.join(work, "/probe_run1"),
		)
		probe_elf2, _, p2_ok := tier2_stage4_compile_mescc_probe(
			mes_run1, nyacc_dir, stage3_bin_dir, foundation.join(work, "/probe_run2"),
		)
		result.mescc_compile_elapsed_ms = i64(time.duration_milliseconds(time.tick_since(mescc_started)))
		if !p1_ok || !p2_ok {
			result.refusal = .Mescc_Probe_Compile_Nonzero
			result.detail = strings.clone("mes-m2 + mescc.scm + nyacc -> M1 -> hex2 probe compile did not succeed", allocator)
			return result
		}
		result.probe_elf_run1_hash = blake3.hash(probe_elf1)
		result.probe_elf_run2_hash = blake3.hash(probe_elf2)
		result.probe_elf_bytes = len(probe_elf1)
		if !slice.equal(probe_elf1, probe_elf2) || result.probe_elf_run1_hash != result.probe_elf_run2_hash {
			result.refusal = .Mescc_Probe_Determinism_Mismatch
			result.detail = strings.clone("mescc compiled probe ELF bytes differ across two runs", allocator)
			return result
		}

		// Execute the mescc-compiled x86-64 ELF probe and verify stdout and exit code.
		stripped_env := [1]string{"SOURCE_DATE_EPOCH=0"}
		probe_out_path := foundation.join(work, "/probe_stdout.txt")
		probe_cmd := [1]string{probe_path1}
		probe_rc, probe_ran := tier2_stage3_run_exec(probe_cmd[:], work, stripped_env[:], probe_out_path)
		stdout_bytes, stdout_err := os.read_entire_file(probe_out_path, context.temp_allocator)
		result.probe_exit_code = probe_rc
		if stdout_err == nil {
			result.probe_stdout = strings.clone(string(stdout_bytes), allocator)
		}
		if !probe_ran || probe_rc != TIER2_STAGE4_PROBE_EXPECTED_EXIT || result.probe_stdout != TIER2_STAGE4_PROBE_EXPECTED_STDOUT {
			result.refusal = .Mescc_Probe_Execution_Mismatch
			result.detail = fmt.aprintf("mescc probe exited %d with stdout %q", probe_rc, result.probe_stdout, allocator = allocator)
			return result
		}

		result.elapsed_milliseconds = i64(time.duration_milliseconds(time.tick_since(started)))
		return result
	}
}

// Package a validated plans_recipes.Recipe_Spec and guest_builder.Guest_Build_Spec
// for Tier 2 Stage 4 (GNU Mes 0.28 + mescc from pinned unpatched mes-0.28 and
// nyacc-1.00.2-lb1), cryptographically linked to Stage 3 m2_planet output tree,
// mes_source, and nyacc_source, with read-only inputs, zero network, and frozen epoch 0.
tier2_stage4_guest_recipe_make :: proc(
	kernel: []u8,
	archive: []u8,
	stage3_m2_planet_output_tree: blake3.Hash,
	mes_source_tree: blake3.Hash,
	nyacc_source_tree: blake3.Hash,
	allocator := context.temp_allocator,
) -> (result: Tier2_Stage4_Guest_Recipe, ok: bool) {
	if len(kernel) == 0 ||
		len(archive) == 0 ||
		bootstrap_hash_is_zero(stage3_m2_planet_output_tree) ||
		bootstrap_hash_is_zero(mes_source_tree) ||
		bootstrap_hash_is_zero(nyacc_source_tree) {
		return {}, false
	}

	kernel_hash := blake3.hash(kernel)
	guest: gb.Guest_Build_Spec
	guest.kernel_hash = kernel_hash
	guest.root_image_hash = kernel_hash
	guest.frozen_epoch_seconds = TIER2_FROZEN_EPOCH
	guest.memory_pages = TIER2_STAGE4_MEMORY_PAGES
	guest.output_size_bound = TIER2_STAGE4_OUTPUT_BYTES
	guest.max_guest_exits = TIER2_STAGE4_EXITS_MOST
	guest.allow_network = false
	guest.allow_real_clock = false
	guest.allow_writable_inputs = false
	if gb.build_spec_set_command(&guest, TIER2_STAGE4_MES_COMMAND) != .None {
		return {}, false
	}
	if gb.build_spec_set_initial_archive(&guest, archive) != .None {
		return {}, false
	}
	if gb.validate_build_spec(&guest) != .None {
		return {}, false
	}

	in_m2, r0 := pr.recipe_input_make("m2_planet", .Tree, stage3_m2_planet_output_tree)
	in_mes, r1 := pr.recipe_input_make("mes_source", .Tree, mes_source_tree)
	in_nyacc, r2 := pr.recipe_input_make("nyacc_source", .Tree, nyacc_source_tree)
	if r0 != .None || r1 != .None || r2 != .None {
		return {}, false
	}

	spec: pr.Recipe_Spec
	spec.builder_hash = pr.guest_builder_hash()
	spec.output_kind = .Tree
	spec.source_date_unix = TIER2_FROZEN_EPOCH
	spec.output_block_limit = TIER2_STAGE4_OUTPUT_BYTES / gb.GUEST_PAGE_BYTES
	spec.input_count = 3
	spec.inputs[0] = in_m2
	spec.inputs[1] = in_mes
	spec.inputs[2] = in_nyacc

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
	result.upstream_m2_planet_hash = stage3_m2_planet_output_tree
	result.mes_source_hash = mes_source_tree
	result.nyacc_source_hash = nyacc_source_tree
	return result, true
}

// Closed set of refusals returned by Stage 5 (TinyCC 0.9.26-1147-gee75a10c)
// source validation and end-to-end verification.
Tier2_Stage5_Refusal :: enum u8 {
	None                          = 0,
	Empty_Source_Path             = 1,
	Missing_Source_Directory      = 2,
	Missing_Required_File         = 3,
	Stage3_Bootstrap_Refused      = 4,
	Stage4_Bootstrap_Refused      = 5,
	Unsupported_Host              = 6,
	Workspace_Setup_Refused       = 7,
	Mescc_Lib_Build_Nonzero       = 8,
	Tcc_Mes_Compile_Nonzero       = 9,
	Tcc_Mes_Link_Nonzero          = 10,
	Tcc_Mes_Output_Hash_Mismatch  = 11,
	Tcc_Mes_Version_Mismatch      = 12,
	Tcc_Libc_Rebuild_Nonzero      = 13,
	Tcc_Self_Host_Nonzero         = 14,
	Tcc_Self_Host_Mismatch        = 15,
	Tcc_Probe_Compile_Nonzero     = 16,
	Tcc_Probe_Determinism_Mismatch = 17,
	Tcc_Probe_Execution_Mismatch  = 18,
	Tcc_X86_64_Object_Mismatch    = 19,
	Tcc_Smoke_Determinism_Mismatch = 20,
}

// Validated upstream source directories required for Tier 2 Stage 5.
Tier2_Stage5_Sources :: struct {
	stage0_posix_dir: string,
	mes_dir:          string,
	nyacc_dir:        string,
	tcc_dir:          string,
}

// Fast unit-test verification result for Tier 2 Stage 5 (validates Stage 3,
// Stage 4 mes-m2, x86-mes runtime objects, and deterministic mescc compilation
// of unpatched upstream TinyCC source with zero host C compilers).
Tier2_Stage5_Smoke_Result :: struct {
	refusal:                 Tier2_Stage5_Refusal,
	detail:                  string,
	mes_m2_hash:             blake3.Hash,
	crt1_hash:               blake3.Hash,
	libmescc_hash:           blake3.Hash,
	tcc_unit_run1_hash:      blake3.Hash,
	tcc_unit_run2_hash:      blake3.Hash,
	tcc_unit_bytes:          int,
	stage3_elapsed_ms:       i64,
	mes_build_elapsed_ms:    i64,
	mescc_tcc_elapsed_ms:    i64,
	elapsed_milliseconds:    i64,
}

// Full end-to-end verification result for Tier 2 Stage 5 (unpatched TinyCC
// 0.9.26-1147-gee75a10c from Stage 3 + Stage 4 through tcc-mes and self-hosted
// tcc-boot5 == tcc-boot6 fixed point plus C99 probe and ELF64 x86-64 object).
Tier2_Stage5_Verify_Result :: struct {
	refusal:                  Tier2_Stage5_Refusal,
	detail:                   string,
	mes_m2_hash:              blake3.Hash,
	tcc_mes_hash:             blake3.Hash,
	tcc_mes_sha256:           string,
	tcc_mes_bytes:            int,
	tcc_mes_version_stdout:   string,
	tcc_boot5_hash:           blake3.Hash,
	tcc_boot6_hash:           blake3.Hash,
	tcc_boot_sha256:          string,
	tcc_boot_bytes:           int,
	probe_elf_run1_hash:      blake3.Hash,
	probe_elf_run2_hash:      blake3.Hash,
	probe_elf_bytes:          int,
	probe_exit_code:          int,
	probe_stdout:             string,
	x86_64_obj_hash:          blake3.Hash,
	x86_64_obj_bytes:         int,
	stage3_elapsed_ms:        i64,
	mes_build_elapsed_ms:     i64,
	mescc_libs_elapsed_ms:    i64,
	tcc_mes_elapsed_ms:       i64,
	tcc_self_host_elapsed_ms: i64,
	probe_elapsed_ms:         i64,
	elapsed_milliseconds:     i64,
}

// Validated guest_builder Recipe_Spec and Guest_Build_Spec bundle for Stage 5
// (TinyCC 0.9.26-1147-gee75a10c from pinned unpatched upstream sources).
Tier2_Stage5_Guest_Recipe :: struct {
	recipe_spec:             pr.Recipe_Spec,
	guest_spec:              gb.Guest_Build_Spec,
	recipe_hash:             blake3.Hash,
	recipe_object:           []u8,
	upstream_m2_planet_hash: blake3.Hash,
	upstream_mes_hash:       blake3.Hash,
	mes_source_hash:         blake3.Hash,
	nyacc_source_hash:       blake3.Hash,
	tcc_source_hash:         blake3.Hash,
}

// Files required inside TCC_SOURCE for unpatched TinyCC 0.9.26-1147-gee75a10c bootstrap.
@(rodata)
TIER2_STAGE5_TCC_REQUIRED_FILES := [?]string {
	"VERSION",
	"bootstrap.sh",
	"boot.sh",
	"tcc.h",
	"elf.h",
	"tcc.c",
	"libtcc.c",
	"tcctools.c",
	"tccpp.c",
	"tccgen.c",
	"tccelf.c",
	"tccrun.c",
	"tccasm.c",
	"i386-gen.c",
	"i386-link.c",
	"i386-asm.c",
	"x86_64-gen.c",
	"x86_64-link.c",
}

// Additional x86 files required inside MES_SOURCE for Stage 5 TinyCC bootstrap.
@(rodata)
TIER2_STAGE5_MES_X86_REQUIRED_FILES := [?]string {
	"include/linux/x86/kernel-stat.h",
	"include/linux/x86/signal.h",
	"include/linux/x86/syscall.h",
	"lib/x86-mes/x86.M1",
	"lib/linux/x86-mes/elf32-header.hex2",
	"lib/linux/x86-mes/elf32-footer-single-main.hex2",
	"lib/linux/x86-mes-mescc/crt1.c",
	"lib/linux/x86-mes-mescc/_exit.c",
	"lib/linux/x86-mes-mescc/_write.c",
	"lib/linux/x86-mes-mescc/syscall.c",
	"lib/linux/x86-mes-mescc/syscall-internal.c",
	"lib/x86-mes-mescc/setjmp.c",
	"lib/linux/x86-mes-gcc/crt1.c",
	"lib/linux/x86-mes-gcc/crti.c",
	"lib/linux/x86-mes-gcc/crtn.c",
	"lib/linux/x86-mes-gcc/_exit.c",
	"lib/linux/x86-mes-gcc/_write.c",
	"lib/linux/x86-mes-gcc/syscall.c",
	"lib/linux/x86-mes-gcc/syscall-internal.c",
	"lib/x86-mes-gcc/setjmp.c",
	"lib/libtcc1.c",
	"lib/stdlib/abort.c",
}

// The 10 TinyCC translation units compiled by mes-m2 + mescc.scm into tcc-mes.
@(rodata)
TIER2_STAGE5_TCC_UNITS := [10]string {
	"tccpp",
	"tccgen",
	"tccelf",
	"tccrun",
	"i386-gen",
	"i386-link",
	"i386-asm",
	"tccasm",
	"libtcc",
	"tcc",
}

// Upstream mes-0.28 build-aux/configure-lib.sh libc_tcc_SOURCES plus abort.c,
// split into 12 chunks for bounded parallel compilation through mescc.
@(private = "file")
tier2_stage5_mescc_libc_chunks :: proc() -> [12][]string {
	@(static) c00 := [?]string {
		"lib/mes/__init_io.c", "lib/mes/eputs.c", "lib/mes/oputs.c", "lib/mes/globals.c",
		"lib/stdlib/exit.c", "lib/linux/x86-mes-mescc/_exit.c", "lib/linux/x86-mes-mescc/_write.c",
		"lib/stdlib/puts.c", "lib/string/strlen.c", "lib/ctype/isnumber.c",
		"lib/mes/abtol.c", "lib/mes/cast.c", "lib/mes/eputc.c",
	}
	@(static) c01 := [?]string {
		"lib/mes/fdgetc.c", "lib/mes/fdputc.c", "lib/mes/fdputs.c", "lib/mes/fdungetc.c",
		"lib/mes/itoa.c", "lib/mes/ltoa.c", "lib/mes/ltoab.c", "lib/mes/mes_open.c",
		"lib/mes/ntoab.c", "lib/mes/oputc.c", "lib/mes/ultoa.c", "lib/mes/utoa.c",
		"lib/stub/__raise.c",
	}
	@(static) c02 := [?]string {
		"lib/ctype/isdigit.c", "lib/ctype/isspace.c", "lib/ctype/isxdigit.c",
		"lib/mes/assert_msg.c", "lib/posix/write.c", "lib/stdlib/atoi.c",
		"lib/linux/lseek.c", "lib/dirent/__getdirentries.c", "lib/dirent/closedir.c",
		"lib/dirent/opendir.c", "lib/mes/__assert_fail.c", "lib/mes/__buffered_read.c",
		"lib/mes/__mes_debug.c",
	}
	@(static) c03 := [?]string {
		"lib/posix/execv.c", "lib/posix/getcwd.c", "lib/posix/getenv.c",
		"lib/posix/isatty.c", "lib/posix/open.c", "lib/posix/buffered-read.c",
		"lib/posix/setenv.c", "lib/posix/wait.c", "lib/stdio/fgetc.c",
		"lib/stdio/fputc.c", "lib/stdio/fputs.c", "lib/stdio/getc.c",
		"lib/stdio/getchar.c",
	}
	@(static) c04 := [?]string {
		"lib/stdio/putc.c", "lib/stdio/putchar.c", "lib/stdio/ungetc.c",
		"lib/stdlib/calloc.c", "lib/stdlib/free.c", "lib/stdlib/realloc.c",
		"lib/string/memchr.c", "lib/string/memcmp.c", "lib/string/memcpy.c",
		"lib/string/memmove.c", "lib/string/memset.c", "lib/string/strcmp.c",
		"lib/string/strcpy.c", "lib/string/strncmp.c", "lib/posix/raise.c",
		"lib/x86-mes-mescc/setjmp.c",
	}
	@(static) c05 := [?]string {
		"lib/linux/access.c", "lib/linux/brk.c", "lib/linux/chdir.c", "lib/linux/chmod.c",
		"lib/linux/clock_gettime.c", "lib/linux/close.c", "lib/linux/dup.c", "lib/linux/dup2.c",
		"lib/linux/execve.c", "lib/linux/fcntl.c", "lib/linux/fork.c", "lib/linux/fstat.c",
		"lib/linux/fsync.c", "lib/linux/_getcwd.c", "lib/linux/getdents.c",
		"lib/linux/gettimeofday.c", "lib/linux/ioctl3.c", "lib/linux/link.c", "lib/linux/lstat.c",
	}
	@(static) c06 := [?]string {
		"lib/linux/_open3.c", "lib/linux/malloc.c", "lib/linux/mkdir.c", "lib/linux/nanosleep.c",
		"lib/linux/pipe.c", "lib/linux/_read.c", "lib/linux/readdir.c", "lib/linux/rename.c",
		"lib/linux/rmdir.c", "lib/linux/stat.c", "lib/linux/symlink.c", "lib/linux/time.c",
		"lib/linux/umask.c", "lib/linux/uname.c", "lib/linux/unlink.c", "lib/linux/utimensat.c",
		"lib/linux/wait4.c", "lib/linux/waitpid.c", "lib/linux/x86-mes-mescc/syscall.c",
		"lib/linux/getpid.c", "lib/linux/kill.c",
	}
	@(static) c07 := [?]string {
		"lib/ctype/islower.c", "lib/ctype/isupper.c", "lib/ctype/tolower.c", "lib/ctype/toupper.c",
		"lib/mes/abtod.c", "lib/mes/dtoab.c", "lib/mes/search-path.c", "lib/posix/execvp.c",
		"lib/stdio/fclose.c", "lib/stdio/fdopen.c", "lib/stdio/ferror.c", "lib/stdio/fflush.c",
		"lib/stdio/fopen.c", "lib/stdio/fprintf.c", "lib/stdio/fread.c", "lib/stdio/fseek.c",
		"lib/stdio/ftell.c", "lib/stdio/fwrite.c", "lib/stdio/printf.c", "lib/stdio/remove.c",
	}
	@(static) c08 := [?]string {
		"lib/stdio/snprintf.c", "lib/stdio/sprintf.c", "lib/stdio/sscanf.c",
		"lib/stdio/vfprintf.c", "lib/stdio/vprintf.c", "lib/stdio/vsnprintf.c",
		"lib/stdio/vsprintf.c",
	}
	@(static) c09 := [?]string {
		"lib/stdio/vsscanf.c", "lib/stdlib/qsort.c", "lib/stdlib/strtod.c", "lib/stdlib/strtof.c",
		"lib/stdlib/strtol.c", "lib/stdlib/strtold.c", "lib/stdlib/strtoll.c",
		"lib/stdlib/strtoul.c", "lib/stdlib/strtoull.c",
	}
	@(static) c10 := [?]string {
		"lib/string/memmem.c", "lib/string/strcat.c", "lib/string/strchr.c",
		"lib/string/strerror.c", "lib/string/strlwr.c", "lib/string/strncpy.c",
		"lib/string/strpbrk.c", "lib/string/strrchr.c", "lib/string/strstr.c",
		"lib/string/strupr.c", "lib/stdlib/abort.c",
	}
	@(static) c11 := [?]string {
		"lib/stub/sigaction.c", "lib/stub/ldexp.c", "lib/stub/mprotect.c",
		"lib/stub/localtime.c", "lib/stub/putenv.c", "lib/stub/realpath.c",
		"lib/stub/sigemptyset.c",
	}
	return [12][]string {
		c00[:], c01[:], c02[:], c03[:], c04[:], c05[:],
		c06[:], c07[:], c08[:], c09[:], c10[:], c11[:],
	}
}

// Validate that stage0_posix_dir, mes_dir, nyacc_dir, and tcc_dir exist and
// hold every upstream file required for Stage 5 (TinyCC bootstrap).
tier2_stage5_source_validate :: proc(
	stage0_posix_dir: string,
	mes_dir: string,
	nyacc_dir: string,
	tcc_dir: string,
) -> (refusal: Tier2_Stage5_Refusal, detail: string) {
	s4_refusal, s4_detail := tier2_stage4_sources_validate(stage0_posix_dir, mes_dir, nyacc_dir)
	switch s4_refusal {
	case .None:
	case .Empty_Source_Path:
		return .Empty_Source_Path, s4_detail
	case .Missing_Source_Directory:
		return .Missing_Source_Directory, s4_detail
	case .Missing_Required_File:
		return .Missing_Required_File, s4_detail
	case .Stage3_Bootstrap_Refused:
		return .Stage3_Bootstrap_Refused, s4_detail
	case .Unsupported_Host,
	     .Workspace_Setup_Refused,
	     .Stage3_Extra_Tool_Nonzero,
	     .Mes_Build_Nonzero,
	     .Mes_Output_Hash_Mismatch,
	     .Mes_Determinism_Mismatch,
	     .Mes_Scheme_Eval_Mismatch,
	     .Mescc_Probe_Compile_Nonzero,
	     .Mescc_Probe_Determinism_Mismatch,
	     .Mescc_Probe_Execution_Mismatch:
		return .Stage4_Bootstrap_Refused, s4_detail
	}

	for rel in TIER2_STAGE5_MES_X86_REQUIRED_FILES {
		if !os.is_file(foundation.join(mes_dir, "/", rel)) {
			return .Missing_Required_File, rel
		}
	}

	if len(strings.trim_space(tcc_dir)) == 0 {
		return .Empty_Source_Path, TCC_SOURCE_ENV
	}
	if !os.is_dir(tcc_dir) {
		return .Missing_Source_Directory, tcc_dir
	}
	for rel in TIER2_STAGE5_TCC_REQUIRED_FILES {
		if !os.is_file(foundation.join(tcc_dir, "/", rel)) {
			return .Missing_Required_File, rel
		}
	}

	return .None, ""
}

// Read STAGE0_POSIX_SOURCE, MES_SOURCE, NYACC_SOURCE, and TCC_SOURCE from the
// environment and validate their contents.
tier2_stage5_source_from_env :: proc(
	allocator := context.temp_allocator,
	stage0_env := STAGE0_POSIX_SOURCE_ENV,
	mes_env := MES_SOURCE_ENV,
	nyacc_env := NYACC_SOURCE_ENV,
	tcc_env := TCC_SOURCE_ENV,
) -> (sources: Tier2_Stage5_Sources, refusal: Tier2_Stage5_Refusal, detail: string) {
	s0 := os.get_env(stage0_env, allocator)
	mes := os.get_env(mes_env, allocator)
	nyacc := os.get_env(nyacc_env, allocator)
	tcc := os.get_env(tcc_env, allocator)
	val_refusal, val_detail := tier2_stage5_source_validate(s0, mes, nyacc, tcc)
	if val_refusal != .None {
		return {}, val_refusal, val_detail
	}
	return Tier2_Stage5_Sources{
		stage0_posix_dir = s0,
		mes_dir          = mes,
		nyacc_dir        = nyacc,
		tcc_dir          = tcc,
	}, .None, ""
}

// One child process job executed by tier2_stage5_run_batch.
@(private = "file")
Tier2_Stage5_Job :: struct {
	label:       string,
	command:     []string,
	working_dir: string,
	env:         []string,
	log_path:    string,
}

// Execute jobs in bounded parallel waves of at most max_workers concurrent
// child processes (no host shell, no threads). Returns the first failing label
// and exit code, or ("", 0, true) when every job exits 0.
@(private = "file")
tier2_stage5_run_batch :: proc(
	jobs: []Tier2_Stage5_Job,
	max_workers := TIER2_STAGE5_MAX_WORKERS,
) -> (failed_label: string, failed_rc: int, ok: bool) {
	limit := max_workers
	if limit < 1 {
		limit = 1
	}
	Active_Proc :: struct {
		label:  string,
		proc_h: os.Process,
		log_fd: ^os.File,
	}
	active := make([dynamic]Active_Proc, 0, limit, context.temp_allocator)

	idx := 0
	for idx < len(jobs) {
		clear(&active)
		for idx < len(jobs) && len(active) < limit {
			job := jobs[idx]
			idx += 1
			log_fd, open_err := os.open(job.log_path, {.Read, .Write, .Create, .Trunc}, os.Permissions_Default_File)
			if open_err != nil {
				for a in active {
					_, _ = os.process_wait(a.proc_h)
					os.close(a.log_fd)
				}
				return job.label, -1, false
			}
			child, start_err := os.process_start({
				command     = job.command,
				working_dir = job.working_dir,
				env         = job.env,
				stdout      = log_fd,
				stderr      = log_fd,
			})
			if start_err != nil {
				os.close(log_fd)
				for a in active {
					_, _ = os.process_wait(a.proc_h)
					os.close(a.log_fd)
				}
				return job.label, -1, false
			}
			append(&active, Active_Proc{label = job.label, proc_h = child, log_fd = log_fd})
		}

		wave_ok := true
		for a in active {
			state, wait_err := os.process_wait(a.proc_h)
			os.close(a.log_fd)
			if wave_ok && (wait_err != nil || !state.exited || state.exit_code != 0) {
				wave_ok = false
				failed_label = a.label
				failed_rc = state.exit_code if (wait_err == nil && state.exited) else -1
			}
		}
		if !wave_ok {
			return failed_label, failed_rc, false
		}
	}
	return "", 0, true
}

// Prepared Stage 3 + Stage 4 workspace paths shared by Stage 5 smoke and full
// verification routines.
@(private = "file")
Tier2_Stage5_Base_Workspace :: struct {
	stage3_bin_dir: string,
	mes_work_dir:   string,
	inc_x86_dir:    string,
	mes_m2_bin:     string,
	mescc_scm:      string,
	guile_path:     string,
	mes_m2_hash:    blake3.Hash,
	stage3_ms:      i64,
	mes_build_ms:   i64,
}

// Bootstrap Stage 3 (stage0-posix AMD64 plus mkdir/cp) and Stage 4 (bin/mes-m2,
// scripts/mescc.scm, and x86 include tree) inside work using zero host C
// compilers and zero host PATH entries.
@(private = "file")
tier2_stage5_setup_stage3_and_stage4 :: proc(
	stage0_posix_dir: string,
	mes_dir: string,
	nyacc_dir: string,
	work: string,
	allocator := context.allocator,
) -> (base: Tier2_Stage5_Base_Workspace, refusal: Tier2_Stage5_Refusal, detail: string) {
	// Step 1: Run Stage 3 stage0-posix AMD64 bootstrap from 229-byte hex0-seed.
	s3_started := time.tick_now()
	stage3_dir := foundation.join(work, "/stage3")
	stage3_res := Tier2_Stage3_Verify_Result{}
	_, s3_ok := tier2_stage3_bootstrap_workspace(stage0_posix_dir, stage3_dir, true, &stage3_res, context.temp_allocator)
	if !s3_ok {
		return {}, .Stage3_Bootstrap_Refused, fmt.aprintf("Stage 3 refused (%v): %s", stage3_res.refusal, stage3_res.detail, allocator = allocator)
	}

	extra_dir := foundation.join(stage3_dir, "/mescc-tools-extra")
	extra_log := foundation.join(work, "/stage3_extra.log")
	extra_env := [?]string {
		"SOURCE_DATE_EPOCH=0",
		"M2LIBC_PATH=../M2libc",
		"PATH=../AMD64/bin",
		"TMPDIR=../AMD64/artifact",
	}
	meso_bin := foundation.join(stage3_dir, "/AMD64/bin/M2-Mesoplanet")
	extra_tools := [2]string{"mkdir", "cp"}
	for tool_name in extra_tools {
		cmd := [?]string {
			meso_bin, "--operating-system", "Linux", "--architecture", "amd64",
			"-f", fmt.tprintf("%s.c", tool_name), "-o", fmt.tprintf("../AMD64/bin/%s", tool_name),
		}
		if rc, ran := tier2_stage3_run_exec(cmd[:], extra_dir, extra_env[:], extra_log); !ran || rc != 0 {
			return {}, .Stage3_Bootstrap_Refused, fmt.aprintf("M2-Mesoplanet failed building %s (exit %d)", tool_name, rc, allocator = allocator)
		}
	}
	base.stage3_ms = i64(time.duration_milliseconds(time.tick_since(s3_started)))
	base.stage3_bin_dir = foundation.join(stage3_dir, "/AMD64/bin")

	// Step 2: Build bin/mes-m2 from unpatched mes-0.28 using only Stage 3 tools.
	mes_started := time.tick_now()
	base.mes_work_dir = foundation.join(work, "/mes")
	if !tier2_stage4_prepare_mes_workspace(mes_dir, base.mes_work_dir) {
		return {}, .Workspace_Setup_Refused, strings.clone("cannot prepare Mes 0.28 workspace", allocator)
	}
	kaem_bin := foundation.join(base.stage3_bin_dir, "/kaem")
	mes_env := [?]string {
		"SOURCE_DATE_EPOCH=0",
		fmt.tprintf("PATH=%s", base.stage3_bin_dir),
	}
	kaem_cmd := [4]string{kaem_bin, "--strict", "--file", "kaem.x86_64"}
	if rc, ran := tier2_stage3_run_exec(kaem_cmd[:], base.mes_work_dir, mes_env[:], foundation.join(work, "/mes_build.log")); !ran || rc != 0 {
		return {}, .Stage4_Bootstrap_Refused, fmt.aprintf("mes-m2 kaem.x86_64 exited %d", rc, allocator = allocator)
	}
	base.mes_build_ms = i64(time.duration_milliseconds(time.tick_since(mes_started)))

	base.mes_m2_bin = foundation.join(base.mes_work_dir, "/bin/mes-m2")
	mes_bytes, mes_err := os.read_entire_file(base.mes_m2_bin, context.temp_allocator)
	if mes_err != nil || len(mes_bytes) != TIER2_MES_M2_BYTES || tier2_sha256_hex(mes_bytes, context.temp_allocator) != TIER2_MES_M2_SHA256 {
		return {}, .Stage4_Bootstrap_Refused, strings.clone("bin/mes-m2 output hash mismatch", allocator)
	}
	base.mes_m2_hash = blake3.hash(mes_bytes)

	// Instantiate scripts/mescc.scm from scripts/mescc.scm.in.
	mescc_in, mescc_err := os.read_entire_file(foundation.join(base.mes_work_dir, "/scripts/mescc.scm.in"), context.temp_allocator)
	if mescc_err != nil {
		return {}, .Workspace_Setup_Refused, strings.clone("cannot read scripts/mescc.scm.in", allocator)
	}
	mescc_txt := string(mescc_in)
	mescc_txt, _ = strings.replace_all(mescc_txt, "@prefix@", base.mes_work_dir, context.temp_allocator)
	mescc_txt, _ = strings.replace_all(mescc_txt, "@VERSION@", "0.28", context.temp_allocator)
	mescc_txt, _ = strings.replace_all(mescc_txt, "@mes_cpu@", "x86_64", context.temp_allocator)
	mescc_txt, _ = strings.replace_all(mescc_txt, "@mes_kernel@", "linux", context.temp_allocator)
	base.mescc_scm = foundation.join(base.mes_work_dir, "/scripts/mescc.scm")
	if os.write_entire_file(base.mescc_scm, transmute([]u8)mescc_txt) != nil {
		return {}, .Workspace_Setup_Refused, strings.clone("cannot write scripts/mescc.scm", allocator)
	}

	// Build a dedicated x86 include tree so mescc --arch=x86 -m 32 reads i386
	// syscall numbers from include/arch/ rather than x86_64 syscall numbers.
	base.inc_x86_dir = foundation.join(work, "/mes_inc_x86")
	if !tier2_copy_tree(foundation.join(base.mes_work_dir, "/include"), base.inc_x86_dir) {
		return {}, .Workspace_Setup_Refused, strings.clone("cannot copy x86 Mes include tree", allocator)
	}
	x86_arch_headers := [3]string{"kernel-stat.h", "signal.h", "syscall.h"}
	for hdr in x86_arch_headers {
		if !tier2_copy_file(
			foundation.join(base.inc_x86_dir, "/linux/x86/", hdr),
			foundation.join(base.inc_x86_dir, "/arch/", hdr),
		) {
			return {}, .Workspace_Setup_Refused, strings.clone("cannot populate x86 arch headers", allocator)
		}
	}

	base.guile_path = fmt.tprintf("%s/mes/module:%s/module:%s/module", base.mes_work_dir, base.mes_work_dir, nyacc_dir)
	return base, .None, ""
}

// Build an explicit stripped environment for mes-m2 + mescc.scm targeting x86.
@(private = "file")
tier2_stage5_mescc32_env :: proc(base: ^Tier2_Stage5_Base_Workspace, arena: string) -> []string {
	env := make([]string, 10, context.temp_allocator)
	env[0] = "SOURCE_DATE_EPOCH=0"
	env[1] = fmt.tprintf("MES_ARENA=%s", arena)
	env[2] = "MES_STACK=" + TIER2_STAGE5_MES_STACK
	env[3] = fmt.tprintf("MES_PREFIX=%s", base.mes_work_dir)
	env[4] = fmt.tprintf("includedir=%s", base.inc_x86_dir)
	env[5] = fmt.tprintf("libdir=%s/lib", base.mes_work_dir)
	env[6] = fmt.tprintf("GUILE_LOAD_PATH=%s", base.guile_path)
	env[7] = fmt.tprintf("M1=%s/M1", base.stage3_bin_dir)
	env[8] = fmt.tprintf("HEX2=%s/hex2", base.stage3_bin_dir)
	env[9] = fmt.tprintf("BLOOD_ELF=%s/blood-elf", base.stage3_bin_dir)
	return env
}

// Build the mescc.scm --arch=x86 -m 32 argv for compiling one TinyCC unit.
@(private = "file")
tier2_stage5_mescc_tcc_unit_cmd :: proc(
	base: ^Tier2_Stage5_Base_Workspace,
	out_s: string,
	src_c: string,
) -> []string {
	args := [?]string {
		base.mes_m2_bin,
		"--no-auto-compile",
		"-e",
		"main",
		base.mescc_scm,
		"--",
		"--arch=x86",
		"-m",
		"32",
		"-S",
		"-o",
		out_s,
		"-I",
		base.inc_x86_dir,
		"-I",
		foundation.join(base.mes_work_dir, "/lib"),
		"-I",
		".",
		"-D",
		"BOOTSTRAP=1",
		"-D",
		"TCC_TARGET_I386=1",
		"-D",
		"inline=",
		"-D",
		"CONFIG_TCCDIR=\".\"",
		"-D",
		"CONFIG_SYSROOT=\"/\"",
		"-D",
		"CONFIG_TCC_CRTPREFIX=\".\"",
		"-D",
		"CONFIG_TCC_ELFINTERP=\"/mes/loader\"",
		"-D",
		"CONFIG_TCC_LIBPATHS=\".\"",
		"-D",
		"CONFIG_TCC_SYSINCLUDEPATHS=\".\"",
		"-D",
		"TCC_LIBGCC=\"./libc.a\"",
		"-D",
		"CONFIG_TCC_LIBTCC1_MES=0",
		"-D",
		"CONFIG_TCCBOOT=1",
		"-D",
		"CONFIG_TCC_STATIC=1",
		"-D",
		"CONFIG_USE_LIBGCC=1",
		"-D",
		"TCC_MES_LIBC=1",
		"-D",
		"TCC_VERSION=\"0.9.26\"",
		src_c,
	}
	out := make([]string, len(args), context.temp_allocator)
	copy(out, args[:])
	return out
}

// Concatenate source files under base_dir into dst_file using Odin file I/O.
@(private = "file")
tier2_stage5_concat_c_sources :: proc(base_dir: string, rel_files: []string, dst_file: string) -> bool {
	buf := make([dynamic]u8, context.temp_allocator)
	for rel in rel_files {
		header := fmt.tprintf("// %s\n", rel)
		append(&buf, ..transmute([]u8)header)
		data, err := os.read_entire_file(foundation.join(base_dir, "/", rel), context.temp_allocator)
		if err != nil {
			return false
		}
		append(&buf, ..data)
		append(&buf, '\n')
	}
	return os.write_entire_file(dst_file, buf[:]) == nil
}

// Concatenate existing files into dst_file using Odin file I/O alone.
@(private = "file")
tier2_stage5_concat_files :: proc(paths: []string, dst_file: string) -> bool {
	buf := make([dynamic]u8, context.temp_allocator)
	for p in paths {
		data, err := os.read_entire_file(p, context.temp_allocator)
		if err != nil {
			return false
		}
		append(&buf, ..data)
	}
	return os.write_entire_file(dst_file, buf[:]) == nil
}

// Fast Stage 5 smoke verification designed for toolUnitTests on 4-vCPU CI:
// runs Stage 3 + Stage 4 (mes-m2), compiles x86-mes crt1.o and libmescc.a,
// and compiles unpatched upstream TinyCC i386-link.c twice in parallel through
// mes-m2 + mescc.scm --arch=x86 -m 32 + nyacc with zero host C compilers,
// asserting byte-for-byte deterministic M1 assembly output.
tier2_stage5_tcc_smoke_verify :: proc(
	stage0_posix_dir: string,
	mes_dir: string,
	nyacc_dir: string,
	tcc_dir: string,
	allocator := context.allocator,
) -> Tier2_Stage5_Smoke_Result {
	result := Tier2_Stage5_Smoke_Result{}
	started := time.tick_now()

	src_refusal, src_detail := tier2_stage5_source_validate(stage0_posix_dir, mes_dir, nyacc_dir, tcc_dir)
	if src_refusal != .None {
		result.refusal = src_refusal
		result.detail = strings.clone(src_detail, allocator)
		return result
	}

	when ODIN_OS != .Linux || ODIN_ARCH != .amd64 {
		result.refusal = .Unsupported_Host
		result.detail = strings.clone("Stage 5 execution requires Linux x86-64", allocator)
		return result
	} else {
		temp_base, _ := os.temp_dir(context.temp_allocator)
		if temp_base == "" {
			temp_base = "/tmp"
		}
		work := fmt.tprintf("%s/modus_tier2_stage5_smoke_%d_%d", strings.trim_right(temp_base, "/"), os.get_pid(), time.tick_now()._nsec)
		_ = os.remove_all(work)
		if !foundation.make_folder(work) {
			result.refusal = .Workspace_Setup_Refused
			result.detail = strings.clone("cannot create temporary Stage 5 smoke workspace", allocator)
			return result
		}
		defer os.remove_all(work)

		base, base_ref, base_detail := tier2_stage5_setup_stage3_and_stage4(stage0_posix_dir, mes_dir, nyacc_dir, work, allocator)
		if base_ref != .None {
			result.refusal = base_ref
			result.detail = base_detail
			return result
		}
		result.stage3_elapsed_ms = base.stage3_ms
		result.mes_build_elapsed_ms = base.mes_build_ms
		result.mes_m2_hash = base.mes_m2_hash

		tcc_work1 := foundation.join(work, "/tcc_run1")
		tcc_work2 := foundation.join(work, "/tcc_run2")
		lib_out_dir := foundation.join(work, "/libcat/x86-mes")
		if !foundation.make_folder(lib_out_dir) ||
			!tier2_copy_tree(tcc_dir, tcc_work1) ||
			!tier2_copy_tree(tcc_dir, tcc_work2) ||
			os.write_entire_file(foundation.join(tcc_work1, "/config.h"), nil) != nil ||
			os.write_entire_file(foundation.join(tcc_work2, "/config.h"), nil) != nil {
			result.refusal = .Workspace_Setup_Refused
			result.detail = strings.clone("cannot prepare Stage 5 smoke workspaces", allocator)
			return result
		}

		compile_started := time.tick_now()
		env20 := tier2_stage5_mescc32_env(&base, TIER2_STAGE4_MES_ARENA)
		crt1_out := foundation.join(lib_out_dir, "/crt1.o")
		libmescc_out := foundation.join(lib_out_dir, "/libmescc.a")
		crt1_cmd := [?]string {
			base.mes_m2_bin, "--no-auto-compile", "-e", "main", base.mescc_scm, "--",
			"--arch=x86", "-m", "32", "-c", "-D", "HAVE_CONFIG_H=1",
			"-I", base.inc_x86_dir, "-L", "lib", "-o", crt1_out, "lib/linux/x86-mes-mescc/crt1.c",
		}
		libmescc_cmd := [?]string {
			base.mes_m2_bin, "--no-auto-compile", "-e", "main", base.mescc_scm, "--",
			"--arch=x86", "-m", "32", "-c", "-D", "HAVE_CONFIG_H=1",
			"-I", base.inc_x86_dir, "-L", "lib", "-o", libmescc_out, "lib/linux/x86-mes-mescc/syscall-internal.c",
		}
		unit1_cmd := tier2_stage5_mescc_tcc_unit_cmd(&base, "i386-link.s", "i386-link.c")
		unit2_cmd := tier2_stage5_mescc_tcc_unit_cmd(&base, "i386-link.s", "i386-link.c")

		jobs := [4]Tier2_Stage5_Job {
			{"crt1.o", crt1_cmd[:], base.mes_work_dir, env20, foundation.join(work, "/crt1.log")},
			{"libmescc.a", libmescc_cmd[:], base.mes_work_dir, env20, foundation.join(work, "/libmescc.log")},
			{"i386-link.c(run1)", unit1_cmd, tcc_work1, env20, foundation.join(work, "/unit1.log")},
			{"i386-link.c(run2)", unit2_cmd, tcc_work2, env20, foundation.join(work, "/unit2.log")},
		}
		fail_label, fail_rc, batch_ok := tier2_stage5_run_batch(jobs[:], 4)
		result.mescc_tcc_elapsed_ms = i64(time.duration_milliseconds(time.tick_since(compile_started)))
		if !batch_ok {
			if fail_label == "crt1.o" || fail_label == "libmescc.a" {
				result.refusal = .Mescc_Lib_Build_Nonzero
			} else {
				result.refusal = .Tcc_Mes_Compile_Nonzero
			}
			result.detail = fmt.aprintf("Stage 5 smoke job %s exited %d", fail_label, fail_rc, allocator = allocator)
			return result
		}

		crt1_bytes, e0 := os.read_entire_file(crt1_out, context.temp_allocator)
		libm_bytes, e1 := os.read_entire_file(libmescc_out, context.temp_allocator)
		u1_bytes, e2 := os.read_entire_file(foundation.join(tcc_work1, "/i386-link.s"), context.temp_allocator)
		u2_bytes, e3 := os.read_entire_file(foundation.join(tcc_work2, "/i386-link.s"), context.temp_allocator)
		if e0 != nil || e1 != nil || len(crt1_bytes) == 0 || len(libm_bytes) == 0 {
			result.refusal = .Mescc_Lib_Build_Nonzero
			result.detail = strings.clone("missing x86-mes crt1.o or libmescc.a output", allocator)
			return result
		}
		if e2 != nil || e3 != nil || len(u1_bytes) == 0 || !slice.equal(u1_bytes, u2_bytes) {
			result.refusal = .Tcc_Smoke_Determinism_Mismatch
			result.detail = strings.clone("unpatched TinyCC i386-link.s bytes differ across two runs", allocator)
			return result
		}

		result.crt1_hash = blake3.hash(crt1_bytes)
		result.libmescc_hash = blake3.hash(libm_bytes)
		result.tcc_unit_run1_hash = blake3.hash(u1_bytes)
		result.tcc_unit_run2_hash = blake3.hash(u2_bytes)
		result.tcc_unit_bytes = len(u1_bytes)
		result.elapsed_milliseconds = i64(time.duration_milliseconds(time.tick_since(started)))
		return result
	}
}

// Build TinyCC with a TinyCC compiler binary during the Stage 5 self-hosting
// progression (tcc-mes -> tcc-boot0..6 and tcc-x86_64).
@(private = "file")
tier2_stage5_tcc_compile_self :: proc(
	cc_path: string,
	work_dir: string,
	inc_dir: string,
	mes_lib_dir: string,
	out_name: string,
	target_define: string,
	extra_defines: []string,
	log_path: string,
) -> bool {
	cmd := make([dynamic]string, 0, 48, context.temp_allocator)
	append(&cmd, cc_path, "-static", "-o", out_name, "-B", ".")
	append(&cmd, "-I", ".", "-I", inc_dir, "-I", mes_lib_dir)
	append(&cmd, "-D", "BOOTSTRAP=1", "-D", "HAVE_SETJMP=1", "-D", target_define, "-D", "inline=")
	for def in extra_defines {
		append(&cmd, "-D", def)
	}
	append(
		&cmd,
		"-D", "CONFIG_TCCDIR=\".\"",
		"-D", "CONFIG_SYSROOT=\"/\"",
		"-D", "CONFIG_TCC_CRTPREFIX=\".\"",
		"-D", "CONFIG_TCC_ELFINTERP=\"/mes/loader\"",
		"-D", "CONFIG_TCC_LIBPATHS=\".\"",
		"-D", "CONFIG_TCC_SYSINCLUDEPATHS=\".\"",
		"-D", "TCC_LIBGCC=\"./libc.a\"",
		"-D", "CONFIG_TCC_LIBTCC1_MES=0",
		"-D", "CONFIG_TCCBOOT=1",
		"-D", "CONFIG_TCC_STATIC=1",
		"-D", "CONFIG_USE_LIBGCC=1",
		"-D", "TCC_MES_LIBC=1",
		"-D", "TCC_VERSION=\"0.9.26\"",
		"-D", "ONE_SOURCE=1",
		"-L", ".",
		"tcc.c",
	)
	stripped_env := [1]string{"SOURCE_DATE_EPOCH=0"}
	rc, ran := tier2_stage3_run_exec(cmd[:], work_dir, stripped_env[:], log_path)
	if !ran || rc != 0 {
		return false
	}
	return os.chmod(foundation.join(work_dir, "/", out_name), {.Read_User, .Write_User, .Execute_User}) == nil
}

// Execute the complete Tier 2 Stage 5 bootstrap on Linux x86-64 from the
// 229-byte hex0-seed with zero host C compilers, zero host PATH binaries, and
// zero upstream patches:
//   1. Runs Stage 3 (stage0-posix 1.9.1) and Stage 4 (mes-0.28 bin/mes-m2).
//   2. Compiles x86-mes crt1.o, libmescc.a, and libc+tcc.a via mes-m2 + mescc.scm.
//   3. Compiles all 10 unpatched TinyCC 0.9.26-1147-gee75a10c units and links
//      tcc-mes, verifying byte length, SHA-256, and -version output.
//   4. Uses tcc-mes to rebuild crt1.o, crti.o, crtn.o, libc.a, and libtcc1.a,
//      then self-hosts tcc-boot0 -> tcc-boot1 -> tcc-boot2 -> libtcc1.a
//      (HAVE_FLOAT=1) -> tcc-boot3 -> tcc-boot4 -> tcc-boot5 -> tcc-boot6,
//      proving exact byte-for-byte fixed-point equality (tcc-boot5 == tcc-boot6).
//   5. Compiles a C99 probe twice in separate directories through tcc-boot5,
//      proves byte-for-byte ELF equality, and executes it checking stdout/exit.
//   6. Compiles cross-target tcc-x86_64 via tcc-boot1 and verifies valid ELF64
//      EM_X86_64 ET_REL object emission for the C99 probe.
tier2_stage5_tcc_verify :: proc(
	stage0_posix_dir: string,
	mes_dir: string,
	nyacc_dir: string,
	tcc_dir: string,
	allocator := context.allocator,
) -> Tier2_Stage5_Verify_Result {
	result := Tier2_Stage5_Verify_Result{}
	started := time.tick_now()

	src_refusal, src_detail := tier2_stage5_source_validate(stage0_posix_dir, mes_dir, nyacc_dir, tcc_dir)
	if src_refusal != .None {
		result.refusal = src_refusal
		result.detail = strings.clone(src_detail, allocator)
		return result
	}

	when ODIN_OS != .Linux || ODIN_ARCH != .amd64 {
		result.refusal = .Unsupported_Host
		result.detail = strings.clone("Stage 5 execution requires Linux x86-64", allocator)
		return result
	} else {
		temp_base, _ := os.temp_dir(context.temp_allocator)
		if temp_base == "" {
			temp_base = "/tmp"
		}
		work := fmt.tprintf("%s/modus_tier2_stage5_%d_%d", strings.trim_right(temp_base, "/"), os.get_pid(), time.tick_now()._nsec)
		_ = os.remove_all(work)
		if !foundation.make_folder(work) {
			result.refusal = .Workspace_Setup_Refused
			result.detail = strings.clone("cannot create temporary Stage 5 workspace", allocator)
			return result
		}
		defer os.remove_all(work)

		// Steps 1 & 2: Stage 3 + Stage 4 mes-m2.
		base, base_ref, base_detail := tier2_stage5_setup_stage3_and_stage4(stage0_posix_dir, mes_dir, nyacc_dir, work, allocator)
		if base_ref != .None {
			result.refusal = base_ref
			result.detail = base_detail
			return result
		}
		result.stage3_elapsed_ms = base.stage3_ms
		result.mes_build_elapsed_ms = base.mes_build_ms
		result.mes_m2_hash = base.mes_m2_hash

		// Step 3: Build x86-mes crt1.o, libmescc.a, and 12 libc+tcc chunks in parallel.
		libs_started := time.tick_now()
		libcat_dir := foundation.join(work, "/libcat")
		lib_arch_dir := foundation.join(libcat_dir, "/x86-mes")
		if !foundation.make_folder(lib_arch_dir) {
			result.refusal = .Workspace_Setup_Refused
			result.detail = strings.clone("cannot create libcat directory", allocator)
			return result
		}
		chunks := tier2_stage5_mescc_libc_chunks()
		env20 := tier2_stage5_mescc32_env(&base, TIER2_STAGE4_MES_ARENA)
		lib_jobs := make([dynamic]Tier2_Stage5_Job, 0, 14, context.temp_allocator)

		crt1_cmd := [?]string {
			base.mes_m2_bin, "--no-auto-compile", "-e", "main", base.mescc_scm, "--",
			"--arch=x86", "-m", "32", "-c", "-D", "HAVE_CONFIG_H=1",
			"-I", base.inc_x86_dir, "-L", "lib",
			"-o", foundation.join(lib_arch_dir, "/crt1.o"), "lib/linux/x86-mes-mescc/crt1.c",
		}
		libm_cmd := [?]string {
			base.mes_m2_bin, "--no-auto-compile", "-e", "main", base.mescc_scm, "--",
			"--arch=x86", "-m", "32", "-c", "-D", "HAVE_CONFIG_H=1",
			"-I", base.inc_x86_dir, "-L", "lib",
			"-o", foundation.join(lib_arch_dir, "/libmescc.a"), "lib/linux/x86-mes-mescc/syscall-internal.c",
		}
		append(&lib_jobs, Tier2_Stage5_Job{"crt1.o", crt1_cmd[:], base.mes_work_dir, env20, foundation.join(libcat_dir, "/crt1.log")})
		append(&lib_jobs, Tier2_Stage5_Job{"libmescc.a", libm_cmd[:], base.mes_work_dir, env20, foundation.join(libcat_dir, "/libmescc.log")})

		chunk_o_paths := make([]string, len(chunks), context.temp_allocator)
		chunk_s_paths := make([]string, len(chunks), context.temp_allocator)
		for i in 0 ..< len(chunks) {
			c_path := fmt.tprintf("%s/c%02d.c", libcat_dir, i)
			o_path := fmt.tprintf("%s/c%02d.o", libcat_dir, i)
			s_path := fmt.tprintf("%s/c%02d.s", libcat_dir, i)
			if !tier2_stage5_concat_c_sources(base.mes_work_dir, chunks[i], c_path) {
				result.refusal = .Workspace_Setup_Refused
				result.detail = fmt.aprintf("cannot materialize libc+tcc chunk %02d", i, allocator = allocator)
				return result
			}
			chunk_o_paths[i] = o_path
			chunk_s_paths[i] = s_path
			cmd := make([]string, 19, context.temp_allocator)
			cmd[0] = base.mes_m2_bin
			cmd[1] = "--no-auto-compile"
			cmd[2] = "-e"
			cmd[3] = "main"
			cmd[4] = base.mescc_scm
			cmd[5] = "--"
			cmd[6] = "--arch=x86"
			cmd[7] = "-m"
			cmd[8] = "32"
			cmd[9] = "-c"
			cmd[10] = "-D"
			cmd[11] = "HAVE_CONFIG_H=1"
			cmd[12] = "-I"
			cmd[13] = base.inc_x86_dir
			cmd[14] = "-L"
			cmd[15] = "lib"
			cmd[16] = "-o"
			cmd[17] = o_path
			cmd[18] = c_path
			append(&lib_jobs, Tier2_Stage5_Job{fmt.tprintf("libc_chunk_%02d", i), cmd, base.mes_work_dir, env20, fmt.tprintf("%s/c%02d.log", libcat_dir, i)})
		}
		if fail_lbl, fail_rc, ok := tier2_stage5_run_batch(lib_jobs[:]); !ok {
			result.refusal = .Mescc_Lib_Build_Nonzero
			result.detail = fmt.aprintf("mescc lib job %s exited %d", fail_lbl, fail_rc, allocator = allocator)
			return result
		}
		if !tier2_stage5_concat_files(chunk_o_paths, foundation.join(lib_arch_dir, "/libc+tcc.a")) ||
			!tier2_stage5_concat_files(chunk_s_paths, foundation.join(lib_arch_dir, "/libc+tcc.s")) {
			result.refusal = .Mescc_Lib_Build_Nonzero
			result.detail = strings.clone("cannot archive libc+tcc.a from compiled chunks", allocator)
			return result
		}
		result.mescc_libs_elapsed_ms = i64(time.duration_milliseconds(time.tick_since(libs_started)))

		// Step 4: Compile all 10 unpatched TinyCC units in parallel and link tcc-mes.
		tcc_mes_started := time.tick_now()
		tcc_mes_dir := foundation.join(work, "/tcc_mes")
		if !tier2_copy_tree(tcc_dir, tcc_mes_dir) ||
			os.write_entire_file(foundation.join(tcc_mes_dir, "/config.h"), nil) != nil {
			result.refusal = .Workspace_Setup_Refused
			result.detail = strings.clone("cannot prepare tcc-mes build workspace", allocator)
			return result
		}
		env40 := tier2_stage5_mescc32_env(&base, TIER2_STAGE5_MES_ARENA)
		tcc_jobs := make([dynamic]Tier2_Stage5_Job, 0, len(TIER2_STAGE5_TCC_UNITS), context.temp_allocator)
		for unit in TIER2_STAGE5_TCC_UNITS {
			cmd := tier2_stage5_mescc_tcc_unit_cmd(&base, fmt.tprintf("%s.s", unit), fmt.tprintf("%s.c", unit))
			append(&tcc_jobs, Tier2_Stage5_Job{unit, cmd, tcc_mes_dir, env40, fmt.tprintf("%s/%s.log", tcc_mes_dir, unit)})
		}
		if fail_lbl, fail_rc, ok := tier2_stage5_run_batch(tcc_jobs[:]); !ok {
			result.refusal = .Tcc_Mes_Compile_Nonzero
			result.detail = fmt.aprintf("mescc compile of %s.c exited %d", fail_lbl, fail_rc, allocator = allocator)
			return result
		}

		link_cmd := [?]string {
			base.mes_m2_bin, "--no-auto-compile", "-e", "main", base.mescc_scm, "--",
			"--arch=x86", "-m", "32", "-o", "tcc-mes", "-nodefaultlibs",
			"-L", libcat_dir, "-L", foundation.join(base.mes_work_dir, "/lib"),
			"tccpp.s", "tccgen.s", "tccelf.s", "tccrun.s", "i386-gen.s",
			"i386-link.s", "i386-asm.s", "tccasm.s", "libtcc.s", "tcc.s",
			"-l", "c+tcc", "-l", "mescc",
		}
		if rc, ran := tier2_stage3_run_exec(link_cmd[:], tcc_mes_dir, env20, foundation.join(tcc_mes_dir, "/link.log")); !ran || rc != 0 {
			result.refusal = .Tcc_Mes_Link_Nonzero
			result.detail = fmt.aprintf("mescc link of tcc-mes exited %d", rc, allocator = allocator)
			return result
		}
		result.tcc_mes_elapsed_ms = i64(time.duration_milliseconds(time.tick_since(tcc_mes_started)))

		tcc_mes_path := foundation.join(tcc_mes_dir, "/tcc-mes")
		if os.chmod(tcc_mes_path, {.Read_User, .Write_User, .Execute_User}) != nil {
			result.refusal = .Workspace_Setup_Refused
			result.detail = strings.clone("cannot mark tcc-mes executable", allocator)
			return result
		}
		tcc_mes_bytes, tcc_mes_err := os.read_entire_file(tcc_mes_path, context.temp_allocator)
		if tcc_mes_err != nil || len(tcc_mes_bytes) != TIER2_TCC_MES_BYTES {
			result.refusal = .Tcc_Mes_Output_Hash_Mismatch
			result.detail = fmt.aprintf("tcc-mes length mismatch: got %d expected %d", len(tcc_mes_bytes), TIER2_TCC_MES_BYTES, allocator = allocator)
			return result
		}
		tcc_mes_sha := tier2_sha256_hex(tcc_mes_bytes, context.temp_allocator)
		result.tcc_mes_bytes = len(tcc_mes_bytes)
		result.tcc_mes_sha256 = strings.clone(tcc_mes_sha, allocator)
		result.tcc_mes_hash = blake3.hash(tcc_mes_bytes)
		if tcc_mes_sha != TIER2_TCC_MES_SHA256 {
			result.refusal = .Tcc_Mes_Output_Hash_Mismatch
			result.detail = fmt.aprintf("tcc-mes sha256 mismatch: got %s expected %s", tcc_mes_sha, TIER2_TCC_MES_SHA256, allocator = allocator)
			return result
		}

		// Verify tcc-mes -version with zero PATH.
		stripped_env := [1]string{"SOURCE_DATE_EPOCH=0"}
		ver_out := foundation.join(work, "/tcc_mes_version.txt")
		ver_cmd := [2]string{tcc_mes_path, "-version"}
		ver_rc, ver_ran := tier2_stage3_run_exec(ver_cmd[:], tcc_mes_dir, stripped_env[:], ver_out)
		ver_bytes, ver_err := os.read_entire_file(ver_out, context.temp_allocator)
		if ver_err == nil {
			result.tcc_mes_version_stdout = strings.clone(string(ver_bytes), allocator)
		}
		if !ver_ran || ver_rc != 0 || !strings.has_prefix(result.tcc_mes_version_stdout, TIER2_TCC_VERSION_PREFIX) {
			result.refusal = .Tcc_Mes_Version_Mismatch
			result.detail = fmt.aprintf("tcc-mes -version exited %d with output %q", ver_rc, result.tcc_mes_version_stdout, allocator = allocator)
			return result
		}

		// Step 5: Rebuild crt1.o, crti.o, crtn.o, libc.a, and libtcc1.a with tcc-mes,
		// then self-host tcc-boot0 through tcc-boot5 == tcc-boot6.
		self_started := time.tick_now()
		boot_dir := foundation.join(work, "/tcc_boot")
		obj_dir := foundation.join(boot_dir, "/obj")
		tcc_lib_dir := foundation.join(boot_dir, "/lib/tcc")
		if !tier2_copy_tree(tcc_dir, boot_dir) ||
			!foundation.make_folder(obj_dir) ||
			!foundation.make_folder(tcc_lib_dir) ||
			os.write_entire_file(foundation.join(boot_dir, "/config.h"), nil) != nil {
			result.refusal = .Workspace_Setup_Refused
			result.detail = strings.clone("cannot prepare tcc self-host workspace", allocator)
			return result
		}
		mes_lib_dir := foundation.join(base.mes_work_dir, "/lib")
		crt_names := [3]string{"crt1", "crti", "crtn"}
		for crt in crt_names {
			cmd := [?]string {
				tcc_mes_path, "-c", "-static", "-nostdlib", "-nostdinc",
				"-D", "HAVE_CONFIG_H=1", "-D", "BOOTSTRAP=1",
				"-I", base.inc_x86_dir, "-I", mes_lib_dir,
				"-o", fmt.tprintf("%s.o", crt),
				fmt.tprintf("%s/linux/x86-mes-gcc/%s.c", mes_lib_dir, crt),
			}
			if rc, ran := tier2_stage3_run_exec(cmd[:], boot_dir, stripped_env[:], foundation.join(boot_dir, "/crt.log")); !ran || rc != 0 {
				result.refusal = .Tcc_Libc_Rebuild_Nonzero
				result.detail = fmt.aprintf("tcc-mes failed compiling %s.c (exit %d)", crt, rc, allocator = allocator)
				return result
			}
		}

		// Compile all libc_tcc_SOURCES (using x86-mes-gcc for arch files, excluding
		// lib/stub/__raise.c since syscall-internal.c provides __raise) with tcc-mes.
		ar_cmd := make([dynamic]string, 0, 160, context.temp_allocator)
		append(&ar_cmd, tcc_mes_path, "-ar", "cr", "libc.a")
		obj_idx := 0
		for chunk in chunks {
			for rel in chunk {
				if rel == "lib/stub/__raise.c" {
					continue
				}
				src_rel := rel
				if strings.contains(rel, "x86-mes-mescc") {
					src_rel, _ = strings.replace_all(rel, "x86-mes-mescc", "x86-mes-gcc", context.temp_allocator)
				}
				obj_rel := fmt.tprintf("obj/l%03d.o", obj_idx)
				obj_idx += 1
				cmd := [?]string {
					tcc_mes_path, "-c", "-D", "HAVE_CONFIG_H=1", "-D", "BOOTSTRAP=1",
					"-I", base.inc_x86_dir, "-I", mes_lib_dir,
					"-o", obj_rel, foundation.join(base.mes_work_dir, "/", src_rel),
				}
				if rc, ran := tier2_stage3_run_exec(cmd[:], boot_dir, stripped_env[:], foundation.join(boot_dir, "/libc.log")); !ran || rc != 0 {
					result.refusal = .Tcc_Libc_Rebuild_Nonzero
					result.detail = fmt.aprintf("tcc-mes failed compiling %s (exit %d)", src_rel, rc, allocator = allocator)
					return result
				}
				append(&ar_cmd, obj_rel)
			}
		}
		// Include x86-mes-gcc/syscall-internal.c in libc.a.
		sys_int_obj := fmt.tprintf("obj/l%03d.o", obj_idx)
		sys_int_cmd := [?]string {
			tcc_mes_path, "-c", "-D", "HAVE_CONFIG_H=1", "-D", "BOOTSTRAP=1",
			"-I", base.inc_x86_dir, "-I", mes_lib_dir,
			"-o", sys_int_obj, foundation.join(mes_lib_dir, "/linux/x86-mes-gcc/syscall-internal.c"),
		}
		if rc, ran := tier2_stage3_run_exec(sys_int_cmd[:], boot_dir, stripped_env[:], foundation.join(boot_dir, "/libc.log")); !ran || rc != 0 {
			result.refusal = .Tcc_Libc_Rebuild_Nonzero
			result.detail = fmt.aprintf("tcc-mes failed compiling syscall-internal.c (exit %d)", rc, allocator = allocator)
			return result
		}
		append(&ar_cmd, sys_int_obj)
		if rc, ran := tier2_stage3_run_exec(ar_cmd[:], boot_dir, stripped_env[:], foundation.join(boot_dir, "/ar.log")); !ran || rc != 0 {
			result.refusal = .Tcc_Libc_Rebuild_Nonzero
			result.detail = fmt.aprintf("tcc-mes -ar libc.a exited %d", rc, allocator = allocator)
			return result
		}

		// Build initial libtcc1.a with tcc-mes.
		lt1_cmd := [?]string {
			tcc_mes_path, "-c", "-D", "HAVE_CONFIG_H=1", "-D", "BOOTSTRAP=1",
			"-I", base.inc_x86_dir, "-I", mes_lib_dir,
			"-o", "libtcc1.o", foundation.join(mes_lib_dir, "/libtcc1.c"),
		}
		lt1_ar := [5]string{tcc_mes_path, "-ar", "cr", "libtcc1.a", "libtcc1.o"}
		if rc, ran := tier2_stage3_run_exec(lt1_cmd[:], boot_dir, stripped_env[:], foundation.join(boot_dir, "/lt1.log")); !ran || rc != 0 {
			result.refusal = .Tcc_Libc_Rebuild_Nonzero
			result.detail = fmt.aprintf("tcc-mes failed compiling libtcc1.c (exit %d)", rc, allocator = allocator)
			return result
		}
		if rc, ran := tier2_stage3_run_exec(lt1_ar[:], boot_dir, stripped_env[:], foundation.join(boot_dir, "/lt1.log")); !ran || rc != 0 {
			result.refusal = .Tcc_Libc_Rebuild_Nonzero
			result.detail = fmt.aprintf("tcc-mes -ar libtcc1.a exited %d", rc, allocator = allocator)
			return result
		}
		if !tier2_copy_file(foundation.join(boot_dir, "/libtcc1.a"), foundation.join(tcc_lib_dir, "/libtcc1.a")) {
			result.refusal = .Workspace_Setup_Refused
			result.detail = strings.clone("cannot copy libtcc1.a into lib/tcc", allocator)
			return result
		}

		// Self-hosting progression matching upstream boot.sh:
		//   tcc-mes    -> tcc-boot0 (HAVE_LONG_LONG_STUB=1)
		//   tcc-boot0  -> tcc-boot1 (HAVE_LONG_LONG=1, HAVE_BITFIELD=1)
		//   tcc-boot1  -> tcc-boot2 (HAVE_LONG_LONG=1, HAVE_BITFIELD=1, HAVE_FLOAT_STUB=1)
		//   rebuild libtcc1.a with HAVE_FLOAT=1 using tcc-boot2
		//   tcc-boot2  -> tcc-boot3 -> tcc-boot4 -> tcc-boot5 -> tcc-boot6 (HAVE_FLOAT=1)
		d_boot0 := [1]string{"HAVE_LONG_LONG_STUB=1"}
		d_boot1 := [2]string{"HAVE_LONG_LONG=1", "HAVE_BITFIELD=1"}
		d_boot2 := [3]string{"HAVE_LONG_LONG=1", "HAVE_BITFIELD=1", "HAVE_FLOAT_STUB=1"}
		d_float := [3]string{"HAVE_LONG_LONG=1", "HAVE_BITFIELD=1", "HAVE_FLOAT=1"}

		if !tier2_stage5_tcc_compile_self(tcc_mes_path, boot_dir, base.inc_x86_dir, mes_lib_dir, "tcc-boot0", "TCC_TARGET_I386=1", d_boot0[:], foundation.join(boot_dir, "/boot0.log")) ||
			!tier2_stage5_tcc_compile_self(foundation.join(boot_dir, "/tcc-boot0"), boot_dir, base.inc_x86_dir, mes_lib_dir, "tcc-boot1", "TCC_TARGET_I386=1", d_boot1[:], foundation.join(boot_dir, "/boot1.log")) ||
			!tier2_stage5_tcc_compile_self(foundation.join(boot_dir, "/tcc-boot1"), boot_dir, base.inc_x86_dir, mes_lib_dir, "tcc-boot2", "TCC_TARGET_I386=1", d_boot2[:], foundation.join(boot_dir, "/boot2.log")) {
			result.refusal = .Tcc_Self_Host_Nonzero
			result.detail = strings.clone("TinyCC self-host progression boot0..boot2 failed", allocator)
			return result
		}

		boot2_path := foundation.join(boot_dir, "/tcc-boot2")
		lt1_flt_cmd := [?]string {
			boot2_path, "-c", "-D", "TCC_TARGET_I386=1", "-D", "HAVE_FLOAT=1",
			"-I", base.inc_x86_dir, "-I", mes_lib_dir,
			"-o", "libtcc1.o", foundation.join(mes_lib_dir, "/libtcc1.c"),
		}
		lt1_flt_ar := [5]string{boot2_path, "-ar", "cr", "libtcc1.a", "libtcc1.o"}
		if rc, ran := tier2_stage3_run_exec(lt1_flt_cmd[:], boot_dir, stripped_env[:], foundation.join(boot_dir, "/lt1_flt.log")); !ran || rc != 0 {
			result.refusal = .Tcc_Libc_Rebuild_Nonzero
			result.detail = fmt.aprintf("tcc-boot2 failed rebuilding libtcc1.c with HAVE_FLOAT=1 (exit %d)", rc, allocator = allocator)
			return result
		}
		if rc, ran := tier2_stage3_run_exec(lt1_flt_ar[:], boot_dir, stripped_env[:], foundation.join(boot_dir, "/lt1_flt.log")); !ran || rc != 0 {
			result.refusal = .Tcc_Libc_Rebuild_Nonzero
			result.detail = fmt.aprintf("tcc-boot2 -ar libtcc1.a exited %d", rc, allocator = allocator)
			return result
		}
		if !tier2_copy_file(foundation.join(boot_dir, "/libtcc1.a"), foundation.join(tcc_lib_dir, "/libtcc1.a")) {
			result.refusal = .Workspace_Setup_Refused
			result.detail = strings.clone("cannot update lib/tcc/libtcc1.a", allocator)
			return result
		}

		if !tier2_stage5_tcc_compile_self(boot2_path, boot_dir, base.inc_x86_dir, mes_lib_dir, "tcc-boot3", "TCC_TARGET_I386=1", d_float[:], foundation.join(boot_dir, "/boot3.log")) ||
			!tier2_stage5_tcc_compile_self(foundation.join(boot_dir, "/tcc-boot3"), boot_dir, base.inc_x86_dir, mes_lib_dir, "tcc-boot4", "TCC_TARGET_I386=1", d_float[:], foundation.join(boot_dir, "/boot4.log")) ||
			!tier2_stage5_tcc_compile_self(foundation.join(boot_dir, "/tcc-boot4"), boot_dir, base.inc_x86_dir, mes_lib_dir, "tcc-boot5", "TCC_TARGET_I386=1", d_float[:], foundation.join(boot_dir, "/boot5.log")) ||
			!tier2_stage5_tcc_compile_self(foundation.join(boot_dir, "/tcc-boot5"), boot_dir, base.inc_x86_dir, mes_lib_dir, "tcc-boot6", "TCC_TARGET_I386=1", d_float[:], foundation.join(boot_dir, "/boot6.log")) {
			result.refusal = .Tcc_Self_Host_Nonzero
			result.detail = strings.clone("TinyCC self-host progression boot3..boot6 failed", allocator)
			return result
		}
		result.tcc_self_host_elapsed_ms = i64(time.duration_milliseconds(time.tick_since(self_started)))

		b5_bytes, b5_err := os.read_entire_file(foundation.join(boot_dir, "/tcc-boot5"), context.temp_allocator)
		b6_bytes, b6_err := os.read_entire_file(foundation.join(boot_dir, "/tcc-boot6"), context.temp_allocator)
		if b5_err != nil || b6_err != nil || len(b5_bytes) != TIER2_TCC_BOOT_BYTES || !slice.equal(b5_bytes, b6_bytes) {
			result.refusal = .Tcc_Self_Host_Mismatch
			result.detail = fmt.aprintf("tcc-boot5 (%dB) and tcc-boot6 (%dB) did not reach fixed point (expected %dB)", len(b5_bytes), len(b6_bytes), TIER2_TCC_BOOT_BYTES, allocator = allocator)
			return result
		}
		boot_sha := tier2_sha256_hex(b5_bytes, context.temp_allocator)
		result.tcc_boot_bytes = len(b5_bytes)
		result.tcc_boot_sha256 = strings.clone(boot_sha, allocator)
		result.tcc_boot5_hash = blake3.hash(b5_bytes)
		result.tcc_boot6_hash = blake3.hash(b6_bytes)
		if boot_sha != TIER2_TCC_BOOT_SHA256 {
			result.refusal = .Tcc_Self_Host_Mismatch
			result.detail = fmt.aprintf("tcc-boot5 sha256 mismatch: got %s expected %s", boot_sha, TIER2_TCC_BOOT_SHA256, allocator = allocator)
			return result
		}

		// Step 6: Compile the C99 probe twice in independent directories with
		// tcc-boot5, prove byte-for-byte ELF equality, and execute it.
		probe_started := time.tick_now()
		boot5_path := foundation.join(boot_dir, "/tcc-boot5")
		probe_run1 := foundation.join(work, "/probe_run1")
		probe_run2 := foundation.join(work, "/probe_run2")
		if !foundation.make_folder(probe_run1) || !foundation.make_folder(probe_run2) {
			result.refusal = .Workspace_Setup_Refused
			result.detail = strings.clone("cannot create C99 probe run directories", allocator)
			return result
		}
		p_src1 := foundation.join(probe_run1, "/probe.c")
		p_src2 := foundation.join(probe_run2, "/probe.c")
		p_bin1 := foundation.join(probe_run1, "/probe")
		p_bin2 := foundation.join(probe_run2, "/probe")
		if os.write_entire_file(p_src1, transmute([]u8)string(TIER2_STAGE5_PROBE_C_SOURCE)) != nil ||
			os.write_entire_file(p_src2, transmute([]u8)string(TIER2_STAGE5_PROBE_C_SOURCE)) != nil {
			result.refusal = .Tcc_Probe_Compile_Nonzero
			result.detail = strings.clone("cannot write C99 probe sources", allocator)
			return result
		}
		p_cmd1 := [?]string{boot5_path, "-static", "-B", boot_dir, "-I", base.inc_x86_dir, "-L", boot_dir, "-o", p_bin1, p_src1}
		p_cmd2 := [?]string{boot5_path, "-static", "-B", boot_dir, "-I", base.inc_x86_dir, "-L", boot_dir, "-o", p_bin2, p_src2}
		if rc1, ok1 := tier2_stage3_run_exec(p_cmd1[:], boot_dir, stripped_env[:], foundation.join(probe_run1, "/cc.log")); !ok1 || rc1 != 0 {
			result.refusal = .Tcc_Probe_Compile_Nonzero
			result.detail = fmt.aprintf("tcc-boot5 probe run 1 exited %d", rc1, allocator = allocator)
			return result
		}
		if rc2, ok2 := tier2_stage3_run_exec(p_cmd2[:], boot_dir, stripped_env[:], foundation.join(probe_run2, "/cc.log")); !ok2 || rc2 != 0 {
			result.refusal = .Tcc_Probe_Compile_Nonzero
			result.detail = fmt.aprintf("tcc-boot5 probe run 2 exited %d", rc2, allocator = allocator)
			return result
		}
		p1_bytes, pe1 := os.read_entire_file(p_bin1, context.temp_allocator)
		p2_bytes, pe2 := os.read_entire_file(p_bin2, context.temp_allocator)
		if pe1 != nil || pe2 != nil || len(p1_bytes) == 0 || !slice.equal(p1_bytes, p2_bytes) {
			result.refusal = .Tcc_Probe_Determinism_Mismatch
			result.detail = strings.clone("tcc-boot5 C99 probe ELF bytes differ across two runs", allocator)
			return result
		}
		result.probe_elf_bytes = len(p1_bytes)
		result.probe_elf_run1_hash = blake3.hash(p1_bytes)
		result.probe_elf_run2_hash = blake3.hash(p2_bytes)
		_ = os.chmod(p_bin1, {.Read_User, .Write_User, .Execute_User})

		probe_out := foundation.join(work, "/probe_stdout.txt")
		run_probe_cmd := [1]string{p_bin1}
		p_rc, p_ran := tier2_stage3_run_exec(run_probe_cmd[:], work, stripped_env[:], probe_out)
		p_stdout, p_so_err := os.read_entire_file(probe_out, context.temp_allocator)
		result.probe_exit_code = p_rc
		if p_so_err == nil {
			result.probe_stdout = strings.clone(string(p_stdout), allocator)
		}
		if !p_ran || p_rc != TIER2_STAGE5_PROBE_EXPECTED_EXIT || result.probe_stdout != TIER2_STAGE5_PROBE_EXPECTED_STDOUT {
			result.refusal = .Tcc_Probe_Execution_Mismatch
			result.detail = fmt.aprintf("tcc C99 probe exited %d with stdout %q", p_rc, result.probe_stdout, allocator = allocator)
			return result
		}

		// Step 7: Build cross-targeting tcc-x86_64 from tcc-boot1 and verify valid
		// ELF64 EM_X86_64 ET_REL relocatable object emission for the C99 probe.
		if !tier2_stage5_tcc_compile_self(foundation.join(boot_dir, "/tcc-boot1"), boot_dir, base.inc_x86_dir, mes_lib_dir, "tcc-x86_64", "TCC_TARGET_X86_64=1", d_boot1[:], foundation.join(boot_dir, "/x64.log")) {
			result.refusal = .Tcc_X86_64_Object_Mismatch
			result.detail = strings.clone("tcc-boot1 failed building tcc-x86_64 cross-compiler", allocator)
			return result
		}
		obj64_path := foundation.join(work, "/probe64.o")
		x64_cmd := [?]string {
			foundation.join(boot_dir, "/tcc-x86_64"), "-c",
			"-I", foundation.join(base.mes_work_dir, "/include"),
			"-o", obj64_path, p_src1,
		}
		if rc64, ok64 := tier2_stage3_run_exec(x64_cmd[:], boot_dir, stripped_env[:], foundation.join(work, "/x64_obj.log")); !ok64 || rc64 != 0 {
			result.refusal = .Tcc_X86_64_Object_Mismatch
			result.detail = fmt.aprintf("tcc-x86_64 -c exited %d", rc64, allocator = allocator)
			return result
		}
		obj64_bytes, obj64_err := os.read_entire_file(obj64_path, context.temp_allocator)
		// Check ELF64 header: magic 0x7F 'E' 'L' 'F', ELFCLASS64 (2), ELFDATA2LSB (1),
		// e_type == ET_REL (1), e_machine == EM_X86_64 (0x3E).
		if obj64_err != nil ||
			len(obj64_bytes) < 64 ||
			obj64_bytes[0] != 0x7F || obj64_bytes[1] != 'E' || obj64_bytes[2] != 'L' || obj64_bytes[3] != 'F' ||
			obj64_bytes[4] != 2 || obj64_bytes[5] != 1 ||
			obj64_bytes[16] != 1 || obj64_bytes[17] != 0 ||
			obj64_bytes[18] != 0x3E || obj64_bytes[19] != 0 {
			result.refusal = .Tcc_X86_64_Object_Mismatch
			result.detail = strings.clone("tcc-x86_64 output is not a valid ELF64 EM_X86_64 ET_REL object", allocator)
			return result
		}
		result.x86_64_obj_bytes = len(obj64_bytes)
		result.x86_64_obj_hash = blake3.hash(obj64_bytes)
		result.probe_elapsed_ms = i64(time.duration_milliseconds(time.tick_since(probe_started)))

		result.elapsed_milliseconds = i64(time.duration_milliseconds(time.tick_since(started)))
		return result
	}
}

// Package a validated plans_recipes.Recipe_Spec and guest_builder.Guest_Build_Spec
// for Tier 2 Stage 5 (TinyCC 0.9.26-1147-gee75a10c from pinned unpatched upstream
// sources), cryptographically linked to Stage 3 m2_planet, Stage 4 mes,
// mes_source, nyacc_source, and tcc_source, with read-only inputs, zero network,
// and frozen epoch 0.
tier2_stage5_guest_recipe_make :: proc(
	kernel: []u8,
	archive: []u8,
	stage3_m2_planet_output_tree: blake3.Hash,
	stage4_mes_output_tree: blake3.Hash,
	mes_source_tree: blake3.Hash,
	nyacc_source_tree: blake3.Hash,
	tcc_source_tree: blake3.Hash,
	allocator := context.temp_allocator,
) -> (result: Tier2_Stage5_Guest_Recipe, ok: bool) {
	if len(kernel) == 0 ||
		len(archive) == 0 ||
		bootstrap_hash_is_zero(stage3_m2_planet_output_tree) ||
		bootstrap_hash_is_zero(stage4_mes_output_tree) ||
		bootstrap_hash_is_zero(mes_source_tree) ||
		bootstrap_hash_is_zero(nyacc_source_tree) ||
		bootstrap_hash_is_zero(tcc_source_tree) {
		return {}, false
	}

	kernel_hash := blake3.hash(kernel)
	guest: gb.Guest_Build_Spec
	guest.kernel_hash = kernel_hash
	guest.root_image_hash = kernel_hash
	guest.frozen_epoch_seconds = TIER2_FROZEN_EPOCH
	guest.memory_pages = TIER2_STAGE5_MEMORY_PAGES
	guest.output_size_bound = TIER2_STAGE5_OUTPUT_BYTES
	guest.max_guest_exits = TIER2_STAGE5_EXITS_MOST
	guest.allow_network = false
	guest.allow_real_clock = false
	guest.allow_writable_inputs = false
	if gb.build_spec_set_command(&guest, TIER2_STAGE5_TCC_COMMAND) != .None {
		return {}, false
	}
	if gb.build_spec_set_initial_archive(&guest, archive) != .None {
		return {}, false
	}
	if gb.validate_build_spec(&guest) != .None {
		return {}, false
	}

	in_m2, r0 := pr.recipe_input_make("m2_planet", .Tree, stage3_m2_planet_output_tree)
	in_mes_bin, r1 := pr.recipe_input_make("mes", .Tree, stage4_mes_output_tree)
	in_mes_src, r2 := pr.recipe_input_make("mes_source", .Tree, mes_source_tree)
	in_nyacc, r3 := pr.recipe_input_make("nyacc_source", .Tree, nyacc_source_tree)
	in_tcc, r4 := pr.recipe_input_make("tcc_source", .Tree, tcc_source_tree)
	if r0 != .None || r1 != .None || r2 != .None || r3 != .None || r4 != .None {
		return {}, false
	}

	spec: pr.Recipe_Spec
	spec.builder_hash = pr.guest_builder_hash()
	spec.output_kind = .Tree
	spec.source_date_unix = TIER2_FROZEN_EPOCH
	spec.output_block_limit = TIER2_STAGE5_OUTPUT_BYTES / gb.GUEST_PAGE_BYTES
	spec.input_count = 5
	spec.inputs[0] = in_m2
	spec.inputs[1] = in_mes_bin
	spec.inputs[2] = in_mes_src
	spec.inputs[3] = in_nyacc
	spec.inputs[4] = in_tcc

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
	result.upstream_m2_planet_hash = stage3_m2_planet_output_tree
	result.upstream_mes_hash = stage4_mes_output_tree
	result.mes_source_hash = mes_source_tree
	result.nyacc_source_hash = nyacc_source_tree
	result.tcc_source_hash = tcc_source_tree
	return result, true
}
