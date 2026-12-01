// The store VFS of the test programs: a VFS with the interface of SQLite 3,
// whose files are regions of a store that the caller lends. The key-value
// store reads and writes its pages through it, as the pager of SQLite does.
// No path, no system call, no clock.
#include "store_vfs.h"
#include "modus_thin_libc.h"

#define VFS_TEMPORARY_PREFIX "modus-temporary-"

// The border of the contract: a word of SQLite becomes its enum here, and a
// word that names no member is refused.
static int lock_level_of_word(int word, Store_Vfs_Lock_Level *level) {
  switch (word) {
  case SQLITE_LOCK_NONE:
    *level = STORE_VFS_LOCK_NONE;
    return 1;
  case SQLITE_LOCK_SHARED:
    *level = STORE_VFS_LOCK_SHARED;
    return 1;
  case SQLITE_LOCK_RESERVED:
    *level = STORE_VFS_LOCK_RESERVED;
    return 1;
  case SQLITE_LOCK_PENDING:
    *level = STORE_VFS_LOCK_PENDING;
    return 1;
  case SQLITE_LOCK_EXCLUSIVE:
    *level = STORE_VFS_LOCK_EXCLUSIVE;
    return 1;
  }
  return 0;
}

static int access_of_word(int word, Store_Vfs_Access *access) {
  switch (word) {
  case SQLITE_ACCESS_EXISTS:
    *access = STORE_VFS_ACCESS_EXISTS;
    return 1;
  case SQLITE_ACCESS_READWRITE:
    *access = STORE_VFS_ACCESS_READ_WRITE;
    return 1;
  case SQLITE_ACCESS_READ:
    *access = STORE_VFS_ACCESS_READ;
    return 1;
  }
  return 0;
}

void store_vfs_store_attach(Store_Vfs_Store *store, Store_Vfs_Slot *slots, uint64_t slot_count, unsigned char *data,
                            uint64_t data_count, unsigned long long random_seed) {
  memset(store, 0, sizeof *store);
  store->slots = slots;
  store->slot_count = slot_count;
  store->data = data;
  store->data_count = data_count;
  for (uint64_t index = 0; index < slot_count; index++) {
    slots[index].writer_lock_level = STORE_VFS_LOCK_NONE;
    slots[index].open_count = 0;
    slots[index].shared_count = 0;
    slots[index].writer = 0;
  }
  // xorshift has one fixed point, 0: a zero seed takes another constant.
  store->random_state = random_seed ? random_seed : 0x9e3779b97f4a7c15ULL;
}

static Store_Vfs_Store *store_of(sqlite3_vfs *vfs) { return (Store_Vfs_Store *)vfs->pAppData; }

// The bytes of a file, read once from its row and checked: they lie inside
// the data, and the size lies inside the capacity.
typedef struct Slot_Extent {
  unsigned char *bytes;
  sqlite3_int64 capacity;
  sqlite3_int64 size;
} Slot_Extent;

static int slot_extent(Store_Vfs_Store *store, const Store_Vfs_Slot *slot, Slot_Extent *extent) {
  Store_Vfs_Slot copy = store_vfs_slot_read(slot);
  if (copy.offset > store->data_count || copy.capacity < 0 ||
      (uint64_t)copy.capacity > store->data_count - copy.offset || copy.size < 0 || copy.size > copy.capacity)
    return 0;
  extent->bytes = store->data + copy.offset;
  extent->capacity = copy.capacity;
  extent->size = copy.size;
  return 1;
}

static Store_Vfs_Slot *slot_named(Store_Vfs_Store *store, const char *name) {
  for (uint64_t index = 0; index < store->slot_count; index++) {
    Store_Vfs_Slot copy = store_vfs_slot_read(&store->slots[index]);
    if (copy.exists && strncmp(copy.name, name, STORE_VFS_NAME_LIMIT) == 0)
      return &store->slots[index];
  }
  return 0;
}

