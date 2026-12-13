title: Store growth follows the data
date: 2026-12-13
release: next
picture: none
kind: Shown
guide: docs/STORAGE.md

On an empty disk the first small object in the console store uses three blocks, including the store root and tree node.
The second object needs one more block. Removing it returns that block.
`modustool machine store_growth` checks the same sequence on two disk sizes.
