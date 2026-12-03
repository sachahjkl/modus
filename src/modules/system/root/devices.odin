package root

import "modus:contract/call_outcome"
import "internal:root/device_stop"
import "internal:root/principal_closes"
import "modus:contract/blake3"
import "modus:contract/block"
import "driver:bochs_display"
import "modus:contract/bridge_requester"
import "modus:contract/entropy_service"
import "modus:contract/frame"
import op "modus:contract/operation"
import "modus:contract/ring"
import rd "modus:contract/root_delegation"
import "driver:igc"
import "driver:pci"
import "driver:principals"
import "modus:random"
import "modus:system"
import "driver:virtio"
import "driver:xhci"
import "modus:contract/timed_stream"
import "modus:contract/usb"
import "modus:contract/virtio_gpu"

// The devices of the bus. This service holds the two ports of the
// configuration of all devices: no other process has them. It gives a
// device service one device, and it takes the device back when the service
// stops.

configuration_ports: system.Handle

// The IOMMU gives the network device device windows: the datagram region of
// an endpoint then needs no contiguous memory (src/md/infrastructure/iommu.md,
// "Device addresses"). Written when the frame service starts, before the
// network service gives it a read region.
network_device_windows: bool

device_handle :: proc "contextless" (kind: op.Device_Kind, a, b: u64) -> (handle: system.Handle, values: [7]u64, status: call_outcome.Call_Outcome) {
	values, status = system.call(.Device_Create, u64(machine), u64(kind), a, b)
	return system.Handle(values[0]), values, status
}

// A device service, by the class of its device: its device-class role, optional
// fixed test module override, and the ring that it serves to its one client.
Driver :: struct {
	name:          string, // Default or test-specific module name (used when fixed_module is true or role has no override).
	role:          rd.Device_Class_Role, // The class that the devices service must give the device (devices_delegation.odin).
	ring_capacity: u32,
	ring_role:     int, // The role of the ring in the context of the device service.
	fixed_module:  bool, // True for test-only drivers such as iommu_device.
}

DRIVER_BLOCK :: Driver{"block", .Block_Device, block.RING_CAPACITY, block.SERVICE_RING, false}
DRIVER_FRAME :: Driver{"frame", .Network_Device, frame.RING_CAPACITY, frame.SERVICE_RING, false}
// The test device service of the IOMMU, for its one client `iommu`, on the
// disk of the measures (src/md/infrastructure/iommu.md, "The proof").
DRIVER_IOMMU_DEVICE :: Driver{"iommu_device", .Block_Device, block.RING_CAPACITY, block.SERVICE_RING, true}
// The entropy service, whose one client is this service (entropy.odin).
DRIVER_ENTROPY :: Driver{"entropy", .Entropy_Device, entropy_service.RING_CAPACITY, entropy_service.SERVICE_RING, false}
// The sound service, whose one client is the process with the grant
// Sound_Device (src/md/features/timed_stream.md).
DRIVER_SOUND :: Driver{"sound", .Sound_Device, timed_stream.RING_CAPACITY, timed_stream.SERVICE_RING, false}
// The VirtIO-GPU 1.2 device service (PCI 0x1AF4:0x1050) for 2D scanout and
// Venus Vulkan capability discovery (src/md/features/gpu_access.md).
DRIVER_GPU :: Driver{"gpu_device", .Gpu_Device, virtio_gpu.RING_CAPACITY, virtio_gpu.SERVICE_RING, true}
// The USB 3.0 xHCI host controller device service (AMD 1022:149C and QEMU
// 1B36:000D) with per-USB-device endpoint handle isolation
// (src/md/features/device_services.md).
DRIVER_USB_XHCI :: Driver{"usb_xhci", .Usb_Host_Controller, usb.RING_CAPACITY, usb.SERVICE_RING, true}
gpu_client_ring_memory: system.Handle
gpu_device_started: ^Started
usb_xhci_client_ring_memory: system.Handle
usb_xhci_device_started: ^Started
usb_hid_service_started: ^Started
#assert(timed_stream.GRANT_RING == system.GRANT_DEVICE_RING)
#assert(usb.GRANT_RING == system.GRANT_DEVICE_RING)

// usb_xhci_device_place gives the place of the first device on any PCI bus
// that the devices service classified as a USB xHCI host controller.
usb_xhci_device_place :: proc "contextless" () -> (place: pci.Place, found: bool) {
	for item in classified_devices[:classified_device_count] {
		if item.role == .Usb_Host_Controller {
			return item.place, true
		}
	}
	return {}, false
}

// network_device_place gives pci.NETWORK_DEVICE on bus 0 when classified as a
// network device, or falls back to the first classified network device on any
// PCI bus (for PCIe endpoints behind a root port or chipset switch such as
// Intel I225-V or QEMU igb). Returns pci.NETWORK_DEVICE when none is present
// so missing-hardware reporting stays unchanged.
network_device_place :: proc "contextless" () -> pci.Place {
	fixed := pci.Place{device = pci.NETWORK_DEVICE}
	if _, found := classified_identity_at(fixed, .Network_Device); found {
		return fixed
	}
	if found_dev, found := classified_device_of_role(.Network_Device); found {
		return found_dev.place
	}
	return fixed
}

// usb_xhci_driver_start starts usb_xhci automatically when an xHCI USB host
// controller is present on the PCI bus and usb_xhci is in the boot image.
usb_xhci_driver_start :: proc "contextless" () -> bool {
	if usb_xhci_client_ring_memory != 0 {
		return true
	}
	if len(image_file_checked("usb_xhci")) == 0 {
		return false
	}
	place, found := usb_xhci_device_place()
	if !found {
		return false
	}
	driver, ring_mem, status := driver_start(place, DRIVER_USB_XHCI)
	if status != .Succeeded {
		system.log_fact(.Warning, Usb_Xhci_Driver_Failed{status = status, bus = u64(place.bus), device = u64(place.device), function = u64(place.function)})
		return false
	}
	system.log_fact(.Info, Usb_Xhci_Driver_Started{bus = u64(place.bus), device = u64(place.device), function = u64(place.function)})
	usb_xhci_device_started = driver
	usb_xhci_client_ring_memory = ring_mem
	return true
}

