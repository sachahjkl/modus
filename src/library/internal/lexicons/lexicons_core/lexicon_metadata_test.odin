#+build !freestanding
#+build !modus
package lexicons_core

import "core:mem"
import "core:testing"
import "modus:contract/blake3"
import "modus:contract/lexicon_metadata"
import module "modus:contract/module"
import pr "modus:contract/plans_recipes"
import "modus:lex_evaluator"

@(private = "file")
eval_lexicon_source :: proc(t: ^testing.T, source: string) -> []u8 {
	ws := new(lex_evaluator.Declaration_Workspace, context.temp_allocator)
	pools := lex_evaluator.declaration_pools_of_scale(0)
	memory, _ := mem.alloc_bytes(lex_evaluator.declaration_workspace_bytes(pools), 64, context.temp_allocator)
	ok := lex_evaluator.declaration_workspace_carve(ws, memory, pools)
	testing.expect(t, ok)
	out := make([]u8, MAX_LEXICON_EVALUATION_BYTES, context.temp_allocator)
	here := blake3.hash(transmute([]u8)string("meta-test-tree"))
	written, fits := lex_evaluator.declaration_evaluate_to_buffer(ws, source, "", {has_here = true, here_hash = here, stack_bytes = 2 * 1024 * 1024}, out)
	testing.expect(t, fits)
	return out[:written]
}

