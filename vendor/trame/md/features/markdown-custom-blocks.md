# Custom Markdown blocks

Programs own their line syntax. The parser gives the matcher the complete physical line with its indentation.
Ordinary Markdown identifies code blocks and spans that already cover the start of a line.
Match before scanning the line's inline syntax so an accepted line cannot open a span.
The source line stays available for inspection. The match supplies one literal text and an optional link.
Keep that text separate from the source so Markdown markers in it remain visible and copies contain it once.

A growing source can change its last line or complete a span that encloses earlier lines.
Retain the original Markdown boundary for that suffix, even if a custom block split the paragraph.
Reuse results for unchanged lines, even when a partial closing delimiter changes their eligibility.
Drop results when their source or matcher changes.
Use a temporary allocator for each match attempt and retain only the result strings of a successful match.
Keep the last partial line in reusable buffers. Once it ends, allocate its final strings in the document's allocator.
Keep unchanged render caches across suffix reads. An arena cannot reclaim an obsolete cache with an individual free.

The full view and viewport use one renderer and derive its ID from the source line's offset.
The viewport builds the custom renderer with the other visible blocks and measures its height there.
The default renderer makes the literal text selectable and searchable. Viewport copy also reads it between unbuilt rows.
Do not encode application syntax as a code fence or teach the view to scan the source each frame.
