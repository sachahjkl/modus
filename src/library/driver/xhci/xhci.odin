// Pure freestanding xHCI 1.2 USB Host Controller hardware state machine
// (src/md/features/device_services.md).
//
// Operates strictly over driver_harness.Register_IO and driver_harness.Dma_Memory
// with zero kernel calls and zero heap allocation so the live usb_xhci device
// service and adversarial host fault-injection tests run one state machine.
package xhci

import "base:intrinsics"
import "driver:driver_harness"
import "modus:contract/enum_word"
import "modus:contract/usb"

// Format property: xHCI page size and minimum BAR0 register window size.
PAGE_SIZE :: u64(4096)
MIN_DMA_PAGES :: u64(8)
MIN_BAR_SIZE :: u64(0x1000)

// Format property: Capability register offsets from BAR0.
REG_CAP_LENGTH_VERSION :: u64(0x00)
REG_CAP_HCSPARAMS1 :: u64(0x04)
REG_CAP_HCSPARAMS2 :: u64(0x08)
REG_CAP_HCSPARAMS3 :: u64(0x0C)
REG_CAP_HCCPARAMS1 :: u64(0x10)
REG_CAP_DBOFF :: u64(0x14)
REG_CAP_RTSOFF :: u64(0x18)

// Format property: Operational register offsets from BAR0 + cap_length.
OP_USBCMD :: u64(0x00)
OP_USBSTS :: u64(0x04)
OP_PAGESIZE :: u64(0x08)
OP_DNCTRL :: u64(0x14)
OP_CRCR :: u64(0x18)
OP_DCBAAP :: u64(0x30)
OP_CONFIG :: u64(0x38)
OP_PORTSC_BASE :: u64(0x400)
OP_PORTSC_STRIDE :: u64(0x10)

// Format property: Runtime Interrupter 0 register offsets from BAR0 + rts_off + 0x20.
RUNTIME_INTERRUPTER_0_OFFSET :: u64(0x20)
IR_IMAN :: u64(0x00)
IR_IMOD :: u64(0x04)
IR_ERSTSZ :: u64(0x08)
IR_ERSTBA :: u64(0x10)
IR_ERDP :: u64(0x18)

// Format property: USBCMD and USBSTS bit masks.
USBCMD_RUN_STOP :: u32(1 << 0)
USBCMD_HCRST :: u32(1 << 1)
USBCMD_INTE :: u32(1 << 2)
USBCMD_HSEE :: u32(1 << 3)

USBSTS_HCH :: u32(1 << 0)
USBSTS_HSE :: u32(1 << 2)
USBSTS_EINT :: u32(1 << 3)
USBSTS_PCD :: u32(1 << 4)
USBSTS_CNR :: u32(1 << 11)

// Format property: CRCR, IMAN, and ERDP bit masks.
CRCR_RCS :: u64(1 << 0)
IMAN_IP :: u32(1 << 0)
IMAN_IE :: u32(1 << 1)
ERDP_EHB :: u64(1 << 3)

// Format property: PORTSC bit masks and RW1CS preservation mask.
PORTSC_CCS :: u32(1 << 0)
PORTSC_PED :: u32(1 << 1)
PORTSC_PR :: u32(1 << 4)
PORTSC_PP :: u32(1 << 9)
PORTSC_SPEED_SHIFT :: u32(10)
PORTSC_SPEED_MASK :: u32(0x0F)
PORTSC_CSC :: u32(1 << 17)
PORTSC_PEC :: u32(1 << 18)
PORTSC_WRC :: u32(1 << 19)
PORTSC_OCC :: u32(1 << 20)
PORTSC_PRC :: u32(1 << 21)
PORTSC_PLC :: u32(1 << 22)
PORTSC_CEC :: u32(1 << 23)
PORTSC_RW1CS_MASK :: PORTSC_PED | PORTSC_CSC | PORTSC_PEC | PORTSC_WRC | PORTSC_OCC | PORTSC_PRC | PORTSC_PLC | PORTSC_CEC

// Format property: TRB control word flags.
TRB_CYCLE :: u32(1 << 0)
TRB_TOGGLE_CYCLE :: u32(1 << 1)
TRB_ISP :: u32(1 << 2)
TRB_IOC :: u32(1 << 5)
TRB_IDT :: u32(1 << 6)
TRB_DIR_IN :: u32(1 << 16)
TRB_TRT_NO_DATA :: u32(0 << 16)
TRB_TRT_OUT_DATA :: u32(2 << 16)
TRB_TRT_IN_DATA :: u32(3 << 16)

// Computed: fixed 64-byte-aligned DMA buffer offsets inside MIN_DMA_PAGES (32 KiB).
// Page 0: DCBAA (2 KiB) + Command Ring (1 KiB) + ERST (256B) + Scratchpad Array (768B).
// Page 1: Event Ring (4 KiB = 256 TRBs).
// Page 2: Input Context (4 KiB, supports both 32B and 64B contexts).
// Page 3: Control Transfer Data Buffer (4 KiB).
// Pages 4..7: 4 managed USB device slots (each: 2 KiB Output Context + 1 KiB EP0 Ring
// + 512 B Interrupt-IN Ring + 512 B Interrupt-IN DMA report buffer).
DMA_OFF_DCBAA :: u64(0x0000)
DMA_OFF_CMD_RING :: u64(0x0800)
DMA_OFF_ERST :: u64(0x0C00)
DMA_OFF_SCRATCHPAD_ARRAY :: u64(0x0D00)
DMA_OFF_EVENT_RING :: u64(0x1000)
DMA_OFF_INPUT_CTX :: u64(0x2000)
DMA_OFF_CTRL_BUF :: u64(0x3000)
DMA_OFF_DEVICE_SLOTS :: u64(0x4000)
DMA_STRIDE_DEVICE_SLOT :: u64(0x1000)
DMA_SLOT_OFF_OUT_CTX :: u64(0x0000)
DMA_SLOT_OFF_EP0_RING :: u64(0x0800)
DMA_SLOT_OFF_INTR_RING :: u64(0x0C00)
DMA_SLOT_OFF_INTR_BUF :: u64(0x0E00)

CMD_RING_TRBS :: u32(64)
EVENT_RING_TRBS :: u32(256)
EP0_RING_TRBS :: u32(64)
INTR_RING_TRBS :: u32(32)
INTR_BUF_BYTES :: u32(512)
MAX_MANAGED_DEVICES :: 4
MAX_SCRATCHPAD_ARRAY_ENTRIES :: 96

// Plan value: bounded poll count for HCH, HCRST, CNR, port reset, and events.
DEFAULT_POLL_LIMIT :: u32(500_000)

// Format property: PCI class/subclass/prog-if identifying an xHCI controller.
PCI_OFFSET_PROG_IF :: 0x09
PCI_OFFSET_SUBCLASS :: 0x0A
PCI_OFFSET_CLASS_CODE :: 0x0B
PCI_CLASS_SERIAL_BUS :: u8(0x0C)
PCI_SUBCLASS_USB :: u8(0x03)
PCI_PROG_IF_XHCI :: u8(0x30)

// Closed set of xHCI Transfer Request Block types used by this state machine.
Trb_Type :: enum u8 {
	Reserved                 = 0,
	Normal                   = 1,
	Setup_Stage              = 2,
	Data_Stage               = 3,
	Status_Stage             = 4,
	Link                     = 6,
	No_Op                    = 8,
	Enable_Slot              = 9,
	Disable_Slot             = 10,
	Address_Device           = 11,
	Configure_Endpoint       = 12,
	Evaluate_Context         = 13,
	Reset_Endpoint           = 14,
	Stop_Endpoint            = 15,
	No_Op_Cmd                = 23,
	Transfer_Event           = 32,
	Command_Completion_Event = 33,
	Port_Status_Change_Event = 34,
	Host_Controller_Event    = 37,
}

