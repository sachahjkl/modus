// Pure freestanding Intel IGC (I225-V), IGB (82576), and e1000e (82574L)
// Ethernet controller hardware state machine over driver:driver_harness
// (src/md/features/device_services.md).
//
// Allocates no memory and calls no kernel operation.
package igc

import "base:intrinsics"
import "driver:driver_harness"
import "driver:pci"
import "modus:contract/byte_order"

// Format property: PCI class/subclass/prog-if identifying an Ethernet controller.
PCI_OFFSET_PROG_IF :: 0x09
PCI_OFFSET_SUBCLASS :: 0x0A
PCI_OFFSET_CLASS_CODE :: 0x0B
PCI_CLASS_NETWORK :: u8(0x02)
PCI_SUBCLASS_ETHERNET :: u8(0x00)
PCI_PROG_IF_ETHERNET :: u8(0x00)

// Format property: minimum BAR0 register window sizes required for each
// controller family so all accessed MMIO registers stay strictly in bounds.
MIN_BAR0_BYTES_IGB_IGC :: u64(0x10000) // Covers TX queue 0 registers up to 0xE028.
MIN_BAR0_BYTES_E1000E :: u64(0x6000)   // Covers RAL0/RAH0 at 0x5400..0x5407.

// Format property: 4 KiB DMA page size and minimum 2 DMA pages (page 0 TX ring,
// page 1 RX ring).
PAGE_SIZE :: u64(4096)
MIN_DMA_PAGES :: u64(2)

// Plan value: power-of-two TX and RX descriptor ring size (64 * 16B = 1024B,
// 128-byte aligned as required by Intel RDLEN/TDLEN hardware).
RING_SIZE :: u16(64)
RING_MASK :: u16(RING_SIZE - 1)
#assert((RING_SIZE & RING_MASK) == 0)
#assert((u32(RING_SIZE) * 16) % 128 == 0)
#assert(u64(RING_SIZE) * 16 <= PAGE_SIZE)

// Format property: Ethernet frame bounds without FCS and fixed 2048-byte
// hardware receive buffer size programmed into RCTL / SRRCTL.
MIN_FRAME_BYTES :: u16(14)
MAX_FRAME_BYTES :: u16(1514)
RX_BUFFER_BYTES :: u16(2048)

// Plan value: bounded register poll iterations waiting for CTRL.RST or queue
// enable acknowledgement so a hung controller stops cleanly.
DEFAULT_POLL_LIMIT :: u32(1_000_000)

// Format property: common Intel Ethernet BAR0 register offsets.
REG_CTRL :: u64(0x0000)
REG_STATUS :: u64(0x0008)
REG_EECD :: u64(0x0010)
REG_CTRL_EXT :: u64(0x0018)
REG_MDIC :: u64(0x0020)
REG_RCTL :: u64(0x0100)
REG_TCTL :: u64(0x0400)
REG_RAL0 :: u64(0x5400)
REG_RAH0 :: u64(0x5404)

// Format property: IGB (82576) and IGC (I225-V) interrupt and Queue 0 offsets.
REG_IGB_ICR :: u64(0x1500)
REG_IGB_IMS :: u64(0x1508)
REG_IGB_IMC :: u64(0x150C)
REG_IGB_GPIE :: u64(0x1514)
REG_IGB_EIMS :: u64(0x1524)
REG_IGB_EIMC :: u64(0x1528)
REG_IGB_EICR :: u64(0x1580)
REG_IGB_IVAR0 :: u64(0x1700)
REG_IGB_IVAR_MISC :: u64(0x1740)
REG_IGB_RDBAL0 :: u64(0xC000)
REG_IGB_RDBAH0 :: u64(0xC004)
REG_IGB_RDLEN0 :: u64(0xC008)
REG_IGB_SRRCTL0 :: u64(0xC00C)
REG_IGB_RDH0 :: u64(0xC010)
REG_IGB_RDT0 :: u64(0xC018)
REG_IGB_RXDCTL0 :: u64(0xC028)
REG_IGB_TDBAL0 :: u64(0xE000)
REG_IGB_TDBAH0 :: u64(0xE004)
REG_IGB_TDLEN0 :: u64(0xE008)
REG_IGB_TDH0 :: u64(0xE010)
REG_IGB_TDT0 :: u64(0xE018)
REG_IGB_TXDCTL0 :: u64(0xE028)

// Format property: e1000e (82574L) interrupt and Queue 0 offsets.
REG_E1000E_ICR :: u64(0x00C0)
REG_E1000E_IMS :: u64(0x00D0)
REG_E1000E_IMC :: u64(0x00D8)
REG_E1000E_IVAR :: u64(0x00E4)
REG_E1000E_RDBAL0 :: u64(0x2800)
REG_E1000E_RDBAH0 :: u64(0x2804)
REG_E1000E_RDLEN0 :: u64(0x2808)
REG_E1000E_RDH0 :: u64(0x2810)
REG_E1000E_RDT0 :: u64(0x2818)
REG_E1000E_RXDCTL0 :: u64(0x2828)
REG_E1000E_TDBAL0 :: u64(0x3800)
REG_E1000E_TDBAH0 :: u64(0x3804)
REG_E1000E_TDLEN0 :: u64(0x3808)
REG_E1000E_TDH0 :: u64(0x3810)
REG_E1000E_TDT0 :: u64(0x3818)
REG_E1000E_TXDCTL0 :: u64(0x3828)

