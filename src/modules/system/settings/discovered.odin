package settings_process

// Dynamic module settings discovery and background service worker
// (src/md/features/module_settings.md and src/md/features/settings_window.md).
//
// Reads module descriptions from the boot image (`module.parameter_setting`,
// `module.enum_type`, `choices_export`, `instances_export`, `settings_state`)
// and exposes one card per discovered module alongside the four core cards.
// All cross-process calls (connect, settings_state, choices/instances tables,
// and set) execute on a dedicated worker thread so the interface loop never
// blocks.

import "base:intrinsics"
import "modus:contract/chosen_values"
import "modus:contract/enum_word"
import "modus:contract/errors"
import "modus:contract/isolated"
import "modus:contract/module"
import "modus:contract/ring"
import "modus:contract/text_encoding"
import "modus:graphics"
import "modus:interface"
import "modus:layout"
import "modus:system"

// Plan value: holds up to 8 discovered modules beside the 4 core sections
// (currently compositor, monitor, browser, leaving room for 5 more).
DISCOVERED_MODULE_CAPACITY :: 8
// Format property: matches module.PARAMETER_CAPACITY.
DISCOVERED_PARAMETER_CAPACITY :: module.PARAMETER_CAPACITY
// Plan value: up to 12 selectable values per discovered parameter (enum
// members, range stops, or open choices).
DISCOVERED_VALUE_CAPACITY :: 12
// Plan value: up to 8 instances from an instances_export table.
DISCOVERED_INSTANCE_CAPACITY :: 8
// Format property: matches module.NAME_CAPACITY / chosen_values.NAME_CAPACITY.
DISCOVERED_NAME_BYTES :: 32
// Plan value: human-readable heading formatted from a parameter name.
DISCOVERED_TITLE_BYTES :: 64
// Plan value: display label of a value button or instance button.
DISCOVERED_LABEL_BYTES :: 32
// Plan value: explanatory caption line under a discovered parameter title.
DISCOVERED_CAPTION_BYTES :: 96
// Plan value: stack pages for the settings worker thread.
SETTINGS_WORKER_STACK_PAGES :: 16
// Plan value: buffer for table rows read from settings_state / choices / instances.
DISCOVERED_TABLE_BUFFER_BYTES :: 2048

// Control kind derived from a module export parameter's description.
Discovered_Parameter_Kind :: enum u8 {
	Enum      = 0, // Enum parameter: one button per member.
	Range     = 1, // Ranged Integer parameter: stops computed via module.range_stops.
	Choices   = 2, // Integer parameter with choices_export: buttons populated from the table export.
	Instances = 3, // First Integer parameter with instances_export: instance selector row.
	Text      = 4, // Bounded Text parameter (such as browser.home).
}

// One setting parameter discovered from a module's `set` export.
Discovered_Parameter :: struct {
	kind:                Discovered_Parameter_Kind,
	parameter_index:     int, // Index in the `set` export's parameters (0 ..< parameter_count).
	optional:            bool,
	name:                [DISCOVERED_NAME_BYTES]u8,
	name_length:         int,
	title:               [DISCOVERED_TITLE_BYTES]u8,
	title_length:        int,
	caption:             [DISCOVERED_CAPTION_BYTES]u8,
	caption_length:      int,
	range_least:         i64,
	range_most:          i64,
	choices_export:      u32,
	instances_export:    u32,
	value_count:         int,
	values:              [DISCOVERED_VALUE_CAPACITY]i64,
	value_labels:        [DISCOVERED_VALUE_CAPACITY][DISCOVERED_LABEL_BYTES]u8,
	value_label_lengths: [DISCOVERED_VALUE_CAPACITY]u8,
	current_value:       i64,
	current_known:       bool,
	layer:               chosen_values.Layer,
}

// One module discovered from the boot image that declares a `set` export with
// optional settings parameters.
Discovered_Module :: struct {
	name:                     [DISCOVERED_NAME_BYTES]u8,
	name_length:              int,
	title:                    [DISCOVERED_NAME_BYTES]u8, // Uppercase card heading.
	title_length:             int,
	file:                     []u8, // Read-only validated module bytes in the boot image.
	set_export:               u32,
	settings_state_export:    u32,
	parameter_count:          int,
	parameters:               [DISCOVERED_PARAMETER_CAPACITY]Discovered_Parameter,
	has_instances:            bool,
	instance_parameter_index: int, // Index in `parameters` of the .Instances entry.
	selected_instance_index:  int, // Chosen index in parameters[instance_parameter_index].values.
	state_loaded:             bool,
}

// Collection of all discovered modules rendered alongside the core cards.
Discovered_Set :: struct {
	modules:      [DISCOVERED_MODULE_CAPACITY]Discovered_Module,
	module_count: int,
}