// Closed set of xHCI TRB Completion Codes (Table 6-90 of xHCI 1.2).
Completion_Code :: enum u8 {
	Invalid              = 0,
	Success              = 1,
	Data_Buffer_Error    = 2,
	Babble_Detected      = 3,
	Usb_Transaction      = 4,
	Trb_Error            = 5,
	Stall_Error          = 6,
	Resource_Error       = 7,
	Bandwidth_Error      = 8,
	No_Slots_Available   = 9,
	Invalid_Stream_Type  = 10,
	Slot_Not_Enabled     = 11,
	Endpoint_Not_Enabled = 12,
	Short_Packet         = 13,
	Ring_Underrun        = 14,
	Ring_Overrun         = 15,
	Parameter_Error      = 17,
	Context_State_Error  = 19,
	Command_Ring_Stopped = 24,
	Command_Aborted      = 25,
	Stopped              = 26,
	Stopped_Length_Bad   = 27,
}

// Closed set of xHCI state-machine refusals.
Xhci_Refusal :: enum u8 {
	None                    = 0,
	Bad_Bar                 = 1,
	Bad_Dma                 = 2,
	Surprise_Unplug         = 3,
	Host_System_Error       = 4,
	Halt_Timeout            = 5,
	Reset_Timeout           = 6,
	Start_Timeout           = 7,
	Scratchpad_Missing      = 8,
	Command_Timeout         = 9,
	Command_Failed          = 10,
	Malformed_Event_Trb     = 11,
	Invalid_Slot_Id         = 12,
	Port_Reset_Timeout      = 13,
	Transfer_Timeout        = 14,
	Transfer_Failed         = 15,
	Not_Initialized         = 16,
	Endpoint_Access_Refused = 17,
	Transfer_Too_Large      = 18,
}

// 16-byte little-endian xHCI Transfer Request Block.
Trb :: struct {
	parameter: u64,
	status:    u32,
	control:   u32,
}
#assert(size_of(Trb) == 16)

// 16-byte Event Ring Segment Table entry.
Erst_Entry :: struct {
	ring_segment_base: u64,
	ring_segment_size: u32,
	reserved:          u32,
}
#assert(size_of(Erst_Entry) == 16)

// Parsed xHCI Capability Register snapshot.
Capabilities :: struct {
	cap_length:          u8,
	hci_version:         u16,
	max_slots:           u8,
	max_intrs:           u16,
	max_ports:           u8,
	max_scratchpad_bufs: u16,
	context_size_64:     bool,
	ac64:                bool,
	dboff:               u32,
	rtsoff:              u32,
}

// Parsed Command Completion Event from the Event Ring.
Command_Completion :: struct {
	command_trb_phys: u64,
	code:             Completion_Code,
	slot_id:          u8,
}

// Per-device EP0 and Interrupt-IN transfer ring producer state inside Controller.
Device_Ring_State :: struct {
	active:            bool,
	slot_id:           u8,
	port_id:           u8,
	speed:             usb.Speed,
	out_ctx_virt:      [^]u8,
	out_ctx_phys:      u64,
	ep0_ring:          [^]Trb,
	ep0_phys:          u64,
	ep0_enqueue:       u32,
	ep0_cycle:         bool,
	intr_active:       bool,
	intr_dci:          u8,
	intr_mps:          u16,
	intr_ring:         [^]Trb,
	intr_phys:         u64,
	intr_enqueue:      u32,
	intr_cycle:        bool,
	intr_buf:          [^]u8,
	intr_buf_phys:     u64,
	intr_report_ready: bool,
	intr_report_len:   u32,
	intr_report_data:  [usb.INLINE_TRANSFER_BYTES]u8,
}

// Complete freestanding xHCI Host Controller state machine.
Controller :: struct {
	initialized:       bool,
	faulted:           bool,
	io:                driver_harness.Register_IO,
	bar_size:          u64,
	dma:               driver_harness.Dma_Memory,
	caps:              Capabilities,
	enabled_slots:     u8,
	poll_limit:        u32,

	dcbaa:             [^]u64,
	cmd_ring:          [^]Trb,
	cmd_ring_phys:     u64,
	cmd_enqueue:       u32,
	cmd_cycle:         bool,

	event_ring:        [^]Trb,
	event_ring_phys:   u64,
	event_dequeue:     u32,
	event_cycle:       bool,

	erst:              [^]Erst_Entry,
	erst_phys:         u64,
	input_ctx:         [^]u8,
	input_ctx_phys:    u64,
	ctrl_buf:          [^]u8,
	ctrl_buf_phys:     u64,

	slot_rings:        [MAX_MANAGED_DEVICES]Device_Ring_State,
	devices:           [MAX_MANAGED_DEVICES]usb.Enumerated_Device,
	device_count:      u32,
	endpoint_grants:   usb.Endpoint_Grant_Table,
	events_processed:  u64,
	commands_issued:   u64,
}

// pci_is_xhci_controller reports whether a 256-byte PCI configuration header
// identifies an xHCI USB 3.0+ Host Controller (0x0C:0x03:0x30).
@(require_results)
pci_is_xhci_controller :: proc "contextless" (configuration: []u8) -> bool {
	if len(configuration) < 16 {
		return false
	}
	return configuration[PCI_OFFSET_CLASS_CODE] == PCI_CLASS_SERIAL_BUS &&
		configuration[PCI_OFFSET_SUBCLASS] == PCI_SUBCLASS_USB &&
		configuration[PCI_OFFSET_PROG_IF] == PCI_PROG_IF_XHCI
}

// trb_type_of parses the closed TRB type (bits 15:10 of control), refusing any
// unknown TRB type word.
@(require_results)
trb_type_of :: proc "contextless" (trb: Trb) -> (kind: Trb_Type, ok: bool) {
	raw := u64((trb.control >> 10) & 0x3F)
	member := enum_word.member_of_word(Trb_Type, raw) or_return
	if member == .Reserved {
		return .Reserved, false
	}
	return member, true
}

// completion_code_of parses the closed xHCI TRB completion code (bits 31:24 of
// status), refusing zero and unknown codes.
@(require_results)
completion_code_of :: proc "contextless" (trb: Trb) -> (code: Completion_Code, ok: bool) {
	raw := u64((trb.status >> 24) & 0xFF)
	member := enum_word.member_of_word(Completion_Code, raw) or_return
	if member == .Invalid {
		return .Invalid, false
	}
	return member, true
}

@(private = "file")
op_read_32 :: proc "contextless" (ctrl: ^Controller, reg: u64) -> u32 {
	return ctrl.io.read_32(ctrl.io.user, u64(ctrl.caps.cap_length) + reg)
}

@(private = "file")
op_write_32 :: proc "contextless" (ctrl: ^Controller, reg: u64, val: u32) {
	ctrl.io.write_32(ctrl.io.user, u64(ctrl.caps.cap_length) + reg, val)
}

@(private = "file")
op_write_64 :: proc "contextless" (ctrl: ^Controller, reg: u64, val: u64) {
	ctrl.io.write_64(ctrl.io.user, u64(ctrl.caps.cap_length) + reg, val)
}

@(private = "file")
ir_read_32 :: proc "contextless" (ctrl: ^Controller, reg: u64) -> u32 {
	return ctrl.io.read_32(ctrl.io.user, u64(ctrl.caps.rtsoff) + RUNTIME_INTERRUPTER_0_OFFSET + reg)
}

@(private = "file")
ir_write_32 :: proc "contextless" (ctrl: ^Controller, reg: u64, val: u32) {
	ctrl.io.write_32(ctrl.io.user, u64(ctrl.caps.rtsoff) + RUNTIME_INTERRUPTER_0_OFFSET + reg, val)
}

@(private = "file")
ir_write_64 :: proc "contextless" (ctrl: ^Controller, reg: u64, val: u64) {
	ctrl.io.write_64(ctrl.io.user, u64(ctrl.caps.rtsoff) + RUNTIME_INTERRUPTER_0_OFFSET + reg, val)
}

@(private = "file")
ring_doorbell :: proc "contextless" (ctrl: ^Controller, slot_id: u8, target: u32) {
	intrinsics.atomic_thread_fence(.Seq_Cst)
	ctrl.io.write_32(ctrl.io.user, u64(ctrl.caps.dboff) + u64(slot_id) * 4, target)
}

@(private = "file")
portsc_offset :: proc "contextless" (port_id: u8) -> u64 {
	return OP_PORTSC_BASE + u64(port_id - 1) * OP_PORTSC_STRIDE
}

