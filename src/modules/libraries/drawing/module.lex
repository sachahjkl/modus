// A library module has no import slot, so the drawing module compiles
// the written part of the text in.
{
  name = "drawing",
  about = "The drawing module: the damage of a frame and the draw of its records, for each process that imports it (docs/INTERFACE.md, section 7)",
  form = .Library,
  defines = { WRITTEN_SHAPING_COMPILED_IN = true },
}
