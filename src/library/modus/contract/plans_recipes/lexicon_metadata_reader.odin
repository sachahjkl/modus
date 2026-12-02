// Pure reader and validator for lexicon metadata, first-level output
// descriptions, input source provenance, and referenced tree paths
// (src/md/features/lexicon_metadata.md).
//
// Operates directly on canonical declaration_eval output buffers with zero
// allocations so the lexicons service, console, and bill of materials read
// every field from one place.
package plans_recipes

import "modus:contract/declaration_eval"
import "modus:contract/lexicon_metadata"
import module "modus:contract/module"

// Kind of tree-relative path referenced by lexicon or output metadata.
Metadata_Path_Kind :: enum u8 {
	Documentation = 1,
	Changelog     = 2,
	Mark          = 3,
	Screenshot    = 4,
	License_Ref   = 5,
}

@(private)
detail_set :: proc "contextless" (detail: ^Lexicon_Refusal_Detail, mr: lexicon_metadata.Metadata_Refusal, field: string) {
	if detail == nil {
		return
	}
	detail^ = {metadata_refusal = mr}
	n := min(len(field), len(detail.field_bytes))
	copy(detail.field_bytes[:n], field[:n])
	detail.field_length = u8(n)
}

@(private = "file")
read_text_field :: proc "contextless" (reader: ^declaration_eval.Output_Reader) -> (text: string, ok: bool) {
	tag, tag_refusal := declaration_eval.output_read_tag(reader)
	if tag_refusal != .None || tag != .Text {
		return "", false
	}
	value, val_refusal := declaration_eval.output_read_string(reader)
	if val_refusal != .None {
		return "", false
	}
	return value, true
}

@(private = "file")
read_subjects_value :: proc "contextless" (reader: ^declaration_eval.Output_Reader, detail: ^Lexicon_Refusal_Detail, field_name: string) -> (subjects: module.Subjects, refusal: Lexicon_Refusal) {
	tag, tag_refusal := declaration_eval.output_read_tag(reader)
	if tag_refusal != .None {
		return {}, .Bad_Evaluation
	}
	switch tag {
	case .Member:
		name, name_refusal := declaration_eval.output_read_string(reader)
		if name_refusal != .None {
			return {}, .Bad_Evaluation
		}
		member, ok := lexicon_metadata.subject_of_member(name)
		if !ok {
			detail_set(detail, .Subject_Unknown, field_name)
			return {}, .Metadata_Refused
		}
		return {member}, .None
	case .Flag_Set:
		count, count_refusal := declaration_eval.output_read_u32(reader)
		if count_refusal != .None {
			return {}, .Bad_Evaluation
		}
		out: module.Subjects
		for _ in 0 ..< count {
			name, name_refusal := declaration_eval.output_read_string(reader)
			if name_refusal != .None {
				return {}, .Bad_Evaluation
			}
			member, ok := lexicon_metadata.subject_of_member(name)
			if !ok {
				detail_set(detail, .Subject_Unknown, field_name)
				return {}, .Metadata_Refused
			}
			out += {member}
		}
		return out, .None
	case .Integer, .Integer_Unit, .Boolean, .Text, .Hash, .Module_Ref, .Recipe_Ref, .Follow_Ref, .Store_Ref, .List, .Record, .Plan, .Lexicon, .Tree_Ref, .Declaration_Ref, .Entry_Ref, .Described:
		detail_set(detail, .Field_Type, field_name)
		return {}, .Metadata_Refused
	}
	return {}, .Bad_Evaluation
}

@(private = "file")
read_keywords_list :: proc "contextless" (reader: ^declaration_eval.Output_Reader, out_entries: []lexicon_metadata.Keyword_Entry, detail: ^Lexicon_Refusal_Detail) -> (count: int, refusal: Lexicon_Refusal) {
	tag, tag_refusal := declaration_eval.output_read_tag(reader)
	if tag_refusal != .None {
		return 0, .Bad_Evaluation
	}
	if tag != .List {
		detail_set(detail, .Field_Type, "keywords")
		return 0, .Metadata_Refused
	}
	n, count_refusal := declaration_eval.output_read_u32(reader)
	if count_refusal != .None {
		return 0, .Bad_Evaluation
	}
	if int(n) > lexicon_metadata.KEYWORDS_MOST {
		detail_set(detail, .Too_Many_Items, "keywords")
		return 0, .Metadata_Refused
	}
	seen: [lexicon_metadata.KEYWORDS_MOST]string
	for index in 0 ..< int(n) {
		word, ok := read_text_field(reader)
		if !ok {
			detail_set(detail, .Field_Type, "keywords")
			return 0, .Metadata_Refused
		}
		if mr := lexicon_metadata.keyword_validate(word); mr != .None {
			detail_set(detail, mr, "keywords")
			return 0, .Metadata_Refused
		}
		for earlier in seen[:index] {
			if earlier == word {
				detail_set(detail, .Keyword_Twice, "keywords")
				return 0, .Metadata_Refused
			}
		}
		seen[index] = word
		if index < len(out_entries) {
			copy(out_entries[index].bytes[:], word)
			out_entries[index].length = u8(len(word))
		}
	}
	return int(n), .None
}

