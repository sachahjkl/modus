{
  name = "terminal",
  about = "The terminal: it shows the text that a process gives as records, and it gives the keys that the input types to that process (src/library/modus/terminal)",
  form = .Process,
  category = .Service,
  imports = ["drawing", "text_rendering"],
  defines = { DRAWING_THROUGH_MODULE = true },
}
