{
  name = "manual",
  about = "The manual: it shows the documentation of each module of the boot image",
  form = .Process,
  category = .System_Tool,
  imports = ["drawing", "text_rendering"],
  defines = { DRAWING_THROUGH_MODULE = true },
}
