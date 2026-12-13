title: The serial console boots from a Lex selection
date: 2026-12-14
release: next
picture: none
kind: Measured
guide: docs/TOOLS.md

The serial console and its cache test read the same selection in images.lex. The release build and the cache consumer produced identical signed images from the kernel and 27 modules. The console ran 12 commands and powered off the virtual machine through ACPI.
