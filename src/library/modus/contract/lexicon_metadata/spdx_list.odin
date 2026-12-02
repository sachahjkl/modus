// Pinned SPDX License List and recursive-descent SPDX expression checker
// (src/md/features/lexicon_metadata.md, "The fields of a lexicon").
//
// Both lists stay in strict ascending ASCII byte order for binary search.
// The evaluator and the lexicons service check licenses with zero network
// access and zero allocations.
package lexicon_metadata

// Pinned version of the SPDX License List carried by this build.
SPDX_LIST_VERSION :: "3.26"

// Known SPDX license identifiers, in strict ascending ASCII byte order.
@(rodata)
SPDX_LICENSES := [?]string {
	"0BSD",
	"AAL",
	"ADSL",
	"AFL-1.1",
	"AFL-1.2",
	"AFL-2.0",
	"AFL-2.1",
	"AFL-3.0",
	"AGPL-1.0-only",
	"AGPL-1.0-or-later",
	"AGPL-3.0-only",
	"AGPL-3.0-or-later",
	"APSL-1.0",
	"APSL-1.1",
	"APSL-1.2",
	"APSL-2.0",
	"Apache-1.0",
	"Apache-1.1",
	"Apache-2.0",
	"Artistic-1.0",
	"Artistic-1.0-Perl",
	"Artistic-1.0-cl8",
	"Artistic-2.0",
	"BSD-1-Clause",
	"BSD-2-Clause",
	"BSD-2-Clause-Patent",
	"BSD-2-Clause-Views",
	"BSD-3-Clause",
	"BSD-3-Clause-Clear",
	"BSD-3-Clause-LBNL",
	"BSD-3-Clause-No-Nuclear-License",
	"BSD-3-Clause-Open-MPI",
	"BSD-4-Clause",
	"BSD-4-Clause-UC",
	"BSL-1.0",
	"Beerware",
	"Bitstream-Vera",
	"BlueOak-1.0.0",
	"CAL-1.0",
	"CC-BY-1.0",
	"CC-BY-2.0",
	"CC-BY-2.5",
	"CC-BY-3.0",
	"CC-BY-4.0",
	"CC-BY-NC-1.0",
	"CC-BY-NC-2.0",
	"CC-BY-NC-2.5",
	"CC-BY-NC-3.0",
	"CC-BY-NC-4.0",
	"CC-BY-NC-ND-1.0",
	"CC-BY-NC-ND-2.0",
	"CC-BY-NC-ND-2.5",
	"CC-BY-NC-ND-3.0",
	"CC-BY-NC-ND-4.0",
	"CC-BY-NC-SA-1.0",
	"CC-BY-NC-SA-2.0",
	"CC-BY-NC-SA-2.5",
	"CC-BY-NC-SA-3.0",
	"CC-BY-NC-SA-4.0",
	"CC-BY-ND-1.0",
	"CC-BY-ND-2.0",
	"CC-BY-ND-2.5",
	"CC-BY-ND-3.0",
	"CC-BY-ND-4.0",
	"CC-BY-SA-1.0",
	"CC-BY-SA-2.0",
	"CC-BY-SA-2.5",
	"CC-BY-SA-3.0",
	"CC-BY-SA-4.0",
	"CC-PDDC",
	"CC0-1.0",
	"CDDL-1.0",
	"CDDL-1.1",
	"CECILL-1.0",
	"CECILL-1.1",
	"CECILL-2.0",
	"CECILL-2.1",
	"CECILL-B",
	"CECILL-C",
	"CNRI-Python",
	"CPAL-1.0",
	"CPL-1.0",
	"CPOL-1.02",
	"CUA-OPL-1.0",
	"ECL-1.0",
	"ECL-2.0",
	"EFL-1.0",
	"EFL-2.0",
	"EPL-1.0",
	"EPL-2.0",
	"EUPL-1.0",
	"EUPL-1.1",
	"EUPL-1.2",
	"FTL",
	"Fair",
	"GFDL-1.1-only",
	"GFDL-1.1-or-later",
	"GFDL-1.2-only",
	"GFDL-1.2-or-later",
	"GFDL-1.3-only",
	"GFDL-1.3-or-later",
	"GPL-1.0-only",
	"GPL-1.0-or-later",
	"GPL-2.0-only",
	"GPL-2.0-or-later",
	"GPL-3.0-only",
	"GPL-3.0-or-later",
	"HPND",
	"ICU",
	"IJG",
	"IPA",
	"IPL-1.0",
	"ISC",
	"JSON",
	"LGPL-2.0-only",
	"LGPL-2.0-or-later",
	"LGPL-2.1-only",
	"LGPL-2.1-or-later",
	"LGPL-3.0-only",
	"LGPL-3.0-or-later",
	"LPL-1.0",
	"LPL-1.02",
	"LPPL-1.2",
	"LPPL-1.3a",
	"LPPL-1.3c",
	"Libpng",
	"MIT",
	"MIT-0",
	"MIT-CMU",
	"MIT-Modern-Variant",
	"MIT-open-group",
	"MPL-1.0",
	"MPL-1.1",
	"MPL-2.0",
	"MS-PL",
	"MS-RL",
	"MirOS",
	"MulanPSL-1.0",
	"MulanPSL-2.0",
	"NASA-1.3",
	"NCSA",
	"NGPL",
	"NPL-1.0",
	"NPL-1.1",
	"NPOSL-3.0",
	"NTP",
	"ODC-By-1.0",
	"ODbL-1.0",
	"OFL-1.0",
	"OFL-1.1",
	"OFL-1.1-RFN",
	"OFL-1.1-no-RFN",
	"OGTSL",
	"OLDAP-2.8",
	"OSL-1.0",
	"OSL-2.0",
	"OSL-2.1",
	"OSL-3.0",
	"OpenSSL",
	"PDDL-1.0",
	"PHP-3.0",
	"PHP-3.01",
	"PostgreSQL",
	"Python-2.0",
	"QPL-1.0",
	"RPL-1.1",
	"RPL-1.5",
	"RPSL-1.0",
	"RSCPL",
	"Ruby",
	"SGI-B-2.0",
	"SISSL",
	"SMLNJ",
	"SPL-1.0",
	"SimPL-2.0",
	"Sleepycat",
	"Spencer-94",
	"UCL-1.0",
	"UPL-1.0",
	"Unicode-3.0",
	"Unicode-DFS-2015",
	"Unicode-DFS-2016",
	"Unlicense",
	"VSL-1.0",
	"W3C",
	"WTFPL",
	"Watcom-1.0",
	"X11",
	"XFree86-1.1",
	"Xnet",
	"ZPL-2.0",
	"ZPL-2.1",
	"Zlib",
	"blessing",
	"bzip2-1.0.6",
	"curl",
	"libpng-2.0",
	"libtiff",
	"xpp",
	"zlib-acknowledgement",
}

