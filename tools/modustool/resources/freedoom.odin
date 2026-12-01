package resources

import "core:fmt"
import "core:os"

// Freedoom Phase 1, the game data that the module doom reads from the image
// tree, and its license notice beside it (src/md/features/doom.md, "The game
// data that ships: Freedoom Phase 1").

// The variable of the flake that names freedoom1.wad of the package freedoom.
FREEDOOM_WAD_VARIABLE :: "MODUS_FREEDOOM_WAD"

// The paths of the two objects in the image tree. The start grant set of doom
// grants the tree "freedoom".
FREEDOOM_WAD_OBJECT :: "freedoom/freedoom1.wad"
FREEDOOM_LICENSE_OBJECT :: "freedoom/LICENSE"

// The license notice of Freedoom in the repository: the binary form must carry
// it, so the image tree holds it beside the WAD.
FREEDOOM_LICENSE_FILE :: "resources/freedoom/LICENSE"

// Format property: a WAD starts with a header of 12 bytes, whose first four
// bytes are "IWAD" for the data of a whole game.
WAD_HEADER_BYTES :: 12
IWAD_MAGIC :: "IWAD"

// freedoom_resources gives the WAD that the flake names and its license
// notice, as two objects of the image tree. A missing variable or a file that
// is not an IWAD stops the build: an image without the WAD gives a doom that
// does not start.
freedoom_resources :: proc() -> (wad: Resource_File, license: Resource_File, ok: bool) {
	wad_path := os.get_env(FREEDOOM_WAD_VARIABLE, context.temp_allocator)
	if wad_path == "" {
		fmt.eprintfln("modustool: the build needs the variable %s, the file freedoom1.wad of the package freedoom: run the tool in a shell of the flake", FREEDOOM_WAD_VARIABLE)
		return {}, {}, false
	}
	file, open_error := os.open(wad_path)
	if open_error != nil {
		fmt.eprintfln("modustool: cannot open %s (%s): %v", wad_path, FREEDOOM_WAD_VARIABLE, open_error)
		return {}, {}, false
	}
	defer os.close(file)
	header: [WAD_HEADER_BYTES]u8
	read_count, read_error := os.read(file, header[:])
	if read_error != nil || read_count != WAD_HEADER_BYTES || string(header[:len(IWAD_MAGIC)]) != IWAD_MAGIC {
		fmt.eprintfln("modustool: %s (%s) is not an IWAD: its first %d bytes are not a WAD header that starts with %q", wad_path, FREEDOOM_WAD_VARIABLE, WAD_HEADER_BYTES, IWAD_MAGIC)
		return {}, {}, false
	}
	if !os.exists(FREEDOOM_LICENSE_FILE) {
		fmt.eprintfln("modustool: cannot find %s, the license notice of Freedoom", FREEDOOM_LICENSE_FILE)
		return {}, {}, false
	}
	return {name = FREEDOOM_WAD_OBJECT, path = wad_path}, {name = FREEDOOM_LICENSE_OBJECT, path = FREEDOOM_LICENSE_FILE}, true
}