static Store_Vfs_Slot *free_slot(Store_Vfs_Store *store) {
  for (uint64_t index = 0; index < store->slot_count; index++)
    if (!store_vfs_slot_read(&store->slots[index]).exists)
      return &store->slots[index];
  return 0;
}

// A deleted file leaves zeros: the bytes of the store are a function of the
// files that exist, so two runs give one image of the store.
static void slot_clear(Store_Vfs_Store *store, Store_Vfs_Slot *slot) {
  Slot_Extent extent;
  if (slot_extent(store, slot, &extent) && extent.size > 0)
    memset(extent.bytes, 0, (size_t)extent.size);
  memset(slot->name, 0, sizeof slot->name);
  slot->size = 0;
  slot->exists = 0;
  slot->shared_count = 0;
  slot->writer = 0;
  slot->writer_lock_level = STORE_VFS_LOCK_NONE;
}

static Store_Vfs_File *file_of(sqlite3_file *file) { return (Store_Vfs_File *)file; }

// ---- The methods of a file ------------------------------------------------------

static int file_unlock(sqlite3_file *base, int word);

static int file_close(sqlite3_file *base) {
  Store_Vfs_File *file = file_of(base);
  file_unlock(base, SQLITE_LOCK_NONE);
  Store_Vfs_Slot *slot = file->slot;
  slot->open_count--;
  if (file->delete_on_close && slot->open_count == 0)
    slot_clear(file->store, slot);
  file->base.pMethods = 0;
  return SQLITE_OK;
}

// SQLite asks for zeros past the end of a file, and SQLITE_IOERR_SHORT_READ.
static int file_read(sqlite3_file *base, void *destination, int amount, sqlite3_int64 offset) {
  Store_Vfs_File *file = file_of(base);
  Slot_Extent extent;
  if (amount < 0 || offset < 0 || !destination || !slot_extent(file->store, file->slot, &extent))
    return SQLITE_IOERR_READ;
  sqlite3_int64 available = offset < extent.size ? extent.size - offset : 0;
  sqlite3_int64 taken = available < amount ? available : amount;
  if (taken > 0)
    memcpy(destination, extent.bytes + offset, (size_t)taken);
  if (taken < amount) {
    memset((unsigned char *)destination + taken, 0, (size_t)(amount - taken));
    return SQLITE_IOERR_SHORT_READ;
  }
  return SQLITE_OK;
}

static int file_write(sqlite3_file *base, const void *source, int amount, sqlite3_int64 offset) {
  Store_Vfs_File *file = file_of(base);
  Slot_Extent extent;
  if (amount < 0 || offset < 0 || !source || file->read_only || !slot_extent(file->store, file->slot, &extent))
    return SQLITE_IOERR_WRITE;
  if (offset > extent.capacity || amount > extent.capacity - offset)
    return SQLITE_FULL;
  // The bytes between the end and the offset read as zeros, as in a file
  // that grows with a hole.
  if (offset > extent.size) {
    memset(extent.bytes + extent.size, 0, (size_t)(offset - extent.size));
  }
  memcpy(extent.bytes + offset, source, (size_t)amount);
  if (offset + amount > extent.size)
    file->slot->size = offset + amount;
  return SQLITE_OK;
}

static int file_truncate(sqlite3_file *base, sqlite3_int64 size) {
  Store_Vfs_File *file = file_of(base);
  Slot_Extent extent;
  if (size < 0 || file->read_only || !slot_extent(file->store, file->slot, &extent))
    return SQLITE_IOERR_TRUNCATE;
  if (size > extent.capacity)
    return SQLITE_FULL;
  unsigned char *bytes = extent.bytes;
  sqlite3_int64 old_size = extent.size;
  // The bytes past the new end read as zeros when the file grows again, and
  // the store keeps no copy of what the file dropped.
  if (size > old_size) {
    memset(bytes + old_size, 0, (size_t)(size - old_size));
  } else if (size < old_size) {
    memset(bytes + size, 0, (size_t)(old_size - size));
  }
  file->slot->size = size;
  return SQLITE_OK;
}