@(private = "file")
read_screenshots_list :: proc "contextless" (
	reader: ^declaration_eval.Output_Reader,
	detail: ^Lexicon_Refusal_Detail,
	path_data: rawptr = nil,
	on_path: proc "contextless" (data: rawptr, kind: Metadata_Path_Kind, path: string) -> bool = nil,
) -> Lexicon_Refusal {
	tag, tag_refusal := declaration_eval.output_read_tag(reader)
	if tag_refusal != .None {
		return .Bad_Evaluation
	}
	if tag != .List {
		detail_set(detail, .Field_Type, "screenshots")
		return .Metadata_Refused
	}
	n, count_refusal := declaration_eval.output_read_u32(reader)
	if count_refusal != .None {
		return .Bad_Evaluation
	}
	if int(n) > lexicon_metadata.SCREENSHOTS_MOST {
		detail_set(detail, .Too_Many_Items, "screenshots")
		return .Metadata_Refused
	}
	for _ in 0 ..< n {
		item_tag, item_refusal := declaration_eval.output_read_tag(reader)
		if item_refusal != .None || item_tag != .Record {
			detail_set(detail, .Field_Type, "screenshots")
			return .Metadata_Refused
		}
		fcount, fref := declaration_eval.output_read_u32(reader)
		if fref != .None {
			return .Bad_Evaluation
		}
		has_path := false
		has_caption := false
		path_value := ""
		for _ in 0 ..< fcount {
			fname, nref := declaration_eval.output_read_string(reader)
			if nref != .None {
				return .Bad_Evaluation
			}
			switch fname {
			case "path":
				val, ok := read_text_field(reader)
				if !ok {
					detail_set(detail, .Field_Type, "screenshots")
					return .Metadata_Refused
				}
				if mr := lexicon_metadata.relative_path_validate(val, ".png"); mr != .None {
					detail_set(detail, mr, "screenshots")
					return .Metadata_Refused
				}
				path_value = val
				has_path = true
			case "caption":
				val, ok := read_text_field(reader)
				if !ok {
					detail_set(detail, .Field_Type, "screenshots")
					return .Metadata_Refused
				}
				if mr := lexicon_metadata.about_validate(val); mr != .None {
					detail_set(detail, mr, "screenshots")
					return .Metadata_Refused
				}
				has_caption = true
			case:
				detail_set(detail, .Field_Unknown, fname)
				return .Metadata_Refused
			}
		}
		if !has_path || !has_caption {
			detail_set(detail, .Field_Type, "screenshots")
			return .Metadata_Refused
		}
		if on_path != nil {
			_ = on_path(path_data, .Screenshot, path_value)
		}
	}
	return .None
}

@(private = "file")
read_lexicon_deprecated :: proc "contextless" (reader: ^declaration_eval.Output_Reader, meta: ^lexicon_metadata.Lexicon_Metadata, detail: ^Lexicon_Refusal_Detail) -> Lexicon_Refusal {
	tag, tag_refusal := declaration_eval.output_read_tag(reader)
	if tag_refusal != .None {
		return .Bad_Evaluation
	}
	if tag != .Record {
		detail_set(detail, .Field_Type, "deprecated")
		return .Metadata_Refused
	}
	fcount, fref := declaration_eval.output_read_u32(reader)
	if fref != .None {
		return .Bad_Evaluation
	}
	has_reason := false
	for _ in 0 ..< fcount {
		fname, nref := declaration_eval.output_read_string(reader)
		if nref != .None {
			return .Bad_Evaluation
		}
		switch fname {
		case "reason":
			val, ok := read_text_field(reader)
			if !ok {
				detail_set(detail, .Field_Type, "deprecated")
				return .Metadata_Refused
			}
			if len(val) == 0 || len(val) > lexicon_metadata.DEPRECATED_REASON_BYTES_MOST {
				detail_set(detail, .Deprecated_Reason_Empty, "deprecated")
				return .Metadata_Refused
			}
			if meta != nil {
				copy(meta.deprecated_reason_bytes[:], val)
				meta.deprecated_reason_length = u8(len(val))
			}
			has_reason = true
		case "successor":
			val, ok := read_text_field(reader)
			if !ok {
				detail_set(detail, .Field_Type, "deprecated")
				return .Metadata_Refused
			}
			if mr := lexicon_metadata.address_validate(val, false); mr != .None {
				detail_set(detail, .Deprecated_Successor_Not_Https, "deprecated")
				return .Metadata_Refused
			}
			if meta != nil {
				copy(meta.deprecated_successor_bytes[:], val)
				meta.deprecated_successor_length = u16(len(val))
			}
		case:
			detail_set(detail, .Field_Unknown, fname)
			return .Metadata_Refused
		}
	}
	if !has_reason {
		detail_set(detail, .Deprecated_Reason_Empty, "deprecated")
		return .Metadata_Refused
	}
	if meta != nil {
		meta.deprecated = true
	}
	return .None
}

