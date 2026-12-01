let kernel = {
    name = "kernel",
    about = "The kernel: the handle table, memory, the scheduler, the rings and the waits, the device grants and the interrupts (docs/ARCHITECTURE.md, \"Kernel systems\")",
    form = .Kernel,
    placement = .Boot_Volume,
    defines = {},
  } in
[
  kernel,
  // The same kernel with the check of the instruction address before a
  // return to a process skipped, for one machine of `test return_fault`
  // only: its boot volume is BOOT_VOLUME_WITHOUT_RETURN_CHECK, and
  // machine_test refuses the line of this kernel in every other machine.
  kernel with {
    name = "kernel_without_return_check",
    defines = { TEST_BUILD_SKIPS_THE_INSTRUCTION_ADDRESS_CHECK = true },
  },
  // The counted kernel: an edge counter at each edge, which counts the
  // code of the runner of the operation sequences, for `fuzz operations`
  // only. Its boot volume is BOOT_VOLUME_OPERATION_FUZZING
  // (src/md/infrastructure/kernel_fuzzing.md, "The test kernel").
  kernel with {
    name = "kernel_edge_counters",
    defines = { KERNEL_EDGE_COUNTERS = true },
  },
]