// usb_hid_service_start starts the least-privilege usb_hid class device
// service when usb_xhci is running and usb_hid is in the boot image.
// Gives usb_hid ONLY the modus:contract/usb ring handle and read-only
// usb_xhci process handle (zero PCI, zero MMIO, zero IOMMU).
usb_hid_service_start :: proc "contextless" () -> bool {
	if usb_hid_service_started != nil {
		return true
	}
	if usb_xhci_client_ring_memory == 0 || usb_xhci_device_started == nil || usb_xhci_device_started.process == 0 {
		return false
	}
	module_bytes := image_file_checked("usb_hid")
	if len(module_bytes) == 0 {
		return false
	}
	slot: ^Started
	for &item in started {
		if place_is_free(&item) {
			slot = &item
			break
		}
	}
	if slot == nil {
		system.log_fact(.Warning, Usb_Hid_Service_Failed{status = .Callee_Busy})
		return false
	}
	start_grant_set := start_grant_set_of("usb_hid")
	context_grants: system.Context_Grants
	values: system.Context_Values
	system.grant_put(&context_grants, op.CONTEXT_LOG, log_grant(start_grant_set))
	system.grant_put(&context_grants, usb.GRANT_RING, {usb_xhci_client_ring_memory, {.Read, .Write}})
	system.grant_put(&context_grants, usb.GRANT_SERVICE, {usb_xhci_device_started.process, {.Read}})
	mappings: [1]system.Mapping
	mapping_count := 0
	fresh_bytes_page_give(slot, mappings[:], &mapping_count, &values)
	status: call_outcome.Call_Outcome
	process: system.Handle
	hid_budget: Start_Budget
	hid_ready: system.Ready_Ring
	budget_ok: bool
	if context_refused("usb_hid", &context_grants, &values) {
		status = .Wrong_State
	} else if hid_budget, budget_ok = budget_of(module_bytes, "usb_hid"); !budget_ok {
		status = .Budget_Or_Capacity_Exhausted
	} else {
		process, status = system.process_start(module_bytes, "usb_hid", context_grants.grants, random.values_with_seed(&process_generator, values.values), hid_budget.amounts, mappings[:mapping_count], nil, load_source(), ready = &hid_ready)
	}
	if status != .Succeeded {
		fresh_bytes_forget(slot)
		system.log_fact(.Warning, Usb_Hid_Service_Failed{status = status})
		return false
	}
	slot^ = {}
	slot.process = process
	slot.process_slot, slot.process_serial, _ = system.process_place(process)
	session_table_record_slot(slot)
	start_budget_note(slot, hid_budget)
	slot.ready = hid_ready
	slot.start_grant_set = start_grant_set
	slot.granted = {.Log}
	copy(slot.name[:len(slot.name) - 1], "usb_hid")
	usb_hid_service_started = slot
	system.log_fact(.Info, Usb_Hid_Service_Started{})
	return true
}

// firmware_bundle_memory_create verifies each firmware blob against its
// expected BLAKE3 hash and packs them into a fresh memory object ready to be
// granted read-only at pci.GRANT_FIRMWARE in a device service Context.
firmware_bundle_memory_create :: proc "contextless" (
	blobs: [][]u8,
	expected_hashes: []blake3.Hash,
) -> (handle: system.Handle, total_bytes: u64, status: call_outcome.Call_Outcome) {
	if len(blobs) != len(expected_hashes) || len(blobs) == 0 || len(blobs) > rd.FIRMWARE_BLOB_CAPACITY {
		return 0, 0, .Argument_Refused
	}
	need_bytes := u64(rd.FIRMWARE_BUNDLE_HEADER_BYTES)
	for blob in blobs {
		if len(blob) == 0 || u64(len(blob)) > max(u64) - need_bytes {
			return 0, 0, .Argument_Refused
		}
		need_bytes += u64(len(blob))
	}
	pages := (need_bytes + system.PAGE_SIZE - 1) / system.PAGE_SIZE
	mem, create_status := system.memory_create(pages)
	if create_status != .Succeeded {
		return 0, 0, create_status
	}
	mapped, map_status := system.memory_map(mem, {.Write})
	if map_status != .Succeeded {
		system.close(mem)
		return 0, 0, map_status
	}
	slice := ([^]u8)(mapped)[:pages * system.PAGE_SIZE]
	written, ref := rd.firmware_bundle_build(slice, blobs, expected_hashes)
	system.memory_unmap(mapped)
	if ref != .None {
		system.close(mem)
		return 0, 0, .Data_Damaged
	}
	return mem, written, .Succeeded
}

// device_grant_live_revoke removes serial from principal's Device_Grant_Table,
// persists the change, and immediately tears down every running device service
// bound to that grant: clears PCI Bus Master, stops the process (tearing down
// the kernel IOMMU domain), and runs PCIe FLR.
device_grant_live_revoke :: proc "contextless" (principal: u64, serial: u64) -> (stopped_count: u64, found: bool) {
	table := disk_grant_table_of(principal)
	if table == nil {
		return 0, false
	}
	removed, removed_ok := rd.device_grant_table_revoke(&table.device_grants, serial)
	if !removed_ok {
		return 0, false
	}
	persisted_table_changed(principal)
	for &item in started {
		if item.process == 0 || !item.is_driver {
			continue
		}
		same_grant := item.principal == principal && item.device_grant_serial == serial
		same_shared_group := removed.allow_shared_iommu_group && removed.iommu_group_id != 0 && item.iommu_group_id == removed.iommu_group_id
		if !same_grant && !same_shared_group {
			continue
		}
		first_stop_ask_record(&item)
		actions := device_stop.live_revoke_decide(item.process != 0, item.is_driver, &item.bus_master_active, &item.flr_capable)
		if actions.disable_bus_master {
			driver_bus_master_disable(&item)
		}
		if actions.stop_process {
			system.process_stop(item.process)
		}
		if actions.run_flr {
			_ = pci.flr_execute(item.device)
		}
		stopped_count += 1
	}
	system.log_fact(.Info, Device_Grant_Revoked{principal = principal, serial = serial, stopped = stopped_count})
	return stopped_count, true
}

