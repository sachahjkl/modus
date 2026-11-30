package sbom

import "core:encoding/json"
import "core:strings"
import "core:testing"

TEST_LOCK :: `{
  "nodes": {
    "compat": {"locked": {"narHash": "sha256-vNpUSpF5Nuw8xvDLj2KCwwksIbjua2LZCqhV1LNRDns=", "owner": "NixOS", "repo": "flake-compat", "rev": "5edf11c44bc78a0d334f6334cdaf7d60d732daab", "type": "github"}},
    "hooks": {"inputs": {"compat": "compat", "nixpkgs": ["nixpkgs"]}, "locked": {"narHash": "sha256-Zb/0L3soxrkfcrywpfp0J++0WFLB3tzh0Xtx9up+VNc=", "rev": "204b6977e00caac19e2313015a598543ca7be150", "type": "tarball", "url": "https://example.org/hooks.tar.gz"}},
    "nixpkgs": {"locked": {"narHash": "sha256-/cpdPHaySDIyCgZI6EWngiM6jK3YLUNzv1b7lTzy6Bk=", "rev": "c56a87d8e41ce69bd2af57eb35dcc117a9dfca33", "type": "tarball", "url": "https://example.org/nixpkgs.tar.gz"}},
    "root": {"inputs": {"hooks": "hooks", "nixpkgs": "nixpkgs"}}
  },
  "root": "root",
  "version": 7
}`

TEST_HASH :: "22d92e0b76d413dacd2eaa6db864093926f111389aa515a447555d4a2ff07842"

TEST_LIST :: `[
  {"name": "tool", "version": "1.0", "type": "application", "origin": "source", "license": "", "address": "https://example.org/tool-1.0.tar.gz", "sha256": "` + TEST_HASH + `", "sha256_of": "file", "github": null, "depends_on": ["helper"]},
  {"name": "helper", "version": "2.0", "type": "library", "origin": "package", "license": "MIT", "address": "https://github.com/a/helper/archive/v2.0.tar.gz", "sha256": "` + TEST_HASH + `", "sha256_of": "nix_output", "github": {"owner": "a", "repo": "helper", "rev": "refs/tags/v2.0"}, "depends_on": []}
]`

TEST_CREDITS_HEAD :: "# Credits\n\n## Reused code\n\n| Work | Place | Upstream | Authors | License | License file | Funding |\n|---|---|---|---|---|---|---|\n" +
	"| A font, as a subset | `fonts/a.ttf` | Font A | Author A | OFL-1.1 | `fonts/OFL.txt` | — |\n" +
	"| The runtime of the compiler | `base:runtime` | Odin | Ginger Bill | Zlib | `LICENSE.odin.txt` | — |\n" +
	"\n## Build inputs\n\n| Input | Upstream | License | Funding |\n|---|---|---|---|\n"

TEST_CREDITS_ROWS :: "| `compat` | flake-compat | MIT | — |\n| `hooks` | hooks | Apache-2.0 | — |\n| `nixpkgs` | Nixpkgs | MIT | — |\n| `tool` | Tool | BSD-3-Clause | — |\n| `lexpkgs` | lexpkgs | MIT | — |\n"

TEST_CREDITS_TAIL :: "\n## Reimplemented algorithms\n\n| Algorithm | Authors | Upstream | Reference license | Place | Funding |\n|---|---|---|---|---|---|\n| A | B | C | D | `src/a.odin` | — |\n" +
	"\n## Inspirations\n\n| System or idea | Authors | Took and left | Link | Funding |\n|---|---|---|---|---|\n| S | A | T | https://example.org | — |\n"

TEST_PINS :: `{"lexpkgs":{"address":"https://github.com/someone/lexpkgs","commit":"a2fced8cfaca4c44b980fabed8702575b2a9558e","nix_archive_hash":"sha256-S1mPcqLfIfIt9BteUTsDSpAUl/Vhar+OeA3GV2lEFb4=","tree":{"$hash":"blake3:` + TEST_HASH + `"}}}`