// Boxes allocated in the layout tree for one discovered parameter.
Discovered_Parameter_Boxes :: struct {
	title:       layout.Box_Index,
	explanation: layout.Box_Index,
	values:      [DISCOVERED_VALUE_CAPACITY]layout.Box_Index,
}

// Boxes allocated in the layout tree for one discovered module card.
Discovered_Card_Boxes :: struct {
	card:       layout.Box_Index,
	parameters: [DISCOVERED_PARAMETER_CAPACITY]Discovered_Parameter_Boxes,
}

// discovered_parameter_name returns the canonical parameter name slice.
discovered_parameter_name :: proc "contextless" (parameter: ^Discovered_Parameter) -> string {
	return string(parameter.name[:min(parameter.name_length, DISCOVERED_NAME_BYTES)])
}

// discovered_parameter_title returns the human-readable parameter title slice.
discovered_parameter_title :: proc "contextless" (parameter: ^Discovered_Parameter) -> string {
	return string(parameter.title[:min(parameter.title_length, DISCOVERED_TITLE_BYTES)])
}

// discovered_parameter_caption returns the parameter caption slice.
discovered_parameter_caption :: proc "contextless" (parameter: ^Discovered_Parameter) -> string {
	return string(parameter.caption[:min(parameter.caption_length, DISCOVERED_CAPTION_BYTES)])
}

// discovered_value_label returns the display label of value index.
discovered_value_label :: proc "contextless" (parameter: ^Discovered_Parameter, index: int) -> string {
	if index < 0 || index >= parameter.value_count {
		return ""
	}
	return string(parameter.value_labels[index][:min(int(parameter.value_label_lengths[index]), DISCOVERED_LABEL_BYTES)])
}

// discovered_module_name returns the module's canonical lowercase name.
discovered_module_name :: proc "contextless" (discovered_module: ^Discovered_Module) -> string {
	return string(discovered_module.name[:min(discovered_module.name_length, DISCOVERED_NAME_BYTES)])
}

// discovered_module_title returns the module's uppercase card title.
discovered_module_title :: proc "contextless" (discovered_module: ^Discovered_Module) -> string {
	return string(discovered_module.title[:min(discovered_module.title_length, DISCOVERED_NAME_BYTES)])
}

// discovered_expanded_word maps common abbreviated identifier tokens to complete words.
@(private = "file")
discovered_expanded_word :: proc "contextless" (token: string) -> string {
	switch token {
	case "ms":
		return "milliseconds"
	case "sec":
		return "seconds"
	case "min":
		return "minimum"
	case "max":
		return "maximum"
	case "cfg":
		return "configuration"
	case "nav":
		return "navigation"
	case "ctx":
		return "context"
	case "dir":
		return "directory"
	case "buf":
		return "buffer"
	case "len":
		return "length"
	case "idx":
		return "index"
	case "num":
		return "number"
	case "cnt":
		return "count"
	case "param":
		return "parameter"
	case "mod":
		return "module"
	case "app":
		return "application"
	}
	return token
}

// discovered_title_format converts a snake_case identifier into sentence-case
// complete words separated by spaces.
discovered_title_format :: proc "contextless" (destination: []u8, source: string) -> int {
	if len(destination) == 0 || len(source) == 0 {
		return 0
	}
	written := 0
	index := 0
	for index < len(source) && written < len(destination) {
		for index < len(source) && source[index] == '_' {
			index += 1
		}
		if index >= len(source) {
			break
		}
		start := index
		for index < len(source) && source[index] != '_' {
			index += 1
		}
		word := discovered_expanded_word(source[start:index])
		if written > 0 {
			if written >= len(destination) {
				break
			}
			destination[written] = ' '
			written += 1
		}
		word_start := written
		written += copy(destination[written:], word)
		if word_start == 0 && written > 0 && destination[0] >= 'a' && destination[0] <= 'z' {
			destination[0] -= 'a' - 'A'
		}
	}
	return written
}

// write_signed_i64 formats a signed 64-bit integer into buffer.
@(private = "file")
write_signed_i64 :: proc "contextless" (buffer: []u8, value: i64) -> int {
	if len(buffer) == 0 {
		return 0
	}
	digits: [24]u8
	place := len(digits)
	negative := value < 0
	magnitude := negative ? u64(-value) : u64(value)
	for magnitude > 0 || place == len(digits) {
		place -= 1
		digits[place] = u8('0' + magnitude % 10)
		magnitude /= 10
	}
	if negative {
		place -= 1
		digits[place] = '-'
	}
	return copy(buffer, digits[place:])
}

