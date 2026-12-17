# Inspecting dense time series

Tower needs the exact token count at a turn. A performance trace needs a single slow frame to survive reduction.
Neither can infer the reading from the height of a pixel. Keep the immutable samples beside the display columns.
The cursor indexes the samples, including missing slots. A replacement clamps that index; a sliding history owner
must translate it when dropping a prefix.

Use one worker pass per revision and column budget. Keep the first, last and both extremes in time order.
Connecting averages hides spikes. Splitting every run makes the frame cost unbounded for alternating gaps.
Instead, draw isolated points and a gap mark for mixed columns. Never interpolate across a missing slot.
Borrow the snapshot through drawing. Keep units, labels and the request lifetime with the caller.
