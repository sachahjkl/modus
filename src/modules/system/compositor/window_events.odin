package compositor

import "internal:compositor/bar"
import "modus:display"
import "modus:key_path"
import "modus:contract/ring"
import "modus:system"

// The events of a window whose ring is full
// (docs/ARCHITECTURE.md, "The path of a key").
//
// The compositor cannot wait for a window: one process that does not read
// would stop the desktop. So it keeps, for each window, the records that
// the ring of the window refused (`key_path.Window_Queue`), and it sends
// them in order, before any newer record, when the ring has room. The keys
// stay with the window that had the focus when they arrived: a change of
// the focus moves no record. The moves of the pointer that wait become one
// move. When the queue of a window is full too, the record is refused: it
// is counted, and the log has one line when the loss begins and one line
// with the counts when it ends.

// The queue of each client, at the index of the client in `clients`.
window_queues: [CLIENT_CAPACITY]key_path.Window_Queue
// The memory of the records of each queue: 0 until the ring of a window of
// this place is full a first time. The place keeps it for its next windows.
window_queue_memory: [CLIENT_CAPACITY]system.Handle
window_queue_records: [CLIENT_CAPACITY][^]ring.Record
window_queue_memory_refused: [CLIENT_CAPACITY]bool // The system gave no memory: the log has it one time.
// The records that the queues of all the windows refused since the start,
// the windows that closed included.
key_records_refused: u64
pointer_records_refused: u64
other_records_refused: u64

WINDOW_QUEUE_PAGES :: key_path.WINDOW_QUEUE_CAPACITY * size_of(ring.Record) / system.PAGE_SIZE

@(private = "file")
client_index :: proc "contextless" (client: ^Client) -> int {
	return int((uintptr(client) - uintptr(&clients[0])) / size_of(Client))
}

// window_queue_memory_open gives its memory to the queue of a client, at
// the first time that the ring of a window of this place is full.
@(private = "file")
window_queue_memory_open :: proc "contextless" (index: int) {
	queue := &window_queues[index]
	if len(queue.records) > 0 || window_queue_memory_refused[index] {
		return
	}
	if window_queue_records[index] == nil {
		memory, status := system.memory_create(WINDOW_QUEUE_PAGES)
		address: rawptr
		if status == .Succeeded {
			address, status = system.memory_map(memory)
			if status != .Succeeded {
				system.close(memory)
			}
		}
		if status != .Succeeded {
			window_queue_memory_refused[index] = true
			system.log_fact(.Info, No_Memory_For_Waiting_Records{window = window_field(clients[index].title[:])})
			return
		}
		window_queue_memory[index] = memory
		window_queue_records[index] = ([^]ring.Record)(address)
	}
	queue.records = window_queue_records[index][:key_path.WINDOW_QUEUE_CAPACITY]
}

