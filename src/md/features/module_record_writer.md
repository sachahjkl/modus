# Module records at process start

## Purpose

The inspector needs module addresses and identities without reading another
process's bytes. A process name is not an identity. A disk process can use
the same name as a module in the boot image.

## The chosen form

The root service publishes the loader's placements before the first
instruction. Only processes with Inspect receive the read-only table.
The table has one row per kernel slot. The kernel serial identifies one
use of a slot. The starter clears the serial before changing the row and
publishes the new serial last. Readers check it on both sides of an
atomic copy. A mismatch gives no records, never another process's names.

These records describe the initial load, including imports and replacements.
They do not prove that the bytes still occupy those addresses. A later
load inside the process is outside the starter's view. The kernel starts
root itself, so root has no row.

## Refused forms

The former kernel operation recorded later changes and enforced address
restrictions. It put loader policy in the kernel. Its removal is described
in [the kernel design](../infrastructure/kernel_diet.md). The inspector
must not infer a module from the process name or a reused slot.
