// The one conversion of a word of a record into a member of an enumeration
// (src/md/infrastructure/choice_constants.md).
//
// A word that comes from another party (a value of the context, a field of
// a record, a word of a ring) becomes its member at one place, the border,
// and that place refuses a word that names no member. A cast would take
// such a word for a member that does not exist, and a `switch` on it would
// then run no case.
//
// The procedure is in a contract package, so that a contract package and a
// support package call the same loop: a contract package imports no
// support package.
package enum_word

import "base:intrinsics"

// member_of_word reads a word of a record as a member of the enumeration
// `Enum`. A word that names no member is refused: the caller answers it
// with an error record, and never takes it for a member.
//
// Example: with `Mode :: enum u64 {First = 1, Second = 2}`,
// `member_of_word(Mode, 2)` is `.Second, true`, and `member_of_word(Mode, 3)`
// is `{}, false`.
member_of_word :: proc "contextless" ($Enum: typeid, word: u64) -> (member: Enum, ok: bool) where intrinsics.type_is_enum(Enum) {
	for candidate in Enum {
		if u64(candidate) == word {
			return candidate, true
		}
	}
	return {}, false
}

// member_of_argument is the border of an Enum parameter of an export
// (src/md/features/enum_parameters.md): the argument comes in a register
// that the caller wrote, so it can hold a value that names no member. ok
// is false for a value that names no member: the export answers it with an
// error record. An optional parameter has its Presence word before it
// (module.optional_member_of_arguments).
//
// Example: with `Font :: enum u32 {Vector = 0, Spleen = 1}`,
// `member_of_argument(Font(1))` is `.Spleen, true`, and
// `member_of_argument(Font(2))` is `{}, false`.
member_of_argument :: proc "contextless" (argument: $Enum) -> (member: Enum, ok: bool) where intrinsics.type_is_enum(Enum) {
	return member_of_word(Enum, u64(argument))
}

// set_of_argument is the border of an Enum_Set parameter of an export
// (src/md/features/flag_sets.md): the caller wrote the word, bit n for the
// member of value n, so it can hold a bit that names no member. ok is false
// for such a word: the export answers it with an error record, and never
// reads the set.
//
// Example: with `Right :: enum u8 {Read = 0, Write = 1}`,
// `set_of_argument(bit_set[Right; u64]{.Read, .Write})` is `{.Read, .Write},
// true`, and a word with the bit 2 is `{}, false`.
set_of_argument :: proc "contextless" (argument: bit_set[$Enum; u64]) -> (set: bit_set[Enum; u64], ok: bool) where intrinsics.type_is_enum(Enum) {
	// The compiler refuses a bit_set[Enum; u64] of a member value past 63.
	known: u64
	for candidate in Enum {
		known |= u64(1) << u64(candidate)
	}
	if transmute(u64)argument & ~known != 0 {
		return {}, false
	}
	return argument, true
}
