# Vendored binding conversion

The Vulkan and Direct3D bindings came from Odin during the migration to Formula. The Odin Vulkan generator reads the Khronos headers. Odin also supplies the Direct3D binding sources.

The conversion uses snake_case for Formula procedures that implement SDK macros and inline helpers. None of these procedures has a foreign symbol. The conversion retains foreign declarations, procedure types, COM tables and their calling conventions.

The historical translator is sufficient for these three files. Keep the changes to that translator as a patch rather than adding Odin to the Trame build.
See the [regeneration steps](../../../tools/vendor_bindings/README.md).

The conversion notes and patch must name the original compiler and its file extensions.
Only those three files need this exception to the compiler reference check. The application still builds with Formula.