// probe_capabilities reads and validates xHCI capability registers over io
// before any DMA buffers are programmed. Detects surprise unplug (0xFFFF_FFFF)
// and out-of-range DBOFF/RTSOFF offsets.
@(require_results)
probe_capabilities :: proc "contextless" (io: driver_harness.Register_IO, bar_size: u64) -> (caps: Capabilities, refusal: Xhci_Refusal) {
	if io.read_32 == nil || io.write_32 == nil || io.read_64 == nil || io.write_64 == nil {
		return {}, .Bad_Bar
	}
	if bar_size < MIN_BAR_SIZE {
		return {}, .Bad_Bar
	}
	cap_ver := io.read_32(io.user, REG_CAP_LENGTH_VERSION)
	if driver_harness.is_surprise_unplug_32(cap_ver) {
		return {}, .Surprise_Unplug
	}
	cap_length := u8(cap_ver & 0xFF)
	hci_version := u16((cap_ver >> 16) & 0xFFFF)
	if cap_length < 0x20 || u64(cap_length) + OP_PORTSC_BASE > bar_size {
		return {}, .Bad_Bar
	}
	hcsparams1 := io.read_32(io.user, REG_CAP_HCSPARAMS1)
	hcsparams2 := io.read_32(io.user, REG_CAP_HCSPARAMS2)
	hccparams1 := io.read_32(io.user, REG_CAP_HCCPARAMS1)
	dboff := io.read_32(io.user, REG_CAP_DBOFF)
	rtsoff := io.read_32(io.user, REG_CAP_RTSOFF)
	if driver_harness.is_surprise_unplug_32(hcsparams1) || driver_harness.is_surprise_unplug_32(dboff) || driver_harness.is_surprise_unplug_32(rtsoff) {
		return {}, .Surprise_Unplug
	}

	max_slots := u8(hcsparams1 & 0xFF)
	max_intrs := u16((hcsparams1 >> 8) & 0x7FF)
	max_ports := u8((hcsparams1 >> 24) & 0xFF)
	if max_slots == 0 || max_ports == 0 || max_intrs == 0 {
		return {}, .Bad_Bar
	}
	dboff_aligned := dboff &~ u32(0x03)
	rtsoff_aligned := rtsoff &~ u32(0x1F)
	if u64(dboff_aligned) + u64(max_slots + 1) * 4 > bar_size {
		return {}, .Bad_Bar
	}
	if u64(rtsoff_aligned) + RUNTIME_INTERRUPTER_0_OFFSET + 0x20 > bar_size {
		return {}, .Bad_Bar
	}
	if u64(cap_length) + OP_PORTSC_BASE + u64(max_ports) * OP_PORTSC_STRIDE > bar_size {
		return {}, .Bad_Bar
	}
	pagesize := io.read_32(io.user, u64(cap_length) + OP_PAGESIZE)
	if driver_harness.is_surprise_unplug_32(pagesize) {
		return {}, .Surprise_Unplug
	}
	if (pagesize & 1) == 0 {
		// Controller must support 4 KiB pages.
		return {}, .Bad_Bar
	}

	sp_hi := u16((hcsparams2 >> 21) & 0x1F)
	sp_lo := u16((hcsparams2 >> 27) & 0x1F)
	max_sp := (sp_hi << 5) | sp_lo

	return {
		cap_length          = cap_length,
		hci_version         = hci_version,
		max_slots           = max_slots,
		max_intrs           = max_intrs,
		max_ports           = max_ports,
		max_scratchpad_bufs = max_sp,
		context_size_64     = (hccparams1 & (1 << 2)) != 0,
		ac64                = (hccparams1 & 1) != 0,
		dboff               = dboff_aligned,
		rtsoff              = rtsoff_aligned,
	}, .None
}

// controller_check_health reads USBSTS to detect PCIe surprise unplug
// (0xFFFF_FFFF) or Host System Error (HSE), latching ctrl.faulted on fault.
@(require_results)
controller_check_health :: proc "contextless" (ctrl: ^Controller) -> Xhci_Refusal {
	if ctrl == nil || !ctrl.initialized {
		return .Not_Initialized
	}
	sts := op_read_32(ctrl, OP_USBSTS)
	if driver_harness.is_surprise_unplug_32(sts) {
		ctrl.faulted = true
		return .Surprise_Unplug
	}
	if (sts & USBSTS_HSE) != 0 {
		ctrl.faulted = true
		return .Host_System_Error
	}
	return .None
}

// controller_halt clears USBCMD.R/S and waits for USBSTS.HCH == 1 within
// ctrl.poll_limit iterations.
@(require_results)
controller_halt :: proc "contextless" (ctrl: ^Controller) -> Xhci_Refusal {
	cmd := op_read_32(ctrl, OP_USBCMD)
	if driver_harness.is_surprise_unplug_32(cmd) {
		return .Surprise_Unplug
	}
	op_write_32(ctrl, OP_USBCMD, cmd &~ USBCMD_RUN_STOP)
	for _ in u32(0) ..< ctrl.poll_limit {
		sts := op_read_32(ctrl, OP_USBSTS)
		if driver_harness.is_surprise_unplug_32(sts) {
			return .Surprise_Unplug
		}
		if (sts & USBSTS_HSE) != 0 {
			return .Host_System_Error
		}
		if (sts & USBSTS_HCH) != 0 {
			return .None
		}
		intrinsics.cpu_relax()
	}
	return .Halt_Timeout
}

// controller_reset sets USBCMD.HCRST and waits for both HCRST == 0 and
// USBSTS.CNR == 0 within ctrl.poll_limit iterations.
@(require_results)
controller_reset :: proc "contextless" (ctrl: ^Controller) -> Xhci_Refusal {
	cmd := op_read_32(ctrl, OP_USBCMD)
	if driver_harness.is_surprise_unplug_32(cmd) {
		return .Surprise_Unplug
	}
	op_write_32(ctrl, OP_USBCMD, cmd | USBCMD_HCRST)
	for _ in u32(0) ..< ctrl.poll_limit {
		cur_cmd := op_read_32(ctrl, OP_USBCMD)
		cur_sts := op_read_32(ctrl, OP_USBSTS)
		if driver_harness.is_surprise_unplug_32(cur_cmd) || driver_harness.is_surprise_unplug_32(cur_sts) {
			return .Surprise_Unplug
		}
		if (cur_sts & USBSTS_HSE) != 0 {
			return .Host_System_Error
		}
		if (cur_cmd & USBCMD_HCRST) == 0 && (cur_sts & USBSTS_CNR) == 0 {
			return .None
		}
		intrinsics.cpu_relax()
	}
	return .Reset_Timeout
}

