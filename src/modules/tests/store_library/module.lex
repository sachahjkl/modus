// A library module and a process that imports it, both in the store
// `module_files` only: the root service finds the import by the hash of
// its bytes (disk_processes.odin).
{
  name = "store_library",
  about = "A library module that no boot image holds: the test of an import of a disk process from the store `module_files` (docs/MODULE_CONTRACT.md, \"A module from a disk\")",
  form = .Library,
  placement = .Data_Disk,
}
