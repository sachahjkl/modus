// Lexicon and output metadata contract: closed enums, structural bounds,
// pure validators, and typed summaries shared by the evaluator, the lexicons
// service, the console completion, and the bill of materials
// (src/md/features/lexicon_metadata.md).
//
// This is a contract package: it imports base and contract packages only,
// calls no kernel operation, and allocates no memory.
package lexicon_metadata

import "modus:contract/enum_word"
import module "modus:contract/module"
import "modus:contract/text_encoding"

// Bounds on metadata fields and collections.
ABOUT_BYTES_MOST :: 160
LICENSE_BYTES_MOST :: 256
PATH_BYTES_MOST :: 256
ADDRESS_BYTES_MOST :: 256
KEYWORD_BYTES_MOST :: 64
KEYWORDS_MOST :: 16
SCREENSHOTS_MOST :: 8
VULNERABILITY_ID_BYTES_MOST :: 48
VULNERABILITY_NOTE_BYTES_MOST :: 256
VULNERABILITIES_MOST :: 16
DEPRECATED_REASON_BYTES_MOST :: 160
OUTPUT_NAME_BYTES_MOST :: 64
OUTPUT_METADATA_MOST :: 32

// Source provenance declared on an input source function (github, git,
// archive, github_release). archive and github_release require it explicitly;
// github and git default to .Source.
Source_Provenance :: enum u8 {
	Source      = 0,
	Native_Code = 1,
	Firmware    = 2,
	Bytecode    = 3,
}

// State of a known vulnerability statement on an output or module.
Vulnerability_State :: enum u8 {
	Affected     = 0,
	Not_Affected = 1,
	Fixed        = 2,
}

// Typed refusal for any invalid metadata field or value.
Metadata_Refusal :: enum u8 {
	None                              = 0,
	About_Empty                       = 1,
	About_Line_Break                  = 2,
	About_No_Full_Stop                = 3,
	Second_Sentence                   = 4,
	About_Too_Long                    = 5,
	License_Malformed                 = 6,
	Unknown_License                   = 7,
	License_Disallowed                = 8,
	Path_Not_Valid                    = 9,
	Path_Not_Markdown                 = 10,
	Path_Not_Png                      = 11,
	Mark_Not_Square                   = 12,
	Address_Not_Https                 = 13,
	Address_Has_Userinfo              = 14,
	Address_Has_Fragment              = 15,
	Address_Not_Security              = 16,
	Keyword_Empty                     = 17,
	Keyword_Not_Valid                 = 18,
	Keyword_Twice                     = 19,
	Keyword_Is_A_Subject              = 20,
	Subject_Unknown                   = 21,
	Category_Unknown                  = 22,
	Deprecated_Reason_Empty           = 23,
	Deprecated_Successor_Not_Https    = 24,
	Deprecated_Replaced_By_Invalid    = 25,
	Vulnerability_Id_Invalid          = 26,
	Vulnerability_Id_Twice            = 27,
	Vulnerability_State_Unknown       = 28,
	Vulnerability_Not_Affected_No_Note = 29,
	Provenance_Unknown                = 30,
	Output_Without_About              = 31,
	Field_Unknown                     = 32,
	Field_Type                        = 33,
	Too_Many_Items                    = 34,
}

// Compact metadata summary stored on a loaded lexicon declaration so the
// lexicons service, console completion, and bill of materials read one form
// without holding multi-kilobyte unbounded copies.
Lexicon_Metadata :: struct {
	about_bytes:               [ABOUT_BYTES_MOST]u8,
	about_length:              u8,
	license_bytes:             [LICENSE_BYTES_MOST]u8,
	license_length:            u16,
	documentation_bytes:       [PATH_BYTES_MOST]u8,
	documentation_length:      u16,
	changelog_bytes:           [PATH_BYTES_MOST]u8,
	changelog_length:          u16,
	home_bytes:                [ADDRESS_BYTES_MOST]u8,
	home_length:               u16,
	issues_bytes:              [ADDRESS_BYTES_MOST]u8,
	issues_length:             u16,
	security_contact_bytes:    [ADDRESS_BYTES_MOST]u8,
	security_contact_length:   u16,
	funding_bytes:             [ADDRESS_BYTES_MOST]u8,
	funding_length:            u16,
	mark_bytes:                [PATH_BYTES_MOST]u8,
	mark_length:               u16,
	subjects:                  module.Subjects,
	keyword_count:             u8,
	keywords:                  [KEYWORDS_MOST]Keyword_Entry,
	deprecated:                bool,
	deprecated_reason_bytes:   [DEPRECATED_REASON_BYTES_MOST]u8,
	deprecated_reason_length:  u8,
	deprecated_successor_bytes: [ADDRESS_BYTES_MOST]u8,
	deprecated_successor_length: u16,
}