// gpu_device_place gives the place of the first device of bus 0 that the
// devices service classified as a GPU (devices_delegation.odin).
gpu_device_place :: proc "contextless" () -> (place: pci.Place, found: bool) {
	for item in classified_devices[:classified_device_count] {
		if item.role == .Gpu_Device && item.place.bus == 0 {
			return item.place, true
		}
	}
	return {}, false
}

// The address of the framebuffer of the firmware, from the boot record: 0
// until the start of the holder of the display reads it, and with no
// screen.
firmware_framebuffer_address: u64

// screen_device_bars gives the memory of the BARs of a device whose BAR
// holds the framebuffer of the firmware, which the display shows: a size by
// a write of all ones turns the memory of the device off, so the screen
// too, and under KVM it deletes the memory slot of the video memory
// (src/md/infrastructure/whole_frame.md, "The screen through the scanout of
// the virtual GPU"). The size of each other BAR is the end of its last
// structure (virtio.register_extents), rounded up to a page, with no write;
// the BAR of the framebuffer gets no memory. holds_screen false: the device
// holds no framebuffer, and pci.bars may size it.
screen_device_bars :: proc "contextless" (configuration: []u8) -> (bars: [pci.BAR_COUNT]pci.Bar, holds_screen: bool) {
	if firmware_framebuffer_address == 0 {
		return {}, false
	}
	addresses := pci.bar_addresses(configuration)
	for address in addresses {
		if address == firmware_framebuffer_address {
			holds_screen = true
			break
		}
	}
	if !holds_screen {
		return {}, false
	}
	extents := virtio.register_extents(configuration)
	for index in 0 ..< pci.BAR_COUNT {
		address := addresses[index]
		if address == 0 || address == firmware_framebuffer_address || extents[index] == 0 || extents[index] > max(u64) - system.PAGE_SIZE {
			continue
		}
		bars[index] = {address = address, size = (extents[index] + system.PAGE_SIZE - 1) &~ (system.PAGE_SIZE - 1)}
	}
	return bars, true
}

// gpu_driver_start starts gpu_device automatically when a VirtIO-GPU PCI device
// is present on bus 0, retaining its client ring handle for the Display holder.
gpu_driver_start :: proc "contextless" () -> bool {
	if gpu_client_ring_memory != 0 {
		return true
	}
	place, found := gpu_device_place()
	if !found {
		return false
	}
	driver, ring_mem, status := driver_start(place, DRIVER_GPU)
	if status != .Succeeded {
		system.log_fact(.Warning, Gpu_Driver_Failed{status = status, device = u64(place.device)})
		return false
	}
	system.log_fact(.Info, Gpu_Driver_Started{device = u64(place.device)})
	gpu_device_started = driver
	gpu_client_ring_memory = ring_mem
	return true
}

// configuration_open takes the ports of the configuration, once.
configuration_open :: proc "contextless" () -> call_outcome.Call_Outcome {
	if configuration_ports != 0 {
		return .Succeeded
	}
	status: call_outcome.Call_Outcome
	configuration_ports, _, status = device_handle(.Ports, pci.PORT_ADDRESS, pci.PORT_COUNT)
	return status
}

// scratch_disk_place gives the place of the disk of the measures: its place
// of bus 0, or, when that place holds no virtio device and a bridge is at
// pci.SCRATCH_BRIDGE_DEVICE, the place 0 of the secondary bus of the
// bridge, which the firmware numbered.
scratch_disk_place :: proc "contextless" () -> pci.Place {
	place := pci.Place{device = pci.SCRATCH_DISK_DEVICE}
	if configuration_open() != .Succeeded || pci.read_32(place, 0) & 0xFFFF == pci.VENDOR_VIRTIO {
		return place
	}
	bridge := pci.Place{device = pci.SCRATCH_BRIDGE_DEVICE}
	if pci.read_32(bridge, 0) & 0xFFFF == 0xFFFF || pci.read_32(bridge, pci.OFFSET_HEADER_TYPE) >> 16 & 0x7F != 1 {
		return place
	}
	return pci.Place{bus = pci.read_32(bridge, pci.OFFSET_BUS_NUMBERS) >> 8 & 0xFF, device = 0}
}

// The service of a device behind a conventional bridge holds the registers
// of each other device there in the grants after those of its own BARs.
#assert(pci.GRANT_BRIDGE_DEVICE + pci.BRIDGE_DEVICE_COUNT <= op.CONTEXT_LOG)

// The buses behind a conventional bridge. Every device there gives its
// accesses one shared requester, so the IOMMU cannot tell them apart: the
// kernel gives them one domain, and only for a service that holds the
// registers of each of them (src/md/infrastructure/iommu.md, "Bridges").
// This service gives them all to the service of the first one that it
// starts.
Bridge_Group :: struct {
	first_bus: u32,
	last_bus:  u32,
}

// bridge_group_of gives the buses behind the conventional bridge nearest to
// bus 0 on the way to a bus: the bridge that makes the requests of each
// device behind it. found: no conventional bridge is on that way.
bridge_group_of :: proc "contextless" (bus: u32) -> (group: Bridge_Group, found: bool) {
	current := u32(0)
	// Each level goes down at least one bus, so 256 levels end the walk.
	levels: for _ in 0 ..< 256 {
		if current == bus {
			return {}, false
		}
		for device in u32(0) ..< 32 {
			for function in u32(0) ..< 8 {
				place := pci.Place{bus = current, device = device, function = function}
				if pci.read_32(place, 0) & 0xFFFF == 0xFFFF {
					if function == 0 {
						break // No device at this place.
					}
					continue
				}
				header_type := pci.read_32(place, pci.OFFSET_HEADER_TYPE) >> 16 & 0xFF
				if header_type & 0x7F == 1 {
					numbers := pci.read_32(place, pci.OFFSET_BUS_NUMBERS)
					secondary, subordinate := numbers >> 8 & 0xFF, numbers >> 16 & 0xFF
					if secondary > current && secondary <= bus && bus <= subordinate {
						configuration: [bridge_requester.CONFIGURATION_WORDS]u32
						for &word, index in configuration {
							word = pci.read_32(place, u32(index * 4))
						}
						if !bridge_requester.bridge_passes_requesters(&configuration) {
							return {first_bus = secondary, last_bus = subordinate}, true
						}
						current = secondary
						continue levels
					}
				}
				if function == 0 && header_type & 0x80 == 0 {
					break // One function only.
				}
			}
		}
		return {}, false // No bridge leads to the bus.
	}
	return {}, false
}

