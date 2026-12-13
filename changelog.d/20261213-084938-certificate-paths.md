type: Fixed

**Check issuer restrictions on HTTPS certificate paths.** The TLS client rejects unknown critical extensions and paths that exceed an issuer's limit. It rejects oversized certificate lists instead of checking only the first 16 entries.