// Format property: CTRL, STATUS, CTRL_EXT, RCTL, TCTL, SRRCTL, and queue bits.
CTRL_FD :: u32(1 << 0)
CTRL_SLU :: u32(1 << 6)
CTRL_RST :: u32(1 << 26)
CTRL_EXT_DRV_LOAD :: u32(1 << 28)

// Format property: MDIC (MDI Control, offset 0x0020) and IEEE 802.3 Clause 22
// PHY BMCR (register 0) bits for copper PHY autonegotiation restart.
MDIC_PHY_ADDR_1 :: u32(1 << 21)
MDIC_OP_WRITE :: u32(1 << 26)
MII_BMCR_SPEED_1000 :: u32(1 << 6)
MII_BMCR_FULL_DUPLEX :: u32(1 << 8)
MII_BMCR_RESTART_AUTONEG :: u32(1 << 9)
MII_BMCR_ENABLE_AUTONEG :: u32(1 << 12)
MDIC_RESTART_PHY_AUTONEG :: u32(MDIC_OP_WRITE | MDIC_PHY_ADDR_1 | MII_BMCR_ENABLE_AUTONEG | MII_BMCR_RESTART_AUTONEG | MII_BMCR_FULL_DUPLEX | MII_BMCR_SPEED_1000)

STATUS_FD :: u32(1 << 0)
STATUS_LU :: u32(1 << 1)
STATUS_SPEED_SHIFT :: u32(6)
STATUS_SPEED_MASK :: u32(0x03)

RCTL_EN :: u32(1 << 1)
RCTL_BAM :: u32(1 << 15)
RCTL_BSIZE_2048 :: u32(0 << 16)
RCTL_SECRC :: u32(1 << 26)

TCTL_EN :: u32(1 << 1)
TCTL_PSP :: u32(1 << 3)
TCTL_CT_DEFAULT :: u32(0x0F << 4)
TCTL_COLD_FD :: u32(0x40 << 12)

SRRCTL_BSIZEPACKET_2K :: u32(2)
SRRCTL_DESCTYPE_ADV_ONEBUF :: u32(1 << 25)
SRRCTL_DROP_EN :: u32(1 << 31)

RXDCTL_ENABLE :: u32(1 << 25)
TXDCTL_ENABLE :: u32(1 << 25)

GPIE_MSIX_MODE :: u32(1 << 4)
GPIE_PBA :: u32(1 << 31)

// Format property: IVAR mappings binding RXQ0, TXQ0, and Other causes to MSI-X vector 0.
IGB_IVAR0_Q0_VEC0 :: u32(0x0000_8080)
IGB_IVAR_MISC_VEC0 :: u32(0x0000_8000)
E1000E_IVAR_VEC0 :: u32((0x08 << 0) | (0x08 << 8) | (0x08 << 16) | (1 << 31))

// Format property: interrupt mask bits for TX completion, link change, and RX.
IMS_TXDW :: u32(1 << 0)
IMS_LSC :: u32(1 << 2)
IMS_RXDMT0 :: u32(1 << 4)
IMS_RXO :: u32(1 << 6)
IMS_RXT0 :: u32(1 << 7)
IMS_E1000E_RXQ0 :: u32(1 << 20)
IMS_E1000E_TXQ0 :: u32(1 << 22)
IMS_E1000E_OTHER :: u32(1 << 24)
IMS_IGB_ENABLE :: u32(IMS_TXDW | IMS_LSC | IMS_RXDMT0 | IMS_RXO | IMS_RXT0)
IMS_E1000E_ENABLE :: u32(IMS_IGB_ENABLE | IMS_E1000E_RXQ0 | IMS_E1000E_TXQ0 | IMS_E1000E_OTHER)

// Format property: legacy 16-byte TX and RX descriptor command and status flags.
TX_CMD_EOP :: u8(1 << 0)
TX_CMD_IFCS :: u8(1 << 1)
TX_CMD_RS :: u8(1 << 3)
TX_STATUS_DD :: u8(1 << 0)

RX_STATUS_DD :: u8(1 << 0)
RX_STATUS_EOP :: u8(1 << 1)

// Closed set of supported Intel Ethernet PCI controller families.
Controller_Variant :: enum u8 {
	None          = 0,
	I225_Igc      = 1, // Intel I225-V 2.5GbE (8086:15F3).
	I82576_Igb    = 2, // Intel 82576 GbE (8086:10C9, QEMU igb).
	I82574_E1000e = 3, // Intel 82574L GbE (8086:10D3, QEMU e1000e).
}

// Closed set of refusals returned by the Intel Ethernet hardware state machine.
Refusal :: enum u8 {
	None                 = 0,
	Bad_Argument         = 1,
	Bad_Bar              = 2,
	Bad_Dma              = 3,
	Not_Initialized      = 4,
	Surprise_Unplug      = 5,
	Reset_Timeout        = 6,
	Queue_Enable_Timeout = 7,
	Invalid_Mac_Address  = 8,
	Ring_Full            = 9,
	Frame_Too_Small      = 10,
	Frame_Too_Large      = 11,
	Buffer_Too_Small     = 12,
	Rx_Hardware_Error    = 13,
	Link_Down            = 14,
}

// Format property: 16-byte little-endian legacy Transmit Descriptor layout.
Tx_Descriptor :: struct {
	buffer_addr: u64,
	length:      u16,
	cso:         u8,
	cmd:         u8,
	status:      u8,
	css:         u8,
	special:     u16,
}

