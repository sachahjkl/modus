# Format headers

Every binary format of modus that crosses time or machines starts with the same 12 bytes: a magic of 8 bytes that no other format has, then a version as a u32. One table in `modus:contract/format_header` names the magic and the version of each format, and each format reads its header at one border that refuses another magic, another version and a header that its bytes do not hold.

## The purpose

A reader of bytes from a disk, a file, an object of a store or another machine must know two facts before it reads one more byte: which format the bytes claim to be, and which version of that format. Before this design, the formats said these facts in seven ways: a version digit inside the magic (`MODLEXN1`, `STORAGE7`), a magic of 4 or 6 bytes, a u64 magic whose bytes read backwards (`SIHSUDOM`), a magic with no version, a version with no magic, versions of 1, 2 and 4 bytes, and readers that took two versions. A reader could not say what it found, and two formats could share a magic with no check.

## The constraints

- The kernel, the boot program and the tool read headers: the border is a contract package, freestanding, with no allocator.
- A refusal names both values, the found one and the one of this build, as [`docs/WRITING.md`](../../../docs/WRITING.md), "1. An error sentence" asks: "The module file is not read: its version is 3, and this system reads version 9 only".
- Before 1.0 nothing is kept for compatibility: a new version refuses the old one, and no reader migrates.

## The chosen form

- **The bytes.** Offset 0: the magic, 8 bytes. Offset 8: the version, a u32 in little-endian order, 1 or more. The part of the format starts at offset 12. A record whose first field is `format_header.Header` has the alignment 4, so a field of 8 bytes after it starts at offset 16. A format that read a u64 magic then a u32 version keeps its bytes.
- **The table.** `identity`, an exhaustive switch over `Format` (exposed as a table via `identities()`), gives the magic, the version and a name for a sentence with zero read-only address relocations. The enum value never crosses a border: the magic does. A new format adds one member and one case.
- **The border.** `header_read` copies the 12 bytes once, then `header_check` compares the magic, then the version. The result `Header_Reading` holds the refusal (`Truncated`, `Other_Magic`, `Other_Version`) with the found magic and version, and `refusal_text` writes its sentence. A format calls its border once, where its bytes enter, and passes the checked record after it.
- **The writer.** `header_write` and `header_of` give the header of the table, so a writer cannot write a magic or a version that its reader does not take.
- **A new version.** A change of the bytes of a format gives its row the next version. The old bytes then meet `Other_Version`, and the reader says so. A format that changes its magic too, as the conversion to this rule did for most formats, also takes the next version, so a reader of an old build that sees the new bytes refuses them by the version as well.
- **The records of a store.** A typed object keeps the description hash of each record type inside its container ([data_evolution.md](../features/data_evolution.md), "What a stored record carries"): the header says which container format, the hash says which record type.
- **The check.** `modustool check static` refuses two rows with one magic, a row whose magic is not 8 bytes or whose version is 0, a constant whose name holds `MAGIC` outside this package, unless the check names it as a foreign format, and a literal equal to a magic of the table outside this package: a string, a u64 in hexadecimal, or a run of characters. A reader that compares a magic of its own skips the border; the license page of the site did so with the old layout of the boot image. The host tests of the package try each format with no byte, 1 byte, 8 bytes, 11 bytes, each byte of the magic changed, version 0, the version one before and one after, and the largest u32. `Header_Case` and `header_case_write` give each of these cases to the test of each format, which drives them through the decoder of the format, not through `header_read`: a reader in the kernel or in a module that checks a header inline gets a border procedure of its contract (`boot_info_check`, `browser_resize_header_check`), so that its test reaches it.

## What carries no header

- **A structure that lives only in memory between the modules of one boot image.** Its contract and the hash of each module that compiles it in check it: two modules of one image cannot disagree on its layout, and a version in it can never differ. A shared structure between a host tool and the machine or a child process of the same build follows the same rule. A word that marked such a structure as ready is now a state word, an enum read at its border; a word that only filled the place of a magic is a reserved word that must be 0.