// format_parameter_caption builds a concise single-line description of a
// discovered parameter from its kind, range, or export links.
@(private = "file")
format_parameter_caption :: proc "contextless" (parameter: ^Discovered_Parameter) {
	position := 0
	put :: proc "contextless" (destination: []u8, position: ^int, text: string) {
		position^ += copy(destination[position^:], text)
	}
	switch parameter.kind {
	case .Enum:
		put(parameter.caption[:], &position, "Choose a value.")
	case .Range:
		put(parameter.caption[:], &position, "Range ")
		position += write_signed_i64(parameter.caption[position:], parameter.range_least)
		put(parameter.caption[:], &position, " to ")
		position += write_signed_i64(parameter.caption[position:], parameter.range_most)
		put(parameter.caption[:], &position, ".")
	case .Choices:
		put(parameter.caption[:], &position, "Choices reported by the module.")
	case .Instances:
		put(parameter.caption[:], &position, "Instance to configure.")
	case .Text:
		put(parameter.caption[:], &position, "Text, ")
		position += write_signed_i64(parameter.caption[position:], parameter.range_least)
		put(parameter.caption[:], &position, " to ")
		position += write_signed_i64(parameter.caption[position:], parameter.range_most)
		put(parameter.caption[:], &position, " bytes.")
	}
	parameter.caption_length = position
}

@(rodata)
discovered_language_english := [1]string{"en"}

// module_settings_discover_file inspects one validated module binary and
// populates out if it declares a `set` export with optional parameters
// (Enum, ranged Integer, choices_export, instances_export, or bounded Text).
// Refuses invalid binaries or modules with no discoverable settings, leaving
// out zeroed.
module_settings_discover_file :: proc "contextless" (name: string, file: []u8, out: ^Discovered_Module) -> bool {
	out^ = {}
	if len(name) == 0 || len(name) > DISCOVERED_NAME_BYTES || len(file) == 0 {
		return false
	}
	if module.validate(file) != .None {
		return false
	}
	export_count := module.count(file, .Exports)
	set_export: u32 = 0
	set_function: module.Function
	state_export: u32 = 0
	for export_index in u32(1) ..< export_count {
		function, ok := module.function(file, export_index)
		if !ok {
			continue
		}
		function_name := module.string_at(file, function.name_offset, function.name_count)
		if function_name == "set" && function.parameter_count > 0 {
			set_export = export_index
			set_function = function
		} else if function_name == "settings_state" && function.parameter_count == 0 && function.result == u8(module.Type.Table) {
			state_export = export_index
		}
	}
	if set_export == 0 {
		return false
	}
	// Require at least one optional parameter so non-settings `set` exports
	// (such as set(index, value)) are not mistaken for module settings.
	has_optional := false
	parameter_limit := min(int(set_function.parameter_count), DISCOVERED_PARAMETER_CAPACITY)
	for parameter_position in 0 ..< parameter_limit {
		if module.parameter_optional(set_function, parameter_position) {
			has_optional = true
			break
		}
	}
	if !has_optional {
		return false
	}

	out.name_length = copy(out.name[:], name)
	for character_index in 0 ..< out.name_length {
		character := out.name[character_index]
		if character >= 'a' && character <= 'z' {
			character -= 'a' - 'A'
		} else if character == '_' {
			character = ' '
		}
		out.title[character_index] = character
	}
	out.title_length = out.name_length
	out.file = file
	out.set_export = set_export
	out.settings_state_export = state_export

	for parameter_position in 0 ..< parameter_limit {
		parameter_type, parameter_type_ok := module.function_parameter_type(set_function, parameter_position)
		if !parameter_type_ok {
			continue
		}
		parameter_name := module.string_at(file, set_function.parameter_names[parameter_position], u32(set_function.parameter_name_counts[parameter_position]))
		if len(parameter_name) == 0 || len(parameter_name) > DISCOVERED_NAME_BYTES {
			continue
		}
		setting, has_setting := module.parameter_setting(file, set_export, parameter_position)
		parameter := &out.parameters[out.parameter_count]
		parameter^ = {}
		parameter.parameter_index = parameter_position
		parameter.optional = module.parameter_optional(set_function, parameter_position)
		parameter.name_length = copy(parameter.name[:], parameter_name)
		parameter.title_length = discovered_title_format(parameter.title[:], parameter_name)
		recognized := false

		switch parameter_type {
		case .Enum:
			enum_index, _ := module.enum_detail_of(set_function.parameter_details[parameter_position])
			described, problem := module.enum_type(file, enum_index)
			if problem == .None && described.member_count > 0 {
				parameter.kind = .Enum
				limit := min(int(described.member_count), DISCOVERED_VALUE_CAPACITY)
				for member_index in 0 ..< limit {
					member, member_ok := module.enum_member(file, described, u32(member_index))
					if !member_ok {
						continue
					}
					member_name := module.string_at(file, member.name_offset, member.name_count)
					display_text := module.member_display_text(file, enum_index, described, u32(member_index), discovered_language_english[:])
					if len(display_text) == 0 || len(display_text) > DISCOVERED_LABEL_BYTES {
						continue
					}
					value_index := parameter.value_count
					parameter.values[value_index] = member.value
					if display_text == member_name {
						parameter.value_label_lengths[value_index] = u8(discovered_title_format(parameter.value_labels[value_index][:], display_text))
					} else {
						parameter.value_label_lengths[value_index] = u8(copy(parameter.value_labels[value_index][:], display_text))
					}
					parameter.value_count += 1
				}
				recognized = parameter.value_count > 0
			}
		case .Integer:
			if has_setting {
				if parameter_position == 0 && setting.instances_export != 0 {
					parameter.kind = .Instances
					parameter.instances_export = setting.instances_export
					out.has_instances = true
					out.instance_parameter_index = out.parameter_count
					recognized = true
				} else if setting.choices_export != 0 {
					parameter.kind = .Choices
					parameter.choices_export = setting.choices_export
					recognized = true
				} else if module.parameter_setting_ranged(setting) {
					parameter.kind = .Range
					parameter.range_least = setting.least
					parameter.range_most = setting.most
					stops: [module.RANGE_STOP_CAPACITY]i64
					stop_count := module.range_stops(setting.least, setting.most, stops[:])
					for stop_index in 0 ..< min(stop_count, DISCOVERED_VALUE_CAPACITY) {
						parameter.values[stop_index] = stops[stop_index]
						parameter.value_label_lengths[stop_index] = u8(write_signed_i64(parameter.value_labels[stop_index][:], stops[stop_index]))
						parameter.value_count += 1
					}
					recognized = parameter.value_count > 0
				}
			}
		case .Text:
			if has_setting && module.parameter_setting_ranged(setting) {
				parameter.kind = .Text
				parameter.range_least = setting.least
				parameter.range_most = setting.most
				recognized = true
			}
		case .None, .Record, .Handle, .Table, .Bytes, .Enum_Set:
			// The settings show one control for one value: a flag set has
			// no control yet.
		}
		if recognized {
			format_parameter_caption(parameter)
			out.parameter_count += 1
		}
	}
	if out.parameter_count == 0 {
		out^ = {}
		return false
	}
	return true
}