#assert(size_of(Tx_Descriptor) == 16)
#assert(offset_of(Tx_Descriptor, buffer_addr) == 0)
#assert(offset_of(Tx_Descriptor, length) == 8)
#assert(offset_of(Tx_Descriptor, cmd) == 11)
#assert(offset_of(Tx_Descriptor, status) == 12)

// Format property: 16-byte little-endian legacy Receive Descriptor layout.
Rx_Descriptor :: struct {
	buffer_addr: u64,
	length:      u16,
	checksum:    u16,
	status:      u8,
	errors:      u8,
	special:     u16,
}

#assert(size_of(Rx_Descriptor) == 16)
#assert(offset_of(Rx_Descriptor, buffer_addr) == 0)
#assert(offset_of(Rx_Descriptor, length) == 8)
#assert(offset_of(Rx_Descriptor, status) == 12)
#assert(offset_of(Rx_Descriptor, errors) == 13)

// Format property: 16-byte little-endian Advanced Receive Descriptor write-back
// layout used by Intel I225-V (igc) and 82576 (igb) with SRRCTL.DESCTYPE = 001b.
Adv_Rx_Descriptor_Wb :: struct {
	lower:        u64,
	status_error: u32,
	length:       u16,
	vlan:         u16,
}

#assert(size_of(Adv_Rx_Descriptor_Wb) == 16)
#assert(offset_of(Adv_Rx_Descriptor_Wb, status_error) == 8)
#assert(offset_of(Adv_Rx_Descriptor_Wb, length) == 12)

// Variant-specific register offsets resolved once at controller startup.
Register_Map :: struct {
	icr:                u64,
	ims:                u64,
	imc:                u64,
	gpie:               u64,
	eims:               u64,
	eimc:               u64,
	eicr:               u64,
	ivar0:              u64,
	ivar_misc:          u64,
	rdbal:              u64,
	rdbah:              u64,
	rdlen:              u64,
	srrctl:             u64,
	rdh:                u64,
	rdt:                u64,
	rxdctl:             u64,
	tdbal:              u64,
	tdbah:              u64,
	tdlen:              u64,
	tdh:                u64,
	tdt:                u64,
	txdctl:             u64,
	min_bar_bytes:      u64,
	has_extended_irq:   bool,
	has_srrctl:         bool,
	needs_queue_enable: bool,
}

// Link status decoded from the controller STATUS register.
Link_Status :: struct {
	up:          bool,
	full_duplex: bool,
	speed_mbps:  u32,
}

// One completed receive descriptor reported by poll_receive_frame.
Rx_Frame_Info :: struct {
	desc_index: u16,
	length:     u16,
	status:     u8,
	errors:     u8,
}

// Pure freestanding state machine for one Intel IGC/IGB/e1000e Ethernet NIC.
Controller :: struct {
	initialized:   bool,
	running:       bool,
	faulted:       bool,
	variant:       Controller_Variant,
	regs:          Register_Map,
	io:            driver_harness.Register_IO,
	bar_size:      u64,
	poll_limit:    u32,
	mac:           [6]u8,
	link:          Link_Status,

	tx_ring:       [^]Tx_Descriptor,
	tx_ring_phys:  u64,
	tx_head:       u16, // Next descriptor index to reclaim.
	tx_tail:       u16, // Next descriptor index to populate.
	tx_in_flight:  u16, // Number of active TX descriptors in flight.
	tx_desc_is_eop: [RING_SIZE]bool,

	rx_ring:       [^]Rx_Descriptor,
	rx_ring_phys:  u64,
	rx_head:       u16, // Next descriptor index expected from hardware.
	rx_tail:       u16, // Next descriptor index to post a free buffer to.
	rx_posted:     u16, // Number of posted RX buffers awaiting packets.
}

// register_map_for returns the BAR0 register offset map for variant.
@(require_results)
register_map_for :: proc "contextless" (variant: Controller_Variant) -> (regs: Register_Map, ok: bool) {
	switch variant {
	case .None:
		return {}, false
	case .I225_Igc, .I82576_Igb:
		return {
			icr                = REG_IGB_ICR,
			ims                = REG_IGB_IMS,
			imc                = REG_IGB_IMC,
			gpie               = REG_IGB_GPIE,
			eims               = REG_IGB_EIMS,
			eimc               = REG_IGB_EIMC,
			eicr               = REG_IGB_EICR,
			ivar0              = REG_IGB_IVAR0,
			ivar_misc          = REG_IGB_IVAR_MISC,
			rdbal              = REG_IGB_RDBAL0,
			rdbah              = REG_IGB_RDBAH0,
			rdlen              = REG_IGB_RDLEN0,
			srrctl             = REG_IGB_SRRCTL0,
			rdh                = REG_IGB_RDH0,
			rdt                = REG_IGB_RDT0,
			rxdctl             = REG_IGB_RXDCTL0,
			tdbal              = REG_IGB_TDBAL0,
			tdbah              = REG_IGB_TDBAH0,
			tdlen              = REG_IGB_TDLEN0,
			tdh                = REG_IGB_TDH0,
			tdt                = REG_IGB_TDT0,
			txdctl             = REG_IGB_TXDCTL0,
			min_bar_bytes      = MIN_BAR0_BYTES_IGB_IGC,
			has_extended_irq   = true,
			has_srrctl         = true,
			needs_queue_enable = true,
		}, true
	case .I82574_E1000e:
		return {
			icr                = REG_E1000E_ICR,
			ims                = REG_E1000E_IMS,
			imc                = REG_E1000E_IMC,
			ivar0              = REG_E1000E_IVAR,
			rdbal              = REG_E1000E_RDBAL0,
			rdbah              = REG_E1000E_RDBAH0,
			rdlen              = REG_E1000E_RDLEN0,
			rdh                = REG_E1000E_RDH0,
			rdt                = REG_E1000E_RDT0,
			rxdctl             = REG_E1000E_RXDCTL0,
			tdbal              = REG_E1000E_TDBAL0,
			tdbah              = REG_E1000E_TDBAH0,
			tdlen              = REG_E1000E_TDLEN0,
			tdh                = REG_E1000E_TDH0,
			tdt                = REG_E1000E_TDT0,
			txdctl             = REG_E1000E_TXDCTL0,
			min_bar_bytes      = MIN_BAR0_BYTES_E1000E,
			has_extended_irq   = false,
			has_srrctl         = false,
			needs_queue_enable = false,
		}, true
	}
	return {}, false
}

