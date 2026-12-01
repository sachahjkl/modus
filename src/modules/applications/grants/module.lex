{
  name = "grants",
  about = "The desktop Grants window (src/md/features/grants_window.md): displays active recorded grants of running processes, any active wide grant, and remembered disk grants for the current principal session, with one-click inline-confirmed revocation",
  form = .Process,
  imports = ["drawing", "text_rendering"],
  defines = { DRAWING_THROUGH_MODULE = true },
}