| Structure | Owner | Before | Now |
|---|---|---|---|
| the connection page | `modus:contract/supervision` | u64 `MSCONNPG`, u32 version 1 | zero words; the state `None` refuses a page that the root service did not write |
| the palette table | `modus:contract/palette_table` | u32 `PALT`, version 11 | the state word `Table_State` and a zero word; 11 stays the version of the palette protocol that the role contract names |
| the body region of a record output | `modus:contract/output` | u32 `BODY`, u32 version 1 | zero words; the generation 0 refuses a region that its writer did not make |
| the mailbox of the operation sequence | `modus:contract/operation_sequence` | u64 `OPERMAIL` as the ready mark, u64 format 3 | the state word `Mailbox_State` and a zero word |
| the mailbox of a fuzz child | `tools/modustool/fuzz` | u64 `ZMAILBOX` | the setup word `Fuzz_Mailbox_Setup` |
| the machine parts page | `modus:contract/start_list` | u64 `MACHPART`, version 1 | the state word `Parts_Page_State` |
| the page of the plan values of an owner | `modus:contract/plan_values` | u64 `OWNVAL02` | the state word `Owner_Page_State` |
| the wire of the objects by hash | `modus:contract/storage_object` | 6 bytes `STOBJ1`, u16 version 1 | 8 zero bytes |
| the bundle and the output of the declaration evaluator | `modus:contract/declaration_eval` | u32 `LEDB` and `LEDO`, u32 versions | 8 zero bytes |
| the snapshot of a language analysis | `modus:contract/language_analysis` | `MODLAEF1`, u32 version 1 | zero words |
| the Venus reply frame | `modus:contract/venus_vulkan` | u32 `VNRP` | a zero word |
| the snapshot of work accounting | `modus:contract/work_budget` | u64 version 1 | unchanged: the version of a call record, which a kernel record keeps |
| the draw table | `modus:contract/draw_record` | version 20 | unchanged: the version of the drawing protocol, which names the exports of the drawing service |

- **A part of a format that a headed container reaches.** The blocks of the data disk (a store table page, a count page, a release list, a count directory, a tree node, an object node, the scratch and tally pages of a repair) are reached from the root block, whose header gives the version of the whole disk. Each block keeps a word of its kind, the enum `store.Block_Kind`, which tells damage from a block of another kind; it is not a magic.
- **A format that another body defines.** ELF, the WebAssembly module, SPIR-V, the Linux boot header, the PE header, virtio MMIO, NBD, DHCP, Xcursor, the TPM attestation structure, the Venus commands, QUIC and TLS keep the header of their standard. The check names each of their constants.
- **A text format.** The SDK description and the JSON of the tool are text: a version line, not a header.
- **A counter named version.** The sequence word of a table that the root service writes (`system.Grant_Table`, the client table of `remote`), the version of a role contract and the version of a kernel record are not format headers.

## The inventory

73 formats cross time or machines and carry the header:

