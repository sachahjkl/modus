// The format header: the first 12 bytes of every binary format of the
// system that crosses time or machines (src/md/data/format_headers.md).
//
// The bytes, the version little-endian:
//
//   magic    8 bytes, unique in the whole system: it names the format
//   version  u32, 1 or more: the one version of the format that this
//            build reads and writes
//
// One table names the magic and the version of each format. Each format
// reads its header at one border, header_read or header_check, which
// refuses another magic, another version and a header that the bytes do
// not hold, and keeps both values for the text of the refusal. A reader
// never takes a header of another version: before 1.0 a new version of a
// format refuses the old one, and nothing migrates.
//
// A structure that lives only in memory between the modules of one boot
// image carries no header: its contract and the hash of its module check
// it. A format that another body defines (ELF, SPIR-V, NBD) keeps its own
// header.
//
// This is a contract package: it imports no support package, calls no
// kernel operation and allocates no memory.
package format_header

import "modus:contract/byte_order"

// Format property: the size of the magic, then of the whole header.
MAGIC_SIZE :: 8
HEADER_SIZE :: 12
VERSION_OFFSET :: 8

// The header as the first field of a record. Its alignment is 4: a field
// of 8 bytes after it starts at offset 16.
Header :: struct {
	magic:   [MAGIC_SIZE]u8,
	version: u32,
}
#assert(size_of(Header) == HEADER_SIZE)
#assert(offset_of(Header, version) == VERSION_OFFSET)

// Each binary format of the system that crosses time or machines. The
// value of a member never crosses a border: the magic does. None is 0 so
// zero-initialized Format or Header_Reading values never alias a real format.
Format :: enum u16 {
	None = 0,
	// The start of the machine.
	Boot_Information = 1,
	Boot_Image,
	Boot_Load_Options,
	Browser_Resize,
	System_Description,

	// The resources of the boot image and the files of a build.
	Module_File,
	Debug_Object,
	Font_Outlines,
	Manual_Pages,
	Pointer_Pictures,
	Replacement_List,
	Start_List,
	Image_Tree,
	Modus_Source,
	Plan_Value_Set,
	Language_Pack_Manifest,
	Script_Font_Manifest,
	Message_Table,
	Interface_Language_Pack,

	// The disk and the objects of a store.
	Store_Root,
	Content_Tree,
	Typed_Object,
	Binary_Fuse_Filter,
	Chosen_Values,

	// The principals, the keys and the records of trust.
	Principal_File,
	Machine_Key_Record,
	Machine_Tpm_Record,
	Machine_Tpm_Passphrase_Record,
	Principal_Tpm_File,
	Non_Tpm_Recovery_Record,
	Principal_Removal,
	Disk_Grant_Table,
	Storage_Authorization_Seal,
	Authorized_Tpm_Policy,
	Machine_Key_Pin,
	Principal_File_Pin,
	Hardware_Key_Record,
	Attestation_Quote,
	Headless_Proof,
	Retained_Grants,
	Collector_Segment,
	Collector_Space_Index,
	Collector_Slot_Map,

	// The messages between two machines, or between a machine and its host.
	Address_Hint,
	Machine_List,
	Signed_Grant,
	Store_Sync_Message,
	Object_Cache_Request,
	Object_Cache_Response,
	Closure_Stream,
	Agent_Bridge_Message,
	Remote_Semantic_Tree,
	Remote_Stream,
	Remote_Display_Session,
	Remote_Display_Gateway_Frame,
	Video_Frame,
	Guest_Builder_Specification,
	Guest_Builder_Disk,

	// The files of the applications and of the tool.
	Assistant_Conversation,
	Paint_Picture,
	Line_History,
	Codebase_Syntax_Tree,
	Applied_Plan,
	Plan_Generation,
	Plan_Current,
	Realisation_Object,
	Lexicon_Object,
	Recipe_Object,
	Resumable_Put_State,
	Replay_History,
	Input_History,
	Operation_Sequence,
	Operation_Regression,
}

// The identity of one format: its magic, its version and its name in a
// sentence.
Format_Identity :: struct {
	magic:   string, // MAGIC_SIZE bytes.
	version: u32, // 1 or more.
	name:    string, // A noun phrase with its article, as "the module file".
}

