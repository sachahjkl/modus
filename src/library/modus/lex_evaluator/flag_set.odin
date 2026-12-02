// The flag set `.read | .write`: the operator "|" on members and sets, and
// the typing of a set by the enum of its receiver
// (src/md/features/flag_sets.md).
package lex_evaluator

import module "modus:contract/module"
import "modus:lex_parser"

// The largest value of a member that a flag set holds. Format property: a
// call carries the set in one register of 64 bits, and bit n is the member
// of value n.
FLAG_SET_MEMBER_VALUE_MOST :: 63

// One operand of "|": the names of untyped members, or the bits of typed
// ones with their enum.
@(private = "file")
Set_Operand :: struct {
	typed:      bool,
	file:       []u8,
	enum_index: u32,
	bits:       u64,
	names:      []Value,
	lone:       [1]Value, // The storage of names for one member alone.
}

// Where a refusal of a flag set points, and the call that it is an
// argument of, when there is one.
@(private = "file")
Set_Place :: struct {
	chunk_id:  u16,
	node:      lex_parser.Node_Index,
	command:   string,
	parameter: int,
}

// vm_flag_set gives the flag set of the members of left and right. Two
// untyped operands give an untyped set; a typed operand types the other.
@(private)
vm_flag_set :: proc "contextless" (eval: ^Evaluation, left, right: Value, chunk_id: u16, node_idx: lex_parser.Node_Index) -> (result: Value, ok: bool) {
	place := Set_Place{chunk_id = chunk_id, node = node_idx}
	left_operand, right_operand: Set_Operand
	set_operand_read(eval, &left_operand, left, place) or_return
	set_operand_read(eval, &right_operand, right, place) or_return
	if !left_operand.typed && !right_operand.typed {
		return flag_set_merge(eval, left_operand.names, right_operand.names, place)
	}
	file, enum_index := left_operand.file, left_operand.enum_index
	if !left_operand.typed {
		file, enum_index = right_operand.file, right_operand.enum_index
	}
	if left_operand.typed && right_operand.typed && !module.enums_equal(left_operand.file, left_operand.enum_index, right_operand.file, right_operand.enum_index) {
		return refuse(eval, {refusal = .Set_Enums_Differ, chunk_id = chunk_id, node = node_idx, file = left_operand.file, detail = left_operand.enum_index, other_file = right_operand.file, other_detail = right_operand.enum_index})
	}
	left_bits := set_operand_bits(eval, &left_operand, file, enum_index, place) or_return
	right_bits := set_operand_bits(eval, &right_operand, file, enum_index, place) or_return
	if common := left_bits & right_bits; common != 0 {
		return refuse_member_twice_of_bits(eval, file, enum_index, common, place)
	}
	return enum_set_value(eval, file, enum_index, left_bits | right_bits, place)
}

// flag_set_typed types a member, a typed member or a flag set by the enum
// of the parameter that receives it: the value of each member is its bit.
// It refuses a member that the enum does not have, and a typed operand of
// another enum.
@(private)
flag_set_typed :: proc "contextless" (eval: ^Evaluation, value: Value, file: []u8, enum_index: u32, chunk_id: u16, node_idx: lex_parser.Node_Index, command: string, parameter: int) -> (result: Value, ok: bool) {
	place := Set_Place{chunk_id = chunk_id, node = node_idx, command = command, parameter = parameter}
	operand: Set_Operand
	set_operand_read(eval, &operand, value, place) or_return
	if operand.typed && !module.enums_equal(operand.file, operand.enum_index, file, enum_index) {
		return refuse(eval, {refusal = .Set_Enums_Differ, chunk_id = chunk_id, node = node_idx, command = command, parameter = parameter, file = operand.file, detail = operand.enum_index, other_file = file, other_detail = enum_index})
	}
	bits := set_operand_bits(eval, &operand, file, enum_index, place) or_return
	return enum_set_value(eval, file, enum_index, bits, place)
}

// flag_set_write writes the members of a typed set joined by " | ", in the
// order of their values: `.read | .write`. A bit that names no member is
// written as its number. It gives the count of bytes of the whole text,
// also past the end of out.
flag_set_write :: proc "contextless" (file: []u8, enum_index: u32, bits: u64, out: []u8) -> int {
	written := 0
	described, problem := module.enum_type(file, enum_index)
	first := true
	for bit in 0 ..= FLAG_SET_MEMBER_VALUE_MOST {
		if bits & (u64(1) << uint(bit)) == 0 {
			continue
		}
		if !first {
			text_put(out, &written, " | ")
		}
		first = false
		name, found := "", false
		if problem == .None {
			name, found = module.enum_name_of_value(file, described, i64(bit))
		}
		if found {
			text_put(out, &written, ".")
			text_put(out, &written, name)
			continue
		}
		digits: [2]u8
		count := 0
		if bit >= 10 {
			digits[count] = u8('0' + bit / 10)
			count += 1
		}
		digits[count] = u8('0' + bit % 10)
		count += 1
		text_put(out, &written, string(digits[:count]))
	}
	return written
}

@(private = "file")
text_put :: proc "contextless" (out: []u8, written: ^int, text: string) {
	for index in 0 ..< len(text) {
		if written^ < len(out) {
			out[written^] = text[index]
		}
		written^ += 1
	}
}

