// CycloneDX 1.6 software bill of materials generated from a lexicon's
// metadata, output descriptions, vulnerability statements (VEX), and pinned
// inputs (src/md/features/lexicon_metadata.md, "Where the metadata is shown").
package sbom

import "core:fmt"
import "core:mem"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "modus:contract/blake3"
import "modus:contract/lexicon_metadata"
import "modus:contract/lexicon_pins"
import module "modus:contract/module"
import pr "modus:contract/plans_recipes"
import "modus:lex_evaluator"
import "modustool:foundation"

// root_lexicon_about_and_license reads `about` and `license` from the
// repository root `lexicon.lex` by forcing only those two fields (zero
// catalog or recipe forcing).
root_lexicon_about_and_license :: proc() -> (about: string, license: string, ok: bool) {
	source, read_ok := foundation.read_text_file_quiet("lexicon.lex")
	if !read_ok {
		return "", "", false
	}
	ws := new(lex_evaluator.Declaration_Workspace, context.temp_allocator)
	pools := lex_evaluator.declaration_pools_of_scale(0)
	memory, _ := mem.alloc_bytes(lex_evaluator.declaration_workspace_bytes(pools), 64, context.temp_allocator)
	if !lex_evaluator.declaration_workspace_carve(ws, memory, pools) {
		return "", "", false
	}
	here := blake3.hash(transmute([]u8)string("root-lexicon-metadata"))
	cfg := lex_evaluator.Declaration_Config{has_here = true, here_hash = here, stack_bytes = 2 * 1024 * 1024}
	about_res := lex_evaluator.declaration_evaluate(ws, source, "about", cfg)
	if !about_res.ok || about_res.value.kind != .Text {
		return "", "", false
	}
	about = strings.clone(lex_evaluator.value_text(&ws.evaluation, about_res.value), context.temp_allocator)

	lic_res := lex_evaluator.declaration_evaluate(ws, source, "license", cfg)
	if !lic_res.ok || lic_res.value.kind != .Text {
		return "", "", false
	}
	license = strings.clone(lex_evaluator.value_text(&ws.evaluation, lic_res.value), context.temp_allocator)
	if lexicon_metadata.about_validate(about) != .None || lexicon_metadata.spdx_validate(license) != .None {
		return "", "", false
	}
	return about, license, true
}

