# Image view

A file picker turns a picture before opening it. A screenshot reviewer needs to line up two captures.
Both keep the source pixels intact. Callers supply drawing callbacks because the picker first gets a renderer at draw time.

Keep one preview for both layers. Clip each layer separately in screen space before rotating it.
Otherwise a transparent pixel reveals the other version, or the divider turns with the picture.
A black and white seam stays visible on unknown backgrounds.

A quarter turn preserves the zoom relative to fit. Rotate the vector from the image centre to the pointer,
then multiply it by the new fit divided by the old fit. Subtract it from the pointer to recover the new centre.
A portrait image can need empty margins after this operation. The usual preview clamp recentres it and loses the point.
Allow margins in this view and keep the image within reach. Fit explicitly restores centring.
