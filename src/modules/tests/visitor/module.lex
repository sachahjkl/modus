// It is not in the boot image: the tool writes its file in the store
// `module_files` of a data disk, and the root service starts it from there
// (disk_processes.odin).
{
  name = "visitor",
  about = "A module that is not in the boot image: the test of a disk process (docs/MODULE_CONTRACT.md, \"A module from a disk\")",
  form = .Process,
  placement = .Data_Disk,
}
