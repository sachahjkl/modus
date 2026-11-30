package log

import module "modus:contract/module"
import "modus:system"

// The boot image: the catalog in which the window finds the module file of
// a log fact. Empty with no grant: each fact then shows its raw form.
image: []u8

// Inline capacity: the modules of the facts that the window keeps found.
// The facts that arrive together come from a few writers; a module past
// them costs one more search of the image, never a refusal.
FACT_MODULE_CACHE :: 8
Fact_Module :: struct {
	hash: [32]u8,
	file: []u8,
}
fact_modules: [FACT_MODULE_CACHE]Fact_Module
fact_module_next: int
fact_hashes_missing: [FACT_MODULE_CACHE][32]u8
fact_hash_missing_next: int

// fact_module_of_hash gives the module file of the boot image with a hash,
// checked, or nil: no module, a hash of zero, or a file that the checks of
// the module format refuse. The entry of the image states the hash, and the
// boot program hashed each file of the image against the signed system
// description before the kernel ran (src/boot/trust.odin, trust_check,
// which calls system_description.image_check: it compares the hash of the
// bytes of each module with its entry). The image is granted read-only, so
// the bytes at an entry still have its hash: the window does not hash them
// again. A fact of a disk process costs one search of the image too: the
// last hashes that no module of the image has are kept.
fact_module_of_hash :: proc "contextless" (hash: [32]u8) -> []u8 {
	zero: [32]u8
	if hash == zero {
		return nil
	}
	for item in fact_modules {
		if item.file != nil && item.hash == hash {
			return item.file
		}
	}
	for missing in fact_hashes_missing {
		if missing == hash {
			return nil
		}
	}
	file: []u8
	if entry := system.image_entry_of(image, hash); entry != nil {
		file = image[entry.offset:][:entry.size]
		if module.validate(file) != .None {
			file = nil
		}
	}
	if file == nil {
		fact_hashes_missing[fact_hash_missing_next % FACT_MODULE_CACHE] = hash
		fact_hash_missing_next += 1
		return nil
	}
	fact_modules[fact_module_next % FACT_MODULE_CACHE] = {hash = hash, file = file}
	fact_module_next += 1
	return file
}
