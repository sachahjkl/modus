{
  name = "ranges",
  about = "A test of the large objects of a store (docs/STORAGE.md, \"Large objects\"): an object of 8 GiB made by three range writes holds a few blocks; 1000 small writes at scrambled offsets and one commit hash and write what they touched, not the whole object; a version keeps its bytes; a cut and an extension; the refusals; the same object of 1 MiB under two names takes the blocks of one (docs/STORAGE.md, \"4.7 The same object one time\")",
  form = .Process,
}
