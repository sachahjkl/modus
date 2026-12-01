// It takes nearly every page of the machine and stops the machine at its
// end: only the image of its test holds it, so no start policy of
// another image can start it.
{
  name = "shortage",
  about = "The real shortage of page frames: the frame caches of the processors drained so that a take that cannot fail succeeds (docs/ARCHITECTURE.md, \"The frame caches\")",
  form = .Process,
  boot_image = "shortage",
}