Keyword_Entry :: struct {
	bytes:  [KEYWORD_BYTES_MOST]u8,
	length: u8,
}

// Compact summary of one first-level output description.
Output_Summary :: struct {
	name_bytes:       [OUTPUT_NAME_BYTES_MOST]u8,
	name_length:      u8,
	about_bytes:      [ABOUT_BYTES_MOST]u8,
	about_length:     u8,
	license_bytes:    [LICENSE_BYTES_MOST]u8,
	license_length:   u16,
	category:         module.Module_Category,
	subjects:         module.Subjects,
	deprecated:       bool,
	has_affected_cve: bool,
}

// One validated vulnerability statement from an output description.
Vulnerability_Statement :: struct {
	id_bytes:    [VULNERABILITY_ID_BYTES_MOST]u8,
	id_length:   u8,
	state:       Vulnerability_State,
	note_bytes:  [VULNERABILITY_NOTE_BYTES_MOST]u8,
	note_length: u16,
}

// ---- Enum conversions.

source_provenance_of_word :: proc "contextless" (word: u64) -> (value: Source_Provenance, ok: bool) {
	return enum_word.member_of_word(Source_Provenance, word)
}

source_provenance_of_member :: proc "contextless" (name: string) -> (value: Source_Provenance, ok: bool) {
	switch name {
	case "Source":
		return .Source, true
	case "Native_Code":
		return .Native_Code, true
	case "Firmware":
		return .Firmware, true
	case "Bytecode":
		return .Bytecode, true
	}
	return .Source, false
}

source_provenance_name :: proc "contextless" (value: Source_Provenance) -> string {
	switch value {
	case .Source:
		return "Source"
	case .Native_Code:
		return "Native_Code"
	case .Firmware:
		return "Firmware"
	case .Bytecode:
		return "Bytecode"
	}
	return ""
}

vulnerability_state_of_member :: proc "contextless" (name: string) -> (value: Vulnerability_State, ok: bool) {
	switch name {
	case "Affected":
		return .Affected, true
	case "Not_Affected":
		return .Not_Affected, true
	case "Fixed":
		return .Fixed, true
	}
	return .Affected, false
}

vulnerability_state_name :: proc "contextless" (value: Vulnerability_State) -> string {
	switch value {
	case .Affected:
		return "Affected"
	case .Not_Affected:
		return "Not_Affected"
	case .Fixed:
		return "Fixed"
	}
	return ""
}

subject_of_member :: proc "contextless" (name: string) -> (subject: module.Subject, ok: bool) {
	switch name {
	case "Graphics":
		return .Graphics, true
	case "Text":
		return .Text, true
	case "Network":
		return .Network, true
	case "Storage":
		return .Storage, true
	case "Security":
		return .Security, true
	case "Processes":
		return .Processes, true
	case "Memory":
		return .Memory, true
	case "Time":
		return .Time, true
	case "Sound":
		return .Sound, true
	case "Input":
		return .Input, true
	case "Faults":
		return .Faults, true
	case "Kernel":
		return .Kernel, true
	}
	return .Graphics, false
}

subject_lower_name :: proc "contextless" (subject: module.Subject) -> string {
	switch subject {
	case .Graphics:
		return "graphics"
	case .Text:
		return "text"
	case .Network:
		return "network"
	case .Storage:
		return "storage"
	case .Security:
		return "security"
	case .Processes:
		return "processes"
	case .Memory:
		return "memory"
	case .Time:
		return "time"
	case .Sound:
		return "sound"
	case .Input:
		return "input"
	case .Faults:
		return "faults"
	case .Kernel:
		return "kernel"
	}
	return ""
}