// The one table of the magics of the system. A new format gets its row
// here; modustool check static refuses two rows with one magic and a
// magic constant of the system outside this table.
@(rodata)
format_identities := [Format]Format_Identity {
	.None                          = {},
	// The start of the machine.
	.Boot_Information              = {magic = "BOOTINFO", version = 2, name = "the boot information"},
	.Boot_Image                    = {magic = "BOTIMAGE", version = 2, name = "the boot image"},
	.Boot_Load_Options             = {magic = "MODUSOPT", version = 1, name = "the load options of the boot entry"},
	.Browser_Resize                = {magic = "MODVRESZ", version = 2, name = "the resize record of the browser machine"},
	.System_Description            = {magic = "SYSDESCR", version = 2, name = "the system description"},

	// The resources of the boot image and the files of a build.
	.Module_File                   = {magic = "MODULE\x00\x00", version = 9, name = "the module file"},
	.Debug_Object                  = {magic = "DEBUGOBJ", version = 2, name = "the debug object"},
	.Font_Outlines                 = {magic = "OUTLINES", version = 1, name = "the font outlines file"},
	.Manual_Pages                  = {magic = "MANPAGES", version = 1, name = "the manual pages file"},
	.Pointer_Pictures              = {magic = "POINTERS", version = 2, name = "the pointer theme file"},
	.Replacement_List              = {magic = "REPLLIST", version = 1, name = "the replacement list"},
	.Start_List                    = {magic = "STARTLST", version = 6, name = "the start list"},
	.Image_Tree                    = {magic = "IMGTREEF", version = 2, name = "the image tree"},
	.Modus_Source                  = {magic = "MODUSSRC", version = 1, name = "the source of modus"},
	.Plan_Value_Set                = {magic = "PLANVALS", version = 2, name = "the set of plan values"},
	.Language_Pack_Manifest        = {magic = "MODLPKMF", version = 2, name = "the manifest of a language pack"},
	.Script_Font_Manifest          = {magic = "MODSFPMF", version = 2, name = "the manifest of a script font pack"},
	.Message_Table                 = {magic = "MODMSGTB", version = 2, name = "the message table"},
	.Interface_Language_Pack       = {magic = "MODLANGP", version = 2, name = "the interface language pack"},

	// The disk and the objects of a store.
	.Store_Root                    = {magic = "MODSTORE", version = 8, name = "the root block of the data disk"},
	.Content_Tree                  = {magic = "MODTREEC", version = 3, name = "the content tree"},
	.Typed_Object                  = {magic = "MODTYPED", version = 2, name = "the typed object"},
	.Binary_Fuse_Filter            = {magic = "MODBFUS8", version = 2, name = "the set filter"},
	.Chosen_Values                 = {magic = "CHOSENVL", version = 3, name = "the record of chosen values"},

	// The principals, the keys and the records of trust.
	.Principal_File                = {magic = "PRINCIPL", version = 3, name = "the file of a principal"},
	.Machine_Key_Record            = {magic = "MACHINEK", version = 1, name = "the record of the machine key"},
	.Machine_Tpm_Record            = {magic = "MACHINET", version = 2, name = "the TPM record of the machine key"},
	.Machine_Tpm_Passphrase_Record = {magic = "MACHINEP", version = 1, name = "the TPM passphrase record of the machine key"},
	.Principal_Tpm_File            = {magic = "PRINCIPT", version = 3, name = "the TPM file of a principal"},
	.Non_Tpm_Recovery_Record       = {magic = "PRINCREC", version = 1, name = "the recovery record of a principal"},
	.Principal_Removal             = {magic = "MODUSRMV", version = 1, name = "the removal record of a principal"},
	.Disk_Grant_Table              = {magic = "DISKGRNT", version = 5, name = "the grant table of a disk process"},
	.Storage_Authorization_Seal    = {magic = "MODHAUTH", version = 2, name = "the storage authorization seal"},
	.Authorized_Tpm_Policy         = {magic = "MODTPOLI", version = 2, name = "the authorized TPM policy"},
	.Machine_Key_Pin               = {magic = "MODUSMKP", version = 3, name = "the pin of the machine key record"},
	.Principal_File_Pin            = {magic = "MODUSPFP", version = 5, name = "the pin of the file of a principal"},
	.Hardware_Key_Record           = {magic = "MODHWKEY", version = 2, name = "the record of a hardware key"},
	.Attestation_Quote             = {magic = "MODATTQT", version = 2, name = "the attestation quote"},
	.Headless_Proof                = {magic = "MODHLPRF", version = 2, name = "the headless proof of a wide grant"},
	.Retained_Grants               = {magic = "MCOLACTG", version = 2, name = "the retained grants of the collector"},
	.Collector_Segment             = {magic = "MCOLSEGM", version = 3, name = "the segment of the collector"},
	.Collector_Space_Index         = {magic = "MCOLSPCS", version = 5, name = "the space index of the collector"},
	.Collector_Slot_Map            = {magic = "MCOLSLOT", version = 2, name = "the slot map of the collector"},

	// The messages between two machines, or between a machine and its host.
	.Address_Hint                  = {magic = "MODMADHT", version = 2, name = "the address hint"},
	.Machine_List                  = {magic = "MODMLIST", version = 2, name = "the machine list"},
	.Signed_Grant                  = {magic = "MODMSGNT", version = 2, name = "the signed grant"},
	.Store_Sync_Message            = {magic = "MODMSYNC", version = 2, name = "the store synchronisation message"},
	.Object_Cache_Request          = {magic = "MODOCREQ", version = 3, name = "the request to the object cache"},
	.Object_Cache_Response         = {magic = "MODOCRSP", version = 3, name = "the response of the object cache"},
	.Closure_Stream                = {magic = "MODCLOSR", version = 2, name = "the closure stream"},
	.Agent_Bridge_Message          = {magic = "MODAGBRG", version = 3, name = "the agent bridge message"},
	.Remote_Semantic_Tree          = {magic = "MODRSTRE", version = 2, name = "the remote semantic tree"},
	.Remote_Stream                 = {magic = "MODREMST", version = 1, name = "the stream of remote"},
	.Remote_Display_Session        = {magic = "MODRDISP", version = 4, name = "the start of a remote display session"},
	.Remote_Display_Gateway_Frame  = {magic = "MODRDGWF", version = 2, name = "the frame of the remote display gateway"},
	.Video_Frame                   = {magic = "MODVIDFR", version = 2, name = "the video frame"},
	.Guest_Builder_Specification   = {magic = "MODGBSPC", version = 5, name = "the specification of a guest build"},
	.Guest_Builder_Disk            = {magic = "MODGBDSK", version = 3, name = "the disk of a guest build"},

	// The files of the applications and of the tool.
	.Assistant_Conversation        = {magic = "MODASCNV", version = 2, name = "the conversation of the assistant"},
	.Paint_Picture                 = {magic = "MODPAINT", version = 5, name = "the picture of paint"},
	.Line_History                  = {magic = "MODLNHIS", version = 3, name = "the history of the line editor"},
	.Codebase_Syntax_Tree          = {magic = "MODASTCB", version = 2, name = "the syntax tree of a codebase"},
	.Applied_Plan                  = {magic = "MODPLANA", version = 2, name = "the applied plan"},
	.Plan_Generation               = {magic = "MODPGENR", version = 3, name = "the plan generation"},
	.Plan_Current                  = {magic = "MODPCURR", version = 2, name = "the current plan record"},
	.Realisation_Object            = {magic = "MODREALS", version = 2, name = "the realisation object"},
	.Lexicon_Object                = {magic = "MODLEXNO", version = 3, name = "the lexicon object"},
	.Recipe_Object                 = {magic = "MODRECIP", version = 3, name = "the recipe object"},
	.Resumable_Put_State           = {magic = "MODRPUTS", version = 2, name = "the state of a resumable put"},
	.Replay_History                = {magic = "MODREPLH", version = 2, name = "the replay history"},
	.Input_History                 = {magic = "MODINHIS", version = 2, name = "the input history"},
	.Operation_Sequence            = {magic = "OPERSEQS", version = 2, name = "the operation sequence"},
	.Operation_Regression          = {magic = "OPERREGR", version = 2, name = "the operation regression case"},
}