// pci_detect_variant inspects a 256-byte PCI configuration copy and identifies
// a supported Intel Ethernet controller (I225-V, 82576 igb, or 82574L e1000e).
@(require_results)
pci_detect_variant :: proc "contextless" (configuration: []u8) -> (variant: Controller_Variant, ok: bool) {
	if len(configuration) < pci.CONFIGURATION_SIZE {
		return .None, false
	}
	if configuration[PCI_OFFSET_CLASS_CODE] != PCI_CLASS_NETWORK ||
		configuration[PCI_OFFSET_SUBCLASS] != PCI_SUBCLASS_ETHERNET ||
		configuration[PCI_OFFSET_PROG_IF] != PCI_PROG_IF_ETHERNET {
		return .None, false
	}
	vendor := byte_order.read_u16_little_endian(configuration, 0)
	device := byte_order.read_u16_little_endian(configuration, 2)
	if vendor != pci.VENDOR_INTEL {
		return .None, false
	}
	switch device {
	case pci.DEVICE_INTEL_I225_V:
		return .I225_Igc, true
	case pci.DEVICE_INTEL_82576_IGB:
		return .I82576_Igb, true
	case pci.DEVICE_INTEL_82574L_E1000E:
		return .I82574_E1000e, true
	}
	return .None, false
}

// pci_is_intel_ethernet reports whether a 256-byte PCI configuration header
// matches one of the supported Intel Ethernet NICs.
pci_is_intel_ethernet :: proc "contextless" (configuration: []u8) -> bool {
	_, ok := pci_detect_variant(configuration)
	return ok
}

// mac_valid reports whether a 6-byte Ethernet MAC address is unicast and non-zero.
mac_valid :: proc "contextless" (mac: [6]u8) -> bool {
	all_zero := true
	all_ones := true
	for b in mac {
		if b != 0 {
			all_zero = false
		}
		if b != 0xFF {
			all_ones = false
		}
	}
	if all_zero || all_ones {
		return false
	}
	// Bit 0 of byte 0 is the IEEE 802.3 multicast bit; station MAC must be unicast.
	return (mac[0] & 1) == 0
}

// mac_to_u64 packs 6 MAC bytes into the low 48 bits of a u64 matching the
// modus:contract/frame Info wire convention.
mac_to_u64 :: proc "contextless" (mac: [6]u8) -> u64 {
	word: u64
	for b, idx in mac {
		word |= u64(b) << (8 * uint(idx))
	}
	return word
}

@(private = "file")
decode_link_status :: proc "contextless" (variant: Controller_Variant, status_reg: u32) -> Link_Status {
	up := (status_reg & STATUS_LU) != 0
	full_duplex := (status_reg & STATUS_FD) != 0
	speed_mbps := u32(0)
	if up {
		switch (status_reg >> STATUS_SPEED_SHIFT) & STATUS_SPEED_MASK {
		case 0:
			speed_mbps = 10
		case 1:
			speed_mbps = 100
		case 2, 3:
			// I225-V reports 2.5GbE using speed code 3 (or 2 for 1GbE).
			speed_mbps = (variant == .I225_Igc && ((status_reg >> STATUS_SPEED_SHIFT) & STATUS_SPEED_MASK) == 3) ? 2500 : 1000
		}
	}
	return {up = up, full_duplex = full_duplex, speed_mbps = speed_mbps}
}

@(private = "file")
disable_interrupts :: proc "contextless" (ctrl: ^Controller) {
	ctrl.io.write_32(ctrl.io.user, ctrl.regs.imc, 0xFFFF_FFFF)
	if ctrl.regs.has_extended_irq {
		ctrl.io.write_32(ctrl.io.user, ctrl.regs.eimc, 0xFFFF_FFFF)
	}
}

@(private = "file")
wait_bits_equal :: proc "contextless" (ctrl: ^Controller, offset: u64, mask: u32, want: u32) -> (ok: bool, unplugged: bool) {
	for _ in u32(0) ..< ctrl.poll_limit {
		val := ctrl.io.read_32(ctrl.io.user, offset)
		if driver_harness.is_surprise_unplug_32(val) {
			return false, true
		}
		if (val & mask) == want {
			return true, false
		}
		intrinsics.cpu_relax()
	}
	return false, false
}