@(private = "file")
read_output_deprecated :: proc "contextless" (reader: ^declaration_eval.Output_Reader, detail: ^Lexicon_Refusal_Detail) -> Lexicon_Refusal {
	tag, tag_refusal := declaration_eval.output_read_tag(reader)
	if tag_refusal != .None {
		return .Bad_Evaluation
	}
	if tag != .Record {
		detail_set(detail, .Field_Type, "deprecated")
		return .Metadata_Refused
	}
	fcount, fref := declaration_eval.output_read_u32(reader)
	if fref != .None {
		return .Bad_Evaluation
	}
	has_reason := false
	for _ in 0 ..< fcount {
		fname, nref := declaration_eval.output_read_string(reader)
		if nref != .None {
			return .Bad_Evaluation
		}
		switch fname {
		case "reason":
			val, ok := read_text_field(reader)
			if !ok {
				detail_set(detail, .Field_Type, "deprecated")
				return .Metadata_Refused
			}
			if len(val) == 0 || len(val) > lexicon_metadata.DEPRECATED_REASON_BYTES_MOST {
				detail_set(detail, .Deprecated_Reason_Empty, "deprecated")
				return .Metadata_Refused
			}
			has_reason = true
		case "replaced_by":
			val, ok := read_text_field(reader)
			if !ok {
				detail_set(detail, .Field_Type, "deprecated")
				return .Metadata_Refused
			}
			if !lex_field_name_valid(transmute([]u8)val) {
				detail_set(detail, .Deprecated_Replaced_By_Invalid, "deprecated")
				return .Metadata_Refused
			}
		case:
			detail_set(detail, .Field_Unknown, fname)
			return .Metadata_Refused
		}
	}
	if !has_reason {
		detail_set(detail, .Deprecated_Reason_Empty, "deprecated")
		return .Metadata_Refused
	}
	return .None
}

@(private = "file")
read_vulnerabilities_list :: proc "contextless" (
	reader: ^declaration_eval.Output_Reader,
	out_vulns: []lexicon_metadata.Vulnerability_Statement,
	detail: ^Lexicon_Refusal_Detail,
) -> (count: int, has_affected: bool, refusal: Lexicon_Refusal) {
	tag, tag_refusal := declaration_eval.output_read_tag(reader)
	if tag_refusal != .None {
		return 0, false, .Bad_Evaluation
	}
	if tag != .List {
		detail_set(detail, .Field_Type, "vulnerabilities")
		return 0, false, .Metadata_Refused
	}
	n, count_refusal := declaration_eval.output_read_u32(reader)
	if count_refusal != .None {
		return 0, false, .Bad_Evaluation
	}
	if int(n) > lexicon_metadata.VULNERABILITIES_MOST {
		detail_set(detail, .Too_Many_Items, "vulnerabilities")
		return 0, false, .Metadata_Refused
	}
	seen: [lexicon_metadata.VULNERABILITIES_MOST]string
	for index in 0 ..< int(n) {
		item_tag, item_ref := declaration_eval.output_read_tag(reader)
		if item_ref != .None || item_tag != .Record {
			detail_set(detail, .Field_Type, "vulnerabilities")
			return 0, false, .Metadata_Refused
		}
		fcount, fref := declaration_eval.output_read_u32(reader)
		if fref != .None {
			return 0, false, .Bad_Evaluation
		}
		id_val := ""
		state_val: lexicon_metadata.Vulnerability_State
		has_id := false
		has_state := false
		note_val := ""
		for _ in 0 ..< fcount {
			fname, nref := declaration_eval.output_read_string(reader)
			if nref != .None {
				return 0, false, .Bad_Evaluation
			}
			switch fname {
			case "id":
				val, ok := read_text_field(reader)
				if !ok {
					detail_set(detail, .Field_Type, "vulnerabilities")
					return 0, false, .Metadata_Refused
				}
				if mr := lexicon_metadata.vulnerability_id_validate(val); mr != .None {
					detail_set(detail, mr, "vulnerabilities")
					return 0, false, .Metadata_Refused
				}
				id_val = val
				has_id = true
			case "state":
				stag, sref := declaration_eval.output_read_tag(reader)
				if sref != .None || stag != .Member {
					detail_set(detail, .Vulnerability_State_Unknown, "vulnerabilities")
					return 0, false, .Metadata_Refused
				}
				mname, mref := declaration_eval.output_read_string(reader)
				if mref != .None {
					return 0, false, .Bad_Evaluation
				}
				st, sok := lexicon_metadata.vulnerability_state_of_member(mname)
				if !sok {
					detail_set(detail, .Vulnerability_State_Unknown, "vulnerabilities")
					return 0, false, .Metadata_Refused
				}
				state_val = st
				has_state = true
			case "note":
				val, ok := read_text_field(reader)
				if !ok {
					detail_set(detail, .Field_Type, "vulnerabilities")
					return 0, false, .Metadata_Refused
				}
				if len(val) > lexicon_metadata.VULNERABILITY_NOTE_BYTES_MOST {
					detail_set(detail, .About_Too_Long, "vulnerabilities")
					return 0, false, .Metadata_Refused
				}
				note_val = val
			case:
				detail_set(detail, .Field_Unknown, fname)
				return 0, false, .Metadata_Refused
			}
		}
		if !has_id || !has_state {
			detail_set(detail, .Field_Type, "vulnerabilities")
			return 0, false, .Metadata_Refused
		}
		if state_val == .Not_Affected && len(note_val) == 0 {
			detail_set(detail, .Vulnerability_Not_Affected_No_Note, "vulnerabilities")
			return 0, false, .Metadata_Refused
		}
		for earlier in seen[:index] {
			if earlier == id_val {
				detail_set(detail, .Vulnerability_Id_Twice, "vulnerabilities")
				return 0, false, .Metadata_Refused
			}
		}
		seen[index] = id_val
		if state_val == .Affected {
			has_affected = true
		}
		if index < len(out_vulns) {
			stmt: lexicon_metadata.Vulnerability_Statement
			copy(stmt.id_bytes[:], id_val)
			stmt.id_length = u8(len(id_val))
			stmt.state = state_val
			copy(stmt.note_bytes[:], note_val)
			stmt.note_length = u16(len(note_val))
			out_vulns[index] = stmt
		}
	}
	return int(n), has_affected, .None
}

