# Timeline

An editor seeks to a clip. A profiler inspects a span. Both need a stable selection in one ordered lane.
A line graph samples values and a list gives rows equal space. Neither preserves the gaps between events.

Clip half-open intervals to the viewport. Widen both operands before subtraction and scale in integer ticks.
Absolute timestamps can lose adjacent nanoseconds even in double precision.
Even the distance between two valid signed timestamps can exceed the signed range.

The caller supplies a sorted snapshot per lane. Keep the selected start alongside the ID.
IDs have no time order. Looking up an arbitrary ID alone requires scanning the recording.
Binary searches locate both viewport edges and the selection. Keyboard moves use the original indices.

Use the same boxes for painting, pointer input and accessibility. Each box occupies at least one pixel.
Skip intervals contained in that pixel by binary search. Prefer the selected interval over the first in the pixel.
This keeps the exact keyboard target accessible without constructing an option for every hidden interval.

Colour and label placement belong to a lane, not to the recording. A table can print the name and duration
beside a bar that is too short for either. Keep the option name even when the bar has no text.
Choose contrasting ink once per lane. A selected coloured bar needs a mark even at one pixel.