| Format | Owner | Today | Crosses time or machines | New form |
|---|---|---|---|---|
| `Boot_Information` | `modus:contract/boot_info` | u64 `BOOTINFO`, no version | yes: boot program to kernel, two files | `BOOTINFO` v2 |
| `Boot_Image` | `modus:contract/boot_info` | u64 `BOTIMAGE`, no version | yes: a file of the boot volume | `BOTIMAGE` v2 |
| `Boot_Load_Options` | `modus:contract/boot_info` | tag `MODUSOPT`, u32 version 1 | yes: a firmware variable | `MODUSOPT` v1, same bytes |
| `Browser_Resize` | `modus:contract/boot_info` | u64 `MODVRES1`, no version | yes: the page host to the kernel | `MODVRESZ` v2 |
| `System_Description` | `modus:contract/system_description` | u64 `SYSDESCR`, u32 version 2 | yes: a signed file | `SYSDESCR` v2 |
| `Module_File` | `modus:contract/module` | u64 `MODULE\0\0`, u32 version 9 | yes: a file and an object | `MODULE\0\0` v9, same bytes |
| `Debug_Object` | `modus:contract/debug_object` | u64 `DEBUGOBJ`, u32 version 2 | yes | `DEBUGOBJ` v2, same bytes |
| `Font_Outlines` | `modus:contract/font_outlines` | u64 `OUTLINES`, u32 version 1 | yes: a resource | `OUTLINES` v1, same bytes |
| `Manual_Pages` | `modus:contract/manual_pages` | u64 `MANPAGES`, u32 version 1 | yes: a resource | `MANPAGES` v1, same bytes |
| `Pointer_Pictures` | `modus:contract/pointer_pictures` | u64 `POINTERS`, u32 version 2 | yes: a resource and a store object | `POINTERS` v2, same bytes |
| `Replacement_List` | `modus:contract/replacement_list` | u64 `REPLLIST`, u32 version 1 | yes: a store object | `REPLLIST` v1, same bytes |
| `Start_List` | `modus:contract/start_list` | u64 `STARTLST`, u32 version 6 | yes: a resource | `STARTLST` v6, same bytes |
| `Image_Tree` | `modus:contract/image_tree` | `IMGTREE1`, u32 version 1 | yes | `IMGTREEF` v2 |
| `Modus_Source` | `modus:contract/modus_source` | — | yes: a resource | `MODUSSRC` v1 |
| `Plan_Value_Set` | `modus:contract/plan_values` | u64 `PLANVAL1`, no version | yes: a resource | `PLANVALS` v2 |
| `Language_Pack_Manifest` | `modus:contract/interface_language_pack` | `MODLPK01`, u32 version 1 | yes: an object | `MODLPKMF` v2 |
| `Script_Font_Manifest` | `modus:contract/interface_language_pack` | `MODSFP01`, no separate version | yes: an object | `MODSFPMF` v2 |
| `Message_Table` | `modus:contract/interface_language_pack` | `MODMF201`, u32 version 1 | yes: an object | `MODMSGTB` v2 |
| `Interface_Language_Pack` | `modus:contract/interface_messages` | `MODLANG1`, u32 version 1 | yes: an object | `MODLANGP` v2 |
| `Store_Root` | `modus:contract/store` | u64 `STORAGE7`: the digit is the version | yes: the data disk | `MODSTORE` v8 |
| `Content_Tree` | `modus:contract/tree_hash` | `MODTREE2`: the digit is the version | yes: an object | `MODTREEC` v3 |
| `Trust_Store` | `modus:trust_store` | new | yes: an object | `MODROOTS` v1 |
| `Typed_Object` | `modus:contract/data_evolution` | `MODTYPE1`, u32 version 1 | yes: an object | `MODTYPED` v2 |
| `Binary_Fuse_Filter` | `modus:contract/xor_filter` | `MODBF8V1`, no separate version | yes: an object of the cache | `MODBFUS8` v2 |
| `Chosen_Values` | `modus:contract/chosen_values` | u64 `CHOSEN02`: the digits are the version | yes: a store object | `CHOSENVL` v3 |
| `Theme_Overrides` | `modus:contract/settings` | new | yes: an object | `MODTHEME` v1 |
| `Principal_File` | `principals` | `PRINCIPL`, a format word | yes: a store object | `PRINCIPL` v3 |
| `Machine_Key_Record` | `principals` | `MACHINEK`, a format word | yes | `MACHINEK` v1 |
| `Machine_Tpm_Record` | `principals` | `MACHINET`, a format word | yes | `MACHINET` v2 |
| `Machine_Tpm_Passphrase_Record` | `principals` | `MACHINEP`, a format word | yes | `MACHINEP` v1 |
| `Principal_Tpm_File` | `principals` | `PRINCIPT`, a format word | yes | `PRINCIPT` v3 |
| `Non_Tpm_Recovery_Record` | `principals` | `PRINCREC`, a format word | yes | `PRINCREC` v1 |
| `Principal_Removal` | `principals` | `MODUSRMV` | yes | `MODUSRMV` v1 |
| `Disk_Grant_Table` | `disk_process` | `DISKGRNT` | yes: a store object | `DISKGRNT` v6 |
| `Storage_Authorization_Seal` | `modus:contract/tpm_policy` | `MODHAUT1`, u32 version 1 | yes: a sealed record | `MODHAUTH` v2 |
| `Authorized_Tpm_Policy` | `modus:contract/tpm_policy` | `MODTPOL1`, u32 version 1 | yes | `MODTPOLI` v2 |
| `Machine_Key_Pin` | `modus:contract/tpm_attestation` | `MODUSMKP` | yes | `MODUSMKP` v3 |
| `Principal_File_Pin` | `modus:contract/tpm_attestation` | `MODUSPFP` | yes | `MODUSPFP` v5 |
| `Hardware_Key_Record` | `modus:contract/hardware_keys` | `MODHWK01`, u32 version 1 | yes | `MODHWKEY` v2 |
| `Attestation_Quote` | `modus:contract/attestation` | `MODATT01`, u32 version 1 | yes: to another machine | `MODATTQT` v2 |
| `Headless_Proof` | `modus:contract/wide_grants` | no magic, u32 version 1 | yes: from the host | `MODHLPRF` v2 |
| `Retained_Grants` | `modus:contract/wide_grants` | `mcolactg`, a version | yes: a store object | `MCOLACTG` v2 |
| `Collector_Segment` | `modus:contract/wide_grants` | `mcolsegm`, version 2, reads version 1 too | yes | `MCOLSEGM` v3, one version |
| `Collector_Space_Index` | `modus:contract/wide_grants` | `mcolspcs`, version 4, reads version 3 too | yes | `MCOLSPCS` v5, one version |
| `Collector_Slot_Map` | `modus:contract/wide_grants` | `mcolslot`, version 1 | yes | `MCOLSLOT` v2 |
| `Address_Hint` | `modus:contract/machine_mesh` | 4 bytes `MDAH`, u8 version 1 | yes: between machines | `MODMADHT` v2 |
| `Machine_List` | `modus:contract/machine_mesh` | 4 bytes `MMLS`, u8 version 1 | yes | `MODMLIST` v2 |
| `Signed_Grant` | `modus:contract/machine_mesh` | 4 bytes `MSGT`, u8 version 1 | yes | `MODMSGNT` v2 |
| `Store_Sync_Message` | `modus:contract/machine_mesh` | 4 bytes `MSYN`, u8 version 1 | yes | `MODMSYNC` v2 |
| `Object_Cache_Request` | `modus:contract/object_cache` | 4 bytes `MOCQ`, u8 version 2 | yes: to the cache server | `MODOCREQ` v3 |
| `Object_Cache_Response` | `modus:contract/object_cache` | 4 bytes `MOCR`, u8 version 2 | yes | `MODOCRSP` v3 |
| `Closure_Stream` | `modus:contract/object_cache` | `MODCLOS1`, u32 version 1 | yes | `MODCLOSR` v2 |
| `Agent_Bridge_Message` | `modus:contract/agent_bridge` | 6 bytes `MODAB1`, u16 version 2 | yes: host and machine | `MODAGBRG` v3 |
| `Remote_Semantic_Tree` | `modus:contract/accessibility` | u32 `1TSM`, u16 version 1 | yes: to a viewer | `MODRSTRE` v2 |
| `Remote_Stream` | `modus:contract/remote` | no magic, no version: a kind word first | yes: between two machines, and from the host | `MODREMST` v1 |
| `Remote_Display_Session` | `modus:contract/remote_display` | no magic, u32 version 3 in the start body | yes: to a viewer, and from it | `MODRDISP` v4, in `Session_Start` and `Service_Start` |
| `Remote_Display_Gateway_Frame` | `modus:contract/remote_display` | 2 bytes `MG`, u8 version 1 | yes: to a browser | `MODRDGWF` v2 |
| `Video_Frame` | `modus:contract/video_codec` | u32 `MDV1`: the digit is the version | yes: to a viewer | `MODVIDFR` v2 |
| `Guest_Builder_Specification` | `modus:contract/guest_builder` | `MODGBSP1`, u32 version 4 | yes: a store object | `MODGBSPC` v5 |
| `Guest_Builder_Disk` | `modus:contract/guest_builder` | 7 bytes `MODGBD1`, u8 version 2 | yes: a disk | `MODGBDSK` v3 |
| `Assistant_Conversation` | `src/library/internal/assistant/conversation` | `MODASCV1`, u32 version 1 at offset 40 | yes: a store object | `MODASCNV` v2 |
| `Paint_Picture` | `src/library/internal/paint/paint_model` | 4 bytes `MPIC`, u32 version 4 | yes: a store object | `MODPAINT` v5 |
| `Line_History` | `line_editor` | 4 bytes `LHST`, version 2 | yes: a store object | `MODLNHIS` v3 |
| `Codebase_Syntax_Tree` | `ast_codebase` | `MODAST1\0`, u16 version 1 | yes: a store object | `MODASTCB` v2 |
| `Applied_Plan` | `modus:contract/plans_recipes` | `MODPLAN1`, u32 version 1 | yes | `MODPLANA` v2 |
| `Plan_Generation` | `modus:contract/plans_recipes` | `MODPGEN2`: the digit is the version | yes | `MODPGENR` v3 |
| `Plan_Current` | `modus:contract/plans_recipes` | `MODPCUR1` | yes | `MODPCURR` v2 |
| `Realisation_Object` | `modus:contract/plans_recipes` | `MODREAL1` | yes | `MODREALS` v2 |
| `Lexicon_Object` | `modus:contract/plans_recipes` | `MODLEXN1` | yes | `MODLEXNO` v3 |
| `Recipe_Object` | `modus:contract/plans_recipes` | `MODRCP01` | yes | `MODRECIP` v3 |
| `Resumable_Put_State` | `tools/modustool` | `MODRPUT1` | yes: a file of the server | `MODRPUTS` v2 |
| `Replay_History` | `modus:contract/replay_engine` | u64 `1LPERDOM`, u32 version 1 | yes: a file of the tool | `MODREPLH` v2 |
| `Input_History` | `modus:contract/input_history` | u64 `SIHSUDOM`, u32 version 1 | yes: a recorded file | `MODINHIS` v2 |
| `Operation_Sequence` | `modus:contract/operation_sequence` | u64 `OPERSEQS`, no version | yes: tool to machine | `OPERSEQS` v2 |
| `Operation_Regression` | `tools/modustool/fuzz` | u64 `OPERREGR`, no version | yes: a file of the corpus | `OPERREGR` v2 |