// controller_start initializes the xHCI controller over io and dma:
// probes capabilities, halts, resets via HCRST, configures DCBAA + Scratchpad
// buffers + Command Ring + Event Ring/ERST + Interrupter 0, and starts USBCMD.R/S.
@(require_results)
controller_start :: proc "contextless" (
	ctrl: ^Controller,
	io: driver_harness.Register_IO,
	bar_size: u64,
	dma: driver_harness.Dma_Memory,
	scratchpad_dma: driver_harness.Dma_Memory = {},
	poll_limit: u32 = DEFAULT_POLL_LIMIT,
) -> Xhci_Refusal {
	if ctrl == nil {
		return .Bad_Bar
	}
	if !driver_harness.dma_memory_valid(dma) || dma.size < MIN_DMA_PAGES * PAGE_SIZE {
		return .Bad_Dma
	}
	caps, cap_ref := probe_capabilities(io, bar_size)
	if cap_ref != .None {
		return cap_ref
	}

	ctrl^ = {
		io         = io,
		bar_size   = bar_size,
		dma        = dma,
		caps       = caps,
		poll_limit = poll_limit > 0 ? poll_limit : DEFAULT_POLL_LIMIT,
	}

	if caps.max_scratchpad_bufs > 0 {
		if caps.max_scratchpad_bufs > MAX_SCRATCHPAD_ARRAY_ENTRIES {
			return .Scratchpad_Missing
		}
		need_bytes := u64(caps.max_scratchpad_bufs) * PAGE_SIZE
		if !driver_harness.dma_memory_valid(scratchpad_dma) || scratchpad_dma.size < need_bytes {
			return .Scratchpad_Missing
		}
	}

	if ref := controller_halt(ctrl); ref != .None {
		return ref
	}
	if ref := controller_reset(ctrl); ref != .None {
		return ref
	}

	// Zero controller DMA pages before programming DCBAA, Command Ring, and Event Ring.
	intrinsics.mem_zero(rawptr(dma.virt), int(MIN_DMA_PAGES * PAGE_SIZE))

	ctrl.dcbaa = ([^]u64)(dma.virt + uintptr(DMA_OFF_DCBAA))
	ctrl.cmd_ring = ([^]Trb)(dma.virt + uintptr(DMA_OFF_CMD_RING))
	ctrl.cmd_ring_phys = dma.phys + DMA_OFF_CMD_RING
	ctrl.cmd_enqueue = 0
	ctrl.cmd_cycle = true

	ctrl.event_ring = ([^]Trb)(dma.virt + uintptr(DMA_OFF_EVENT_RING))
	ctrl.event_ring_phys = dma.phys + DMA_OFF_EVENT_RING
	ctrl.event_dequeue = 0
	ctrl.event_cycle = true

	ctrl.erst = ([^]Erst_Entry)(dma.virt + uintptr(DMA_OFF_ERST))
	ctrl.erst_phys = dma.phys + DMA_OFF_ERST
	ctrl.input_ctx = ([^]u8)(dma.virt + uintptr(DMA_OFF_INPUT_CTX))
	ctrl.input_ctx_phys = dma.phys + DMA_OFF_INPUT_CTX
	ctrl.ctrl_buf = ([^]u8)(dma.virt + uintptr(DMA_OFF_CTRL_BUF))
	ctrl.ctrl_buf_phys = dma.phys + DMA_OFF_CTRL_BUF

	// Program Scratchpad Buffer Array at DCBAA[0] when hardware requests scratchpads.
	if caps.max_scratchpad_bufs > 0 {
		intrinsics.mem_zero(rawptr(scratchpad_dma.virt), int(u64(caps.max_scratchpad_bufs) * PAGE_SIZE))
		sp_array := ([^]u64)(dma.virt + uintptr(DMA_OFF_SCRATCHPAD_ARRAY))
		for i in u16(0) ..< caps.max_scratchpad_bufs {
			sp_array[i] = scratchpad_dma.phys + u64(i) * PAGE_SIZE
		}
		ctrl.dcbaa[0] = dma.phys + DMA_OFF_SCRATCHPAD_ARRAY
	}

	// Initialize Link TRB at the tail of the Command Ring with Toggle Cycle.
	ctrl.cmd_ring[CMD_RING_TRBS - 1] = {
		parameter = ctrl.cmd_ring_phys,
		status    = 0,
		control   = (u32(Trb_Type.Link) << 10) | TRB_TOGGLE_CYCLE,
	}

	// Program MaxSlotsEn (bounded by hardware MaxSlots and our managed slot ceiling).
	ctrl.enabled_slots = min(caps.max_slots, u8(MAX_MANAGED_DEVICES))
	op_write_32(ctrl, OP_CONFIG, u32(ctrl.enabled_slots))
	op_write_32(ctrl, OP_DNCTRL, 0)
	op_write_64(ctrl, OP_DCBAAP, dma.phys + DMA_OFF_DCBAA)
	op_write_64(ctrl, OP_CRCR, ctrl.cmd_ring_phys | CRCR_RCS)

	// Program Event Ring Segment Table (1 segment of EVENT_RING_TRBS entries) and Interrupter 0.
	ctrl.erst[0] = {
		ring_segment_base = ctrl.event_ring_phys,
		ring_segment_size = EVENT_RING_TRBS,
		reserved          = 0,
	}
	ir_write_32(ctrl, IR_IMOD, 0)
	ir_write_32(ctrl, IR_ERSTSZ, 1)
	ir_write_64(ctrl, IR_ERDP, ctrl.event_ring_phys | ERDP_EHB)
	ir_write_64(ctrl, IR_ERSTBA, ctrl.erst_phys)
	ir_write_32(ctrl, IR_IMAN, IMAN_IP | IMAN_IE)

	// Start the controller (Run/Stop + Interrupter Enable + Host System Error Enable).
	intrinsics.atomic_thread_fence(.Seq_Cst)
	op_write_32(ctrl, OP_USBCMD, USBCMD_RUN_STOP | USBCMD_INTE | USBCMD_HSEE)

	for _ in u32(0) ..< ctrl.poll_limit {
		sts := op_read_32(ctrl, OP_USBSTS)
		if driver_harness.is_surprise_unplug_32(sts) {
			return .Surprise_Unplug
		}
		if (sts & USBSTS_HSE) != 0 {
			return .Host_System_Error
		}
		if (sts & USBSTS_HCH) == 0 {
			ctrl.initialized = true
			return .None
		}
		intrinsics.cpu_relax()
	}
	return .Start_Timeout
}

// controller_stop halts the xHCI controller cleanly and clears all active
// per-USB-device endpoint grants.
controller_stop :: proc "contextless" (ctrl: ^Controller) {
	if ctrl == nil {
		return
	}
	if ctrl.io.read_32 != nil && ctrl.io.write_32 != nil && ctrl.caps.cap_length >= 0x20 {
		_ = controller_halt(ctrl)
		ir_write_32(ctrl, IR_IMAN, IMAN_IP)
	}
	ctrl.endpoint_grants = {}
	ctrl.initialized = false
}

// poll_event reads one ready TRB from Interrupter 0's Event Ring with Acquire
// ordering, validates its TRB type at the border, advances ERDP with EHB, and
// clears IMAN.IP.
@(require_results)
poll_event :: proc "contextless" (ctrl: ^Controller) -> (ev: Trb, ready: bool, refusal: Xhci_Refusal) {
	if ctrl == nil || !ctrl.initialized {
		return {}, false, .Not_Initialized
	}
	slot := &ctrl.event_ring[ctrl.event_dequeue]
	control := intrinsics.atomic_load_explicit(&slot.control, .Acquire)
	if ((control & TRB_CYCLE) != 0) != ctrl.event_cycle {
		return {}, false, .None
	}
	intrinsics.atomic_thread_fence(.Acquire)
	ev = {
		parameter = intrinsics.volatile_load(&slot.parameter),
		status    = intrinsics.volatile_load(&slot.status),
		control   = control,
	}
	if _, type_ok := trb_type_of(ev); !type_ok {
		ctrl.faulted = true
		return {}, false, .Malformed_Event_Trb
	}

	ctrl.event_dequeue += 1
	if ctrl.event_dequeue >= EVENT_RING_TRBS {
		ctrl.event_dequeue = 0
		ctrl.event_cycle = !ctrl.event_cycle
	}
	next_phys := ctrl.event_ring_phys + u64(ctrl.event_dequeue) * size_of(Trb)
	ir_write_64(ctrl, IR_ERDP, next_phys | ERDP_EHB)
	ir_write_32(ctrl, IR_IMAN, IMAN_IP | IMAN_IE)
	ctrl.events_processed += 1
	return ev, true, .None
}

