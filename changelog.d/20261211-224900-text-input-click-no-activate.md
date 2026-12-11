type: Fixed

**Clicking a text input no longer activates/submits it**: `element_interact` in `modus:interface` now sets `result.activated` on pointer release only when `kind != .Text_Input`, so clicking a browser form field or text input focuses it and places the caret without triggering `Enter` submission.