@(private = "file")
test_place_hashes :: proc(place: string) -> (sha256, blake3: string, coverage: Hash_Coverage, problem: string) {
	if place == "fonts/a.ttf" {
		return TEST_HASH, TEST_HASH, .File, ""
	}
	return "", "", .None, "the place does not exist"
}

@(private = "file")
test_records :: proc() -> Records {
	return {
		flake_lock       = TEST_LOCK,
		flake_components = TEST_LIST,
		credits          = TEST_CREDITS_HEAD + TEST_CREDITS_ROWS + TEST_CREDITS_TAIL,
		pins             = TEST_PINS,
		release_number   = "0.1.0",
		modus_license    = "MIT",
		place_hashes     = test_place_hashes,
	}
}

@(private = "file")
some_problem_holds :: proc(problems: []string, words: ..string) -> bool {
	for problem in problems {
		holds := true
		for word in words {
			holds &&= strings.contains(problem, word)
		}
		if holds {
			return true
		}
	}
	return false
}

@(private = "file")
component_of :: proc(document: Sbom, reference: string) -> (component: Component, found: bool) {
	for candidate in document.components {
		if candidate.reference == reference {
			return candidate, true
		}
	}
	return {}, false
}

@(test)
sbom_refuses_a_component_with_no_license :: proc(t: ^testing.T) {
	records := test_records()
	// The row of tool is gone: its record gives no license.
	records.credits = TEST_CREDITS_HEAD + "| `compat` | flake-compat | MIT | — |\n| `hooks` | hooks | Apache-2.0 | — |\n| `nixpkgs` | Nixpkgs | MIT | — |\n| `lexpkgs` | lexpkgs | MIT | — |\n" + TEST_CREDITS_TAIL
	_, problems := sbom_collect(records)
	testing.expect(t, some_problem_holds(problems, "the component tool has no license", "Build inputs"), "the sentence names the component")
	// A pin with no row is refused too.
	records = test_records()
	records.credits = TEST_CREDITS_HEAD + "| `compat` | flake-compat | MIT | — |\n| `hooks` | hooks | Apache-2.0 | — |\n| `nixpkgs` | Nixpkgs | MIT | — |\n| `tool` | Tool | MIT | — |\n" + TEST_CREDITS_TAIL
	_, problems = sbom_collect(records)
	testing.expect(t, some_problem_holds(problems, "the component lexpkgs has no license"))
}

@(test)
sbom_refuses_a_row_of_build_inputs_that_names_no_component :: proc(t: ^testing.T) {
	records := test_records()
	// helper has the license of its package: a row for it is a second record.
	records.credits = TEST_CREDITS_HEAD + TEST_CREDITS_ROWS + "| `helper` | Helper | MIT | — |\n| `gone` | Gone | MIT | — |\n" + TEST_CREDITS_TAIL
	_, problems := sbom_collect(records)
	testing.expect(t, some_problem_holds(problems, "helper", "names no component"))
	testing.expect(t, some_problem_holds(problems, "gone", "names no component"))
}

