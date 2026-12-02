// The software bill of materials of modus: a CycloneDX 1.6 document computed
// from the records that pin each dependency
// (src/md/infrastructure/software_bill_of_materials.md).
package sbom

import "core:crypto/hash"
import "core:encoding/base64"
import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "modus:contract/blake3"
import "modus:contract/release"
import "modustool:build"
import "modustool:checks"
import "modustool:foundation"
import "modustool:lex_cli"

// The formats of the document. A second format is a new member.
Sbom_Format :: enum u8 {
	Cyclonedx = 1, // CycloneDX 1.6 in JSON.
}

// The kinds of a component that CycloneDX 1.6 names and this document uses.
Component_Type :: enum u8 {
	Application      = 1,
	Library          = 2,
	Firmware         = 3,
	File             = 4,
	Data             = 5,
	Operating_System = 6,
}

@(rodata)
COMPONENT_TYPE_NAMES := [Component_Type]string {
	.Application      = "application",
	.Library          = "library",
	.Firmware         = "firmware",
	.File             = "file",
	.Data             = "data",
	.Operating_System = "operating-system",
}

// What the bytes of a hash are.
Hash_Coverage :: enum u8 {
	None       = 0, // The component has no hash of this algorithm.
	File       = 1, // The bytes at the address, or of the file of the place.
	Nix_Output = 2, // The output of a fetch as Nix checks it: a Nix archive, a patch after its normalization.
	Listing    = 3, // The listing of a folder of the repository.
	Tree       = 4, // The tree hash of modus.
}

@(rodata)
HASH_COVERAGE_NAMES := [Hash_Coverage]string {
	.None       = "",
	.File       = "file",
	.Nix_Output = "nix_output",
	.Listing    = "listing",
	.Tree       = "tree",
}

// Where an entry of the list of the flake comes from: the key of its
// reference, so that a fetched source and a package of one name stay two
// components.
Flake_Entry_Origin :: enum u8 {
	Source  = 1, // A fetch of flake.nix.
	Package = 2, // A package of Nixpkgs.
}

@(rodata)
FLAKE_ENTRY_ORIGIN_NAMES := [Flake_Entry_Origin]string {
	.Source  = "source",
	.Package = "package",
}

// One component of the document.
Component :: struct {
	reference:   string, // The bom-ref: unique in the document.
	type:        Component_Type,
	name:        string,
	version:     string, // "" for a copy, which has no version of its own.
	description: string,
	purl:        string,
	address:     string, // Where the bytes come from; "" for a copy.
	license:     string, // An SPDX expression.
	sha256:      string, // 64 hexadecimal digits.
	sha256_of:   Hash_Coverage,
	blake3:      string, // 64 hexadecimal digits, or "".
	blake3_of:   Hash_Coverage,
	depends_on:  []string, // References, sorted.
	needs_row:   bool, // Its license comes from a row of Build inputs.
}

// The records that the document is computed from: the files of the
// repository and the list of the flake, read by sbom_records_read, or the
// records of a test.
Records :: struct {
	flake_lock:       string, // The text of flake.lock.
	flake_components: string, // The JSON list that flake.nix writes; "" when the environment has none.
	credits:          string, // The text of docs/CREDITS.md.
	pins:             string, // The JSON projection of pins.lex; "" when the repository has none.
	release_number:   string,
	modus_about:      string, // The about sentence of root lexicon.lex.
	modus_license:    string, // The SPDX identifier of lexicon.lex (cross-checked against LICENSE).
	place_hashes:     proc(place: string) -> (sha256, blake3: string, coverage: Hash_Coverage, problem: string),
}

// A whole document before it is written.
Sbom :: struct {
	root:       Component,
	components: []Component,
}

SBOM_COMPONENTS_VARIABLE :: "MODUS_SBOM_COMPONENTS"
SBOM_CHECK_OUTPUT :: foundation.BUILD_FOLDER + "/sbom.cdx.json"
PINS_FILE :: "pins.lex"
FLAKE_LOCK_FILE :: "flake.lock"
LICENSE_FILE :: "LICENSE"

// The start of the address of a repository on GitHub.
GITHUB_ADDRESS_START :: "https://github.com/"

// The start of a Nix hash of SHA-256 in the SRI form.
SRI_SHA256_START :: "sha256-"

// Format property: a SHA-256 or a BLAKE3 hash in hexadecimal.
HASH_HEXADECIMAL_DIGITS :: 64

// ---- The records.

