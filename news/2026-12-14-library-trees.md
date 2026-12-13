title: Verify the ten signed libraries
date: 2026-12-14
release: next
picture: none
kind: Shown
guide: docs/TOOLS.md

The lexpkgs catalog pins ten library modules and their packaging builder. The builder runs in modus with read-only inputs. A separate cache read checks each signature and compares the recipe, builder, module and tree with the local files.
