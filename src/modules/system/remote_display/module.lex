{
  name = "remote_display",
  about = "The remote display: the screen of the machine for a viewer on another machine, and the keys and the pointer of that viewer (src/md/features/remote_display.md; docs/QUIC.md, \"8",
  form = .Process,
  category = .Service,
  processes = .One_On_The_Machine,
  imports = ["cryptography", "drawing"],
  defines = { DRAWING_THROUGH_MODULE = true },
}
