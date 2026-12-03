package compositor

// Live browser viewport resize (src/md/features/browser_machine.md):
// when the browser machine backs GRANT_FRAMEBUFFER with a trailing Browser_Resize
// control page, the browser host can request new pixel dimensions at runtime.
// The compositor reallocates its frame and background canvases, updates
// desktop layout, bar, snap zones, and open windows, paints the full new frame
// into screen.pixels, and publishes ack_seq with .Release so the browser never
// observes a half-resized framebuffer.

import "base:intrinsics"
import "internal:compositor/bar"
import info "modus:contract/boot_info"
import "modus:contract/ring"
import "modus:contract/settings"
import "modus:display"
import "modus:system"

browser_resize_page: ^info.Browser_Resize_Page
browser_resize_last_seq: u32
browser_resize_pending_seq: u32
browser_resize_ack_seq: u32
browser_resize_frame_seq: u32
browser_resize_keyboard_layout_last_seq: u32
browser_resize_dirty: Rectangle
browser_resize_has_dirty: bool

// browser_resize_open attaches the trailing Browser_Resize control page when present
// on a single-page browser machine framebuffer. On QEMU and real hardware no
// such magic page exists and browser_resize_page stays nil.
browser_resize_open :: proc "contextless" (framebuffer_pages: u64) {
	browser_resize_page = nil
	if screen_of_memory || display_registers != nil || screen.pixels == nil {
		return
	}
	if framebuffer_pages < info.BROWSER_RESIZE_TOTAL_PAGES {
		return
	}
	candidate := (^info.Browser_Resize_Page)(uintptr(screen.pixels) + info.BROWSER_RESIZE_MAX_BYTES)
	// The host writes the whole page before the machine starts, so no write
	// of the header can run beside this read. The acquire load of its first
	// word is a margin: it orders the reads of the header and of the fields
	// after it if the host ever writes the page while the machine runs.
	intrinsics.atomic_load_explicit((^u32)(&candidate.format), .Acquire)
	if _, accepted := info.browser_resize_header_check(candidate.format); !accepted {
		return
	}
	browser_resize_page = candidate
	// Keep sequence tracking at 0 on open so any resize request written during
	// boot before the compositor attached stays pending and runs on the first
	// ready turn of browser_resize_poll instead of being acknowledged unapplied.
	browser_resize_last_seq = 0
	browser_resize_pending_seq = 0
	browser_resize_ack_seq = 0
	browser_resize_keyboard_layout_last_seq = 0
	candidate.ack_width = u32(screen.width)
	candidate.ack_height = u32(screen.height)
	// desktop_width and desktop_height are published in browser_resize_ack_after_frame once desktop_scale_take has run.
	intrinsics.atomic_store_explicit(&candidate.ack_seq, 0, .Release)
}

// browser_keyboard_layout_poll checks for an updated browser keyboard layout
// hint in the Browser_Resize control page and forwards valid layout choices to root.
browser_keyboard_layout_poll :: proc "contextless" () {
	page := browser_resize_page
	if page == nil {
		return
	}
	seq := intrinsics.atomic_load_explicit(&page.keyboard_layout_seq, .Acquire)
	if seq == browser_resize_keyboard_layout_last_seq {
		return
	}
	word := intrinsics.atomic_load_explicit(&page.keyboard_layout_hint, .Acquire)
	hint, ok := info.browser_keyboard_layout_hint_of_word(word)
	if !ok {
		browser_resize_keyboard_layout_last_seq = seq
		return
	}
	layout: settings.Keyboard_Layout
	switch hint {
	case .None:
		browser_resize_keyboard_layout_last_seq = seq
		return
	case .United_States:
		layout = .United_States
	case .French:
		layout = .French
	}
	if !system.send(&control.completions, ring.Record{kind = u32(display.Control.Keyboard_Layout_Set), values = {0 = u64(layout)}}) {
		// Control ring full: keep last_seq unchanged so the next poll retries.
		return
	}
	browser_resize_keyboard_layout_last_seq = seq
}