// discovered_table_choices_decode decodes a Table export (choices_export or
// instances_export) into parameter.values and parameter.value_labels. Reads
// the first Integer field as identity and the first Text field as display
// label (falling back to decimal identity when no Text field exists).
discovered_table_choices_decode :: proc "contextless" (file: []u8, table_export: u32, row_bytes: []u8, row_count: int, parameter: ^Discovered_Parameter) -> int {
	if table_export == 0 || row_count <= 0 || len(row_bytes) == 0 {
		return 0
	}
	function, function_ok := module.function(file, table_export)
	if !function_ok || function.result != u8(module.Type.Table) {
		return 0
	}
	record, record_ok := module.record_type(file, function.result_detail)
	if !record_ok || record.size == 0 {
		return 0
	}
	identity_field: module.Field
	has_identity := false
	label_field: module.Field
	has_label := false
	for field_index in 0 ..< record.field_count {
		field, field_ok := module.field(file, record, field_index)
		if !field_ok {
			continue
		}
		if !has_identity && field.type == u8(module.Type.Integer) {
			identity_field = field
			has_identity = true
		} else if !has_label && field.type == u8(module.Type.Text) {
			label_field = field
			has_label = true
		}
	}
	if !has_identity {
		return 0
	}
	row_size := int(record.size)
	maximum_rows := min(row_count, len(row_bytes) / row_size)
	capacity_limit := parameter.kind == .Instances ? DISCOVERED_INSTANCE_CAPACITY : DISCOVERED_VALUE_CAPACITY
	count := 0
	for row_index in 0 ..< min(maximum_rows, capacity_limit) {
		row := row_bytes[row_index * row_size:][:row_size]
		identity := module.field_integer(row, identity_field)
		parameter.values[count] = identity
		if has_label {
			text := module.field_text(row, label_field)
			if len(text) > 0 && len(text) <= DISCOVERED_LABEL_BYTES && text_encoding.display_text_valid(transmute([]u8)text) {
				parameter.value_label_lengths[count] = u8(copy(parameter.value_labels[count][:], text))
				count += 1
				continue
			}
		}
		parameter.value_label_lengths[count] = u8(write_signed_i64(parameter.value_labels[count][:], identity))
		count += 1
	}
	parameter.value_count = count
	return count
}

