# Code palette snapshots

The interface resolves the theme and active tags before it sends work to a worker. Pass resolved colours as a value
indexed by syntax class. The worker needs neither a theme pointer nor a UI state. Each run copies its style and colour.
The run still borrows its text from the source.

Markdown uses one snapshot for both the cache key and the runs. The key includes alpha because a theme can change opacity
without changing the other channels. Colour selection needs no theme lookup for each span. Text outside the spans keeps
the base style.
