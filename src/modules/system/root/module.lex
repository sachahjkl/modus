// The root service imports nothing, as the kernel starts it with no
// loader: it compiles the written part of the text in.
{
  name = "root",
  about = "Live delegated service tracking and restart supervision in the root core (src/md/api/root_service_split.md)",
  form = .Process,
  category = .Service,
  defines = { WRITTEN_SHAPING_COMPILED_IN = true },
}