// window_event_send gives an event to a window. The records that wait for
// the window go first; when its ring is full, the event waits in the queue
// of the window, and a move of the pointer replaces the move that waits.
// The record is made here from the kind, so its word and the class of the
// queue come from one member.
window_event_send :: proc "contextless" (client: ^Client, kind: display.Event_Kind, values: [7]u64) {
	// A closed window gets no key and no pointer: a change after the press
	// would delay the answer of the close, and the principal does not
	// expect to keep it (src/md/features/window_close.md).
	if client.close.asked_at != 0 {
		switch kind {
		case .Key, .Pointer, .Pointer_Delta:
			return
		case .None, .Presentation, .Go_To, .Resized, .Copy_Asked, .Pasted, .Capture_Size, .Capture_Frame, .Capture_Disconnect, .Capture_Opened, .Surface_Answer, .Work_Area, .Pointer_Lock_Changed, .Close_Asked:
		}
	}
	record := ring.Record{kind = u32(kind), values = values}
	index := client_index(client)
	queue := &window_queues[index]
	target := &client.ring.completions
	// An answer of a surface request never goes lost: the window waits for
	// it, and draws nothing while it waits for a release. It goes to the
	// ring, or else to the one slot of the window, which window_events_pass
	// empties first. It can pass older events of the queue: the serial of
	// the answer, not its place, tells the window which request it ends.
	if kind == .Surface_Answer {
		if !client.answer_due.due && ring.push(target, record) {
			queue.delivered += 1
			system.wake_reader(target)
		} else if !bar.answer_slot_keep(&client.answer_due, record) {
			other_records_refused += 1
		}
		return
	}
	// The close of the window is never lost either: a process that never
	// sees it is stopped at the bound with its change unkept. It goes to the
	// ring, or else to its own flag, which window_events_pass sends first.
	// The compositor sends it once for each window (bar.close_press).
	if kind == .Close_Asked {
		if !client.close_event_due && ring.push(target, record) {
			queue.delivered += 1
			system.wake_reader(target)
		} else {
			client.close_event_due = true
		}
		return
	}
	if ring.count(target) == ring.capacity(target) {
		window_queue_memory_open(index)
	}
	class: key_path.Record_Class
	switch kind {
	case .Pointer, .Pointer_Delta:
		class = .Pointer
	case .Key:
		class = .Key
	case .None, .Presentation, .Go_To, .Resized, .Copy_Asked, .Pasted, .Capture_Size, .Capture_Frame, .Capture_Disconnect, .Capture_Opened, .Surface_Answer, .Work_Area, .Pointer_Lock_Changed, .Close_Asked:
		// The other events wait in order behind the keys; None is never
		// sent, and the reader refuses it.
		class = .Other
	}
	refused_before := queue.refused[class]
	result: key_path.Put_Result
	switch kind {
	case .Pointer:
		result = key_path.window_queue_put_pointer(queue, target, record, record.values[2], i64(record.values[3]))
	case .Pointer_Delta:
		result = key_path.window_queue_put_pointer_delta(queue, target, record, record.values[2], i64(record.values[3]))
	case .None, .Key, .Presentation, .Go_To, .Resized, .Copy_Asked, .Pasted, .Capture_Size, .Capture_Frame, .Capture_Disconnect, .Capture_Opened, .Surface_Answer, .Work_Area, .Pointer_Lock_Changed, .Close_Asked:
		result = key_path.window_queue_put(queue, target, record, class)
	}
	if result.wrote {
		system.wake_reader(target)
	}
	if result.loss_began {
		system.log_fact(.Info, Window_Events_Lost{window = window_field(client.title[:]), waiting = u64(queue.count)})
	}
	if queue.refused[class] != refused_before {
		switch class {
		case .Key:
			key_records_refused += 1
		case .Pointer:
			pointer_records_refused += 1
		case .Other:
			other_records_refused += 1
		}
	}
}

// The record of the event Close_Asked, which has no value.
@(private = "file")
close_asked_record := ring.Record{kind = u32(display.Event_Kind.Close_Asked)}

// window_events_pass sends the records that wait to each window whose ring
// has room again, and writes the end of a loss period in the log. The loop
// of the compositor calls it one time in each turn: it reads one count for
// each client, and it writes only for a window that had a full ring.
window_events_pass :: proc "contextless" () {
	// The answers due go first, before the records of the queues, then the
	// close of a window.
	for &client in clients {
		if client.close_event_due && client.ring.head != nil && ring.push(&client.ring.completions, close_asked_record) {
			client.close_event_due = false
			system.wake_reader(&client.ring.completions)
		}
		if !client.answer_due.due || client.ring.head == nil {
			continue
		}
		target := &client.ring.completions
		if record, send := bar.answer_slot_send(&client.answer_due, ring.count(target) < ring.capacity(target)); send {
			if ring.push(target, record) {
				system.wake_reader(target)
			} else {
				_ = bar.answer_slot_keep(&client.answer_due, record)
			}
		}
	}
	for &queue, index in window_queues {
		if !key_path.window_queue_waits(&queue) && !queue.loss.open {
			continue
		}
		client := &clients[index]
		if client.ring.head == nil || client.answer_due.due || client.close_event_due {
			continue
		}
		if key_path.window_queue_send_waiting(&queue, &client.ring.completions) {
			system.wake_reader(&client.ring.completions)
		}
		if lost, ended := key_path.window_queue_loss_ended(&queue); ended {
			system.log_fact(.Info, Window_Events_Read_Again{window = window_field(client.title[:]), key_records = lost[.Key], pointer_records = lost[.Pointer], other_records = lost[.Other]})
		}
	}
}

