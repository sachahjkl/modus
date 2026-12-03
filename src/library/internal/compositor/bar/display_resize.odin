// Pure planning rules for display resizes arriving during boot or runtime:
// defers requests that arrive before compositor startup completes, validates
// bounds without overflow, and checks budget headroom before releasing active
// canvases so a display resize during boot can never leave a nil canvas or
// stop the start.
package bar

// Format property: one memory page of the system is 4096 bytes.
DISPLAY_PAGE_BYTES :: u64(4096)
// Format property: each pixel of the frame and background canvases is 4 bytes (BGRA8).
DISPLAY_PIXEL_BYTES :: u64(4)
// Format property: largest side that cannot overflow u64 byte multiplication.
DISPLAY_DIMENSION_LIMIT :: 1 << 20

// Closed set of actions for one polled display resize request.
Display_Resize_Action :: enum u8 {
	None                       = 0, // Sequence unchanged; nothing to do.
	Defer                      = 1, // Compositor startup is not complete; keep sequence unconsumed.
	Acknowledge_Unchanged      = 2, // Requested size matches active screen size.
	Apply                      = 3, // Allocate both new canvases before freeing the active pair.
	Apply_Free_Background_First = 4, // Free background first to bound peak pages, keeping frame safe.
	Refuse_Invalid             = 5, // Dimensions fall outside the contract bounds; keep active screen.
	Refuse_Budget              = 6, // Budget cannot pay two canvases at the requested size; keep active screen.
}

Display_Resize_Plan :: struct {
	action:          Display_Resize_Action,
	width:           int,
	height:          int,
	new_canvas_pages: u64,
}

// canvas_pages_of gives the 4 KiB pages needed for one BGRA8 canvas of
// width x height pixels. Refuses non-positive or overflow-prone dimensions.
@(require_results)
canvas_pages_of :: proc "contextless" (width, height: int) -> (pages: u64, ok: bool) {
	if width <= 0 || height <= 0 || width > DISPLAY_DIMENSION_LIMIT || height > DISPLAY_DIMENSION_LIMIT {
		return 0, false
	}
	bytes := u64(width) * u64(height) * DISPLAY_PIXEL_BYTES
	return (bytes + DISPLAY_PAGE_BYTES - 1) / DISPLAY_PAGE_BYTES, true
}

// compositor_startup_pages_needed splits the pages of a start screen into
// mandatory pages (frame + background) and optional virtual GPU scanout pages
// (scanout framebuffer + present list page). Keeping optional scanout pages
// outside the fatal startup check ensures a display size change during boot
// falls back cleanly to framebuffer pages instead of stopping the compositor.
@(require_results)
compositor_startup_pages_needed :: proc "contextless" (width, height: int) -> (mandatory_pages, scanout_pages: u64, ok: bool) {
	canvas_pages := canvas_pages_of(width, height) or_return
	return 2 * canvas_pages, canvas_pages + 1, true
}

// display_resize_plan decides how to handle a display resize request before
// touching any active canvas. When ready is false (during early boot before
// frame, background, layout, and desktop features are ready), it returns
// .Defer so the caller keeps last_seq unchanged and applies the resize on the
// first ready turn.
@(require_results)
display_resize_plan :: proc "contextless" (
	ready: bool,
	request_sequence, last_sequence: u32,
	requested_width, requested_height: int,
	minimum_width, minimum_height, maximum_width, maximum_height: int,
	maximum_bytes: u64,
	current_width, current_height: int,
	free_pages: u64,
) -> Display_Resize_Plan {
	if request_sequence == last_sequence {
		return {action = .None}
	}
	if !ready {
		return {action = .Defer}
	}
	if minimum_width <= 0 || minimum_height <= 0 || maximum_width < minimum_width || maximum_height < minimum_height {
		return {action = .Refuse_Invalid}
	}
	if requested_width < minimum_width || requested_width > maximum_width || requested_height < minimum_height || requested_height > maximum_height {
		return {action = .Refuse_Invalid}
	}
	new_pages, new_ok := canvas_pages_of(requested_width, requested_height)
	if !new_ok || u64(requested_width) * u64(requested_height) * DISPLAY_PIXEL_BYTES > maximum_bytes {
		return {action = .Refuse_Invalid}
	}
	if requested_width == current_width && requested_height == current_height {
		return {action = .Acknowledge_Unchanged, width = requested_width, height = requested_height, new_canvas_pages = new_pages}
	}
	old_pages, old_ok := canvas_pages_of(current_width, current_height)
	if !old_ok {
		return {action = .Refuse_Invalid}
	}
	// Steady-state check: total pages after swap must fit in free_pages + 2 * old_pages.
	steady_needed := 2 * new_pages
	steady_available := free_pages + 2 * old_pages
	if steady_available < free_pages {
		steady_available = max(u64)
	}
	if steady_available < steady_needed {
		return {action = .Refuse_Budget, width = requested_width, height = requested_height, new_canvas_pages = new_pages}
	}
	// Best path: allocate both new canvases while old canvases remain live.
	if free_pages >= steady_needed {
		return {action = .Apply, width = requested_width, height = requested_height, new_canvas_pages = new_pages}
	}
	// Tight-budget path: release background first, keep old frame live while
	// creating new frame, then release old frame and create new background.
	with_background_freed := free_pages + old_pages
	if with_background_freed < free_pages {
		with_background_freed = max(u64)
	}
	if with_background_freed >= new_pages {
		return {action = .Apply_Free_Background_First, width = requested_width, height = requested_height, new_canvas_pages = new_pages}
	}
	return {action = .Refuse_Budget, width = requested_width, height = requested_height, new_canvas_pages = new_pages}
}