// sbom_records_read reads the records of the repository and of the
// environment.
sbom_records_read :: proc() -> (records: Records, problems: []string) {
	found := make([dynamic]string, context.temp_allocator)
	records.release_number = release.RELEASE_NUMBER
	records.place_hashes = place_hashes_of_repository
	if text, ok := foundation.read_text_file_quiet(FLAKE_LOCK_FILE); ok {
		records.flake_lock = text
	} else {
		append(&found, fmt.tprintf("%s was not read", FLAKE_LOCK_FILE))
	}
	if text, ok := foundation.read_text_file_quiet(checks.CREDITS_FILE); ok {
		records.credits = text
	} else {
		append(&found, fmt.tprintf("%s was not read", checks.CREDITS_FILE))
	}
	if text, ok := foundation.read_text_file_quiet(LICENSE_FILE); ok {
		lines := foundation.lines_of_text(text)
		if len(lines) > 0 {
			records.modus_license = build.reuse_spdx_of_record_words(lines[0])
		}
		if records.modus_license == "" {
			append(&found, fmt.tprintf("the license of modus was not found: line 1 of %s names no license that the tool translates", LICENSE_FILE))
		}
	} else {
		append(&found, fmt.tprintf("%s was not read", LICENSE_FILE))
	}
	if lex_about, lex_license, lex_ok := root_lexicon_about_and_license(); lex_ok {
		records.modus_about = lex_about
		if records.modus_license != "" && lex_license != records.modus_license {
			append(&found, fmt.tprintf("lexicon.lex gives license %q, while %s gives %q", lex_license, LICENSE_FILE, records.modus_license))
		} else if records.modus_license == "" {
			records.modus_license = lex_license
		}
	}
	list_path := os.get_env(SBOM_COMPONENTS_VARIABLE, context.temp_allocator)
	if list_path == "" {
		append(&found, fmt.tprintf("the list of the flake was not read: %s is not set; run the command in nix develop", SBOM_COMPONENTS_VARIABLE))
	} else if text, ok := foundation.read_text_file_quiet(list_path); ok {
		records.flake_components = text
	} else {
		append(&found, fmt.tprintf("the list of the flake was not read: %s names %s, which does not open", SBOM_COMPONENTS_VARIABLE, list_path))
	}
	if os.exists(PINS_FILE) {
		text, problem := lex_cli.lex_eval_text(PINS_FILE, .Json, context.temp_allocator)
		if problem != "" {
			append(&found, problem)
		}
		records.pins = text
	}
	return records, found[:]
}

// place_hashes_of_repository gives the SHA-256 and the BLAKE3 hash of a
// place of the repository: the bytes of a file, or the listing of a folder
// (each file under it in the byte order of its path from the folder: the
// path, a byte 0, the size in decimal, a byte 0, the bytes).
place_hashes_of_repository :: proc(place: string) -> (sha256, blake3_hash: string, coverage: Hash_Coverage, problem: string) {
	info, error := os.stat(place, context.temp_allocator)
	if error != nil {
		return "", "", .None, fmt.tprintf("the place %s was not read: %v", place, error)
	}
	bytes: []u8
	if info.type == .Directory {
		files := make([dynamic]string, context.temp_allocator)
		if !files_under(place, "", &files) {
			return "", "", .None, fmt.tprintf("the folder %s was not listed", place)
		}
		slice.sort(files[:])
		listing := strings.builder_make(context.temp_allocator)
		for relative in files {
			content, read_error := os.read_entire_file(foundation.join(place, "/", relative), context.temp_allocator)
			if read_error != nil {
				return "", "", .None, fmt.tprintf("the file %s/%s was not read: %v", place, relative, read_error)
			}
			strings.write_string(&listing, relative)
			strings.write_byte(&listing, 0)
			strings.write_int(&listing, len(content))
			strings.write_byte(&listing, 0)
			strings.write_bytes(&listing, content)
		}
		bytes = listing.buf[:]
		coverage = .Listing
	} else {
		read_error: os.Error
		bytes, read_error = os.read_entire_file(place, context.temp_allocator)
		if read_error != nil {
			return "", "", .None, fmt.tprintf("the file %s was not read: %v", place, read_error)
		}
		coverage = .File
	}
	return hash_hexadecimal(hash.hash_bytes(.SHA256, bytes, context.temp_allocator)), hash_hexadecimal(blake3_bytes(bytes)), coverage, ""
}

@(private = "file")
blake3_bytes :: proc(bytes: []u8) -> []u8 {
	digest := new(blake3.Hash, context.temp_allocator)
	digest^ = blake3.hash(bytes)
	return digest[:]
}

@(private = "file")
files_under :: proc(folder, relative: string, files: ^[dynamic]string) -> bool {
	path := relative == "" ? folder : foundation.join(folder, "/", relative)
	entries, error := os.read_all_directory_by_path(path, context.temp_allocator)
	if error != nil {
		return false
	}
	for entry in entries {
		child := relative == "" ? entry.name : foundation.join(relative, "/", entry.name)
		if entry.type == .Directory {
			files_under(folder, child, files) or_return
		} else {
			append(files, child)
		}
	}
	return true
}

hash_hexadecimal :: proc(bytes: []u8) -> string {
	hexadecimal_digits := "0123456789abcdef"
	builder := strings.builder_make(context.temp_allocator)
	for byte_value in bytes {
		strings.write_byte(&builder, hexadecimal_digits[byte_value >> 4])
		strings.write_byte(&builder, hexadecimal_digits[byte_value & 0x0F])
	}
	return strings.to_string(builder)
}

