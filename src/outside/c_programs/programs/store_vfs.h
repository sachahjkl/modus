// The store VFS of the test programs (store_vfs.c): the files of a VFS with
// the interface of SQLite 3 as regions of a store that the caller lends.
#ifndef STORE_VFS_H
#define STORE_VFS_H

#include "sqlite3_vfs_interface.h"

// Format properties: 8 internal file slots, 64-byte internal file names, and
// 4096-byte sectors matching the storage block size.
#define STORE_VFS_SLOT_LIMIT 8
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

// One file of the store: a fixed region of the lent bytes.
typedef struct Store_Vfs_Slot {
  char name[STORE_VFS_NAME_LIMIT];
  unsigned char *bytes;
  sqlite3_int64 capacity;
  sqlite3_int64 size;
  int exists;
  int open_count;
  int shared_count;       // Open files of the slot at SHARED or above.
  Store_Vfs_File *writer; // The one file at RESERVED or above, or 0.
} Store_Vfs_Slot;

typedef struct Store_Vfs_Store {
  Store_Vfs_Slot slots[STORE_VFS_SLOT_LIMIT];
  int slot_count;
  unsigned int temporary_count;
  unsigned long long random_state;
} Store_Vfs_Store;

struct Store_Vfs_File {
  sqlite3_file base; // First: SQLite sees a Store_Vfs_File as a sqlite3_file.
  Store_Vfs_Store *store;
  Store_Vfs_Slot *slot;
  Store_Vfs_Lock_Level lock_level;
  int read_only;
  int delete_on_close;
};

// Splits the lent bytes into slots of the given capacities, in order. A file
// that SQLite creates takes the first free slot, so the first capacity is the
// one of the main database. Returns SQLITE_OK, or SQLITE_MISUSE when the
// capacities do not fit the bytes or the count is past the limit.
int store_vfs_store_init(Store_Vfs_Store *store, unsigned char *bytes, sqlite3_int64 byte_count,
                         const sqlite3_int64 *capacities, int slot_count, unsigned long long random_seed);

// Fills a VFS whose files are the slots of the store.
sqlite3_vfs *store_vfs_make(sqlite3_vfs *vfs, Store_Vfs_Store *store, const char *name);

#endif