// The store is the memory that the caller lends: a write is done when it
// returns, and the caller makes the store durable.
static int file_sync(sqlite3_file *base, int flags) {
  (void)base;
  (void)flags;
  return SQLITE_OK;
}

static int file_size(sqlite3_file *base, sqlite3_int64 *size) {
  Store_Vfs_File *file = file_of(base);
  Slot_Extent extent;
  if (!size || !slot_extent(file->store, file->slot, &extent))
    return SQLITE_IOERR_READ;
  *size = extent.size;
  return SQLITE_OK;
}

// The locks of the files of one store, as SQLite describes them: many
// SHARED, one RESERVED, and EXCLUSIVE once each other SHARED is gone. PENDING
// is the state of a writer that waits for the readers to leave.
static int file_lock(sqlite3_file *base, int word) {
  Store_Vfs_File *file = file_of(base);
  Store_Vfs_Slot *slot = file->slot;
  Store_Vfs_Lock_Level wanted;
  if (!lock_level_of_word(word, &wanted))
    return SQLITE_IOERR_LOCK;
  if (file->lock_level >= wanted)
    return SQLITE_OK;
  switch (wanted) {
  case STORE_VFS_LOCK_NONE:
    return SQLITE_OK;
  case STORE_VFS_LOCK_SHARED:
    if (slot->writer && slot->writer_lock_level >= STORE_VFS_LOCK_PENDING)
      return SQLITE_BUSY;
    slot->shared_count++;
    file->lock_level = STORE_VFS_LOCK_SHARED;
    return SQLITE_OK;
  case STORE_VFS_LOCK_RESERVED:
    if (file->lock_level != STORE_VFS_LOCK_SHARED)
      return SQLITE_IOERR_LOCK;
    if (slot->writer && slot->writer != file->number)
      return SQLITE_BUSY;
    slot->writer = file->number;
    file->lock_level = STORE_VFS_LOCK_RESERVED;
    slot->writer_lock_level = STORE_VFS_LOCK_RESERVED;
    return SQLITE_OK;
  case STORE_VFS_LOCK_PENDING:
    // SQLite never asks for PENDING: it is a step inside EXCLUSIVE.
    return SQLITE_IOERR_LOCK;
  case STORE_VFS_LOCK_EXCLUSIVE:
    if (file->lock_level < STORE_VFS_LOCK_SHARED)
      return SQLITE_IOERR_LOCK;
    if (slot->writer && slot->writer != file->number)
      return SQLITE_BUSY;
    slot->writer = file->number;
    if (slot->shared_count > 1) {
      file->lock_level = STORE_VFS_LOCK_PENDING;
      slot->writer_lock_level = STORE_VFS_LOCK_PENDING;
      return SQLITE_BUSY;
    }
    file->lock_level = STORE_VFS_LOCK_EXCLUSIVE;
    slot->writer_lock_level = STORE_VFS_LOCK_EXCLUSIVE;
    return SQLITE_OK;
  }
  return SQLITE_IOERR_LOCK;
}

static int file_unlock(sqlite3_file *base, int word) {
  Store_Vfs_File *file = file_of(base);
  Store_Vfs_Slot *slot = file->slot;
  Store_Vfs_Lock_Level wanted;
  if (!lock_level_of_word(word, &wanted))
    return SQLITE_IOERR_UNLOCK;
  switch (wanted) {
  case STORE_VFS_LOCK_NONE:
  case STORE_VFS_LOCK_SHARED:
    break;
  case STORE_VFS_LOCK_RESERVED:
  case STORE_VFS_LOCK_PENDING:
  case STORE_VFS_LOCK_EXCLUSIVE:
    return SQLITE_IOERR_UNLOCK;
  }
  if (file->lock_level <= wanted)
    return SQLITE_OK;
  if (slot->writer == file->number) {
    slot->writer = 0;
    slot->writer_lock_level = STORE_VFS_LOCK_NONE;
  }
  if (wanted == STORE_VFS_LOCK_NONE)
    slot->shared_count--;
  file->lock_level = wanted;
  return SQLITE_OK;
}

