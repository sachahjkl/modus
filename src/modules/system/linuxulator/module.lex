// Modus Linuxulator: zero-VM user-space x86-64 Linux ELF64 loader and syscall
// translator bridged to Modus storage workspaces and terminal
// (src/md/features/linuxulator.md).
{
  name = "linuxulator",
  about = "Runs static x86-64 Linux ELF binaries directly in a Modus process by translating Linux syscalls to Modus storage and terminal services",
  form = .Process,
  category = .System_Tool,
}
