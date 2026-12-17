# UTF-16: one system for the text of Windows

Status: **Decided by the owner on 2026-12-10. Implemented on 2026-12-10.** `std:text/utf16` (`library/text/utf16/utf16.fm`), its tests (`tests/stdlib_utf16.fm`, and `tests/stdlib_os_windows_names.fm` on Windows), each user that the list below names, and the host adapter of the compiler (`src/checker/host_fs.fm`, `win_utf8_to_utf16` and `win_utf16_to_utf8`), which decodes with `Keep` as `std:os` does.

## Purpose

Windows, the names of a 7z archive, the resources of a PE file and the `\u` escapes of JSON hold UTF-16. Formula text is UTF-8. One module converts between the two, with one rule for invalid input, so a name that Windows gives opens again, and a caller never gets a text cut short with no error.

## Before

The library converted UTF-16 by hand in eight places, each with its own rules:

| Place | Encode (UTF-8 to UTF-16) | Decode (UTF-16 to UTF-8) | A buffer too small |
|---|---|---|---|
| `std:os` (`args_windows.fm`, `file_windows.fm`, `process_windows.fm`) | invalid bytes as U+FFFD; a path with a NUL refused | an unpaired surrogate as U+FFFD | stack of 512 units, then the temporary allocator |
| `std:os/watch` | invalid bytes skipped | a lone high surrogate as U+FFFD, a lone low one as U+FFFD through `utf8.encode_rune` | none |
| `std:threads` | `MultiByteToWideChar` | none | a name of more than 127 units was not set |
| `std:archive/sevenz` | its own UTF-8 reader, which took overlong forms (`C0 AF` became `/`) | an unpaired surrogate as its three bytes, by accident | none |
| `std:binary/pe` (`writer_utf16`) | `utf8.decode_rune` | none | a measure pass |
| `std:encoding/json` | none | the pair of two `\u` escapes, twice | none |
| `std:sys/windows` (`L`, `utf8_to_wstring`), `std:net/http`, `std:sys/dynlib` | `unicode.utf16_encode_string` with its `ok` ignored | `unicode.utf16_decode_to_utf8` | the text was cut with no error |

`std:text/unicode` had `utf16_*` procedures with no length query, no NUL-terminated form, no allocator form and no scratch.

## Decisions

### One module, the twin of `std:text/utf8`

- **`std:text/utf16`** (`library/text/utf16/`): pure Formula, no OS import, `"contextless"` where it allocates nothing. It runs in `#run`, on Linux, on Windows and in a module of modus.
- **The term is `utf16`, and a value of 16 bits is a unit.** No name says `wide`; `wstring` stays the type of `std:sys/windows`.
- **Encode, UTF-8 to UTF-16**: `encode_count` (the units of a text), `encode` (into a buffer of the caller, no NUL), `encode_terminated` (into a buffer of the caller, with a NUL), `encode_alloc` (with an allocator, with a NUL).
- **Decode, UTF-16 to UTF-8**: `decode_count` (the bytes of the units), `decode` (into a buffer of the caller), `decode_alloc` (with an allocator), `decode_terminated` (from a NUL-terminated pointer, with an allocator), `terminated_length`.
- **One code point**: `encode_next` (the units of the first code point of a text and its width in bytes), `encode_rune`, `decode_rune`, and the surrogate tests `is_high_surrogate`, `is_low_surrogate` and `join_pair` for JSON.
- **A buffer that is too small is never filled in part.** The call returns false and the count that it needs, and writes nothing. A count of a terminated form includes its NUL, so the caller allocates that count and calls again. The slice of `encode_alloc` and of the scratch ends with the NUL, so `memory.free` gives back the size that was allocated.
- **A destination of at least one unit for each byte of the text needs no count.** Each byte of UTF-8 gives at most one unit (four bytes give a pair), so `encode` counts first only when the destination is shorter than the text. A text that fits the stack of the scratch is encoded in one pass.

### Invalid input: one rule in one place