// Why a header was refused. Accepted is the one value that lets the
// reader go on.
Header_Refusal :: enum u8 {
	Accepted      = 0,
	Truncated     = 1, // The bytes are fewer than HEADER_SIZE.
	Other_Magic   = 2, // The first MAGIC_SIZE bytes are not the magic of the format.
	Other_Version = 3, // The magic, and another version.
}

// What a read of a header found: the refusal and the values that the text
// of the refusal names.
Header_Reading :: struct {
	refusal:       Header_Refusal,
	format:        Format,
	byte_count:    int, // The bytes that the reader had.
	found_magic:   [MAGIC_SIZE]u8, // Zero past byte_count when Truncated.
	found_version: u32, // 0 when Truncated or Other_Magic.
}

// format_known reports whether format names a real format (neither None nor
// past the last member).
@(private)
format_known :: proc "contextless" (format: Format) -> bool {
	return format != .None && format <= max(Format)
}

// identity gives the row of a format, or zero for None or an unknown member.
identity :: proc "contextless" (format: Format) -> Format_Identity {
	if !format_known(format) {
		return {}
	}
	return format_identities[format]
}

// header_of gives the header that a writer of the format puts first, or zero
// for None or an unknown member.
header_of :: proc "contextless" (format: Format) -> (header: Header) {
	if !format_known(format) {
		return {}
	}
	row := format_identities[format]
	for index in 0 ..< MAGIC_SIZE {
		header.magic[index] = row.magic[index]
	}
	header.version = row.version
	return
}

