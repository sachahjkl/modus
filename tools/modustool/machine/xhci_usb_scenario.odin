package machine

import "modustool:build"
import "modustool:foundation"

// The USB 3.0 xHCI host controller under AMD-Vi IOMMU
// (src/md/features/device_services.md): QEMU boots with amd-iommu
// (dma-remap=on, intremap=on), a qemu-xhci controller at pci.USB_XHCI_DEVICE
// (whose BAR0 shares its top page with MSI-X Table and PBA), and a USB HID
// keyboard attached on port 1. The root service grants the MSI-X-excluded BAR0
// sub-range and starts usb_xhci; usb_xhci resets the controller, sets up DCBAA,
// Command Ring, and Event Ring under AMD-Vi, enumerates the USB keyboard via
// Enable Slot / Address Device / GET_DESCRIPTOR with zero IOMMU DMA faults,
// and shuts down cleanly.

TEST_OUTPUT_XHCI_USB :: foundation.BUILD_FOLDER + "/test_output_xhci_usb.txt"

@(rodata)
scenario_xhci_usb := [?]Step {
	{kind = .Wait, text = "kernel: IOMMU: an I/O virtualization table of AMD, 1 units, ", fails_on = "kernel: no IOMMU"},
	{kind = .Wait, text = "kernel: IOMMU: translation on, 1 units, ", fails_on = "kernel: no IOMMU"},
	{kind = .Wait, text = "kernel: IOMMU: interrupt remapping on: a device sends only the message interrupts that its service was given", fails_on = "kernel: IOMMU: no interrupt remapping"},
	{kind = .Wait, text = "root: started usb_xhci for the USB host controller at PCI bus 0 device 24 function 0", any_order = true, fails_on = "kernel: a DMA fault of the device "},
	{kind = .Wait, text = "usb_xhci: port 5 slot 1 speed ", any_order = true, fails_on = "kernel: a DMA fault of the device "},
	{kind = .Wait, text = "usb_xhci: ok, xHCI 256, 4 slots, 8 ports, 1 USB device(s) enumerated", any_order = true, fails_on = "kernel: a DMA fault of the device "},
	{kind = .Wait, text = "root: started usb_hid over modus:contract/usb", any_order = true, fails_on = "kernel: a DMA fault of the device "},
	{kind = .Wait, text = "usb_hid: ok, bound boot mouse on port 5 slot 1 grant ", any_order = true, fails_on = "kernel: a DMA fault of the device "},
	{kind = .Wait, text = "usb_hid: initial boot report decoded (", any_order = true, fails_on = "kernel: a DMA fault of the device "},
	{kind = .Wait, text = "compositor: window console is shown", any_order = true, fails_on = "kernel: a DMA fault of the device "},
	{kind = .Type, text = "shutdown()"},
	{kind = .Wait, text = "kernel: the machine stops with code 0", fails_on = "kernel: a DMA fault of the device "},
}

xhci_usb_tests_run :: proc(part: ^Test_Part_Run) -> bool {
	return machine_test(part, scenario_xhci_usb[:], {
		volume      = build.BOOT_VOLUME,
		output      = TEST_OUTPUT_XHCI_USB,
		exit_status = build.MACHINE_STOP_OK,
		iommu       = .Amd,
		usb_xhci    = true,
	})
}

// A binary of the tool runs the test part xhci_usb only when it holds this
// file (test_parts.odin, test_part_scenario_register).
@(init)
xhci_usb_test_part_register :: proc "contextless" () {
	test_part_scenario_register("xhci_usb", xhci_usb_tests_run)
}