// bridge_devices_hold makes a handle to the first page of the registers of
// the first memory BAR of each device behind a conventional bridge but the
// one at a place:
// the device service of that place holds them all. A device with no memory
// BAR gets no handle, and the kernel then refuses the domain of all of
// them. More than pci.BRIDGE_DEVICE_COUNT other devices give No_Slot, with
// one line.
bridge_devices_hold :: proc "contextless" (group: Bridge_Group, place: pci.Place) -> (handles: [pci.BRIDGE_DEVICE_COUNT]system.Handle, count: u32, status: call_outcome.Call_Outcome) {
	for bus in group.first_bus ..= group.last_bus {
		for device in u32(0) ..< 32 {
			for function in u32(0) ..< 8 {
				member := pci.Place{bus = bus, device = device, function = function}
				if pci.read_32(member, 0) & 0xFFFF == 0xFFFF {
					if function == 0 {
						break
					}
					continue
				}
				header_type := pci.read_32(member, pci.OFFSET_HEADER_TYPE) >> 16 & 0xFF
				// A bridge behind the conventional bridge makes no request of
				// its own: only the devices behind it, which are on these buses.
				if header_type & 0x7F == 0 && member != place {
					if count == pci.BRIDGE_DEVICE_COUNT {
						system.log_fact(.Error, Bridge_Devices_Too_Many{device_limit = u64(pci.BRIDGE_DEVICE_COUNT + 1), bus = u64(group.first_bus)})
						return handles, count, .Budget_Or_Capacity_Exhausted
					}
					// The handle names the device for the IOMMU by the first
					// page of its register: the address is enough. A size
					// would turn the memory of a device off, which another
					// party can use at that time (pci.bar_address).
					for index in 0 ..< pci.BAR_COUNT {
						if address := pci.bar_address(member, index); address != 0 {
							handles[count], _, status = device_handle(.Memory, address &~ (system.PAGE_SIZE - 1), 1)
							if status != .Succeeded {
								return handles, count, status
							}
							break
						}
					}
					count += 1
				}
				if function == 0 && header_type & 0x80 == 0 {
					break
				}
			}
		}
	}
	return handles, count, .Succeeded
}

