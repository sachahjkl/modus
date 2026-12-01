{
  name = "paint",
  about = "A paint program: brushes, an eraser, a palette and a custom color, the tools line, rectangle, ellipse and fill, undo and redo, and pictures in the private store of the process",
  form = .Process,
  imports = ["drawing", "text_rendering"],
  defines = { DRAWING_THROUGH_MODULE = true },
}
