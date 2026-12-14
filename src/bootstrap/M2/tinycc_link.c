/* Translate the checked mescc units to one position-independent hex2
 * stream. M2 compiles this file with the stage0 bootstrap library. */
struct line {
  char *text;
  char *unit;
  int data;
  struct line *next;
};

struct line *lines;
struct line *last;
int pointers;

int starts(char *s, char *prefix)
{
  while (prefix[0] != 0) {
    if (s[0] != prefix[0]) return 0;
    s = s + 1;
    prefix = prefix + 1;
  }
  return 1;
}

/* The repeated definitions in tcc.c are identical string literals. */
int repeated(struct line *p, struct line *current, char *value)
{
  char *label = current->text;
  while (p != current) {
    if (p->unit == current->unit) {
      if (match(p->text, label)) {
        require(p->next != 0, "missing literal");
        require(match(p->next->text, value), "different literals");
        return 1;
      }
    }
    p = p->next;
  }
  return 0;
}

char *line_read()
{
  int n = 0;
  char *bigger;
  int i;
  int capacity = 1;
  char *text = malloc(capacity);
  int c = fgetc(stdin);
  while (c != EOF) {
    if (c == 10) break;
    if (n + 1 == capacity) {
      capacity = capacity * 2;
      bigger = malloc(capacity);
      i = 0;
      while (i < n) {
        bigger[i] = text[i];
        i = i + 1;
      }
      text = bigger;
    }
    text[n] = c;
    n = n + 1;
    c = fgetc(stdin);
  }
  if (c == EOF) {
    if (n == 0) return 0;
  }
  text[n] = 0;
  return text;
}

void collect()
{
  int index = 0;
  struct line *p;
  struct line *literal;
  struct line *first_string = 0;
  char *value;
  char *unit = int2str(index, 10, 0);
  int data = 0;
  char *s = line_read();
  while (s != 0) {
    if (match(s, "|")) {
      require(data, "unit without data");
      index = index + 1;
      first_string = 0;
      unit = int2str(index, 10, 0);
      data = 0;
    } else if (s[0] != 0) {
      if (starts(s, ":_string_")) data = 1;
      if (match(s, ":ELF_data")) data = 1;
      p = calloc(1, sizeof(struct line));
      p->unit = unit;
      p->text = s;
      p->data = data;
      if (last == 0) lines = p;
      else last->next = p;
      last = p;
      if (starts(s, ":_string_")) {
        value = line_read();
        require(value != 0, "missing string");
        if (first_string == 0) first_string = p;
        if (repeated(first_string, p, value)) {
          p->text = "";
        } else {
          literal = calloc(1, sizeof(struct line));
          literal->unit = unit;
          literal->text = value;
          literal->data = 1;
          p->next = literal;
          last = literal;
        }
      }
    }
    s = line_read();
  }
  require(data, "missing final unit");
}

void emit(char *s) { fputs(s, stdout); }
void newline() { fputc(10, stdout); }

/* Each definition has one slot in a chain. A unit's own definition
 * wins. An external reference needs a unique definition. */
struct definition {
  struct line *line;
  struct definition *next;
};

struct definition **buckets;
int bucket_count;

int bucket(char *name)
{
  unsigned hash = 0;
  while (name[0] != 0) {
    hash = (hash * 31 + name[0]) % bucket_count;
    name = name + 1;
  }
  return hash;
}

void index_symbols()
{
  struct line *p = lines;
  struct definition *d;
  int i;
  while (p != 0) {
    if (p->text[0] == ':') bucket_count = bucket_count + 1;
    p = p->next;
  }
  require(bucket_count > 0, "missing definitions");
  buckets = calloc(bucket_count, sizeof(struct definition*));
  p = lines;
  while (p != 0) {
    if (p->text[0] == ':') {
      i = bucket(p->text + 1);
      d = malloc(sizeof(struct definition));
      d->line = p;
      d->next = buckets[i];
      buckets[i] = d;
    }
    p = p->next;
  }
}

int symbol(char *name, char *unit)
{
  struct definition *d = buckets[bucket(name)];
  struct line *target = 0;
  int count = 0;
  while (d != 0) {
    if (match(d->line->text + 1, name)) {
      count = count + 1;
      if (target == 0) target = d->line;
      if (d->line->unit == unit) target = d->line;
    }
    d = d->next;
  }
  require(target != 0, "undefined symbol");
  if (count > 1) {
    require(target->unit == unit, "ambiguous symbol");
    emit("unit");
    emit(unit);
    emit("_");
  }
  emit(name);
  return target->data;
}

int joins;
void code(struct line *p)
{
  char *t;
  int c;
  int data;
  char *s = p->text;
  if (match(s, "0f05")) emit("E8 %mes_call");
  else {
    if (match(s, "4881ec A8200000")) emit("E8 %check_frame\n");
    t = s;
    while (t[0] != 0) {
      c = t[0];
      fputc(c, stdout);
      t = t + 1;
      if (in_set(c, ":%")) {
        data = symbol(t, p->unit);
        /* The ternary join precedes the enclosing if's join. */
        if (match(t, "_put_got_entry_18_break")) {
          joins = joins + 1;
          if (joins <= 2) emit("_conditional");
        }
        if (data) {
          if (starts(s, "4c8d15 %")) emit("\n4d8d141a");
          if (starts(s, "488d3d %")) emit("\n488d3c1f");
          if (starts(s, "488d05 %")) emit("\n488d0418");
        }
        break;
      }
    }
    if (match(s, ":longjmp")) emit("\nE9 %refuse");
    if (match(s, ":abort")) emit("\nE9 %refuse");
  }
  newline();
}

void data_line(struct line *p, int table)
{
  char *end;
  char *n;
  char *s = p->text;
  if (s[0] == ':') {
    if (!table) {
      emit(":");
      symbol(s + 1, p->unit);
      newline();
    }
    return;
  }
  while (s[0] != 0) {
    if (s[0] == '&') {
      s = s + 1;
      end = s;
      while (end[0] != 0) {
        if (end[0] == ' ') break;
        end = end + 1;
      }
      require(starts(end, " 00000000"), "not an AMD64 address");
      end[0] = 0;
      n = int2str(pointers, 10, 0);
      pointers = pointers + 1;
      if (table) {
        emit("%ptr");
        emit(n);
        emit(">data_start %");
        require(symbol(s, p->unit), "initializer needs data");
        emit(">data_start\n");
      } else {
        emit("\n:ptr");
        emit(n);
        emit("\n0000000000000000 ");
      }
      end[0] = ' ';
      s = end + 9;
    } else {
      if (!table) fputc(s[0], stdout);
      s = s + 1;
    }
  }
  if (!table) newline();
}

int main()
{
  collect();
  index_symbols();
  struct line *p = lines;
  while (p != 0) {
    if (!p->data) code(p);
    p = p->next;
  }
  require(joins == 5, "unexpected conditional");
  emit(":fixups\n");
  p = lines;
  while (p != 0) {
    if (p->data) data_line(p, 1);
    p = p->next;
  }
  emit(":fixups_end\n:data_start\n0000000000000000 0000000000000000 0000000000000000\n");
  pointers = 0;
  p = lines;
  while (p != 0) {
    if (p->data) data_line(p, 0);
    p = p->next;
  }
  emit(":data_end\n");
  return 0;
}
