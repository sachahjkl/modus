#+build !freestanding
#+build !modus
package root_plan_values

import "core:testing"
import "modus:contract/chosen_values"
import "modus:contract/memory_screen"
import "modus:contract/plan_values"

@(private = "file")
values_of :: proc(defaults, locks: []chosen_values.Change) -> (values: plan_values.Owner_Values) {
	defaults_bytes := make([]u8, chosen_values.HEADER_SIZE + 32 * chosen_values.ENTRY_SIZE, context.temp_allocator)
	locks_bytes := make([]u8, chosen_values.HEADER_SIZE + 32 * chosen_values.ENTRY_SIZE, context.temp_allocator)
	written, _ := chosen_values.write_record({}, defaults, defaults_bytes)
	values.defaults, _ = chosen_values.read_record(defaults_bytes[:written])
	written, _ = chosen_values.write_record({}, locks, locks_bytes)
	values.locks, _ = chosen_values.read_record(locks_bytes[:written])
	return values
}

// A share, growth factor, growth period, disk class field, and sizes outside
// their borders hold as no value, at each edge; a start size past the largest
// size gives the four defaults together; the values that pass hold, a lock
// over a default. No value is the defaults.
@(test)
the_plan_of_the_root_is_read_at_its_borders :: proc(t: ^testing.T) {
	none, none_refused := root_plan_of({})
	testing.expect(t, none == ROOT_PLAN_DEFAULTS && !none_refused)
	for share in ([?]u64{0, BUDGET_SHARE_MOST + 1, max(u64)}) {
		plan, _ := root_plan_of(values_of({{name = BUDGET_SHARE_FIELD, kind = .Choose, value = share}}, nil))
		testing.expectf(t, plan.budget_share == BUDGET_SHARE_DEFAULT && plan.budget_share_layer == .Contract_Default, "the share %d is taken", share)
	}
	for factor in ([?]u64{0, DEFAULT_GROWTH_FACTOR_MOST + 1, max(u64)}) {
		plan, _ := root_plan_of(values_of({{name = DEFAULT_GROWTH_FACTOR_FIELD, kind = .Choose, value = factor}}, nil))
		testing.expectf(t, plan.default_growth_factor == DEFAULT_GROWTH_FACTOR_DEFAULT && plan.growth_factor_layer == .Contract_Default, "the factor %d is taken", factor)
	}
	for headroom in ([?]u64{0, SYSTEM_HEADROOM_PARTS_LEAST - 1, SYSTEM_HEADROOM_PARTS_MOST + 1, max(u64)}) {
		plan, _ := root_plan_of(values_of({{name = SYSTEM_HEADROOM_PARTS_FIELD, kind = .Choose, value = headroom}}, nil))
		testing.expectf(t, plan.system_headroom_parts == SYSTEM_HEADROOM_PARTS_DEFAULT && plan.system_headroom_layer == .Contract_Default, "the headroom %d is taken", headroom)
	}
	for width in ([?]u64{0, u64(memory_screen.MIN_WIDTH) - 1, u64(memory_screen.MAX_WIDTH) + 1, max(u64)}) {
		plan, _ := root_plan_of(values_of({{name = MEMORY_SCREEN_START_WIDTH_FIELD, kind = .Choose, value = width}}, nil))
		testing.expectf(t, plan.memory_screen_start_width == ROOT_PLAN_DEFAULTS.memory_screen_start_width, "the width %d is taken", width)
	}
	past, refused := root_plan_of(values_of({{name = MEMORY_SCREEN_START_WIDTH_FIELD, kind = .Choose, value = 1280}, {name = MEMORY_SCREEN_MOST_WIDTH_FIELD, kind = .Choose, value = 1024}}, nil))
	testing.expect(t, refused && past.memory_screen_start_width == ROOT_PLAN_DEFAULTS.memory_screen_start_width && past.memory_screen_most_width == ROOT_PLAN_DEFAULTS.memory_screen_most_width)
	edges, edges_refused := root_plan_of(values_of({
		{name = BUDGET_SHARE_FIELD, kind = .Choose, value = BUDGET_SHARE_MOST},
		{name = DEFAULT_GROWTH_FACTOR_FIELD, kind = .Choose, value = DEFAULT_GROWTH_FACTOR_MOST},
		{name = SYSTEM_HEADROOM_PARTS_FIELD, kind = .Choose, value = SYSTEM_HEADROOM_PARTS_LEAST},
		{name = DISK_PROCESSES_PAGES_FIELD, kind = .Choose, value = 16_384},
		{name = DISK_PROCESSES_PROCESSES_FIELD, kind = .Choose, value = 8},
		{name = DISK_PROCESSES_THREADS_FIELD, kind = .Choose, value = 32},
		{name = DISK_PROCESSES_PROCESSOR_FIELD, kind = .Choose, value = 2_000_000},
		{name = MEMORY_SCREEN_START_WIDTH_FIELD, kind = .Choose, value = u64(memory_screen.MIN_WIDTH)},
		{name = MEMORY_SCREEN_START_HEIGHT_FIELD, kind = .Choose, value = u64(memory_screen.MIN_HEIGHT)},
	}, {
		{name = MEMORY_SCREEN_MOST_WIDTH_FIELD, kind = .Choose, value = 1280},
		{name = DEFAULT_GROWTH_FACTOR_FIELD, kind = .Choose, value = DEFAULT_GROWTH_FACTOR_LEAST},
	}))
	testing.expect(t, !edges_refused && edges.budget_share == BUDGET_SHARE_MOST && edges.budget_share_layer == .Plan_Default)
	testing.expect(t, edges.default_growth_factor == DEFAULT_GROWTH_FACTOR_LEAST && edges.growth_factor_layer == .Locked)
	testing.expect(t, edges.system_headroom_parts == SYSTEM_HEADROOM_PARTS_LEAST && edges.system_headroom_layer == .Plan_Default)
	testing.expect(t, edges.disk_processes_pages == 16_384 && edges.disk_processes_processes == 8 && edges.disk_processes_threads == 32 && edges.disk_processes_processor == 2_000_000)
	testing.expect(t, edges.memory_screen_start_width == memory_screen.MIN_WIDTH && edges.memory_screen_most_width == 1280 && edges.memory_screen_layer == .Locked)
	for blocks in ([?]u64{0, STORE_BLOCKS_MOST + 1, max(u64)}) {
		_, found := store_blocks_of(values_of({{name = STORE_BLOCKS_FIELD, kind = .Choose, value = blocks}}, nil))
		testing.expectf(t, !found, "the quota %d is taken", blocks)
	}
	quota, quota_found := store_blocks_of(values_of(nil, {{name = STORE_BLOCKS_FIELD, kind = .Choose, value = STORE_BLOCKS_LEAST}}))
	testing.expect(t, quota_found && quota == STORE_BLOCKS_LEAST)
}