// driver_start starts the device service of the device at a place of the
// bus. It gives the ring of the device service: this service gives it to
// the client. The lines of the log name a device of bus 0 by its place
// only, and another one with its bus.
driver_start :: proc "contextless" (
	place: pci.Place,
	kind: Driver = DRIVER_BLOCK,
	from_disk: bool = false,
	device_grant_serial: u64 = 0,
	allow_shared_iommu_group: bool = false,
	granted_iommu_group_id: u32 = 0,
	firmware_memory: system.Handle = 0,
	firmware_bytes: u64 = 0,
	firmware_count: u64 = 0,
) -> (driver: ^Started, ring_memory: system.Handle, status: call_outcome.Call_Outcome) {
	configuration_open() or_return
	service_name := kind.fixed_module ? kind.name : device_class_holder_name(kind.role, kind.name)
	// The devices service classified the bus before any device service:
	// a device that it did not give the class of the service is not armed.
	if !bus_classified {
		system.log_fact(.Error, Device_Unclassified{device = u64(place.device), bus = u64(place.bus), service = module_name_field(service_name)})
		return nil, 0, .Wrong_State
	}
	identity, identity_found := classified_identity_at(place, kind.role)
	if !identity_found {
		if place.bus == 0 {
			system.log_fact(.Error, Virtio_Device_Absent{device = u64(place.device), service = module_name_field(service_name)})
		} else {
			system.log_fact(.Error, Virtio_Device_Absent_Behind_Bridge{device = u64(place.device), bus = u64(place.bus), service = module_name_field(service_name)})
		}
		return nil, 0, .Nothing_Has_That_Name
	}
	group, behind_conventional_bridge := bridge_group_of(place.bus)
	for &item in started {
		if item.process != 0 && item.is_driver && (item.device == place || (behind_conventional_bridge && item.bridge_group == group)) {
			return nil, 0, .Wrong_State // One service for one device, and for all the devices behind one conventional bridge.
		}
	}
	// The layout of the context first, before the device is armed: a
	// refusal then leaves the device as it was, with no bus master and no
	// message interrupt.
	trial := pci.service_context_trial(kind.ring_role)
	no_values: system.Context_Values
	if context_refused(kind.name, &trial, &no_values) {
		return nil, 0, .Wrong_State
	}
	for &item in started {
		if place_is_free(&item) {
			driver = &item
			break
		}
	}
	if driver == nil {
		return nil, 0, .Callee_Busy
	}
	driver^ = {}

	// The slots of a device service are the layout of package pci and of
	// the ring of its contract: each handle takes its own slot, so a new
	// handle of the layout cannot take the slot of another in silence.
	start_grant_set := start_grant_set_of(kind.name)
	context_grants: system.Context_Grants
	values: system.Context_Values
	system.grant_put(&context_grants, op.CONTEXT_LOG, log_grant(start_grant_set))

	// Behind a conventional bridge, the registers of each other device
	// there: no other service can then drive a device that reaches what
	// this one declares.
	bridge_devices: [pci.BRIDGE_DEVICE_COUNT]system.Handle
	bridge_device_count: u32
	defer for handle in bridge_devices {
		if handle != 0 {
			system.close(handle)
		}
	}
	if behind_conventional_bridge {
		bridge_devices, bridge_device_count, status = bridge_devices_hold(group, place)
		if status != .Succeeded {
			return nil, 0, status
		}
		for handle, index in bridge_devices {
			if handle != 0 {
				system.grant_put(&context_grants, pci.GRANT_BRIDGE_DEVICE + index, {handle, {.Read, .Write}})
			}
		}
	}

	driver_budget: Start_Budget
	armed: Armed_Device
	armed, status = device_arm(place, identity, DEVICE_SERVICE_LAYOUT, &context_grants)
	if status != .Succeeded {
		return nil, 0, status
	}
	defer device_arm_handles_close(&armed)
	effective_from_disk := from_disk
	effective_serial := device_grant_serial
	effective_allow_shared := allow_shared_iommu_group
	effective_group_id := granted_iommu_group_id
	if effective_serial == 0 {
		class_rev := pci.read_32(place, 0x08)
		pci_class := u8((class_rev >> 24) & 0xFF)
		pci_subclass := u8((class_rev >> 16) & 0xFF)
		pci_revision := u8(class_rev & 0xFF)
		pci_loc := rd.Pci_Location{bus = u8(place.bus), device = u8(place.device), function = u8(place.function)}
		if tbl := disk_grant_table_of(principals.MACHINE); tbl != nil {
			if dg, matched := rd.device_grant_table_find_matching(&tbl.device_grants, u16(identity & 0xFFFF), u16(identity >> 16), pci_class, pci_subclass, pci_revision, pci_loc); matched {
				effective_from_disk = dg.from_disk
				effective_serial = dg.serial
				effective_allow_shared = dg.allow_shared_iommu_group
				effective_group_id = dg.iommu_group_id
			}
		}
	}
	// Hard IOMMU gate: zero disk/third-party device services start unless an
	// active hardware IOMMU unit covers the device's IOMMU group; shared
	// hardware groups require an explicit matching group grant unless one
	// boot-image combined owner service holds every endpoint behind a
	// conventional bridge.
	effective_combined_owner := behind_conventional_bridge && !effective_from_disk
	gate_ref := rd.device_grant_iommu_gate_allows(
		effective_from_disk,
		armed.iommu_covered,
		armed.iommu_group_id,
		armed.shared_iommu_group,
		effective_allow_shared,
		effective_group_id,
	)
	if gate_ref == .No_Iommu_Coverage {
		system.log_fact(.Warning, Device_Grant_Refused_No_Iommu{bus = u64(place.bus), device = u64(place.device), service = module_name_field(service_name)})
		device_arm_undo(&armed)
		driver^ = {}
		return nil, 0, .Grant_Or_Right_Missing
	}
	if gate_ref == .Invalid_Iommu_Group_Flag && !effective_combined_owner {
		system.log_fact(.Warning, Device_Grant_Refused_Shared_Group{bus = u64(place.bus), device = u64(place.device), group = u64(armed.iommu_group_id), service = module_name_field(service_name)})
		device_arm_undo(&armed)
		driver^ = {}
		return nil, 0, .Grant_Or_Right_Missing
	}
	effective_shared_granted := armed.shared_iommu_group && effective_allow_shared && armed.iommu_group_id != 0 && effective_group_id == armed.iommu_group_id
	if armed.iommu_group_id != 0 {
		for &item in started {
			if item.process != 0 && item.is_driver && item.iommu_group_id == armed.iommu_group_id {
				if !(item.shared_group_granted && effective_shared_granted) {
					system.log_fact(.Warning, Device_Grant_Refused_Shared_Group{bus = u64(place.bus), device = u64(place.device), group = u64(armed.iommu_group_id), service = module_name_field(service_name)})
					device_arm_undo(&armed)
					driver^ = {}
					return nil, 0, .Wrong_State
				}
			}
		}
	}
	if firmware_memory != 0 {
		// Firmware blobs are always delivered read-only (never Write or Execute).
		system.grant_put(&context_grants, pci.GRANT_FIRMWARE, {firmware_memory, {.Read}})
		system.value_put(&values, pci.VALUE_FIRMWARE_BYTES, firmware_bytes)
		system.value_put(&values, pci.VALUE_FIRMWARE_COUNT, firmware_count)
	}
	if kind.role == .Network_Device {
		network_device_windows = armed.windows
	}
	ring_memory, status = system.memory_create(ring.pages(kind.ring_capacity))
	if status == .Succeeded {
		system.grant_put(&context_grants, kind.ring_role, {ring_memory, {.Read, .Write}})
		driver_mappings: [1]system.Mapping
		driver_mapping_count := 0
		fresh_bytes_page_give(driver, driver_mappings[:], &driver_mapping_count, &values)
		budget_ok: bool
		if context_refused(service_name, &context_grants, &values) {
			status = .Wrong_State
		} else if driver_budget, budget_ok = budget_of(image_file_checked(service_name), service_name); !budget_ok {
			status = .Budget_Or_Capacity_Exhausted
		} else {
			driver.process, status = system.process_start(image_file_checked(service_name), service_name, context_grants.grants, random.values_with_seed(&process_generator, values.values), driver_budget.amounts, driver_mappings[:driver_mapping_count], &prepared, load_source(), ready = &driver.ready)
		}
	}
	if status != .Succeeded {
		fresh_bytes_forget(driver)
		device_arm_undo(&armed)
		if ring_memory != 0 {
			system.close(ring_memory)
		}
		driver^ = {}
		return nil, 0, status
	}
	if behind_conventional_bridge {
		driver.bridge_group = group
	}
	session_table_record_slot(driver)
	start_budget_note(driver, driver_budget)
	driver.start_grant_set = start_grant_set
	driver.granted = {.Log}
	driver.from_disk = effective_from_disk
	driver.device_grant_serial = effective_serial
	driver.shared_group_granted = effective_shared_granted
	driver.combined_group_owner = effective_combined_owner
	copy(driver.name[:len(driver.name) - 1], kind.name)
	if place.bus == 0 {
		system.log_fact(.Info, Device_Service_Started{service = module_name_field(kind.name), device = u64(place.device)})
	} else {
		system.log_fact(.Info, Device_Service_Started_Behind_Bridge{service = module_name_field(kind.name), device = u64(place.device), bus = u64(place.bus)})
	}
	if behind_conventional_bridge {
		system.log_fact(.Info, Bridge_Registers_Held{bus = u64(group.first_bus), other_devices = u64(bridge_device_count), service = module_name_field(kind.name)})
	}
	device_arm_keep(driver, &armed)
	return driver, ring_memory, .Succeeded
}

// The slots of the context where this service puts a virtio device. A
// device service has the layout of package pci. The input service keeps the
// PS/2 controller in the slots of the interrupt, the queues and the machine
// of that layout, so its tablet takes those three in other slots.
Device_Context_Layout :: struct {
	interrupt:     int,
	queues:        int,
	machine:       int,
	configuration: int,
	first_bar:     int, // first_bar + n: the registers in BAR n.
}