// Known SPDX license exceptions, in strict ascending ASCII byte order.
@(rodata)
SPDX_EXCEPTIONS := [?]string {
	"389-exception",
	"Autoconf-exception-2.0",
	"Autoconf-exception-3.0",
	"Autoconf-exception-generic",
	"Autoconf-exception-generic-3.0",
	"Autoconf-exception-macro",
	"Bison-exception-2.2",
	"Bootloader-exception",
	"CLISP-exception-2.0",
	"Classpath-exception-2.0",
	"DigiRule-FOSS-exception",
	"FLTK-exception",
	"Font-exception-2.0",
	"Freetype-exception",
	"GCC-exception-2.0",
	"GCC-exception-3.1",
	"GNAT-exception",
	"GNU-javamail-exception",
	"GStreamer-exception-2005",
	"GStreamer-exception-2008",
	"LLVM-exception",
	"LZMA-exception",
	"Libtool-exception",
	"Linux-syscall-note",
	"OCCT-exception-1.0",
	"OCaml-LGPL-linking-exception",
	"OpenVPN-openssl-exception",
	"PS-or-PDF-font-exception-20170817",
	"Qwt-exception-1.0",
	"SHL-2.0",
	"SHL-2.1",
	"Swift-exception",
	"Universal-FOSS-exception-1.0",
	"WxWindows-exception-3.1",
	"eCos-exception-2.0",
	"freertos-exception-2.0",
	"gnu-javamail-exception",
	"i2p-gpl-java-exception",
	"mif-exception",
	"u-boot-exception-2.0",
}