// Per-owner budget policy rows enforce each border, refuse pages + share
// together, accept budget_strict (0 or 1), and accept zero log records
// distinctly from unset.
@(test)
module_budget_policy_enforces_borders_and_conflicts :: proc(t: ^testing.T) {
	empty, conflict := module_budget_policy_of({})
	testing.expect(t, empty == {} && !conflict)
	_, has_size := planned_pages_of(empty, 262_144)
	testing.expect(t, !has_size)

	// Out-of-range values are refused at each edge.
	for bad_pages in ([?]u64{0, BUDGET_PAGES_MOST + 1, max(u64)}) {
		pol, _ := module_budget_policy_of(values_of({{name = BUDGET_PAGES_FIELD, kind = .Choose, value = bad_pages}}, nil))
		testing.expectf(t, pol.size_kind == .Default, "bad pages %d accepted", bad_pages)
	}
	for bad_share in ([?]u64{0, BUDGET_SHARE_PARTS_MOST + 1, max(u64)}) {
		pol, _ := module_budget_policy_of(values_of({{name = BUDGET_SHARE_PARTS_FIELD, kind = .Choose, value = bad_share}}, nil))
		testing.expectf(t, pol.size_kind == .Default, "bad share %d accepted", bad_share)
	}
	for bad_strict in ([?]u64{2, max(u64)}) {
		pol, _ := module_budget_policy_of(values_of({{name = BUDGET_STRICT_FIELD, kind = .Choose, value = bad_strict}}, nil))
		testing.expectf(t, !pol.has_strict, "bad strict %d accepted", bad_strict)
	}
	for bad_proc in ([?]u64{0, BUDGET_PROCESSOR_LEAST - 1, BUDGET_PROCESSOR_MOST + 1, max(u64)}) {
		pol, _ := module_budget_policy_of(values_of({{name = BUDGET_PROCESSOR_FIELD, kind = .Choose, value = bad_proc}}, nil))
		testing.expectf(t, !pol.has_processor, "bad processor %d accepted", bad_proc)
	}
	for bad_log in ([?]u64{BUDGET_LOG_RECORDS_MOST + 1, max(u64)}) {
		pol, _ := module_budget_policy_of(values_of({{name = BUDGET_LOG_RECORDS_FIELD, kind = .Choose, value = bad_log}}, nil))
		testing.expectf(t, !pol.has_log_records, "bad log_records %d accepted", bad_log)
	}

	// Both pages and share_parts conflict: both are dropped.
	both, both_conflict := module_budget_policy_of(values_of({
		{name = BUDGET_PAGES_FIELD, kind = .Choose, value = 4096},
		{name = BUDGET_SHARE_PARTS_FIELD, kind = .Choose, value = 128},
	}, nil))
	testing.expect(t, both_conflict && both.size_kind == .Default && both.pages == 0 && both.share_parts == 0)

	// Valid full row, including 0 log records, strict = 1, and ceiling clamping share_parts.
	valid, valid_conflict := module_budget_policy_of(values_of({
		{name = BUDGET_SHARE_PARTS_FIELD, kind = .Choose, value = 256},
		{name = BUDGET_CEILING_PAGES_FIELD, kind = .Choose, value = 8192},
		{name = BUDGET_STRICT_FIELD, kind = .Choose, value = 1},
		{name = BUDGET_PROCESSOR_FIELD, kind = .Choose, value = 1_500_000},
		{name = BUDGET_LOG_RECORDS_FIELD, kind = .Choose, value = 0},
		{name = BUDGET_SCREEN_PAGES_FIELD, kind = .Choose, value = 512},
	}, nil))
	testing.expect(t, !valid_conflict)
	testing.expect(t, valid.size_kind == .Share_Parts && valid.share_parts == 256)
	testing.expect(t, valid.has_ceiling && valid.ceiling_pages == 8192)
	testing.expect(t, valid.has_strict && valid.strict)
	testing.expect(t, valid.has_processor && valid.processor == 1_500_000)
	testing.expect(t, valid.has_log_records && valid.log_records == 0)
	testing.expect(t, valid.has_screen_pages && valid.screen_pages == 512)
	scaled, scaled_ok := planned_pages_of(valid, 262_144)
	testing.expect(t, scaled_ok && scaled == 8192) // Ceiling 8192 caps 65536.

	// field_range_of separates root fields from per-owner fields.
	_, root_has_owner_field := field_range_of(OWNER, BUDGET_PAGES_FIELD)
	testing.expect(t, !root_has_owner_field)
	_, root_has_headroom := field_range_of(OWNER, SYSTEM_HEADROOM_PARTS_FIELD)
	testing.expect(t, root_has_headroom)
	_, other_has_headroom := field_range_of("console", SYSTEM_HEADROOM_PARTS_FIELD)
	testing.expect(t, !other_has_headroom)
	range, other_has_ceiling := field_range_of("console", BUDGET_CEILING_PAGES_FIELD)
	testing.expect(t, other_has_ceiling && range.least == BUDGET_PAGES_LEAST && range.most == BUDGET_PAGES_MOST)
}