DEVICE_SERVICE_LAYOUT :: Device_Context_Layout {
	interrupt     = pci.GRANT_INTERRUPT,
	queues        = pci.GRANT_QUEUES,
	machine       = pci.GRANT_MACHINE,
	configuration = pci.GRANT_CONFIGURATION,
	first_bar     = pci.GRANT_BAR,
}

// A device that device_arm armed for a process that is not started yet.
// Its bus master is on, its message interrupt is entry 0 of its table, and
// the handles of made are in the context grants of the process.
Armed_Device :: struct {
	place:              pci.Place,
	identity:           u32,
	bars:               [pci.BAR_COUNT]pci.Bar,
	granted_bars:       [rd.PCI_BAR_CAPACITY]rd.Device_Bar_Range,
	granted_bar_count:  u8,
	interrupt_vector:   u32,
	table_bar:          u32,
	pending_bar:        u32,
	flr_capable:        bool,
	iommu_covered:      bool,
	iommu_group_id:     u32,
	shared_iommu_group: bool,
	// Each memory range of the device has device windows of the IOMMU, and
	// one range at least was read.
	windows:            bool,
	bus_master_on:      bool,
	// This service keeps the memory of the queues until the device stops
	// using it (driver_end).
	queues:             system.Handle,
	// What this service creates for the start and does not keep: the
	// interrupt, the copy of the configuration, and the memory of each BAR.
	made:               [2 + pci.BAR_COUNT]system.Handle,
}

// classified_identity_at reads the identifiers of the device at a place
// again, and gives them when the devices service classified that device
// with a role. A place whose device changed since the classification does
// not take the class of the device of before.
classified_identity_at :: proc "contextless" (place: pci.Place, role: rd.Device_Class_Role) -> (identity: u32, found: bool) {
	if !bus_classified || configuration_open() != .Succeeded {
		return 0, false
	}
	identity = pci.read_32(place, 0)
	classified, classified_found := classified_device_at(place)
	if !classified_found || classified.vendor_id != u16(identity & 0xFFFF) || classified.device_id != u16(identity >> 16) || classified.role != role {
		return 0, false
	}
	return identity, true
}

// device_arm gives the device at a place its memory and its message
// interrupt, turns its bus master on, and puts into the context grants of a
// process its interrupt, the memory of its queues, the machine, a copy of
// its configuration and the memory of each BAR, at the slots of a layout.
// On a failure, it leaves the device with no bus master, closes what it
// made, and puts no grant into the context.
device_arm :: proc "contextless" (place: pci.Place, identity: u32, layout: Device_Context_Layout, context_grants: ^system.Context_Grants) -> (armed: Armed_Device, status: call_outcome.Call_Outcome) {
	armed.place = place
	armed.identity = identity
	succeeded := false
	defer if !succeeded {
		device_arm_undo(&armed)
	}
	// The device: no line interrupt, its memory, and its message interrupt.
	command := pci.read_16(place, pci.OFFSET_COMMAND)
	pci.write_16(place, pci.OFFSET_COMMAND, command &~ pci.COMMAND_BUS_MASTER | pci.COMMAND_MEMORY | pci.COMMAND_NO_LINE_INTERRUPT)
	configuration: [pci.CONFIGURATION_SIZE / 4]u32
	for &word, index in configuration {
		word = pci.read_32(place, u32(index * 4))
	}
	bytes := transmute([pci.CONFIGURATION_SIZE]u8)configuration
	screen_bars, holds_screen := screen_device_bars(bytes[:])
	armed.bars = holds_screen ? screen_bars : pci.bars(place)
	table := pci.capability(bytes[:], .Msi_X)
	msix, msix_found := pci.msix_layout_parse(bytes[:])
	if table == 0 || !msix_found {
		return armed, .Argument_Refused
	}
	_, armed.flr_capable = pci.pcie_flr_capability_offset(bytes[:])
	// A virtio device that a process held before keeps the addresses of
	// its queues in memory that is free now: it is reset before its bus
	// master goes on, so it writes nowhere until its new holder gives it
	// queues.
	if identity & 0xFFFF == pci.VENDOR_VIRTIO && !virtio_device_reset(armed.bars, bytes[:]) {
		return armed, .Wrong_State
	}
	// Verify xHCI PCI class/subclass/prog-if (0x0C:0x03:0x30) before arming
	// an AMD Matisse or QEMU xHCI host controller.
	if (identity == (u32(pci.DEVICE_AMD_MATISSE_XHCI) << 16 | u32(pci.VENDOR_AMD)) || identity == (u32(pci.DEVICE_QEMU_XHCI) << 16 | u32(pci.VENDOR_QEMU))) && !xhci.pci_is_xhci_controller(bytes[:]) {
		return armed, .Argument_Refused
	}
	// Verify Intel Ethernet PCI class/subclass/prog-if (0x02:0x00:0x00) before
	// arming an Intel I225-V, 82576 igb, or 82574L e1000e controller.
	if identity & 0xFFFF == pci.VENDOR_INTEL &&
		(identity >> 16 == pci.DEVICE_INTEL_I225_V || identity >> 16 == pci.DEVICE_INTEL_82576_IGB || identity >> 16 == pci.DEVICE_INTEL_82574L_E1000E) &&
		!igc.pci_is_intel_ethernet(bytes[:]) {
		return armed, .Argument_Refused
	}
	table_place := configuration[(table + 4) / 4]
	armed.table_bar = msix.table_bar
	armed.pending_bar = msix.pba_bar
	if armed.table_bar >= pci.BAR_COUNT || armed.bars[armed.table_bar].size == 0 {
		return armed, .Argument_Refused
	}
	// The message interrupt of this device: the kernel names the device by
	// the base of the register that holds the table, so with interrupt
	// remapping no other device can send it.
	interrupt: system.Handle
	message: [7]u64
	interrupt, message, status = device_handle(.Message, armed.bars[armed.table_bar].address, 0)
	if status != .Succeeded {
		return armed, status
	}
	armed.made[0] = interrupt
	// Under IOMMU interrupt remapping, message[2] carries the IRTE slot index
	// (0..op.MESSAGE_CAPACITY-1) which the kernel routes to IDT vector 64 + index.
	raw_vector := u32(message[2])
	armed.interrupt_vector = raw_vector < op.MESSAGE_CAPACITY ? 64 + raw_vector : raw_vector
	{
		// Entry 0 of the table of the device: the address, the value, not masked.
		page := (armed.bars[armed.table_bar].address + u64(table_place &~ 7)) &~ (system.PAGE_SIZE - 1)
		registers, _ := device_handle(.Memory, page, 1) or_return
		defer system.close(registers)
		address := system.memory_map(registers, {.Write}) or_return
		entry := ([^]u32)(uintptr(address) + uintptr((u64(table_place &~ 7)) & (system.PAGE_SIZE - 1)))
		entry[0] = u32(message[1])
		entry[1] = u32(message[1] >> 32)
		entry[2] = u32(message[2])
		entry[3] = 0
		system.memory_unmap(address)
	}
	control := pci.read_16(place, table + 2)
	pci.write_16(place, table + 2, control &~ (1 << 14) | 1 << 15) // Enabled, not masked.
	pci.write_16(place, pci.OFFSET_COMMAND, command | pci.COMMAND_MEMORY | pci.COMMAND_BUS_MASTER | pci.COMMAND_NO_LINE_INTERRUPT)
	armed.bus_master_on = true

	// Grant page-granularity BAR sub-ranges excluding the MSI-X table and PBA
	// pages so controllers sharing BAR0 with MSI-X (such as real NVMe) receive
	// their registers without access to interrupt vector entries.
	// The kernel reports Device_Memory_Facts in facts[1] and hardware IOMMU
	// group_id in facts[2].
	windows, read_a_range := true, false
	for bar, index in armed.bars {
		if bar.size == 0 {
			continue
		}
		split, split_ref := pci.bar_split_excluding_msix(u32(index), bar, msix)
		if split_ref != .None {
			return armed, .Argument_Refused
		}
		if split.count == 0 {
			continue
		}
		sub := split.ranges[0]
		memory: system.Handle
		facts: [7]u64
		memory, facts, status = device_handle(.Memory, sub.address, sub.size / system.PAGE_SIZE)
		if status != .Succeeded {
			return armed, status
		}
		mem_facts := transmute(op.Device_Memory_Facts)facts[1]
		windows &&= .Windows in mem_facts
		armed.iommu_covered ||= .Domain in mem_facts
		armed.shared_iommu_group ||= .Shared_Group in mem_facts
		if facts[2] != 0 {
			armed.iommu_group_id = u32(facts[2])
		}
		read_a_range = true
		armed.made[2 + index] = memory
		if int(armed.granted_bar_count) < rd.PCI_BAR_CAPACITY {
			armed.granted_bars[armed.granted_bar_count] = {
				base_address = sub.address,
				page_count   = rd.device_bar_page_count_word(sub.size),
			}
			armed.granted_bar_count += 1
		}
	}
	armed.windows = windows && read_a_range
	copied := system.memory_create(1) or_return
	armed.made[1] = copied
	{
		address := system.memory_map(copied, {.Write}) or_return
		([^][pci.CONFIGURATION_SIZE]u8)(address)[0] = bytes
		system.memory_unmap(address)
	}
	armed.queues = system.memory_create(pci.QUEUE_PAGES, 0, {.Contiguous}) or_return // The device reads and writes it.
	// The grants go into the context only once every handle exists: a
	// failure then leaves no closed handle in the context.
	system.grant_put(context_grants, layout.interrupt, {armed.made[0], {.Read}})
	for index in 0 ..< pci.BAR_COUNT {
		if armed.made[2 + index] != 0 {
			system.grant_put(context_grants, layout.first_bar + index, {armed.made[2 + index], {.Read, .Write}})
		}
	}
	system.grant_put(context_grants, layout.configuration, {armed.made[1], {.Read}})
	system.grant_put(context_grants, layout.queues, {armed.queues, {.Read, .Write}})
	system.grant_put(context_grants, layout.machine, {machine, {.Physical}})
	succeeded = true
	return armed, .Succeeded
}