// sri_sha256_hexadecimal gives the hexadecimal digits of a Nix hash in the
// SRI form "sha256-<base64>".
sri_sha256_hexadecimal :: proc(sri: string) -> (hexadecimal: string, ok: bool) {
	if !strings.has_prefix(sri, SRI_SHA256_START) {
		return "", false
	}
	decoded, error := base64.decode(sri[len(SRI_SHA256_START):], allocator = context.temp_allocator)
	if error != nil || len(decoded) * 2 != HASH_HEXADECIMAL_DIGITS {
		return "", false
	}
	return hash_hexadecimal(decoded), true
}

@(private = "file")
is_hexadecimal_hash :: proc(text: string) -> bool {
	if len(text) != HASH_HEXADECIMAL_DIGITS {
		return false
	}
	for character in transmute([]u8)text {
		if !((character >= '0' && character <= '9') || (character >= 'a' && character <= 'f')) {
			return false
		}
	}
	return true
}

// ---- The purl.

// purl_encode percent-encodes each byte that is not unreserved in an
// address (RFC 3986), as the purl specification asks of a part.
purl_encode :: proc(text: string) -> string {
	hexadecimal_digits := "0123456789ABCDEF"
	builder := strings.builder_make(context.temp_allocator)
	for character in transmute([]u8)text {
		unreserved := (character >= 'a' && character <= 'z') || (character >= 'A' && character <= 'Z') || (character >= '0' && character <= '9') || character == '-' || character == '.' || character == '_' || character == '~'
		if unreserved {
			strings.write_byte(&builder, character)
		} else {
			strings.write_byte(&builder, '%')
			strings.write_byte(&builder, hexadecimal_digits[character >> 4])
			strings.write_byte(&builder, hexadecimal_digits[character & 0x0F])
		}
	}
	return strings.to_string(builder)
}

@(private = "file")
purl_of_github :: proc(owner, repository, revision: string) -> string {
	return fmt.tprintf("pkg:github/%s/%s@%s", purl_encode(strings.to_lower(owner, context.temp_allocator)), purl_encode(strings.to_lower(repository, context.temp_allocator)), purl_encode(strings.trim_prefix(revision, "refs/tags/")))
}

@(private = "file")
purl_of_download :: proc(name, version, address: string) -> string {
	return fmt.tprintf("pkg:generic/%s@%s?download_url=%s", purl_encode(name), purl_encode(version), purl_encode(address))
}

// ---- The JSON of a record.

@(private = "file")
json_text_field :: proc(object: json.Object, key: string) -> (text: string, ok: bool) {
	value, found := object[key]
	if !found {
		return "", false
	}
	text, ok = value.(json.String)
	return
}

@(private = "file")
sorted_keys :: proc(object: json.Object) -> []string {
	keys := make([dynamic]string, context.temp_allocator)
	for key in object {
		append(&keys, key)
	}
	slice.sort(keys[:])
	return keys[:]
}

// ---- The components of each record.

// flake_lock_components gives a component for each node of flake.lock but
// its root, and the references that the root depends on.
flake_lock_components :: proc(text: string, components: ^[dynamic]Component, problems: ^[dynamic]string) -> (root_inputs: []string) {
	parsed, parse_error := json.parse_string(text, allocator = context.temp_allocator)
	if parse_error != nil {
		append(problems, fmt.tprintf("%s was not read: it is not JSON (%v)", FLAKE_LOCK_FILE, parse_error))
		return nil
	}
	lock, lock_ok := parsed.(json.Object)
	// A missing field of a map gives the zero value, which each test refuses.
	root_name, root_ok := json_text_field(lock, "root")
	nodes, nodes_ok := lock["nodes"].(json.Object)
	if !lock_ok || !root_ok || !nodes_ok {
		append(problems, fmt.tprintf("%s was not read: it has no fields root and nodes", FLAKE_LOCK_FILE))
		return nil
	}
	for name in sorted_keys(nodes) {
		if name == root_name {
			continue
		}
		node, _ := nodes[name].(json.Object)
		locked, locked_ok := node["locked"].(json.Object)
		if !locked_ok {
			append(problems, fmt.tprintf("the input %s of %s was not read: it has no locked state", name, FLAKE_LOCK_FILE))
			continue
		}
		type_name, _ := json_text_field(locked, "type")
		revision, has_revision := json_text_field(locked, "rev")
		nix_hash, has_hash := json_text_field(locked, "narHash")
		component := Component {
			reference = fmt.tprintf("flake:%s", name),
			type      = .Library,
			name      = name,
			version   = revision,
			needs_row = true,
			sha256_of = .Nix_Output,
		}
		if !has_revision {
			append(problems, fmt.tprintf("the input %s of %s has no commit (rev)", name, FLAKE_LOCK_FILE))
			continue
		}
		sha256, sha_ok := sri_sha256_hexadecimal(nix_hash)
		if !has_hash || !sha_ok {
			append(problems, fmt.tprintf("the input %s of %s has no hash: its narHash is not a SHA-256 in the SRI form", name, FLAKE_LOCK_FILE))
			continue
		}
		component.sha256 = sha256
		switch type_name {
		case "github":
			owner, _ := json_text_field(locked, "owner")
			repository, _ := json_text_field(locked, "repo")
			component.purl = purl_of_github(owner, repository, revision)
			component.address = fmt.tprintf("%s%s/%s", GITHUB_ADDRESS_START, owner, repository)
		case "tarball":
			address, _ := json_text_field(locked, "url")
			component.purl = purl_of_download(name, revision, address)
			component.address = address
		case:
			append(problems, fmt.tprintf("the input %s of %s was not read: the tool knows the types github and tarball, not %q", name, FLAKE_LOCK_FILE, type_name))
			continue
		}
		component.depends_on = flake_lock_inputs(nodes, root_name, node, problems)
		append(components, component)
	}
	root_node, _ := nodes[root_name].(json.Object)
	return flake_lock_inputs(nodes, root_name, root_node, problems)
}