@(test)
lexicon_metadata_validation_day_one_cases :: proc(t: ^testing.T) {
	defer free_all(context.temp_allocator)
	decl: pr.Lexicon_Declaration
	detail: pr.Lexicon_Refusal_Detail
	name := transmute([]u8)string("sample")

	// Missing about -> Missing_Field("about").
	no_about := eval_lexicon_source(t, `lexicon { license = "MIT", source = here() }`)
	testing.expect_value(t, pr.lexicon_declaration_of_evaluation(name, no_about, &decl, &detail), pr.Lexicon_Refusal.Missing_Field)
	testing.expect_value(t, string(detail.field_bytes[:detail.field_length]), "about")

	// Missing license -> Missing_Field("license").
	no_license := eval_lexicon_source(t, `lexicon { about = "Does a thing.", source = here() }`)
	testing.expect_value(t, pr.lexicon_declaration_of_evaluation(name, no_license, &decl, &detail), pr.Lexicon_Refusal.Missing_Field)
	testing.expect_value(t, string(detail.field_bytes[:detail.field_length]), "license")

	// Unknown field version / maintainers -> Unknown_Field.
	with_version := eval_lexicon_source(t, `lexicon { about = "Does a thing.", license = "MIT", version = "1.0.0", source = here() }`)
	testing.expect_value(t, pr.lexicon_declaration_of_evaluation(name, with_version, &decl, &detail), pr.Lexicon_Refusal.Unknown_Field)
	with_maintainers := eval_lexicon_source(t, `lexicon { about = "Does a thing.", license = "MIT", maintainers = ["alice"], source = here() }`)
	testing.expect_value(t, pr.lexicon_declaration_of_evaluation(name, with_maintainers, &decl, &detail), pr.Lexicon_Refusal.Unknown_Field)

	// Output without description -> Output_Without_About.
	bare_output := eval_lexicon_source(t, `lexicon { about = "Does a thing.", license = "MIT", source = here(), outputs = { default = 1 } }`)
	testing.expect_value(t, pr.lexicon_declaration_of_evaluation(name, bare_output, &decl, &detail), pr.Lexicon_Refusal.Output_Without_About)
	testing.expect_value(t, string(detail.field_bytes[:detail.field_length]), "default")

	// Bad about / license / documentation / home / keywords / vulnerabilities.
	bad_cases := [?]struct {
		src: string,
		mr:  lexicon_metadata.Metadata_Refusal,
	}{
		{`lexicon { about = "One. Two.", license = "MIT", source = here() }`, .Second_Sentence},
		{`lexicon { about = "No period", license = "MIT", source = here() }`, .About_No_Full_Stop},
		{`lexicon { about = "Ok.", license = "MIT OR", source = here() }`, .License_Malformed},
		{`lexicon { about = "Ok.", license = "GPL-2.0-only WITH Nonexistent-exception", source = here() }`, .Unknown_License},
		{`lexicon { about = "Ok.", license = "NOASSERTION", source = here() }`, .License_Disallowed},
		{`lexicon { about = "Ok.", license = "MIT", documentation = "../README.md", source = here() }`, .Path_Not_Valid},
		{`lexicon { about = "Ok.", license = "MIT", documentation = "README.txt", source = here() }`, .Path_Not_Markdown},
		{`lexicon { about = "Ok.", license = "MIT", home = "http://example.com", source = here() }`, .Address_Not_Https},
		{`lexicon { about = "Ok.", license = "MIT", home = "https://u:p@example.com", source = here() }`, .Address_Has_Userinfo},
		{`lexicon { about = "Ok.", license = "MIT", security_contact = "ftp://example.com", source = here() }`, .Address_Not_Security},
		{`lexicon { about = "Ok.", license = "MIT", keywords = ["Image"], source = here() }`, .Keyword_Not_Valid},
		{`lexicon { about = "Ok.", license = "MIT", keywords = ["graphics"], source = here() }`, .Keyword_Is_A_Subject},
		{`lexicon { about = "Ok.", license = "MIT", keywords = ["a", "a"], source = here() }`, .Keyword_Twice},
		{`lexicon { about = "Ok.", license = "MIT", source = here(), outputs = { default = described(1, { about = "Out.", vulnerabilities = [{ id = "CVE-24-1", state = .Affected }] }) } }`, .Vulnerability_Id_Invalid},
		{`lexicon { about = "Ok.", license = "MIT", source = here(), outputs = { default = described(1, { about = "Out.", vulnerabilities = [{ id = "CVE-2024-3094", state = .Not_Affected }] }) } }`, .Vulnerability_Not_Affected_No_Note},
		{`lexicon { about = "Ok.", license = "MIT", source = here(), outputs = { default = described(1, { about = "Out.", vulnerabilities = [{ id = "CVE-2024-3094", state = .Fixed }, { id = "CVE-2024-3094", state = .Fixed }] }) } }`, .Vulnerability_Id_Twice},
	}
	for c in bad_cases {
		buf := eval_lexicon_source(t, c.src)
		ref := pr.lexicon_declaration_of_evaluation(name, buf, &decl, &detail)
		testing.expectf(t, ref == .Metadata_Refused && detail.metadata_refusal == c.mr, "case %s: got (%v, %v), want (.Metadata_Refused, %v)", c.src, ref, detail.metadata_refusal, c.mr)
	}

	// Complete valid lexicon with subjects flag set, inputs provenance, described output, and VEX statement.
	valid := eval_lexicon_source(t, `lexicon {
	  about            = "Compresses and unpacks files and streams.",
	  license          = "MIT OR Apache-2.0",
	  documentation    = "README.md",
	  changelog        = "CHANGELOG.md",
	  home             = "https://example.com",
	  issues           = "https://example.com/issues",
	  security_contact = "mailto:security@example.com",
	  funding          = "https://example.com/sponsor",
	  mark             = "branding/mark.png",
	  screenshots      = [{ path = "shots/main.png", caption = "Shows the main view." }],
	  subjects         = .Storage | .Security,
	  keywords         = ["compression", "archive"],
	  source           = here(),
	  inputs           = {
	    upstream = github("owner/repo", branch = "main"),
	    seed     = archive("https://example.com/seed.tar.gz", provenance = .Native_Code),
	  },
	  outputs          = {
	    default = described(42, {
	      about           = "Compresses data quickly.",
	      license         = "BSD-3-Clause",
	      category        = .Library,
	      subjects        = .Storage,
	      vulnerabilities = [{ id = "CVE-2024-3094", state = .Not_Affected, note = "Does not link liblzma." }],
	    }),
	  },
	}`)
	testing.expect_value(t, pr.lexicon_declaration_of_evaluation(name, valid, &decl, &detail), pr.Lexicon_Refusal.None)
	testing.expect_value(t, lexicon_metadata.metadata_about(&decl.metadata), "Compresses and unpacks files and streams.")
	testing.expect_value(t, lexicon_metadata.metadata_license(&decl.metadata), "MIT OR Apache-2.0")
	testing.expect_value(t, decl.metadata.subjects, module.Subjects{.Storage, .Security})
	testing.expect_value(t, int(decl.metadata.keyword_count), 2)

	// Outputs reader.
	summaries: [4]lexicon_metadata.Output_Summary
	ocount, oref := pr.lexicon_outputs_metadata_read(valid, summaries[:])
	testing.expect_value(t, oref, pr.Lexicon_Refusal.None)
	testing.expect_value(t, ocount, 1)
	testing.expect_value(t, lexicon_metadata.output_summary_name(&summaries[0]), "default")
	testing.expect_value(t, lexicon_metadata.output_summary_about(&summaries[0]), "Compresses data quickly.")
	testing.expect_value(t, lexicon_metadata.output_summary_license(&summaries[0]), "BSD-3-Clause")

	// Vulnerability statement reader.
	vulns: [4]lexicon_metadata.Vulnerability_Statement
	vcount, vfound, vref := pr.lexicon_output_description_read(valid, "default", &summaries[0], vulns[:])
	testing.expect_value(t, vref, pr.Lexicon_Refusal.None)
	testing.expect(t, vfound)
	testing.expect_value(t, vcount, 1)
	testing.expect_value(t, string(vulns[0].id_bytes[:vulns[0].id_length]), "CVE-2024-3094")
	testing.expect_value(t, vulns[0].state, lexicon_metadata.Vulnerability_State.Not_Affected)

	// Input provenance reader.
	sources: [4]pr.Lexicon_Input_Source
	scount, sref := pr.lexicon_inputs_sources_read(valid, sources[:])
	testing.expect_value(t, sref, pr.Lexicon_Refusal.None)
	testing.expect_value(t, scount, 2)
	// Sorted field order: seed, upstream.
	testing.expect_value(t, string(sources[0].name_bytes[:sources[0].name_length]), "seed")
	testing.expect_value(t, sources[0].provenance, lexicon_metadata.Source_Provenance.Native_Code)
	testing.expect_value(t, string(sources[1].name_bytes[:sources[1].name_length]), "upstream")
	testing.expect_value(t, sources[1].provenance, lexicon_metadata.Source_Provenance.Source)
}