// discovered_state_apply applies rows returned by a module's `settings_state`
// export (records with Integer fields `layer` and `value`, and optional
// `setting`) to discovered_module's parameters. Refuses unknown layer words
// cleanly.
discovered_state_apply :: proc "contextless" (discovered_module: ^Discovered_Module, row_bytes: []u8, row_count: int) -> bool {
	if discovered_module.settings_state_export == 0 || row_count <= 0 || len(row_bytes) == 0 {
		return false
	}
	function, function_ok := module.function(discovered_module.file, discovered_module.settings_state_export)
	if !function_ok || function.result != u8(module.Type.Table) {
		return false
	}
	record, record_ok := module.record_type(discovered_module.file, function.result_detail)
	if !record_ok || record.size == 0 {
		return false
	}
	layer_field, value_field: module.Field
	has_layer, has_value := false, false
	for field_index in 0 ..< record.field_count {
		field, field_ok := module.field(discovered_module.file, record, field_index)
		if !field_ok || field.type != u8(module.Type.Integer) {
			continue
		}
		field_name := module.string_at(discovered_module.file, field.name_offset, field.name_count)
		if field_name == "layer" {
			layer_field = field
			has_layer = true
		} else if field_name == "value" {
			value_field = field
			has_value = true
		}
	}
	if !has_layer || !has_value {
		return false
	}
	row_size := int(record.size)
	maximum_rows := min(row_count, len(row_bytes) / row_size)
	// Map each row in order to non-instance parameters of discovered_module.
	row_index := 0
	applied := false
	for parameter_position in 0 ..< discovered_module.parameter_count {
		if discovered_module.parameters[parameter_position].kind == .Instances {
			continue
		}
		if row_index >= maximum_rows {
			break
		}
		row := row_bytes[row_index * row_size:][:row_size]
		layer_raw := module.field_integer(row, layer_field)
		if layer_raw < 0 {
			return false
		}
		layer, layer_ok := enum_word.member_of_word(chosen_values.Layer, u64(layer_raw))
		if !layer_ok {
			return false
		}
		value := module.field_integer(row, value_field)
		discovered_module.parameters[parameter_position].layer = layer
		discovered_module.parameters[parameter_position].current_value = value
		discovered_module.parameters[parameter_position].current_known = true
		applied = true
		row_index += 1
	}
	if applied {
		discovered_module.state_loaded = true
	}
	return applied
}

// discovered_set_arguments_build encodes the isolated.Argument slice for
// calling discovered_module.set_export with one target parameter set to value
// (and the selected instance id when discovered_module has an instances
// parameter).
discovered_set_arguments_build :: proc "contextless" (discovered_module: ^Discovered_Module, target_parameter_index: int, value: i64, out: []isolated.Argument) -> (count: int, ok: bool) {
	function, function_ok := module.function(discovered_module.file, discovered_module.set_export)
	if !function_ok {
		return 0, false
	}
	parameter_count := int(function.parameter_count)
	if target_parameter_index < 0 || target_parameter_index >= parameter_count || parameter_count > len(out) {
		return 0, false
	}
	for parameter_position in 0 ..< parameter_count {
		if parameter_position == target_parameter_index {
			out[parameter_position] = {presence = .Given, integer = u64(value)}
		} else if discovered_module.has_instances && parameter_position == 0 {
			instances := &discovered_module.parameters[discovered_module.instance_parameter_index]
			if discovered_module.selected_instance_index < 0 || discovered_module.selected_instance_index >= instances.value_count {
				return 0, false
			}
			out[parameter_position] = {presence = .Given, integer = u64(instances.values[discovered_module.selected_instance_index])}
		} else {
			out[parameter_position] = {presence = .Absent, integer = 0}
		}
	}
	return parameter_count, true
}

// discovered_modules_scan populates set from the boot image, skipping the
// `settings` module itself (which owns the four primary cards).
discovered_modules_scan :: proc "contextless" (image: []u8, set: ^Discovered_Set) {
	set.module_count = 0
	if len(image) == 0 {
		return
	}
	for &entry in system.image_entries(image) {
		if set.module_count >= DISCOVERED_MODULE_CAPACITY {
			break
		}
		name := system.name_of(entry.name[:])
		if name == "settings" {
			continue
		}
		if entry.offset > u64(len(image)) || entry.size > u64(len(image)) - entry.offset {
			continue
		}
		file := image[entry.offset:][:entry.size]
		if module_settings_discover_file(name, file, &set.modules[set.module_count]) {
			set.module_count += 1
		}
	}
}

// ---- Background worker thread for external module setters & state reads ----

// Plan value: holds 16 queued interface setting clicks while cross-process
// connect and call_isolated run on the background worker thread, so rapid
// clicks never overwrite earlier clicks.
DISCOVERED_REQUEST_QUEUE_CAPACITY :: 16

Discovered_Request :: struct {
	module_index:    int,
	parameter_index: int, // Index in discovered_module.parameters (not set_export).
	value:           i64,
}

discovered_set: Discovered_Set
// Module-static interface snapshot refreshed only when discovered_dirty
// advances (avoids allocating and copying Discovered_Set on the interface
// stack each frame).
discovered_interface_snapshot: Discovered_Set
discovered_interface_seen: u32 = max(u32)
// Module-static worker scratch owned exclusively by the single worker thread
// (avoids copying Discovered_Module and table buffer onto the worker stack).
discovered_worker_module: Discovered_Module
discovered_worker_table_buffer: [DISCOVERED_TABLE_BUFFER_BYTES]u8