@(test)
sbom_refuses_a_hole_in_the_list_of_the_flake :: proc(t: ^testing.T) {
	cases := [?]struct {
		entry: string,
		words: string,
	} {
		{`{"name": "x", "version": "1", "type": "application", "origin": "source", "license": "MIT", "address": "https://example.org/x", "sha256": "", "sha256_of": "file"}`, "the component x of the list of the flake has no hash"},
		{`{"name": "x", "version": "1", "type": "application", "origin": "source", "license": "MIT", "address": "https://example.org/x", "sha256": "` + TEST_HASH + `0", "sha256_of": "file"}`, "has no hash"},
		{`{"name": "x", "version": "1", "type": "application", "origin": "source", "license": "MIT", "address": "https://example.org/x", "sha256": "22D92E0B76D413DACD2EAA6DB864093926F111389AA515A447555D4A2FF07842", "sha256_of": "file"}`, "has no hash"},
		{`{"name": "x", "version": "", "type": "application", "origin": "source", "license": "MIT", "address": "https://example.org/x", "sha256": "` + TEST_HASH + `", "sha256_of": "file"}`, "has no version"},
		{`{"name": "x", "version": "1", "type": "application", "origin": "source", "license": "MIT", "address": "mirror://sourceforge/x", "sha256": "` + TEST_HASH + `", "sha256_of": "file"}`, "no address"},
		{`{"name": "x", "version": "1", "type": "container", "origin": "source", "license": "MIT", "address": "https://example.org/x", "sha256": "` + TEST_HASH + `", "sha256_of": "file"}`, "the type \"container\""},
		{`{"name": "x", "version": "1", "type": "", "origin": "source", "license": "MIT", "address": "https://example.org/x", "sha256": "` + TEST_HASH + `", "sha256_of": "file"}`, "the type \"\""},
		{`{"name": "x", "version": "1", "type": "application", "origin": "store", "license": "MIT", "address": "https://example.org/x", "sha256": "` + TEST_HASH + `", "sha256_of": "file"}`, "the origin"},
		{`{"name": "x", "version": "1", "type": "application", "origin": "source", "license": "MIT", "address": "https://example.org/x", "sha256": "` + TEST_HASH + `", "sha256_of": "tree"}`, "its hash covers"},
		{`{"name": "x", "version": "1", "type": "application", "origin": "source", "license": "MIT", "address": "https://example.org/x", "sha256": "` + TEST_HASH + `", "sha256_of": "file", "depends_on": ["absent"]}`, "depends on absent, which names 0 components"},
		{`{"version": "1"}`, "has no name"},
		{`7`, "has no name"},
	}
	for test_case in cases {
		records := test_records()
		records.flake_components = strings.concatenate({"[", test_case.entry, "]"}, context.temp_allocator)
		_, problems := sbom_collect(records)
		testing.expectf(t, some_problem_holds(problems, test_case.words), "the entry %s gives no problem with %q", test_case.entry, test_case.words)
	}
	records := test_records()
	records.flake_components = "{}"
	_, problems := sbom_collect(records)
	testing.expect(t, some_problem_holds(problems, "is not a JSON list"))
	records.flake_components = ""
	_, problems = sbom_collect(records)
	testing.expect(t, some_problem_holds(problems, "the list of the flake is empty"))
	// An empty list is a list with no component: the rows of its sources then name nothing.
	records.flake_components = "[]"
	_, problems = sbom_collect(records)
	testing.expect(t, some_problem_holds(problems, "tool", "names no component"))
}

@(test)
sbom_refuses_two_components_with_one_reference :: proc(t: ^testing.T) {
	records := test_records()
	entry := `{"name": "x", "version": "1", "type": "application", "origin": "package", "license": "MIT", "address": "https://example.org/x", "sha256": "` + TEST_HASH + `", "sha256_of": "file"}`
	records.flake_components = strings.concatenate({"[", entry, ",", entry, "]"}, context.temp_allocator)
	_, problems := sbom_collect(records)
	testing.expect(t, some_problem_holds(problems, "two components have the reference package:x"))
}

@(test)
sbom_refuses_a_flake_lock_that_it_does_not_know :: proc(t: ^testing.T) {
	records := test_records()
	records.flake_lock, _ = strings.replace(TEST_LOCK, `"type": "github"`, `"type": "sourcehut"`, 1, context.temp_allocator)
	_, problems := sbom_collect(records)
	testing.expect(t, some_problem_holds(problems, "compat", "not \"sourcehut\""))
	records.flake_lock, _ = strings.replace(TEST_LOCK, `"narHash": "sha256-vNpUSpF5Nuw8xvDLj2KCwwksIbjua2LZCqhV1LNRDns=", `, "", 1, context.temp_allocator)
	_, problems = sbom_collect(records)
	testing.expect(t, some_problem_holds(problems, "compat", "has no hash"))
	records.flake_lock, _ = strings.replace(TEST_LOCK, `"rev": "5edf11c44bc78a0d334f6334cdaf7d60d732daab", `, "", 1, context.temp_allocator)
	_, problems = sbom_collect(records)
	testing.expect(t, some_problem_holds(problems, "compat", "has no commit"))
	records.flake_lock = "[]"
	_, problems = sbom_collect(records)
	testing.expect(t, some_problem_holds(problems, "no fields root and nodes"))
	records.flake_lock = "not json"
	_, problems = sbom_collect(records)
	testing.expect(t, some_problem_holds(problems, "it is not JSON"))
}

