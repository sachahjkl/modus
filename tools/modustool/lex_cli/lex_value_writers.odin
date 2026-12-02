// The two written forms of a canonical output: the JSON projection and the
// Lex notation (src/md/features/lex_json_projection.md, "The forms").
package lex_cli

import "core:fmt"
import "core:strconv"
import "core:strings"
import "modus:contract/blake3"
import "modus:contract/declaration_eval"
import "modus:contract/value_kinds"
import "modustool:foundation"

// Format property: the largest magnitude of an integer that every JSON
// reader keeps exactly (RFC 8259, section 6): 2^53 - 1.
JSON_EXACT_INTEGER_MOST :: 9007199254740991

// The written form of a value.
Value_Form :: enum u8 {
	Json, // The JSON projection.
	Lex, // The Lex notation, on one line.
}

// lex_write_output writes the value of a canonical output with the status
// Ok in form. The output must have passed declaration_eval.output_validate;
// the writer still checks each read, and gives a sentence for a value that
// the form cannot hold.
lex_write_output :: proc(builder: ^strings.Builder, output: []u8, form: Value_Form) -> (problem: string) {
	header, reader, refusal := declaration_eval.output_read_header(output)
	if refusal != .None {
		return fmt.tprintf("the canonical output is refused by its reader (%v)", refusal)
	}
	if header.status != .Ok {
		return "the canonical output holds a refusal, not a value"
	}
	problem = lex_write_value(builder, &reader, 0, form)
	if problem == "" && reader.offset != len(output) {
		return "the canonical output has bytes after its value"
	}
	return problem
}

@(private = "file")
lex_read_problem :: proc(refusal: declaration_eval.Output_Refusal) -> string {
	return fmt.tprintf("the canonical output is refused by its reader (%v)", refusal)
}

