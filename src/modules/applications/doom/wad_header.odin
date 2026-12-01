package doom

// Format property: a WAD starts with a header of 12 bytes (the kind, the count
// of lumps and the offset of the lump table), whose first four bytes are
// "IWAD" for the data of a whole game.
WAD_HEADER_BYTES :: 12
IWAD_MAGIC :: "IWAD"

// wad_header_is_iwad tells whether bytes start with the header of an IWAD. The
// storage service checks the identity of an object, never its format: the
// reader checks the format before it gives the bytes to the engine.
wad_header_is_iwad :: proc "contextless" (bytes: []u8) -> bool {
	return len(bytes) >= WAD_HEADER_BYTES && string(bytes[:len(IWAD_MAGIC)]) == IWAD_MAGIC
}
