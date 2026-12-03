package kernel

import "base:intrinsics"
import "modulus:delivery_count"
import "modulus:time_base"
import "modus:contract/cut_mark"
import "modus:contract/enum_word"
import op "modus:contract/operation"
import "modus:contract/value_kinds"

// The log of the kernel: its records, the serial writer that writes their
// lines on the serial port, and the stop of the machine. The serial port is
// the only device that the kernel has code for, apart from the processor and
// its interrupt controller.

SERIAL_PORT :: 0x3F8
DEBUG_EXIT_PORT :: 0xF4 // The isa-debug-exit device of QEMU: a write ends the machine.

serial_start :: proc "contextless" () {
	port_write_8(SERIAL_PORT + 1, 0x00) // no interrupts
	port_write_8(SERIAL_PORT + 3, 0x80) // set the divisor
	port_write_8(SERIAL_PORT + 0, 0x01) // 115200 baud
	port_write_8(SERIAL_PORT + 1, 0x00)
	port_write_8(SERIAL_PORT + 3, 0x03) // 8 bits, no parity, one stop bit
	port_write_8(SERIAL_PORT + 2, 0xC7) // queues on
}

// How long a writer waits for the transmit register. A byte takes 87 us at
// 115200 baud, and a full queue of the device SERIAL_QUEUE_BYTES of them: a
// device that takes no byte in a hundred times that does not drain.
SERIAL_TRANSMIT_BOUND_MICROSECONDS :: 10_000
// The serial port took no byte in its bound: each writer drops its bytes
// with no wait until a read of the line status finds the register empty.
// Without it each byte of a silent port would wait the whole bound, and a
// start that drains each line at once would take minutes.
serial_port_silent: bool
// The bytes that the serial port did not take. Only the copy of the serial
// port is lost: the log keeps each record. A writer can hold any lock, so
// the tick writes the count (delivery_faults_log).
serial_bytes_dropped: u64

// serial_transmit_ready says if the transmit register takes a byte now. It
// waits at most SERIAL_TRANSMIT_BOUND_MICROSECONDS, and not at all while
// the port is silent. Before the calibration the frequency is 0, and the
// bound takes the highest frequency that the kernel accepts: it is then
// longer, never shorter.
serial_transmit_ready :: proc "contextless" () -> bool {
	if port_read_8(SERIAL_LINE_STATUS) & SERIAL_TRANSMIT_EMPTY != 0 {
		if intrinsics.atomic_load(&serial_port_silent) {
			intrinsics.atomic_store(&serial_port_silent, false)
		}
		return true
	}
	if intrinsics.atomic_load(&serial_port_silent) {
		return false
	}
	end := time_base.deadline(cycles_now(), SERIAL_TRANSMIT_BOUND_MICROSECONDS, cycle_frequency)
	for port_read_8(SERIAL_LINE_STATUS) & SERIAL_TRANSMIT_EMPTY == 0 {
		if cycles_now() >= end {
			intrinsics.atomic_store(&serial_port_silent, true)
			return false
		}
		intrinsics.cpu_relax()
	}
	return true
}

log_bytes :: proc "contextless" (bytes: []u8) {
	for b in bytes {
		if !serial_transmit_ready() {
			intrinsics.atomic_add(&serial_bytes_dropped, 1)
			continue
		}
		port_write_8(SERIAL_PORT, b)
	}
}

// The log (operation.Log_Record). Each record goes to two places: the
// serial port, as one line of text, and the memory object of the log,
// that processes with the grant read. The record also keeps the kind of each
// typed part of its text (modus:contract/value_kinds); the serial port has the
// text only.
Hex :: distinct u64
Size :: value_kinds.Size
Duration :: value_kinds.Duration
Hash :: value_kinds.Hash
Module_Name :: value_kinds.Module_Name

// A part of a line of the log. A string is plain text; each other part is a
// value with a kind: an integer and a Hex are numbers, a Size a size, a
// Duration a time, a Hash a version, a Module_Name a module.
Log_Part :: union {
	string,
	u64,
	Hex,
	Size,
	Duration,
	Hash,
	Module_Name,
}

log_head: ^op.Log_Head // nil before log_start.
log_records: [^]op.Log_Record
// A record keeps the slot of its process and the number of its thread in
// its process in one byte each, so that it has room for the process serial
// and the own number in its 256 bytes. The slot of the thread in the table
// of the kernel does not fit a byte.
#assert(PROCESS_CAPACITY_MOST <= 1 << 16)
#assert(op.THREAD_CAPACITY <= 1 << 8)
log_serial_only: bool // The kernel reports its own fault: it takes no lock, and writes the serial port only.
// The log lock protects the records of the log and their counter.
log_lock: Lock

