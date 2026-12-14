/* Each archive record has two little-endian 64-bit lengths. M2 targets
   AMD64, where a long is eight bytes and unaligned loads are allowed. */
struct stage_file {
  char *name;
  long length;
  char *bytes;
  long size;
  struct stage_file *next;
};

struct stage_port {
  long number;
  char *bytes;
  long size;
  struct stage_port *next;
};

struct stage_file *stage_files;
struct stage_port *stage_ports;
long stage_output;
long *stage_argv;
long stage_argc;

/* Bound each scan by the record, including the last terminator. */
long stage_arguments(char *text, long size)
{
  if (size <= 0) return -1;
  if (text[size - 1] != 0) return -1;
  long i = 0;
  while (i < size) {
    if (text[i] == 0) stage_argc = stage_argc + 1;
    i = i + 1;
  }
  stage_argv = malloc((stage_argc + 1) * sizeof(long));
  long index = 0;
  i = 0;
  while (i < size) {
    stage_argv[index] = cast_charp_to_long(text + i);
    index = index + 1;
    while (text[i] != 0) i = i + 1;
    i = i + 1;
  }
  stage_argv[index] = 0;
  return 1;
}

struct stage_file *stage_find(char *name, long length)
{
  struct stage_file *file = stage_files;
  while (file != 0) {
    /* M2 evaluates both operands of &&. Check the length before reading. */
    if (file->length == length) {
      if (memcmp(file->name, name, length) == 0) return file;
    }
    file = file->next;
  }
  return 0;
}

long stage_port_open(struct stage_file *file, long number)
{
  struct stage_port *port = malloc(sizeof(struct stage_port));
  port->number = number;
  port->bytes = file->bytes;
  port->size = file->size;
  port->next = stage_ports;
  stage_ports = port;
  return number;
}

long stage_start(char *source, long size)
{
  while (size > 0) {
    if (size < 16) return -1;
    long *header = cast_voidp_to_longp(source);
    long length = header[0];
    long count = header[1];
    size = size - 16;
    if (length <= 0 || length > size) return -1;
    size = size - length;
    if (count < 0 || count > size) return -1;
    source = source + 16;
    if (stage_find(source, length) != 0) return -1;
    struct stage_file *file = malloc(sizeof(struct stage_file));
    file->name = source;
    file->length = length;
    file->bytes = source + length;
    file->size = count;
    file->next = stage_files;
    stage_files = file;
    source = file->bytes + count;
    size = size - count;
  }
  if (stage_find("mes/module/mes/boot.scm", 23) == 0) return -1;
  struct stage_file *input = stage_find("stdin", 5);
  if (input != 0) return stage_port_open(input, 0);
  if (stage_find("mescc.scm", 9) == 0) return -1;
  struct stage_file *arguments = stage_find("arguments", 9);
  if (arguments == 0) return -1;
  return stage_arguments(arguments->bytes, arguments->size);
}

long stage_open(long operation, char *name, long flags)
{
  if (operation == SYS_open && flags != O_RDONLY) {
    if (flags != (O_WRONLY | O_CREAT | O_TRUNC)) return -1;
    if (strcmp(name, "result.M1") != 0 || stage_output != 0) return -1;
    stage_output = 3;
    return stage_output;
  }
  /* The loader joins a directory ending in "/" with an absolute suffix. */
  if (name[0] == '.') {
    if (name[1] == '/') name = name + 2;
  }
  if (operation == SYS_access && flags != 0 && flags != 4) return -1;
  struct stage_file *file = stage_files;
  while (file != 0) {
    long i = 0;
    long used = 0;
    while (name[i] != 0) {
      if (name[i] != '/' || name[i + 1] != '/') {
        if (used == file->length) break;
        if (name[i] != file->name[used]) break;
        used = used + 1;
      }
      i = i + 1;
    }
    if (name[i] == 0 && used == file->length) break;
    file = file->next;
  }
  if (file == 0) return -2;
  if (operation == SYS_access) return 0;
  /* Descriptors 0..2 are standard streams and 3 is the single output. */
  long number = 4;
  if (stage_ports != 0) {
    if (stage_ports->number >= 4) number = stage_ports->number + 1;
  }
  return stage_port_open(file, number);
}

long stage_read(long number, char *buffer, long count)
{
  if (count < 0) return -1;
  struct stage_port *port = stage_ports;
  while (port != 0) {
    if (port->number == number) {
      if (count > port->size) count = port->size;
      memcpy(buffer, port->bytes, count);
      port->size = port->size - count;
      port->bytes = port->bytes + count;
      return count;
    }
    port = port->next;
  }
  return -1;
}
