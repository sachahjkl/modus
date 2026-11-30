// The command `mark` (docs/TOOLS.md, "The pictures of the mark"): one
// request to the generator of the pictures of the mark, from the words of a
// command line. It computes no picture: it reads the options into a
// request, asks the generator, and writes the file that the generator
// gives, or prints its refusal.
package resources

import "core:fmt"
import "core:os"
import "core:strconv"
import "core:strings"
import "modus:mark"
import "modustool:foundation"

MARK_COMMAND_USAGE :: "modustool mark still | frame | animation | tile_map | table | uses | developer" +
	" [--mark modus_heron|lexpkgs_crates|lexpkgs_heron_with_crate] [--variant smooth|cells] [--cell <pixels>] [--scheme dark|light] [--background none|scheme]" +
	" [--size <pixels> | <width>x<height>] [--name-cell <pixels>] [--gap <pixels>]" +
	" [--animation <name>] [--frame <number>] [--forms yes|no] [--width <pixels>]" +
	" [--format png|ico|svg|apng|json] [--entry <variant>:<cell>:<pixels>] [--dark-rule yes|no] [--out <file>]"

// The defaults of a request of the command: the picture of the home of the
// site, the smooth heron of modus at 8 pixels for a cell in the dark scheme, on
// nothing; a tile map with the drawn forms.
MARK_COMMAND_CELL :: 8

// mark_command_request reads the words of the command into a request and
// the path of the file to write. problem is the sentence of a word that the
// command does not know, or "".
mark_command_request :: proc(args: []string) -> (request: Mark_Request, out: string, problem: string) {
	if len(args) == 0 {
		return {}, "", "name what to draw"
	}
	found := false
	for name, what in mark_what_names {
		if name == args[0] {
			request.what, found = what, true
		}
	}
	if !found {
		return {}, "", fmt.tprintf("%s is not a kind of picture of the mark", args[0])
	}
	request.picture = Mark_Picture {
		drawn_mark = .Modus_Heron,
		variant    = .Smooth,
		mark_cell = MARK_COMMAND_CELL,
	}
	request.with_forms = true
	// The other entries of an icon file: each takes the color scheme and
	// the background of the request, which an option after it can still
	// change, so they are set after the last option.
	entries := make([dynamic]Mark_Picture, context.temp_allocator)
	// A whole number of an option: a fraction, a sign or a letter is not
	// one, and the command refuses it.
	whole :: proc(text: string) -> (value: int, ok: bool) {
		if text == "" {
			return 0, false
		}
		for character in text {
			if character < '0' || character > '9' {
				return 0, false
			}
		}
		return strconv.parse_int(text, 10)
	}
	index := 1
	for index < len(args) {
		option := args[index]
		if index + 1 >= len(args) {
			return {}, "", fmt.tprintf("the option %s has no value", option)
		}
		value := args[index + 1]
		index += 2
		number, is_whole := whole(value)
		not_whole := fmt.tprintf("%s takes a whole count of pixels, not %s: a cell and a picture have no part of a pixel", option, value)
		switch option {
		case "--mark":
			which, known := mark.mark_of_name(value)
			if !known {
				return {}, "", fmt.tprintf("%s is not a mark: modus_heron, lexpkgs_crates or lexpkgs_heron_with_crate", value)
			}
			request.picture.drawn_mark = which
		case "--variant":
			known := false
			for name, variant in mark.variant_names {
				if name == value {
					request.picture.variant, known = variant, true
				}
			}
			if !known {
				return {}, "", fmt.tprintf("%s is not a variant of the mark: smooth or cells", value)
			}
		case "--cell":
			if !is_whole {
				return {}, "", not_whole
			}
			request.picture.mark_cell = number
		case "--scheme":
			if value != "dark" && value != "light" {
				return {}, "", fmt.tprintf("%s is not a color scheme: dark or light", value)
			}
			request.picture.on_light = value == "light"
		case "--background":
			if value != "none" && value != "scheme" {
				return {}, "", fmt.tprintf("%s is not a background: none, or scheme for the background of the color scheme", value)
			}
			request.picture.opaque = value == "scheme"
		case "--size":
			// One number for a square picture, or a width and a height
			// with an x between them.
			width_text, height_text := value, value
			if cross := strings.index_byte(value, 'x'); cross >= 0 {
				width_text, height_text = value[:cross], value[cross + 1:]
			}
			width, width_is_whole := whole(width_text)
			height, height_is_whole := whole(height_text)
			if !width_is_whole || !height_is_whole {
				return {}, "", fmt.tprintf("--size takes a whole count of pixels, or a width and a height as 1200x630, not %s", value)
			}
			request.picture.width, request.picture.height = width, height
		case "--name-cell":
			if !is_whole {
				return {}, "", not_whole
			}
			request.picture.name_cell = number
		case "--gap":
			if !is_whole {
				return {}, "", not_whole
			}
			request.picture.gap = number
		case "--animation":
			request.has_animation = false
			for name, animation in mark.animation_names {
				if name == value {
					request.animation, request.has_animation = animation, true
				}
			}
			if !request.has_animation {
				return {}, "", fmt.tprintf("%s is not an animation of the mark", value)
			}
		case "--frame":
			if !is_whole {
				return {}, "", fmt.tprintf("--frame takes the number of a frame, not %s", value)
			}
			request.frame = number
		case "--forms":
			if value != "yes" && value != "no" {
				return {}, "", fmt.tprintf("--forms takes yes or no, not %s", value)
			}
			request.with_forms = value == "yes"
		case "--width":
			if !is_whole {
				return {}, "", not_whole
			}
			request.width_most = number
		case "--format":
			known := false
			for name, format in mark_format_names {
				if format != .Usual && name == value {
					request.format, known = format, true
				}
			}
			if !known {
				return {}, "", fmt.tprintf("%s is not a format of a file of the mark: png, ico, svg, apng or json", value)
			}
		case "--entry":
			// One more entry of an icon file: its variant, its cell size
			// and the side of its square picture.
			parts := strings.split(value, ":", context.temp_allocator)
			entry: Mark_Picture
			known := false
			if len(parts) == 3 {
				for name, variant in mark.variant_names {
					if name == parts[0] {
						entry.variant, known = variant, true
					}
				}
			}
			if !known {
				return {}, "", fmt.tprintf("--entry takes a variant, a cell size and a size, as cells:1:32, not %s", value)
			}
			cell, cell_is_whole := whole(parts[1])
			side, side_is_whole := whole(parts[2])
			if !cell_is_whole || !side_is_whole {
				return {}, "", fmt.tprintf("--entry takes whole counts of pixels for its cell size and its size, as cells:1:32, not %s", value)
			}
			entry.mark_cell, entry.width, entry.height = cell, side, side
			append(&entries, entry)
		case "--dark-rule":
			if value != "yes" && value != "no" {
				return {}, "", fmt.tprintf("--dark-rule takes yes or no, not %s", value)
			}
			request.dark_rule = value == "yes"
		case "--out":
			out = value
		case:
			return {}, "", fmt.tprintf("%s is not an option of the command", option)
		}
	}
	if out == "" {
		out = strings.concatenate({foundation.BUILD_FOLDER, "/mark_", args[0], mark_format_extensions[mark_request_format(request)]}, context.temp_allocator)
	}
	request.picture.file_name = out
	for &entry in entries {
		entry.file_name = out
		entry.drawn_mark = request.picture.drawn_mark
		entry.on_light = request.picture.on_light
		entry.opaque = request.picture.opaque
	}
	request.entries = entries[:]
	return request, out, ""
}