static int file_check_reserved_lock(sqlite3_file *base, int *reserved) {
  if (!reserved)
    return SQLITE_IOERR_LOCK;
  *reserved = file_of(base)->slot->writer != 0;
  return SQLITE_OK;
}

static int file_control(sqlite3_file *base, int operation, void *argument) {
  (void)base;
  (void)operation;
  (void)argument;
  return SQLITE_NOTFOUND;
}

static int file_sector_size(sqlite3_file *base) {
  (void)base;
  return STORE_VFS_SECTOR_SIZE;
}

static int file_device_characteristics(sqlite3_file *base) {
  (void)base;
  return SQLITE_IOCAP_POWERSAFE_OVERWRITE;
}

// Version 1: no shared memory, so no WAL; no memory map.
static const sqlite3_io_methods file_methods = {
    1,
    file_close,
    file_read,
    file_write,
    file_truncate,
    file_sync,
    file_size,
    file_lock,
    file_unlock,
    file_check_reserved_lock,
    file_control,
    file_sector_size,
    file_device_characteristics,
    0,
    0,
    0,
    0,
    0,
    0,
};

// ---- The methods of the VFS -------------------------------------------------------

static int vfs_open(sqlite3_vfs *vfs, sqlite3_filename name, sqlite3_file *base, int flags, int *out_flags) {
  Store_Vfs_Store *store = store_of(vfs);
  Store_Vfs_File *file = file_of(base);
  // A failed open leaves no methods, so SQLite calls no xClose.
  base->pMethods = 0;
  int read_write = (flags & SQLITE_OPEN_READWRITE) != 0;
  int read_only = (flags & SQLITE_OPEN_READONLY) != 0;
  if (read_write == read_only)
    return SQLITE_CANTOPEN;
  if ((flags & SQLITE_OPEN_CREATE) && !read_write)
    return SQLITE_CANTOPEN;

  char temporary_name[STORE_VFS_NAME_LIMIT];
  if (!name) {
    // A temporary file is written: one opened to read only is refused
    // before it takes a name.
    if (!read_write)
      return SQLITE_CANTOPEN;
    snprintf(temporary_name, sizeof temporary_name, VFS_TEMPORARY_PREFIX "%u", store->temporary_count++);
    name = temporary_name;
    flags |= SQLITE_OPEN_CREATE | SQLITE_OPEN_DELETEONCLOSE;
  }
  if (name[0] == 0 || strlen(name) >= STORE_VFS_NAME_LIMIT)
    return SQLITE_CANTOPEN;

  Store_Vfs_Slot *slot = slot_named(store, name);
  if (slot && (flags & SQLITE_OPEN_EXCLUSIVE) && (flags & SQLITE_OPEN_CREATE))
    return SQLITE_CANTOPEN;
  if (!slot) {
    if (!(flags & SQLITE_OPEN_CREATE))
      return SQLITE_CANTOPEN;
    slot = free_slot(store);
    if (!slot)
      return SQLITE_CANTOPEN;
    slot_clear(store, slot);
    strcpy(slot->name, name);
    slot->exists = 1;
  }
  memset(file, 0, sizeof *file);
  file->store = store;
  file->slot = slot;
  file->number = ++store->file_count;
  file->lock_level = STORE_VFS_LOCK_NONE;
  file->read_only = read_only;
  file->delete_on_close = (flags & SQLITE_OPEN_DELETEONCLOSE) != 0;
  slot->open_count++;
  base->pMethods = &file_methods;
  if (out_flags)
    *out_flags = flags;
  return SQLITE_OK;
}

static int vfs_delete(sqlite3_vfs *vfs, const char *name, int sync_directory) {
  (void)sync_directory;
  if (!name)
    return SQLITE_IOERR_DELETE;
  Store_Vfs_Store *store = store_of(vfs);
  Store_Vfs_Slot *slot = slot_named(store, name);
  if (!slot)
    return SQLITE_IOERR_DELETE_NOENT;
  if (slot->open_count > 0)
    return SQLITE_IOERR_DELETE;
  slot_clear(store, slot);
  return SQLITE_OK;
}

