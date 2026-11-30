package resources

import "core:image/png"
import "core:strings"
import "core:testing"
import "modus:mark"

// The still picture of each mark is served in each format of a still mark:
// a PNG file whose pixels are the pixels of src/library/modus/mark for that
// mark, an icon file and a vector file of the cells. The mark with its name
// fits the picture of the table of the uses.
@(test)
the_generator_draws_every_mark :: proc(t: ^testing.T) {
	for which in mark.Mark {
		cells := Mark_Request{what = .Still, picture = Mark_Picture{file_name = "test.png", drawn_mark = which, variant = .Cells, mark_cell = 1, on_light = true}}
		file, refusal := mark_generate(cells)
		testing.expectf(t, refusal == "" && file != nil, "%s: refused: %s", mark.mark_names[which], refusal)
		image, error := png.load_from_bytes(file)
		testing.expectf(t, error == nil, "%s: the PNG file cannot be read", mark.mark_names[which])
		if error != nil {
			continue
		}
		defer png.destroy(image)
		testing.expect(t, image.width == mark.MARK_GRID_SIZE && image.height == mark.MARK_GRID_SIZE && image.channels == 4)
		for y in 0 ..< mark.MARK_GRID_SIZE {
			for x in 0 ..< mark.MARK_GRID_SIZE {
				color, covered := mark.mark_pixel(which, 1, x, y, .Cells, true)
				pixel := image.pixels[(y * mark.MARK_GRID_SIZE + x) * 4:][:4]
				expected := [4]u8{u8(color >> 16), u8(color >> 8), u8(color), 0xFF} if covered else [4]u8{}
				if pixel[0] != expected[0] || pixel[1] != expected[1] || pixel[2] != expected[2] || pixel[3] != expected[3] {
					testing.expectf(t, false, "%s: the pixel %d, %d is not the pixel of the mark", mark.mark_names[which], x, y)
					return
				}
			}
		}
		icon := cells
		icon.format = .ICO
		icon.picture.width, icon.picture.height = 32, 32
		icon.entries = []Mark_Picture{{drawn_mark = which, variant = .Smooth, mark_cell = 2, on_light = true, width = 48, height = 48}}
		icon_file, icon_refusal := mark_generate(icon)
		testing.expectf(t, icon_refusal == "" && len(icon_file) > 0, "%s: the icon file is refused: %s", mark.mark_names[which], icon_refusal)
		vector := cells
		vector.format = .SVG
		vector.dark_rule = true
		vector_file, vector_refusal := mark_generate(vector)
		testing.expectf(t, vector_refusal == "" && strings.contains(string(vector_file), "<svg"), "%s: the vector file is refused: %s", mark.mark_names[which], vector_refusal)
		named := Mark_Request{what = .Still, picture = Mark_Picture{file_name = "test.png", drawn_mark = which, variant = .Smooth, mark_cell = 24, name_cell = 15, gap = 44, opaque = true, width = 1024, height = 1024}}
		testing.expectf(t, mark_request_refusal(named) == "", "%s: the mark with its name is refused: %s", mark.mark_names[which], mark_request_refusal(named))
	}
}

// A mark other than the heron has no animation: a frame, an animation, a
// tile map and a table of it are refused, not drawn with the heron. A
// picture that names no member of the enum is refused. The entries of an
// icon file are of one mark.
@(test)
a_request_with_no_sense_for_a_mark_is_refused :: proc(t: ^testing.T) {
	Case :: struct {
		request: Mark_Request,
		words:   string,
	}
	picture := Mark_Picture{file_name = "test.png", drawn_mark = .Lexpkgs_Crates, variant = .Smooth, mark_cell = 8}
	cases := [?]Case {
		{{what = .Frame, picture = picture, has_animation = true, animation = .Blink, frame = 1}, "the mark lexpkgs_crates is still"},
		{{what = .Frame, picture = picture, has_animation = true, animation = .Blink, frame = 0}, "the mark lexpkgs_crates is still"},
		{{what = .Animation, picture = picture, has_animation = true, animation = .Dash}, "the mark lexpkgs_crates is still"},
		{{what = .Tile_Map, picture = picture, with_forms = true}, "the mark lexpkgs_crates is still"},
		{{what = .Table, picture = picture}, "the mark lexpkgs_crates is still"},
		{{what = .Still, picture = Mark_Picture{file_name = "test.png", drawn_mark = mark.Mark(len(mark.Mark)), variant = .Smooth, mark_cell = 8}}, "the picture names no mark"},
		{{what = .Still, picture = Mark_Picture{file_name = "test.png", drawn_mark = mark.Mark(255), variant = .Smooth, mark_cell = 8}}, "the picture names no mark"},
		{{what = .Still, format = .ICO, picture = Mark_Picture{file_name = "test.ico", drawn_mark = .Lexpkgs_Crates, variant = .Cells, mark_cell = 1, width = 32, height = 32}, entries = []Mark_Picture{{drawn_mark = .Modus_Heron, variant = .Smooth, mark_cell = 2, width = 48, height = 48}}}, "pictures of one mark"},
	}
	for entry, index in cases {
		file, refusal := mark_generate(entry.request)
		testing.expectf(t, file == nil && strings.contains(refusal, entry.words), "the case %d: the refusal is %q", index, refusal)
	}
	// The same frame of the heron is served.
	heron := cases[0].request
	heron.picture.drawn_mark = .Modus_Heron
	testing.expect_value(t, mark_request_refusal(heron), "")
}

// The command reads the mark from its name, refuses a word that names no
// mark, and gives the mark of the request to each entry of an icon file.
@(test)
the_command_reads_the_mark :: proc(t: ^testing.T) {
	request, _, problem := mark_command_request([]string{"still"})
	testing.expect_value(t, problem, "")
	testing.expect_value(t, request.picture.drawn_mark, mark.Mark.Modus_Heron)
	request, _, problem = mark_command_request([]string{"still", "--mark", "lexpkgs_heron_with_crate", "--format", "ico", "--variant", "cells", "--cell", "1", "--size", "32", "--entry", "smooth:2:48"})
	testing.expect_value(t, problem, "")
	testing.expect_value(t, request.picture.drawn_mark, mark.Mark.Lexpkgs_Heron_With_Crate)
	testing.expect_value(t, len(request.entries), 1)
	if len(request.entries) == 1 {
		testing.expect_value(t, request.entries[0].drawn_mark, mark.Mark.Lexpkgs_Heron_With_Crate)
	}
	testing.expect_value(t, mark_request_refusal(request), "")
	refused := [?]string{"heron", "", "LEXPKGS_CRATES", "lexpkgs", "0", "1"}
	for word in refused {
		_, _, word_problem := mark_command_request([]string{"still", "--mark", word})
		testing.expectf(t, strings.contains(word_problem, "is not a mark"), "the word %q: %q", word, word_problem)
	}
	_, _, no_value := mark_command_request([]string{"still", "--mark"})
	testing.expect(t, strings.contains(no_value, "has no value"))
}
