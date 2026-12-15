# Source readers for the reference tables

The site reads contract declarations and their comments from source.
The comments document the reference tables, and compiled modules do not preserve them.

Read the enum name tables as Formula tokens. The formatter can change spacing
between tokens, including between the `#sparse` directive and the array type.
Keep string literals intact, including spaces and comment markers inside them.
Check the declaration and each row against the shape of an enum-indexed string
table. If the shape changes, stop the site build with the source diagnostic.
