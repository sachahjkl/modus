# The desktop image on the site

The site describes the normal desktop built in release mode. The boot test
needs only root and math. The browser machine selects modules for its own
devices. Neither image measures the desktop that starts on the normal machine.

Use the desktop volume builder with no scenario options, in a separate
release folder. A machine test can change its own image after the build.
The site must stop if its image is missing. A module description states
where a module can go, not whether the image contains it.

Read membership, payload sizes and hashes from the same signed image table.
Each tile links to its source page. Include machine modules such as
formula_builder when the desktop contains them. A module outside the image has no desktop payload;
a cached module file cannot supply that measurement.

Every documented module must remain searchable. The browser has the whole
index and keeps only the best matches. A console completion scan limit
cannot bound the number of pages, terms and exports on the site.

The page and a same-origin Web Worker run the same search script so the
static self-test exercises the worker's matcher. Only the worker fetches
and prepares the index. It returns counts by kind and the visible rows.
The page keeps one request in flight and replaces pending input with the
latest query and filter. Closing the list also retires the request, so a
late reply cannot reopen it or select a link from an earlier query.