// lexicon_metadata_field_read reads and validates one lexicon-level metadata
// field from reader into meta.
@(private)
lexicon_metadata_field_read :: proc "contextless" (
	field_name: string,
	reader: ^declaration_eval.Output_Reader,
	meta: ^lexicon_metadata.Lexicon_Metadata,
	detail: ^Lexicon_Refusal_Detail,
) -> (handled: bool, refusal: Lexicon_Refusal) {
	switch field_name {
	case "about":
		val, ok := read_text_field(reader)
		if !ok {
			detail_set(detail, .Field_Type, "about")
			return true, .Metadata_Refused
		}
		if mr := lexicon_metadata.about_validate(val); mr != .None {
			detail_set(detail, mr, "about")
			return true, .Metadata_Refused
		}
		if meta != nil {
			copy(meta.about_bytes[:], val)
			meta.about_length = u8(len(val))
		}
		return true, .None
	case "license":
		val, ok := read_text_field(reader)
		if !ok {
			detail_set(detail, .Field_Type, "license")
			return true, .Metadata_Refused
		}
		if mr := lexicon_metadata.spdx_validate(val); mr != .None {
			detail_set(detail, mr, "license")
			return true, .Metadata_Refused
		}
		if meta != nil {
			copy(meta.license_bytes[:], val)
			meta.license_length = u16(len(val))
		}
		return true, .None
	case "documentation":
		val, ok := read_text_field(reader)
		if !ok {
			detail_set(detail, .Field_Type, "documentation")
			return true, .Metadata_Refused
		}
		if mr := lexicon_metadata.relative_path_validate(val, ".md"); mr != .None {
			detail_set(detail, mr, "documentation")
			return true, .Metadata_Refused
		}
		if meta != nil {
			copy(meta.documentation_bytes[:], val)
			meta.documentation_length = u16(len(val))
		}
		return true, .None
	case "changelog":
		val, ok := read_text_field(reader)
		if !ok {
			detail_set(detail, .Field_Type, "changelog")
			return true, .Metadata_Refused
		}
		if mr := lexicon_metadata.relative_path_validate(val, ".md"); mr != .None {
			detail_set(detail, mr, "changelog")
			return true, .Metadata_Refused
		}
		if meta != nil {
			copy(meta.changelog_bytes[:], val)
			meta.changelog_length = u16(len(val))
		}
		return true, .None
	case "home":
		val, ok := read_text_field(reader)
		if !ok {
			detail_set(detail, .Field_Type, "home")
			return true, .Metadata_Refused
		}
		if mr := lexicon_metadata.address_validate(val, false); mr != .None {
			detail_set(detail, mr, "home")
			return true, .Metadata_Refused
		}
		if meta != nil {
			copy(meta.home_bytes[:], val)
			meta.home_length = u16(len(val))
		}
		return true, .None
	case "issues":
		val, ok := read_text_field(reader)
		if !ok {
			detail_set(detail, .Field_Type, "issues")
			return true, .Metadata_Refused
		}
		if mr := lexicon_metadata.address_validate(val, false); mr != .None {
			detail_set(detail, mr, "issues")
			return true, .Metadata_Refused
		}
		if meta != nil {
			copy(meta.issues_bytes[:], val)
			meta.issues_length = u16(len(val))
		}
		return true, .None
	case "security_contact":
		val, ok := read_text_field(reader)
		if !ok {
			detail_set(detail, .Field_Type, "security_contact")
			return true, .Metadata_Refused
		}
		if mr := lexicon_metadata.address_validate(val, true); mr != .None {
			detail_set(detail, mr, "security_contact")
			return true, .Metadata_Refused
		}
		if meta != nil {
			copy(meta.security_contact_bytes[:], val)
			meta.security_contact_length = u16(len(val))
		}
		return true, .None
	case "funding":
		val, ok := read_text_field(reader)
		if !ok {
			detail_set(detail, .Field_Type, "funding")
			return true, .Metadata_Refused
		}
		if mr := lexicon_metadata.address_validate(val, false); mr != .None {
			detail_set(detail, mr, "funding")
			return true, .Metadata_Refused
		}
		if meta != nil {
			copy(meta.funding_bytes[:], val)
			meta.funding_length = u16(len(val))
		}
		return true, .None
	case "mark":
		val, ok := read_text_field(reader)
		if !ok {
			detail_set(detail, .Field_Type, "mark")
			return true, .Metadata_Refused
		}
		if mr := lexicon_metadata.relative_path_validate(val, ".png"); mr != .None {
			detail_set(detail, mr, "mark")
			return true, .Metadata_Refused
		}
		if meta != nil {
			copy(meta.mark_bytes[:], val)
			meta.mark_length = u16(len(val))
		}
		return true, .None
	case "screenshots":
		return true, read_screenshots_list(reader, detail)
	case "subjects":
		subjects, ref := read_subjects_value(reader, detail, "subjects")
		if ref != .None {
			return true, ref
		}
		if meta != nil {
			meta.subjects = subjects
		}
		return true, .None
	case "keywords":
		entries: []lexicon_metadata.Keyword_Entry
		if meta != nil {
			entries = meta.keywords[:]
		}
		count, ref := read_keywords_list(reader, entries, detail)
		if ref != .None {
			return true, ref
		}
		if meta != nil {
			meta.keyword_count = u8(count)
		}
		return true, .None
	case "deprecated":
		return true, read_lexicon_deprecated(reader, meta, detail)
	}
	return false, .None
}