- **Encode reads WTF-8, a superset of UTF-8.** A byte that `std:text/utf8` refuses becomes U+FFFD, as `utf8.decode_rune` consumes it. The three bytes of a surrogate (`ED A0..BF 80..BF`) become that one unit: `ED A0 80` is `0xD800`. `encode_next` is the only place of this rule.
- **Decode joins each pair, and the caller chooses what an unpaired surrogate becomes** (`Unpaired`): `Replace` gives U+FFFD, `Keep` gives WTF-8, the three bytes of its value. Both give three bytes, so `decode_count` does not depend on the choice. `decode_rune` is the only place of this rule.
- **The choice has no default.** A name decoded with `Replace` loses its unit and opens another file; a text decoded with `Keep` for a protocol is not valid UTF-8. Neither is right for every text, so each call of `decode_rune`, `decode`, `decode_alloc` and `decode_terminated` names its choice.
- **`std:os` decodes every text that it gets from Windows with `Keep`**: the names of a listing, the arguments, the environment, the current folder, the path of the executable, the target of a link, the names of `std:os/watch`. The encoder reads the WTF-8 back to the same units, so each name that Windows gives opens again. A valid name gives the same UTF-8 as before.
- **A name is decoded with `Keep` wherever it comes from.** The names of a 7z archive are file names, often from Windows: with `Replace`, an entry with a lone surrogate extracts on Windows under another name. `std:archive/sevenz` decodes its names with `Keep`, as its code did by accident before the module, and the compiler's host adapter (`src/checker/host_fs.fm`) does the same with the paths that Windows gives it.
- **`Replace` is for a text that is not a name and must be valid UTF-8**: the text of a protocol (JSON, HTTP and XML require valid UTF-8; the JSON parser of the library refuses anything else) or of a display (one U+FFFD for the bad unit, where the three bytes of WTF-8 show as three). Such a text never goes back to Windows, so the lost unit costs nothing. On 2026-12-10 **no user of the library decodes with `Replace`**: every UTF-16 that it decodes is a name. `Replace` stays because it is the only form whose result is always valid UTF-8, and its cost is one branch of `decode_rune`. The first users that the library will have: a reader of UTF-16 text (a file, the strings of a file format), the input of the Windows console in `std:term`, the text of the clipboard. The start module of a Windows program writes its refusal message, a display, through `WideCharToMultiByte`, which replaces too; it imports no module, to stay small.
- **A name written to JSON keeps its units.** The writer of `std:encoding/json` (`quote`, `quote_into`, the streaming `Writer`) writes each surrogate of WTF-8 as its `\u` escape (`ED A0 80` is `\ud800`), where it wrote three U+FFFD, one for each byte; another byte that is not UTF-8 stays U+FFFD. Two lone surrogates that a join put side by side give `\ud800\udc00`, which a reader reads as their pair: the units are those of the join. The writer of `std:trace/chrome`, `formula --format json` (`src/sinks/json.fm`) and `formula docs` (`src/commands/docs.fm`) had escapers of their own that copied each byte from 0x80 up, so a WTF-8 name gave text that is not UTF-8; they call `json.quote_into` now, one escaper for the library and the compiler.
- **The JSON reader stays strict by default and reads a name back with `Parse_Options.keep_unpaired_surrogates`.** RFC 8259 leaves an unpaired `\u` escape to the reader and I-JSON forbids it, so the default reader refuses it with `Invalid_Surrogate`. A program that reads back the names that it wrote sets the option: an unpaired escape then decodes to its WTF-8, which encodes back to the same unit. `unescape_string` and `unescape_string_into` take the same flag. Without the option, the round trip name → JSON → name stops at the reader, as it must for a text that is not a name.
- **JSON keeps its error `Invalid_Surrogate`** for a `\u` escape that is not part of a pair: that is a rule of JSON text (RFC 8259, section 8.2; I-JSON), not a decode of UTF-16, and the scanner refuses such a string before any decode.
- **A NUL is a character for the module.** `std:os` refuses a path or a name that holds a NUL before it encodes it (`Invalid_Argument`), as before: Windows would read the text cut at the NUL.

