{
  name = "quic_echo",
  about = "A QUIC echo server: QUIC in the process, over a datagram endpoint with a listen grant of UDP",
  form = .Process,
  imports = ["cryptography", "drawing", "text_rendering"],
  defines = { DRAWING_THROUGH_MODULE = true },
}
