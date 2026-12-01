// The module of the operation sequences and its runner: only the boot
// image of the operation sequences holds them, and the root service
// starts nothing else there.
{
  name = "operation_sequence_runner",
  about = "The runner of one operation sequence (src/md/infrastructure/kernel_fuzzing.md, \"The processes in the machine\")",
  form = .Process,
  boot_image = "operation_sequences",
}
