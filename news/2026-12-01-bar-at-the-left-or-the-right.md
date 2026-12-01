title: The bar at the left or the right of the screen
date: 2026-12-01
release: next
picture: docs/screenshots/bar_left.png
kind: Shown
guide: docs/DESIGN.md

The bar of the desktop goes to any edge of the screen: the top, the bottom, the left or the right. The setting is compositor.set(bar_edge = .left), the menu of a right press on the desktop, the quick action of the start menu or the tile of the control center.

At the left or the right, the bar is a column of 136 pixels. The plates of the windows are one under the other, and each holds a name of 9 characters. The clock is at the foot of the column, in two lines: the date, then the time of day.

The menus and the cards of the bar open beside the column. New windows, maximized windows and the halves of a snap use the work area beside it. When the bar moves, each window moves with the work area, so no window stays under the column.
