#+build !freestanding
package doom

import "core:testing"

@(test)
wad_header_refuses_what_is_not_an_iwad :: proc(t: ^testing.T) {
	testing.expect(t, !wad_header_is_iwad(nil), "no bytes")
	testing.expect(t, !wad_header_is_iwad(transmute([]u8)string("I")), "one byte")
	testing.expect(t, !wad_header_is_iwad(transmute([]u8)string("IWAD")), "the magic alone")
	testing.expect(t, !wad_header_is_iwad(transmute([]u8)string("IWAD1234567")), "one byte short of the header")
	testing.expect(t, !wad_header_is_iwad(transmute([]u8)string("PWAD12345678")), "a patch WAD is not a game")
	testing.expect(t, !wad_header_is_iwad(transmute([]u8)string("iwad12345678")), "the magic in lower case")
	testing.expect(t, !wad_header_is_iwad(transmute([]u8)string("\x00IWAD1234567")), "the magic past the start")
}

@(test)
wad_header_accepts_an_iwad :: proc(t: ^testing.T) {
	testing.expect(t, wad_header_is_iwad(transmute([]u8)string("IWAD12345678")), "the header alone")
	testing.expect(t, wad_header_is_iwad(transmute([]u8)string("IWAD12345678 and its lumps")), "a header and its lumps")
}