// start_controller performs full Intel NIC bring-up: disables interrupts and
// RX/TX, issues CTRL.RST, waits for reset completion, reads and validates the
// station MAC from RAL0/RAH0, asserts CTRL.SLU and CTRL_EXT.DRV_LOAD, programs
// Queue 0 TX and RX descriptor rings in dma, and enables MSI-X vector 0.
@(require_results)
start_controller :: proc "contextless" (
	ctrl: ^Controller,
	variant: Controller_Variant,
	io: driver_harness.Register_IO,
	bar_size: u64,
	dma: driver_harness.Dma_Memory,
	poll_limit: u32 = DEFAULT_POLL_LIMIT,
) -> Refusal {
	if ctrl == nil || io.read_32 == nil || io.write_32 == nil {
		return .Bad_Argument
	}
	regs, variant_ok := register_map_for(variant)
	if !variant_ok {
		return .Bad_Argument
	}
	if bar_size < regs.min_bar_bytes {
		return .Bad_Bar
	}
	if !driver_harness.dma_memory_valid(dma) || dma.size < MIN_DMA_PAGES * PAGE_SIZE {
		return .Bad_Dma
	}

	ctrl^ = {}
	ctrl.variant = variant
	ctrl.regs = regs
	ctrl.io = io
	ctrl.bar_size = bar_size
	ctrl.poll_limit = poll_limit > 0 ? poll_limit : DEFAULT_POLL_LIMIT

	// Disable interrupts and stop RX/TX before global reset.
	disable_interrupts(ctrl)
	io.write_32(io.user, REG_RCTL, 0)
	io.write_32(io.user, REG_TCTL, 0)

	ctrl_before := io.read_32(io.user, REG_CTRL)
	if driver_harness.is_surprise_unplug_32(ctrl_before) {
		ctrl.faulted = true
		return .Surprise_Unplug
	}

	// Global MAC reset (CTRL.RST) and bounded poll until hardware clears RST.
	io.write_32(io.user, REG_CTRL, ctrl_before | CTRL_RST)
	reset_ok, reset_unplugged := wait_bits_equal(ctrl, REG_CTRL, CTRL_RST, 0)
	if reset_unplugged {
		ctrl.faulted = true
		return .Surprise_Unplug
	}
	if !reset_ok {
		ctrl.faulted = true
		return .Reset_Timeout
	}

	// Keep interrupts masked during ring bring-up and clear pending causes.
	disable_interrupts(ctrl)
	_ = io.read_32(io.user, regs.icr)

	// Read and validate hardware MAC address from RAL0 / RAH0.
	ral0 := io.read_32(io.user, REG_RAL0)
	rah0 := io.read_32(io.user, REG_RAH0)
	if driver_harness.is_surprise_unplug_32(ral0) || driver_harness.is_surprise_unplug_32(rah0) {
		ctrl.faulted = true
		return .Surprise_Unplug
	}
	mac := [6]u8{
		u8(ral0 & 0xFF),
		u8((ral0 >> 8) & 0xFF),
		u8((ral0 >> 16) & 0xFF),
		u8((ral0 >> 24) & 0xFF),
		u8(rah0 & 0xFF),
		u8((rah0 >> 8) & 0xFF),
	}
	if !mac_valid(mac) {
		return .Invalid_Mac_Address
	}
	ctrl.mac = mac

	// Assert Set Link Up (CTRL.SLU) and Driver Loaded (CTRL_EXT.DRV_LOAD).
	ctrl_post := io.read_32(io.user, REG_CTRL)
	if driver_harness.is_surprise_unplug_32(ctrl_post) {
		ctrl.faulted = true
		return .Surprise_Unplug
	}
	io.write_32(io.user, REG_CTRL, (ctrl_post | CTRL_SLU | CTRL_FD) &~ CTRL_RST)

	ctrl_ext := io.read_32(io.user, REG_CTRL_EXT)
	if driver_harness.is_surprise_unplug_32(ctrl_ext) {
		ctrl.faulted = true
		return .Surprise_Unplug
	}
	io.write_32(io.user, REG_CTRL_EXT, ctrl_ext | CTRL_EXT_DRV_LOAD)

	// Zero TX (page 0) and RX (page 1) descriptor ring pages before exposing them to DMA.
	intrinsics.mem_zero(rawptr(dma.virt), int(MIN_DMA_PAGES * PAGE_SIZE))
	ctrl.tx_ring = ([^]Tx_Descriptor)(dma.virt)
	ctrl.tx_ring_phys = dma.phys
	ctrl.rx_ring = ([^]Rx_Descriptor)(dma.virt + uintptr(PAGE_SIZE))
	ctrl.rx_ring_phys = dma.phys + PAGE_SIZE

	// Program RX Queue 0 descriptor ring.
	io.write_32(io.user, regs.rdbal, u32(ctrl.rx_ring_phys))
	io.write_32(io.user, regs.rdbah, u32(ctrl.rx_ring_phys >> 32))
	io.write_32(io.user, regs.rdlen, u32(RING_SIZE) * u32(size_of(Rx_Descriptor)))
	io.write_32(io.user, regs.rdh, 0)
	io.write_32(io.user, regs.rdt, 0)
	if regs.has_srrctl {
		io.write_32(io.user, regs.srrctl, SRRCTL_BSIZEPACKET_2K | SRRCTL_DESCTYPE_ADV_ONEBUF | SRRCTL_DROP_EN)
	}
	if regs.needs_queue_enable {
		io.write_32(io.user, regs.rxdctl, RXDCTL_ENABLE)
		rx_en_ok, rx_en_unplugged := wait_bits_equal(ctrl, regs.rxdctl, RXDCTL_ENABLE, RXDCTL_ENABLE)
		if rx_en_unplugged {
			ctrl.faulted = true
			return .Surprise_Unplug
		}
		if !rx_en_ok {
			ctrl.faulted = true
			return .Queue_Enable_Timeout
		}
	}
	io.write_32(io.user, REG_RCTL, RCTL_EN | RCTL_BAM | RCTL_BSIZE_2048 | RCTL_SECRC)

	// Program TX Queue 0 descriptor ring.
	io.write_32(io.user, regs.tdbal, u32(ctrl.tx_ring_phys))
	io.write_32(io.user, regs.tdbah, u32(ctrl.tx_ring_phys >> 32))
	io.write_32(io.user, regs.tdlen, u32(RING_SIZE) * u32(size_of(Tx_Descriptor)))
	io.write_32(io.user, regs.tdh, 0)
	io.write_32(io.user, regs.tdt, 0)
	io.write_32(io.user, REG_TCTL, TCTL_EN | TCTL_PSP | TCTL_CT_DEFAULT | TCTL_COLD_FD)
	if regs.needs_queue_enable {
		io.write_32(io.user, regs.txdctl, TXDCTL_ENABLE)
		tx_en_ok, tx_en_unplugged := wait_bits_equal(ctrl, regs.txdctl, TXDCTL_ENABLE, TXDCTL_ENABLE)
		if tx_en_unplugged {
			ctrl.faulted = true
			return .Surprise_Unplug
		}
		if !tx_en_ok {
			ctrl.faulted = true
			return .Queue_Enable_Timeout
		}
	}

	// Route RXQ0, TXQ0, and Link Status Change interrupts to MSI-X vector 0.
	if regs.has_extended_irq {
		io.write_32(io.user, regs.gpie, GPIE_MSIX_MODE | GPIE_PBA)
		io.write_32(io.user, regs.ivar0, IGB_IVAR0_Q0_VEC0)
		io.write_32(io.user, regs.ivar_misc, IGB_IVAR_MISC_VEC0)
		io.write_32(io.user, regs.ims, IMS_IGB_ENABLE)
		io.write_32(io.user, regs.eims, 1 << 0)
	} else {
		io.write_32(io.user, regs.ivar0, E1000E_IVAR_VEC0)
		io.write_32(io.user, regs.ims, IMS_E1000E_ENABLE)
	}

	status_reg := io.read_32(io.user, REG_STATUS)
	if driver_harness.is_surprise_unplug_32(status_reg) {
		ctrl.faulted = true
		return .Surprise_Unplug
	}
	// If the copper PHY did not re-establish link automatically after CTRL.RST,
	// restart IEEE 802.3 Clause 22 autonegotiation via MDIC BMCR.
	if (status_reg & STATUS_LU) == 0 {
		io.write_32(io.user, REG_MDIC, MDIC_RESTART_PHY_AUTONEG)
		status_reg = io.read_32(io.user, REG_STATUS)
		if driver_harness.is_surprise_unplug_32(status_reg) {
			ctrl.faulted = true
			return .Surprise_Unplug
		}
	}
	ctrl.link = decode_link_status(variant, status_reg)
	ctrl.initialized = true
	ctrl.running = true
	return .None
}

