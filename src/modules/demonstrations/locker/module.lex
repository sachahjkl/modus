// Partner_Only: locks starts the lockers that load the kernel.
{
  name = "locker",
  about = "A module that the process `locks` starts several times, to load the kernel from several processes at one time (package modus:lockers)",
  form = .Process,
  menu = .Partner_Only,
}