// header_write writes the header of the format at the start of bytes. It
// writes nothing and gives false when format is None/unknown or the bytes are
// fewer than HEADER_SIZE.
header_write :: proc "contextless" (bytes: []u8, format: Format) -> bool {
	if !format_known(format) || len(bytes) < HEADER_SIZE {
		return false
	}
	header := header_of(format)
	copy(bytes[:MAGIC_SIZE], header.magic[:])
	byte_order.write_u32_little_endian(bytes, VERSION_OFFSET, header.version)
	return true
}

// header_check is the border of a format whose record has a Header as its
// first field: it compares the magic, then the version. None or an unknown
// format is always refused with Other_Magic.
header_check :: proc "contextless" (header: Header, format: Format) -> (reading: Header_Reading) {
	reading.format = format_known(format) ? format : .None
	reading.byte_count = HEADER_SIZE
	reading.found_magic = header.magic
	if !format_known(format) {
		reading.refusal = .Other_Magic
		return
	}
	row := format_identities[format]
	for index in 0 ..< MAGIC_SIZE {
		if header.magic[index] != row.magic[index] {
			reading.refusal = .Other_Magic
			return
		}
	}
	reading.found_version = header.version
	if header.version != row.version {
		reading.refusal = .Other_Version
		return
	}
	reading.refusal = .Accepted
	return
}

// header_read is the border of a format read from bytes: it copies the
// header once, then checks it. The bytes after the header are the part of
// the format.
header_read :: proc "contextless" (bytes: []u8, format: Format) -> Header_Reading {
	if !format_known(format) {
		reading := Header_Reading {
			refusal    = .Other_Magic,
			format     = .None,
			byte_count = len(bytes),
		}
		for index in 0 ..< min(len(bytes), MAGIC_SIZE) {
			reading.found_magic[index] = bytes[index]
		}
		return reading
	}
	if len(bytes) < HEADER_SIZE {
		reading := Header_Reading {
			refusal    = .Truncated,
			format     = format,
			byte_count = len(bytes),
		}
		for index in 0 ..< min(len(bytes), MAGIC_SIZE) {
			reading.found_magic[index] = bytes[index]
		}
		return reading
	}
	header: Header
	copy(header.magic[:], bytes[:MAGIC_SIZE])
	header.version = byte_order.read_u32_little_endian(bytes, VERSION_OFFSET)
	return header_check(header, format)
}

// Each header that a border must refuse, for the tests of each format: the
// edges of the version first, then another magic and a header cut short.
Header_Case :: enum u8 {
	Version_Zero,
	Version_Before, // One before the version of the row: the same as Version_Zero for a row of version 1.
	Version_Next,
	Version_Largest,
	Other_Magic, // The first byte of the magic changed.
	Cut, // 11 bytes: the header one byte short.
}

// header_case_write changes the header of a copy of good bytes of the
// format into one case, and gives the bytes that the border must refuse.
header_case_write :: proc "contextless" (bytes: []u8, format: Format, header_case: Header_Case) -> []u8 {
	if !format_known(format) || len(bytes) < HEADER_SIZE {
		return bytes
	}
	version := format_identities[format].version
	switch header_case {
	case .Version_Zero:
		byte_order.write_u32_little_endian(bytes, VERSION_OFFSET, 0)
	case .Version_Before:
		byte_order.write_u32_little_endian(bytes, VERSION_OFFSET, version - 1)
	case .Version_Next:
		byte_order.write_u32_little_endian(bytes, VERSION_OFFSET, version + 1)
	case .Version_Largest:
		byte_order.write_u32_little_endian(bytes, VERSION_OFFSET, max(u32))
	case .Other_Magic:
		bytes[0] ~= 0x20
	case .Cut:
		return bytes[:HEADER_SIZE - 1]
	}
	return bytes
}