category_of_member :: proc "contextless" (name: string) -> (category: module.Module_Category, ok: bool) {
	switch name {
	case "Application":
		return .Application, true
	case "System_Tool":
		return .System_Tool, true
	case "Developer_Tool":
		return .Developer_Tool, true
	case "Service":
		return .Service, true
	case "Library":
		return .Library, true
	case "Demonstration":
		return .Demonstration, true
	case "Test":
		return .Test, true
	}
	return .None, false
}

// ---- Field validators.

// about_validate checks one about sentence (or screenshot caption):
// non-empty valid UTF-8, at most 160 bytes, no line breaks or control bytes,
// ends with a full stop, and contains no second sentence (". " followed by
// an ASCII upper-case letter).
about_validate :: proc "contextless" (text: string) -> Metadata_Refusal {
	if len(text) == 0 {
		return .About_Empty
	}
	raw := transmute([]u8)text
	if !text_encoding.text_valid(raw) {
		return .About_Line_Break
	}
	for b in raw {
		if b < 0x20 || b == 0x7F {
			return .About_Line_Break
		}
	}
	if len(raw) > ABOUT_BYTES_MOST {
		return .About_Too_Long
	}
	if raw[len(raw) - 1] != '.' {
		return .About_No_Full_Stop
	}
	for index := 0; index + 2 < len(raw); index += 1 {
		if raw[index] == '.' && raw[index + 1] == ' ' && raw[index + 2] >= 'A' && raw[index + 2] <= 'Z' {
			return .Second_Sentence
		}
	}
	return .None
}

// relative_path_validate checks a path inside `here()`: relative, no leading
// or trailing slash, no empty segment, no "." or "..", no backslash, valid
// UTF-8 without control characters, and ending with required_suffix when set.
relative_path_validate :: proc "contextless" (path: string, required_suffix: string) -> Metadata_Refusal {
	if len(path) == 0 || len(path) > PATH_BYTES_MOST {
		return .Path_Not_Valid
	}
	raw := transmute([]u8)path
	if !text_encoding.text_valid(raw) {
		return .Path_Not_Valid
	}
	if raw[0] == '/' || raw[len(raw) - 1] == '/' {
		return .Path_Not_Valid
	}
	segment_start := 0
	for index := 0; index <= len(raw); index += 1 {
		if index < len(raw) {
			ch := raw[index]
			if ch < 0x20 || ch == 0x7F || ch == '\\' {
				return .Path_Not_Valid
			}
			if ch != '/' {
				continue
			}
		}
		seg := path[segment_start:index]
		if len(seg) == 0 || seg == "." || seg == ".." {
			return .Path_Not_Valid
		}
		segment_start = index + 1
	}
	if len(required_suffix) > 0 {
		if len(path) <= len(required_suffix) || path[len(path) - len(required_suffix):] != required_suffix {
			if required_suffix == ".md" {
				return .Path_Not_Markdown
			}
			if required_suffix == ".png" {
				return .Path_Not_Png
			}
			return .Path_Not_Valid
		}
	}
	return .None
}

// png_is_square checks the 8-byte PNG signature and the leading IHDR chunk
// to verify that bytes decode as a PNG image with width > 0 and width == height.
png_is_square :: proc "contextless" (bytes: []u8) -> (is_png: bool, is_square: bool) {
	// 8 signature + 4 length + 4 "IHDR" + 4 width + 4 height = 24 bytes minimum.
	if len(bytes) < 24 {
		return false, false
	}
	sig := [8]u8{0x89, 'P', 'N', 'G', '\r', '\n', 0x1A, '\n'}
	for i in 0 ..< 8 {
		if bytes[i] != sig[i] {
			return false, false
		}
	}
	ihdr_len := (u32(bytes[8]) << 24) | (u32(bytes[9]) << 16) | (u32(bytes[10]) << 8) | u32(bytes[11])
	if ihdr_len != 13 || bytes[12] != 'I' || bytes[13] != 'H' || bytes[14] != 'D' || bytes[15] != 'R' {
		return false, false
	}
	width := (u32(bytes[16]) << 24) | (u32(bytes[17]) << 16) | (u32(bytes[18]) << 8) | u32(bytes[19])
	height := (u32(bytes[20]) << 24) | (u32(bytes[21]) << 16) | (u32(bytes[22]) << 8) | u32(bytes[23])
	if width == 0 || height == 0 {
		return false, false
	}
	return true, width == height
}