// output_description_record_read validates one description record attached by
// described(value, description) and fills summary / vulnerabilities when given.
@(private)
output_description_record_read :: proc "contextless" (
	reader: ^declaration_eval.Output_Reader,
	output_name: string,
	summary: ^lexicon_metadata.Output_Summary,
	out_vulns: []lexicon_metadata.Vulnerability_Statement,
	detail: ^Lexicon_Refusal_Detail,
	path_data: rawptr = nil,
	on_path: proc "contextless" (data: rawptr, kind: Metadata_Path_Kind, path: string) -> bool = nil,
) -> (vuln_count: int, refusal: Lexicon_Refusal) {
	tag, tag_ref := declaration_eval.output_read_tag(reader)
	if tag_ref != .None || tag != .Record {
		detail_set(detail, .Output_Without_About, output_name)
		return 0, .Output_Without_About
	}
	fcount, fref := declaration_eval.output_read_u32(reader)
	if fref != .None {
		return 0, .Bad_Evaluation
	}
	has_about := false
	if summary != nil {
		summary^ = {}
		n := min(len(output_name), len(summary.name_bytes))
		copy(summary.name_bytes[:n], output_name[:n])
		summary.name_length = u8(n)
	}
	for _ in 0 ..< fcount {
		fname, nref := declaration_eval.output_read_string(reader)
		if nref != .None {
			return 0, .Bad_Evaluation
		}
		switch fname {
		case "about":
			val, ok := read_text_field(reader)
			if !ok {
				detail_set(detail, .Field_Type, "about")
				return 0, .Metadata_Refused
			}
			if mr := lexicon_metadata.about_validate(val); mr != .None {
				detail_set(detail, mr, "about")
				return 0, .Metadata_Refused
			}
			if summary != nil {
				copy(summary.about_bytes[:], val)
				summary.about_length = u8(len(val))
			}
			has_about = true
		case "documentation":
			val, ok := read_text_field(reader)
			if !ok {
				detail_set(detail, .Field_Type, "documentation")
				return 0, .Metadata_Refused
			}
			if mr := lexicon_metadata.relative_path_validate(val, ".md"); mr != .None {
				detail_set(detail, mr, "documentation")
				return 0, .Metadata_Refused
			}
			if on_path != nil {
				_ = on_path(path_data, .Documentation, val)
			}
		case "license":
			val, ok := read_text_field(reader)
			if !ok {
				detail_set(detail, .Field_Type, "license")
				return 0, .Metadata_Refused
			}
			if on_path != nil {
				Visit :: struct {
					data: rawptr,
					cb:   proc "contextless" (data: rawptr, kind: Metadata_Path_Kind, path: string) -> bool,
				}
				v := Visit{data = path_data, cb = on_path}
				if mr := lexicon_metadata.spdx_validate_with_refs(val, &v, proc "contextless" (d: rawptr, ref_name: string) -> bool {
					vp := (^Visit)(d)
					return vp.cb(vp.data, .License_Ref, ref_name)
				}); mr != .None {
					detail_set(detail, mr, "license")
					return 0, .Metadata_Refused
				}
			} else if mr := lexicon_metadata.spdx_validate(val); mr != .None {
				detail_set(detail, mr, "license")
				return 0, .Metadata_Refused
			}
			if summary != nil {
				copy(summary.license_bytes[:], val)
				summary.license_length = u16(len(val))
			}
		case "home":
			val, ok := read_text_field(reader)
			if !ok {
				detail_set(detail, .Field_Type, "home")
				return 0, .Metadata_Refused
			}
			if mr := lexicon_metadata.address_validate(val, false); mr != .None {
				detail_set(detail, mr, "home")
				return 0, .Metadata_Refused
			}
		case "mark":
			val, ok := read_text_field(reader)
			if !ok {
				detail_set(detail, .Field_Type, "mark")
				return 0, .Metadata_Refused
			}
			if mr := lexicon_metadata.relative_path_validate(val, ".png"); mr != .None {
				detail_set(detail, mr, "mark")
				return 0, .Metadata_Refused
			}
			if on_path != nil {
				_ = on_path(path_data, .Mark, val)
			}
		case "screenshots":
			if ref := read_screenshots_list(reader, detail, path_data, on_path); ref != .None {
				return 0, ref
			}
		case "subjects":
			subjects, ref := read_subjects_value(reader, detail, "subjects")
			if ref != .None {
				return 0, ref
			}
			if summary != nil {
				summary.subjects = subjects
			}
		case "keywords":
			if _, ref := read_keywords_list(reader, nil, detail); ref != .None {
				return 0, ref
			}
		case "category":
			ctag, cref := declaration_eval.output_read_tag(reader)
			if cref != .None || ctag != .Member {
				detail_set(detail, .Category_Unknown, "category")
				return 0, .Metadata_Refused
			}
			cname, nref2 := declaration_eval.output_read_string(reader)
			if nref2 != .None {
				return 0, .Bad_Evaluation
			}
			cat, cok := lexicon_metadata.category_of_member(cname)
			if !cok {
				detail_set(detail, .Category_Unknown, "category")
				return 0, .Metadata_Refused
			}
			if summary != nil {
				summary.category = cat
			}
		case "deprecated":
			if ref := read_output_deprecated(reader, detail); ref != .None {
				return 0, ref
			}
			if summary != nil {
				summary.deprecated = true
			}
		case "vulnerabilities":
			vc, affected, ref := read_vulnerabilities_list(reader, out_vulns, detail)
			if ref != .None {
				return 0, ref
			}
			vuln_count = vc
			if summary != nil {
				summary.has_affected_cve = affected
			}
		case:
			detail_set(detail, .Field_Unknown, fname)
			return 0, .Metadata_Refused
		}
	}
	if !has_about {
		detail_set(detail, .Output_Without_About, output_name)
		return 0, .Output_Without_About
	}
	return vuln_count, .None
}