// virtio_device_reset writes the device status 0 in the common
// configuration of a virtio device and waits, by a count of reads, until
// the device says 0: the device then forgets its queues and its features.
// false: the device has no common configuration inside a BAR, or does not
// finish its reset.
virtio_device_reset :: proc "contextless" (bars: [pci.BAR_COUNT]pci.Bar, configuration: []u8) -> bool {
	bar, place, found := virtio.common_place(configuration)
	if !found || bars[bar].size == 0 || !virtio.region_fits(u64(place), u64(virtio.COMMON_CONFIG_SIZE), bars[bar].size) {
		return false
	}
	start := bars[bar].address + u64(place)
	first_page := start &~ (system.PAGE_SIZE - 1)
	last_page := (start + u64(virtio.COMMON_CONFIG_SIZE) - 1) &~ (system.PAGE_SIZE - 1)
	registers, _, status := device_handle(.Memory, first_page, (last_page - first_page) / system.PAGE_SIZE + 1)
	if status != .Succeeded {
		return false
	}
	defer system.close(registers)
	address, map_status := system.memory_map(registers, {.Write})
	if map_status != .Succeeded {
		return false
	}
	defer system.memory_unmap(address)
	device := virtio.Device{common = uintptr(address) + uintptr(start - first_page)}
	virtio.status_write(&device, 0)
	return virtio.reset_done(&device)
}

// device_arm_handles_close closes the handles that device_arm made for the
// start: the process holds its own.
device_arm_handles_close :: proc "contextless" (armed: ^Armed_Device) {
	for &handle in armed.made {
		if handle != 0 {
			system.close(handle)
			handle = 0
		}
	}
}

// device_arm_undo takes the device back when its process did not start:
// the bus master goes off before the memory of the queues is freed, so the
// device never writes to a freed page.
device_arm_undo :: proc "contextless" (armed: ^Armed_Device) {
	if armed.bus_master_on {
		current := pci.read_16(armed.place, pci.OFFSET_COMMAND)
		pci.write_16(armed.place, pci.OFFSET_COMMAND, current &~ pci.COMMAND_BUS_MASTER)
		armed.bus_master_on = false
		if armed.flr_capable {
			_ = pci.flr_execute(armed.place)
		}
	}
	if armed.queues != 0 {
		system.close(armed.queues)
		armed.queues = 0
	}
	device_arm_handles_close(armed)
}

