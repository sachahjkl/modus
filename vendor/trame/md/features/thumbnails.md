# Thumbnails: intent

Share one upload band per cache and frame. Otherwise a single grid can submit one large transfer for every card.
Advance only during draw, so an off-screen card stops consuming bandwidth. Keep the pixels until the last band.
The pending texture belongs to one entry and its device. Cancel it before replacing the pixels or evicting the entry.
The renderer owns texture retirement. Never expose a partially written texture.

What a program sees and the API are in [docs/file-browser.md](../../../docs/file-browser.md) (section "Thumbnails").
This file keeps the reasons. The cards of a table's grid ([view-modes.md](view-modes.md)) show a picture of each
file: classeur made them first (its `thumbs.fm`); the toolkit's file browser and classeur now share one way.

## Decisions

- **A thumbnail is asked at the card's size, by steps.** A card asks the side of its picture, rounded up to 128, 256,
  512 or 1024 pixels (the freedesktop cache's folders, so the system's thumbnails are read as they are). A card that
  grows (a larger view, a larger window) asks the larger step again while its smaller pixels stay shown; an ask of a
  larger step that fails keeps them, and is not made again. Pixels that filled the side asked are drawn to fill the card;
  a picture smaller than that keeps its own size. Refused: one side for every card (256: a 500-pixel card showed half
  its room), the larger step's entry kept beside the smaller one (twice the memory for one file).

- **A thumbnail is a call of the source** (`File_Source.thumbnail`, answered by `file_reply_thumbnail` with RGBA
  pixels). A server's source makes its pictures where the files are and sends small pixels; the browser does not read
  a whole photo over the network to shrink it. The answer is pixels, not a file: the source chooses how it makes them
  (a decoder, the system's cache, a server's own thumbnails). A source without the call: the cards show the kind's
  icon.
- **A thumbnail's answer goes to the browser's cache whatever the dialog** (no serial check, unlike the other
  replies). A thumbnail of a file is good for any dialog that shows the file; the ticket finds its entry, or nothing
  (dropped). A source answers every ask, a failure too (`file_reply_failed` with the reply): an ask without an answer
  holds one of the cache's slots.
- **The local source decodes what `trame:image` reads, else asks the system.** PNG, JPEG, BMP, WebP and a GIF's first
  frame are decoded on the chores and reduced (a box filter: each pixel the mean of what it covers, the fastest
  reduction and good enough at a card's size). On Linux, check the freedesktop cache before reading any picture.
  Compressed size does not predict decode cost. Store the result, including SVG, at the requested size step.
  A smaller original belongs in that step too: a lookup never checks smaller folders. Never enlarge its pixels.
  Windows keeps the shell lookup threshold because each lookup calls COM and the shell owns its writes.
  Another type, or a picture larger than `FILE_THUMB_DECODE_BYTES`,
  gets the system's thumbnail (`desktop.thumbnail`: its cache, else its thumbnailer). The key of a file's thumbnail is
  its path, its size and its date: a file changed gets a new one. A picture `trame:image` fails to decode (a WebP in a
  program built without `IMAGE_WEBP`, a damaged file) asks the system's thumbnailer too: listing WebP by the build
  was refused, a damaged file needs the same way out.
- **A thumbnail stands as the picture was held, and a drawing is drawn.** The decode asks for the EXIF orientation
  (`Decode_Options.orient`): classeur showed a phone's photos sideways, while the system's thumbnailers turn them. A
  JPEG is decoded at the least of 1/2, 1/4, 1/8 that covers the side (`need_side`) when the program has the native
  decoder. An SVG is drawn by `trame:svg` at the side asked, its texts left out (a worker has no fonts): the system's
  thumbnailer is often missing for SVG. `File_Thumbnail.picture` is the size shown (turned), not the scaled decode's.
- **The local work is public: `file_thumbnail_make(path, side, system, allocator, diagnose = false)`.** The local source calls it on the
  chores; a program with its own pool of workers (classeur) calls it there, so the rules above are written once.
  `system` false never reads nor writes the system's cache and never runs its thumbnailer: a test, or a program
  headless, leaves the person's cache alone. It does disk work: never on the interface's thread. It answers a
  `File_Thumbnail` with the picture's own size beside the pixels, so an inspector that shows that size decodes once;
  `file_thumbnail_decodes` is the extensions it decodes, so a program keeps no copy of the list.
- **Only a confirmed gap warrants an installation hint.** An inspector can select other image names with
  `file_thumbnail_system_image` without reading files or querying the desktop. The extension cannot tell us
  which thumbnailers exist. On Linux, use the same lookup that selects the command, including MIME parents.
  An inspector requests the diagnosis with `diagnose = true`. By default, grids skip the extra file read
  and MIME allocation because they only need pixels. Report the original MIME type only for a readable file
  with a known type and no matching usable command.
  Copy it into the caller's allocator because the MIME database and worker memory can expire before display.
  A native decode failure, a size limit and a failed or timed-out command give no evidence of a missing decoder.
- **`thumb_cache_clear` forgets what was made** (Ready and Failed): the cards shown ask again (a command "Clear
  thumbnails", a thumbnailer installed since). The asks waiting and in flight stay: an ask out holds one of the `asks`
  slots until its answer, so forgetting it would let more than `asks` run at once; its answer lands as any answer (its
  work started after the file was as it is now). The entries go at the cache's next `thumb_cache_get` or
  `thumb_cache_frame`, not at the call; when a card took an entry in the build of the call, at the first of a later
  build: the draw of this frame may still read it (the rule of the trim). Refused: destroy and init (it loses the asks
  in flight, and an answer then finds an entry asked after it).
- **A source's thumbnails are keyed by its `user` and its `generation`** (`File_Source.generation`, 0 by default),
  then the file's key. `user` alone failed a program with one source object for several servers (opencode native: one
  connection, the server's address changes): two servers with the same paths showed each other's thumbnails, and the
  program made one `user` per address only to split them. A remote listing may give no size nor date either, so a
  picture changed on the server kept its old thumbnail for the whole run. One number answers both: the program gives
  another `generation` when what the paths name may have changed (another server, a reconnection, a refresh it
  offers); the old entries are no longer asked for and age out under the budget. A source that never sets it keeps
  generation 0 and the keys it had. The browser copies the source when a dialog opens: a new generation counts from
  the next dialog. Refused: a public clear of the browser's cache (it forgets every source's thumbnails, the
  computer's too, for a change of one source, and the asks in flight of the old server would land as the new one's);
  an identity string beside `user` (a second field for what a number already separates); the browser forgetting a
  folder's thumbnails at F5 (a local file's key has its size and date already; F5 reads the folder, not the pictures).