// lexicon_outputs_validate checks that `outputs` is a record where every
// first-level field is wrapped in `described(value, { about = "...", ... })`.
@(private)
lexicon_outputs_validate :: proc "contextless" (reader: ^declaration_eval.Output_Reader, detail: ^Lexicon_Refusal_Detail) -> Lexicon_Refusal {
	tag, tag_ref := declaration_eval.output_read_tag(reader)
	if tag_ref != .None {
		return .Bad_Evaluation
	}
	if tag != .Record {
		detail_set(detail, .Field_Type, "outputs")
		return .Metadata_Refused
	}
	count, count_ref := declaration_eval.output_read_u32(reader)
	if count_ref != .None {
		return .Bad_Evaluation
	}
	for _ in 0 ..< count {
		out_name, name_ref := declaration_eval.output_read_string(reader)
		if name_ref != .None {
			return .Bad_Evaluation
		}
		vtag, vref := declaration_eval.output_read_tag(reader)
		if vref != .None {
			return .Bad_Evaluation
		}
		if vtag != .Described {
			detail_set(detail, .Output_Without_About, out_name)
			return .Output_Without_About
		}
		if declaration_eval.output_skip_value(reader, 3) != .None {
			return .Bad_Evaluation
		}
		if _, ref := output_description_record_read(reader, out_name, nil, nil, detail); ref != .None {
			return ref
		}
	}
	return .None
}

// lexicon_outputs_metadata_read reads first-level output summaries directly
// from a canonical lexicon evaluation output buffer.
lexicon_outputs_metadata_read :: proc "contextless" (evaluation: []u8, out: []lexicon_metadata.Output_Summary) -> (count: int, refusal: Lexicon_Refusal) {
	_, reader, href := declaration_eval.output_read_header(evaluation)
	if href != .None {
		return 0, .Bad_Evaluation
	}
	if t1, r1 := declaration_eval.output_read_tag(&reader); r1 != .None || t1 != .Lexicon {
		return 0, .Not_A_Lexicon
	}
	if t2, r2 := declaration_eval.output_read_tag(&reader); r2 != .None || t2 != .Record {
		return 0, .Not_A_Lexicon
	}
	fcount, cref := declaration_eval.output_read_u32(&reader)
	if cref != .None {
		return 0, .Bad_Evaluation
	}
	for _ in 0 ..< fcount {
		fname, nref := declaration_eval.output_read_string(&reader)
		if nref != .None {
			return 0, .Bad_Evaluation
		}
		if fname != "outputs" {
			if declaration_eval.output_skip_value(&reader, 2) != .None {
				return 0, .Bad_Evaluation
			}
			continue
		}
		otag, oref := declaration_eval.output_read_tag(&reader)
		if oref != .None || otag != .Record {
			return 0, .Bad_Evaluation
		}
		ocount, ocref := declaration_eval.output_read_u32(&reader)
		if ocref != .None {
			return 0, .Bad_Evaluation
		}
		for index in 0 ..< int(ocount) {
			oname, onref := declaration_eval.output_read_string(&reader)
			if onref != .None {
				return 0, .Bad_Evaluation
			}
			vtag, vref := declaration_eval.output_read_tag(&reader)
			if vref != .None {
				return 0, .Bad_Evaluation
			}
			if vtag != .Described {
				return 0, .Output_Without_About
			}
			if declaration_eval.output_skip_value(&reader, 3) != .None {
				return 0, .Bad_Evaluation
			}
			slot: ^lexicon_metadata.Output_Summary = index < len(out) ? &out[index] : nil
			if _, dref := output_description_record_read(&reader, oname, slot, nil, nil); dref != .None {
				return 0, dref
			}
		}
		return int(ocount), .None
	}
	return 0, .None
}

