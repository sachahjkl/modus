# SVG icons: intent

Tower can read project logos from sources outside the system icon theme. The bytes use the same SVG engine as theme
icons, so clip paths and gradients do not need a separate renderer.

The desktop API takes bytes and returns a square `File_Icon`. The SVG viewport fits the square without stretching.
The result uses straight RGBA, so the caller can upload it the same way as other file icons.

Linux loads librsvg and cairo on demand. The caller runs the work off the interface thread, even with bytes already
in memory. A missing engine returns no icon, so the caller can use its own fallback.
