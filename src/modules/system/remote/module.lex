{
  name = "remote",
  about = "The remote service: the calls of the host (docs/MODULE_CONTRACT.md, section 4, \"A call from the host\"; docs/QUIC.md, section 7)",
  form = .Process,
  category = .System_Tool,
  imports = ["cryptography", "drawing", "text_rendering"],
  defines = { DRAWING_THROUGH_MODULE = true },
}