// lexicon_output_description_read reads the summary and vulnerability
// statements for one named first-level output of a canonical lexicon evaluation.
lexicon_output_description_read :: proc "contextless" (
	evaluation: []u8,
	output_name: string,
	summary: ^lexicon_metadata.Output_Summary,
	out_vulns: []lexicon_metadata.Vulnerability_Statement,
) -> (vuln_count: int, found: bool, refusal: Lexicon_Refusal) {
	_, reader, href := declaration_eval.output_read_header(evaluation)
	if href != .None {
		return 0, false, .Bad_Evaluation
	}
	if t1, r1 := declaration_eval.output_read_tag(&reader); r1 != .None || t1 != .Lexicon {
		return 0, false, .Not_A_Lexicon
	}
	if t2, r2 := declaration_eval.output_read_tag(&reader); r2 != .None || t2 != .Record {
		return 0, false, .Not_A_Lexicon
	}
	fcount, cref := declaration_eval.output_read_u32(&reader)
	if cref != .None {
		return 0, false, .Bad_Evaluation
	}
	for _ in 0 ..< fcount {
		fname, nref := declaration_eval.output_read_string(&reader)
		if nref != .None {
			return 0, false, .Bad_Evaluation
		}
		if fname != "outputs" {
			if declaration_eval.output_skip_value(&reader, 2) != .None {
				return 0, false, .Bad_Evaluation
			}
			continue
		}
		otag, oref := declaration_eval.output_read_tag(&reader)
		if oref != .None || otag != .Record {
			return 0, false, .Bad_Evaluation
		}
		ocount, ocref := declaration_eval.output_read_u32(&reader)
		if ocref != .None {
			return 0, false, .Bad_Evaluation
		}
		for _ in 0 ..< ocount {
			oname, onref := declaration_eval.output_read_string(&reader)
			if onref != .None {
				return 0, false, .Bad_Evaluation
			}
			if oname != output_name {
				if declaration_eval.output_skip_value(&reader, 3) != .None {
					return 0, false, .Bad_Evaluation
				}
				continue
			}
			vtag, vref := declaration_eval.output_read_tag(&reader)
			if vref != .None {
				return 0, false, .Bad_Evaluation
			}
			if vtag != .Described {
				return 0, true, .Output_Without_About
			}
			if declaration_eval.output_skip_value(&reader, 3) != .None {
				return 0, false, .Bad_Evaluation
			}
			vc, dref := output_description_record_read(&reader, oname, summary, out_vulns, nil)
			return vc, true, dref
		}
		return 0, false, .None
	}
	return 0, false, .None
}

// lexicon_inputs_sources_read reads each input's source kind and declared
// provenance from the `inputs` record of a canonical lexicon evaluation.
lexicon_inputs_sources_read :: proc "contextless" (evaluation: []u8, out: []Lexicon_Input_Source) -> (count: int, refusal: Lexicon_Refusal) {
	_, reader, href := declaration_eval.output_read_header(evaluation)
	if href != .None {
		return 0, .Bad_Evaluation
	}
	if t1, r1 := declaration_eval.output_read_tag(&reader); r1 != .None || t1 != .Lexicon {
		return 0, .Not_A_Lexicon
	}
	if t2, r2 := declaration_eval.output_read_tag(&reader); r2 != .None || t2 != .Record {
		return 0, .Not_A_Lexicon
	}
	fcount, cref := declaration_eval.output_read_u32(&reader)
	if cref != .None {
		return 0, .Bad_Evaluation
	}
	for _ in 0 ..< fcount {
		fname, nref := declaration_eval.output_read_string(&reader)
		if nref != .None {
			return 0, .Bad_Evaluation
		}
		if fname != "inputs" {
			if declaration_eval.output_skip_value(&reader, 2) != .None {
				return 0, .Bad_Evaluation
			}
			continue
		}
		itag, iref := declaration_eval.output_read_tag(&reader)
		if iref != .None || itag != .Record {
			return 0, .Bad_Evaluation
		}
		icount, icref := declaration_eval.output_read_u32(&reader)
		if icref != .None {
			return 0, .Bad_Evaluation
		}
		for index in 0 ..< int(icount) {
			iname, inref := declaration_eval.output_read_string(&reader)
			if inref != .None {
				return 0, .Bad_Evaluation
			}
			item: Lexicon_Input_Source
			n := min(len(iname), len(item.name_bytes))
			copy(item.name_bytes[:n], iname[:n])
			item.name_length = u8(n)
			item.provenance = .Source

			vstart := reader.offset
			vtag, vref := declaration_eval.output_read_tag(&reader)
			if vref != .None {
				return 0, .Bad_Evaluation
			}
			if vtag == .Record {
				sfcount, sfref := declaration_eval.output_read_u32(&reader)
				if sfref != .None {
					return 0, .Bad_Evaluation
				}
				for _ in 0 ..< sfcount {
					sfname, sfnref := declaration_eval.output_read_string(&reader)
					if sfnref != .None {
						return 0, .Bad_Evaluation
					}
					switch sfname {
					case "kind":
						if ktext, kok := read_text_field(&reader); kok {
							kn := min(len(ktext), len(item.kind_bytes))
							copy(item.kind_bytes[:kn], ktext[:kn])
							item.kind_length = u8(kn)
						} else {
							return 0, .Bad_Evaluation
						}
					case "provenance":
						ptag, pref := declaration_eval.output_read_tag(&reader)
						if pref != .None || ptag != .Member {
							return 0, .Bad_Evaluation
						}
						pname, pnref := declaration_eval.output_read_string(&reader)
						if pnref != .None {
							return 0, .Bad_Evaluation
						}
						if prov, pok := lexicon_metadata.source_provenance_of_member(pname); pok {
							item.provenance = prov
						}
					case:
						if declaration_eval.output_skip_value(&reader, 4) != .None {
							return 0, .Bad_Evaluation
						}
					}
				}
			} else {
				reader.offset = vstart
				if declaration_eval.output_skip_value(&reader, 3) != .None {
					return 0, .Bad_Evaluation
				}
				copy(item.kind_bytes[:], "declaration")
				item.kind_length = u8(len("declaration"))
			}
			if index < len(out) {
				out[index] = item
			}
		}
		return int(icount), .None
	}
	return 0, .None
}