// EXISTS is true for a file with bytes only, as the VFS of Unix answers: an
// empty journal is no hot journal.
static int vfs_access(sqlite3_vfs *vfs, const char *name, int word, int *result) {
  Store_Vfs_Access access;
  if (!name || !result || !access_of_word(word, &access))
    return SQLITE_IOERR_ACCESS;
  Store_Vfs_Store *store = store_of(vfs);
  Store_Vfs_Slot *slot = slot_named(store, name);
  Slot_Extent extent;
  if (slot && !slot_extent(store, slot, &extent))
    return SQLITE_IOERR_ACCESS;
  switch (access) {
  case STORE_VFS_ACCESS_EXISTS:
    *result = slot && extent.size > 0;
    break;
  case STORE_VFS_ACCESS_READ_WRITE:
  case STORE_VFS_ACCESS_READ:
    *result = slot != 0;
    break;
  }
  return SQLITE_OK;
}

// A name is its own full path: the store has no folders.
static int vfs_full_pathname(sqlite3_vfs *vfs, const char *name, int out_count, char *out) {
  (void)vfs;
  if (!name || !out || out_count <= 0)
    return SQLITE_CANTOPEN;
  size_t length = strlen(name);
  if (length >= (size_t)out_count || length >= STORE_VFS_NAME_LIMIT)
    return SQLITE_CANTOPEN;
  memcpy(out, name, length + 1);
  return SQLITE_OK;
}

// The bytes come from the seed that the caller gave: two runs with one seed
// give one database.
static int vfs_randomness(sqlite3_vfs *vfs, int count, char *out) {
  Store_Vfs_Store *store = store_of(vfs);
  if (count < 0 || !out)
    return 0;
  for (int index = 0; index < count; index++) {
    unsigned long long state = store->random_state;
    state ^= state << 13;
    state ^= state >> 7;
    state ^= state << 17;
    store->random_state = state;
    out[index] = (char)(state >> 56);
  }
  return count;
}

// A program reads no clock: it does not sleep, and its time is the start of
// the epoch, 1970-01-01 at 00:00, as a Julian day.
static int vfs_sleep(sqlite3_vfs *vfs, int microseconds) {
  (void)vfs;
  (void)microseconds;
  return 0;
}

static int vfs_current_time(sqlite3_vfs *vfs, double *julian_day) {
  (void)vfs;
  if (!julian_day)
    return SQLITE_ERROR;
  *julian_day = 2440587.5;
  return SQLITE_OK;
}

static int vfs_current_time_milliseconds(sqlite3_vfs *vfs, sqlite3_int64 *julian_milliseconds) {
  (void)vfs;
  if (!julian_milliseconds)
    return SQLITE_ERROR;
  *julian_milliseconds = 210866760000000LL;
  return SQLITE_OK;
}

static int vfs_last_error(sqlite3_vfs *vfs, int count, char *out) {
  (void)vfs;
  if (out && count > 0)
    out[0] = 0;
  return 0;
}

sqlite3_vfs *store_vfs_make(sqlite3_vfs *vfs, Store_Vfs_Store *store, const char *name) {
  if (!vfs || !store || !name)
    return 0;
  memset(vfs, 0, sizeof *vfs);
  vfs->iVersion = 2;
  vfs->szOsFile = (int)sizeof(Store_Vfs_File);
  vfs->mxPathname = STORE_VFS_NAME_LIMIT - 1;
  vfs->zName = name;
  vfs->pAppData = store;
  vfs->xOpen = vfs_open;
  vfs->xDelete = vfs_delete;
  vfs->xAccess = vfs_access;
  vfs->xFullPathname = vfs_full_pathname;
  vfs->xRandomness = vfs_randomness;
  vfs->xSleep = vfs_sleep;
  vfs->xCurrentTime = vfs_current_time;
  vfs->xGetLastError = vfs_last_error;
  vfs->xCurrentTimeInt64 = vfs_current_time_milliseconds;
  return vfs;
}
