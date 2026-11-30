package resources

import "core:fmt"
import "core:image/png"
import "core:os"
import "modus:mark"
import "modustool:foundation"

// The files of the mark of the system in the repository (docs/DESIGN.md,
// section "The mark"). src/library/modus/mark holds the mark as data. The command
// `logo` is a caller of the generator of the pictures of the mark
// (mark_pictures.odin): it asks for each row of the repository of the table
// of the uses, and writes the file. `check` verifies that the files of the
// repository have the pixels that the data gives now. This file computes
// no picture.
//
// The name of the mark is also a font file, written beside the pictures
// (mark_font.odin): a page that shows the heron alone writes the name as
// text in that font.

// The package that holds the mark as data: its geometry, its letters and
// its animations.
MARK_SOURCE_FOLDER :: foundation.SOURCE_FOLDER_PUBLIC + "/mark"

run_logo :: proc(args: []string) -> int {
	if len(args) != 0 {
		fmt.eprintln("modustool: logo takes no argument")
		return foundation.EXIT_USAGE
	}
	if !foundation.make_folder(LOGO_FOLDER) || !foundation.make_folder(".project") {
		return foundation.EXIT_FAILURE
	}
	for picture in mark_uses_pictures(.Repository, .Picture) {
		file, ok := mark_picture_png(picture)
		if !ok {
			return foundation.EXIT_FAILURE
		}
		if err := os.write_entire_file(picture.file_name, file); err != nil {
			fmt.eprintfln("modustool: cannot write %s: %v", picture.file_name, err)
			return foundation.EXIT_FAILURE
		}
		width, height := mark_picture_size(picture)
		fmt.printfln("modustool: wrote %s (%s, %d pixels for a cell, %d by %d pixels, %d bytes)", picture.file_name, mark.variant_names[picture.variant], picture.mark_cell, width, height, len(file))
	}
	// The marks of lexpkgs, in the build folder: the pictures and
	// the vector file of the cells of each.
	if !foundation.make_folder(LEXPKGS_LOGO_FOLDER) {
		return foundation.EXIT_FAILURE
	}
	written := make(map[string]bool, context.temp_allocator)
	for use in mark_uses {
		if use.place != .Build_Folder || use.picture.file_name in written {
			continue
		}
		written[use.picture.file_name] = true
		file := mark_use_file(use.picture.file_name) or_else nil
		if file == nil {
			return foundation.EXIT_FAILURE
		}
		if err := os.write_entire_file(use.picture.file_name, file); err != nil {
			fmt.eprintfln("modustool: cannot write %s: %v", use.picture.file_name, err)
			return foundation.EXIT_FAILURE
		}
		fmt.printfln("modustool: wrote %s (%s, %s, %d pixels for a cell, %d bytes)", use.picture.file_name, mark.mark_names[use.picture.drawn_mark], mark.variant_names[use.picture.variant], use.picture.mark_cell, len(file))
	}
	// The font of the name of the mark, from the same letters as the pictures.
	if !mark_font_write() {
		return foundation.EXIT_FAILURE
	}
	// Every frame of the animations, for a developer to look at; in the build
	// folder, not in the repository.
	if !mark_animations_picture_write() {
		return foundation.EXIT_FAILURE
	}
	return 0
}

// logo_check verifies that each file of the mark in the repository has the
// size, the channels and the pixels that the generator gives now for its
// row of the table of the uses. It compares the pixels, not the bytes of
// the file: the bytes of the compressed stream depend on the compressor of
// the Odin release, the pixels do not. The font of the name is compared by
// its bytes: the tool writes each of them.
logo_check :: proc() -> bool {
	for picture in mark_uses_pictures(.Repository, .Picture) {
		still := mark.still_cells(picture.drawn_mark)
		data, read_error := os.read_entire_file(picture.file_name, context.temp_allocator)
		if read_error != nil {
			fmt.eprintfln("modustool: test failed: cannot read %s (%v): run modustool logo", picture.file_name, read_error)
			return false
		}
		image, load_error := png.load_from_bytes(data)
		if load_error != nil {
			fmt.eprintfln("modustool: test failed: %s is not a PNG file that can be read (%v): run modustool logo", picture.file_name, load_error)
			return false
		}
		defer png.destroy(image)
		if refusal := mark_picture_refusal(picture); refusal != "" {
			fmt.eprintfln("modustool: test failed: the picture %s of the table of the uses of the mark is refused: %s", picture.file_name, refusal)
			return false
		}
		width, height := mark_picture_size(picture)
		expected := mark_picture_pixels(picture, &still)
		same := image.width == width && image.height == height && image.channels == mark_picture_channels(picture) && image.depth == 8 && len(image.pixels) == len(expected)
		if same {
			for index in 0 ..< len(expected) {
				if image.pixels[index] != expected[index] {
					same = false
					break
				}
			}
		}
		if !same {
			fmt.eprintfln("modustool: test failed: %s is not the picture of the data of " + MARK_SOURCE_FOLDER + ": run modustool logo", picture.file_name)
			return false
		}
		foundation.test_passed_print("%s is the picture of the data of " + MARK_SOURCE_FOLDER, picture.file_name)
	}
	return mark_font_check()
}