Three formats of the first list carry no row:

- **The revocation list** has no byte form: it lives in memory, and its entries are written in the principal file.
- **The display token** travels only inside a gateway frame, whose header gives its version.
- **The signed plan** has no byte form: a signature covers the canonical form of an applied plan, which `Applied_Plan` heads.

## The streams of `remote`

A stream of `remote` carries one request and its answer: a call request of the host, a mesh frame of a paired machine with the pages of a store exchange inside it, or the ask of a wide grant. Each direction of each stream starts with the header of the row `Remote_Stream`, the stream header ([`docs/glossary/network.md`](../../../docs/glossary/network.md), "Stream header"), then the kind word.

- **One header for the stream, not one for each kind.** The kind word chooses the protocol after the header, so the three kinds share one border, `remote.stream_header_read`, and the remote service refuses a peer of another build before it knows the kind. A header of each kind would give three borders and three versions of one transport.
- **Both directions carry it.** The answer of a refusal comes from the service in its own version: a client of another build reads the header of the answer first, and writes the sentence that names both versions (`format_header.refusal_text`), never "damaged".
- **The error record of a refusal.** The field `format` (`remote.FIELD_FORMAT`, 1): a header cut short is `Too_Small` in `Bytes`, with the bytes and 12; another magic is `Bad_Value` with the magic as a little-endian word; another version is `Bad_Value` in `Versions`, with the found version and the version of this build. A mesh frame names it with its `Frame_Status`: `Other_Magic`, `Other_Version`.
- **The fields of the records after it.** The header takes 12 bytes at the start of `remote.Request` (116 bytes), `remote.Answer` (128 bytes), the header of a mesh frame (24 bytes: its zero word went, the version replaces it, and the body stays on 8 bytes) and `wide_grants.Wide_Grant_Ask_Request` (32 bytes: its reserved word went).
- **The remote display has its own stream.** Its records have a header of their own (a kind and a length), so the format header is in the first record of each direction: `Session_Start` of the viewer and `Service_Start` of the service ([remote_display.md](../features/remote_display.md), "The format header of a session").