// browser_resize_poll checks for a pending live viewport resize request from
// the browser host and applies it before the frame draws. Requests that arrive
// before startup finishes are deferred without advancing browser_resize_last_seq,
// and budget headroom is verified before releasing active canvases so a resize
// during boot never leaves a nil canvas.
browser_resize_poll :: proc "contextless" () -> bool {
	page := browser_resize_page
	if page == nil {
		return false
	}
	browser_keyboard_layout_poll()
	req_seq := intrinsics.atomic_load_explicit(&page.req_seq, .Acquire)
	ready := frame.pixels != nil && background.pixels != nil && desktop_features_ready && bar_layout_known
	req_w := int(page.req_width)
	req_h := int(page.req_height)
	max_w := min(int(page.max_width), info.BROWSER_RESIZE_MAX_WIDTH)
	max_h := min(int(page.max_height), info.BROWSER_RESIZE_MAX_HEIGHT)
	free_pages: u64
	if budget_left, budget_status := system.budget_read(); budget_status == .Succeeded && budget_left.pages > 0 {
		free_pages = u64(budget_left.pages)
	}

	plan := bar.display_resize_plan(
		ready,
		req_seq,
		browser_resize_last_seq,
		req_w,
		req_h,
		info.BROWSER_RESIZE_MIN_WIDTH,
		info.BROWSER_RESIZE_MIN_HEIGHT,
		max_w,
		max_h,
		info.BROWSER_RESIZE_MAX_BYTES,
		screen.width,
		screen.height,
		free_pages,
	)

	switch plan.action {
	case .None, .Defer:
		return false
	case .Acknowledge_Unchanged, .Refuse_Invalid, .Refuse_Budget:
		browser_resize_last_seq = req_seq
		browser_resize_pending_seq = req_seq
		damage_whole_screen()
		return true
	case .Apply:
		browser_resize_last_seq = req_seq
		new_frame, new_frame_memory, frame_made := canvas_try_create(req_w, req_h)
		if !frame_made {
			browser_resize_pending_seq = req_seq
			damage_whole_screen()
			return true
		}
		new_bg, new_bg_mem, bg_made := canvas_try_create(req_w, req_h)
		if !bg_made {
			canvas_free(new_frame, new_frame_memory)
			browser_resize_pending_seq = req_seq
			damage_whole_screen()
			return true
		}
		capture_pictures_leave()
		canvas_free(background, background_memory_handle)
		canvas_free(frame, frame_memory_handle)
		frame, frame_memory_handle = new_frame, new_frame_memory
		background, background_memory_handle = new_bg, new_bg_mem
	case .Apply_Free_Background_First:
		browser_resize_last_seq = req_seq
		// Release background temporarily to bound peak memory by old_frame + new_frame
		// while keeping old frame intact until new_frame succeeds.
		canvas_free(background, background_memory_handle)
		background, background_memory_handle = {}, 0
		new_frame, new_frame_memory, frame_made := canvas_try_create(req_w, req_h)
		if !frame_made {
			if restored_bg, restored_mem, bg_ok := canvas_try_create(screen.width, screen.height); bg_ok {
				background, background_memory_handle = restored_bg, restored_mem
				background_build()
			}
			browser_resize_pending_seq = req_seq
			damage_whole_screen()
			return true
		}
		old_frame, old_frame_mem := frame, frame_memory_handle
		capture_pictures_leave()
		canvas_free(old_frame, old_frame_mem)
		frame, frame_memory_handle = new_frame, new_frame_memory

		new_bg, new_bg_mem, bg_made := canvas_try_create(req_w, req_h)
		if !bg_made {
			canvas_free(frame, frame_memory_handle)
			frame, frame_memory_handle = {}, 0
			if f, fm, ok := canvas_try_create(screen.width, screen.height); ok {
				frame, frame_memory_handle = f, fm
			}
			if b, bm, ok := canvas_try_create(screen.width, screen.height); ok {
				background, background_memory_handle = b, bm
				background_build()
			}
			browser_resize_pending_seq = req_seq
			damage_whole_screen()
			return true
		}
		background, background_memory_handle = new_bg, new_bg_mem
	}

	screen.width = req_w
	screen.height = req_h
	screen.stride = req_w
	screen_pages[0] = screen
	desktop_size_follow_screen(true) // scale.odin
	background_build()
	bar_mark_build()
	bar_layout_update()
	pointer_drawn_valid = false
	pointer_update(0)
	for &client in clients {
		if client.ring.head == nil || !client.created {
			continue
		}
		work_area_send(&client)
		window_fit_now(&client) // scale.odin
	}
	damage_whole_screen()
	palette_refresh()
	browser_resize_pending_seq = req_seq
	return true
}

// browser_resize_note_damage records the tight bounding box of the areas
// drawn in the current frame so the browser worker can copy and convert only
// the damaged pixels instead of the entire framebuffer.
browser_resize_note_damage :: proc "contextless" (areas: []Rectangle) {
	if browser_resize_page == nil {
		return
	}
	if len(areas) == 0 {
		browser_resize_has_dirty = false
		return
	}
	box := areas[0]
	for area in areas[1:] {
		box.left = min(box.left, area.left)
		box.top = min(box.top, area.top)
		box.right = max(box.right, area.right)
		box.bottom = max(box.bottom, area.bottom)
	}
	box.left = max(box.left, 0)
	box.top = max(box.top, 0)
	box.right = min(box.right, screen.width)
	box.bottom = min(box.bottom, screen.height)
	browser_resize_dirty = box
	browser_resize_has_dirty = box.left < box.right && box.top < box.bottom
}

// browser_resize_ack_after_frame publishes the painted damage bounds, monotonic
// frame sequence, and active resize dimensions once draw() finishes writing to
// screen.pixels.
browser_resize_ack_after_frame :: proc "contextless" () {
	page := browser_resize_page
	if page == nil {
		return
	}
	resized := browser_resize_pending_seq != browser_resize_ack_seq
	page.desktop_width = u32(max(desktop_width, 0))
	page.desktop_height = u32(max(desktop_height, 0))
	if resized {
		page.dirty_x = 0
		page.dirty_y = 0
		page.dirty_w = u32(screen.width)
		page.dirty_h = u32(screen.height)
		page.ack_width = u32(screen.width)
		page.ack_height = u32(screen.height)
		intrinsics.atomic_store_explicit(&page.ack_seq, browser_resize_pending_seq, .Release)
		browser_resize_ack_seq = browser_resize_pending_seq
	} else if browser_resize_has_dirty {
		page.dirty_x = u32(browser_resize_dirty.left)
		page.dirty_y = u32(browser_resize_dirty.top)
		page.dirty_w = u32(browser_resize_dirty.right - browser_resize_dirty.left)
		page.dirty_h = u32(browser_resize_dirty.bottom - browser_resize_dirty.top)
	} else {
		page.dirty_x = 0
		page.dirty_y = 0
		page.dirty_w = u32(screen.width)
		page.dirty_h = u32(screen.height)
	}
	browser_resize_has_dirty = false
	browser_resize_frame_seq += 1
	if browser_resize_frame_seq == 0 {
		browser_resize_frame_seq = 1
	}
	intrinsics.atomic_store_explicit(&page.frame_seq, browser_resize_frame_seq, .Release)
}
