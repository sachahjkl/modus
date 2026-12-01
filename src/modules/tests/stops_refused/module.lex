// The two rows of the test of the restarts of a start policy: each stops
// itself at once, one with Refused and one with Failed. Only the image
// of that test holds them.
{
  name = "stops_refused",
  about = "A row of the test of the restarts of a start policy (src/md/features/start_policy.md, \"The subtle points\")",
  form = .Process,
  boot_image = "missing_console",
}
