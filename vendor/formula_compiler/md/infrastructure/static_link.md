# Static inputs for a Linux executable

**Proposal.** Start when a program needs a specific archive that we can test.
The first useful result is a Formula executable that calls a self-contained
routine distributed as machine code. A program with Formula sources alone
must still build from the seed with no object files or tools from the host.

## What the author chooses

Reuse a file-local foreign alias and the existing C calling convention:

```formula
codec :: #foreign "./native/libcodec.a"
#foreign codec {
    codec_version :: proc "c" () -> u32 ---
}
```

An explicit relative path ending in `.o` or `.a` selects a static provider.
Resolve it from the declaring file, before debug paths disappear. Keep the
path and source location for diagnostics. A reachable declaration requires
its named provider to define its link name. Never substitute a system export.
Only reachable aliases contribute inputs. A repeated path names one input.
Include the input contents in the build cache key, including archive members
that a later edit can make eligible. Keep host paths out of output bytes.

Start with Linux amd64 executable builds and the equivalent workspace writer.
Reject mixed static and system imports at first. Keep today's output path for
programs without static inputs. Emitting a relocatable object leaves references
undefined as today. A static input does not run inside the compiler at `#run`.

## Where the work belongs

The driver reads files. The library takes byte slices, an allocator and the
Formula image. Build programs use the same path. Do not write a temporary
Formula object and parse it back. Its C entry adapter is for a different
startup contract. Do not call an external linker.

- Extend the ELF reader in `std:binary/elf` for little-endian x86-64
  `ET_REL`, symbol tables and explicit-addend relocations. Validate spans,
  links, alignment and integer arithmetic before accessing the bytes.
- Put the archive container in `std:archive/ar`. Read ordinary GNU archives,
  including long names and even-byte padding. Skip the optional symbol index.
  Build an index from member definitions once. Reject thin archives: their
  external paths break the closed set of inputs.
- Keep resolution and placement in the ELF library until another format needs
  them. Reuse the name table in `std:binary/image`. Return errors with the
  input, archive member, section, offset and symbol when available.

## Selection before placement

Include direct objects in full. Seed unresolved names from reachable static
calls and relocations in included sections. A local symbol belongs to its
object. A strong global definition belongs to the link. Match a root against
its named provider. For dependencies, use included definitions first, then
search the active archives in stable source order and members in file order.
Extract a member once and enqueue its dependencies. Stop when the queue is
empty. Cycles need no special flags. Reject two included strong definitions.
An unused archive member cannot introduce an undefined reference or an
unsupported relocation. Report a missing definition with its reference chain.

Preserve all Formula image offsets. After the image, place up to three
page-separated load segments for external code, constants and writable data.
Place zero-filled storage last in writable memory, outside the file bytes.
Honor section alignment and ELF file/address congruence. Never map writable
code. Settle the program headers and virtual addresses before patching.
Bind each existing foreign stub with a direct relative jump. Keep Formula's
entry, context and process startup. This avoids moving already resolved
internal references or converting the image into another intermediate format.

Start with `R_X86_64_PC32` and `PLT32` for locally bound targets (S + A − P),
and `R_X86_64_64` for fixed addresses (S + A). Check the destination width,
section bounds and displacement range. Reject unsupported allocated sections
and relocations explicitly. Ignore debug sections that do not enter memory.
Do not silently discard initialization or unwind requirements.

## Delivery gates

1. Link one object. Call a routine that reads a constant and updates zero-filled
   storage. Check its result, segment permissions and alignment. Reject a wrong
   machine, a missing symbol, a truncated table and an out-of-range relocation.
2. Link one archive. Put a dependency before its caller. Add a cycle and a
   third unused member with an unresolved import. Verify the result and prove
   the unused member is absent. Test duplicate definitions and cache invalidation.
3. Use the actual consumer as the compatibility test. Compare outputs at one
   and sixteen threads. Check identical bytes for programs without static
   inputs against the previous compiler. Generate fixtures with Formula's
   writers and project tool. No C compiler or external linker in the suite.

Take on GOT relocations, weak symbols, COMDAT, external TLS, constructors,
unwinding, libc startup, mixed dynamic imports or COFF only against a named
consumer. A general replacement for a system linker is a separate project.