@(private)
run_sbom_lexicon :: proc(args: []string) -> int {
	if len(args) < 1 {
		fmt.eprintln(SBOM_USAGE)
		return foundation.EXIT_USAGE
	}
	folder := args[0]
	output := ""
	timestamp := ""
	for index := 1; index < len(args); index += 1 {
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
	text, components, problems := lexicon_sbom_from_folder(folder, timestamp)
	if len(problems) > 0 {
		for problem in problems {
			fmt.eprintfln("modustool: sbom lexicon: %s", problem)
		}
		return foundation.EXIT_FAILURE
	}
	if output == "" {
		fmt.print(text)
		return 0
	}
	if err := os.write_entire_file(output, transmute([]u8)text); err != nil {
		fmt.eprintfln("modustool: sbom lexicon: %s was not written: %v", output, err)
		return foundation.EXIT_FAILURE
	}
	fmt.eprintfln("modustool: sbom lexicon: %d components written to %s", components, output)
	return 0
}

@(private = "file")
component_type_of_category :: proc(cat: module.Module_Category) -> Component_Type {
	switch cat {
	case .Library:
		return .Library
	case .None, .Application, .System_Tool, .Developer_Tool, .Service, .Demonstration, .Test:
		return .Application
	}
	return .Application
}

@(private = "file")
vex_state_of :: proc(state: lexicon_metadata.Vulnerability_State) -> string {
	switch state {
	case .Affected:
		return "exploitable"
	case .Not_Affected:
		return "not_affected"
	case .Fixed:
		return "resolved"
	}
	return "exploitable"
}

@(private = "file")
Lexicon_Sbom_Vex :: struct {
	id:          string,
	state:       string,
	note:        string,
	affects_ref: string,
}

@(private = "file")
Lexicon_Sbom_Output :: struct {
	reference:   string,
	name:        string,
	type:        Component_Type,
	description: string,
	license:     string,
}

@(private = "file")
Lexicon_Sbom_Input :: struct {
	reference:  string,
	name:       string,
	address:    string,
	commit:     string,
	tree_hex:   string,
	provenance: string,
}

@(private = "file")
Lexicon_Sbom_Doc :: struct {
	name:             string,
	about:            string,
	license:          string,
	tree_hex:         string,
	home:             string,
	issues:           string,
	security_contact: string,
	funding:          string,
	outputs:          []Lexicon_Sbom_Output,
	inputs:           []Lexicon_Sbom_Input,
	vulnerabilities:  []Lexicon_Sbom_Vex,
}

// lexicon_sbom_from_folder validates <folder>/lexicon.lex (including every
// referenced documentation, changelog, mark, screenshot, and LicenseRef file
// in <folder>) and writes a deterministic CycloneDX 1.6 JSON document with
// VEX vulnerability statements.
lexicon_sbom_from_folder :: proc(folder: string, timestamp: string = "", extra_loader: lex_evaluator.Declaration_Loader = {}) -> (text: string, component_count: int, problems: []string) {
	found := make([dynamic]string, context.temp_allocator)
	lex_path, _ := filepath.join({folder, "lexicon.lex"}, context.temp_allocator)
	source, read_ok := foundation.read_text_file_quiet(lex_path)
	if !read_ok {
		append(&found, fmt.tprintf("%s was not read", lex_path))
		return "", 0, found[:]
	}
	tree, tree_problem := foundation.source_tree_of_folder(folder)
	if tree_problem != "" {
		append(&found, fmt.tprintf("%s: %s", folder, tree_problem))
		return "", 0, found[:]
	}

	Folder_Loader :: struct {
		folder: string,
		extra:  lex_evaluator.Declaration_Loader,
	}
	fl := Folder_Loader{folder = folder, extra = extra_loader}
	loader := lex_evaluator.Declaration_Loader{
		data = &fl,
		load_path = proc "contextless" (data: rawptr, path: string) -> (string, bool) {
			f := (^Folder_Loader)(data)
			if f.extra.load_path != nil {
				if s, ok := f.extra.load_path(f.extra.data, path); ok {
					return s, true
				}
			}
			return "", false
		},
		load_object = extra_loader.load_object,
	}
	// Evaluate the full lexicon into a canonical buffer.
	ws := new(lex_evaluator.Declaration_Workspace, context.temp_allocator)
	cfg := lex_evaluator.Declaration_Config{
		loader      = loader,
		has_here    = true,
		here_hash   = tree.root,
		stack_bytes = 2 * 1024 * 1024,
	}
	out_buf := make([]u8, 1 << 20, context.temp_allocator)
	written := 0
	eval_ok := false
	scale: uint = 0
	for {
		pools := lex_evaluator.declaration_pools_of_scale(scale)
		memory, _ := mem.alloc_bytes(lex_evaluator.declaration_workspace_bytes(pools), 64, context.temp_allocator)
		ws^ = {}
		if !lex_evaluator.declaration_workspace_carve(ws, memory, pools) {
			append(&found, "failed to carve evaluation workspace")
			return "", 0, found[:]
		}
		written, eval_ok = lex_evaluator.declaration_evaluate_to_buffer(ws, source, "", cfg, out_buf)
		if !eval_ok {
			if next, grows := lex_evaluator.declaration_scale_after(ws, scale); grows {
				scale = next
				continue
			}
			append(&found, fmt.tprintf("%s: evaluation output exceeded buffer", lex_path))
			return "", 0, found[:]
		}
		break
	}
	eval_bytes := out_buf[:written]

	lex_name := filepath.base(strings.trim_right(folder, "/"))
	if !pr.lex_field_name_valid(transmute([]u8)lex_name) {
		lex_name = "lexicon"
	}
	decl: pr.Lexicon_Declaration
	detail: pr.Lexicon_Refusal_Detail
	if refusal := pr.lexicon_declaration_of_evaluation(transmute([]u8)lex_name, eval_bytes, &decl, &detail); refusal != .None {
		detail_field := string(detail.field_bytes[:detail.field_length])
		append(&found, fmt.tprintf("%s: %v (%v, field %q)", lex_path, refusal, detail.metadata_refusal, detail_field))
		return "", 0, found[:]
	}

	// Verify every referenced file path (documentation, changelog, mark,
	// screenshots, and LICENSES/LicenseRef-<name>.txt) exists in folder, and
	// that mark PNGs are square.
	MAX_CHECK_PATHS :: 64
	Path_Buf :: struct {
		kinds: [MAX_CHECK_PATHS]pr.Metadata_Path_Kind,
		paths: [MAX_CHECK_PATHS]string,
		count: int,
	}
	pbuf: Path_Buf
	_ = pr.lexicon_metadata_paths_visit(eval_bytes, &pbuf, proc "contextless" (data: rawptr, kind: pr.Metadata_Path_Kind, path: string) -> bool {
		b := (^Path_Buf)(data)
		if b.count < MAX_CHECK_PATHS {
			b.kinds[b.count] = kind
			b.paths[b.count] = path
			b.count += 1
		}
		return true
	})
	for i in 0 ..< pbuf.count {
		rel := pbuf.paths[i]
		if pbuf.kinds[i] == .License_Ref {
			rel = fmt.tprintf("LICENSES/LicenseRef-%s.txt", rel)
		}
		full, _ := filepath.join({folder, rel}, context.temp_allocator)
		bytes, read_err := os.read_entire_file(full, context.temp_allocator)
		if read_err != nil {
			append(&found, fmt.tprintf("%s: Path_Absent: %s", lex_path, rel))
			continue
		}
		if pbuf.kinds[i] == .Mark {
			is_png, is_sq := lexicon_metadata.png_is_square(bytes)
			if !is_png {
				append(&found, fmt.tprintf("%s: Path_Not_Png: %s", lex_path, rel))
			} else if !is_sq {
				append(&found, fmt.tprintf("%s: Mark_Not_Square: %s", lex_path, rel))
			}
		}
	}
	if len(found) > 0 {
		return "", 0, found[:]
	}

	// Read outputs and their vulnerability statements.
	summaries := make([]lexicon_metadata.Output_Summary, lexicon_metadata.OUTPUT_METADATA_MOST, context.temp_allocator)
	out_count, out_ref := pr.lexicon_outputs_metadata_read(eval_bytes, summaries)
	if out_ref != .None {
		append(&found, fmt.tprintf("%s: outputs read failed: %v", lex_path, out_ref))
		return "", 0, found[:]
	}
	lex_license := strings.clone(lexicon_metadata.metadata_license(&decl.metadata), context.temp_allocator)
	outputs := make([dynamic]Lexicon_Sbom_Output, context.temp_allocator)
	vex_list := make([dynamic]Lexicon_Sbom_Vex, context.temp_allocator)
	vulns := make([]lexicon_metadata.Vulnerability_Statement, lexicon_metadata.VULNERABILITIES_MOST, context.temp_allocator)
	for i in 0 ..< min(out_count, len(summaries)) {
		s := &summaries[i]
		oname := strings.clone(lexicon_metadata.output_summary_name(s), context.temp_allocator)
		oabout := strings.clone(lexicon_metadata.output_summary_about(s), context.temp_allocator)
		olic := lexicon_metadata.output_summary_license(s)
		if len(olic) == 0 {
			olic = lex_license
		} else {
			olic = strings.clone(olic, context.temp_allocator)
		}
		ref := fmt.tprintf("output:%s", oname)
		append(&outputs, Lexicon_Sbom_Output{
			reference   = ref,
			name        = oname,
			type        = component_type_of_category(s.category),
			description = oabout,
			license     = olic,
		})
		vcount, vfound, vref := pr.lexicon_output_description_read(eval_bytes, oname, nil, vulns)
		if vref == .None && vfound {
			for vi in 0 ..< min(vcount, len(vulns)) {
				v := &vulns[vi]
				append(&vex_list, Lexicon_Sbom_Vex{
					id          = strings.clone(string(v.id_bytes[:v.id_length]), context.temp_allocator),
					state       = vex_state_of(v.state),
					note        = strings.clone(string(v.note_bytes[:v.note_length]), context.temp_allocator),
					affects_ref = ref,
				})
			}
		}
	}

	// Read input source provenance and pins.lex (when present).
	input_sources := make([]pr.Lexicon_Input_Source, lexicon_pins.PINS_MOST, context.temp_allocator)
	src_count, src_ref := pr.lexicon_inputs_sources_read(eval_bytes, input_sources)
	if src_ref != .None {
		src_count = 0
	}
	inputs := make([dynamic]Lexicon_Sbom_Input, context.temp_allocator)
	pins_path, _ := filepath.join({folder, "pins.lex"}, context.temp_allocator)
	if pins_text, pins_ok := foundation.read_text_file_quiet(pins_path); pins_ok {
		pws := new(lex_evaluator.Declaration_Workspace, context.temp_allocator)
		ppools := lex_evaluator.declaration_pools_of_scale(0)
		pmem, _ := mem.alloc_bytes(lex_evaluator.declaration_workspace_bytes(ppools), 64, context.temp_allocator)
		if lex_evaluator.declaration_workspace_carve(pws, pmem, ppools) {
			pout := make([]u8, lexicon_pins.PINS_OUTPUT_BYTES_MOST, context.temp_allocator)
			pwritten, pfits := lex_evaluator.declaration_evaluate_to_buffer(pws, pins_text, "", {stack_bytes = 2 * 1024 * 1024}, pout)
			if pfits {
				pins := make([]lexicon_pins.Pin, lexicon_pins.PINS_MOST, context.temp_allocator)
				pcount, pprob := lexicon_pins.pins_read(pout[:pwritten], pins)
				if pprob.refusal == .None {
					for pi in 0 ..< pcount {
						p := &pins[pi]
						pname := strings.clone(lexicon_pins.pin_name(p), context.temp_allocator)
						prov := lexicon_metadata.Source_Provenance.Source
						for si in 0 ..< min(src_count, len(input_sources)) {
							if string(input_sources[si].name_bytes[:input_sources[si].name_length]) == pname {
								prov = input_sources[si].provenance
								break
							}
						}
						th := p.tree
						append(&inputs, Lexicon_Sbom_Input{
							reference  = fmt.tprintf("input:%s", pname),
							name       = pname,
							address    = strings.clone(lexicon_pins.pin_address(p), context.temp_allocator),
							commit     = strings.clone(lexicon_pins.pin_commit(p), context.temp_allocator),
							tree_hex   = hash_hexadecimal(th[:]),
							provenance = lexicon_metadata.source_provenance_name(prov),
						})
					}
				}
			}
		}
	}

	root_hash := tree.root
	doc := Lexicon_Sbom_Doc{
		name             = lex_name,
		about            = strings.clone(lexicon_metadata.metadata_about(&decl.metadata), context.temp_allocator),
		license          = lex_license,
		tree_hex         = hash_hexadecimal(root_hash[:]),
		home             = strings.clone(lexicon_metadata.metadata_home(&decl.metadata), context.temp_allocator),
		issues           = strings.clone(lexicon_metadata.metadata_issues(&decl.metadata), context.temp_allocator),
		security_contact = strings.clone(lexicon_metadata.metadata_security_contact(&decl.metadata), context.temp_allocator),
		funding          = strings.clone(lexicon_metadata.metadata_funding(&decl.metadata), context.temp_allocator),
		outputs          = outputs[:],
		inputs           = inputs[:],
		vulnerabilities  = vex_list[:],
	}
	unnumbered := lexicon_sbom_json(doc, timestamp, "")
	digest := blake3.hash(transmute([]u8)unnumbered)
	digest[6] = (digest[6] & 0x0F) | 0x80
	digest[8] = (digest[8] & 0x3F) | 0x80
	hex := hash_hexadecimal(digest[:16])
	serial := fmt.tprintf("urn:uuid:%s-%s-%s-%s-%s", hex[0:8], hex[8:12], hex[12:16], hex[16:20], hex[20:32])
	return lexicon_sbom_json(doc, timestamp, serial), len(doc.outputs) + len(doc.inputs), nil
}

@(private = "file")
lexicon_sbom_json :: proc(doc: Lexicon_Sbom_Doc, timestamp, serial: string) -> string {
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
	strings.write_string(b, "\"component\":{\"type\":\"application\",\"bom-ref\":")
	foundation.json_string_write(b, doc.name)
	strings.write_string(b, ",\"name\":")
	foundation.json_string_write(b, doc.name)
	strings.write_string(b, ",\"description\":")
	foundation.json_string_write(b, doc.about)
	strings.write_string(b, ",\"hashes\":[{\"alg\":\"BLAKE3\",\"content\":")
	foundation.json_string_write(b, doc.tree_hex)
	strings.write_string(b, "}],\"licenses\":[{\"expression\":")
	foundation.json_string_write(b, doc.license)
	strings.write_string(b, "}]")
	ref_count := 0
	ext_ref :: proc(b: ^strings.Builder, count: ^int, kind, url: string) {
		if url == "" {
			return
		}
		if count^ == 0 {
			strings.write_string(b, ",\"externalReferences\":[")
		} else {
			strings.write_byte(b, ',')
		}
		strings.write_string(b, "{\"type\":")
		foundation.json_string_write(b, kind)
		strings.write_string(b, ",\"url\":")
		foundation.json_string_write(b, url)
		strings.write_byte(b, '}')
		count^ += 1
	}
	ext_ref(b, &ref_count, "website", doc.home)
	ext_ref(b, &ref_count, "issue-tracker", doc.issues)
	ext_ref(b, &ref_count, "security-contact", doc.security_contact)
	ext_ref(b, &ref_count, "other", doc.funding)
	if ref_count > 0 {
		strings.write_byte(b, ']')
	}
	strings.write_string(b, "}},\"components\":[")
	comp_idx := 0
	for out in doc.outputs {
		if comp_idx > 0 {
			strings.write_byte(b, ',')
		}
		strings.write_string(b, "{\"type\":")
		foundation.json_string_write(b, COMPONENT_TYPE_NAMES[out.type])
		strings.write_string(b, ",\"bom-ref\":")
		foundation.json_string_write(b, out.reference)
		strings.write_string(b, ",\"name\":")
		foundation.json_string_write(b, out.name)
		strings.write_string(b, ",\"description\":")
		foundation.json_string_write(b, out.description)
		strings.write_string(b, ",\"licenses\":[{\"expression\":")
		foundation.json_string_write(b, out.license)
		strings.write_string(b, "}]}")
		comp_idx += 1
	}
	for inp in doc.inputs {
		if comp_idx > 0 {
			strings.write_byte(b, ',')
		}
		strings.write_string(b, "{\"type\":\"library\",\"bom-ref\":")
		foundation.json_string_write(b, inp.reference)
		strings.write_string(b, ",\"name\":")
		foundation.json_string_write(b, inp.name)
		if inp.commit != "" {
			strings.write_string(b, ",\"version\":")
			foundation.json_string_write(b, inp.commit)
		}
		strings.write_string(b, ",\"hashes\":[{\"alg\":\"BLAKE3\",\"content\":")
		foundation.json_string_write(b, inp.tree_hex)
		strings.write_string(b, "}]")
		if inp.address != "" {
			strings.write_string(b, ",\"externalReferences\":[{\"type\":\"vcs\",\"url\":")
			foundation.json_string_write(b, inp.address)
			strings.write_string(b, "}]")
		}
		strings.write_string(b, ",\"properties\":[{\"name\":\"modus:provenance\",\"value\":")
		foundation.json_string_write(b, inp.provenance)
		strings.write_string(b, "}]}")
		comp_idx += 1
	}
	strings.write_string(b, "],\"dependencies\":[{\"ref\":")
	foundation.json_string_write(b, doc.name)
	strings.write_string(b, ",\"dependsOn\":[")
	dep_idx := 0
	for out in doc.outputs {
		if dep_idx > 0 {
			strings.write_byte(b, ',')
		}
		foundation.json_string_write(b, out.reference)
		dep_idx += 1
	}
	for inp in doc.inputs {
		if dep_idx > 0 {
			strings.write_byte(b, ',')
		}
		foundation.json_string_write(b, inp.reference)
		dep_idx += 1
	}
	strings.write_string(b, "]}]")
	if len(doc.vulnerabilities) > 0 {
		strings.write_string(b, ",\"vulnerabilities\":[")
		for v, vi in doc.vulnerabilities {
			if vi > 0 {
				strings.write_byte(b, ',')
			}
			strings.write_string(b, "{\"id\":")
			foundation.json_string_write(b, v.id)
			strings.write_string(b, ",\"analysis\":{\"state\":")
			foundation.json_string_write(b, v.state)
			if v.note != "" {
				strings.write_string(b, ",\"detail\":")
				foundation.json_string_write(b, v.note)
			}
			strings.write_string(b, "},\"affects\":[{\"ref\":")
			foundation.json_string_write(b, v.affects_ref)
			strings.write_string(b, "}]}")
		}
		strings.write_byte(b, ']')
	}
	strings.write_string(b, "}\n")
	return strings.to_string(builder)
}
