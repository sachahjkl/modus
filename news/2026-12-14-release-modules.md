title: Verify the modules of every release image
date: 2026-12-14
release: next
picture: none
kind: Shown
guide: docs/TOOLS.md

The release job selects modules from all five image profiles. It signs each recipe and its output tree. A second command reads the recipe, module, debug object and tree from the public cache and checks their hashes and the signature.