// lex_write_value writes one value at reader, at depth, in form.
lex_write_value :: proc(builder: ^strings.Builder, reader: ^declaration_eval.Output_Reader, depth: int, form: Value_Form) -> (problem: string) {
	if depth >= declaration_eval.OUTPUT_DEPTH_LIMIT {
		return fmt.tprintf("the value nests deeper than %d levels", declaration_eval.OUTPUT_DEPTH_LIMIT)
	}
	tag, tag_refusal := declaration_eval.output_read_tag(reader)
	if tag_refusal != .None {
		return lex_read_problem(tag_refusal)
	}
	switch tag {
	case .Integer:
		value, refusal := declaration_eval.output_read_i64(reader)
		if refusal != .None {
			return lex_read_problem(refusal)
		}
		switch form {
		case .Json:
			if value >= -JSON_EXACT_INTEGER_MOST && value <= JSON_EXACT_INTEGER_MOST {
				write_integer(builder, value)
			} else {
				strings.write_string(builder, "{\"$integer\":\"")
				write_integer(builder, value)
				strings.write_string(builder, "\"}")
			}
		case .Lex:
			write_integer(builder, value)
		}
	case .Integer_Unit:
		value, unit, refusal := declaration_eval.output_read_integer_unit(reader)
		if refusal != .None {
			return lex_read_problem(refusal)
		}
		// The text of a unit starts with the space that a log writes before it.
		unit_name := strings.trim_left_space(value_kinds.integer_unit_text(unit))
		if unit_name == "" {
			return "an integer has a unit that names no unit of Lex"
		}
		switch form {
		case .Json:
			strings.write_string(builder, "{\"$integer\":\"")
			write_integer(builder, value)
			strings.write_string(builder, "\",\"$unit\":\"")
			strings.write_string(builder, unit_name)
			strings.write_string(builder, "\"}")
		case .Lex:
			write_integer(builder, value)
			strings.write_byte(builder, ' ')
			strings.write_string(builder, unit_name)
		}
	case .Boolean:
		value, refusal := declaration_eval.output_read_u8(reader)
		if refusal != .None {
			return lex_read_problem(refusal)
		}
		if value > 1 {
			return lex_read_problem(.Bad_Boolean)
		}
		strings.write_string(builder, value == 1 ? "true" : "false")
	case .Text:
		text, refusal := declaration_eval.output_read_string(reader)
		if refusal != .None {
			return lex_read_problem(refusal)
		}
		write_text(builder, text, form)
	case .Member:
		name, refusal := declaration_eval.output_read_string(reader)
		if refusal != .None {
			return lex_read_problem(refusal)
		}
		switch form {
		case .Json:
			strings.write_string(builder, "{\"$member\":")
			write_text(builder, name, .Json)
			strings.write_byte(builder, '}')
		case .Lex:
			strings.write_byte(builder, '.')
			strings.write_string(builder, name)
		}
	case .Hash, .Module_Ref, .Tree_Ref:
		hash, refusal := declaration_eval.output_read_hash(reader)
		if refusal != .None {
			return lex_read_problem(refusal)
		}
		tag_name := tag == .Hash ? "hash" : tag == .Module_Ref ? "module" : "tree"
		switch form {
		case .Json:
			fmt.sbprintf(builder, "{{\"$%s\":\"", tag_name)
			write_hash(builder, hash)
			strings.write_string(builder, "\"}")
		case .Lex:
			if tag != .Hash {
				fmt.sbprintf(builder, "%s(", tag_name)
			}
			write_hash(builder, hash)
			if tag != .Hash {
				strings.write_byte(builder, ')')
			}
		}
	case .Follow_Ref:
		publisher, hash_refusal := declaration_eval.output_read_hash(reader)
		if hash_refusal != .None {
			return lex_read_problem(hash_refusal)
		}
		name, name_refusal := declaration_eval.output_read_string(reader)
		if name_refusal != .None {
			return lex_read_problem(name_refusal)
		}
		switch form {
		case .Json:
			strings.write_string(builder, "{\"$follow\":{\"name\":")
			write_text(builder, name, .Json)
			strings.write_string(builder, ",\"publisher\":\"")
			write_hash(builder, publisher)
			strings.write_string(builder, "\"}}")
		case .Lex:
			strings.write_string(builder, "follow(publisher = ")
			write_hash(builder, publisher)
			strings.write_string(builder, ", name = ")
			write_text(builder, name, .Lex)
			strings.write_byte(builder, ')')
		}
	case .Store_Ref:
		name, name_refusal := declaration_eval.output_read_string(reader)
		if name_refusal != .None {
			return lex_read_problem(name_refusal)
		}
		right_count, count_refusal := declaration_eval.output_read_u32(reader)
		if count_refusal != .None {
			return lex_read_problem(count_refusal)
		}
		switch form {
		case .Json:
			strings.write_string(builder, "{\"$store\":{\"name\":")
			write_text(builder, name, .Json)
			strings.write_string(builder, ",\"rights\":[")
		case .Lex:
			strings.write_string(builder, "store(")
			write_text(builder, name, .Lex)
		}
		for index in 0 ..< right_count {
			right, right_refusal := declaration_eval.output_read_string(reader)
			if right_refusal != .None {
				return lex_read_problem(right_refusal)
			}
			switch form {
			case .Json:
				if index > 0 {
					strings.write_byte(builder, ',')
				}
				write_text(builder, right, .Json)
			case .Lex:
				strings.write_string(builder, ", .")
				strings.write_string(builder, right)
			}
		}
		strings.write_string(builder, form == .Json ? "]}}" : ")")
	case .Recipe_Ref:
		recipe, recipe_refusal := declaration_eval.output_read_hash(reader)
		if recipe_refusal != .None {
			return lex_read_problem(recipe_refusal)
		}
		builder_hash, builder_refusal := declaration_eval.output_read_hash(reader)
		if builder_refusal != .None {
			return lex_read_problem(builder_refusal)
		}
		builder_entry, entry_refusal := declaration_eval.output_read_string(reader)
		if entry_refusal != .None {
			return lex_read_problem(entry_refusal)
		}
		switch form {
		case .Json:
			// The keys in byte order, as the fields of a record.
			strings.write_string(builder, "{\"$recipe\":{\"arguments\":")
			if problem = lex_write_value(builder, reader, depth + 1, form); problem != "" {
				return problem
			}
			strings.write_string(builder, ",\"builder\":")
			write_builder(builder, builder_hash, builder_entry, .Json)
			strings.write_string(builder, ",\"recipe\":\"")
			write_hash(builder, recipe)
			strings.write_string(builder, "\"}}")
		case .Lex:
			strings.write_string(builder, "recipe(")
			write_hash(builder, recipe)
			strings.write_string(builder, ", builder = ")
			write_builder(builder, builder_hash, builder_entry, .Lex)
			strings.write_string(builder, ", arguments = ")
			if problem = lex_write_value(builder, reader, depth + 1, form); problem != "" {
				return problem
			}
			strings.write_byte(builder, ')')
		}
	case .Entry_Ref:
		recipe, recipe_refusal := declaration_eval.output_read_hash(reader)
		if recipe_refusal != .None {
			return lex_read_problem(recipe_refusal)
		}
		name, name_refusal := declaration_eval.output_read_string(reader)
		if name_refusal != .None {
			return lex_read_problem(name_refusal)
		}
		write_builder(builder, recipe, name, form)
	case .List:
		count, refusal := declaration_eval.output_read_u32(reader)
		if refusal != .None {
			return lex_read_problem(refusal)
		}
		strings.write_byte(builder, '[')
		for index in 0 ..< count {
			if index > 0 {
				strings.write_string(builder, form == .Json ? "," : ", ")
			}
			if problem = lex_write_value(builder, reader, depth + 1, form); problem != "" {
				return problem
			}
		}
		strings.write_byte(builder, ']')
	case .Record:
		count, refusal := declaration_eval.output_read_u32(reader)
		if refusal != .None {
			return lex_read_problem(refusal)
		}
		if count == 0 {
			strings.write_string(builder, "{}")
			return ""
		}
		strings.write_string(builder, form == .Json ? "{" : "{ ")
		for index in 0 ..< count {
			name, name_refusal := declaration_eval.output_read_string(reader)
			if name_refusal != .None {
				return lex_read_problem(name_refusal)
			}
			// A JSON key that starts with "$" is a tag: a field name that is
			// not a Lex name could take its place.
			if !is_lex_name(name) {
				return fmt.tprintf("the record field %q is not a Lex name", name)
			}
			if index > 0 {
				strings.write_string(builder, form == .Json ? "," : ", ")
			}
			switch form {
			case .Json:
				write_text(builder, name, .Json)
				strings.write_byte(builder, ':')
			case .Lex:
				strings.write_string(builder, name)
				strings.write_string(builder, " = ")
			}
			if problem = lex_write_value(builder, reader, depth + 1, form); problem != "" {
				return problem
			}
		}
		strings.write_string(builder, form == .Json ? "}" : " }")
	case .Declaration_Ref:
		tree, tree_refusal := declaration_eval.output_read_hash(reader)
		if tree_refusal != .None {
			return lex_read_problem(tree_refusal)
		}
		override_count, count_refusal := declaration_eval.output_read_u32(reader)
		if count_refusal != .None {
			return lex_read_problem(count_refusal)
		}
		// A reference with no override is its tree; one with overrides
		// writes each as its path and its value, in order.
		if override_count == 0 {
			switch form {
			case .Json:
				strings.write_string(builder, "{\"$declaration\":\"")
				write_hash(builder, tree)
				strings.write_string(builder, "\"}")
			case .Lex:
				strings.write_string(builder, "declaration(")
				write_hash(builder, tree)
				strings.write_byte(builder, ')')
			}
			return ""
		}
		switch form {
		case .Json:
			strings.write_string(builder, "{\"$declaration\":{\"overrides\":[")
		case .Lex:
			strings.write_string(builder, "declaration(")
			write_hash(builder, tree)
			strings.write_string(builder, ") with { ")
		}
		for index in 0 ..< override_count {
			path, path_refusal := declaration_eval.output_read_string(reader)
			if path_refusal != .None {
				return lex_read_problem(path_refusal)
			}
			if index > 0 {
				strings.write_string(builder, form == .Json ? "," : ", ")
			}
			switch form {
			case .Json:
				strings.write_string(builder, "{\"path\":")
				write_text(builder, path, .Json)
				strings.write_string(builder, ",\"value\":")
			case .Lex:
				strings.write_string(builder, path)
				strings.write_string(builder, " = ")
			}
			if problem = lex_write_value(builder, reader, depth + 1, form); problem != "" {
				return problem
			}
			if form == .Json {
				strings.write_byte(builder, '}')
			}
		}
		switch form {
		case .Json:
			strings.write_string(builder, "],\"tree\":\"")
			write_hash(builder, tree)
			strings.write_string(builder, "\"}}")
		case .Lex:
			strings.write_string(builder, " }")
		}
	case .Plan, .Lexicon:
		tag_name := tag == .Plan ? "plan" : "lexicon"
		switch form {
		case .Json:
			fmt.sbprintf(builder, "{{\"$%s\":", tag_name)
			if problem = lex_write_value(builder, reader, depth + 1, form); problem != "" {
				return problem
			}
			strings.write_byte(builder, '}')
		case .Lex:
			fmt.sbprintf(builder, "%s ", tag_name)
			if problem = lex_write_value(builder, reader, depth + 1, form); problem != "" {
				return problem
			}
		}
	case .Described:
		switch form {
		case .Json:
			strings.write_string(builder, "{\"$described\":{\"value\":")
			if problem = lex_write_value(builder, reader, depth + 1, form); problem != "" {
				return problem
			}
			strings.write_string(builder, ",\"description\":")
			if problem = lex_write_value(builder, reader, depth + 1, form); problem != "" {
				return problem
			}
			strings.write_string(builder, "}}")
		case .Lex:
			strings.write_string(builder, "described(")
			if problem = lex_write_value(builder, reader, depth + 1, form); problem != "" {
				return problem
			}
			strings.write_string(builder, ", ")
			if problem = lex_write_value(builder, reader, depth + 1, form); problem != "" {
				return problem
			}
			strings.write_byte(builder, ')')
		}
	case .Flag_Set:
		count, count_refusal := declaration_eval.output_read_u32(reader)
		if count_refusal != .None {
			return lex_read_problem(count_refusal)
		}
		if form == .Json {
			strings.write_string(builder, "{\"$flag_set\":[")
		}
		for index in 0 ..< count {
			name, name_refusal := declaration_eval.output_read_string(reader)
			if name_refusal != .None {
				return lex_read_problem(name_refusal)
			}
			if index > 0 {
				strings.write_string(builder, form == .Json ? "," : " | ")
			}
			if form == .Json {
				write_text(builder, name, .Json)
			} else {
				strings.write_byte(builder, '.')
				strings.write_string(builder, name)
			}
		}
		if form == .Json {
			strings.write_string(builder, "]}")
		}
	}
	return ""
}