// address_validate checks an https: address (for home, issues, funding, and
// deprecated.successor), or an https: / mailto: address when allow_mailto is
// true (for security_contact). Rejects userinfo (`@` in authority) and `#`
// fragments.
address_validate :: proc "contextless" (address: string, allow_mailto: bool) -> Metadata_Refusal {
	not_scheme: Metadata_Refusal = allow_mailto ? .Address_Not_Security : .Address_Not_Https
	if len(address) == 0 || len(address) > ADDRESS_BYTES_MOST {
		return not_scheme
	}
	raw := transmute([]u8)address
	if !text_encoding.text_valid(raw) {
		return not_scheme
	}
	for b in raw {
		if b <= 0x20 || b == 0x7F {
			return not_scheme
		}
	}
	if allow_mailto && len(address) > len("mailto:") && address[:len("mailto:")] == "mailto:" {
		rest := address[len("mailto:"):]
		at := -1
		for index in 0 ..< len(rest) {
			if rest[index] == '#' {
				return .Address_Has_Fragment
			}
			if rest[index] == '@' {
				if at >= 0 {
					return .Address_Not_Security
				}
				at = index
			}
		}
		if at <= 0 || at + 1 >= len(rest) {
			return .Address_Not_Security
		}
		return .None
	}
	HTTPS :: "https://"
	if len(address) <= len(HTTPS) || address[:len(HTTPS)] != HTTPS {
		return not_scheme
	}
	rest := address[len(HTTPS):]
	authority_end := len(rest)
	for index in 0 ..< len(rest) {
		if rest[index] == '/' || rest[index] == '?' || rest[index] == '#' {
			authority_end = index
			break
		}
	}
	authority := rest[:authority_end]
	if len(authority) == 0 {
		return not_scheme
	}
	for index in 0 ..< len(authority) {
		if authority[index] == '@' {
			return .Address_Has_Userinfo
		}
	}
	for index in 0 ..< len(rest) {
		if rest[index] == '#' {
			return .Address_Has_Fragment
		}
	}
	return .None
}