// The serial port has one writer at a time: the drain at the tick of any
// processor or in a long wait for a lock, the flush before the machine
// stops, or the report of a fault of the kernel.
serial_writer: u32
serial_next: u64 // The number of the next record of the whole log for the serial port.
serial_line_open: bool // The last line in serial_line continues in the next record.
serial_copy: op.Log_Record // The copy of a record that the drain checks before it writes it.
serial_line: [op.LOG_SERIAL_LINE_BYTES_MOST]u8
serial_line_count: int
serial_line_written: int
serial_tick_drains: bool

SERIAL_MICROSECONDS_OF_A_TICK :: 100
SERIAL_QUEUE_BYTES :: 16
SERIAL_LINE_STATUS :: SERIAL_PORT + 5
SERIAL_TRANSMIT_EMPTY :: 0x20

// The processor that reports a fault of the kernel: its identifier plus one,
// or 0 when no processor reports.
log_fault_reporter: u32

// FAULT_REPORT_WAIT_MILLISECONDS: how long the reporter waits for a line
// that another processor writes. The longest line is a Log operation of
// 4096 bytes, about 360 ms at 115200 baud.
FAULT_REPORT_WAIT_MILLISECONDS :: 1000

// The count of the reports that began: 1 is a report; 2 or more is a fault
// inside the report of a fault.
log_fault_report_depth: u32

// fault_report_begin makes this processor the only writer of the serial
// port, before the kernel reports its own fault. The report takes no lock,
// because the processor can hold any lock, and it reads nothing through
// the gs register: a fault of the kernel can arrive with the gs of a
// process, and a read through it would be a second fault, with no end.
// Without this procedure, the report and a line that another processor
// writes arrive as mixed bytes, and nobody can read the fault.
//   - A second processor that has a fault of its own stops: one report.
//   - A processor that starts a record after this stops in log_take.
//   - The drain of the log ends its record: the reporter waits for the
//     serial writer, a bounded time, and keeps it. It then writes the
//     records that the log holds and the serial port does not have yet:
//     the lines before a fault are often its cause. When the reporter is
//     the serial writer itself, when the wait ends by its bound, or when
//     the last record continues in one that no processor wrote, the
//     report starts on a new line and says so.
//   - A fault inside the report: one fixed line, and the machine stops.
fault_report_begin :: proc "contextless" () {
	if !lock_ready {
		// One processor, with no record yet: nobody else writes.
		intrinsics.atomic_store(&log_serial_only, true)
		return
	}
	identifier := apic_id()
	self := identifier + 1
	if _, first := intrinsics.atomic_compare_exchange_strong(&log_fault_reporter, 0, self); !first {
		if intrinsics.atomic_load(&log_fault_reporter) != self {
			processor_stop()
		}
	}
	intrinsics.atomic_store(&log_serial_only, true)
	if intrinsics.atomic_add(&log_fault_report_depth, 1) != 0 {
		log_bytes(transmute([]u8)string("\r\nkernel: a fault inside the report of a fault of the kernel\r\n"))
		machine_stop(.Fault)
	}
	line_is_whole := false
	if intrinsics.atomic_load(&serial_writer) != self && serial_writer_take(self, FAULT_REPORT_WAIT_MILLISECONDS) {
		// The reporter keeps the serial writer: no drain writes after this.
		serial_drain_all()
		line_is_whole = !serial_line_open
	}
	if !line_is_whole {
		log_bytes(transmute([]u8)string("\r\nkernel: the line above is cut: the report of a fault of the kernel starts here\r\n"))
	}
}

// log_take takes the log lock, except before the first processor has its
// record, and when the kernel reports its own fault: then only the reporter
// writes, and each other processor stops here.
log_take :: proc "contextless" () -> bool {
	if intrinsics.atomic_load(&log_serial_only) {
		if lock_ready && intrinsics.atomic_load(&log_fault_reporter) != apic_id() + 1 {
			processor_stop()
		}
		return false
	}
	lock_take(&log_lock, .Log)
	if intrinsics.atomic_load(&log_serial_only) {
		// A report began between the look above and the take. The reporter
		// writes now, or waits for this lock: free it, so that it does not
		// wait for a processor that stops.
		lock_free(&log_lock, .Log)
		processor_stop()
	}
	return true
}