discovered_lock: system.Lock
discovered_dirty: u32
discovered_worker_wake: u32
discovered_requests: [DISCOVERED_REQUEST_QUEUE_CAPACITY]Discovered_Request
discovered_request_head: int
discovered_request_count: int
discovered_request_dropped: u64
discovered_root_ring: ring.Ring
discovered_has_root: bool
discovered_connections: [DISCOVERED_MODULE_CAPACITY]system.Call_Connection
discovered_connected: [DISCOVERED_MODULE_CAPACITY]bool
discovered_connect_tags: u32 = 1

// discovered_interface_sync refreshes the module-static interface snapshot
// only when discovered_dirty changed since the last frame.
discovered_interface_sync :: proc "contextless" () -> ^Discovered_Set {
	dirty := intrinsics.atomic_load_explicit(&discovered_dirty, .Acquire)
	if dirty != discovered_interface_seen {
		system.lock(&discovered_lock)
		discovered_interface_snapshot = discovered_set
		system.unlock(&discovered_lock)
		discovered_interface_seen = dirty
	}
	return &discovered_interface_snapshot
}

// discovered_queue_push appends a request to the bounded FIFO ring without
// waking the kernel (pure helper so host tests exercise the exact queue logic).
discovered_queue_push :: proc "contextless" (module_index, parameter_index: int, value: i64) -> bool {
	queued := false
	system.lock(&discovered_lock)
	if discovered_request_count < DISCOVERED_REQUEST_QUEUE_CAPACITY {
		tail := (discovered_request_head + discovered_request_count) % DISCOVERED_REQUEST_QUEUE_CAPACITY
		discovered_requests[tail] = {module_index = module_index, parameter_index = parameter_index, value = value}
		discovered_request_count += 1
		queued = true
	} else {
		discovered_request_dropped += 1
	}
	system.unlock(&discovered_lock)
	return queued
}

// discovered_enqueue pushes a setter call onto the bounded FIFO worker queue
// without ever blocking the main interface thread or overwriting queued clicks.
discovered_enqueue :: proc "contextless" (module_index, parameter_index: int, value: i64) -> bool {
	queued := discovered_queue_push(module_index, parameter_index, value)
	if queued {
		intrinsics.atomic_add(&discovered_worker_wake, 1)
		system.word_wake(&discovered_worker_wake)
	}
	return queued
}

// discovered_dequeue pops the oldest pending setter request in FIFO order.
discovered_dequeue :: proc "contextless" () -> (request: Discovered_Request, ok: bool) {
	system.lock(&discovered_lock)
	if discovered_request_count > 0 {
		request = discovered_requests[discovered_request_head]
		discovered_request_head = (discovered_request_head + 1) % DISCOVERED_REQUEST_QUEUE_CAPACITY
		discovered_request_count -= 1
		ok = true
	}
	system.unlock(&discovered_lock)
	return request, ok
}

// discovered_instance_index_clamp clamps discovered_module.selected_instance_index
// to the current count of decoded instances (0 when empty).
discovered_instance_index_clamp :: proc "contextless" (discovered_module: ^Discovered_Module) {
	if !discovered_module.has_instances || discovered_module.instance_parameter_index < 0 || discovered_module.instance_parameter_index >= discovered_module.parameter_count {
		discovered_module.selected_instance_index = 0
		return
	}
	count := discovered_module.parameters[discovered_module.instance_parameter_index].value_count
	if count <= 0 {
		discovered_module.selected_instance_index = 0
	} else {
		discovered_module.selected_instance_index = clamp(discovered_module.selected_instance_index, 0, count - 1)
	}
}

@(private = "file")
discovered_connect :: proc "contextless" (index: int, name: string) -> bool {
	if !discovered_has_root || index < 0 || index >= DISCOVERED_MODULE_CAPACITY {
		return false
	}
	if discovered_connected[index] {
		return true
	}
	discovered_connect_tags += 1
	connection, outcome := system.service_connection(&discovered_root_ring, discovered_connect_tags, name)
	if outcome != .Succeeded {
		return false
	}
	discovered_connections[index] = connection
	discovered_connected[index] = true
	return true
}

