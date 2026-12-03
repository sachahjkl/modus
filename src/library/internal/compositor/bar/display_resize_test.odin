#+build !freestanding
package bar

import "core:testing"

@(test)
canvas_pages_of_refuses_bad_edges_and_rounds_up :: proc(t: ^testing.T) {
	for bad in ([][2]int{{0, 0}, {0, 100}, {100, 0}, {-1, 100}, {100, -1}, {DISPLAY_DIMENSION_LIMIT + 1, 1}, {1, DISPLAY_DIMENSION_LIMIT + 1}, {min(int), min(int)}, {max(int), max(int)}}) {
		pages, ok := canvas_pages_of(bad[0], bad[1])
		testing.expectf(t, !ok && pages == 0, "expected refusal for %v, got pages=%d ok=%v", bad, pages, ok)
	}
	one_pages, one_ok := canvas_pages_of(1, 1)
	testing.expect(t, one_ok && one_pages == 1)
	hd_pages, hd_ok := canvas_pages_of(1920, 1080)
	testing.expect(t, hd_ok && hd_pages == 2025)

	mandatory, scanout, start_ok := compositor_startup_pages_needed(1920, 1080)
	testing.expect(t, start_ok)
	testing.expect_value(t, mandatory, u64(4050))
	testing.expect_value(t, scanout, u64(2026))

	_, _, bad_start := compositor_startup_pages_needed(0, 1080)
	testing.expect(t, !bad_start)
}

@(test)
display_resize_during_boot_defers_until_ready_then_applies :: proc(t: ^testing.T) {
	MAX_BYTES :: u64(1920 * 1200 * 4)
	// Sequence 1 arrived during boot while compositor is not yet ready:
	// must defer so last_sequence stays 0 and the resize is not lost.
	deferred := display_resize_plan(false, 1, 0, 1440, 900, 640, 400, 1920, 1200, MAX_BYTES, 1280, 720, 4096)
	testing.expect_value(t, deferred.action, Display_Resize_Action.Defer)

	// Once startup finishes (ready = true), the same boot-time request applies cleanly.
	applied := display_resize_plan(true, 1, 0, 1440, 900, 640, 400, 1920, 1200, MAX_BYTES, 1280, 720, 4096)
	testing.expect_value(t, applied.action, Display_Resize_Action.Apply)
	testing.expect_value(t, applied.width, 1440)
	testing.expect_value(t, applied.height, 900)

	// After sequence 1 is processed, polling again with sequence 1 does nothing.
	idle := display_resize_plan(true, 1, 1, 1440, 900, 640, 400, 1920, 1200, MAX_BYTES, 1440, 900, 4096)
	testing.expect_value(t, idle.action, Display_Resize_Action.None)

	// Requesting the current size acknowledges without reallocation.
	same := display_resize_plan(true, 2, 1, 1440, 900, 640, 400, 1920, 1200, MAX_BYTES, 1440, 900, 0)
	testing.expect_value(t, same.action, Display_Resize_Action.Acknowledge_Unchanged)
}

@(test)
display_resize_plan_enforces_bounds_and_budget_headroom :: proc(t: ^testing.T) {
	MAX_BYTES :: u64(1920 * 1200 * 4)
	// Invalid dimensions: below minimum, above maximum, past byte cap, or bad bounds.
	for bad in ([][2]int{{0, 0}, {639, 400}, {640, 399}, {1921, 1080}, {1920, 1201}, {-10, 500}}) {
		plan := display_resize_plan(true, 1, 0, bad[0], bad[1], 640, 400, 1920, 1200, MAX_BYTES, 1024, 768, 10000)
		testing.expectf(t, plan.action == .Refuse_Invalid, "expected Refuse_Invalid for %v, got %v", bad, plan.action)
	}
	tight_bytes := display_resize_plan(true, 1, 0, 1920, 1080, 640, 400, 1920, 1200, 1920 * 1080 * 4 - 4, 1024, 768, 10000)
	testing.expect_value(t, tight_bytes.action, Display_Resize_Action.Refuse_Invalid)

	// Budget checks: 800x600 -> 469 pages per canvas; 1920x1080 -> 2025 pages per canvas.
	old_pages, _ := canvas_pages_of(800, 600)
	new_pages, _ := canvas_pages_of(1920, 1080)
	steady_delta := 2 * (new_pages - old_pages)

	// One page short of steady-state requirement: refuse before touching live canvases.
	short_budget := display_resize_plan(true, 1, 0, 1920, 1080, 640, 400, 1920, 1200, MAX_BYTES, 800, 600, steady_delta - 1)
	testing.expect_value(t, short_budget.action, Display_Resize_Action.Refuse_Budget)

	// Exact steady-state delta fits by freeing background first (steady_delta + old_pages >= new_pages).
	tight_budget := display_resize_plan(true, 1, 0, 1920, 1080, 640, 400, 1920, 1200, MAX_BYTES, 800, 600, steady_delta)
	testing.expect_value(t, tight_budget.action, Display_Resize_Action.Apply_Free_Background_First)

	// Full headroom allows allocating both new canvases before freeing the old pair.
	ample_budget := display_resize_plan(true, 1, 0, 1920, 1080, 640, 400, 1920, 1200, MAX_BYTES, 800, 600, 2 * new_pages)
	testing.expect_value(t, ample_budget.action, Display_Resize_Action.Apply)

	// Shrinking 1920x1080 -> 800x600 with zero free pages succeeds by freeing background first.
	shrink_tight := display_resize_plan(true, 1, 0, 800, 600, 640, 400, 1920, 1200, MAX_BYTES, 1920, 1080, 0)
	testing.expect_value(t, shrink_tight.action, Display_Resize_Action.Apply_Free_Background_First)
}