@(test)
sbom_refuses_a_pin_with_a_hole :: proc(t: ^testing.T) {
	cases := [?]struct {
		pins:  string,
		words: string,
	} {
		{`{"lexpkgs":{"commit":"a","nix_archive_hash":"sha256-S1mPcqLfIfIt9BteUTsDSpAUl/Vhar+OeA3GV2lEFb4=","tree":{"$hash":"blake3:00"}}}`, "no field address"},
		{`{"lexpkgs":{"address":"https://example.org/x","nix_archive_hash":"sha256-S1mPcqLfIfIt9BteUTsDSpAUl/Vhar+OeA3GV2lEFb4=","tree":{"$hash":"blake3:00"}}}`, "no field commit"},
		{`{"lexpkgs":{"address":"https://example.org/x","commit":"a","nix_archive_hash":"sha512-AAAA","tree":{"$hash":"blake3:00"}}}`, "no hash"},
		{`{"lexpkgs":{"address":"https://example.org/x","commit":"a","nix_archive_hash":"sha256-S1mPcqLfIfIt9BteUTsDSpAUl/Vhar+OeA3GV2lEFb4="}}`, "no field tree"},
		{`{"lexpkgs":{"address":"https://example.org/x","commit":"a","nix_archive_hash":"sha256-S1mPcqLfIfIt9BteUTsDSpAUl/Vhar+OeA3GV2lEFb4=","tree":"blake3:00"}}`, "no field tree"},
		{`{"lexpkgs":5}`, "is not a record"},
		{`[]`, "is not a record"},
	}
	for test_case in cases {
		records := test_records()
		records.pins = test_case.pins
		_, problems := sbom_collect(records)
		testing.expectf(t, some_problem_holds(problems, test_case.words), "the pins %s give no problem with %q", test_case.pins, test_case.words)
	}
}

@(test)
sbom_edges_of_the_small_readers :: proc(t: ^testing.T) {
	hexadecimal, ok := sri_sha256_hexadecimal("sha256-ItkuC3bUE9rNLqptuGQJOSbxETiapRWkR1VdSi/weEI=")
	testing.expect(t, ok)
	testing.expect_value(t, hexadecimal, TEST_HASH)
	for refused in ([?]string{"", "sha256-", "sha512-ItkuC3bUE9rNLqptuGQJOSbxETiapRWkR1VdSi/weEI=", "sha256-ItkuC3bUE9rNLqptuGQJ", "sha256-!!!!", TEST_HASH}) {
		_, refused_ok := sri_sha256_hexadecimal(refused)
		testing.expectf(t, !refused_ok, "%q is not a SHA-256 in the SRI form", refused)
	}
	testing.expect(t, timestamp_valid("2026-11-30T12:00:00Z"))
	for refused in ([?]string{"", "2026-11-30", "2026-11-30T12:00:00", "2026-11-30T12:00:00+01:00", "2026-11-30 12:00:00Z", "2026-1a-30T12:00:00Z", "2026-11-30T12:00:00Zx"}) {
		testing.expectf(t, !timestamp_valid(refused), "%q is not a time of the form", refused)
	}
	testing.expect_value(t, purl_encode("a-b.c_d~e"), "a-b.c_d~e")
	testing.expect_value(t, purl_encode("https://x.org/a b?c=d&e"), "https%3A%2F%2Fx.org%2Fa%20b%3Fc%3Dd%26e")
	testing.expect_value(t, purl_encode(""), "")
	testing.expect_value(t, run_sbom({"--format"}), 2)
	testing.expect_value(t, run_sbom({"--format", "spdx"}), 2)
	testing.expect_value(t, run_sbom({"--timestamp", "yesterday"}), 2)
	testing.expect_value(t, run_sbom({"--colour", "red"}), 2)
}

