// The store VFS of the test programs (store_vfs.c): the files of a VFS with
// the interface of SQLite 3 as regions of a store that the caller lends.
#ifndef STORE_VFS_H
#define STORE_VFS_H

#include <stddef.h>
#include <stdint.h>

#include "sqlite3_vfs_interface.h"

// Format properties: 64-byte file names (the field name of a Store_Slot row
// of c_programs.manifest), and 4096-byte sectors matching the storage block
// size.
#define STORE_VFS_NAME_LIMIT 64 // With the terminating zero.
#define STORE_VFS_SECTOR_SIZE 4096

// The lock levels of a file, with the values of the contract of SQLite.
typedef enum Store_Vfs_Lock_Level {
  STORE_VFS_LOCK_NONE = SQLITE_LOCK_NONE,
  STORE_VFS_LOCK_SHARED = SQLITE_LOCK_SHARED,
  STORE_VFS_LOCK_RESERVED = SQLITE_LOCK_RESERVED,
  STORE_VFS_LOCK_PENDING = SQLITE_LOCK_PENDING,
  STORE_VFS_LOCK_EXCLUSIVE = SQLITE_LOCK_EXCLUSIVE,
} Store_Vfs_Lock_Level;

// What xAccess asks, with the values of the contract of SQLite.
typedef enum Store_Vfs_Access {
  STORE_VFS_ACCESS_EXISTS = SQLITE_ACCESS_EXISTS,
  STORE_VFS_ACCESS_READ_WRITE = SQLITE_ACCESS_READWRITE,
  STORE_VFS_ACCESS_READ = SQLITE_ACCESS_READ,
} Store_Vfs_Access;

typedef struct Store_Vfs_File Store_Vfs_File;

// One file of the store: a fixed region of the lent data bytes. The row has
// no address, only an offset, so the slots and the data are the disk of the
// store from one call to the next, wherever the caller maps them (the record
// Store_Slot of c_programs.manifest). The last four fields belong to one run:
// store_vfs_store_attach sets them to zero.
typedef struct Store_Vfs_Slot {
  char name[STORE_VFS_NAME_LIMIT];
  uint64_t offset; // Of the first byte of the file in the data bytes.
  sqlite3_int64 capacity;
  sqlite3_int64 size;
  uint8_t exists;
  uint8_t writer_lock_level; // The Store_Vfs_Lock_Level of the writer.
  uint8_t reserved[2];
  uint32_t open_count;
  uint32_t shared_count; // Open files of the slot at SHARED or above.
  uint32_t reserved_after_counts;
  uint64_t writer; // The number of the one file at RESERVED or above, or 0.
} Store_Vfs_Slot;
_Static_assert(sizeof(Store_Vfs_Slot) == 112U, "Store_Vfs_Slot size");
_Static_assert(offsetof(Store_Vfs_Slot, offset) == 64U, "Store_Vfs_Slot offset");
_Static_assert(offsetof(Store_Vfs_Slot, exists) == 88U, "Store_Vfs_Slot exists");
_Static_assert(offsetof(Store_Vfs_Slot, open_count) == 92U, "Store_Vfs_Slot open_count");
_Static_assert(offsetof(Store_Vfs_Slot, writer) == 104U, "Store_Vfs_Slot writer");

// Reads a row once, field by field: the caller can change its rows while a
// run reads them, so a check and a use read one copy.
static inline Store_Vfs_Slot store_vfs_slot_read(const Store_Vfs_Slot *slot) {
  const volatile Store_Vfs_Slot *shared = slot;
  Store_Vfs_Slot copy;
  for (int index = 0; index < STORE_VFS_NAME_LIMIT; index++)
    copy.name[index] = shared->name[index];
  copy.offset = shared->offset;
  copy.capacity = shared->capacity;
  copy.size = shared->size;
  copy.exists = shared->exists;
  copy.writer_lock_level = shared->writer_lock_level;
  copy.reserved[0] = 0;
  copy.reserved[1] = 0;
  copy.open_count = shared->open_count;
  copy.shared_count = shared->shared_count;
  copy.reserved_after_counts = 0;
  copy.writer = shared->writer;
  return copy;
}

typedef struct Store_Vfs_Store {
  Store_Vfs_Slot *slots;
  uint64_t slot_count;
  unsigned char *data;
  uint64_t data_count;
  unsigned int temporary_count;
  uint64_t file_count; // The number of the last file that an open made.
  unsigned long long random_state;
} Store_Vfs_Store;

struct Store_Vfs_File {
  sqlite3_file base; // First: SQLite sees a Store_Vfs_File as a sqlite3_file.
  Store_Vfs_Store *store;
  Store_Vfs_Slot *slot;
  uint64_t number; // From 1, in the order of the opens of the run.
  Store_Vfs_Lock_Level lock_level;
  int read_only;
  int delete_on_close;
};

// Makes a store over slot rows and the data bytes that the caller checked:
// each row names bytes inside the data, and no two rows overlap. No file is
// open at the start of a run: the open counts, the shared counts and the
// writer of each row become 0. A file that SQLite creates takes the first
// free slot, so the first row is the one of the main database.
// Each operation of a file reads the offset, the capacity and the size of
// its row once and checks them against data_count before it touches a byte.
void store_vfs_store_attach(Store_Vfs_Store *store, Store_Vfs_Slot *slots, uint64_t slot_count, unsigned char *data,
                            uint64_t data_count, unsigned long long random_seed);

// Fills a VFS whose files are the slots of the store.
sqlite3_vfs *store_vfs_make(sqlite3_vfs *vfs, Store_Vfs_Store *store, const char *name);

#endif
