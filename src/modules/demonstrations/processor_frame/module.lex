// Log_Only: no window; modustool measure starts it and reads its measures.
{
  name = "processor_frame",
  about = "The cost of a frame at 1920 x 1080 on the processor, with no GPU",
  form = .Process,
  imports = ["drawing", "text_rendering"],
  defines = { DRAWING_THROUGH_MODULE = true },
  menu = .Log_Only,
}
