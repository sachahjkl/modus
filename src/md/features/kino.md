# Kino: flight through a map

Kino is a native viewer for the classic maps of Freedoom. The existing game
keeps its simulation and its renderer. Moving its horizon cannot show a room
from above. Kino rotates the camera basis instead and lets the eye cross any
wall or floor. It uses no game code.

The read-only WAD supplies the player start, sector heights and light, walls,
flats, indexed patches and palette. Validate ranges before making slices.
Resolve texture names and build the mesh once per map. A horizontal sweep
pairs sector boundary crossings between successive vertex heights. This
covers concave sectors and holes without a convexity assumption. A line
with the same sector on each side does not divide its floor.

The software 3D subset supports vertex colours and lit meshes. It has no
perspective texture sampler. Kino clips faces against the near plane and
interpolates reciprocal depth and texture coordinates divided by depth.
The depth buffer makes the view independent of line order and of the
sector that contains the eye. A static map has no actor simulation or
moving doors. Use the window's aspect ratio for both axes. Redraw only
when the view changes. Super releases pointer capture.