// submit_command enqueues trb onto the Command Ring, rings Host Controller
// Doorbell 0, and waits for the matching Command Completion Event on the Event
// Ring. Refuses surprise unplug, HSE, malformed events, and mismatched TRBs.
@(require_results)
submit_command :: proc "contextless" (ctrl: ^Controller, trb: Trb) -> (comp: Command_Completion, refusal: Xhci_Refusal) {
	if ctrl == nil || !ctrl.initialized {
		return {}, .Not_Initialized
	}
	if ctrl.cmd_enqueue >= CMD_RING_TRBS - 1 {
		// Wrap across the Link TRB and toggle Producer Cycle State.
		link_ctrl := (u32(Trb_Type.Link) << 10) | TRB_TOGGLE_CYCLE
		if ctrl.cmd_cycle {
			link_ctrl |= TRB_CYCLE
		}
		ctrl.cmd_ring[CMD_RING_TRBS - 1] = {
			parameter = ctrl.cmd_ring_phys,
			status    = 0,
			control   = link_ctrl,
		}
		ctrl.cmd_enqueue = 0
		ctrl.cmd_cycle = !ctrl.cmd_cycle
	}

	slot_idx := ctrl.cmd_enqueue
	trb_phys := ctrl.cmd_ring_phys + u64(slot_idx) * size_of(Trb)
	placed := trb
	if ctrl.cmd_cycle {
		placed.control |= TRB_CYCLE
	} else {
		placed.control &~= TRB_CYCLE
	}
	ctrl.cmd_ring[slot_idx] = placed
	ctrl.cmd_enqueue += 1
	ctrl.commands_issued += 1

	ring_doorbell(ctrl, 0, 0)

	for _ in u32(0) ..< ctrl.poll_limit {
		if health := controller_check_health(ctrl); health != .None {
			return {}, health
		}
		ev, ready, poll_ref := poll_event(ctrl)
		if poll_ref != .None {
			return {}, poll_ref
		}
		if !ready {
			intrinsics.cpu_relax()
			continue
		}
		kind, kind_ok := trb_type_of(ev)
		if !kind_ok {
			ctrl.faulted = true
			return {}, .Malformed_Event_Trb
		}
		if kind == .Port_Status_Change_Event {
			continue
		}
		if capture_interrupt_transfer_event(ctrl, ev) {
			continue
		}
		if kind != .Command_Completion_Event {
			ctrl.faulted = true
			return {}, .Malformed_Event_Trb
		}
		code, code_ok := completion_code_of(ev)
		if !code_ok {
			ctrl.faulted = true
			return {}, .Malformed_Event_Trb
		}
		if ev.parameter != trb_phys {
			ctrl.faulted = true
			return {}, .Malformed_Event_Trb
		}
		slot_id := u8((ev.control >> 24) & 0xFF)
		comp = {
			command_trb_phys = ev.parameter,
			code             = code,
			slot_id          = slot_id,
		}
		if code != .Success {
			return comp, .Command_Failed
		}
		return comp, .None
	}
	return {}, .Command_Timeout
}

// command_enable_slot issues an xHCI Enable Slot command and validates that
// the returned slot_id lies strictly within 1..=ctrl.enabled_slots.
@(require_results)
command_enable_slot :: proc "contextless" (ctrl: ^Controller) -> (slot_id: u8, refusal: Xhci_Refusal) {
	trb := Trb{control = u32(Trb_Type.Enable_Slot) << 10}
	comp, ref := submit_command(ctrl, trb)
	if ref != .None {
		return 0, ref
	}
	if comp.slot_id == 0 || comp.slot_id > ctrl.enabled_slots {
		ctrl.faulted = true
		return 0, .Invalid_Slot_Id
	}
	return comp.slot_id, .None
}

// command_disable_slot issues an xHCI Disable Slot command for slot_id.
@(require_results)
command_disable_slot :: proc "contextless" (ctrl: ^Controller, slot_id: u8) -> Xhci_Refusal {
	if ctrl == nil || !ctrl.initialized {
		return .Not_Initialized
	}
	if slot_id == 0 || slot_id > ctrl.enabled_slots {
		return .Invalid_Slot_Id
	}
	trb := Trb{control = (u32(Trb_Type.Disable_Slot) << 10) | (u32(slot_id) << 24)}
	_, ref := submit_command(ctrl, trb)
	return ref
}

@(private = "file")
context_entry_words :: proc "contextless" (base: [^]u8, index: int, size_64: bool) -> [^]u32 {
	stride := size_64 ? 64 : 32
	return ([^]u32)(uintptr(base) + uintptr(index * stride))
}

// prepare_address_device builds the Input Context (Input Control + Slot + EP0),
// initializes the slot's Output Device Context and EP0 Transfer Ring, records
// DCBAA[slot_id], and runs the Address Device command (BSR = 0).
@(require_results)
prepare_address_device :: proc "contextless" (ctrl: ^Controller, managed_idx: int, slot_id: u8, port_id: u8, speed: usb.Speed) -> Xhci_Refusal {
	if managed_idx < 0 || managed_idx >= MAX_MANAGED_DEVICES || slot_id == 0 || slot_id > ctrl.enabled_slots {
		return .Invalid_Slot_Id
	}
	mps := usb.default_ep0_max_packet_size(speed)
	if mps == 0 {
		return .Command_Failed
	}

	slot_dma_off := DMA_OFF_DEVICE_SLOTS + u64(managed_idx) * DMA_STRIDE_DEVICE_SLOT
	out_ctx_virt := ctrl.dma.virt + uintptr(slot_dma_off + DMA_SLOT_OFF_OUT_CTX)
	out_ctx_phys := ctrl.dma.phys + slot_dma_off + DMA_SLOT_OFF_OUT_CTX
	ep0_virt := ctrl.dma.virt + uintptr(slot_dma_off + DMA_SLOT_OFF_EP0_RING)
	ep0_phys := ctrl.dma.phys + slot_dma_off + DMA_SLOT_OFF_EP0_RING

	intrinsics.mem_zero(rawptr(out_ctx_virt), int(DMA_STRIDE_DEVICE_SLOT))
	intrinsics.mem_zero(ctrl.input_ctx, int(PAGE_SIZE))

	ep0_ring := ([^]Trb)(ep0_virt)
	ep0_ring[EP0_RING_TRBS - 1] = {
		parameter = ep0_phys,
		status    = 0,
		control   = (u32(Trb_Type.Link) << 10) | TRB_TOGGLE_CYCLE,
	}

	size_64 := ctrl.caps.context_size_64
	// Index 0: Input Control Context (Add Context Flags: A0=Slot, A1=EP0).
	icc := context_entry_words(ctrl.input_ctx, 0, size_64)
	icc[1] = (1 << 0) | (1 << 1)

	// Index 1: Slot Context (Speed in bits 23:20, Context Entries=1 in bits 31:27,
	// Root Hub Port Number in DW1 bits 23:16).
	slot_ctx := context_entry_words(ctrl.input_ctx, 1, size_64)
	slot_ctx[0] = (u32(speed) << 20) | (u32(1) << 27)
	slot_ctx[1] = u32(port_id) << 16

	// Index 2: EP0 Endpoint Context (CErr=3 bits 2:1, EP Type=4 Control bits 5:3,
	// Max Packet Size bits 31:16, TR Dequeue Pointer | DCS=1 in DW2..DW3,
	// Average TRB Length = 8 in DW4 bits 15:0).
	ep0_ctx := context_entry_words(ctrl.input_ctx, 2, size_64)
	ep0_ctx[1] = (u32(3) << 1) | (u32(4) << 3) | (u32(mps) << 16)
	deq := ep0_phys | 1
	ep0_ctx[2] = u32(deq)
	ep0_ctx[3] = u32(deq >> 32)
	ep0_ctx[4] = 8

	ctrl.dcbaa[slot_id] = out_ctx_phys
	intrinsics.atomic_thread_fence(.Seq_Cst)

	trb := Trb{
		parameter = ctrl.input_ctx_phys,
		status    = 0,
		control   = (u32(Trb_Type.Address_Device) << 10) | (u32(slot_id) << 24),
	}
	_, ref := submit_command(ctrl, trb)
	if ref != .None {
		ctrl.dcbaa[slot_id] = 0
		return ref
	}

	ctrl.slot_rings[managed_idx] = {
		active        = true,
		slot_id       = slot_id,
		port_id       = port_id,
		speed         = speed,
		out_ctx_virt  = ([^]u8)(out_ctx_virt),
		out_ctx_phys  = out_ctx_phys,
		ep0_ring      = ep0_ring,
		ep0_phys      = ep0_phys,
		ep0_enqueue   = 0,
		ep0_cycle     = true,
		intr_ring     = ([^]Trb)(ctrl.dma.virt + uintptr(slot_dma_off + DMA_SLOT_OFF_INTR_RING)),
		intr_phys     = ctrl.dma.phys + slot_dma_off + DMA_SLOT_OFF_INTR_RING,
		intr_buf      = ([^]u8)(ctrl.dma.virt + uintptr(slot_dma_off + DMA_SLOT_OFF_INTR_BUF)),
		intr_buf_phys = ctrl.dma.phys + slot_dma_off + DMA_SLOT_OFF_INTR_BUF,
	}
	return .None
}