// flake_lock_inputs gives the references of the inputs of a node. An input
// is the name of a node, or a "follows" path of input names from the root.
@(private = "file")
flake_lock_inputs :: proc(nodes: json.Object, root_name: string, node: json.Object, problems: ^[dynamic]string) -> []string {
	references := make([dynamic]string, context.temp_allocator)
	inputs, has_inputs := node["inputs"].(json.Object)
	if !has_inputs {
		return nil
	}
	for input_name in sorted_keys(inputs) {
		target, resolved := flake_lock_resolve(nodes, root_name, inputs[input_name], 0)
		if !resolved {
			append(problems, fmt.tprintf("the input %s in %s names no node", input_name, FLAKE_LOCK_FILE))
			continue
		}
		reference := fmt.tprintf("flake:%s", target)
		if !slice.contains(references[:], reference) {
			append(&references, reference)
		}
	}
	slice.sort(references[:])
	return references[:]
}

// Format property: a "follows" path longer than the nodes of a lock file
// is a cycle.
@(private = "file")
flake_lock_resolve :: proc(nodes: json.Object, root_name: string, input: json.Value, depth: int) -> (target: string, ok: bool) {
	if depth > len(nodes) {
		return "", false
	}
	#partial switch value in input {
	case json.String:
		_, exists := nodes[value]
		return value, exists
	case json.Array:
		current := root_name
		for segment in value {
			segment_name, is_text := segment.(json.String)
			current_node, node_ok := nodes[current].(json.Object)
			if !is_text || !node_ok {
				return "", false
			}
			inputs, inputs_ok := current_node["inputs"].(json.Object)
			if !inputs_ok {
				return "", false
			}
			current = flake_lock_resolve(nodes, root_name, inputs[segment_name], depth + 1) or_return
		}
		return current, true
	}
	return "", false
}

