# The program's logo

A program shows its logo in its title bar and its About modal, from the pictures it already has for the desktop's icons
(`desktop.Icon`, `ICON_PNGS`). It gives them once, `ui.set_logo(state, files)`; `ui.logo(id, side)` draws it in the
title bar, and `about_modal` draws it when its `About_Info` gives no logo of its own. Before, each program drew a
Lucide glyph there, or its own texture with its own code.

## Decisions

- **Setup shares the window's logo.** The install offer can open before the program supplies its own texture.
  Follow the current install logo while the dialog is open. Otherwise draw the window's program logo.
  Keep its space during decoding so the title never moves. An initial is not the program's icon.

- **Files, not `desktop.Icon`.** `set_logo` takes `[][]u8`: `ui` does not import `desktop`. A program passes the
  `png` of each of its icons.
- **Decoded on a chore, once per State.** A PNG of 256 px is milliseconds of decoding: never on the interface's thread.
  Until it is decoded, `logo` keeps its room and draws nothing; the About modal shows its glyph.
- **The size that covers the box, no mipmaps.** The logo's sizes are drawn as they are: the smallest whose side covers
  the box in pixels. A 256 px picture scaled to 24 px with no mipmaps shimmers; a mipmapped data texture reads the colours
  as raw values, and a logo's are sRGB (the licence card's logo is not mipmapped for the same reason).
- **A size near the box is drawn at its own pixels.** A picture within `LOGO_NATIVE_SHARE` (25 %) of the box is drawn
  1:1, centred on whole pixels, a little smaller or larger than the box. Resampled with no mipmaps, a picture blurs even
  by a small factor: feuille's 32 px leaf in a 17 px title bar box was soft, a 16 px one at 125 % too. Refused: mipmaps
  (the colour reason above) and a box the program must size to a picture (the scale changes it).
- **A texture per size, at its first draw, on the renderer that draws it.** A size never drawn uploads nothing. The
  State keeps them and destroys them in `ui.destroy`, which the host calls before the renderer goes.
- **The program's own wins in the About modal.** `logo_draw`, then `logo` (a texture), then the State's logo, then
  `icon` (a glyph).
