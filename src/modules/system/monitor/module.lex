{
  name = "monitor",
  about = "A system tool: the memory of the machine and the processes that run, as a picture that changes twice per second",
  form = .Process,
  category = .System_Tool,
  imports = ["drawing", "text_rendering"],
  defines = { DRAWING_THROUGH_MODULE = true },
}