// flake_list_components gives a component for each entry of the list that
// flake.nix writes.
flake_list_components :: proc(text: string, components: ^[dynamic]Component, problems: ^[dynamic]string) {
	parsed, parse_error := json.parse_string(text, allocator = context.temp_allocator)
	entries, is_list := parsed.(json.Array)
	if parse_error != nil || !is_list {
		append(problems, fmt.tprintf("the list of the flake (%s) was not read: it is not a JSON list", SBOM_COMPONENTS_VARIABLE))
		return
	}
	first := len(components)
	names_of_dependencies := make([dynamic][]string, context.temp_allocator)
	for value, index in entries {
		entry, is_object := value.(json.Object)
		name, has_name := json_text_field(entry, "name")
		if !is_object || !has_name || name == "" {
			append(problems, fmt.tprintf("the entry %d of the list of the flake has no name", index + 1))
			continue
		}
		type_name, _ := json_text_field(entry, "type")
		origin_name, _ := json_text_field(entry, "origin")
		coverage_name, _ := json_text_field(entry, "sha256_of")
		component_type, type_ok := member_of_name(COMPONENT_TYPE_NAMES, type_name)
		origin, origin_ok := member_of_name(FLAKE_ENTRY_ORIGIN_NAMES, origin_name)
		coverage, coverage_ok := member_of_name(HASH_COVERAGE_NAMES, coverage_name)
		switch {
		case !type_ok:
			append(problems, fmt.tprintf("the component %s of the list of the flake has the type %q, which CycloneDX does not name here", name, type_name))
			continue
		case !origin_ok:
			append(problems, fmt.tprintf("the component %s of the list of the flake has the origin %q, not source or package", name, origin_name))
			continue
		case !coverage_ok || (coverage != .File && coverage != .Nix_Output):
			append(problems, fmt.tprintf("the component %s of the list of the flake says that its hash covers %q, not file or nix_output", name, coverage_name))
			continue
		}
		version, _ := json_text_field(entry, "version")
		address, _ := json_text_field(entry, "address")
		license, _ := json_text_field(entry, "license")
		sha256, _ := json_text_field(entry, "sha256")
		component := Component {
			reference = fmt.tprintf("%s:%s", FLAKE_ENTRY_ORIGIN_NAMES[origin], name),
			type      = component_type,
			name      = name,
			version   = version,
			address   = address,
			license   = license,
			needs_row = license == "",
			sha256    = sha256,
			sha256_of = coverage,
		}
		if !is_hexadecimal_hash(sha256) {
			append(problems, fmt.tprintf("the component %s of the list of the flake has no hash: its sha256 is not %d hexadecimal digits", name, HASH_HEXADECIMAL_DIGITS))
			continue
		}
		if version == "" {
			append(problems, fmt.tprintf("the component %s of the list of the flake has no version", name))
			continue
		}
		if address == "" || strings.has_prefix(address, "mirror://") {
			append(problems, fmt.tprintf("the component %s of the list of the flake has no address that a reader opens (%q)", name, address))
			continue
		}
		if github, is_github := entry["github"].(json.Object); is_github {
			owner, _ := json_text_field(github, "owner")
			repository, _ := json_text_field(github, "repo")
			revision, _ := json_text_field(github, "rev")
			component.purl = purl_of_github(owner, repository, revision)
		} else {
			component.purl = purl_of_download(name, version, address)
		}
		dependency_names := make([dynamic]string, context.temp_allocator)
		if depends, has_depends := entry["depends_on"].(json.Array); has_depends {
			for dependency in depends {
				if dependency_name, is_text := dependency.(json.String); is_text {
					append(&dependency_names, dependency_name)
				}
			}
		}
		append(components, component)
		append(&names_of_dependencies, dependency_names[:])
	}
	// A dependency names an entry of the list by its name: exactly one entry.
	for &component, index in components[first:] {
		references := make([dynamic]string, context.temp_allocator)
		for dependency_name in names_of_dependencies[index] {
			found := ""
			count := 0
			for other in components[first:] {
				if other.name == dependency_name {
					found = other.reference
					count += 1
				}
			}
			if count != 1 {
				append(problems, fmt.tprintf("the component %s of the list of the flake depends on %s, which names %d components, not one", component.name, dependency_name, count))
				continue
			}
			append(&references, found)
		}
		slice.sort(references[:])
		component.depends_on = references[:]
	}
}

// member_of_name gives the member whose name is name: the border of a word
// of the list of the flake. An unknown name is refused.
@(private = "file")
member_of_name :: proc(names: [$Enum]string, name: string) -> (member: Enum, ok: bool) {
	for member_name, candidate in names {
		if member_name == name && member_name != "" {
			return candidate, true
		}
	}
	return {}, false
}

// copy_components gives a component for each row of Reused code whose
// place is a path of the repository. A place that is an import path of the
// compiler (base:, core:) is a part of the component odin.
copy_components :: proc(credits: checks.Credits_Document, place_hashes: proc(place: string) -> (string, string, Hash_Coverage, string), components: ^[dynamic]Component, problems: ^[dynamic]string) {
	for row in credits.reused {
		if strings.contains(row.place, ":") {
			continue
		}
		sha256, blake3_hash, coverage, problem := place_hashes(row.place)
		if problem != "" {
			append(problems, fmt.tprintf("the copy %s of %s has no hash: %s", row.place, checks.CREDITS_FILE, problem))
			continue
		}
		append(components, Component {
			reference   = fmt.tprintf("copy:%s", row.place),
			type        = coverage == .Listing ? .Library : .File,
			name        = row.place,
			description = row.work,
			purl        = fmt.tprintf("pkg:generic/%s?checksum=sha256:%s", purl_encode(foundation.text_slug(row.upstream)), sha256),
			license     = row.license,
			sha256      = sha256,
			sha256_of   = coverage,
			blake3      = blake3_hash,
			blake3_of   = coverage,
		})
	}
}