// lexicon_metadata_paths_visit visits every tree-relative path referenced by
// lexicon metadata and first-level output descriptions (documentation,
// changelog, mark, screenshots, and LicenseRef-<name> names) so a tree holder
// can verify Path_Absent and Mark_Not_Square with zero duplication.
lexicon_metadata_paths_visit :: proc "contextless" (
	evaluation: []u8,
	data: rawptr,
	visit: proc "contextless" (data: rawptr, kind: Metadata_Path_Kind, path: string) -> bool,
) -> Lexicon_Refusal {
	_, reader, href := declaration_eval.output_read_header(evaluation)
	if href != .None {
		return .Bad_Evaluation
	}
	if t1, r1 := declaration_eval.output_read_tag(&reader); r1 != .None || t1 != .Lexicon {
		return .Not_A_Lexicon
	}
	if t2, r2 := declaration_eval.output_read_tag(&reader); r2 != .None || t2 != .Record {
		return .Not_A_Lexicon
	}
	fcount, cref := declaration_eval.output_read_u32(&reader)
	if cref != .None {
		return .Bad_Evaluation
	}
	Ref_Visit :: struct {
		data: rawptr,
		cb:   proc "contextless" (data: rawptr, kind: Metadata_Path_Kind, path: string) -> bool,
	}
	rv := Ref_Visit{data = data, cb = visit}
	for _ in 0 ..< fcount {
		fname, nref := declaration_eval.output_read_string(&reader)
		if nref != .None {
			return .Bad_Evaluation
		}
		switch fname {
		case "documentation":
			if val, ok := read_text_field(&reader); ok {
				if !visit(data, .Documentation, val) {
					return .Path_Absent
				}
			} else {
				return .Bad_Evaluation
			}
		case "changelog":
			if val, ok := read_text_field(&reader); ok {
				if !visit(data, .Changelog, val) {
					return .Path_Absent
				}
			} else {
				return .Bad_Evaluation
			}
		case "mark":
			if val, ok := read_text_field(&reader); ok {
				if !visit(data, .Mark, val) {
					return .Path_Absent
				}
			} else {
				return .Bad_Evaluation
			}
		case "license":
			if val, ok := read_text_field(&reader); ok {
				stopped := false
				Ref_Stop :: struct {
					inner:   ^Ref_Visit,
					stopped: ^bool,
				}
				rs := Ref_Stop{inner = &rv, stopped = &stopped}
				_ = lexicon_metadata.spdx_validate_with_refs(val, &rs, proc "contextless" (d: rawptr, ref_name: string) -> bool {
					s := (^Ref_Stop)(d)
					if !s.inner.cb(s.inner.data, .License_Ref, ref_name) {
						s.stopped^ = true
						return false
					}
					return true
				})
				if stopped {
					return .Path_Absent
				}
			} else {
				return .Bad_Evaluation
			}
		case "screenshots":
			if ref := read_screenshots_list(&reader, nil, data, visit); ref != .None {
				return ref
			}
		case "outputs":
			otag, oref := declaration_eval.output_read_tag(&reader)
			if oref != .None || otag != .Record {
				return .Bad_Evaluation
			}
			ocount, ocref := declaration_eval.output_read_u32(&reader)
			if ocref != .None {
				return .Bad_Evaluation
			}
			for _ in 0 ..< ocount {
				oname, onref := declaration_eval.output_read_string(&reader)
				if onref != .None {
					return .Bad_Evaluation
				}
				vtag, vref := declaration_eval.output_read_tag(&reader)
				if vref != .None || vtag != .Described {
					return .Output_Without_About
				}
				if declaration_eval.output_skip_value(&reader, 3) != .None {
					return .Bad_Evaluation
				}
				if _, dref := output_description_record_read(&reader, oname, nil, nil, nil, data, visit); dref != .None {
					return dref
				}
			}
		case:
			if declaration_eval.output_skip_value(&reader, 2) != .None {
				return .Bad_Evaluation
			}
		}
	}
	return .None
}