// window_events_wait adds to the wait of the loop the ring of each window
// that has records waiting: the compositor wakes when the window read half
// of its ring, or before the window waits itself.
//
// It waits only on a ring that is exactly full. A process writes the read
// counter of its ring: with a false count, the wait would end at once in
// each turn. A window that gives a false count gets its records in a later
// turn of the loop, and nothing more.
window_events_wait :: proc "contextless" (wait: ^system.Wait) {
	// Plan value: bounded drain passes per client before yielding to the next
	// main-loop turn so one window popping concurrently cannot starve other
	// clients or delay input handling.
	TRIES :: 4
	for &queue, index in window_queues {
		client := &clients[index]
		if client.ring.head == nil {
			continue
		}
		target := &client.ring.completions
		// An answer due goes before any queued event of the window and wakes
		// the loop when the window reads its ring. The room of a ring is added
		// once: the kernel refuses a word twice, and the words of the wait
		// count 2 for the room of each client.
		wrote_any := false
		// The close of the window, before any queued event: a full ring
		// wakes the loop when the window reads it.
		if client.close_event_due {
			close_record := close_asked_record
			close_action, close_wrote := key_path.window_record_wait_prepare(&client.close_event_due, &close_record, target, TRIES)
			if close_wrote {
				queue.delivered += 1
				system.wake_reader(target)
			}
			if client.close_event_due {
				switch close_action {
				case .None:
				case .Wait_Room:
					system.wait_room(wait, target)
				case .Continue_Now:
					wait.full = true
				}
				continue
			}
		}
		if client.answer_due.due {
			answer_action, answer_wrote := key_path.window_record_wait_prepare(&client.answer_due.due, &client.answer_due.record, target, TRIES)
			if answer_wrote {
				queue.delivered += 1
				wrote_any = true
			}
			if client.answer_due.due {
				// Never push regular queued events ahead of a still-due answer.
				switch answer_action {
				case .None:
				case .Wait_Room:
					system.wait_room(wait, target)
				case .Continue_Now:
					wait.full = true
				}
				continue
			}
		}
		action, wrote := key_path.window_queue_wait_prepare(&queue, target, TRIES)
		if wrote_any || wrote {
			system.wake_reader(target)
		}
		if lost, ended := key_path.window_queue_loss_ended(&queue); ended {
			system.log_fact(.Info, Window_Events_Read_Again{window = window_field(client.title[:]), key_records = lost[.Key], pointer_records = lost[.Pointer], other_records = lost[.Other]})
		}
		switch action {
		case .None:
		case .Wait_Room:
			system.wait_room(wait, target)
		case .Continue_Now:
			wait.full = true
		}
	}
}

// window_queue_close ends the queue of a client that leaves: the records
// that wait have no reader any more. A loss period that is open ends in
// the log. The memory of the queue stays with the place of the client.
window_queue_close :: proc "contextless" (index: int) {
	queue := &window_queues[index]
	if queue.loss.open {
		lost := key_path.window_queue_loss_close(queue)
		system.log_fact(.Info, Window_Closed_With_Lost_Events{window = window_field(clients[index].title[:]), key_records = lost[.Key], pointer_records = lost[.Pointer], other_records = lost[.Other]})
	}
	queue^ = {}
}

// keys_waiting_of_all_windows gives the key records that wait in the
// queues of all the windows.
keys_waiting_of_all_windows :: proc "contextless" () -> (count: int) {
	for &queue in window_queues {
		count += queue.waiting_keys
	}
	return count
}