log_free :: proc "contextless" (taken: bool) {
	if taken {
		lock_free(&log_lock, .Log)
	}
}

@(private = "file")
HEX_DIGITS :: [16]u8{'0', '1', '2', '3', '4', '5', '6', '7', '8', '9', 'a', 'b', 'c', 'd', 'e', 'f'}

@(rodata)
KERNEL_NAME := [6]u8{'k', 'e', 'r', 'n', 'e', 'l'}

// log_start makes the memory object of the log.
log_start :: proc "contextless" () {
	physical := frames_allocate(op.LOG_PAGES)
	if physical == 0 {
		return
	}
	intrinsics.mem_zero(direct(physical, u8), op.LOG_PAGES * PAGE_SIZE)
	head := direct(physical, op.Log_Head)
	head.capacity = op.LOG_RECORD_CAPACITY
	log_records = ([^]op.Log_Record)(direct(physical + size_of(op.Log_Head), op.Log_Record))
	log_head = head
}

// log writes one record of the kernel with the level Info.
log :: proc "contextless" (parts: ..Log_Part) {
	log_with_level(.Info, ..parts)
}

// log_with_level writes one record of the kernel. A part is a string, or a
// value with a kind (Log_Part): the record keeps where each value is in the
// text.
//
// The text of one record of the kernel has at most 352 bytes: the stack of
// the kernel is small. A longer text ends with the cut mark and the count
// of the missing bytes (modus:contract/cut_mark): never cut in silence.
log_with_level :: proc "contextless" (level: op.Log_Level, parts: ..Log_Part) {
	buffer: [352]u8
	count := 0
	dropped := 0
	put :: proc "contextless" (buffer: []u8, count: ^int, dropped: ^int, bytes: []u8) {
		taken := copy(buffer[count^:], bytes)
		count^ += taken
		dropped^ += len(bytes) - taken
	}
	put_decimal :: proc "contextless" (buffer: []u8, count: ^int, dropped: ^int, value: u64) {
		digits: [20]u8
		digit_count := 0
		rest := value
		for {
			digits[len(digits) - 1 - digit_count] = u8('0' + rest % 10)
			digit_count += 1
			rest /= 10
			if rest == 0 {break}
		}
		put(buffer, count, dropped, digits[len(digits) - digit_count:])
	}
	for part in parts {
		switch value in part {
		case string:
			put(buffer[:], &count, &dropped, transmute([]u8)value)
		case u64:
			put_decimal(buffer[:], &count, &dropped, value)
		case Hex:
			digits: [16]u8
			alphabet := HEX_DIGITS
			for i in 0 ..< 16 {
				digits[i] = alphabet[(u64(value) >> uint(60 - 4 * i)) & 0xF]
			}
			put(buffer[:], &count, &dropped, digits[:])
		case Size:
			put_decimal(buffer[:], &count, &dropped, value.value)
			put(buffer[:], &count, &dropped, transmute([]u8)value_kinds.size_unit_text(value.unit))
		case Duration:
			put_decimal(buffer[:], &count, &dropped, value.value)
			put(buffer[:], &count, &dropped, transmute([]u8)value_kinds.duration_unit_text(value.unit))
		case Hash:
			alphabet := HEX_DIGITS
			for byte_value in value.bytes {
				put(buffer[:], &count, &dropped, {alphabet[byte_value >> 4], alphabet[byte_value & 0xF]})
			}
		case Module_Name:
			put(buffer[:], &count, &dropped, transmute([]u8)value.name)
		}
	}
	count, _, _ = cut_mark.apply(buffer[:], count, dropped)
	taken := log_take()
	if taken && log_head != nil {
		name := KERNEL_NAME
		if kernel_log_fits(log_records_of_text(buffer[:count])) {
			log_record(0, 0, nil, 0, name[:], level, buffer[:count])
		}
		log_free(taken)
		serial_drain_before_the_tick()
		return
	}
	// No memory of the log yet, or the report of a fault: the serial port
	// only, at once.
	log_bytes(buffer[:count])
	log_bytes({'\r', '\n'})
	log_free(taken)
}

// The records that the kernel wrote for itself in this second: the second
// in the high 32 bits, the count in the low 32 bits, as Budget.logged. And
// the lines of the kernel that were over its bound since the last note.
// The log lock protects both.
kernel_logged: u64
kernel_log_lines_over: u64

