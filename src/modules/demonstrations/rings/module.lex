{
  name = "rings",
  about = "A demonstration of communication between processes: a ring is the one way that processes communicate, and a process reaches only the rings that it was given",
  form = .Process,
  imports = ["drawing", "text_rendering"],
  defines = { DRAWING_THROUGH_MODULE = true },
}