// pin_components gives a component for each pin of the JSON projection of
// pins.lex.
pin_components :: proc(text: string, components: ^[dynamic]Component, problems: ^[dynamic]string) {
	parsed, parse_error := json.parse_string(text, allocator = context.temp_allocator)
	pins, is_object := parsed.(json.Object)
	if parse_error != nil || !is_object {
		append(problems, fmt.tprintf("%s was not read: its value is not a record", PINS_FILE))
		return
	}
	for name in sorted_keys(pins) {
		pin, pin_ok := pins[name].(json.Object)
		if !pin_ok {
			append(problems, fmt.tprintf("the pin %s of %s is not a record", name, PINS_FILE))
			continue
		}
		address, has_address := json_text_field(pin, "address")
		commit, has_commit := json_text_field(pin, "commit")
		nix_hash, _ := json_text_field(pin, "nix_archive_hash")
		tree_object, has_tree := pin["tree"].(json.Object)
		tree_text, tree_ok := json_text_field(tree_object, "$hash")
		sha256, sha_ok := sri_sha256_hexadecimal(nix_hash)
		switch {
		case !has_address:
			append(problems, fmt.tprintf("the pin %s of %s has no field address", name, PINS_FILE))
			continue
		case !has_commit:
			append(problems, fmt.tprintf("the pin %s of %s has no field commit", name, PINS_FILE))
			continue
		case !sha_ok:
			append(problems, fmt.tprintf("the pin %s of %s has no hash: its nix_archive_hash is not a SHA-256 in the SRI form", name, PINS_FILE))
			continue
		case !has_tree || !tree_ok || !strings.has_prefix(tree_text, "blake3:"):
			append(problems, fmt.tprintf("the pin %s of %s has no field tree with a hash", name, PINS_FILE))
			continue
		}
		purl := fmt.tprintf("pkg:generic/%s@%s?vcs_url=%s", purl_encode(name), purl_encode(commit), purl_encode(fmt.tprintf("git+%s@%s", address, commit)))
		if strings.has_prefix(address, GITHUB_ADDRESS_START) {
			parts := strings.split(strings.trim_suffix(address[len(GITHUB_ADDRESS_START):], ".git"), "/", context.temp_allocator)
			if len(parts) == 2 {
				purl = purl_of_github(parts[0], parts[1], commit)
			}
		}
		append(components, Component {
			reference = fmt.tprintf("pin:%s", name),
			type      = .Library,
			name      = name,
			version   = commit,
			purl      = purl,
			address   = address,
			needs_row = true,
			sha256    = sha256,
			sha256_of = .Nix_Output,
			blake3    = tree_text[len("blake3:"):],
			blake3_of = .Tree,
		})
	}
}

// ---- The document.

// sbom_collect computes the document from the records, and gives each
// fault of a record as a sentence.
sbom_collect :: proc(records: Records) -> (document: Sbom, problems: []string) {
	found := make([dynamic]string, context.temp_allocator)
	components := make([dynamic]Component, context.temp_allocator)
	root_references := make([dynamic]string, context.temp_allocator)

	append(&root_references, ..flake_lock_components(records.flake_lock, &components, &found))
	list_first := len(components)
	if records.flake_components != "" {
		flake_list_components(records.flake_components, &components, &found)
	} else {
		append(&found, fmt.tprintf("the list of the flake is empty: %s gives no component", SBOM_COMPONENTS_VARIABLE))
	}
	credits_problems := make([dynamic]string, context.temp_allocator)
	credits := checks.credits_parse(records.credits, &credits_problems)
	for problem in credits_problems {
		append(&found, problem)
	}
	copy_components(credits, records.place_hashes, &components, &found)
	if records.pins != "" {
		pin_components(records.pins, &components, &found)
	}
	for component in components[list_first:] {
		append(&root_references, component.reference)
	}

	// A license comes from one record: a row of Build inputs for each
	// component whose own record gives none, and no row for the others.
	for &component in components {
		if !component.needs_row {
			continue
		}
		for row in credits.build_inputs {
			if row.input == component.name {
				component.license = row.license
			}
		}
		if component.license == "" {
			append(&found, fmt.tprintf("the component %s has no license: its record gives none, and %s, section Build inputs, has no row for it", component.name, checks.CREDITS_FILE))
		}
	}
	for row in credits.build_inputs {
		users := 0
		for component in components {
			if component.needs_row && component.name == row.input {
				users += 1
			}
		}
		switch users {
		case 0:
			append(&found, fmt.tprintf("%s:%d: the row of Build inputs %s names no component whose record lacks a license", checks.CREDITS_FILE, row.line, row.input))
		case 1:
		case:
			append(&found, fmt.tprintf("%s:%d: the row of Build inputs %s names %d components; a name must name one", checks.CREDITS_FILE, row.line, row.input, users))
		}
	}

	slice.sort_by(components[:], proc(a, b: Component) -> bool {
		return a.reference < b.reference
	})
	for index in 1 ..< max(len(components), 1) {
		if components[index].reference == components[index - 1].reference {
			append(&found, fmt.tprintf("two components have the reference %s", components[index].reference))
		}
	}
	// The readers above refuse each hole of their record; this is the last
	// guard of the rule that no component is written with one.
	for component in components {
		if component.purl == "" {
			append(&found, fmt.tprintf("the component %s has no purl", component.name))
		}
		if !is_hexadecimal_hash(component.sha256) {
			append(&found, fmt.tprintf("the component %s has no SHA-256 hash", component.name))
		}
		if component.license == "" && !component.needs_row {
			append(&found, fmt.tprintf("the component %s has no license", component.name))
		}
	}
	slice.sort(root_references[:])
	repository := strings.trim_prefix(checks.REPOSITORY_ADDRESS, GITHUB_ADDRESS_START)
	owner_and_name := strings.split(repository, "/", context.temp_allocator)
	document.root = Component {
		reference   = "modus",
		type        = .Application,
		name        = "modus",
		version     = records.release_number,
		description = records.modus_about,
		purl        = purl_of_github(owner_and_name[0], owner_and_name[len(owner_and_name) - 1], records.release_number),
		address     = checks.REPOSITORY_ADDRESS,
		license     = records.modus_license,
		depends_on  = root_references[:],
	}
	document.components = components[:]
	return document, found[:]
}