// accepted says if a reading lets the reader go on: Accepted for a real
// format (a zero-initialized Header_Reading has format == .None and is false).
accepted :: proc "contextless" (reading: Header_Reading) -> bool {
	return reading.refusal == .Accepted && format_known(reading.format)
}

// Format property: the longest sentence of refusal_text: the longest name,
// two magics of 8 bytes as \xNN each, two numbers of 10 digits and the
// fixed words. A buffer of this size holds each sentence whole, so the
// text of a refusal has no cut and needs no cut mark.
REFUSAL_TEXT_CAPACITY :: 256

// refusal_text writes the sentence of a refused header into buffer, and
// gives the written part. The sentence names the found value and the value
// of this build: "The module file is not read: its version is 3, and this
// system reads version 8 only". A buffer of REFUSAL_TEXT_CAPACITY bytes
// holds each sentence; a shorter buffer cuts it after a whole byte.
refusal_text :: proc "contextless" (reading: Header_Reading, buffer: []u8) -> string {
	target := Refusal_Text {
		buffer = buffer,
	}
	if !format_known(reading.format) {
		text_add(&target, "The format header is not read: no format is named")
		return string(target.buffer[:target.length])
	}
	row := format_identities[reading.format]
	text_name_capitalised(&target, row.name)
	switch reading.refusal {
	case .Accepted:
		text_add(&target, " is read: its header is the header of this system")
	case .Truncated:
		text_add(&target, " is not read: it has ")
		text_number(&target, u64(reading.byte_count))
		text_add(&target, " bytes, and its header has ")
		text_number(&target, HEADER_SIZE)
	case .Other_Magic:
		found := reading.found_magic
		text_add(&target, " is not read: its magic is \"")
		text_magic(&target, found[:])
		text_add(&target, "\", and the magic of this format is \"")
		text_magic(&target, transmute([]u8)row.magic)
		text_add(&target, "\"")
	case .Other_Version:
		text_add(&target, " is not read: its version is ")
		text_number(&target, u64(reading.found_version))
		text_add(&target, ", and this system reads version ")
		text_number(&target, u64(row.version))
		text_add(&target, " only")
	}
	return string(target.buffer[:target.length])
}

@(private)
Refusal_Text :: struct {
	buffer: []u8,
	length: int,
}

@(private)
text_add_byte :: proc "contextless" (target: ^Refusal_Text, value: u8) {
	if target.length < len(target.buffer) {
		target.buffer[target.length] = value
		target.length += 1
	}
}

@(private)
text_add :: proc "contextless" (target: ^Refusal_Text, text: string) {
	for index in 0 ..< len(text) {
		text_add_byte(target, text[index])
	}
}

@(private)
text_name_capitalised :: proc "contextless" (target: ^Refusal_Text, name: string) {
	if len(name) == 0 {
		return
	}
	first := name[0]
	if first >= 'a' && first <= 'z' {
		first -= 'a' - 'A'
	}
	text_add_byte(target, first)
	text_add(target, name[1:])
}

@(private)
text_number :: proc "contextless" (target: ^Refusal_Text, value: u64) {
	digits: [20]u8
	count := 0
	rest := value
	for {
		digits[len(digits) - 1 - count] = u8('0' + rest % 10)
		count += 1
		rest /= 10
		if rest == 0 {
			break
		}
	}
	text_add(target, string(digits[len(digits) - count:]))
}

// text_magic writes each printable ASCII byte as itself and each other byte
// as \xNN, so a magic of binary bytes stays readable and cannot break a line.
@(private)
text_magic :: proc "contextless" (target: ^Refusal_Text, magic: []u8) {
	for byte_value in magic {
		if byte_value >= 0x20 && byte_value < 0x7F && byte_value != '"' && byte_value != '\\' {
			text_add_byte(target, byte_value)
		} else {
			text_add_byte(target, '\\')
			text_add_byte(target, 'x')
			text_add_byte(target, hex_digit(byte_value >> 4))
			text_add_byte(target, hex_digit(byte_value & 0xF))
		}
	}
}

@(private)
hex_digit :: proc "contextless" (value: u8) -> u8 {
	return value < 10 ? '0' + value : 'A' + value - 10
}
