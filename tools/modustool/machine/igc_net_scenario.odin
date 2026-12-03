package machine

import "modustool:build"
import "modustool:foundation"

// The Intel IGB/IGC Ethernet controller under AMD-Vi IOMMU
// (src/md/features/device_services.md): QEMU boots with amd-iommu
// (dma-remap=on, intremap=on) and an Intel 82576 (`igb`, PCI 8086:10C9) NIC
// behind a PCIe root port. Launching `net` starts `network` and `frame`;
// `frame` detects the Intel NIC, drives it via `driver:igc` (CTRL.RST, MAC
// read from RAL0/RAH0, TX/RX descriptor rings under AMD-Vi), completes live
// DHCP, ARP, ICMP echo, and UDP echo over the hardware rings with zero IOMMU
// DMA faults, and shuts down cleanly.

TEST_OUTPUT_IGC_NET :: foundation.BUILD_FOLDER + "/test_output_igc_net.txt"

@(rodata)
scenario_igc_net := [?]Step {
	{kind = .Wait, text = "kernel: IOMMU: an I/O virtualization table of AMD, 1 units, ", fails_on = "kernel: no IOMMU"},
	{kind = .Wait, text = "kernel: IOMMU: translation on, 1 units, ", fails_on = "kernel: no IOMMU"},
	{kind = .Wait, text = "kernel: IOMMU: interrupt remapping on: a device sends only the message interrupts that its service was given", fails_on = "kernel: IOMMU: no interrupt remapping"},
	{kind = .Wait, text = "compositor: surface console", any_order = true, fails_on = "kernel: a DMA fault of the device "},
	{kind = .Launch, text = "net"},
	{kind = .Wait, text = "root: started frame for the device at the place 0 of the bus ", any_order = true, fails_on = "kernel: a DMA fault of the device "},
	{kind = .Fact, process = "frame", fact = "frame_service.Device_Ready_Link_Up", condition = "hardware_address = \"52:54:00:12:34:56\"", any_order = true},
	{kind = .Wait, text = "frame: ok, the hardware address 52:54:00:12:34:56, the link is up, queues of 64 and 64, 63 places for frames that arrive", any_order = true, fails_on = "kernel: a DMA fault of the device "},
	{kind = .Wait, text = "network: ok, the hardware address 52:54:00:12:34:56, the link is up", any_order = true, fails_on = "kernel: a DMA fault of the device "},
	{kind = .Wait, text = "network: the address 10.0.2.15/24 from DHCP, the gateway 10.0.2.2, a lease of ", any_order = true, fails_on = "kernel: a DMA fault of the device "},
	{kind = .Wait, text = "net: ARP: who has 10.0.2.2: the gateway answered ", any_order = true, fails_on = "kernel: a DMA fault of the device "},
	{kind = .Wait, text = "net: ICMP echo to 10.0.2.2, 56 bytes: the echo reply came in ", any_order = true, fails_on = "kernel: a DMA fault of the device "},
	{kind = .Wait, text = "net: UDP to 10.0.2.2 port 7, 41 bytes: the same 41 bytes came back from 10.0.2.2 port 7 in ", any_order = true, fails_on = "kernel: a DMA fault of the device "},
	{kind = .Front, text = "console"},
	{kind = .Type, text = "shutdown()"},
	{kind = .Wait, text = "kernel: the machine stops with code 0", fails_on = "kernel: a DMA fault of the device "},
}

igc_net_tests_run :: proc(part: ^Test_Part_Run) -> bool {
	return machine_test(part, scenario_igc_net[:], {
		volume                   = build.BOOT_VOLUME,
		output                   = TEST_OUTPUT_IGC_NET,
		exit_status              = build.MACHINE_STOP_OK,
		iommu                    = .Amd,
		network_device_interface = .Intel_Igb,
	})
}

// A binary of the tool runs the test part igc_net only when it holds this
// file (test_parts.odin, test_part_scenario_register).
@(init)
igc_net_test_part_register :: proc "contextless" () {
	test_part_scenario_register("igc_net", igc_net_tests_run)
}