// mark_uses_print prints the table of the uses of the mark: each file,
// where it goes, what it holds and how it is drawn.
mark_uses_print :: proc() {
	for use in mark_uses {
		picture := use.picture
		place := "the repository"
		switch use.place {
		case .Repository:
		case .Site:
			place = "the site"
		case .Site_Root:
			place = "the root of the site"
		case .Build_Folder:
			place = "the build folder"
		}
		kind := "the still mark"
		switch use.kind {
		case .Picture:
		case .Tile_Map:
			kind = "the tile map of the animations"
		case .Tile_Map_Of_Frames:
			kind = "the tile map of the frames"
		case .Icon_File_Entry:
			kind = "the still mark, one entry of the icon file"
		case .Vector_Of_Both_Schemes:
			kind = "the still mark as rectangles, with the rule of the dark scheme"
		}
		width, height := mark_picture_size(picture)
		scheme: string = "light" if picture.on_light else "dark"
		background: string = "on the background of the scheme" if picture.opaque else "on nothing"
		fmt.printfln("%s, %s: %s of %s: %s, %d pixels for a cell, the %s scheme, %s; a tile or the picture is %d by %d pixels", picture.file_name, place, kind, mark.mark_names[picture.drawn_mark], mark.variant_names[picture.variant], picture.mark_cell, scheme, background, width, height)
	}
}

run_mark :: proc(args: []string) -> int {
	if len(args) == 1 && args[0] == "uses" {
		mark_uses_print()
		return 0
	}
	if len(args) == 1 && args[0] == "developer" {
		return 0 if mark_animations_picture_write() else foundation.EXIT_FAILURE
	}
	request, out, problem := mark_command_request(args)
	if problem != "" {
		fmt.eprintfln("modustool: mark: %s", problem)
		fmt.eprintln(MARK_COMMAND_USAGE)
		return foundation.EXIT_USAGE
	}
	file, refusal := mark_generate(request)
	if refusal != "" {
		fmt.eprintfln("modustool: mark: refused: %s", refusal)
		return foundation.EXIT_FAILURE
	}
	if strings.has_prefix(out, foundation.BUILD_FOLDER + "/") && !foundation.make_folder(foundation.BUILD_FOLDER) {
		return foundation.EXIT_FAILURE
	}
	if err := os.write_entire_file(out, file); err != nil {
		fmt.eprintfln("modustool: cannot write %s: %v", out, err)
		return foundation.EXIT_FAILURE
	}
	scheme: string = "light" if request.picture.on_light else "dark"
	fmt.printfln("modustool: wrote %s (%s, %s, %s, %d pixels for a cell, the %s scheme, %d bytes)", out, mark_what_names[request.what], mark_format_names[mark_request_format(request)], mark.variant_names[request.picture.variant], request.picture.mark_cell, scheme, len(file))
	return 0
}