- **`ui` imports `trame:desktop`** for that. `desktop` imports neither `ui` nor what imports it, so there is no cycle;
  its install code is not reached from the browser.
- **The cache is in `ui` (`Thumb_Cache`), not `trame:pictures`.** `trame:pictures` imports `ui` (its answers come through
  `ui.task`): `ui` cannot import it. Moving it into `ui` was refused: it takes encoded bytes and decodes them itself,
  by size classes, while a thumbnail comes from its source as pixels already at its size (a remote source's too).
  Giving `trame:pictures` a pixels input was refused too: its ask is a key and bytes at each frame, a source's answer is a
  reply that comes once. The two caches share their rules: textures made on the interface's thread, a budget, what is
  shown never evicted, the last asked first.
- **Only the cards built ask** (`thumb_cache_get`), at each build that shows them. The asks wait in a stack and leave it
  newest first, at most `asks` at a time (`Thumb_Options.asks`): the cards on screen do not wait behind a folder
  scrolled past. A waiting ask whose card was not built for `THUMB_STALE_FRAMES` builds is dropped when its turn comes:
  it is asked again if its card comes back. The test is on the interface's thread, on the cache's own frame count:
  no counter shared with a worker, and a remote source gets the same rule.
- **Keep completed entries in access order.** A reply counts as use even after scrolling away. Visibility controls
  dispatch and upload, not ticket validity. Touching a card moves it to the newest end in constant time.
  Over either budget, retire the oldest entries in bounded batches. Protect recent cards and pending upgrades.
  A clear changes the generation of completed entries. Reject an old upgrade even if its entry awaits disposal.
  Reclaim old entries on lookup or in batches, so neither scrolling nor clearing needs a full scan or sort.
  Keep ticket numbers across destruction and reuse of the same cache to prevent a late reply matching a new ask.
- **A texture is made at its first draw.** The build has no renderer; the draw callback has it (as the preview's
  picture). The pixels go once the texture is made. A thumbnail drawn is fitted in its box, centred, never larger than
  it is. Its box is what `next` says, a side left unset filled: `thumb_picture` merges into `next`. Replacing it
  dropped a place given without a size (galerie's cells, placed by `fixed_x` and `fixed_y`, all drew at the corner).
- **The cache outlives the dialog.** A thumbnail closed with a dialog would be made again at the next one; the budget
  bounds what it holds meanwhile. A draw may still read an entry in the frame a dialog closes: the cache frees entries
  only in its own `thumb_cache_frame`, after the build that used them.

## Refused

- A decode on the interface's thread, or a texture made on a worker (the renderer is not shared with the workers).
- A thumbnail per ask without a key: two cards of one file, or a grid and its preview, share one.
- A pool of threads for thumbnails: the chores are the toolkit's; `asks` bounds what the thumbnails take of them.

## Subtle points

- The system's thumbnailer can take seconds (a long video): `asks` keeps the chores free for the folder's readings.
- An entry asked and evicted cannot be: an ask in flight holds its entry until its answer.
- A file renamed is another key: its old thumbnail ages out.