@(private = "file")
discovered_refresh_module :: proc "contextless" (index: int) {
	if !discovered_connected[index] {
		return
	}
	system.lock(&discovered_lock)
	discovered_worker_module = discovered_set.modules[index]
	system.unlock(&discovered_lock)
	discovered_module := &discovered_worker_module

	// Fetch choices/instances tables first if declared.
	for parameter_position in 0 ..< discovered_module.parameter_count {
		table_export := discovered_module.parameters[parameter_position].kind == .Instances ? discovered_module.parameters[parameter_position].instances_export : discovered_module.parameters[parameter_position].choices_export
		if table_export == 0 {
			continue
		}
		error_record: errors.Error_Record
		row_count, outcome := system.call_isolated(&discovered_connections[index], discovered_module.file, table_export, nil, &error_record, rows = discovered_worker_table_buffer[:], deadline = system.time() + system.ANSWER_BOUND_MILLISECONDS)
		if outcome == .Succeeded && row_count > 0 {
			system.lock(&discovered_lock)
			_ = discovered_table_choices_decode(discovered_module.file, table_export, discovered_worker_table_buffer[:], int(row_count), &discovered_set.modules[index].parameters[parameter_position])
			if discovered_set.modules[index].parameters[parameter_position].kind == .Instances {
				discovered_instance_index_clamp(&discovered_set.modules[index])
			}
			system.unlock(&discovered_lock)
		}
	}
	if discovered_module.settings_state_export != 0 {
		error_record: errors.Error_Record
		row_count, outcome := system.call_isolated(&discovered_connections[index], discovered_module.file, discovered_module.settings_state_export, nil, &error_record, rows = discovered_worker_table_buffer[:], deadline = system.time() + system.ANSWER_BOUND_MILLISECONDS)
		if outcome == .Succeeded && row_count > 0 {
			system.lock(&discovered_lock)
			_ = discovered_state_apply(&discovered_set.modules[index], discovered_worker_table_buffer[:], int(row_count))
			system.unlock(&discovered_lock)
		}
	}
	intrinsics.atomic_add(&discovered_dirty, 1)
	system.word_wake(&discovered_dirty)
}

@(private = "file")
discovered_worker_entry :: proc "c" (_: rawptr) -> ! {
	// Connect on startup only to the compositor (already running whenever the
	// settings window is open), never starting on-demand services like monitor
	// until the principal clicks a setting on their card.
	for index in 0 ..< discovered_set.module_count {
		if discovered_module_name(&discovered_set.modules[index]) == "compositor" {
			if discovered_connect(index, "compositor") {
				discovered_refresh_module(index)
			}
		}
	}
	seen := intrinsics.atomic_load_explicit(&discovered_worker_wake, .Acquire)
	for {
		if request, has_request := discovered_dequeue(); has_request {
			if request.module_index >= 0 && request.module_index < discovered_set.module_count {
				system.lock(&discovered_lock)
				discovered_worker_module = discovered_set.modules[request.module_index]
				system.unlock(&discovered_lock)
				discovered_module := &discovered_worker_module
				name := discovered_module_name(discovered_module)
				was_connected := discovered_connected[request.module_index]
				if discovered_connect(request.module_index, name) {
					// On first connect (or before state/instances are loaded),
					// refresh the module first so instances/choices are populated
					// before encoding setter arguments.
					if !was_connected || !discovered_module.state_loaded {
						discovered_refresh_module(request.module_index)
						system.lock(&discovered_lock)
						discovered_worker_module = discovered_set.modules[request.module_index]
						system.unlock(&discovered_lock)
					}
					if request.parameter_index >= 0 && request.parameter_index < discovered_module.parameter_count {
						arguments: [module.PARAMETER_CAPACITY]isolated.Argument
						if argument_count, ok := discovered_set_arguments_build(discovered_module, discovered_module.parameters[request.parameter_index].parameter_index, request.value, arguments[:]); ok {
							error_record: errors.Error_Record
							_, outcome := system.call_isolated(&discovered_connections[request.module_index], discovered_module.file, discovered_module.set_export, arguments[:argument_count], &error_record, deadline = system.time() + system.ANSWER_BOUND_MILLISECONDS)
							if outcome == .Succeeded {
								discovered_refresh_module(request.module_index)
							}
						}
					}
				}
			}
			continue
		}
		if next := intrinsics.atomic_load_explicit(&discovered_worker_wake, .Acquire); next != seen {
			seen = next
			continue
		}
		wait := system.wait_begin()
		system.wait_word(&wait, &discovered_worker_wake, seen)
		system.wait_end(&wait, system.WAIT_FOREVER)
		seen = intrinsics.atomic_load_explicit(&discovered_worker_wake, .Acquire)
	}
}

// discovered_start discovers module settings from the boot image and launches
// the background worker thread when the window opens.
discovered_start :: proc "contextless" (ctx: ^system.Context) {
	if ctx.handles[system.GRANT_IMAGE] != 0 && ctx.values[system.GRANT_VALUE_IMAGE_SIZE] > 0 {
		if address, status := system.memory_map(ctx.handles[system.GRANT_IMAGE], {}); status == .Succeeded {
			image := ([^]u8)(address)[:ctx.values[system.GRANT_VALUE_IMAGE_SIZE]]
			discovered_modules_scan(image, &discovered_set)
		}
	}
	if ctx.handles[system.GRANT_ROOT] != 0 {
		if opened, status := system.ring_open(ctx.handles[system.GRANT_ROOT], receive_handles = true); status == .Succeeded {
			discovered_root_ring = opened
			discovered_has_root = true
		}
	}
	if discovered_set.module_count > 0 && discovered_has_root {
		_, _ = system.thread_start(discovered_worker_entry, nil, stack_pages = SETTINGS_WORKER_STACK_PAGES)
	}
}

