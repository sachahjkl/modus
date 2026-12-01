{
  name = "debugger_window",
  about = "The window of the debugger: the threads, the stack, the variables, the source lines and the memory of a process, with no line to type in the console (docs/TOOLS.md, \"The window of the debugger\")",
  form = .Process,
  category = .Developer_Tool,
  imports = ["drawing", "text_rendering"],
  defines = { DRAWING_THROUGH_MODULE = true },
}