// keyword_validate checks one keyword: non-empty ASCII lower-case letters and
// digits with `_` only between two of them, and not matching any member of
// Subject.
keyword_validate :: proc "contextless" (word: string) -> Metadata_Refusal {
	if len(word) == 0 {
		return .Keyword_Empty
	}
	if len(word) > KEYWORD_BYTES_MOST {
		return .Keyword_Not_Valid
	}
	raw := transmute([]u8)word
	if raw[0] == '_' || raw[len(raw) - 1] == '_' {
		return .Keyword_Not_Valid
	}
	for index in 0 ..< len(raw) {
		ch := raw[index]
		is_alnum := (ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9')
		if !is_alnum && ch != '_' {
			return .Keyword_Not_Valid
		}
		if ch == '_' && index > 0 && raw[index - 1] == '_' {
			return .Keyword_Not_Valid
		}
	}
	for subject in module.Subject {
		if word == subject_lower_name(subject) {
			return .Keyword_Is_A_Subject
		}
	}
	return .None
}

@(private = "file")
all_digits :: proc "contextless" (s: string) -> bool {
	if len(s) == 0 {
		return false
	}
	for index in 0 ..< len(s) {
		if s[index] < '0' || s[index] > '9' {
			return false
		}
	}
	return true
}

@(private = "file")
is_ghsa_group :: proc "contextless" (s: string) -> bool {
	if len(s) != 4 {
		return false
	}
	for index in 0 ..< 4 {
		ch := s[index]
		ok := (ch >= 'a' && ch <= 'z') || (ch >= '0' && ch <= '9')
		if !ok {
			return false
		}
	}
	return true
}

// vulnerability_id_validate checks an identifier against the OSV schema forms:
// CVE-YYYY-NNNN+, GHSA-xxxx-xxxx-xxxx, RUSTSEC-YYYY-NNNN, OSV-YYYY-N+,
// PYSEC-YYYY-N+, or GO-YYYY-NNNN.
vulnerability_id_validate :: proc "contextless" (id: string) -> Metadata_Refusal {
	if len(id) == 0 || len(id) > VULNERABILITY_ID_BYTES_MOST {
		return .Vulnerability_Id_Invalid
	}
	if len(id) > 4 && id[:4] == "CVE-" {
		rest := id[4:]
		if len(rest) < 9 || rest[4] != '-' {
			return .Vulnerability_Id_Invalid
		}
		if !all_digits(rest[:4]) || !all_digits(rest[5:]) {
			return .Vulnerability_Id_Invalid
		}
		return .None
	}
	if len(id) == 19 && id[:5] == "GHSA-" {
		if id[9] != '-' || id[14] != '-' {
			return .Vulnerability_Id_Invalid
		}
		if !is_ghsa_group(id[5:9]) || !is_ghsa_group(id[10:14]) || !is_ghsa_group(id[15:19]) {
			return .Vulnerability_Id_Invalid
		}
		return .None
	}
	if len(id) == 17 && id[:8] == "RUSTSEC-" {
		if id[12] != '-' || !all_digits(id[8:12]) || !all_digits(id[13:17]) {
			return .Vulnerability_Id_Invalid
		}
		return .None
	}
	if len(id) > 4 && id[:4] == "OSV-" {
		rest := id[4:]
		if len(rest) < 6 || rest[4] != '-' || !all_digits(rest[:4]) || !all_digits(rest[5:]) {
			return .Vulnerability_Id_Invalid
		}
		return .None
	}
	if len(id) > 6 && id[:6] == "PYSEC-" {
		rest := id[6:]
		if len(rest) < 6 || rest[4] != '-' || !all_digits(rest[:4]) || !all_digits(rest[5:]) {
			return .Vulnerability_Id_Invalid
		}
		return .None
	}
	if len(id) == 12 && id[:3] == "GO-" {
		if id[7] != '-' || !all_digits(id[3:7]) || !all_digits(id[8:12]) {
			return .Vulnerability_Id_Invalid
		}
		return .None
	}
	return .Vulnerability_Id_Invalid
}

// ---- Compact accessors.

metadata_about :: proc "contextless" (meta: ^Lexicon_Metadata) -> string {
	return string(meta.about_bytes[:meta.about_length])
}

metadata_license :: proc "contextless" (meta: ^Lexicon_Metadata) -> string {
	return string(meta.license_bytes[:meta.license_length])
}

metadata_documentation :: proc "contextless" (meta: ^Lexicon_Metadata) -> string {
	return string(meta.documentation_bytes[:meta.documentation_length])
}

metadata_changelog :: proc "contextless" (meta: ^Lexicon_Metadata) -> string {
	return string(meta.changelog_bytes[:meta.changelog_length])
}

metadata_home :: proc "contextless" (meta: ^Lexicon_Metadata) -> string {
	return string(meta.home_bytes[:meta.home_length])
}

metadata_issues :: proc "contextless" (meta: ^Lexicon_Metadata) -> string {
	return string(meta.issues_bytes[:meta.issues_length])
}

metadata_security_contact :: proc "contextless" (meta: ^Lexicon_Metadata) -> string {
	return string(meta.security_contact_bytes[:meta.security_contact_length])
}

metadata_funding :: proc "contextless" (meta: ^Lexicon_Metadata) -> string {
	return string(meta.funding_bytes[:meta.funding_length])
}

metadata_mark :: proc "contextless" (meta: ^Lexicon_Metadata) -> string {
	return string(meta.mark_bytes[:meta.mark_length])
}

metadata_deprecated_reason :: proc "contextless" (meta: ^Lexicon_Metadata) -> string {
	return string(meta.deprecated_reason_bytes[:meta.deprecated_reason_length])
}

metadata_deprecated_successor :: proc "contextless" (meta: ^Lexicon_Metadata) -> string {
	return string(meta.deprecated_successor_bytes[:meta.deprecated_successor_length])
}

output_summary_name :: proc "contextless" (item: ^Output_Summary) -> string {
	return string(item.name_bytes[:item.name_length])
}

output_summary_about :: proc "contextless" (item: ^Output_Summary) -> string {
	return string(item.about_bytes[:item.about_length])
}

output_summary_license :: proc "contextless" (item: ^Output_Summary) -> string {
	return string(item.license_bytes[:item.license_length])
}
