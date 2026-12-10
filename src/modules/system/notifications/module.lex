{
  name = "notifications",
  about = "The desktop notifications service: toast stack, notification center, history ring, per-source rate limits, and Do-Not-Disturb",
  form = .Process,
  category = .Service,
  imports = ["drawing", "text_rendering"],
  defines = { DRAWING_THROUGH_MODULE = true },
}
