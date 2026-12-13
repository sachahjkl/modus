# Native SSH server

An explicit signed image resource authorizes one Ed25519 public key for
the account `modus`. Its only permission is the read-only SSH exec
request `status`. Never forward commands to the machine console or give
the process a store, shell, forwarding, or process start right. Reject
other users, keys and requests. A key probe is not authentication.
Verify the signature over the session identifier and exact request.
A connection owns its authentication state until teardown.

Use the existing SSH codec, Curve25519 with SHA-256, Ed25519 and the
OpenSSH ChaCha20-Poly1305 packet format. Generate a fresh host identity
per service start with processor-grade entropy or better. Report only
the public host key on the local log for out-of-band pinning. Never
include a private key in an image. Stop before sequence exhaustion.
A future persistent host identity needs access to sealed storage.

The TCP grant listens on port 22. Start this service only in the SSH
test image. Forward only a loopback host port to the guest. The
interoperability test uses OpenSSH and pins the guest host key.
Check refusal before a successful connection to the same process.
The test does not need an Acer, an Internet connection or a user key.
