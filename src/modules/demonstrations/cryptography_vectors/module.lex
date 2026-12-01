{
  name = "cryptography_vectors",
  about = "The module `cryptography` as it ships, at work on known vectors",
  form = .Process,
  imports = ["cryptography", "drawing", "text_rendering"],
  defines = { DRAWING_THROUGH_MODULE = true },
}
