// It draws its screen in parts, one call of the drawing module for each
// part (src/md/api/picture.md).
{
  name = "compositor",
  about = "The assistive face of the compositor: the holders of the assistive role, their marks in the bar, and the magnification that a holder asks for (src/md/features/accessibility.md, \"2",
  form = .Process,
  category = .Service,
  imports = ["drawing", "text_rendering"],
  defines = { DRAWING_THROUGH_MODULE = true },
}