// kernel_log_fits says if a line of the kernel of `records` records fits
// op.LOG_RECORDS_OF_THE_KERNEL in this second, and counts it. Before the
// first tick, each writer drains its record at once and no bound is needed.
// A line past the bound is counted; the next line that fits is preceded by
// one record with that count, inside the bound. So a process that faults
// in a loop cannot make the kernel flood the log
// (src/md/features/log_side_channels.md). The caller holds the log lock.
@(private = "file")
kernel_log_fits :: proc "contextless" (records: u64) -> bool {
	if !intrinsics.atomic_load(&serial_tick_drains) {
		return true
	}
	second := intrinsics.atomic_load(&time_milliseconds) / LOG_PERIOD
	count := kernel_logged >> 32 == second ? kernel_logged & 0xFFFF_FFFF : 0
	note: u64 = kernel_log_lines_over > 0 ? 1 : 0
	if count + note + records > op.LOG_RECORDS_OF_THE_KERNEL {
		kernel_log_lines_over += 1
		return false
	}
	if note != 0 {
		text: [96]u8
		digits: [20]u8
		text_count := copy(text[:], "kernel: ")
		text_count += copy(text[text_count:], decimal_digits(&digits, kernel_log_lines_over))
		text_count += copy(text[text_count:], " lines of the kernel were over its limit of 64 records in each second")
		name := KERNEL_NAME
		log_record(0, 0, nil, 0, name[:], .Warning, text[:text_count])
		kernel_log_lines_over = 0
	}
	kernel_logged = second << 32 | (count + note + records)
	return true
}

// decimal_digits writes a number in decimal at the end of `digits`, and
// gives the digits that it wrote.
@(private = "file")
decimal_digits :: proc "contextless" (digits: ^[20]u8, value: u64) -> []u8 {
	digit_count := 0
	rest := value
	for {
		digits^[len(digits^) - 1 - digit_count] = u8('0' + rest % 10)
		digit_count += 1
		rest /= 10
		if rest == 0 {break}
	}
	return digits^[len(digits^) - digit_count:]
}

#assert(op.LOG_RECORDS_OF_THE_KERNEL == 64) // The text of the note says it.

// serial_writer_take makes this processor the serial writer. self is the
// identifier of its local interrupt controller plus one. It waits at most
// wait_milliseconds for another writer; 0: it does not wait. Before the
// first processor has its record, one processor runs, and it takes nothing.
serial_writer_take :: proc "contextless" (self: u32, wait_milliseconds: u64) -> bool {
	if !lock_ready {
		return true
	}
	// Before the timer is measured the frequency is 0: no wait.
	limit := cycles_now() + cycle_frequency / 1000 * wait_milliseconds
	for {
		if _, taken := intrinsics.atomic_compare_exchange_strong(&serial_writer, 0, self); taken {
			return true
		}
		if cycles_now() >= limit {
			return false
		}
		intrinsics.cpu_relax()
	}
}

serial_writer_free :: proc "contextless" () {
	intrinsics.atomic_store(&serial_writer, 0)
}

Serial_Drain_Mode :: enum u8 {
	Wait,
	Tick,
}

@(private = "file")
serial_drain :: proc "contextless" (until: u64, cpu: ^Processor, mode: Serial_Drain_Mode) -> (bytes: int) {
	if log_head == nil {
		return 0
	}
	deadline := cycles_now() + cycle_frequency / 1_000_000 * SERIAL_MICROSECONDS_OF_A_TICK
	for {
		if serial_line_written == serial_line_count {
			if !serial_line_next(until) {
				return bytes
			}
		}
		switch mode {
		case .Wait:
			if !serial_transmit_ready() {
				intrinsics.atomic_add(&serial_bytes_dropped, u64(serial_line_count - serial_line_written))
				serial_line_written = serial_line_count
				continue
			}
		case .Tick:
			if cycles_now() >= deadline || intrinsics.atomic_load(&machine_stopping) {
				return bytes
			}
			sync_acknowledge(cpu)
			if port_read_8(SERIAL_LINE_STATUS) & SERIAL_TRANSMIT_EMPTY == 0 {
				return bytes
			}
		}
		burst := min(SERIAL_QUEUE_BYTES, serial_line_count - serial_line_written)
		for _ in 0 ..< burst {
			if mode == .Tick && cycles_now() >= deadline {
				break
			}
			port_write_8(SERIAL_PORT, serial_line[serial_line_written])
			serial_line_written += 1
			bytes += 1
		}
	}
}

