{
  name = "date",
  about = "The date of the machine: this service reads the real-time clock of the machine (the CMOS clock, ports 0x70 and 0x71) at its start and each 10 seconds, and writes in the date page the date of the time 0 of the system",
  form = .Process,
  category = .Service,
}