// Merging budget policy layers keeps base fields whenever a higher-precedence
// layer omits them (such as a live plan that only changes a non-budget setting
// of the same owner) and overrides explicitly set fields.
@(test)
module_budget_policy_merge_precedence_and_edges :: proc(t: ^testing.T) {
	base := Module_Budget_Policy {
		size_kind        = .Pages,
		pages            = 16_384,
		ceiling_pages    = 32_768,
		has_ceiling      = true,
		strict           = false,
		has_strict       = true,
		processor        = 2_000_000,
		has_processor    = true,
		log_records      = 40,
		has_log_records  = true,
		screen_pages     = 2_048,
		has_screen_pages = true,
	}

	// Empty override preserves every base field.
	testing.expect_value(t, module_budget_policy_merge({}, base), base)
	// Empty base returns override unchanged.
	testing.expect_value(t, module_budget_policy_merge(base, {}), base)

	// Override with strict = true and 0 log records replaces strict and log
	// records while inheriting size, ceiling, processor, and screen pages.
	strict_override := Module_Budget_Policy {
		strict          = true,
		has_strict      = true,
		log_records     = 0,
		has_log_records = true,
	}
	merged := module_budget_policy_merge(strict_override, base)
	testing.expect(t, merged.size_kind == .Pages && merged.pages == 16_384)
	testing.expect(t, merged.has_strict && merged.strict)
	testing.expect(t, merged.has_log_records && merged.log_records == 0)
	testing.expect(t, merged.has_processor && merged.processor == 2_000_000)
	testing.expect(t, merged.has_screen_pages && merged.screen_pages == 2_048)
	testing.expect(t, merged.has_ceiling && merged.ceiling_pages == 32_768)
}