// discovered_module_matches_query reports whether a discovered module or any
// of its parameter titles or names match the live search query.
discovered_module_matches_query :: proc "contextless" (discovered_module: ^Discovered_Module, query: string) -> bool {
	if query == "" {
		return true
	}
	if interface.find_without_case(discovered_module_title(discovered_module), query) >= 0 {
		return true
	}
	for parameter_position in 0 ..< discovered_module.parameter_count {
		parameter := &discovered_module.parameters[parameter_position]
		if interface.find_without_case(discovered_parameter_title(parameter), query) >= 0 || interface.find_without_case(discovered_parameter_name(parameter), query) >= 0 {
			return true
		}
	}
	return false
}

// discovered_section_add adds one discovered module card to the layout tree.
discovered_section_add :: proc "contextless" (builder: ^Layout_Builder, boxes: ^Discovered_Card_Boxes, table: ^interface.Draw_Table, discovered_module: ^Discovered_Module, room: int, tokens: layout.Element_Tokens) {
	gap := int(tokens.gap)
	boxes.card = builder_open(builder, {size = {.X = layout.fill(), .Y = layout.children_sum()}, child_axis = .Y, padding = {.X = tokens.margin, .Y = 0}, gap = SETTING_GAP})
	builder_add(builder, line_box(int(tokens.title) - SETTING_GAP))
	for parameter_position in 0 ..< discovered_module.parameter_count {
		parameter := &discovered_module.parameters[parameter_position]
		parameter_boxes := &boxes.parameters[parameter_position]
		builder_open(builder, {size = {.X = layout.fill(), .Y = layout.children_sum()}, child_axis = .Y, gap = SETTING_PART_GAP})
		parameter_boxes.title, parameter_boxes.explanation = setting_header_add(builder, table, discovered_parameter_caption(parameter), room)
		if parameter.value_count > 0 {
			flow := flow_begin(builder, room, gap)
			for value_index in 0 ..< parameter.value_count {
				label := discovered_value_label(parameter, value_index)
				parameter_boxes.values[value_index] = flow_add(&flow, button_width(table, label))
			}
			flow_end(&flow)
		}
		builder_close(builder)
	}
	builder_add(builder, line_box(0))
	builder_close(builder)
}

// discovered_card_draw paints one discovered module card and dispatches button
// clicks to the background worker thread.
discovered_card_draw :: proc "contextless" (frame: ^interface.Frame, module_index: int, discovered_module: ^Discovered_Module, boxes: ^Discovered_Card_Boxes, tokens: layout.Element_Tokens, focus_area: ^interface.Area) {
	tree := &layout_tree
	interface.card(frame, area_of(tree, boxes.card), discovered_module_title(discovered_module), "", graphics.colors.kernel)
	for parameter_position in 0 ..< discovered_module.parameter_count {
		parameter := &discovered_module.parameters[parameter_position]
		parameter_boxes := &boxes.parameters[parameter_position]
		setting_header_draw(frame, area_of(tree, parameter_boxes.title), area_of(tree, parameter_boxes.explanation), discovered_parameter_title(parameter), discovered_parameter_caption(parameter), tokens, parameter.layer == .Locked)
		for value_index in 0 ..< parameter.value_count {
			if parameter_boxes.values[value_index] == layout.NO_BOX {
				continue
			}
			area := area_of(tree, parameter_boxes.values[value_index])
			label := discovered_value_label(parameter, value_index)
			in_use := false
			if parameter.kind == .Instances {
				in_use = value_index == discovered_module.selected_instance_index
			} else if parameter.current_known {
				in_use = parameter.values[value_index] == parameter.current_value
			}
			identity_builder: interface.Text_Builder
			interface.text_put(&identity_builder, discovered_module_name(discovered_module))
			interface.text_put(&identity_builder, ".")
			interface.text_put(&identity_builder, discovered_parameter_name(parameter))
			interface.text_put(&identity_builder, ":")
			interface.text_put(&identity_builder, label)
			element := interface.identity(interface.text_of(&identity_builder))
			result := interface.button(frame, area, element, label, in_use)
			if result.focused {
				focus_area^ = area
			}
			if result.activated && !in_use && parameter.layer != .Locked {
				if parameter.kind == .Instances {
					system.lock(&discovered_lock)
					discovered_set.modules[module_index].selected_instance_index = value_index
					system.unlock(&discovered_lock)
					intrinsics.atomic_add(&discovered_dirty, 1)
				} else {
					_ = discovered_enqueue(module_index, parameter_position, parameter.values[value_index])
				}
			}
		}
	}
}