// link_status reads STATUS, checks for PCIe surprise unplug, updates ctrl.link,
// and returns the current link up/duplex/speed state.
@(require_results)
link_status :: proc "contextless" (ctrl: ^Controller) -> (status: Link_Status, refusal: Refusal) {
	if ctrl == nil || !ctrl.initialized || ctrl.io.read_32 == nil {
		return {}, .Not_Initialized
	}
	raw := ctrl.io.read_32(ctrl.io.user, REG_STATUS)
	if driver_harness.is_surprise_unplug_32(raw) {
		ctrl.faulted = true
		ctrl.running = false
		return {}, .Surprise_Unplug
	}
	ctrl.link = decode_link_status(ctrl.variant, raw)
	return ctrl.link, .None
}

// acknowledge_interrupts reads and clears pending interrupt causes and rearms
// MSI-X vector 0 on IGB/IGC controllers.
@(require_results)
acknowledge_interrupts :: proc "contextless" (ctrl: ^Controller) -> (cause: u32, refusal: Refusal) {
	if ctrl == nil || !ctrl.initialized || ctrl.io.read_32 == nil {
		return 0, .Not_Initialized
	}
	cause = ctrl.io.read_32(ctrl.io.user, ctrl.regs.icr)
	if driver_harness.is_surprise_unplug_32(cause) {
		ctrl.faulted = true
		ctrl.running = false
		return 0, .Surprise_Unplug
	}
	if ctrl.regs.has_extended_irq {
		eicr := ctrl.io.read_32(ctrl.io.user, ctrl.regs.eicr)
		if driver_harness.is_surprise_unplug_32(eicr) {
			ctrl.faulted = true
			ctrl.running = false
			return 0, .Surprise_Unplug
		}
		if eicr != 0 {
			ctrl.io.write_32(ctrl.io.user, ctrl.regs.eicr, eicr)
		}
		ctrl.io.write_32(ctrl.io.user, ctrl.regs.eims, 1 << 0)
	}
	return cause, .None
}