@(test)
sbom_document_of_good_records :: proc(t: ^testing.T) {
	document, problems := sbom_collect(test_records())
	testing.expect_value(t, len(problems), 0)
	for problem in problems {
		testing.expectf(t, false, "unexpected: %s", problem)
	}
	// Three nodes of the lock, two entries of the list, one copy, one pin.
	testing.expect_value(t, len(document.components), 7)
	for component in document.components {
		testing.expectf(t, component.purl != "", "%s has a purl", component.reference)
		testing.expectf(t, component.license != "", "%s has a license", component.reference)
		testing.expectf(t, len(component.sha256) == HASH_HEXADECIMAL_DIGITS, "%s has a SHA-256 hash", component.reference)
	}
	hooks, hooks_found := component_of(document, "flake:hooks")
	testing.expect(t, hooks_found)
	// A "follows" path resolves from the root.
	testing.expect_value(t, len(hooks.depends_on), 2)
	testing.expect_value(t, hooks.depends_on[0], "flake:compat")
	testing.expect_value(t, hooks.depends_on[1], "flake:nixpkgs")
	tool, _ := component_of(document, "source:tool")
	testing.expect_value(t, tool.license, "BSD-3-Clause")
	testing.expect_value(t, tool.depends_on[0], "package:helper")
	testing.expect_value(t, tool.purl, "pkg:generic/tool@1.0?download_url=https%3A%2F%2Fexample.org%2Ftool-1.0.tar.gz")
	helper, _ := component_of(document, "package:helper")
	testing.expect_value(t, helper.purl, "pkg:github/a/helper@v2.0")
	pin, _ := component_of(document, "pin:lexpkgs")
	testing.expect_value(t, pin.purl, "pkg:github/someone/lexpkgs@a2fced8cfaca4c44b980fabed8702575b2a9558e")
	testing.expect_value(t, pin.blake3, TEST_HASH)
	copy_component, _ := component_of(document, "copy:fonts/a.ttf")
	testing.expect_value(t, copy_component.license, "OFL-1.1")
	// The root depends on the inputs of the lock and on each component that it reads directly.
	testing.expect_value(t, len(document.root.depends_on), 6)

	first := sbom_write_cyclonedx(document, "")
	second := sbom_write_cyclonedx(document, "")
	testing.expect_value(t, first, second)
	again, _ := sbom_collect(test_records())
	testing.expect_value(t, sbom_write_cyclonedx(again, ""), first)
	testing.expect(t, !strings.contains(first, "timestamp"))
	timed := sbom_write_cyclonedx(document, "2026-11-30T12:00:00Z")
	testing.expect(t, strings.contains(timed, `"timestamp":"2026-11-30T12:00:00Z"`))

	parsed, parse_error := json.parse_string(first, allocator = context.temp_allocator)
	testing.expect_value(t, parse_error, nil)
	root := parsed.(json.Object)
	testing.expect_value(t, root["bomFormat"].(json.String), "CycloneDX")
	testing.expect_value(t, root["specVersion"].(json.String), "1.6")
	serial := root["serialNumber"].(json.String)
	testing.expect_value(t, len(serial), len("urn:uuid:") + 36)
	// The version 8 and the variant 10 of RFC 9562.
	testing.expect_value(t, serial[len("urn:uuid:") + 14], u8('8'))
	testing.expect(t, strings.contains("89ab", serial[len("urn:uuid:") + 19:len("urn:uuid:") + 20]))
	components := root["components"].(json.Array)
	testing.expect_value(t, len(components), 7)
	for value in components {
		component := value.(json.Object)
		_, has_purl := component["purl"].(json.String)
		testing.expect(t, has_purl)
		licenses := component["licenses"].(json.Array)
		testing.expect_value(t, len(licenses), 1)
		hashes := component["hashes"].(json.Array)
		testing.expect(t, len(hashes) >= 1)
		testing.expect_value(t, hashes[0].(json.Object)["alg"].(json.String), "SHA-256")
	}
	testing.expect_value(t, len(root["dependencies"].(json.Array)), 8)
	// Another record gives another serial number.
	other_records := test_records()
	other_records.release_number = "0.1.1"
	other, _ := sbom_collect(other_records)
	other_text := sbom_write_cyclonedx(other, "")
	testing.expect(t, other_text[:120] != first[:120])
}