@(private = "file")
set_operand_read :: proc "contextless" (eval: ^Evaluation, operand: ^Set_Operand, value: Value, place: Set_Place) -> bool {
	switch value.kind {
	case .Member:
		operand.lone[0] = value
		operand.names = operand.lone[:]
		return true
	case .Flag_Set:
		operand.names = flag_set_members_of(eval, value)
		return true
	case .Enum:
		host := value_to_host(eval, value)
		if host.integer < 0 || host.integer > FLAG_SET_MEMBER_VALUE_MOST {
			refuse(eval, {refusal = .Not_A_Flag_Set, chunk_id = place.chunk_id, node = place.node, command = place.command, parameter = place.parameter, left = host.integer, file = host.file, detail = host.detail})
			return false
		}
		operand.typed, operand.file, operand.enum_index = true, host.file, host.detail
		operand.bits = u64(1) << uint(host.integer)
		return true
	case .Enum_Set:
		host := value_to_host(eval, value)
		operand.typed, operand.file, operand.enum_index = true, host.file, host.detail
		operand.bits = u64(host.integer)
		return true
	case .None, .Integer, .Text, .Record, .Handle, .Table, .Bytes, .Stream, .Record_Input, .Record_Literal, .Function, .List, .Hash, .Boolean, .Record_With, .Module_Ref, .Recipe_Ref, .Follow_Ref, .Store_Ref, .Plan_Value, .Lexicon_Value, .Tree_Ref, .Described:
	}
	refuse(eval, {refusal = .Set_Operand_Kind, chunk_id = place.chunk_id, node = place.node, command = place.command, parameter = place.parameter, operator = .Flag_Set, left_kind = value.kind})
	return false
}

// member_node gives the node of the name of an untyped member when it is
// in the chunk of the refusal, else the node of the operator.
@(private = "file")
member_node :: proc "contextless" (member: Value, place: Set_Place) -> lex_parser.Node_Index {
	if member.kind == .Member && member.aux == place.chunk_id {
		return lex_parser.Node_Index(i32(u32(member.data)))
	}
	return place.node
}

// set_operand_bits gives the bits of an operand in an enum: the bits of a
// typed operand, or the value of each untyped member as its bit.
@(private = "file")
set_operand_bits :: proc "contextless" (eval: ^Evaluation, operand: ^Set_Operand, file: []u8, enum_index: u32, place: Set_Place) -> (bits: u64, ok: bool) {
	if operand.typed {
		return operand.bits, true
	}
	for member in operand.names {
		name := member_name_of(eval, member)
		value, found := enum_member_value(file, enum_index, name)
		node := member_node(member, place)
		if !found {
			refuse(eval, {refusal = .Member_Unknown, chunk_id = place.chunk_id, node = node, command = place.command, parameter = place.parameter, field = name, file = file, detail = enum_index})
			return 0, false
		}
		if value < 0 || value > FLAG_SET_MEMBER_VALUE_MOST {
			refuse(eval, {refusal = .Not_A_Flag_Set, chunk_id = place.chunk_id, node = node, command = place.command, parameter = place.parameter, field = name, left = value, file = file, detail = enum_index})
			return 0, false
		}
		bit := u64(1) << uint(value)
		if bits & bit != 0 {
			refuse(eval, {refusal = .Set_Member_Twice, chunk_id = place.chunk_id, node = node, command = place.command, parameter = place.parameter, field = name})
			return 0, false
		}
		bits |= bit
	}
	return bits, true
}

// flag_set_merge joins two untyped sets, each in the byte order of its
// names, into one in that order. A name on both sides is refused.
@(private = "file")
flag_set_merge :: proc "contextless" (eval: ^Evaluation, left, right: []Value, place: Set_Place) -> (Value, bool) {
	total := len(left) + len(right)
	if !charge_steps(eval, u32(1 + total / 8), place.chunk_id, place.node) {
		return {}, false
	}
	if total > len(eval.list_items) - eval.list_item_count {
		return refuse(eval, {refusal = .Lists_Full, chunk_id = place.chunk_id, node = place.node})
	}
	first := eval.list_item_count
	out := eval.list_items[first:first + total]
	left_index, right_index, written := 0, 0, 0
	for left_index < len(left) || right_index < len(right) {
		take_left := right_index >= len(right)
		if left_index < len(left) && right_index < len(right) {
			left_name := member_name_of(eval, left[left_index])
			right_name := member_name_of(eval, right[right_index])
			order := str_cmp(left_name, right_name)
			if order == 0 {
				return refuse(eval, {refusal = .Set_Member_Twice, chunk_id = place.chunk_id, node = member_node(right[right_index], place), field = right_name})
			}
			take_left = order < 0
		}
		if take_left {
			out[written] = left[left_index]
			left_index += 1
		} else {
			out[written] = right[right_index]
			right_index += 1
		}
		written += 1
	}
	eval.list_item_count += total
	return {kind = .Flag_Set, data = u64(first), meta = u32(total)}, true
}

@(private = "file")
refuse_member_twice_of_bits :: proc "contextless" (eval: ^Evaluation, file: []u8, enum_index: u32, common: u64, place: Set_Place) -> (Value, bool) {
	lowest := 0
	for common & (u64(1) << uint(lowest)) == 0 {
		lowest += 1
	}
	name := ""
	if described, problem := module.enum_type(file, enum_index); problem == .None {
		name, _ = module.enum_name_of_value(file, described, i64(lowest))
	}
	return refuse(eval, {refusal = .Set_Member_Twice, chunk_id = place.chunk_id, node = place.node, command = place.command, parameter = place.parameter, field = name, left = i64(lowest)})
}

@(private = "file")
enum_set_value :: proc "contextless" (eval: ^Evaluation, file: []u8, enum_index: u32, bits: u64, place: Set_Place) -> (Value, bool) {
	value, ok := host_to_value(eval, {kind = .Enum_Set, integer = i64(bits), file = file, detail = enum_index})
	if !ok {
		return refuse(eval, {refusal = .Calls_Full, chunk_id = place.chunk_id, node = place.node})
	}
	return value, true
}