// transmit_frame_scattered queues a 1- or 2-segment Ethernet frame onto TX
// Queue 0 and rings TDT. Returns the first descriptor index of the frame so
// callers can track per-frame completions across ring wraparound.
@(require_results)
transmit_frame_scattered :: proc "contextless" (
	ctrl: ^Controller,
	seg0_phys: u64,
	seg0_len: u16,
	seg1_phys: u64 = 0,
	seg1_len: u16 = 0,
) -> (head_index: u16, refusal: Refusal) {
	if ctrl == nil || !ctrl.initialized || !ctrl.running || ctrl.faulted {
		return 0, .Not_Initialized
	}
	if seg0_phys == 0 || u64(seg0_len) > max(u64) - seg0_phys {
		return 0, .Bad_Argument
	}
	if seg1_len > 0 && (seg1_phys == 0 || u64(seg1_len) > max(u64) - seg1_phys) {
		return 0, .Bad_Argument
	}
	total_len := u32(seg0_len) + u32(seg1_len)
	if total_len < u32(MIN_FRAME_BYTES) {
		return 0, .Frame_Too_Small
	}
	if total_len > u32(MAX_FRAME_BYTES) {
		return 0, .Frame_Too_Large
	}
	if seg0_len == 0 {
		return 0, .Frame_Too_Small
	}
	needed: u16 = seg1_len > 0 ? 2 : 1
	// Keep at least one sentinel slot between TDT and TDH so full != empty.
	if ctrl.tx_in_flight + needed >= RING_SIZE {
		return 0, .Ring_Full
	}

	first := ctrl.tx_tail
	if needed == 1 {
		ctrl.tx_ring[first] = {
			buffer_addr = seg0_phys,
			length      = seg0_len,
			cmd         = TX_CMD_EOP | TX_CMD_IFCS | TX_CMD_RS,
			status      = 0,
		}
		ctrl.tx_desc_is_eop[first] = true
		ctrl.tx_tail = (first + 1) & RING_MASK
	} else {
		second := (first + 1) & RING_MASK
		ctrl.tx_ring[first] = {
			buffer_addr = seg0_phys,
			length      = seg0_len,
			cmd         = 0,
			status      = 0,
		}
		ctrl.tx_ring[second] = {
			buffer_addr = seg1_phys,
			length      = seg1_len,
			cmd         = TX_CMD_EOP | TX_CMD_IFCS | TX_CMD_RS,
			status      = 0,
		}
		ctrl.tx_desc_is_eop[first] = false
		ctrl.tx_desc_is_eop[second] = true
		ctrl.tx_tail = (second + 1) & RING_MASK
	}
	ctrl.tx_in_flight += needed

	intrinsics.atomic_thread_fence(.Seq_Cst)
	ctrl.io.write_32(ctrl.io.user, ctrl.regs.tdt, u32(ctrl.tx_tail))
	return first, .None
}

// transmit_frame queues one contiguous Ethernet frame onto TX Queue 0.
@(require_results)
transmit_frame :: proc "contextless" (ctrl: ^Controller, frame_phys: u64, frame_len: u16) -> (head_index: u16, refusal: Refusal) {
	return transmit_frame_scattered(ctrl, frame_phys, frame_len, 0, 0)
}

// tx_completed_ready reports whether the oldest in-flight TX frame has been
// marked Descriptor Done (DD) by hardware.
tx_completed_ready :: proc "contextless" (ctrl: ^Controller) -> bool {
	if ctrl == nil || !ctrl.initialized || ctrl.tx_in_flight == 0 {
		return false
	}
	check_idx := ctrl.tx_desc_is_eop[ctrl.tx_head] ? ctrl.tx_head : ((ctrl.tx_head + 1) & RING_MASK)
	status := intrinsics.atomic_load_explicit(&ctrl.tx_ring[check_idx].status, .Acquire)
	return (status & TX_STATUS_DD) != 0
}

// reclaim_tx_frame retires one completed TX frame (1 or 2 descriptors) from
// TX Queue 0 and returns its original head_index.
@(require_results)
reclaim_tx_frame :: proc "contextless" (ctrl: ^Controller) -> (head_index: u16, completed: bool, refusal: Refusal) {
	if ctrl == nil || !ctrl.initialized {
		return 0, false, .Not_Initialized
	}
	if ctrl.tx_in_flight == 0 {
		return 0, false, .None
	}
	first := ctrl.tx_head
	is_single := ctrl.tx_desc_is_eop[first]
	check_idx := is_single ? first : ((first + 1) & RING_MASK)
	status := intrinsics.atomic_load_explicit(&ctrl.tx_ring[check_idx].status, .Acquire)
	if (status & TX_STATUS_DD) == 0 {
		return 0, false, .None
	}
	intrinsics.atomic_thread_fence(.Acquire)
	if is_single {
		ctrl.tx_ring[first] = {}
		ctrl.tx_desc_is_eop[first] = false
		ctrl.tx_head = (first + 1) & RING_MASK
		ctrl.tx_in_flight -= 1
	} else {
		second := (first + 1) & RING_MASK
		ctrl.tx_ring[first] = {}
		ctrl.tx_ring[second] = {}
		ctrl.tx_desc_is_eop[first] = false
		ctrl.tx_desc_is_eop[second] = false
		ctrl.tx_head = (second + 1) & RING_MASK
		ctrl.tx_in_flight -= 2
	}
	return first, true, .None
}

