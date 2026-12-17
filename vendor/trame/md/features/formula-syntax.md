# Formula syntax highlighting

The built-in Formula language selects the compiler's `std:lang/lexer` through a flag. A project can reuse its names and keep its own rules.
Keep the existing span classes so editors, Markdown and diff views can share the result.

The compiler lexer drops comments and discards all tokens on a fatal lexical error. The highlighter scans for comments,
invalid bytes and unfinished quotes before handing code ranges to the compiler lexer. Each comment or unfinished quote
gets one span. Bytes that the lexer cannot read outside literals or comments stay plain. Token offsets refer to the
original text, so recovery needs no copy or offset map.

The compiler lexer reserves one token slot per input byte. Split ranges near 768 bytes at whitespace or single-byte
delimiters. Reuse 1,025 token slots on the stack for ranges up to 1,024 bytes, including one slot for EOF.
Use `tokenize_into` so that a short range never calls an allocator to shrink the token list during a frame.
For a longer range without one of these boundaries, allocate one token buffer and free it before the next range.
Skip comments and long quotes when allocating tokens. A range larger than the lexer's 32-bit offsets stays plain.
The scan advances forward and never retries the remaining text after a lexer error.
