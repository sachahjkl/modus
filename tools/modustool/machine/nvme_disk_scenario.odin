package machine

import "modustool:build"
import "modustool:foundation"

// The NVMe disk (src/md/features/device_services.md): two machines whose
// data disk is the NVMe controller of QEMU at the place of the data disk,
// on one image. The block service finds the class of the controller and
// serves the block ring with it; the storage service reads it as it reads
// the virtio disk. The first machine formats the new disk and commits one
// object; the second one starts from that image and reads the object back,
// so each byte went to the device and came back through the controller.

TEST_OUTPUT_NVME_DISK :: foundation.BUILD_FOLDER + "/test_output_nvme_disk_%d.txt"
TEST_NVME_DISK :: foundation.BUILD_FOLDER + "/test_nvme_disk.img"

NVME_DISK_OBJECT :: "nvme"
NVME_DISK_TEXT :: "kept on the nvme disk"

// The line of the block service on the NVMe controller: the I/O queue of
// the controller has 32 entries (NVME_IO_QUEUE_SIZE of
// src/modules/system/block/nvme_runtime.odin), one less in flight, so the
// line is not the line of a virtio disk.
NVME_DISK_READY :: "block: ok, 16384 blocks of 4096 bytes, a queue of 32, 31 requests in flight at most, flush: yes"

@(rodata)
scenario_nvme_disk_first := [?]Step {
	{kind = .Wait, text = NVME_DISK_READY, any_order = true},
	{kind = .Wait, text = "storage: ok, a new disk: generation 1, 16384 blocks", any_order = true},
	{kind = .Wait, text = "compositor: surface console", any_order = true},
	{kind = .Front, text = "console"},
	{kind = .Type, text = "connect(\"storage\")"},
	{kind = .Wait, text = "[console]   module     storage"},
	{kind = .Type, text = "storage.write(0, \"" + NVME_DISK_OBJECT + "\", \"" + NVME_DISK_TEXT + "\")"},
	{kind = .Wait, text = "> storage.write(0, \"" + NVME_DISK_OBJECT + "\", \"" + NVME_DISK_TEXT + "\")"},
	{kind = .Generation, text = "[console] "},
	{kind = .Type, text = "shutdown()"},
	{kind = .Wait, text = "kernel: the machine stops with code 0"},
}

@(rodata)
scenario_nvme_disk_second := [?]Step {
	{kind = .Wait, text = NVME_DISK_READY, any_order = true},
	// Not a new disk: the open found the root that the first machine wrote.
	{kind = .Wait, text = "storage: ok, generation ", any_order = true, fails_on = "storage: ok, a new disk"},
	{kind = .Wait, text = "compositor: surface console", any_order = true},
	{kind = .Front, text = "console"},
	{kind = .Type, text = "connect(\"storage\")"},
	{kind = .Wait, text = "[console]   module     storage"},
	{kind = .Type, text = "storage.read(0, \"" + NVME_DISK_OBJECT + "\")"},
	{kind = .Wait, text = "[console] " + NVME_DISK_TEXT},
	{kind = .Quit},
}

nvme_disk_tests_run :: proc(part: ^Test_Part_Run) -> bool {
	disk_prepare(TEST_NVME_DISK, build.DATA_DISK_SIZE, true) or_return
	machine_test(part, scenario_nvme_disk_first[:], {volume = build.BOOT_VOLUME, output = self_test_file(TEST_OUTPUT_NVME_DISK, 1), exit_status = build.MACHINE_STOP_OK, data_disk = TEST_NVME_DISK, data_disk_interface = .Nvme}) or_return
	return machine_test(part, scenario_nvme_disk_second[:], {volume = build.BOOT_VOLUME, output = self_test_file(TEST_OUTPUT_NVME_DISK, 2), exit_status = 0, data_disk = TEST_NVME_DISK, data_disk_interface = .Nvme})
}

// A binary of the tool runs the test part nvme_disk only when it holds this
// file (test_parts.odin, test_part_scenario_register).
@(init)
nvme_disk_test_part_register :: proc "contextless" () {
	test_part_scenario_register("nvme_disk", nvme_disk_tests_run)
}
