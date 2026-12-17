# File icons: intent

A Windows shell overlay describes one path, even when two files share the same type icon.
Ask the shell for both indices on the real path. Compose the icon in the system image list for the requested size.
The overlay number is a slot in that list, so it must become a draw flag before the list can use it.
If the sized list cannot draw the overlay, use the icon the shell composed. Keep the unbadged and file-type fallbacks.
The type key still describes the base icon. A program that caches badged icons owns path keys and invalidation.

Trash is a virtual location. Ask Windows for the empty Recycle Bin stock icon and Linux for the `user-trash` theme icon.
Do not look for a trash directory or inspect its contents. This keeps icon lookup separate from trash state.
The lookup runs on a worker and returns the same pixels and ownership contract as a file icon.