## The refused forms

- **The version in the magic.** `MODLEXN1` and `STORAGE7` made the version a byte of the name: a reader that found `STORAGE6` could say only "not mine", and each format parsed its digit in its own way.
- **A magic in each package with no table.** Nothing could find two formats with one magic, and nothing could say which formats exist.
- **A header with a size and a checksum.** The size and the check are facts of each format: a store block has a check word, a module file a hash. A common header carries only what every format needs.
- **A version of 1 or 2 bytes.** A u32 costs 2 or 3 bytes more, and one form means one border.
- **A header for memory between two modules of one image.** The contract hash already checks it, and a version that can never differ is dead code at each read.
- **A reader of two versions.** It is a migration, and before 1.0 there is none: `OLDER_SEGMENT_VERSION` and `OLDER_ROOT_MAGIC` were removed.

## Subtle points

- **The order of the checks.** The magic first, then the version: a version of another format means nothing.
- **A truncated header keeps what it had.** `found_magic` holds the bytes that were present, so a refusal of 5 bytes still shows them in a detail line.
- **The magic of the module file has two zero bytes.** `refusal_text` writes a byte that is not printable as `\xNN`, so no sentence carries a control character ([text_encoding.md](text_encoding.md)).
- **A signed or sealed record signs its header.** The header is part of the bytes that a signature or an authenticated seal covers, so a changed version breaks the signature before the border reads it.

## State

The package, its table of 72 formats and its host tests are built. Each format of the inventory reads its header through the package, the streams of `remote` and of `remote_display` included, and the check of `modustool check static` keeps the table whole and refuses a magic outside it. The machine parts `network` and `remote_display` send each refused header (cut short, no magic, the version 0, the next version, the largest u32) and wait for its refusal.
