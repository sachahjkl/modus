# CPU SVG rasterization

The flat item list serves drawing and group visitors. Keep raster effects in document-owned metadata. Rasterization reads those effects in paint order. Ordinary SVG files keep the direct paint path.

Resolve local definitions by ID while parsing. Keep gradient stops in gradient coordinates. Map samples back through the shape transform and its unpainted bounds. Separate axis scales preserve an elliptical gradient in a non-square bounding box.

An isolated group paints its children before the filter, clip and opacity apply. A parent shadow reads the alpha after its children compose. Reuse paint coverage for clip geometry and the image box passes for shadow alpha.

Limit recursion, definition chains, filter parameters and temporary pixel work. Size temporary surfaces from affected bounds. If a filter is unsupported or exceeds its budget, render the source group without that filter.