### Two WTF-8 strings that a join puts side by side

WTF-8 forbids a high surrogate followed by a low one: the two must be the four bytes of their pair. A join of two WTF-8 strings can make that sequence: a name that ends with `ED A0 80` (`0xD800`) and a name that starts with `ED B0 80` (`0xDC00`).

- **Where the library joins.** `std:path.join` and the private `join_child_path_alloc` of `std:os` put a separator between two non-empty parts; the separator is ASCII, so a lone high surrogate never meets a lone low one there. `std:strings` (`concatenate`, the builder) joins bytes and knows nothing of WTF-8.
- **What happens.** The encoder reads `ED A0 80 ED B0 80` as `0xD800 0xDC00`: the units of the join are the join of the units, which is what Windows sees. A listing of that name decodes the pair to `F0 90 80 80`. The file opens, and a comparison of the bytes of the joined string with the listed name fails.
- **The library does not normalize at a join.** A program that compares names from a listing with names that it joined compares their units, or decodes its joined name again.

### The scratch

- **`Scratch` holds `SCRATCH_UNITS` units on the stack of the caller and takes memory of an allocator for a longer text.** `scratch_encode` gives the units with their NUL for a call of Windows; `scratch_release` gives the memory back. It is the general form of the private `path_utf16_acquire` of `std:os`.
- **`SCRATCH_UNITS` is 260, the `MAX_PATH` of Windows.** Measure of 2026-12-10: the 1,621 files of the repository under the root of the CI checkout (`D:\a\formula\formula\`, 21 units) have a median of 50 units, 79 at the 99th percentile, and 104 at most. A root of a user (`C:\Users\<name>\Projects\formula\`, about 33 units) adds 12. The temporary folder of Windows (`C:\Users\<name>\AppData\Local\Temp\`, about 35) holds the files of the tests. Thread names are at most 64 bytes, a host of `std:net/http` 255. 260 units hold all of them with room, in 520 bytes; the 512 units of before held no measured text more.
- `std:os` passes `context.temp_allocator`, or its heap allocator where the context has no temporary allocator, as before.

### The constant form

- **`literal` gives a fixed text and its NUL as a constant `[N]u16`, computed at compile time, with the form of Zig (`utf8ToUtf16LeStringLiteral`):**
  ```formula
  KERNEL32 :: #run utf16.literal("kernel32.dll") // [13]u16
  ```
  A literal costs nothing at run time. `literal :: proc($text: string) -> [#run encode_count(text) + 1]u16`: a string value parameter ([string_value_parameters.md](string_value_parameters.md)), whose return type a `#run` sizes from the text. One text is one instance, whatever its spelling (`"Hello " + "Box"` and `"Hello Box"`).
- **Before the string value parameters** (2026-12-10, round 1 of this work), the form had two arguments, `#run utf16.literal(#run utf16.encode_count(TEXT) + 1, TEXT)`, through `$count: int`: `#run` gave a constant fixed array, but a text could not size it.

### Speed

- **ASCII goes 8 bytes at a time** with 64-bit words (SWAR), in both directions, as `std:text/utf8` has: encode widens 8 bytes to 8 units with shifts and masks; decode checks 8 units against `0xFF80` and narrows them to 8 bytes.
- **`encode_next` reads the two- and three-byte forms that are valid whatever their continuation bytes hold** (C2..DF, E1..EC, EE, EF) with no call; the other forms go through `utf8.decode_rune`, so the rule of UTF-8 stays in `std:text/utf8`.
- Refused: **a vector widening with `simd_shuffle`**. The IR lowers a shuffle lane by lane (`lower_vector.fm`), 16 lane moves for one vector, more work than the two words of SWAR.

## Refused forms

- **An intrinsic of the compiler for a constant UTF-16 text** (`intrinsics.constant_utf16_cstring` of Odin). The library computes it with `#run`.
- **`MultiByteToWideChar` and `WideCharToMultiByte`.** They need Windows: they cannot run in `#run`, on Linux or in modus, and the tests of the rule cannot run on the Linux CI.
- **Replacement for the names of `std:os`.** U+FFFD loses a name that Windows allows: the listing gives a name that no call opens, and two names can decode to the same text.
- **A strict error for the names of `std:os`.** It refuses a name that Windows allows: one such file stops a listing or a `remove_all` of its folder.
- **A normalization at each join** (WTF-8 "concatenation"). The library joins paths with a separator, which never pairs two surrogates, and a normalization in `std:strings` costs each join of every program for names that only Windows gives.
- **A third mode `Error`.** No user needs it: JSON refuses lone surrogates in its scanner, before any decode.
- **A JSON reader that keeps unpaired escapes by default.** It accepts text that I-JSON refuses, and gives text that is not UTF-8 to a program that did not ask for it.
- **U+FFFD for a WTF-8 surrogate in the JSON writer** (before this decision). The name is lost: the file that a program lists, writes to JSON and reads back does not open.
- **A default for `Unpaired`.** `Replace` as the default gave the next user of a name the wrong form in silence; see "The choice has no default".
- **No `Replace`** (decode always to WTF-8). Simpler, but then nothing in the library gives valid UTF-8 from UTF-16, which a protocol needs.
- **An alias for the `utf16_*` procedures of `std:text/unicode`.** Before 1.0, nothing is kept for compatibility.

## Measures

Use `formulatool bench-utf` to compare UTF-8 validation, prefix length and both conversion directions. Use preallocated buffers and count source bytes, including two bytes per UTF-16 code unit. Separate ASCII, French, Japanese, emoji and malformed input. Check outputs before timing. A validation rate for malformed input counts only the bytes up to the error.

Build one sample with the scalar `encode_next` operation before timing. Repeat it in the source buffer.
The benchmark needs no terminating NUL. Avoid a computed array length that requires project execution to inspect the tool.

Measured on 2026-12-10 with `perf stat -e instructions:u` (`nix develop .#bench`), release builds.

- **A path of 149 ASCII bytes**, 2,000,000 times: `encode_terminated` takes 904 instructions for each call, the loop of `std:os` before it 8,511 (9.4 times as many); `decode` takes 988, a decode of one unit at a time with `utf8.encode_rune` 7,912 (8.0 times as many).
- **A path of 97 bytes of Japanese** (37 code points), which never takes the eight-byte path: `encode_terminated` takes 3,480 instructions, the loop of before 3,240 (+7 %, about 7 instructions for each code point, the cost of the WTF-8 test and of the result of `encode_next`); `decode` takes 2,015, before 2,959.
- **The compiler**, `--threads 1`, `src/driver`, the mean of three runs, before and after: a debug build with `--cache never` 4,802.72 M and 4,802.55 M instructions (-0.004 %); a release build 22,113.21 M and 22,108.62 M (-0.021 %); `check` 1,756.54 M and 1,754.80 M (-0.099 %). The library has fewer procedures to check: the copies and the `utf16_*` of `std:text/unicode` are gone.
- **The Linux output of `src/driver`** differs only in the procedures that call the module (`scanner_scan_string` and `unescape_string_into` of `std:encoding/json`, `writer_utf16` of `std:binary/pe`) and in five procedures of the module (`encode_next`, `encode_rune`, `is_high_surrogate`, `is_low_surrogate`, `join_pair`). Four anonymous procedures change their number, with the same size, as the declarations before them changed.
- **Under Wine 11**, `tests/stdlib_os_windows_names.fm` lists, reads, opens and removes a file whose name holds a pair, and the watcher names it. Wine refuses a name with a lone surrogate (`CreateFileW` gives `ERROR_FILE_NOT_FOUND`), so the two tests of lone surrogates pass at once under Wine and run on the Windows job of the CI.