// write_builder writes a module file by its hash, or the output entry
// entry of the recipe hash: {"$entry": {"name", "recipe"}} in JSON.
@(private = "file")
write_builder :: proc(builder: ^strings.Builder, hash: blake3.Hash, entry: string, form: Value_Form) {
	if entry == "" {
		switch form {
		case .Json:
			strings.write_byte(builder, '"')
			write_hash(builder, hash)
			strings.write_byte(builder, '"')
		case .Lex:
			write_hash(builder, hash)
		}
		return
	}
	switch form {
	case .Json:
		strings.write_string(builder, "{\"$entry\":{\"name\":")
		write_text(builder, entry, .Json)
		strings.write_string(builder, ",\"recipe\":\"")
		write_hash(builder, hash)
		strings.write_string(builder, "\"}}")
	case .Lex:
		strings.write_string(builder, "entry(recipe = ")
		write_hash(builder, hash)
		strings.write_string(builder, ", name = ")
		write_text(builder, entry, .Lex)
		strings.write_byte(builder, ')')
	}
}

// is_lex_name says if text is a name of Lex: an ASCII letter or "_", then
// ASCII letters, digits or "_" (docs/LEX.md, "Names, reserved words, and
// comments").
is_lex_name :: proc(text: string) -> bool {
	if len(text) == 0 {
		return false
	}
	for character, index in transmute([]u8)text {
		letter := (character >= 'a' && character <= 'z') || (character >= 'A' && character <= 'Z') || character == '_'
		digit := character >= '0' && character <= '9'
		if !letter && !(digit && index > 0) {
			return false
		}
	}
	return true
}

