// Cached bootstrap verification module built through `src/bootstrap/lexicon.lex`
// and `modus.catalog.c.module` (src/md/features/bootstrap.md). Because `here()`
// hashes the entire `src/bootstrap` tree (`hex0`, `hex1`, `hex2`, `M0`,
// `module-amd64.hex2`, and this file), changing any byte of any stage yields a
// distinct content-addressed recipe hash in Modus's Lex object cache.

static long nibble_value(long ch) {
	if (ch >= 48 && ch <= 57) {
		return ch - 48;
	}
	if (ch >= 65 && ch <= 70) {
		return ch - 65 + 10;
	}
	if (ch >= 97 && ch <= 102) {
		return ch - 97 + 10;
	}
	return -1;
}

// stage_count returns the stage count of the bootstrap chain: 7 for the full
// hex0 -> hex1 -> hex2 -> M0 -> chibicc -> formula -> modus chain, or 4 for
// the hex-assembled stage0 core (hex0, hex1, hex2, M0).
long stage_count(long full_chain) {
	if (full_chain != 0) {
		return 7;
	}
	return 4;
}

// hex0_pair decodes two ASCII hexadecimal digits by the exact rule of the seed
// hex0 (`0-9`, `A-F`, `a-f` only; rejects `G`/`g` and non-digits with -1).
long hex0_pair(long hi, long lo) {
	long h = nibble_value(hi);
	long l = nibble_value(lo);
	if (h < 0 || l < 0) {
		return -1;
	}
	return (h << 4) | l;
}
