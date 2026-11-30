#+build !freestanding
#+build !modus
package text_model

import "core:testing"

@(private = "file")
text_of :: proc(bytes: string, room: []u8 = nil) -> ^Text {
	text := new(Text)
	if room != nil {
		text_init_buffer(text, room)
	}
	if len(bytes) > 0 {
		problem := text_insert(text, transmute([]u8)bytes)
		assert(problem == .None)
	}
	selection_set(text, 0, 0)
	return text
}

@(private = "file")
search_of :: proc(text: ^Text, query: string, matches: []i32 = nil) -> ^Search {
	search := new(Search)
	search_init_buffer(search, matches)
	search_open(search, text)
	if len(query) > 0 {
		problem := search_query_set(search, text, transmute([]u8)query)
		assert(problem == .None)
	}
	return search
}

@(private = "file")
as_string :: proc(text: ^Text) -> string {
	return string(text_bytes(text))
}

@(test)
a_search_ignores_the_case_of_ascii_letters_unless_asked :: proc(t: ^testing.T) {
	text := text_of("Foo foo FOO fo")
	defer free(text)
	search := search_of(text, "foo")
	defer free(search)
	testing.expect_value(t, search.match_count, 3)
	search_match_case_set(search, text, true)
	testing.expect_value(t, search.match_count, 1)
	testing.expect_value(t, search.matches[0], 4)
	search_match_case_set(search, text, false)
	testing.expect_value(t, search.match_count, 3)

	// A character past ASCII matches only itself: no fold of É to é.
	accents := text_of("É é")
	defer free(accents)
	accented := search_of(accents, "é")
	defer free(accented)
	testing.expect_value(t, accented.match_count, 1)
	testing.expect_value(t, accented.matches[0], 3)
}

@(test)
a_replace_with_no_match_or_a_wrong_replacement_changes_nothing :: proc(t: ^testing.T) {
	text := text_of("abc")
	defer free(text)
	none := search_of(text, "")
	defer free(none)
	testing.expect_value(t, search_replace_active(none, text, transmute([]u8)string("x")), Edit_Problem.Empty)
	replaced, truncated, problem := search_replace_all(none, text, nil)
	testing.expect_value(t, problem, Edit_Problem.Empty)
	testing.expect_value(t, replaced, 0)
	testing.expect(t, !truncated)

	missing := search_of(text, "zz")
	defer free(missing)
	testing.expect_value(t, search_replace_active(missing, text, nil), Edit_Problem.Empty)
	_, _, problem = search_replace_all(missing, text, nil)
	testing.expect_value(t, problem, Edit_Problem.Empty)

	found := search_of(text, "b")
	defer free(found)
	testing.expect_value(t, search_replace_active(found, text, transmute([]u8)string("x\ny")), Edit_Problem.Not_Text)
	testing.expect_value(t, search_replace_active(found, text, transmute([]u8)string("\t")), Edit_Problem.Not_Text)
	invalid := [2]u8{0xC3, 0x28}
	_, _, problem = search_replace_all(found, text, invalid[:])
	testing.expect_value(t, problem, Edit_Problem.Not_Text)
	testing.expect_value(t, as_string(text), "abc")
	testing.expect_value(t, found.match_count, 1)
}

@(test)
replace_active_goes_to_the_next_match_and_handles_the_end :: proc(t: ^testing.T) {
	text := text_of("aXbXcX")
	defer free(text)
	search := search_of(text, "x")
	defer free(search)
	testing.expect_value(t, search.match_count, 3)
	testing.expect_value(t, search_replace_active(search, text, transmute([]u8)string("--")), Edit_Problem.None)
	testing.expect_value(t, as_string(text), "a--bXcX")
	testing.expect_value(t, search.match_count, 2)
	testing.expect_value(t, text.caret, 4) // the next match
	// An empty replacement removes the match.
	testing.expect_value(t, search_replace_active(search, text, nil), Edit_Problem.None)
	testing.expect_value(t, as_string(text), "a--bcX")
	// The match at the very end of the text, then none is left.
	testing.expect_value(t, search_replace_active(search, text, transmute([]u8)string("!")), Edit_Problem.None)
	testing.expect_value(t, as_string(text), "a--bc!")
	testing.expect_value(t, search.match_count, 0)
	testing.expect_value(t, text.caret, 6)
	testing.expect_value(t, search_replace_active(search, text, transmute([]u8)string("!")), Edit_Problem.Empty)
}

@(test)
replace_all_refuses_with_no_room_and_replaces_each_match :: proc(t: ^testing.T) {
	room: [8]u8
	text := text_of("a.b.c", room[:])
	defer free(text)
	search := search_of(text, ".")
	defer free(search)
	// Two matches of 1 byte by 3 bytes: 9 bytes in a room of 8.
	replaced, _, problem := search_replace_all(search, text, transmute([]u8)string("..."))
	testing.expect_value(t, problem, Edit_Problem.Too_Long)
	testing.expect_value(t, replaced, 0)
	testing.expect_value(t, as_string(text), "a.b.c")
	testing.expect_value(t, search.match_count, 2)
	// Exactly the room: 8 bytes.
	replaced, _, problem = search_replace_all(search, text, transmute([]u8)string(".."))
	testing.expect_value(t, problem, Edit_Problem.None)
	testing.expect_value(t, replaced, 2)
	testing.expect_value(t, as_string(text), "a..b..c")
	testing.expect_value(t, text.caret, 3)
	// The replacement held the query: the search after it finds the 4
	// dots, and the next replace takes each of them once.
	testing.expect_value(t, search.match_count, 4)
	replaced, _, problem = search_replace_all(search, text, nil)
	testing.expect_value(t, replaced, 4)
	testing.expect_value(t, as_string(text), "abc")
	testing.expect_value(t, search.match_count, 0)
}

@(test)
replace_all_says_when_the_search_kept_fewer_matches_than_the_text_has :: proc(t: ^testing.T) {
	text := text_of("xxxx")
	defer free(text)
	kept: [2]i32
	search := search_of(text, "x", kept[:])
	defer free(search)
	testing.expect(t, search.matches_truncated)
	replaced, truncated, problem := search_replace_all(search, text, transmute([]u8)string("y"))
	testing.expect_value(t, problem, Edit_Problem.None)
	testing.expect_value(t, replaced, 2)
	testing.expect(t, truncated)
	testing.expect_value(t, as_string(text), "yyxx")
}
