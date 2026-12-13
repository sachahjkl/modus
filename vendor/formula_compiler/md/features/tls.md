# TLS 1.3 and X.509 Verification (`std:net/tls`)

`std:net/tls` provides a pure-Formula TLS 1.3 (RFC 8446) client and server with zero C dependencies.

## Purpose

A Formula program must connect to public HTTPS servers (Let's Encrypt, GitHub, Cloudflare, and similar infrastructure) with verified certificate chains and OS root CAs, without calling OpenSSL or external binaries.

## Layered Design

1. **Cryptographic primitives (`std:crypto/*`)**: freestanding, zero-allocation, zero OS imports.
   - `std:crypto/sha512`: SHA-512 and SHA-384 (FIPS 180-4).
   - `std:crypto/hmac` and `std:crypto/hkdf`: HMAC/HKDF over both SHA-256 and SHA-384.
   - `std:crypto/aes`: AES-128-GCM and AES-256-GCM (FIPS 197, SP 800-38D).
   - `std:crypto/p256`: NIST P-256 (`secp256r1`) field and curve arithmetic, ECDHE, and ECDSA-SHA256 verification.
   - `std:crypto/p384`: NIST P-384 (`secp384r1`) field and curve arithmetic and ECDSA-SHA384 verification.
   - `std:crypto/rsa`: big-integer Montgomery modular exponentiation up to 4096-bit moduli, RSASSA-PSS (SHA-256/384/512), and RSASSA-PKCS1-v1_5 (SHA-256/384/512) verification.
   - `std:crypto/ed25519` and `std:crypto/x25519`: Ed25519 signatures and X25519 key exchange.
2. **Protocol & X.509 core (`library/net/tls/tls.fm`, `x509.fm`)**: freestanding, zero OS imports, usable in `#run`, Linux, Windows, UEFI, and Modus.
   - Protocol versions: TLS 1.3 (RFC 8446, preferred) and TLS 1.2 (RFC 5246) with AEAD ECDHE suites (`TLS_ECDHE_{ECDSA,RSA}_WITH_{AES_128_GCM_SHA256,AES_256_GCM_SHA384,CHACHA20_POLY1305_SHA256}`), Extended Master Secret (RFC 7627), Renegotiation Info (RFC 5746), and RFC 8446 Section 4.1.3 downgrade protection.
   - Handshake reassembly uses a temporary 64 KiB scratch buffer (`HANDSHAKE_BUFFER_CAPACITY :: 65536`, attached via `client_set_handshake_buffer` and freed immediately when connected) with a compact 2 KiB inline fallback inside `Client_State`.
   - Cipher suites: `Tls_Aes_128_Gcm_Sha256` (0x1301), `Tls_Aes_256_Gcm_Sha384` (0x1302), `Tls_Chacha20_Poly1305_Sha256` (0x1303).
   - Key exchange: `X25519` (0x001D) and `Secp256r1` (0x0017), including RFC 8446 `HelloRetryRequest` with `Message_Hash` transcript replacement and `cookie` echoing.
   - `CertificateVerify` schemes: `Ecdsa_Secp256r1_Sha256`, `Ecdsa_Secp384r1_Sha384`, `Ecdsa_Secp521r1_Sha512`, `Rsa_Pss_Rsae_Sha256/384/512`, `Rsa_Pss_Pss_Sha256/384/512`, and `Ed25519`.
   - `signature_algorithms_cert` advertises the above plus `Rsa_Pkcs1_Sha256/384/512` for CA certificate chains.
   - X.509 parser (`x509.fm`) extracts full raw `issuer` and `subject` DER, `Validity` (`UTCTime` and `GeneralizedTime` to Unix seconds), `BasicConstraints` (`is_ca`, `path_len_constraint`), `KeyUsage`, `SubjectPublicKeyInfo` (Ed25519, P-256, P-384, P-521, RSA), and keeps the raw `SAN` extension DER so hostname/IP matching scans every SAN without a fixed count cap.
   - Chain verification (`x509_verify_chain`) matches leaf hostname/IP (RFC 6125 wildcards, IPv4/IPv6 SANs, no common-name fallback), checks validity timestamps, enforces `BasicConstraints` and `KeyUsage.keyCertSign`, and cryptographically verifies every link up to a trusted root.
3. **Trust store & OS CA roots (`trust_store.fm`, `trust_store_linux.fm`, `trust_store_windows.fm`, `trust_store_other.fm`)**:
   - `Trust_Store` holds allocator-backed parsed root certificates loaded from DER or PEM bundles (`std:encoding/base`). Unparseable or exotic legacy root entries inside system bundles are skipped so one unsupported CA does not block loading the rest.
   - Linux (`trust_store_linux.fm`): probes `SSL_CERT_FILE`, `NIX_SSL_CERT_FILE`, standard distro bundles (`/etc/ssl/certs/ca-certificates.crt`, `/etc/pki/tls/certs/ca-bundle.crt`, `/etc/ssl/ca-bundle.pem`, `/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem`, `/etc/ssl/cert.pem`), and falls back to `SSL_CERT_DIR` / `/etc/ssl/certs`.
   - Windows (`trust_store_windows.fm`): dynamically loads `crypt32.dll` via `std:sys/dynlib` and enumerates the `"ROOT"` system store (`CertOpenSystemStoreA`, `CertEnumCertificatesInStore`, `CertFreeCertificateContext`, `CertCloseStore`), reading raw DER certificates directly. Dynamic loading avoids adding a static import requirement on `crypt32.dll`.
   - Other (`trust_store_other.fm`): returns `.Unsupported_Platform`; freestanding callers pass explicit PEM or DER roots.
4. **Socket transport & opt-in OpenSSL backend (`transport.fm`, `openssl_{linux,windows,other}.fm`)**:
   - `Tls_Stream` overlaps `Client_State`, `Server_State`, and `external_storage` via `#raw_union`, decrypts application records in-place inside `rx_wire`, and chunks outgoing writes in 4 KiB records (`size_of(Tls_Stream) == 28760 B`, down from ~125 KiB).
   - `std:net/tls/openssl` provides a reusable `openssl.Context` (`context_init`, `context_destroy`, `backend_with_context`) that loads `libssl` and OS CA roots once and shares one `SSL_CTX` across connections via `tls.External_Backend.user_data`.
   - `tls_connect` and `tls_connect_verified` accept an optional `trust_store: ^Trust_Store` and `backend: Tls_Backend`, automatically supplying the current Unix timestamp from `std:temporal`.

## Client version policy

Choose one policy before sending the first ClientHello. An application
can allow both TLS versions or require exactly one. A maximum alone
cannot express TLS 1.3 only. Apply the same policy to cipher suites,
the supported versions extension, retries and the server response.
Keep the legacy version fields required on the wire by RFC 8446.

## Server identity and trust policy

A DNS name or IP address must match a subject alternative name.
A common name is display text. A server path must allow server
authentication at each certificate that restricts extended key usage.
An absent extension imposes no restriction. An empty or malformed
extension does not count as absent.

Record unknown critical extensions during parsing. Keep these certificates
in the store for reproducible packaging, but exclude them from every server
path. An unused peer certificate does not restrict another path.

An exact leaf pin grants trust only to that certificate. Every issuer,
including a trust anchor, must be a CA. Enforce certificate signing usage
when present. Count only non-self-issued intermediate CAs below each
issuer for its path length constraint.
A DER path length can exceed the host integer range. Saturate it at
the largest representable value. No path in a peer list can reach it.

The verifier and both TLS readers reject lists beyond the same peer
certificate capacity, including the leaf. Never validate a truncated
list. Each step consumes one unused intermediate, so the parsed list
bounds the walk without a separate depth limit.

A trust store can set a server distrust date on a root. This is local
trust policy, not part of the certificate DER. Compare the leaf's
notBefore time with the cutoff even when an intermediate issued the
leaf. A path through another accepted root remains eligible.

## Name constraints

Keep the permitted and excluded GeneralSubtrees as slices of the issuer's
DER. Test every DNS and IP subject alternative name below that issuer,
including names other than the requested host. The alternatives within
a permitted group form a union for each name type. Each issuer narrows
the path again. An exclusion wins over a permission.

DNS subtrees end at a label boundary. A leading dot excludes the apex.
A wildcard must fit completely inside a permitted subtree. Reject it if
even one expansion overlaps an exclusion. For IP addresses, compare the
masked address bytes. Refuse an unsupported constraint type or distance
rather than trusting a path whose restrictions the client cannot evaluate.

## Mozilla trust input

Read an explicit NSS certdata file, without consulting the host.
Pair each certificate with its trust record by the NSS SHA-1 fingerprint.
This identifier only associates the two records. The caller authenticates
the entire source separately. Never use SHA-1 for certificate signatures.
Only server-authentication delegators enter the store. Keep their distrust
dates. Reject an incomplete pair or a malformed date rather than giving
a partially loaded store to a client. The returned store owns its DER.
Preserve roots with unsupported keys for reproducible packaging. They
cannot anchor a verified path.

## ECDSA verification

The Mozilla server roots include a secp521r1 key. A trust anchor can
verify a certificate without serving as a key exchange group. Advertise
the P-521 signature scheme in both signature lists. Keep key exchange
separate. TLS 1.3 binds the signing key to the curve of its scheme.
TLS 1.2 and X.509 identify the curve in the key and the hash in the
signature. Use the leftmost bits of a digest longer than the order.

P-384 and P-521 share Montgomery arithmetic and Jacobian point operations.
Both have coefficient -3 and cofactor one. Reject a point outside the
field or off the curve before scalar multiplication. P-521 uses nine
64-bit limbs internally, 66 bytes per coordinate on the wire and the
whole 64-byte SHA-512 digest as an integer. A DER sequence can exceed
127 bytes. Accept only the shortest length and positive integers.
Verification processes public data. It does not provide a P-521 signer.

## Refused Alternatives

- **Linking OpenSSL statically or requiring it by default in `std:net/tls`**: breaks freestanding / Modus / zero-dependency guarantees. Keeping `.Native` as the default and isolating `.OpenSSL` behind `std:sys/dynlib` in platform-suffixed files preserves zero C link dependencies while giving callers an audited system option when desired.
- **Keeping a fixed 8-entry SAN array as the sole match source**: public CDN certificates (Cloudflare, Fastly, GitHub) routinely carry dozens of SANs; scanning `san_ext_der` directly has zero cap and zero allocation.
- **Adding `crypt32.dll` to static Windows PE imports**: dynamic loading via `std:sys/dynlib` keeps `windows-exports` unchanged and only loads `crypt32.dll` when a program calls `trust_store_load_system`.
