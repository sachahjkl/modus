// The client of the picker ring (src/md/features/powerbox.md, "The picker
// ring"): the store picker of the trusted display reads the stores of the
// principal from the powerbox by pages, and the powerbox checks the pick
// against its copy of the list. The compositor holds no list of stores and
// no connection to the storage service.
package compositor

import "base:intrinsics"
import "internal:compositor/bar"
import "modus:contract/enum_word"
import "modus:contract/powerbox"
import "modus:contract/ring"
import "modus:system"

picker_ring: ring.Ring
picker_region: []u8
picker_next_tag: u32

Picker_Client :: struct {
	stage:         bar.Picker_Stage,
	tag:           u32, // Of the command that waits.
	deadline:      u64, // Hang bound of the command that waits.
	serial:        u64, // The dialog of the powerbox.
	page:          powerbox.Picker_Page, // The copy of the page that shows, checked at its border.
	chosen:        [powerbox.MAX_NAME_BYTES]u8,
	chosen_length: int,
}

picker: Picker_Client

// The tags of the Opens that the principal left before their answers:
// each answer, when it comes, names a dialog of the powerbox that this
// process closes at once, so no dialog of the powerbox outlives its
// picker (bar.Abandoned_Tags).
picker_abandoned_tags: bar.Abandoned_Tags

// powerbox_picker_open_ring opens the end of the picker ring of this
// process. With none, a store picker shows no list.
powerbox_picker_open_ring :: proc "contextless" (ctx: ^system.Context) {
	ring_handle, region_handle := ctx.handles[powerbox.DISPLAY_PICKER_RING_SLOT], ctx.handles[powerbox.DISPLAY_PICKER_REGION_SLOT]
	if ring_handle == 0 || region_handle == 0 {
		return
	}
	pages, size_status := system.memory_size(region_handle)
	address, map_status := system.memory_map(region_handle, {.Write})
	if size_status != .Succeeded || map_status != .Succeeded || pages < powerbox.PICKER_REGION_PAGES {
		return
	}
	opened, ring_status := system.ring_open(ring_handle)
	if ring_status != .Succeeded {
		return
	}
	picker_ring = opened
	picker_region = ([^]u8)(address)[:pages * system.PAGE_SIZE]
}

@(private = "file")
picker_send :: proc "contextless" (command: powerbox.Picker_Ring_Command, values: [7]u64) -> bool {
	if picker_ring.head == nil {
		return false
	}
	picker_next_tag = picker_next_tag == max(u32) ? 1 : picker_next_tag + 1
	if !system.send(&picker_ring.commands, ring.Record{kind = u32(command), tag = picker_next_tag, values = values}) {
		return false
	}
	picker.tag = picker_next_tag
	return true
}

// powerbox_picker_open asks the powerbox for the stores of principal.
powerbox_picker_open :: proc "contextless" (principal: u64) {
	picker = {}
	// With every place of the set taken, an Open that the principal left
	// could not be kept: its dialog of the powerbox would stay open.
	if !bar.abandoned_tags_full(&picker_abandoned_tags) && picker_send(.Open, {0 = principal}) {
		picker.stage = .Opening
		picker.deadline = bar.picker_deadline_of(system.time(), system.ANSWER_BOUND_MILLISECONDS)
	} else {
		picker.stage = .No_List
		system.log_fact(.Warning, Store_Picker_No_List{})
	}
}

// powerbox_picker_total gives the count of the whole list.
powerbox_picker_total :: proc "contextless" () -> int {
	return picker.stage == .Ready || picker.stage == .Paging || picker.stage == .Picking ? int(picker.page.total) : 0
}

// powerbox_picker_name gives the name at a place of the whole list, when
// the page that shows holds it.
powerbox_picker_name :: proc "contextless" (list_index: int) -> (name: string, found: bool) {
	for &candidate in picker.page.candidates[:min(picker.page.candidate_count, powerbox.PICKER_PAGE_CANDIDATES)] {
		if int(candidate.list_index) == list_index {
			return string(candidate.name_bytes[:candidate.name_length]), true
		}
	}
	return "", false
}

// powerbox_picker_show asks for the page that starts at first when the
// page that shows does not hold the rows from first to first + rows.
powerbox_picker_show :: proc "contextless" (first, rows: int) {
	if picker.stage != .Ready {
		return
	}
	_, first_found := powerbox_picker_name(first)
	_, last_found := powerbox_picker_name(min(first + rows, int(picker.page.total)) - 1)
	if first_found && last_found {
		return
	}
	request := powerbox.Picker_Page_Request{dialog_serial = picker.serial, first = u32(first)}
	intrinsics.mem_copy_non_overlapping(&picker_region[powerbox.PICKER_REGION_REQUEST_OFFSET], &request, size_of(powerbox.Picker_Page_Request))
	if picker_send(.Page, {0 = picker.serial}) {
		picker.stage = .Paging
		picker.deadline = bar.picker_deadline_of(system.time(), system.ANSWER_BOUND_MILLISECONDS)
	}
}