@(private = "file")
xhci_interrupt_interval :: proc "contextless" (speed: usb.Speed, b_interval: u8) -> u8 {
	switch speed {
	case .Unknown, .Low, .Full:
		ms := b_interval > 0 ? u32(b_interval) : 10
		uframes := ms * 8
		exp: u8 = 3
		for exp < 10 && (u32(1) << (uint(exp) + 1)) <= uframes {
			exp += 1
		}
		return exp
	case .High, .Super, .Super_Plus:
		if b_interval == 0 {
			return 3
		}
		return min(b_interval - 1, 15)
	}
	return 6
}

@(private = "file")
intr_enqueue_normal_trb :: proc "contextless" (ctrl: ^Controller, sr: ^Device_Ring_State) {
	if !sr.intr_active || sr.intr_ring == nil || sr.intr_buf == nil || sr.intr_mps == 0 {
		return
	}
	if sr.intr_enqueue >= INTR_RING_TRBS - 1 {
		link_ctrl := (u32(Trb_Type.Link) << 10) | TRB_TOGGLE_CYCLE
		if sr.intr_cycle {
			link_ctrl |= TRB_CYCLE
		}
		sr.intr_ring[INTR_RING_TRBS - 1] = {
			parameter = sr.intr_phys,
			status    = 0,
			control   = link_ctrl,
		}
		sr.intr_enqueue = 0
		sr.intr_cycle = !sr.intr_cycle
	}
	intrinsics.mem_zero(sr.intr_buf, int(sr.intr_mps))
	idx := sr.intr_enqueue
	placed := Trb{
		parameter = sr.intr_buf_phys,
		status    = u32(sr.intr_mps),
		control   = (u32(Trb_Type.Normal) << 10) | TRB_IOC | TRB_ISP,
	}
	if sr.intr_cycle {
		placed.control |= TRB_CYCLE
	}
	sr.intr_ring[idx] = placed
	sr.intr_enqueue += 1
	ring_doorbell(ctrl, sr.slot_id, u32(sr.intr_dci))
}

@(private = "file")
capture_interrupt_transfer_event :: proc "contextless" (ctrl: ^Controller, ev: Trb) -> bool {
	kind, kind_ok := trb_type_of(ev)
	if !kind_ok || kind != .Transfer_Event {
		return false
	}
	ev_slot := u8((ev.control >> 24) & 0xFF)
	ev_dci := u8((ev.control >> 16) & 0x1F)
	sr := find_slot_ring(ctrl, ev_slot)
	if sr == nil || !sr.intr_active || sr.intr_dci != ev_dci {
		return false
	}
	code, code_ok := completion_code_of(ev)
	if code_ok && (code == .Success || code == .Short_Packet) {
		residual := ev.status & 0x00FF_FFFF
		actual := u32(sr.intr_mps)
		if residual <= actual {
			actual -= residual
		} else {
			actual = 0
		}
		capped := min(actual, u32(usb.INLINE_TRANSFER_BYTES))
		if capped > 0 {
			copy(sr.intr_report_data[:capped], sr.intr_buf[:capped])
		}
		sr.intr_report_len = capped
		sr.intr_report_ready = true
		intr_enqueue_normal_trb(ctrl, sr)
	}
	return true
}

// drain_events drains all ready Event Ring TRBs without blocking, capturing
// any completed asynchronous Interrupt-IN transfers into their slot buffers.
@(require_results)
drain_events :: proc "contextless" (ctrl: ^Controller) -> Xhci_Refusal {
	if ctrl == nil || !ctrl.initialized {
		return .Not_Initialized
	}
	for {
		ev, ready, poll_ref := poll_event(ctrl)
		if poll_ref != .None {
			return poll_ref
		}
		if !ready {
			return .None
		}
		_ = capture_interrupt_transfer_event(ctrl, ev)
	}
}

@(private = "file")
ep0_enqueue_trb :: proc "contextless" (ring_state: ^Device_Ring_State, trb: Trb) -> u64 {
	if ring_state.ep0_enqueue >= EP0_RING_TRBS - 1 {
		link_ctrl := (u32(Trb_Type.Link) << 10) | TRB_TOGGLE_CYCLE
		if ring_state.ep0_cycle {
			link_ctrl |= TRB_CYCLE
		}
		ring_state.ep0_ring[EP0_RING_TRBS - 1] = {
			parameter = ring_state.ep0_phys,
			status    = 0,
			control   = link_ctrl,
		}
		ring_state.ep0_enqueue = 0
		ring_state.ep0_cycle = !ring_state.ep0_cycle
	}
	idx := ring_state.ep0_enqueue
	trb_phys := ring_state.ep0_phys + u64(idx) * size_of(Trb)
	placed := trb
	if ring_state.ep0_cycle {
		placed.control |= TRB_CYCLE
	} else {
		placed.control &~= TRB_CYCLE
	}
	ring_state.ep0_ring[idx] = placed
	ring_state.ep0_enqueue += 1
	return trb_phys
}

@(private = "file")
find_slot_ring :: proc "contextless" (ctrl: ^Controller, slot_id: u8) -> ^Device_Ring_State {
	if slot_id == 0 {
		return nil
	}
	for &sr in ctrl.slot_rings {
		if sr.active && sr.slot_id == slot_id {
			return &sr
		}
	}
	return nil
}

// control_transfer_raw executes an EP0 Setup -> optional Data -> Status TRB
// sequence on slot_id and waits for the Transfer Event completion.
@(require_results)
control_transfer_raw :: proc "contextless" (
	ctrl: ^Controller,
	slot_id: u8,
	setup: usb.Setup_Packet,
	data_buf: []u8,
) -> (transferred: u32, refusal: Xhci_Refusal) {
	if ctrl == nil || !ctrl.initialized {
		return 0, .Not_Initialized
	}
	sr := find_slot_ring(ctrl, slot_id)
	if sr == nil {
		return 0, .Invalid_Slot_Id
	}
	if u32(setup.length) > usb.MAX_CONTROL_TRANSFER_BYTES || int(setup.length) > len(data_buf) {
		return 0, .Transfer_Too_Large
	}

	dir_in := (setup.request_type & 0x80) != 0
	has_data := setup.length > 0
	if has_data && !dir_in {
		copy(ctrl.ctrl_buf[:setup.length], data_buf[:setup.length])
	} else if has_data {
		intrinsics.mem_zero(ctrl.ctrl_buf, int(setup.length))
	}

	trt := TRB_TRT_NO_DATA
	if has_data {
		trt = dir_in ? TRB_TRT_IN_DATA : TRB_TRT_OUT_DATA
	}
	// 1. Setup Stage TRB (immediate 8-byte setup packet).
	_ = ep0_enqueue_trb(sr, Trb{
		parameter = usb.setup_packet_to_u64(setup),
		status    = u32(usb.SETUP_PACKET_BYTES),
		control   = (u32(Trb_Type.Setup_Stage) << 10) | TRB_IDT | trt,
	})

	// 2. Optional Data Stage TRB.
	if has_data {
		data_ctrl := u32(Trb_Type.Data_Stage) << 10
		if dir_in {
			data_ctrl |= TRB_DIR_IN
		}
		_ = ep0_enqueue_trb(sr, Trb{
			parameter = ctrl.ctrl_buf_phys,
			status    = u32(setup.length),
			control   = data_ctrl,
		})
	}

	// 3. Status Stage TRB (direction opposite to Data stage, or IN when no data).
	status_ctrl := (u32(Trb_Type.Status_Stage) << 10) | TRB_IOC
	if !has_data || !dir_in {
		status_ctrl |= TRB_DIR_IN
	}
	status_trb_phys := ep0_enqueue_trb(sr, Trb{
		parameter = 0,
		status    = 0,
		control   = status_ctrl,
	})

	ring_doorbell(ctrl, slot_id, u32(usb.EP0_DCI))

	for _ in u32(0) ..< ctrl.poll_limit {
		if health := controller_check_health(ctrl); health != .None {
			return 0, health
		}
		ev, ready, poll_ref := poll_event(ctrl)
		if poll_ref != .None {
			return 0, poll_ref
		}
		if !ready {
			intrinsics.cpu_relax()
			continue
		}
		kind, kind_ok := trb_type_of(ev)
		if !kind_ok {
			ctrl.faulted = true
			return 0, .Malformed_Event_Trb
		}
		if kind == .Port_Status_Change_Event {
			continue
		}
		if capture_interrupt_transfer_event(ctrl, ev) {
			continue
		}
		if kind != .Transfer_Event {
			ctrl.faulted = true
			return 0, .Malformed_Event_Trb
		}
		code, code_ok := completion_code_of(ev)
		if !code_ok {
			ctrl.faulted = true
			return 0, .Malformed_Event_Trb
		}
		ev_slot := u8((ev.control >> 24) & 0xFF)
		if ev_slot != slot_id {
			ctrl.faulted = true
			return 0, .Invalid_Slot_Id
		}
		if code != .Success && code != .Short_Packet {
			return 0, .Transfer_Failed
		}
		// If Data Stage completed short, keep draining until Status Stage TRB completes,
		// or accept direct Status Stage completion.
		if ev.parameter == status_trb_phys || !has_data {
			residual := ev.status & 0x00FF_FFFF
			actual := u32(setup.length)
			if ev.parameter != status_trb_phys && residual <= actual {
				actual -= residual
			}
			if has_data && dir_in && actual > 0 {
				copy(data_buf[:actual], ctrl.ctrl_buf[:actual])
			}
			return actual, .None
		}
	}
	return 0, .Transfer_Timeout
}