// serial_line_next puts the line of the next record before `until` in
// serial_line, or the line of the count of the records that the log wrote
// over before the drain reached them. false: no record is left. It copies a
// record, and keeps the copy only if the kernel did not start to write over
// it (op.log_first_kept, op.log_copy_kept): a torn copy shows as a loss on
// the next turn, never as a line.
@(private = "file")
serial_line_next :: proc "contextless" (until: u64) -> bool {
	for serial_next < until {
		next, lost := op.log_first_kept(serial_next, intrinsics.atomic_load(&log_head.written))
		if lost != 0 {
			serial_lost_line(lost)
			serial_next = next
			return true
		}
		serial_copy = log_records[serial_next % op.LOG_RECORD_CAPACITY]
		// The second load of `written` comes after the copy.
		intrinsics.atomic_thread_fence(.Acquire)
		if !op.log_copy_kept(serial_next, intrinsics.atomic_load(&log_head.written)) {
			continue
		}
		serial_record_line(&serial_copy)
		serial_next += 1
		return true
	}
	return false
}

// serial_line_put adds bytes to serial_line.
@(private = "file")
serial_line_put :: proc "contextless" (bytes: []u8) {
	serial_line_count += copy(serial_line[serial_line_count:], bytes)
}

// serial_record_line puts in serial_line the part of a line that one record
// holds. The text of a record is UTF-8 with no control character, and a
// name is checked when the kernel takes it: a record cannot forge or hide a
// line of the serial port.
@(private = "file")
serial_record_line :: proc "contextless" (record: ^op.Log_Record) {
	form, form_known := op.log_record_form(record)
	serial_line_count, serial_line_written = 0, 0
	// A part of a fact after the first continues the line of the part
	// before it. A first part, while a line is open, starts its own line:
	// the end of the line before it was lost.
	continues_fact := form_known && form == .Fact && serial_line_open && op.log_record_fact(record).part > 0
	if form_known && form == .Fact && serial_line_open && !continues_fact {
		serial_line_put({'\r', '\n'})
		serial_line_open = false
	}
	head: [op.LOG_LINE_HEAD_CAPACITY]u8
	head_count := op.log_line_head(record, serial_line_open, &head)
	text_count := min(int(record.text_count), op.LOG_TEXT_CAPACITY)
	serial_line_put(head[:head_count])
	// The kernel wrote each record, so its form is known; a form that
	// names no member would write the head only.
	if form_known {
		switch form {
		case .Text:
			serial_line_put(record.text[:text_count])
		case .Fact:
			// The head is at most LOG_LINE_HEAD_CAPACITY bytes, and the
			// two bytes of a line end at most, so the line of the fact
			// fits after them (LOG_SERIAL_LINE_BYTES_MOST).
			serial_line_count += op.log_fact_line(op.log_record_fact(record), (^[op.LOG_FACT_LINE_BYTES_MOST]u8)(&serial_line[serial_line_count]), continuation = continues_fact)
		}
	}
	serial_line_open = record.more != 0
	if !serial_line_open {
		serial_line_put({'\r', '\n'})
	}
}

// serial_lost_line puts in serial_line the line of the records that the log
// wrote over before the drain reached them. It ends the line that one of
// them began. Each scenario of the tool fails on this line.
@(private = "file")
serial_lost_line :: proc "contextless" (lost: u64) {
	serial_line_count, serial_line_written = 0, 0
	if serial_line_open {
		serial_line_put({'\r', '\n'})
		serial_line_open = false
	}
	digits: [20]u8
	digit_count := 0
	rest := lost
	for {
		digits[len(digits) - 1 - digit_count] = u8('0' + rest % 10)
		digit_count += 1
		rest /= 10
		if rest == 0 {break}
	}
	serial_line_put(transmute([]u8)string("kernel: "))
	serial_line_put(digits[len(digits) - digit_count:])
	serial_line_put(transmute([]u8)string(" records of the log did not reach the serial port\r\n"))
}

// serial_drain_all writes each record that the log holds now and the serial
// port does not have yet, and waits for the device. The caller is the
// serial writer: the flush, a report, or a writer before the first tick.
serial_drain_all :: proc "contextless" () {
	if log_head != nil {
		_ = serial_drain(intrinsics.atomic_load(&log_head.written), nil, .Wait)
	}
}