// sbom_write_cyclonedx writes the document as CycloneDX 1.6 JSON on one
// line, with its serial number, and the time only when one is given.
sbom_write_cyclonedx :: proc(document: Sbom, timestamp: string) -> string {
	unnumbered := cyclonedx_text(document, timestamp, "")
	digest := blake3.hash(transmute([]u8)unnumbered)
	// A UUID of version 8 (RFC 9562, "custom"): the version in the high bits
	// of byte 6, the variant 10 in the high bits of byte 8.
	digest[6] = (digest[6] & 0x0F) | 0x80
	digest[8] = (digest[8] & 0x3F) | 0x80
	hexadecimal := hash_hexadecimal(digest[:16])
	serial := fmt.tprintf("urn:uuid:%s-%s-%s-%s-%s", hexadecimal[0:8], hexadecimal[8:12], hexadecimal[12:16], hexadecimal[16:20], hexadecimal[20:32])
	return cyclonedx_text(document, timestamp, serial)
}

@(private = "file")
cyclonedx_text :: proc(document: Sbom, timestamp, serial: string) -> string {
	builder := strings.builder_make(context.temp_allocator)
	b := &builder
	strings.write_string(b, "{\"bomFormat\":\"CycloneDX\",\"specVersion\":\"1.6\"")
	if serial != "" {
		strings.write_string(b, ",\"serialNumber\":")
		foundation.json_string_write(b, serial)
	}
	strings.write_string(b, ",\"version\":1,\"metadata\":{")
	if timestamp != "" {
		strings.write_string(b, "\"timestamp\":")
		foundation.json_string_write(b, timestamp)
		strings.write_byte(b, ',')
	}
	strings.write_string(b, "\"tools\":{\"components\":[{\"type\":\"application\",\"name\":\"modustool\",\"version\":")
	foundation.json_string_write(b, document.root.version)
	strings.write_string(b, "}]},\"component\":")
	component_write(b, document.root)
	strings.write_string(b, "},\"components\":[")
	for component, index in document.components {
		if index > 0 {
			strings.write_byte(b, ',')
		}
		component_write(b, component)
	}
	strings.write_string(b, "],\"dependencies\":[")
	dependency_write(b, document.root)
	for component in document.components {
		strings.write_byte(b, ',')
		dependency_write(b, component)
	}
	strings.write_string(b, "]}\n")
	return strings.to_string(builder)
}

@(private = "file")
component_write :: proc(b: ^strings.Builder, component: Component) {
	strings.write_string(b, "{\"type\":")
	foundation.json_string_write(b, COMPONENT_TYPE_NAMES[component.type])
	strings.write_string(b, ",\"bom-ref\":")
	foundation.json_string_write(b, component.reference)
	strings.write_string(b, ",\"name\":")
	foundation.json_string_write(b, component.name)
	if component.version != "" {
		strings.write_string(b, ",\"version\":")
		foundation.json_string_write(b, component.version)
	}
	if component.description != "" {
		strings.write_string(b, ",\"description\":")
		foundation.json_string_write(b, component.description)
	}
	if component.sha256 != "" {
		strings.write_string(b, ",\"hashes\":[{\"alg\":\"SHA-256\",\"content\":")
		foundation.json_string_write(b, component.sha256)
		strings.write_byte(b, '}')
		if component.blake3 != "" {
			strings.write_string(b, ",{\"alg\":\"BLAKE3\",\"content\":")
			foundation.json_string_write(b, component.blake3)
			strings.write_byte(b, '}')
		}
		strings.write_byte(b, ']')
	}
	strings.write_string(b, ",\"licenses\":[{\"expression\":")
	foundation.json_string_write(b, component.license)
	strings.write_string(b, "}],\"purl\":")
	foundation.json_string_write(b, component.purl)
	if component.address != "" {
		strings.write_string(b, ",\"externalReferences\":[{\"type\":\"distribution\",\"url\":")
		foundation.json_string_write(b, component.address)
		strings.write_string(b, "}]")
	}
	// The properties in the byte order of their names.
	properties := 0
	if component.blake3_of != .None {
		strings.write_string(b, ",\"properties\":[{\"name\":\"modus:blake3_of\",\"value\":")
		foundation.json_string_write(b, HASH_COVERAGE_NAMES[component.blake3_of])
		strings.write_byte(b, '}')
		properties += 1
	}
	if component.sha256_of != .None {
		strings.write_string(b, properties == 0 ? ",\"properties\":[" : ",")
		strings.write_string(b, "{\"name\":\"modus:sha256_of\",\"value\":")
		foundation.json_string_write(b, HASH_COVERAGE_NAMES[component.sha256_of])
		strings.write_byte(b, '}')
		properties += 1
	}
	if properties > 0 {
		strings.write_byte(b, ']')
	}
	strings.write_byte(b, '}')
}

