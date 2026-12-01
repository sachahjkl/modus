// A test window that never answers the close (src/md/features/window_close.md).
//
// **What it shows.** The close of a window has a bound: a process that says
// that it holds an unkept change and never keeps it is stopped by the
// compositor after display.CLOSE_ANSWER_BOUND_MILLISECONDS, so no process
// keeps its window open against the principal.
//
// **Start**: `start("close_unanswered")` in the console. Only a machine
// test starts it. Its row of `start_grant_sets` has no grant: a window is
// all that it needs.
//
// **What a reader sees.** A small grey window. At a press of its close
// button, the line `close_unanswered: the close is asked, and this window
// never answers it`, then the line of the compositor that the window did
// not answer within the bound, then the stop.
package close_unanswered

import "modus:display"
import "modus:graphics"
import "modus:interface"
import "modus:system"

WIDTH :: 160
HEIGHT :: 80
// The tool counts the module, its load, its stacks and its window at the largest scale.
MODULE_BUDGET :: system.Stated_Budget{window_width = WIDTH, window_height = HEIGHT}

picture_pixels: [WIDTH * HEIGHT]graphics.Color
picture_memories: [1][]graphics.Color
records_now, records_before: [2]interface.Draw_Record
drawing: interface.Window_Drawing

// The entry of close_unanswered: it shows one grey picture, says once that
// it holds an unkept change, and never says that the change is kept.
//
// With no window it stops with `Failed`. It reads each event, so the only
// thing that it refuses is the answer of the close.
@(export, link_name = "entry")
entry :: proc "c" (ctx: ^system.Context) -> ! {
	window, ok := display.open(ctx, WIDTH, HEIGHT, "close_unanswered")
	if !ok {
		system.stop(.Failed)
	}
	for &pixel in picture_pixels {
		pixel = graphics.rgb(96, 96, 96)
	}
	picture := graphics.Canvas{pixels = raw_data(picture_pixels[:]), width = WIDTH, height = HEIGHT, stride = WIDTH}
	picture_memories[0] = picture_pixels[:]
	drawing = interface.window_drawing_of_picture(records_now[:], records_before[:], picture_memories[:])
	// The change that this window never keeps, on purpose.
	display.unkept_changes_set(&window, true)
	shown := false
	for {
		for event in interface.window_next_event(&drawing, &window) {
			if event.kind == .Close_Asked {
				system.log_fact(.Info, Close_Not_Answered{})
			}
		}
		if (!shown || display.picture_owed(&window)) && display.canvas_wait(&window) {
			interface.show_picture(&drawing, &window, picture, 1)
			if !shown {
				shown = true
				system.log_fact(.Info, Shown{})
			}
		}
		_ = display.wait(&window)
	}
}