// serial_drain_of_a_processor is the drain of a tick of any processor, and
// of a wait for a lock past LOCK_WAIT_BEFORE_DRAIN_MILLISECONDS. It does not
// wait for the serial writer: when another drain, the flush or a report
// holds it, that one writes. So a hang of one processor does not silence
// the lines of the others.
serial_drain_of_a_processor :: proc "contextless" (cpu: ^Processor) {
	if log_head == nil || intrinsics.atomic_load(&log_serial_only) || !serial_writer_take(cpu.apic_id + 1, 0) {
		return
	}
	// A report that began after the look above keeps its writer, and this
	// drain gives it back at once.
	if !intrinsics.atomic_load(&log_serial_only) {
		_ = serial_drain(intrinsics.atomic_load(&log_head.written), cpu, .Tick)
	}
	serial_writer_free()
}

// serial_tick is the drain of the tick of a processor.
serial_tick :: proc "contextless" (cpu: ^Processor) {
	if !intrinsics.atomic_load(&serial_tick_drains) {
		intrinsics.atomic_store(&serial_tick_drains, true)
	}
	serial_drain_of_a_processor(cpu)
	delivery_faults_log()
}

// The count in the last line of each fault of delivery.
serial_bytes_dropped_written: u64
apic_sends_not_sent_written: u64

// delivery_faults_log writes the count of the bytes that the serial port
// did not take and of the interrupts that the controller did not send,
// each time a count reaches a new power of two: a device that stays broken
// writes about one line for each doubling, not one line at each tick. The
// writers of the counts can hold any lock, the tick holds none. The line is
// a record of the log, so the serial port shows it when it takes bytes
// again, and the log shows it when the port never does.
@(private = "file")
delivery_faults_log :: proc "contextless" () {
	if count, reached := count_reached_a_power_of_two(&serial_bytes_dropped, &serial_bytes_dropped_written); reached {
		log("kernel: the serial port did not take ", count, " bytes in their bound: the log keeps each record, and the serial port lacks their lines")
	}
	if count, reached := count_reached_a_power_of_two(&apic_sends_not_sent, &apic_sends_not_sent_written); reached {
		log("kernel: the interrupt controller did not send ", count, " interrupts to another processor in their bound: a processor that one of them would wake waits for its next interrupt, and a synchronization waits for the next tick of its target")
	}
}

// count_reached_a_power_of_two says if `count` has a higher power of two
// than the count of the last line (delivery_count.line_is_due), and takes
// it as that count: one tick alone writes the line.
@(private = "file")
count_reached_a_power_of_two :: proc "contextless" (count: ^u64, written: ^u64) -> (now: u64, reached: bool) {
	now = intrinsics.atomic_load(count)
	before := intrinsics.atomic_load(written)
	if !delivery_count.line_is_due(before, now) {
		return now, false
	}
	_, reached = intrinsics.atomic_compare_exchange_strong(written, before, now)
	return now, reached
}

#assert(SERIAL_MICROSECONDS_OF_A_TICK == 100) // The line of the measure says it.

// serial_drain_before_the_tick drains the log at once until a tick does
// it. The caller holds no log lock.
serial_drain_before_the_tick :: proc "contextless" () {
	if intrinsics.atomic_load(&serial_tick_drains) {
		return
	}
	self: u32 = 0
	if lock_ready {
		self = apic_id() + 1
	}
	if !serial_writer_take(self, 0) {
		return
	}
	if !intrinsics.atomic_load(&log_serial_only) {
		serial_drain_all()
	}
	serial_writer_free()
}

// serial_flush writes each record that the serial port does not have yet,
// before the machine stops: the last line of a test reaches the host. The
// report of a fault drained the log already, and writes no record after. It
// waits at most FAULT_REPORT_WAIT_MILLISECONDS for another writer: a drain
// of a processor gives the writer back within a tick, so a writer that
// keeps it longer stopped with the machine, and the flush takes it. It
// writes at most the whole log, LOG_RECORD_CAPACITY lines.
serial_flush :: proc "contextless" () {
	if log_head == nil || intrinsics.atomic_load(&log_serial_only) {
		return
	}
	self: u32 = 0
	if lock_ready {
		self = apic_id() + 1
	}
	if !serial_writer_take(self, FAULT_REPORT_WAIT_MILLISECONDS) {
		intrinsics.atomic_store(&serial_writer, self)
	}
	serial_drain_all()
	serial_writer_free()
}

// log_records_of_text gives the records that log_record writes for a text.
log_records_of_text :: proc "contextless" (text: []u8) -> u64 {
	if len(text) == 0 {
		return 1
	}
	return (u64(len(text)) + op.LOG_TEXT_CAPACITY - 1) / op.LOG_TEXT_CAPACITY
}

