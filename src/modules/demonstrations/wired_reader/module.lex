// The demonstration pair of the start list: the default start list
// starts the reader, then the writer, whose start carries the wiring
// row between them (src/md/features/module_outputs.md, "The wiring rows
// of a start list").
// Partner_Only: the start list wires it to wired_writer.
{
  name = "wired_reader",
  about = "The reader of a pair of modules that the start list wires together",
  form = .Process,
  menu = .Partner_Only,
}