// control_transfer_granted executes an EP0 control transfer strictly authorized
// by a per-USB-device Device_Endpoint_Grant token, refusing cross-device or
// ungranted endpoint accesses before touching the hardware ring.
@(require_results)
control_transfer_granted :: proc "contextless" (
	ctrl: ^Controller,
	token: u64,
	slot_id: u8,
	setup: usb.Setup_Packet,
	data_buf: []u8,
) -> (transferred: u32, refusal: Xhci_Refusal) {
	if ctrl == nil || !ctrl.initialized {
		return 0, .Not_Initialized
	}
	grant, found := usb.endpoint_grant_find(&ctrl.endpoint_grants, token)
	if !found {
		return 0, .Endpoint_Access_Refused
	}
	if access := usb.endpoint_access_allowed(grant, token, slot_id, usb.EP0_DCI, u32(setup.length)); access != .None {
		return 0, .Endpoint_Access_Refused
	}
	return control_transfer_raw(ctrl, grant.slot_id, setup, data_buf)
}

// configure_interrupt_in_granted configures an Interrupt-IN endpoint on
// slot_id strictly authorized by a Device_Endpoint_Grant token, runs xHCI
// Configure Endpoint, and arms the first Normal TRB non-blockingly.
@(require_results)
configure_interrupt_in_granted :: proc "contextless" (
	ctrl: ^Controller,
	token: u64,
	slot_id: u8,
	dci: u8,
	max_packet_size: u16,
	interval: u8,
) -> Xhci_Refusal {
	if ctrl == nil || !ctrl.initialized {
		return .Not_Initialized
	}
	// Interrupt-IN endpoints are odd DCIs in 3..31.
	if dci < 3 || (dci & 1) == 0 || max_packet_size == 0 || u32(max_packet_size) > INTR_BUF_BYTES {
		return .Endpoint_Access_Refused
	}
	grant, found := usb.endpoint_grant_find(&ctrl.endpoint_grants, token)
	if !found {
		return .Endpoint_Access_Refused
	}
	if access := usb.endpoint_access_allowed(grant, token, slot_id, dci, u32(max_packet_size)); access != .None {
		return .Endpoint_Access_Refused
	}
	sr := find_slot_ring(ctrl, grant.slot_id)
	if sr == nil || sr.intr_ring == nil || sr.intr_buf == nil {
		return .Invalid_Slot_Id
	}

	intrinsics.mem_zero(sr.intr_ring, int(INTR_RING_TRBS) * size_of(Trb))
	sr.intr_ring[INTR_RING_TRBS - 1] = {
		parameter = sr.intr_phys,
		status    = 0,
		control   = (u32(Trb_Type.Link) << 10) | TRB_TOGGLE_CYCLE,
	}

	intrinsics.mem_zero(ctrl.input_ctx, int(PAGE_SIZE))
	size_64 := ctrl.caps.context_size_64

	// Input Control Context: Add Slot Context (bit 0) and the granted Interrupt-IN DCI.
	icc := context_entry_words(ctrl.input_ctx, 0, size_64)
	icc[1] = (u32(1) << 0) | (u32(1) << uint(dci))

	// Copy Slot Context fields DW0..DW2 from Output Device Context (DW3 is
	// hardware-owned and must be zero in Configure Endpoint Input Context).
	slot_in := context_entry_words(ctrl.input_ctx, 1, size_64)
	if sr.out_ctx_virt != nil {
		slot_out := context_entry_words(sr.out_ctx_virt, 0, size_64)
		slot_in[0] = slot_out[0]
		slot_in[1] = slot_out[1]
		slot_in[2] = slot_out[2]
		slot_in[3] = 0
	}
	cur_entries := (slot_in[0] >> 27) & 0x1F
	new_entries := max(cur_entries, u32(dci))
	if slot_in[0] == 0 {
		slot_in[0] = (u32(sr.speed) << 20) | (new_entries << 27)
		slot_in[1] = u32(sr.port_id) << 16
	} else {
		slot_in[0] = (slot_in[0] &~ (u32(0x1F) << 27)) | (new_entries << 27)
	}

	// Endpoint Context at Input Context index dci + 1: EP Type = 7 (Interrupt IN), CErr = 3.
	ep_ctx := context_entry_words(ctrl.input_ctx, int(dci) + 1, size_64)
	ep_ctx[0] = u32(xhci_interrupt_interval(sr.speed, interval)) << 16
	ep_ctx[1] = (u32(3) << 1) | (u32(7) << 3) | (u32(max_packet_size) << 16)
	deq := sr.intr_phys | 1
	ep_ctx[2] = u32(deq)
	ep_ctx[3] = u32(deq >> 32)
	ep_ctx[4] = u32(max_packet_size) | (u32(max_packet_size) << 16)

	intrinsics.atomic_thread_fence(.Seq_Cst)
	trb := Trb{
		parameter = ctrl.input_ctx_phys,
		status    = 0,
		control   = (u32(Trb_Type.Configure_Endpoint) << 10) | (u32(grant.slot_id) << 24),
	}
	if _, ref := submit_command(ctrl, trb); ref != .None {
		return ref
	}

	sr.intr_active = true
	sr.intr_dci = dci
	sr.intr_mps = max_packet_size
	sr.intr_enqueue = 0
	sr.intr_cycle = true
	sr.intr_report_ready = false
	sr.intr_report_len = 0
	intr_enqueue_normal_trb(ctrl, sr)
	return .None
}

// poll_interrupt_in_granted performs a non-blocking read of one pending
// Interrupt-IN report authorized strictly by token, slot_id, and dci.
@(require_results)
poll_interrupt_in_granted :: proc "contextless" (
	ctrl: ^Controller,
	token: u64,
	slot_id: u8,
	dci: u8,
	out_buf: []u8,
) -> (received: u32, ready: bool, refusal: Xhci_Refusal) {
	if ctrl == nil || !ctrl.initialized {
		return 0, false, .Not_Initialized
	}
	grant, found := usb.endpoint_grant_find(&ctrl.endpoint_grants, token)
	if !found {
		return 0, false, .Endpoint_Access_Refused
	}
	check_len := u32(min(len(out_buf), usb.INLINE_TRANSFER_BYTES))
	if access := usb.endpoint_access_allowed(grant, token, slot_id, dci, check_len); access != .None {
		return 0, false, .Endpoint_Access_Refused
	}
	if drain_ref := drain_events(ctrl); drain_ref != .None {
		return 0, false, drain_ref
	}
	sr := find_slot_ring(ctrl, grant.slot_id)
	if sr == nil || !sr.intr_active || sr.intr_dci != dci {
		return 0, false, .Endpoint_Access_Refused
	}
	if !sr.intr_report_ready {
		return 0, false, .None
	}
	n := min(sr.intr_report_len, u32(len(out_buf)))
	if n > 0 {
		copy(out_buf[:n], sr.intr_report_data[:n])
	}
	sr.intr_report_ready = false
	sr.intr_report_len = 0
	return n, true, .None
}