@(private = "file")
write_integer :: proc(builder: ^strings.Builder, value: i64) {
	digits: [32]u8
	strings.write_string(builder, strconv.write_int(digits[:], value, 10))
}

@(private = "file")
write_hash :: proc(builder: ^strings.Builder, hash: blake3.Hash) {
	hexadecimal_digits := "0123456789abcdef"
	strings.write_string(builder, "blake3:")
	for byte_value in hash {
		strings.write_byte(builder, hexadecimal_digits[byte_value >> 4])
		strings.write_byte(builder, hexadecimal_digits[byte_value & 0x0F])
	}
}

// write_text writes a text as a JSON string (foundation.json_string_write)
// or as a Lex text literal.
write_text :: proc(builder: ^strings.Builder, text: string, form: Value_Form) {
	switch form {
	case .Json:
		foundation.json_string_write(builder, text)
	case .Lex:
		hexadecimal_digits := "0123456789abcdef"
		strings.write_byte(builder, '"')
		for character in transmute([]u8)text {
			switch {
			case character == '"':
				strings.write_string(builder, "\\\"")
			case character == '\\':
				strings.write_string(builder, "\\\\")
			case character == '$':
				// A "$" starts an interpolation in a Lex text.
				strings.write_string(builder, "\\$")
			case character < 0x20:
				strings.write_string(builder, "\\u{")
				strings.write_byte(builder, hexadecimal_digits[character >> 4])
				strings.write_byte(builder, hexadecimal_digits[character & 0x0F])
				strings.write_byte(builder, '}')
			case:
				strings.write_byte(builder, character)
			}
		}
		strings.write_byte(builder, '"')
	}
}
