# Native SSH server

The signed image binds two distinct Ed25519 keys to the account `modus`.
The required `ssh_authorized` key permits only the exact exec request
`status`. The optional `ssh_shutdown` key permits only `shutdown`.
Reject malformed resources and duplicate keys. Bind the permission to
the session only after signature verification. Never share it between clients.

Root grants the listener only the Stop machine right, and only when the
signed shutdown key is present and distinct. The status-only image has
no machine handle for SSH. Machine_Stop has no reboot mode. Use the same
clean stop as the console, after TCP acknowledges the complete SSH reply.
Exit status zero acknowledges the request. The test also requires QEMU's
clean exit, so a dropped connection or a guest crash cannot pass.
Never forward commands to the machine console or give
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

The TCP grant listens on port 22. The diskless Wi-Fi image can opt in
by signing an explicit client public key. Start the listener after the
network service confirms an IPv4 address. Skipping Wi-Fi or omitting
the key starts no listener. A relay on the LAN transports the SSH
connection without holding a client private key.

The VM test forwards only a loopback host port to the guest. The
interoperability test uses OpenSSH and pins the guest host key.
Check refusal before a successful connection to the same process.
The test does not need an Acer, an Internet connection or a user key.