// script_fonts_cache_key and script_fonts_manifest_hash enforce strict
// 64-lowercase-hex non-zero parsing and lock-over-default precedence.
@(test)
script_fonts_cache_key_and_manifest_hash_borders :: proc(t: ^testing.T) {
	bad_keys := [?]string{
		"",
		"a",
		"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcde",   // 63 chars
		"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef0", // 65 chars
		"0000000000000000000000000000000000000000000000000000000000000000",  // all zero
		"ABCDEF0123456789abcdef0123456789abcdef0123456789abcdef0123456789",  // uppercase
		"zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz",  // non-hex
	}
	for bad in bad_keys {
		_, ok := hex_key_parse(bad)
		testing.expectf(t, !ok, "bad hex key %q accepted", bad)
		plan, _ := root_plan_of(values_of({
			{name = SCRIPT_FONTS_CACHE_KEY_FIELD, kind = .Choose_Text, text = bad},
			{name = SCRIPT_FONTS_MANIFEST_HASH_FIELD, kind = .Choose_Text, text = bad},
		}, nil))
		testing.expect(t, plan.script_fonts_cache_key == {} && plan.script_fonts_cache_key_layer == .Contract_Default)
		testing.expect(t, plan.script_fonts_manifest_hash == {} && plan.script_fonts_manifest_hash_layer == .Contract_Default)
	}

	key_a := "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
	key_b := "fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210"
	parsed_a, ok_a := hex_key_parse(key_a)
	parsed_b, ok_b := hex_key_parse(key_b)
	testing.expect(t, ok_a && ok_b && parsed_a[0] == 0x01 && parsed_a[31] == 0xef && parsed_b[0] == 0xfe)

	plan, refused := root_plan_of(values_of({
		{name = SCRIPT_FONTS_CACHE_KEY_FIELD, kind = .Choose_Text, text = key_a},
		{name = SCRIPT_FONTS_MANIFEST_HASH_FIELD, kind = .Choose_Text, text = key_a},
	}, {
		{name = SCRIPT_FONTS_CACHE_KEY_FIELD, kind = .Choose_Text, text = key_b},
	}))
	testing.expect(t, !refused)
	testing.expect(t, plan.script_fonts_cache_key == parsed_b && plan.script_fonts_cache_key_layer == .Locked)
	testing.expect(t, plan.script_fonts_manifest_hash == parsed_a && plan.script_fonts_manifest_hash_layer == .Plan_Default)
	testing.expect(t, root_text_field_is(SCRIPT_FONTS_CACHE_KEY_FIELD))
	testing.expect(t, root_text_field_is(SCRIPT_FONTS_MANIFEST_HASH_FIELD))
	testing.expect(t, !root_text_field_is(BUDGET_SHARE_FIELD))
}