@(private = "file")
dependency_write :: proc(b: ^strings.Builder, component: Component) {
	strings.write_string(b, "{\"ref\":")
	foundation.json_string_write(b, component.reference)
	strings.write_string(b, ",\"dependsOn\":[")
	for reference, index in component.depends_on {
		if index > 0 {
			strings.write_byte(b, ',')
		}
		foundation.json_string_write(b, reference)
	}
	strings.write_string(b, "]}")
}

// timestamp_valid says if text is a time of the form YYYY-MM-DDTHH:MM:SSZ.
timestamp_valid :: proc(text: string) -> bool {
	form := "dddd-dd-ddTdd:dd:ddZ"
	if len(text) != len(form) {
		return false
	}
	for index in 0 ..< len(form) {
		character := text[index]
		if form[index] == 'd' {
			if character < '0' || character > '9' {
				return false
			}
		} else if character != form[index] {
			return false
		}
	}
	return true
}

// ---- The command and the check.

SBOM_USAGE :: "usage: modustool sbom [lexicon <folder>] [--format cyclonedx] [--output <file>] [--timestamp <YYYY-MM-DDTHH:MM:SSZ>]"

// run_sbom writes the software bill of materials to the output file, or
// to the standard output.
run_sbom :: proc(args: []string) -> int {
	if len(args) > 0 && args[0] == "lexicon" {
		return run_sbom_lexicon(args[1:])
	}
	format := Sbom_Format.Cyclonedx
	output := ""
	timestamp := ""
	for index := 0; index < len(args); index += 1 {
		option := args[index]
		if index + 1 >= len(args) || (option != "--format" && option != "--output" && option != "--timestamp") {
			fmt.eprintln(SBOM_USAGE)
			return foundation.EXIT_USAGE
		}
		index += 1
		value := args[index]
		switch option {
		case "--format":
			if value != "cyclonedx" {
				fmt.eprintfln("modustool: sbom: the format %q is not known: the one format is cyclonedx", value)
				return foundation.EXIT_USAGE
			}
		case "--output":
			output = value
		case "--timestamp":
			if !timestamp_valid(value) {
				fmt.eprintfln("modustool: sbom: the time %q does not have the form YYYY-MM-DDTHH:MM:SSZ", value)
				return foundation.EXIT_USAGE
			}
			timestamp = value
		}
	}
	text, components, ok := sbom_text(format, timestamp)
	if !ok {
		return foundation.EXIT_FAILURE
	}
	if output == "" {
		fmt.print(text)
		return 0
	}
	if error := os.write_entire_file(output, transmute([]u8)text); error != nil {
		fmt.eprintfln("modustool: sbom: the document was not written to %s: %v", output, error)
		return foundation.EXIT_FAILURE
	}
	fmt.eprintfln("modustool: sbom: %d components written to %s", components, output)
	return 0
}

// sbom_text reads the records and writes the document, or prints each
// fault of a record.
sbom_text :: proc(format: Sbom_Format, timestamp: string) -> (text: string, components: int, ok: bool) {
	records, read_problems := sbom_records_read()
	document, problems := sbom_collect(records)
	all_problems := make([dynamic]string, context.temp_allocator)
	append(&all_problems, ..read_problems)
	append(&all_problems, ..problems)
	if len(all_problems) > 0 {
		for problem in all_problems {
			fmt.eprintfln("modustool: sbom: %s", problem)
		}
		fmt.eprintfln("modustool: sbom: the document was not written: %d faults in its records", len(all_problems))
		return "", 0, false
	}
	switch format {
	case .Cyclonedx:
		text = sbom_write_cyclonedx(document, timestamp)
	}
	return text, len(document.components), true
}

// sbom_check writes the document of the repository to build/, as
// `modustool check static` runs it.
sbom_check :: proc() -> bool {
	text, components, ok := sbom_text(.Cyclonedx, "")
	if !ok {
		fmt.eprintln("modustool: test failed: the software bill of materials was not written")
		return false
	}
	if !foundation.make_folder(foundation.BUILD_FOLDER) {
		return false
	}
	if error := os.write_entire_file(SBOM_CHECK_OUTPUT, transmute([]u8)text); error != nil {
		fmt.eprintfln("modustool: test failed: %s was not written: %v", SBOM_CHECK_OUTPUT, error)
		return false
	}
	foundation.test_passed_print("the software bill of materials (%s) has %d components, each with a purl, a license and a SHA-256 hash", SBOM_CHECK_OUTPUT, components)
	return true
}
