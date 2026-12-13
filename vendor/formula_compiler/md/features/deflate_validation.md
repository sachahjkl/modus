# Deflate validation at stream boundaries

Raw Deflate and gzip allow a 32 KiB history. RFC 1950 narrows it to
2^(CINFO + 8) bytes. Keep that limit on the reader across blocks. A match
must fit both the advertised window and the history already produced,
regardless of the output buffer or the decoding loop.

The Deflate end determines the Adler-32 position. A Git pack can start
another entry after it. Both whole-stream zlib calls require the input to
end there. Checking only the last four bytes accepts a repeated checksum.

Follow zlib's table rules for RFC 1951 dynamic blocks. The code-length
alphabet must be complete. Only a single one-bit code can leave space in
a nonempty literal or distance alphabet. An empty distance alphabet permits
literal-only blocks. A missing end-of-block code always rules out a literal
alphabet.