// port_reset_and_enable resets a connected root hub port when it is not yet
// enabled (USB 2.0 ports start disabled until PR completes; USB 3.0 ports enter
// U0/PED directly after connection). Preserves PP and avoids unintended RW1CS clears.
@(require_results)
port_reset_and_enable :: proc "contextless" (ctrl: ^Controller, port_id: u8) -> (speed: usb.Speed, connected: bool, refusal: Xhci_Refusal) {
	off := portsc_offset(port_id)
	portsc := op_read_32(ctrl, off)
	if driver_harness.is_surprise_unplug_32(portsc) {
		return .Unknown, false, .Surprise_Unplug
	}
	if (portsc & PORTSC_CCS) == 0 {
		return .Unknown, false, .None
	}
	// Reset port if not yet enabled (standard USB 2.0 connect flow).
	if (portsc & PORTSC_PED) == 0 {
		write_val := (portsc &~ PORTSC_RW1CS_MASK) | PORTSC_PR
		op_write_32(ctrl, off, write_val)
		reset_done := false
		for _ in u32(0) ..< ctrl.poll_limit {
			cur := op_read_32(ctrl, off)
			if driver_harness.is_surprise_unplug_32(cur) {
				return .Unknown, false, .Surprise_Unplug
			}
			if (cur & PORTSC_PR) == 0 && (cur & PORTSC_PED) != 0 {
				// Clear PRC and CSC status change bits without disabling PED.
				op_write_32(ctrl, off, (cur &~ PORTSC_RW1CS_MASK) | PORTSC_PRC | PORTSC_CSC)
				portsc = cur
				reset_done = true
				break
			}
			intrinsics.cpu_relax()
		}
		if !reset_done {
			return .Unknown, true, .Port_Reset_Timeout
		}
	}
	psiv := u8((portsc >> PORTSC_SPEED_SHIFT) & PORTSC_SPEED_MASK)
	spd, spd_ok := usb.speed_from_psiv(psiv)
	if !spd_ok {
		return .Unknown, true, .Port_Reset_Timeout
	}
	return spd, true, .None
}

// enumerate_ports scans all root hub ports, resets connected ports, allocates
// xHCI slots, addresses each USB device, fetches its 18-byte Device Descriptor
// over EP0, and registers the enumerated device for isolated per-device grants.
@(require_results)
enumerate_ports :: proc "contextless" (ctrl: ^Controller) -> (enumerated: u32, refusal: Xhci_Refusal) {
	if ctrl == nil || !ctrl.initialized {
		return 0, .Not_Initialized
	}
	ctrl.device_count = 0
	for port_id := u8(1); port_id <= ctrl.caps.max_ports; port_id += 1 {
		if int(ctrl.device_count) >= MAX_MANAGED_DEVICES {
			break
		}
		speed, connected, port_ref := port_reset_and_enable(ctrl, port_id)
		if port_ref == .Surprise_Unplug {
			return ctrl.device_count, .Surprise_Unplug
		}
		if !connected || port_ref != .None {
			continue
		}
		slot_id, slot_ref := command_enable_slot(ctrl)
		if slot_ref != .None {
			if slot_ref == .Surprise_Unplug || slot_ref == .Host_System_Error || slot_ref == .Malformed_Event_Trb || slot_ref == .Invalid_Slot_Id {
				return ctrl.device_count, slot_ref
			}
			continue
		}
		managed_idx := int(ctrl.device_count)
		addr_ref := prepare_address_device(ctrl, managed_idx, slot_id, port_id, speed)
		if addr_ref != .None {
			_ = command_disable_slot(ctrl, slot_id)
			if addr_ref == .Surprise_Unplug || addr_ref == .Host_System_Error || addr_ref == .Malformed_Event_Trb {
				return ctrl.device_count, addr_ref
			}
			continue
		}

		// Read 18-byte USB Device Descriptor over EP0.
		desc_buf: [usb.DEVICE_DESCRIPTOR_BYTES]u8
		setup := usb.setup_get_device_descriptor(usb.DEVICE_DESCRIPTOR_BYTES)
		got_bytes, xfer_ref := control_transfer_raw(ctrl, slot_id, setup, desc_buf[:])
		desc: usb.Device_Descriptor
		if xfer_ref == .None && got_bytes >= usb.DEVICE_DESCRIPTOR_BYTES {
			parsed, parse_ref := usb.parse_device_descriptor(desc_buf[:])
			if parse_ref == .None {
				desc = parsed
			}
		} else if xfer_ref == .Surprise_Unplug || xfer_ref == .Host_System_Error || xfer_ref == .Malformed_Event_Trb {
			return ctrl.device_count, xfer_ref
		}

		// Read Configuration Descriptor tree over EP0 to discover interface
		// class/subclass/protocol and device endpoints for scoped grants.
		cfg_val: u8
		iface: usb.Interface_Descriptor
		endpoints: [usb.MAX_ENDPOINTS_PER_DEVICE]usb.Endpoint_Descriptor
		ep_cnt: u8
		cfg_hdr_buf: [usb.CONFIGURATION_DESCRIPTOR_BYTES]u8
		cfg_hdr_setup := usb.setup_get_configuration_descriptor(0, usb.CONFIGURATION_DESCRIPTOR_BYTES)
		cfg_hdr_got, cfg_hdr_ref := control_transfer_raw(ctrl, slot_id, cfg_hdr_setup, cfg_hdr_buf[:])
		if cfg_hdr_ref == .Surprise_Unplug || cfg_hdr_ref == .Host_System_Error || cfg_hdr_ref == .Malformed_Event_Trb {
			return ctrl.device_count, cfg_hdr_ref
		}
		if cfg_hdr_ref == .None && cfg_hdr_got >= usb.CONFIGURATION_DESCRIPTOR_BYTES {
			hdr, hdr_ref := usb.parse_configuration_descriptor(cfg_hdr_buf[:])
			if hdr_ref == .None {
				fetch_len := min(hdr.total_length, usb.MAX_CONFIG_DESCRIPTOR_BYTES)
				cfg_full_buf: [usb.MAX_CONFIG_DESCRIPTOR_BYTES]u8
				cfg_full_setup := usb.setup_get_configuration_descriptor(0, fetch_len)
				cfg_full_got, cfg_full_ref := control_transfer_raw(ctrl, slot_id, cfg_full_setup, cfg_full_buf[:fetch_len])
				if cfg_full_ref == .Surprise_Unplug || cfg_full_ref == .Host_System_Error || cfg_full_ref == .Malformed_Event_Trb {
					return ctrl.device_count, cfg_full_ref
				}
				if cfg_full_ref == .None && cfg_full_got >= usb.CONFIGURATION_DESCRIPTOR_BYTES {
					parsed_cfg, parsed_iface, has_iface, parsed_ep_cnt, tree_ref := usb.parse_configuration_tree(cfg_full_buf[:cfg_full_got], &endpoints)
					if tree_ref == .None {
						cfg_val = parsed_cfg.configuration_value
						if has_iface {
							iface = parsed_iface
						}
						ep_cnt = parsed_ep_cnt
					}
				}
			}
		}

		ctrl.devices[managed_idx] = {
			active              = true,
			slot_id             = slot_id,
			port_id             = port_id,
			speed               = speed,
			descriptor          = desc,
			configuration_value = cfg_val,
			interface_number    = iface.interface_number,
			interface_class     = iface.interface_class,
			interface_subclass  = iface.interface_subclass,
			interface_protocol  = iface.interface_protocol,
			endpoints           = endpoints,
			endpoint_cnt        = ep_cnt,
		}
		ctrl.device_count += 1
	}
	return ctrl.device_count, .None
}
