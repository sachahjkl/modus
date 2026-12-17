# LPF completion plans

A completion can replace a different span for each candidate and insert an import before it.
The query opts in per request so a text-only client never inserts binary data.
The item flag lets providers mix plans and plain text without changing record sizes.
Explicit UTF-8 byte ranges keep Tab order independent of source order and avoid a snippet parser.

The pool can place a plan at an odd address. Read little-endian fields as bytes.
Check the exact size in wide arithmetic before reading stops. Only the editor has the query
snapshot needed to check document boundaries. Apply the replacement first so an import at
the same position precedes the replacement.
