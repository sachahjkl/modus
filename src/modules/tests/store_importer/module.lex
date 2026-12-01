{
  name = "store_importer",
  about = "A disk process that imports a library module of the store `module_files`: the test of the import scan (docs/MODULE_CONTRACT.md, \"A module from a disk\")",
  form = .Process,
  imports = ["store_library", "text_rendering"],
  placement = .Data_Disk,
}
