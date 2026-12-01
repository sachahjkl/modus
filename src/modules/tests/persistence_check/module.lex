{
  name = "persistence_check",
  about = "A test process that keeps its state when it stops and when the machine stops: a note and a count, in its private store",
  form = .Process,
  imports = ["drawing", "text_rendering"],
  defines = { DRAWING_THROUGH_MODULE = true },
}