// post_receive_buffer posts one RX DMA buffer of at least RX_BUFFER_BYTES onto
// RX Queue 0 and updates RDT.
@(require_results)
post_receive_buffer :: proc "contextless" (ctrl: ^Controller, buf_phys: u64, buf_len: u32) -> (desc_index: u16, refusal: Refusal) {
	if ctrl == nil || !ctrl.initialized || !ctrl.running || ctrl.faulted {
		return 0, .Not_Initialized
	}
	if buf_phys == 0 || u64(buf_len) > max(u64) - buf_phys {
		return 0, .Bad_Argument
	}
	if buf_len < u32(RX_BUFFER_BYTES) {
		return 0, .Buffer_Too_Small
	}
	if ctrl.rx_posted >= RING_SIZE - 1 {
		return 0, .Ring_Full
	}

	idx := ctrl.rx_tail
	ctrl.rx_ring[idx] = {
		buffer_addr = buf_phys,
		length      = 0,
		checksum    = 0,
		status      = 0,
		errors      = 0,
		special     = 0,
	}
	ctrl.rx_tail = (idx + 1) & RING_MASK
	ctrl.rx_posted += 1

	intrinsics.atomic_thread_fence(.Seq_Cst)
	ctrl.io.write_32(ctrl.io.user, ctrl.regs.rdt, u32(ctrl.rx_tail))
	return idx, .None
}

// rx_completed_ready reports whether the next RX descriptor at rx_head has DD set.
rx_completed_ready :: proc "contextless" (ctrl: ^Controller) -> bool {
	if ctrl == nil || !ctrl.initialized || ctrl.rx_posted == 0 {
		return false
	}
	if ctrl.regs.has_srrctl {
		wb := (^Adv_Rx_Descriptor_Wb)(&ctrl.rx_ring[ctrl.rx_head])
		status_error := intrinsics.atomic_load_explicit(&wb.status_error, .Acquire)
		return (u8(status_error) & RX_STATUS_DD) != 0
	}
	status := intrinsics.atomic_load_explicit(&ctrl.rx_ring[ctrl.rx_head].status, .Acquire)
	return (status & RX_STATUS_DD) != 0
}

// poll_receive_frame consumes one completed RX descriptor at rx_head. Refuses
// descriptors with hardware error flags, missing EOP, or frame lengths outside
// MIN_FRAME_BYTES..=MAX_FRAME_BYTES while still advancing rx_head so the slot
// is cleanly retired.
@(require_results)
poll_receive_frame :: proc "contextless" (ctrl: ^Controller) -> (info: Rx_Frame_Info, ready: bool, refusal: Refusal) {
	if ctrl == nil || !ctrl.initialized {
		return {}, false, .Not_Initialized
	}
	if ctrl.rx_posted == 0 {
		return {}, false, .None
	}
	idx := ctrl.rx_head
	desc_ptr := &ctrl.rx_ring[idx]
	status: u8
	errors: u8
	length: u16
	if ctrl.regs.has_srrctl {
		wb := (^Adv_Rx_Descriptor_Wb)(desc_ptr)
		status_error := intrinsics.atomic_load_explicit(&wb.status_error, .Acquire)
		if (u8(status_error) & RX_STATUS_DD) == 0 {
			return {}, false, .None
		}
		intrinsics.atomic_thread_fence(.Acquire)
		status = u8(status_error)
		errors = u8(status_error >> 24)
		length = intrinsics.volatile_load(&wb.length)
	} else {
		status = intrinsics.atomic_load_explicit(&desc_ptr.status, .Acquire)
		if (status & RX_STATUS_DD) == 0 {
			return {}, false, .None
		}
		intrinsics.atomic_thread_fence(.Acquire)
		length = intrinsics.volatile_load(&desc_ptr.length)
		errors = intrinsics.volatile_load(&desc_ptr.errors)
	}

	desc_ptr^ = {}
	ctrl.rx_head = (idx + 1) & RING_MASK
	ctrl.rx_posted -= 1

	info = {
		desc_index = idx,
		length     = length,
		status     = status,
		errors     = errors,
	}
	if errors != 0 || (status & RX_STATUS_EOP) == 0 {
		return info, true, .Rx_Hardware_Error
	}
	if length < MIN_FRAME_BYTES {
		return info, true, .Frame_Too_Small
	}
	if length > MAX_FRAME_BYTES {
		return info, true, .Frame_Too_Large
	}
	return info, true, .None
}

// stop_controller masks all interrupts, halts RX and TX engines and queues,
// and clears CTRL_EXT.DRV_LOAD so DMA stops cleanly on shutdown or fault.
stop_controller :: proc "contextless" (ctrl: ^Controller) {
	if ctrl == nil || ctrl.io.write_32 == nil || ctrl.variant == .None {
		return
	}
	disable_interrupts(ctrl)
	ctrl.io.write_32(ctrl.io.user, REG_RCTL, 0)
	ctrl.io.write_32(ctrl.io.user, REG_TCTL, 0)
	if ctrl.regs.needs_queue_enable {
		ctrl.io.write_32(ctrl.io.user, ctrl.regs.rxdctl, 0)
		ctrl.io.write_32(ctrl.io.user, ctrl.regs.txdctl, 0)
	}
	if ctrl.io.read_32 != nil && !ctrl.faulted {
		ext := ctrl.io.read_32(ctrl.io.user, REG_CTRL_EXT)
		if !driver_harness.is_surprise_unplug_32(ext) {
			ctrl.io.write_32(ctrl.io.user, REG_CTRL_EXT, ext &~ CTRL_EXT_DRV_LOAD)
		}
	}
	ctrl.running = false
}