// device_arm_keep records the device in the place of its started process:
// the stop of the process then turns its bus master off, runs PCIe FLR if
// supported, and frees its queues (driver_end), and the devices service binds
// it to the process.
device_arm_keep :: proc "contextless" (slot: ^Started, armed: ^Armed_Device) {
	slot.is_driver = true
	slot.bus_master_active = true
	slot.flr_capable = armed.flr_capable
	slot.iommu_covered = armed.iommu_covered
	slot.iommu_group_id = armed.iommu_group_id
	slot.shared_iommu_group = armed.shared_iommu_group
	slot.device = armed.place
	slot.queues = armed.queues
	armed.bus_master_on = false
	armed.queues = 0
	devices_bind_tell(slot, armed)
}

// The display registers of the standard VGA, mapped while the compositor
// flips between two screen pages: a failure of the start shows the page 0
// again, where this service draws the boot display
// (src/md/infrastructure/whole_frame.md). nil: the compositor writes the
// framebuffer of the firmware, and the display always shows the page 0.
display_registers_address: rawptr
display_screen_height: int

// display_open finds the standard VGA of the machine and gives what the
// compositor needs to flip between two screen pages: the memory of the two
// pages, which starts with the framebuffer of the firmware, and the memory
// of the registers of the VGA. It gives 0 and 0, with one line, when the
// machine has no such device or when its mode holds no two pages: the
// compositor then gets the framebuffer of the firmware.
display_open :: proc "contextless" (framebuffer_address, width, height, pixels_per_line: u64) -> (pages_memory, registers: system.Handle) {
	if framebuffer_address == 0 || configuration_open() != .Succeeded {
		return 0, 0
	}
	place := pci.Place{device = bochs_display.PLACE_DEVICE}
	identity := pci.read_32(place, 0)
	if identity & 0xFFFF != bochs_display.VENDOR || identity >> 16 != bochs_display.DEVICE {
		system.log_fact(.Info, Standard_Vga_Absent{device = u64(bochs_display.PLACE_DEVICE)})
		return 0, 0
	}
	// The addresses only, with no size: a size turns the memory of the
	// device off while the display shows it, and under KVM it throws away
	// every nested page table of the machine
	// (src/md/infrastructure/whole_frame.md). The display registers give
	// the size of the video memory (bochs_display.screen_pages).
	video_address := pci.bar_address(place, bochs_display.VIDEO_MEMORY_BAR)
	registers_address := pci.bar_address(place, bochs_display.REGISTERS_BAR)
	page_bytes := pixels_per_line * height * size_of(u32)
	decodes_memory := pci.read_16(place, pci.OFFSET_COMMAND) & pci.COMMAND_MEMORY != 0
	if !decodes_memory || video_address != framebuffer_address || registers_address == 0 || registers_address % system.PAGE_SIZE != 0 {
		system.log_fact(.Info, Standard_Vga_Without_Framebuffer{})
		return 0, 0
	}
	status: call_outcome.Call_Outcome
	registers, _, status = device_handle(.Memory, registers_address, 1)
	if status != .Succeeded {
		return 0, 0
	}
	address, map_status := system.memory_map(registers, {.Write})
	if map_status != .Succeeded {
		system.close(registers)
		return 0, 0
	}
	display_registers := rawptr(uintptr(address) + bochs_display.DISPLAY_REGISTERS_OFFSET)
	if bochs_display.screen_pages(display_registers, width, height, pixels_per_line) < bochs_display.PAGE_COUNT {
		system.log_fact(.Info, Standard_Vga_Mode_Unknown{})
		system.memory_unmap(address)
		system.close(registers)
		return 0, 0
	}
	pages_memory, _, status = device_handle(.Display_Memory, video_address, (bochs_display.PAGE_COUNT * page_bytes + system.PAGE_SIZE - 1) / system.PAGE_SIZE)
	if status != .Succeeded {
		system.memory_unmap(address)
		system.close(registers)
		return 0, 0
	}
	display_registers_address = display_registers
	display_screen_height = int(height)
	return pages_memory, registers
}

// driver_bus_master_disable clears PCI Bus Master on the device of driver,
// stopping DMA immediately.
driver_bus_master_disable :: proc "contextless" (driver: ^Started) {
	command := pci.read_16(driver.device, pci.OFFSET_COMMAND)
	pci.write_16(driver.device, pci.OFFSET_COMMAND, command &~ pci.COMMAND_BUS_MASTER)
}

// started_process_stop stops a started process. When the process is a
// device service, PCI Bus Master is turned off before Process_Stop so the
// device makes no memory access between the stop and the reap, also on a
// machine with no IOMMU.
started_process_stop :: proc "contextless" (item: ^Started) {
	if item == nil {
		return
	}
	first_stop_ask_record(item)
	actions := device_stop.stop_decide(item.process != 0, item.is_driver, &item.bus_master_active)
	if actions.disable_bus_master_before_stop {
		driver_bus_master_disable(item)
	}
	if actions.stop_process {
		system.process_stop(item.process)
	}
}

// first_stop_ask_record records that a stop was asked of a process by
// another asker than the principal, when no stop was asked before: a close
// of its window that comes later is not the cause of its stop.
first_stop_ask_record :: proc "contextless" (item: ^Started) {
	if item.first_stop_ask == .None {
		item.first_stop_ask = principal_closes.First_Stop_Ask.Other
	}
}

// driver_end takes the device back from a device service that stopped: turns
// PCI Bus Master off if the service stopped on its own, runs PCIe FLR (after
// Process_Stop and kernel IOMMU teardown) when FLR-capable, then closes the
// memory of its queues so it returns to the budget.
driver_end :: proc "contextless" (driver: ^Started) {
	devices_release_tell(driver)
	actions := device_stop.reap_decide(driver.is_driver, &driver.bus_master_active, driver.flr_capable)
	if actions.disable_bus_master {
		driver_bus_master_disable(driver)
	}
	if actions.run_flr {
		_ = pci.flr_execute(driver.device)
	}
	if actions.close_queues {
		system.close(driver.queues)
	}
}