@(private = "file")
sorted_contains :: proc "contextless" (list: []string, target: string) -> bool {
	lo, hi := 0, len(list)
	for lo < hi {
		mid := lo + (hi - lo) / 2
		item := list[mid]
		if item == target {
			return true
		}
		if item < target {
			lo = mid + 1
		} else {
			hi = mid
		}
	}
	return false
}

// spdx_license_known reports whether identifier is on the pinned SPDX License List.
spdx_license_known :: proc "contextless" (identifier: string) -> bool {
	return sorted_contains(SPDX_LICENSES[:], identifier)
}

// spdx_exception_known reports whether identifier is on the pinned SPDX Exceptions list.
spdx_exception_known :: proc "contextless" (identifier: string) -> bool {
	return sorted_contains(SPDX_EXCEPTIONS[:], identifier)
}

// spdx_license_ref_name extracts `<name>` from `LicenseRef-<name>` when valid.
// `<name>` holds at least one ASCII letter, digit, `.`, or `-` and never `..`.
spdx_license_ref_name :: proc "contextless" (token: string) -> (name: string, ok: bool) {
	PREFIX :: "LicenseRef-"
	if len(token) <= len(PREFIX) || token[:len(PREFIX)] != PREFIX {
		return "", false
	}
	rest := token[len(PREFIX):]
	for index in 0 ..< len(rest) {
		ch := rest[index]
		valid := (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z') || (ch >= '0' && ch <= '9') || ch == '.' || ch == '-'
		if !valid {
			return "", false
		}
		if ch == '.' && index + 1 < len(rest) && rest[index + 1] == '.' {
			return "", false
		}
	}
	return rest, true
}

@(private = "file")
Spdx_Token_Kind :: enum u8 {
	End,
	LParen,
	RParen,
	Or,
	And,
	With,
	Identifier,
	Invalid,
}

@(private = "file")
Spdx_Token :: struct {
	kind: Spdx_Token_Kind,
	text: string,
}

@(private = "file")
Spdx_Parser :: struct {
	input:        string,
	offset:       int,
	current:      Spdx_Token,
	depth:        int,
	on_ref_data:  rawptr,
	on_ref:       proc "contextless" (data: rawptr, ref_name: string) -> bool,
	ref_stopped:  bool,
}

@(private = "file")
SPDX_DEPTH_LIMIT :: 32

@(private = "file")
spdx_is_id_byte :: proc "contextless" (ch: u8) -> bool {
	return (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z') || (ch >= '0' && ch <= '9') || ch == '-' || ch == '.' || ch == '+'
}

@(private = "file")
spdx_next :: proc "contextless" (p: ^Spdx_Parser) {
	for p.offset < len(p.input) && p.input[p.offset] == ' ' {
		p.offset += 1
	}
	if p.offset >= len(p.input) {
		p.current = {kind = .End}
		return
	}
	ch := p.input[p.offset]
	if ch == '(' {
		p.offset += 1
		p.current = {kind = .LParen, text = "("}
		return
	}
	if ch == ')' {
		p.offset += 1
		p.current = {kind = .RParen, text = ")"}
		return
	}
	if !spdx_is_id_byte(ch) {
		p.current = {kind = .Invalid}
		return
	}
	start := p.offset
	for p.offset < len(p.input) && spdx_is_id_byte(p.input[p.offset]) {
		p.offset += 1
	}
	word := p.input[start:p.offset]
	switch word {
	case "OR":
		p.current = {kind = .Or, text = word}
	case "AND":
		p.current = {kind = .And, text = word}
	case "WITH":
		p.current = {kind = .With, text = word}
	case:
		p.current = {kind = .Identifier, text = word}
	}
}

@(private = "file")
spdx_parse_or :: proc "contextless" (p: ^Spdx_Parser) -> Metadata_Refusal {
	if refusal := spdx_parse_and(p); refusal != .None {
		return refusal
	}
	for p.current.kind == .Or {
		spdx_next(p)
		if refusal := spdx_parse_and(p); refusal != .None {
			return refusal
		}
	}
	return .None
}

@(private = "file")
spdx_parse_and :: proc "contextless" (p: ^Spdx_Parser) -> Metadata_Refusal {
	if refusal := spdx_parse_atom(p); refusal != .None {
		return refusal
	}
	for p.current.kind == .And {
		spdx_next(p)
		if refusal := spdx_parse_atom(p); refusal != .None {
			return refusal
		}
	}
	return .None
}

@(private = "file")
spdx_parse_atom :: proc "contextless" (p: ^Spdx_Parser) -> Metadata_Refusal {
	if p.current.kind == .LParen {
		if p.depth >= SPDX_DEPTH_LIMIT {
			return .License_Malformed
		}
		p.depth += 1
		spdx_next(p)
		if refusal := spdx_parse_or(p); refusal != .None {
			return refusal
		}
		if p.current.kind != .RParen {
			return .License_Malformed
		}
		p.depth -= 1
		spdx_next(p)
		return .None
	}
	if p.current.kind != .Identifier {
		return .License_Malformed
	}
	token := p.current.text
	if token == "NOASSERTION" || token == "NONE" {
		return .License_Disallowed
	}
	// A '+' suffix is allowed only at the very end of a standard license identifier.
	has_plus := false
	base := token
	for index in 0 ..< len(token) {
		if token[index] == '+' {
			if index != len(token) - 1 || len(token) == 1 {
				return .License_Malformed
			}
			has_plus = true
			base = token[:len(token) - 1]
		}
	}
	if ref_name, is_ref := spdx_license_ref_name(base); is_ref {
		if has_plus {
			return .License_Malformed
		}
		if p.on_ref != nil && !p.ref_stopped {
			if !p.on_ref(p.on_ref_data, ref_name) {
				p.ref_stopped = true
			}
		}
	} else if len(base) >= len("LicenseRef-") && base[:len("LicenseRef-")] == "LicenseRef-" {
		return .License_Malformed
	} else if !spdx_license_known(base) {
		return .Unknown_License
	}
	spdx_next(p)
	if p.current.kind == .With {
		spdx_next(p)
		if p.current.kind != .Identifier {
			return .License_Malformed
		}
		exception := p.current.text
		for index in 0 ..< len(exception) {
			if exception[index] == '+' {
				return .License_Malformed
			}
		}
		if !spdx_exception_known(exception) {
			return .Unknown_License
		}
		spdx_next(p)
	}
	return .None
}

// spdx_validate parses and validates an SPDX license expression against the
// pinned SPDX License List and Exceptions. NOASSERTION and NONE are refused.
spdx_validate :: proc "contextless" (expression: string) -> Metadata_Refusal {
	return spdx_validate_with_refs(expression, nil, nil)
}

// spdx_validate_with_refs validates expression and invokes on_ref for each
// LicenseRef-<name> encountered, passing `<name>` so a tree reader can verify
// that `LICENSES/LicenseRef-<name>.txt` exists.
spdx_validate_with_refs :: proc "contextless" (
	expression: string,
	data: rawptr,
	on_ref: proc "contextless" (data: rawptr, ref_name: string) -> bool,
) -> Metadata_Refusal {
	if len(expression) == 0 || len(expression) > LICENSE_BYTES_MOST {
		return .License_Malformed
	}
	// Reject tabs, newlines, or leading/trailing spaces so canonical expressions stay clean.
	for index in 0 ..< len(expression) {
		ch := expression[index]
		if ch < 0x20 || ch > 0x7E {
			return .License_Malformed
		}
	}
	if expression[0] == ' ' || expression[len(expression) - 1] == ' ' {
		return .License_Malformed
	}
	p := Spdx_Parser{
		input       = expression,
		on_ref_data = data,
		on_ref      = on_ref,
	}
	spdx_next(&p)
	if refusal := spdx_parse_or(&p); refusal != .None {
		return refusal
	}
	if p.current.kind != .End {
		return .License_Malformed
	}
	return .None
}
