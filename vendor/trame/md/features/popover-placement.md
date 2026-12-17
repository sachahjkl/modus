# Popover placement

A popover keeps its anchor gap as its content changes. It uses its measured width and height from the current build.
The first build uses the same placement rules as later builds, so it can draw immediately.

The window records one placement per popover in its build arena. Each layout pass sets the floating position for
each axis after resolving sizes and before placing boxes. A scrollbar can change the measured size, so its repeat
pass must place the popover again. Regular boxes need no extra fields or placement checks.

The popover stays a floating child of the window root. Normal placement sets its descendants' rectangles.
Hit testing reads the last completed layout and uses the panel's clip for its descendants.
