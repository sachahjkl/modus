# Parallel software replay

The driver consumes the same ordered frame as the graphics drivers. Splitting
by command breaks source-over when two commands touch one pixel. Instead,
each worker claims a rectangle, replays the list in order into private RGBA
storage and writes only the visible BGRA bytes of each row. A short last tile
has its own packed width. The output stride still belongs to the whole frame.

Keep sampling in frame coordinates. Moving an extreme signed image bound to
tile coordinates can overflow. Rounding it to a shader float can also move a
nearest-neighbor boundary. Software records preserve exact integer image
bounds and mask origins in unused color slots. Gradients use the original
float domain. Recorded colors are already premultiplied.

The worker budget includes the submitting thread. Limit it to the number of
available logical processors and tiles. One tile needs no helper.
Each helper has a start and a completion semaphore. This prevents a fast
helper from consuming another helper's start signal. Only the tile counter
needs an atomic operation inside replay. Submission waits for every helper
before returning the borrowed frame and output. Destruction joins the same
threads before freeing their storage.