// log_record adds a text to the memory object of the log: one record, or
// more if the text is long. The caller holds the log lock.
log_record :: proc "contextless" (process: u32, process_serial: u32, owner: ^Process, thread: u32, name: []u8, level: op.Log_Level, text: []u8) {
	if log_head == nil || log_serial_only {
		return
	}
	rest := text
	for {
		part := rest[:min(len(rest), op.LOG_TEXT_CAPACITY)]
		rest = rest[len(part):]
		record, written := log_record_open(process, process_serial, owner, thread, name, level, len(rest) != 0)
		record.text_count = u8(len(part))
		copy(record.text[:], part)
		log_record_close(written)
		if len(rest) == 0 {
			break
		}
	}
	word_wake(physical_of(&log_head.written), max(u64))
}

@(private = "file")
log_record_open :: proc "contextless" (process: u32, process_serial: u32, owner: ^Process, thread: u32, name: []u8, level: op.Log_Level, more: bool) -> (record: ^op.Log_Record, written: u64) {
	written = log_head.written
	intrinsics.atomic_thread_fence(.Release)
	own_count: u64
	if owner != nil {
		own_count = owner.log_records_written
		owner.log_records_written += 1
	}
	record = &log_records[written % op.LOG_RECORD_CAPACITY]
	record^ = {
		sequence       = written,
		time           = microseconds(cycles_now()),
		process        = u16(process),
		thread         = u8(thread == 0 ? 0 : threads[thread].number),
		process_serial = process_serial,
		own_number     = u32(own_count),
		level          = level,
		more           = u8(more),
	}
	copy(record.name[:len(record.name) - 1], name)
	return record, written
}

@(private = "file")
log_record_close :: proc "contextless" (written: u64) {
	// The record is complete before a reader can see it.
	intrinsics.atomic_store(&log_head.written, written + 1)
}

// log_fact_part_write writes the head of a fact and the values of one of
// its parts into the bytes of a fact: the module hash and the key that the
// process gave, the part, the count of the parts and the count of the value
// bytes of this part, which the kernel writes. values holds each value byte
// of the fact; the part takes LOG_FACT_VALUE_CAPACITY of them.
log_fact_part_write :: proc "contextless" (fact: ^op.Log_Fact, body: []u8, part, part_count: int) {
	values := body[op.LOG_FACT_HEAD_BYTES:]
	start := min(part * op.LOG_FACT_VALUE_CAPACITY, len(values))
	end := min(start + op.LOG_FACT_VALUE_CAPACITY, len(values))
	fact^ = {}
	copy(([^]u8)(fact)[:op.LOG_FACT_HEAD_BYTES], body[:op.LOG_FACT_HEAD_BYTES])
	copy(fact.values[:], values[start:end])
	fact.value_count = u16(end - start)
	fact.part, fact.part_count = u8(part), u8(part_count)
	fact.reserved = {}
}

// log_fact_record adds one log fact to the memory of the log: one record
// of the form Fact for each part of LOG_FACT_VALUE_CAPACITY value bytes, in
// a row under the log lock, so no record of another process comes between
// them, each with `more` but the last (src/md/features/log_facts.md, "A
// fact of several records"). The kernel copies the bytes that the process
// gave as they are, and reads no field of the fact: the module hash and the
// key are claims of the writer (src/md/features/log_facts.md, "Which reader
// sees which fields"). The caller holds the log lock, and body has the head
// of a fact and at most LOG_FACT_VALUES_MOST value bytes.
log_fact_record :: proc "contextless" (process: u32, process_serial: u32, owner: ^Process, thread: u32, name: []u8, level: op.Log_Level, body: []u8) {
	if log_head == nil || log_serial_only {
		return
	}
	part_count := op.log_fact_part_count(len(body) - op.LOG_FACT_HEAD_BYTES)
	for part in 0 ..< part_count {
		record, written := log_record_open(process, process_serial, owner, thread, name, level, part + 1 < part_count)
		record.form = u8(op.Log_Record_Form.Fact)
		log_fact_part_write(op.log_record_fact(record), body, part, part_count)
		log_record_close(written)
	}
	word_wake(physical_of(&log_head.written), max(u64))
}

// The buffer of the copy of a Log holds a fact, then the record of one of
// its parts, then the line of that part, when the log has no memory: the
// part is a Log_Fact, which has words of 8 bytes.
#assert(offset_of(Processor, log_text) % 8 == 0)
#assert(op.LOG_FACT_CALL_BYTES_MOST % 8 == 0)
#assert(op.LOG_FACT_CALL_BYTES_MOST + size_of(op.Log_Fact) + op.LOG_FACT_LINE_BYTES_MOST <= op.LOG_TEXT_BYTES_MOST)

