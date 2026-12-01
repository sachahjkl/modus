{
  name = "close_unanswered",
  about = "A test window that never answers the close, so the compositor stops it at the bound of the close",
  form = .Process,
  imports = ["drawing", "text_rendering"],
  defines = { DRAWING_THROUGH_MODULE = true },
}
