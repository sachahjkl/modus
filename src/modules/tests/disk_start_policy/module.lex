// A start policy in the store `module_files` only: principal 0 chooses
// it, and the next start runs it (src/md/features/start_policy.md).
{
  name = "disk_start_policy",
  about = "A start policy that is not in the boot image: the test of a start policy from the disk (src/md/features/start_policy.md, \"A start policy from the disk\")",
  form = .Process,
  placement = .Data_Disk,
}
