// The drawing of a window, for each module below that imports it.
// The written part of the text (src/md/features/text_rendering.md,
// "Where the written shaping lives"): one copy, which each module that
// draws text imports.
{
  name = "text_rendering",
  about = "The text rendering as a module (src/md/features/text_rendering.md, \"The library module\"): each export calls one function of src/library/modus/text_rendering over the bytes and the tables of the caller",
  form = .Library,
  defines = { WRITTEN_SHAPING_COMPILED_IN = true },
}