// powerbox_picker_pick sends the pick of the row at list_index, which the
// page shows. false: nothing to pick.
powerbox_picker_pick :: proc "contextless" (list_index: int) -> bool {
	if picker.stage != .Ready {
		return false
	}
	for &candidate in picker.page.candidates[:min(picker.page.candidate_count, powerbox.PICKER_PAGE_CANDIDATES)] {
		if int(candidate.list_index) != list_index {
			continue
		}
		hash := transmute([4]u64)candidate.name_hash
		if !picker_send(.Pick, {picker.serial, u64(list_index), picker.page.change_count, hash[0], hash[1], hash[2], hash[3]}) {
			return false
		}
		picker.chosen_length = copy(picker.chosen[:], candidate.name_bytes[:candidate.name_length])
		picker.stage = .Picking
		picker.deadline = bar.picker_deadline_of(system.time(), system.ANSWER_BOUND_MILLISECONDS)
		return true
	}
	return false
}

// powerbox_picker_close ends the dialog of the powerbox with no pick.
powerbox_picker_close :: proc "contextless" () {
	if picker.stage == .Opening {
		// The open refused a new Open while the set was full: a place is free.
		bar.abandoned_tags_add(&picker_abandoned_tags, picker.tag)
	} else if picker.serial != 0 {
		picker_send(.Close, {0 = picker.serial})
	}
	picker = {}
}

// powerbox_picker_step reads the answers of the powerbox and enforces the
// hang bound on any waiting Open, Page, or Pick request. A page is copied once
// out of the region and checked before it shows. An answer with the tag of no
// command that waits is dropped.
powerbox_picker_step :: proc "contextless" (now: u64) {
	if picker_ring.head != nil {
		for _ in 0 ..< system.records_of_turn(&picker_ring.completions) {
			record := system.receive(&picker_ring.completions) or_break
			if bar.abandoned_tags_take(&picker_abandoned_tags, record.tag) {
				// values[1] is the serial of the dialog of an Open that was
				// answered; an Open with no list made no dialog.
				if record.kind == u32(powerbox.Picker_Ring_Status.Ok) && record.values[1] != 0 {
					// The answer of that Close names no command that waits:
					// the picker of now keeps its own tag.
					saved := picker
					picker_send(.Close, {0 = record.values[1]})
					picker = saved
				}
				continue
			}
			if record.tag != picker.tag || !bar.picker_stage_waits(picker.stage) {
				continue
			}
			status, known := enum_member_of_picker_status(record.kind)
			ok := known && status == .Ok
			switch picker.stage {
			case .None, .Ready, .No_List:
			case .Opening, .Paging:
				if !ok {
					system.log_fact(.Warning, Store_Picker_No_List{})
					picker.stage = .No_List
					break
				}
				page: powerbox.Picker_Page
				intrinsics.mem_copy_non_overlapping(&page, &picker_region[powerbox.PICKER_REGION_PAGE_OFFSET], size_of(powerbox.Picker_Page))
				refusal, _ := powerbox.picker_page_validate(&page)
				if refusal != .None || page.dialog_serial != record.values[1] || (picker.stage == .Paging && page.dialog_serial != picker.serial) {
					picker.stage = .No_List
					break
				}
				if picker.stage == .Opening {
					system.log_fact(.Info, Store_Picker_Listed{stores = u64(page.total)})
				}
				picker.page = page
				picker.serial = page.dialog_serial
				picker.stage = .Ready
			case .Picking:
				powerbox_prompt_picked(ok, string(picker.chosen[:picker.chosen_length]))
				picker = {}
			}
			damage_whole_screen()
		}
	}
	switch bar.picker_timeout_action(picker.stage, now, picker.deadline) {
	case .None:
	case .Abandon_Open:
		bar.abandoned_tags_add(&picker_abandoned_tags, picker.tag)
		picker.stage = .No_List
		system.log_fact(.Warning, Store_Picker_No_List{})
		damage_whole_screen()
	case .Cancel_Page:
		if picker.serial != 0 {
			_ = picker_send(.Close, {0 = picker.serial})
			picker.serial = 0
		}
		picker.stage = .No_List
		system.log_fact(.Warning, Store_Picker_No_List{})
		damage_whole_screen()
	case .Refuse_Pick:
		if picker.serial != 0 {
			_ = picker_send(.Close, {0 = picker.serial})
		}
		powerbox_prompt_picked(false, "")
		picker = {}
		damage_whole_screen()
	}
}

@(private = "file")
enum_member_of_picker_status :: proc "contextless" (word: u32) -> (status: powerbox.Picker_Ring_Status, ok: bool) {
	return enum_word.member_of_word(powerbox.Picker_Ring_Status, u64(word))
}

// powerbox_picker_wait adds the answers of the powerbox to the wait and bounds
// the loop deadline while an Open, Page, or Pick request is in flight.
powerbox_picker_wait :: proc "contextless" (wait: ^system.Wait, deadline: u64) -> u64 {
	if picker_ring.head != nil {
		system.wait_records(wait, &picker_ring.completions)
	}
	return bar.picker_wait_deadline(picker.stage, picker.deadline, deadline)
}