// log_fact_operation is `Log` of the form Fact: the bytes of one fact, in
// one record for each part of LOG_FACT_VALUE_CAPACITY value bytes, with no
// UTF-8 filter, because they are not text. The caller checked the handle
// and the form. The line on the serial port is the raw line of the fact
// (op.log_fact_line), one line for all its parts, which the tool renders on
// the host.
log_fact_operation :: proc "contextless" (process_index: u32, thread_index: u32, process: ^Process, v: [7]u64) -> Operation_Outcome {
	if v[4] != 0 {
		return .Argument_Refused
	}
	if v[2] < op.LOG_FACT_HEAD_BYTES || v[2] > op.LOG_FACT_CALL_BYTES_MOST || !user_range(process, v[1], v[2], false) {
		return .Argument_Refused
	}
	level, level_known := enum_word.member_of_word(op.Log_Level, v[3])
	if !level_known {
		return .Argument_Refused
	}
	// The copy before the log lock: a page on first use takes the frame
	// lock, which comes before it.
	log_text := &processor_self().log_text
	user_copy_from_process(log_text, v[1], v[2])
	body := log_text[:v[2]]
	part_count := op.log_fact_part_count(int(v[2]) - op.LOG_FACT_HEAD_BYTES)
	if !budget_log(process.budget, u64(part_count)) {
		process.log_lines_refused += 1
		return .Budget_Or_Capacity_Exhausted
	}
	process.log_lines_refused = 0
	name := transmute([]u8)process_name(process)
	taken := log_take()
	if taken && log_head != nil {
		log_fact_record(process_index, intrinsics.atomic_load(&process.serial), process, thread_index, name, level, body)
		log_free(taken)
		serial_drain_before_the_tick()
		return .Succeeded
	}
	// No memory of the log: the serial port only. Each part is written as
	// its record would be, after the copy of the fact in the same buffer,
	// and its line after it, so the kernel stack holds no copy; the parts
	// make one line, as the drain writes them from the records.
	fact := (^op.Log_Fact)(&log_text[op.LOG_FACT_CALL_BYTES_MOST])
	line := (^[op.LOG_FACT_LINE_BYTES_MOST]u8)(&log_text[op.LOG_FACT_CALL_BYTES_MOST + size_of(op.Log_Fact)])
	log_bytes({'['})
	log_bytes(name)
	log_bytes({']', ' '})
	for part in 0 ..< part_count {
		log_fact_part_write(fact, body, part, part_count)
		log_bytes(line[:op.log_fact_line(fact, line, continuation = part > 0)])
	}
	log_bytes({'\r', '\n'})
	log_free(taken)
	return .Succeeded
}

// machine_stop ends the machine under QEMU, or halts the processor. It is
// inlined, so each caller calls machine_stop_with_code: the measure of the
// kernel stack names that one edge.
machine_stop :: #force_inline proc "contextless" (reason: Machine_Stop_Reason) -> ! {
	machine_stop_with_code(u8(reason))
}

// Why the kernel stops the machine: the code that the host receives. The
// tool reads the code, so each value is explicit. The operation
// Machine_Stop gives its own code (machine_stop_with_code).
Machine_Stop_Reason :: enum u8 {
	Normal_End       = 0, // No process is left, or a self test of the start ended as it must.
	Start_Failed     = 1, // The kernel cannot start: a record, a table or a part of the processor is missing or wrong.
	Fault            = 2, // A fault of the kernel or of the machine: an exception in the kernel, a machine check.
	Invariant_Broken = 3, // A check of the kernel found a broken rule: the lock order, a count, a lock that an operation asked for while it held it.
}

// machine_stop_with_code stops the machine with a code for the host: a
// reason of the kernel, or the code of Machine_Stop.
machine_stop_with_code :: proc "contextless" (code: u8) -> ! {
	// Each other processor stops at its next kernel entry.
	if processor_count > 1 {
		intrinsics.atomic_store(&machine_stopping, true)
		self := apic_id()
		for cpu in processors[:processor_count] {
			if cpu.apic_id != self {
				apic_send(cpu.apic_id, VECTOR_SYNC)
			}
		}
	}
	// The tick no longer drains the log after this: the records that the
	// serial port does not have yet go now, the last line of a test too.
	serial_flush()
	port_write_8(DEBUG_EXIT_PORT, code)
	processor_stop()
}
