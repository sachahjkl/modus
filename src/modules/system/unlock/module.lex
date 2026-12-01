{
  name = "unlock",
  about = "Live hardware security key verification bridge in unlock (src/md/features/hardware_keys.md)",
  form = .Process,
  category = .Service,
  imports = ["cryptography", "drawing", "text_rendering"],
  defines = { DRAWING_THROUGH_MODULE = true },
}
