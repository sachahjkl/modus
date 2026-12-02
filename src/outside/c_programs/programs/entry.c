// The exports of the test module of the C programs (c_programs.manifest):
// each export takes typed bytes, tables and texts, gives Modus_Answer, and
// writes the error record on a failure, as the exports of the C packages of
// lexpkgs do (src/md/features/c_compiler.md, "The exports of the test
// module"). No address is an integer, and no state stays between two calls:
// a call host can map the arguments at other addresses for each call.
#include "lexpkgs_glue.h"
#include "kv_store.h"
#include "script_output.h"
#include "store_vfs.h"
#include "programs.h"

// The number of each export in c_programs.manifest, from 1: the operation of
// its error record.
enum C_Programs_Export {
  EXPORT_FORMAT_DOUBLE = 1,
  EXPORT_FORMAT_INTEGER = 2,
  EXPORT_PARSE_DOUBLE = 3,
  EXPORT_PARSE_INTEGER = 4,
  EXPORT_PARSE_UNSIGNED = 5,
  EXPORT_MATH = 6,
  EXPORT_SORT_INTEGERS = 7,
  EXPORT_JUMP = 8,
  EXPORT_STREAM_WRITE = 9,
  EXPORT_STREAM_READ_LINES = 10,
  EXPORT_OPEN_BY_NAME = 11,
  EXPORT_HEAP_RUN = 12,
  EXPORT_CODEC_COMPRESS = 13,
  EXPORT_CODEC_DECOMPRESS = 14,
  EXPORT_CODEC_CRC32 = 15,
  EXPORT_SCRIPT_RUN = 16,
  EXPORT_STORE_RUN = 17,
};

// Plan value: the bytes of a text that an export copies with its zero for
// strtod, snprintf and fopen, past the longest text of the tests (1003
// bytes).
#define TEXT_BYTE_LIMIT 4096

// Plan value: the deepest jump that the test asks for. Each frame of descend
// takes about 100 bytes of stack, so 5000 frames fit the stack of a call.
#define JUMP_DEPTH_LIMIT 5000

// Plan value: the repeats of a stream write. The stream stops at its
// capacity, so more repeats only cost time.
#define STREAM_REPEAT_LIMIT 4096

// Format property: the fields file and store of a Store_Step are one byte,
// so a run numbers at most 256 files and 256 key-value stores.
#define STORE_RUN_HANDLE_LIMIT 256

typedef long long Word;

static double double_of(Word bits) {
  double value;
  memcpy(&value, &bits, sizeof value);
  return value;
}

static Word bits_of(double value) {
  Word bits;
  memcpy(&bits, &value, sizeof bits);
  return bits;
}

// ---- The border ----------------------------------------------------------------

static Modus_Answer refuse_argument(Modus_Error_Record *error, int64_t operation, Modus_Error_Kind kind,
                                    Modus_Error_Unit unit, int64_t argument, int64_t value, int64_t limit,
                                    int64_t found) {
  return glue_refuse(error, MODUS_CALL_OUTCOME_ARGUMENT_REFUSED, operation, kind, unit, argument, value, limit, found);
}

static Modus_Answer refuse_place(Modus_Error_Record *error, int64_t operation, int64_t argument, Glue_Place place) {
  return refuse_argument(error, operation, MODUS_ERROR_KIND_BAD_ADDRESS, MODUS_ERROR_UNIT_BYTES, argument,
                         (int64_t)place.address, (int64_t)place.capacity, 0);
}

// An output that cannot hold what the call gives: nothing is written.
static Modus_Answer refuse_room(Modus_Error_Record *error, int64_t operation, Modus_Error_Unit unit, int64_t argument,
                                uint64_t room, uint64_t needed) {
  return glue_refuse(error, MODUS_CALL_OUTCOME_BUDGET_OR_CAPACITY_EXHAUSTED, operation, MODUS_ERROR_KIND_TOO_SMALL,
                     unit, argument, (int64_t)room, (int64_t)needed, 0);
}

static Modus_Answer refuse_arena(Modus_Error_Record *error, int64_t operation, int64_t argument, Glue_Place arena) {
  return glue_refuse(error, MODUS_CALL_OUTCOME_BUDGET_OR_CAPACITY_EXHAUSTED, operation, MODUS_ERROR_KIND_FULL,
                     MODUS_ERROR_UNIT_BYTES, argument, (int64_t)arena.count, 0, 0);
}

// Copies a text with its terminating zero into copy, which holds
// TEXT_BYTE_LIMIT + 1 bytes. Gives 0 and fills answer when the text names no
// memory, is past its bound, or holds a byte 0 that would end it early.
static int text_copy(const Glue_Text *text_place, char *copy, Modus_Error_Record *error, int64_t operation,
                     int64_t argument, Modus_Answer *answer) {
  Glue_Text text = glue_text_read(text_place);
  if (text.address == 0 && text.count > 0) {
    *answer = refuse_argument(error, operation, MODUS_ERROR_KIND_BAD_ADDRESS, MODUS_ERROR_UNIT_BYTES, argument, 0,
                              (int64_t)text.count, 0);
    return 0;
  }
  if (text.count > TEXT_BYTE_LIMIT) {
    *answer = refuse_argument(error, operation, MODUS_ERROR_KIND_TOO_LONG, MODUS_ERROR_UNIT_BYTES, argument,
                              (int64_t)text.count, TEXT_BYTE_LIMIT, 0);
    return 0;
  }
  if (text.count > 0)
    memcpy(copy, text.address, (size_t)text.count);
  copy[text.count] = 0;
  for (uint64_t index = 0; index < text.count; index++) {
    if (copy[index] == 0) {
      *answer = refuse_argument(error, operation, MODUS_ERROR_KIND_BAD_BYTE, MODUS_ERROR_UNIT_BYTES, argument,
                                (int64_t)index, 0, 0);
      return 0;
    }
  }
  return 1;
}

static int fits_int(int64_t value) { return value >= INT_MIN && value <= INT_MAX; }

// How an export uses a place: it reads count rows, changes count rows, or
// appends rows after count up to capacity.
typedef enum Place_Use {
  PLACE_READ,
  PLACE_CHANGE,
  PLACE_APPEND,
} Place_Use;

// One place of an export at its border: a text, bytes or a table, the size
// of one of its rows, and the number of its argument.
typedef struct Border_Place {
  Glue_Place place;
  Place_Use use;
  uint64_t row_bytes;
  int64_t argument;
} Border_Place;

static Border_Place border_place(Glue_Place place, Place_Use use, uint64_t row_bytes, int64_t argument) {
  return (Border_Place){place, use, row_bytes, argument};
}

static Border_Place border_text(Glue_Text text, int64_t argument) {
  return (Border_Place){(Glue_Place){(uint64_t)(uintptr_t)text.address, text.count, text.count}, PLACE_READ, 1,
                        argument};
}

// The bytes that the export can touch in a place: the rows that it reads,
// or each row up to the capacity of a place that it writes.
static uint64_t border_rows(Border_Place place) {
  return place.use == PLACE_READ ? place.place.count : place.place.capacity;
}

static int border_written(Border_Place place) { return place.use != PLACE_READ; }

// The refusal of the places of an export, or 0 when each is a valid place of
// the glue (it names memory, and holds at most its capacity), does not wrap
// the address space, and no place that it writes overlaps another.
// The places are in the order of their arguments.
static int places_refused(const Border_Place *places, int count, int64_t operation, Modus_Error_Record *error,
                          Modus_Answer *answer) {
  for (int index = 0; index < count; index++) {
    Border_Place place = places[index];
    if (!glue_place_valid(place.place)) {
      *answer = refuse_place(error, operation, place.argument, place.place);
      return 1;
    }
    uint64_t rows = border_rows(place);
    if (rows > UINT64_MAX / place.row_bytes || place.place.address > UINT64_MAX - rows * place.row_bytes) {
      *answer = refuse_place(error, operation, place.argument, place.place);
      return 1;
    }
  }
  for (int later = 1; later < count; later++) {
    Border_Place second = places[later];
    uint64_t second_start = second.place.address;
    uint64_t second_end = second_start + border_rows(second) * second.row_bytes;
    for (int earlier = 0; earlier < later; earlier++) {
      Border_Place first = places[earlier];
      uint64_t first_start = first.place.address;
      uint64_t first_end = first_start + border_rows(first) * first.row_bytes;
      if (!border_written(first) && !border_written(second))
        continue;
      if (first_start < first_end && second_start < second_end && first_start < second_end &&
          second_start < first_end) {
        *answer = refuse_argument(error, operation, MODUS_ERROR_KIND_OVERLAP, MODUS_ERROR_UNIT_BYTES, second.argument,
                                  (int64_t)second_start, (int64_t)(second_end - second_start), first.argument);
        return 1;
      }
    }
  }
  return 0;
}

// ---- Text and numbers ------------------------------------------------------------

typedef enum Format_Value_Kind {
  FORMAT_VALUE_DOUBLE,
  FORMAT_VALUE_LONG_LONG,
} Format_Value_Kind;

static int byte_in(char byte, const char *set) { return byte != 0 && strchr(set, byte) != 0; }

// The byte of a format that the export refuses, or -1 when the format holds
// exactly one conversion, of the kind of the value: snprintf reads one value
// of that kind, and a format of the caller must not make it read another
// (%s and %p read an address, %n writes through one). A conversion is
// flags, a width and a precision of digits, a length for an integer, and
// its letter; %% is a byte of text.
static int64_t format_refused_byte(const char *format, Format_Value_Kind kind) {
  int64_t conversions = 0;
  int64_t index = 0;
  while (format[index] != 0) {
    if (format[index] != '%') {
      index++;
      continue;
    }
    int64_t start = index++;
    if (format[index] == '%') {
      index++;
      continue;
    }
    if (conversions == 1)
      return start;
    while (byte_in(format[index], "-+ #0"))
      index++;
    while (format[index] >= '0' && format[index] <= '9')
      index++;
    if (format[index] == '.') {
      index++;
      while (format[index] >= '0' && format[index] <= '9')
        index++;
    }
    const char *letters = "";
    switch (kind) {
    case FORMAT_VALUE_DOUBLE:
      letters = "fFeEgG";
      break;
    case FORMAT_VALUE_LONG_LONG:
      if (format[index] == 'h' || format[index] == 'l') {
        char length = format[index++];
        if (format[index] == length)
          index++;
      } else if (byte_in(format[index], "zjt")) {
        index++;
      }
      letters = "diuxXo";
      break;
    }
    if (!byte_in(format[index], letters))
      return index;
    index++;
    conversions++;
  }
  return conversions == 1 ? -1 : index;
}

static Modus_Answer format_value(int64_t operation, const Glue_Text *format_place, Format_Value_Kind kind,
                                 int64_t value, Glue_Place *output_place, Modus_Error_Record *error) {
  char format[TEXT_BYTE_LIMIT + 1];
  Modus_Answer answer;
  Glue_Place output = glue_place_read(output_place);
  Border_Place places[] = {border_text(glue_text_read(format_place), 1), border_place(output, PLACE_APPEND, 1, 3)};
  if (places_refused(places, 2, operation, error, &answer))
    return answer;
  if (!text_copy(format_place, format, error, operation, 1, &answer))
    return answer;
  int64_t refused_byte = format_refused_byte(format, kind);
  if (refused_byte >= 0)
    return refuse_argument(error, operation, MODUS_ERROR_KIND_BAD_VALUE, MODUS_ERROR_UNIT_BYTES, 1, 0, 0,
                           refused_byte);
  uint64_t room = glue_append_room(output);
  char *at = room > 0 ? (char *)glue_append_at(output) : 0;
  int count = -1;
  switch (kind) {
  case FORMAT_VALUE_DOUBLE:
    count = snprintf(at, (size_t)room, format, double_of(value));
    break;
  case FORMAT_VALUE_LONG_LONG:
    count = snprintf(at, (size_t)room, format, (long long)value);
    break;
  }
  // A conversion that the thin libc does not know is refused whole.
  if (count < 0)
    return refuse_argument(error, operation, MODUS_ERROR_KIND_BAD_VALUE, MODUS_ERROR_UNIT_NONE, 1, 0, 0, 0);
  // snprintf writes what fits and its zero: the place counts the bytes of
  // the text, and the zero stays after them.
  uint64_t written = room == 0 ? 0 : ((uint64_t)count < room ? (uint64_t)count : room - 1);
  glue_append_count(output_place, output, written);
  return glue_success(count);
}

Modus_Answer call_format_double(const Glue_Text *format, int64_t bits, Glue_Place *output, Modus_Error_Record *error) {
  return format_value(EXPORT_FORMAT_DOUBLE, format, FORMAT_VALUE_DOUBLE, bits, output, error);
}

Modus_Answer call_format_integer(const Glue_Text *format, int64_t value, Glue_Place *output,
                                 Modus_Error_Record *error) {
  return format_value(EXPORT_FORMAT_INTEGER, format, FORMAT_VALUE_LONG_LONG, value, output, error);
}

// One row of call_parse_double, call_parse_integer and call_parse_unsigned
// (record Parse_Result of c_programs.manifest).
typedef struct Parse_Result {
  int64_t value;
  uint64_t end;
  int64_t error_number;
} Parse_Result;
_Static_assert(sizeof(Parse_Result) == 24U, "Parse_Result size");

typedef enum Parse_Kind {
  PARSE_DOUBLE,
  PARSE_SIGNED,
  PARSE_UNSIGNED,
} Parse_Kind;

static Modus_Answer parse_text(int64_t operation, const Glue_Text *text_place, Parse_Kind kind, int64_t base,
                               int64_t result_argument, Glue_Place *result_place, Modus_Error_Record *error) {
  char text[TEXT_BYTE_LIMIT + 1];
  Modus_Answer answer;
  Glue_Place result = glue_place_read(result_place);
  Border_Place places[] = {border_text(glue_text_read(text_place), 1),
                           border_place(result, PLACE_APPEND, sizeof(Parse_Result), result_argument)};
  if (places_refused(places, 2, operation, error, &answer))
    return answer;
  if (!text_copy(text_place, text, error, operation, 1, &answer))
    return answer;
  // The base is an int of C: a word past it would reach strtoll cut.
  if (!fits_int(base))
    return refuse_argument(error, operation, MODUS_ERROR_KIND_BAD_VALUE, MODUS_ERROR_UNIT_NONE, 2, base, INT_MAX, 0);
  if (glue_append_room(result) < 1)
    return refuse_room(error, operation, MODUS_ERROR_UNIT_RECORDS, result_argument, glue_append_room(result), 1);
  char *end = text;
  Parse_Result row = {0, 0, 0};
  errno = 0;
  switch (kind) {
  case PARSE_DOUBLE:
    row.value = bits_of(strtod(text, &end));
    break;
  case PARSE_SIGNED:
    row.value = strtoll(text, &end, (int)base);
    break;
  case PARSE_UNSIGNED:
    row.value = (int64_t)strtoull(text, &end, (int)base);
    break;
  }
  row.error_number = errno;
  row.end = (uint64_t)(end - text);
  ((Parse_Result *)(uintptr_t)result.address)[result.count] = row;
  glue_append_count(result_place, result, 1);
  return glue_success(1);
}

Modus_Answer call_parse_double(const Glue_Text *text, Glue_Place *result, Modus_Error_Record *error) {
  return parse_text(EXPORT_PARSE_DOUBLE, text, PARSE_DOUBLE, 0, 2, result, error);
}

Modus_Answer call_parse_integer(const Glue_Text *text, int64_t base, Glue_Place *result, Modus_Error_Record *error) {
  return parse_text(EXPORT_PARSE_INTEGER, text, PARSE_SIGNED, base, 3, result, error);
}

Modus_Answer call_parse_unsigned(const Glue_Text *text, int64_t base, Glue_Place *result, Modus_Error_Record *error) {
  return parse_text(EXPORT_PARSE_UNSIGNED, text, PARSE_UNSIGNED, base, 3, result, error);
}

// The members of the enum Math_Operation of c_programs.manifest.
typedef enum Math_Operation {
  MATH_FLOOR = 1,
  MATH_CEIL = 2,
  MATH_TRUNC = 3,
  MATH_FABS = 4,
  MATH_FMOD = 5,
  MATH_SQRT = 6,
  MATH_LDEXP = 7,
  MATH_FREXP_FRACTION = 8,
  MATH_FREXP_EXPONENT = 9,
  MATH_EXP = 10,
  MATH_LOG = 11,
  MATH_LOG2 = 12,
  MATH_LOG10 = 13,
  MATH_POW = 14,
  MATH_SIN = 15,
  MATH_COS = 16,
  MATH_TAN = 17,
  MATH_ASIN = 18,
  MATH_ACOS = 19,
  MATH_ATAN = 20,
  MATH_ATAN2 = 21,
} Math_Operation;

Modus_Answer call_math(uint64_t operation, int64_t left_bits, int64_t right_bits, Modus_Error_Record *error) {
  double left = double_of(left_bits);
  double right = double_of(right_bits);
  int exponent = 0;
  switch (operation) {
  case MATH_FLOOR:
    return glue_success(bits_of(floor(left)));
  case MATH_CEIL:
    return glue_success(bits_of(ceil(left)));
  case MATH_TRUNC:
    return glue_success(bits_of(trunc(left)));
  case MATH_FABS:
    return glue_success(bits_of(fabs(left)));
  case MATH_FMOD:
    return glue_success(bits_of(fmod(left, right)));
  case MATH_SQRT:
    return glue_success(bits_of(sqrt(left)));
  case MATH_LDEXP:
    if (!fits_int(right_bits))
      return refuse_argument(error, EXPORT_MATH, MODUS_ERROR_KIND_BAD_VALUE, MODUS_ERROR_UNIT_NONE, 3, right_bits,
                             INT_MAX, 0);
    return glue_success(bits_of(ldexp(left, (int)right_bits)));
  case MATH_FREXP_FRACTION:
    return glue_success(bits_of(frexp(left, &exponent)));
  case MATH_FREXP_EXPONENT:
    frexp(left, &exponent);
    return glue_success(exponent);
  case MATH_EXP:
    return glue_success(bits_of(exp(left)));
  case MATH_LOG:
    return glue_success(bits_of(log(left)));
  case MATH_LOG2:
    return glue_success(bits_of(log2(left)));
  case MATH_LOG10:
    return glue_success(bits_of(log10(left)));
  case MATH_POW:
    return glue_success(bits_of(pow(left, right)));
  case MATH_SIN:
    return glue_success(bits_of(sin(left)));
  case MATH_COS:
    return glue_success(bits_of(cos(left)));
  case MATH_TAN:
    return glue_success(bits_of(tan(left)));
  case MATH_ASIN:
    return glue_success(bits_of(asin(left)));
  case MATH_ACOS:
    return glue_success(bits_of(acos(left)));
  case MATH_ATAN:
    return glue_success(bits_of(atan(left)));
  case MATH_ATAN2:
    return glue_success(bits_of(atan2(left, right)));
  }
  // The border of the export: a word that names no operation is refused.
  return refuse_argument(error, EXPORT_MATH, MODUS_ERROR_KIND_BAD_VALUE, MODUS_ERROR_UNIT_NONE, 1, (int64_t)operation,
                         MATH_ATAN2, 0);
}

static int compare_words(const void *left, const void *right) {
  Word a = *(const Word *)left;
  Word b = *(const Word *)right;
  return (a > b) - (a < b);
}

Modus_Answer call_sort_integers(Glue_Place *values_place, Modus_Error_Record *error) {
  Glue_Place values = glue_place_read(values_place);
  Border_Place places[] = {border_place(values, PLACE_CHANGE, sizeof(Word), 1)};
  Modus_Answer answer;
  if (places_refused(places, 1, EXPORT_SORT_INTEGERS, error, &answer))
    return answer;
  if (values.count > 0)
    qsort((void *)(uintptr_t)values.address, (size_t)values.count, sizeof(Word), compare_words);
  return glue_success((int64_t)values.count);
}

static jmp_buf jump_target;
static volatile long jump_depth_reached;

// noinline: each level is a real frame, so longjmp unwinds a real stack.
__attribute__((noinline)) static void descend(long depth, long value) {
  char frame[64];
  memset(frame, (int)depth, sizeof frame);
  jump_depth_reached = depth;
  if (depth == 0)
    longjmp(jump_target, (int)value);
  descend(depth - 1, value + frame[depth % 64] - (char)depth);
}

Modus_Answer call_jump(int64_t depth, int64_t value, Modus_Error_Record *error) {
  if (depth < 0 || depth > JUMP_DEPTH_LIMIT)
    return refuse_argument(error, EXPORT_JUMP, MODUS_ERROR_KIND_BAD_VALUE, MODUS_ERROR_UNIT_NONE, 1, depth,
                           JUMP_DEPTH_LIMIT, 0);
  // longjmp takes an int.
  if (!fits_int(value))
    return refuse_argument(error, EXPORT_JUMP, MODUS_ERROR_KIND_BAD_VALUE, MODUS_ERROR_UNIT_NONE, 2, value, INT_MAX, 0);
  // Values that a call keeps must survive the jump.
  volatile long kept = 7;
  jump_depth_reached = -1;
  int result = setjmp(jump_target);
  if (result == 0) {
    descend((long)depth, (long)value);
    return glue_success(-1);
  }
  return glue_success((Word)result * 1000 + jump_depth_reached + (kept - 7));
}

// ---- Streams ---------------------------------------------------------------------

// The rows of call_stream_write and call_stream_read_lines (records
// Stream_Write_Summary and Stream_Read_Summary of c_programs.manifest).
typedef struct Stream_Write_Summary {
  uint64_t written;
  uint8_t error;
  uint8_t reserved[7];
} Stream_Write_Summary;
_Static_assert(sizeof(Stream_Write_Summary) == 16U, "Stream_Write_Summary size");

typedef struct Stream_Read_Summary {
  uint64_t byte_sum;
  uint64_t line_count;
} Stream_Read_Summary;
_Static_assert(sizeof(Stream_Read_Summary) == 16U, "Stream_Read_Summary size");

Modus_Answer call_stream_write(const Glue_Text *text_place, int64_t repeat, Glue_Place *stream_place,
                               Glue_Place *summary_place, Modus_Error_Record *error) {
  const int64_t operation = EXPORT_STREAM_WRITE;
  char text[TEXT_BYTE_LIMIT + 1];
  Modus_Answer answer;
  Glue_Place bytes = glue_place_read(stream_place);
  Glue_Place summary = glue_place_read(summary_place);
  Border_Place places[] = {border_text(glue_text_read(text_place), 1), border_place(bytes, PLACE_APPEND, 1, 3),
                           border_place(summary, PLACE_APPEND, sizeof(Stream_Write_Summary), 4)};
  if (places_refused(places, 3, operation, error, &answer))
    return answer;
  if (!text_copy(text_place, text, error, operation, 1, &answer))
    return answer;
  if (repeat < 0 || repeat > STREAM_REPEAT_LIMIT)
    return refuse_argument(error, operation, MODUS_ERROR_KIND_BAD_VALUE, MODUS_ERROR_UNIT_NONE, 2, repeat,
                           STREAM_REPEAT_LIMIT, 0);
  if (glue_append_room(summary) < 1)
    return refuse_room(error, operation, MODUS_ERROR_UNIT_RECORDS, 4, glue_append_room(summary), 1);
  // A stream over no byte still writes nothing and records its error.
  static unsigned char no_byte[1];
  uint64_t room = glue_append_room(bytes);
  unsigned char *at = room > 0 ? glue_append_at(bytes) : no_byte;
  FILE stream;
  if (!modus_memory_stream_open(&stream, at, (size_t)room, 0, MODUS_STREAM_WRITE))
    return refuse_place(error, operation, 3, bytes);
  for (int64_t index = 0; index < repeat; index++)
    fprintf(&stream, "%s", text);
  Stream_Write_Summary row = {(uint64_t)stream.length, (uint8_t)(ferror(&stream) != 0), {0}};
  fclose(&stream);
  glue_append_count(stream_place, bytes, row.written);
  ((Stream_Write_Summary *)(uintptr_t)summary.address)[summary.count] = row;
  glue_append_count(summary_place, summary, 1);
  return glue_success((int64_t)row.written);
}

// The checks of call_stream_read_lines: found of its error record, when the
// thin libc breaks one.
typedef enum Stream_Read_Fault {
  STREAM_READ_FAULT_UNGETC_LOST = 1,
  STREAM_READ_FAULT_SECOND_UNGETC_TAKEN = 2,
  STREAM_READ_FAULT_FGETS_EMPTY = 3,
  STREAM_READ_FAULT_NO_END = 4,
} Stream_Read_Fault;

static Modus_Answer refuse_stream_read(Modus_Error_Record *error, Stream_Read_Fault fault) {
  return glue_refuse(error, MODUS_CALL_OUTCOME_DATA_DAMAGED, EXPORT_STREAM_READ_LINES, MODUS_ERROR_KIND_REFUSED,
                     MODUS_ERROR_UNIT_NONE, 0, 0, 0, fault);
}

Modus_Answer call_stream_read_lines(const Glue_Place *content_place, Glue_Place *summary_place,
                                    Modus_Error_Record *error) {
  const int64_t operation = EXPORT_STREAM_READ_LINES;
  Glue_Place content = glue_place_read(content_place);
  Glue_Place summary = glue_place_read(summary_place);
  Border_Place places[] = {border_place(content, PLACE_READ, 1, 1),
                           border_place(summary, PLACE_APPEND, sizeof(Stream_Read_Summary), 2)};
  Modus_Answer answer;
  if (places_refused(places, 2, operation, error, &answer))
    return answer;
  if (glue_append_room(summary) < 1)
    return refuse_room(error, operation, MODUS_ERROR_UNIT_RECORDS, 2, glue_append_room(summary), 1);
  static unsigned char no_byte[1];
  void *bytes = content.count > 0 ? (void *)(uintptr_t)content.address : no_byte;
  FILE stream;
  if (!modus_memory_stream_open(&stream, bytes, (size_t)content.count, (size_t)content.count, MODUS_STREAM_READ))
    return refuse_place(error, operation, 1, content);
  Stream_Read_Summary row = {0, 0};
  char line[16];
  for (;;) {
    int first = fgetc(&stream);
    if (first == EOF)
      break;
    if (ungetc(first, &stream) != first)
      return refuse_stream_read(error, STREAM_READ_FAULT_UNGETC_LOST);
    // A second ungetc is refused: one byte of push back only.
    if (ungetc('x', &stream) != EOF)
      return refuse_stream_read(error, STREAM_READ_FAULT_SECOND_UNGETC_TAKEN);
    if (!fgets(line, sizeof line, &stream))
      return refuse_stream_read(error, STREAM_READ_FAULT_FGETS_EMPTY);
    for (char *at = line; *at; at++)
      row.byte_sum += (unsigned char)*at;
    if (strchr(line, '\n'))
      row.line_count++;
  }
  if (!feof(&stream))
    return refuse_stream_read(error, STREAM_READ_FAULT_NO_END);
  ((Stream_Read_Summary *)(uintptr_t)summary.address)[summary.count] = row;
  glue_append_count(summary_place, summary, 1);
  return glue_success((int64_t)row.byte_sum);
}

Modus_Answer call_open_by_name(const Glue_Text *name_place, Modus_Error_Record *error) {
  char name[TEXT_BYTE_LIMIT + 1];
  Modus_Answer answer;
  Border_Place places[] = {border_text(glue_text_read(name_place), 1)};
  if (places_refused(places, 1, EXPORT_OPEN_BY_NAME, error, &answer))
    return answer;
  if (!text_copy(name_place, name, error, EXPORT_OPEN_BY_NAME, 1, &answer))
    return answer;
  errno = 0;
  FILE *stream = fopen(name, "r");
  return glue_success(stream == 0 && errno == ENOENT);
}

// ---- The heap --------------------------------------------------------------------

// The members of the enums Heap_Operation and Heap_Step_Status of
// c_programs.manifest.
typedef enum Heap_Operation {
  HEAP_OPERATION_INIT = 1,
  HEAP_OPERATION_ALLOCATE = 2,
  HEAP_OPERATION_RELEASE = 3,
  HEAP_OPERATION_RELEASE_AT = 4,
  HEAP_OPERATION_RESIZE = 5,
  HEAP_OPERATION_VERIFY = 6,
  HEAP_OPERATION_CHECK = 7,
  HEAP_OPERATION_WRITE_WORD = 8,
  HEAP_OPERATION_COPY_WORD = 9,
} Heap_Operation;

typedef enum Heap_Step_Status {
  HEAP_STEP_DONE = 0,
  HEAP_STEP_REFUSED = 1,
  HEAP_STEP_CONTENT_LOST = 2,
  HEAP_STEP_OUTSIDE_ARENA = 3,
} Heap_Step_Status;

// The rows of call_heap_run (records Heap_Step, Heap_Block and Heap_Outcome
// of c_programs.manifest). An offset counts from the first byte of the arena,
// or from the payload of the block when from_block is 1.
typedef struct Heap_Step {
  uint8_t operation;
  uint8_t pattern;
  uint8_t from_block;
  uint8_t reserved;
  uint32_t block;
  int64_t offset;
  int64_t size;
  uint64_t word;
  int64_t source;
} Heap_Step;
_Static_assert(sizeof(Heap_Step) == 40U, "Heap_Step size");

typedef struct Heap_Block {
  uint64_t offset; // Of the payload, from the first byte of the arena.
  uint64_t size;
  uint8_t pattern;
  uint8_t in_use;
  uint8_t reserved[6];
} Heap_Block;
_Static_assert(sizeof(Heap_Block) == 24U, "Heap_Block size");

typedef struct Heap_Outcome {
  uint8_t status;
  uint8_t fault;
  uint8_t has_free_blocks;
  uint8_t reserved[5];
  uint64_t block_offset;
  uint64_t start; // Of the first block, from the first byte of the arena; 0 with no heap.
  uint64_t capacity;
  uint64_t top;
  uint64_t live_bytes;
  uint64_t peak_bytes;
  uint64_t refused_requests;
  uint64_t refused_releases;
} Heap_Outcome;
_Static_assert(sizeof(Heap_Outcome) == 72U, "Heap_Outcome size");

static int heap_operation_uses_block(Heap_Step step) {
  switch ((Heap_Operation)step.operation) {
  case HEAP_OPERATION_ALLOCATE:
  case HEAP_OPERATION_RELEASE:
  case HEAP_OPERATION_RESIZE:
  case HEAP_OPERATION_VERIFY:
    return 1;
  case HEAP_OPERATION_RELEASE_AT:
  case HEAP_OPERATION_WRITE_WORD:
  case HEAP_OPERATION_COPY_WORD:
    return step.from_block != 0;
  case HEAP_OPERATION_INIT:
  case HEAP_OPERATION_CHECK:
    return 0;
  }
  return 0;
}

// The refusal of one step at the border, or 0 when the step can run.
static int heap_step_refused(Heap_Step step, uint64_t row, Glue_Place arena, Glue_Place blocks,
                             Modus_Error_Record *error, Modus_Answer *answer) {
  const int64_t operation = EXPORT_HEAP_RUN;
  switch ((Heap_Operation)step.operation) {
  case HEAP_OPERATION_INIT:
  case HEAP_OPERATION_ALLOCATE:
  case HEAP_OPERATION_RELEASE:
  case HEAP_OPERATION_RELEASE_AT:
  case HEAP_OPERATION_RESIZE:
  case HEAP_OPERATION_VERIFY:
  case HEAP_OPERATION_CHECK:
  case HEAP_OPERATION_WRITE_WORD:
  case HEAP_OPERATION_COPY_WORD:
    break;
  default:
    *answer = refuse_argument(error, operation, MODUS_ERROR_KIND_BAD_VALUE, MODUS_ERROR_UNIT_NONE, 2, step.operation,
                              HEAP_OPERATION_COPY_WORD, (int64_t)row);
    return 1;
  }
  if (step.from_block > 1) {
    *answer = refuse_argument(error, operation, MODUS_ERROR_KIND_BAD_VALUE, MODUS_ERROR_UNIT_NONE, 2, step.from_block,
                              1, (int64_t)row);
    return 1;
  }
  if (heap_operation_uses_block(step) && step.block >= blocks.count) {
    *answer = refuse_argument(error, operation, MODUS_ERROR_KIND_OUT_OF_RANGE, MODUS_ERROR_UNIT_RECORDS, 3,
                              (int64_t)step.block + 1, (int64_t)blocks.count, (int64_t)row);
    return 1;
  }
  if (step.operation == HEAP_OPERATION_INIT &&
      (step.offset < 0 || step.size < 0 || (uint64_t)step.offset > arena.count ||
       (uint64_t)step.size > arena.count - (uint64_t)step.offset)) {
    *answer = refuse_argument(error, operation, MODUS_ERROR_KIND_OUT_OF_RANGE, MODUS_ERROR_UNIT_BYTES, 1,
                              step.offset, (int64_t)arena.count, (int64_t)row);
    return 1;
  }
  if ((step.operation == HEAP_OPERATION_ALLOCATE || step.operation == HEAP_OPERATION_RESIZE) && step.size < 0) {
    *answer = refuse_argument(error, operation, MODUS_ERROR_KIND_OUT_OF_RANGE, MODUS_ERROR_UNIT_BYTES, 2,
                              step.size, INT64_MAX, (int64_t)row);
    return 1;
  }
  return 0;
}

// Reads one heap step from caller-shared memory through volatile loads so the
// compiler never re-reads fields after validation.
static Heap_Step heap_step_read(const Heap_Step *place) {
  const volatile Heap_Step *shared = place;
  Heap_Step copy;
  copy.operation = shared->operation;
  copy.pattern = shared->pattern;
  copy.from_block = shared->from_block;
  copy.reserved = 0;
  copy.block = shared->block;
  copy.offset = shared->offset;
  copy.size = shared->size;
  copy.word = shared->word;
  copy.source = shared->source;
  return copy;
}

static int bytes_hold(const unsigned char *bytes, uint64_t count, uint8_t pattern) {
  for (uint64_t index = 0; index < count; index++)
    if (bytes[index] != pattern)
      return 0;
  return 1;
}

// The address that a step names: an offset from the first byte of the arena,
// or from the copied payload offset of the block. The sum wraps as the address
// of C would: the heap and the checks of the arena refuse an address outside.
static unsigned char *heap_step_address(Heap_Step step, int64_t offset, unsigned char *arena_bytes,
                                        uint64_t block_offset) {
  uintptr_t base = (uintptr_t)arena_bytes;
  if (step.from_block)
    base += (uintptr_t)block_offset;
  return (unsigned char *)(base + (uintptr_t)offset);
}

static int inside_arena(const unsigned char *address, uint64_t count, const unsigned char *arena_bytes,
                        Glue_Place arena) {
  uintptr_t start = (uintptr_t)arena_bytes;
  uintptr_t at = (uintptr_t)address;
  return address != 0 && at >= start && at - start <= arena.count && count <= arena.count - (at - start);
}

static Heap_Step_Status heap_step_run(Modus_Heap *heap, Heap_Step step, unsigned char *arena_bytes, Glue_Place arena,
                                      Heap_Block *blocks, Heap_Outcome *outcome) {
  Heap_Block *block = heap_operation_uses_block(step) ? &blocks[step.block] : 0;
  // The caller can change its blocks while the run reads them: the row is
  // read once, and only the copy is used.
  Heap_Block row = {0, 0, 0, 0, {0}};
  if (block) {
    const volatile Heap_Block *shared = block;
    row.offset = shared->offset;
    row.size = shared->size;
    row.pattern = shared->pattern;
    row.in_use = shared->in_use;
  }
  // A block keeps the payload that it held last, released or not, so a step
  // can release it twice; a block that never held one names the pointer 0.
  // The sum wraps as an address of C: the heap refuses one outside.
  unsigned char *payload = row.offset != 0 ? (unsigned char *)((uintptr_t)arena_bytes + (uintptr_t)row.offset) : 0;
  switch ((Heap_Operation)step.operation) {
  case HEAP_OPERATION_INIT:
    return modus_heap_init(heap, arena_bytes + step.offset, (size_t)step.size) == 0 ? HEAP_STEP_DONE
                                                                                     : HEAP_STEP_REFUSED;
  case HEAP_OPERATION_ALLOCATE: {
    unsigned char *taken = modus_heap_allocate(heap, (size_t)step.size);
    if (!taken) {
      *block = (Heap_Block){0, 0, 0, 0, {0}};
      return HEAP_STEP_REFUSED;
    }
    if (!inside_arena(taken, (uint64_t)step.size, arena_bytes, arena))
      return HEAP_STEP_OUTSIDE_ARENA;
    memset(taken, step.pattern, (size_t)step.size);
    uint64_t offset = (uint64_t)(taken - arena_bytes);
    *block = (Heap_Block){offset, (uint64_t)step.size, step.pattern, 1, {0}};
    outcome->block_offset = offset;
    return HEAP_STEP_DONE;
  }
  case HEAP_OPERATION_RELEASE:
    // The release of the pointer 0 is no release.
    if (modus_heap_release(heap, payload) != 0)
      return HEAP_STEP_REFUSED;
    row.in_use = 0;
    *block = row;
    return HEAP_STEP_DONE;
  case HEAP_OPERATION_RELEASE_AT:
    return modus_heap_release(heap, heap_step_address(step, step.offset, arena_bytes, row.offset)) == 0
               ? HEAP_STEP_DONE
               : HEAP_STEP_REFUSED;
  case HEAP_OPERATION_RESIZE: {
    uint64_t kept = row.in_use ? row.size : 0;
    unsigned char *moved = modus_heap_resize(heap, payload, (size_t)step.size);
    if (!moved)
      return HEAP_STEP_REFUSED;
    if (kept > (uint64_t)step.size)
      kept = (uint64_t)step.size;
    if (!inside_arena(moved, (uint64_t)step.size, arena_bytes, arena))
      return HEAP_STEP_OUTSIDE_ARENA;
    Heap_Step_Status status = bytes_hold(moved, kept, row.pattern) ? HEAP_STEP_DONE : HEAP_STEP_CONTENT_LOST;
    memset(moved, step.pattern, (size_t)step.size);
    uint64_t offset = (uint64_t)(moved - arena_bytes);
    *block = (Heap_Block){offset, (uint64_t)step.size, step.pattern, 1, {0}};
    outcome->block_offset = offset;
    return status;
  }
  case HEAP_OPERATION_VERIFY:
    if (!row.in_use)
      return HEAP_STEP_DONE;
    if (!inside_arena(payload, row.size, arena_bytes, arena))
      return HEAP_STEP_OUTSIDE_ARENA;
    return bytes_hold(payload, row.size, row.pattern) ? HEAP_STEP_DONE : HEAP_STEP_CONTENT_LOST;
  case HEAP_OPERATION_CHECK:
    outcome->fault = (uint8_t)modus_heap_check(heap);
    return HEAP_STEP_DONE;
  case HEAP_OPERATION_WRITE_WORD: {
    unsigned char *target = heap_step_address(step, step.offset, arena_bytes, row.offset);
    if (!inside_arena(target, 8, arena_bytes, arena))
      return HEAP_STEP_OUTSIDE_ARENA;
    memcpy(target, &step.word, 8);
    return HEAP_STEP_DONE;
  }
  case HEAP_OPERATION_COPY_WORD: {
    unsigned char *target = heap_step_address(step, step.offset, arena_bytes, row.offset);
    unsigned char *source = heap_step_address(step, step.source, arena_bytes, row.offset);
    if (!inside_arena(target, 8, arena_bytes, arena) || !inside_arena(source, 8, arena_bytes, arena))
      return HEAP_STEP_OUTSIDE_ARENA;
    memmove(target, source, 8);
    return HEAP_STEP_DONE;
  }
  }
  return HEAP_STEP_REFUSED;
}

Modus_Answer call_heap_run(Glue_Place *arena_place, const Glue_Place *steps_place, Glue_Place *blocks_place,
                           Glue_Place *outcomes_place, Modus_Error_Record *error) {
  const int64_t operation = EXPORT_HEAP_RUN;
  Glue_Place arena = glue_place_read(arena_place);
  Glue_Place steps = glue_place_read(steps_place);
  Glue_Place blocks = glue_place_read(blocks_place);
  Glue_Place outcomes = glue_place_read(outcomes_place);
  Modus_Answer answer;
  Border_Place places[] = {border_place(arena, PLACE_CHANGE, 1, 1),
                           border_place(steps, PLACE_READ, sizeof(Heap_Step), 2),
                           border_place(blocks, PLACE_CHANGE, sizeof(Heap_Block), 3),
                           border_place(outcomes, PLACE_APPEND, sizeof(Heap_Outcome), 4)};
  if (places_refused(places, 4, operation, error, &answer))
    return answer;
  if (glue_append_room(outcomes) < steps.count)
    return refuse_room(error, operation, MODUS_ERROR_UNIT_RECORDS, 4, glue_append_room(outcomes), steps.count);
  const Heap_Step *step_rows = (const Heap_Step *)(uintptr_t)steps.address;
  Heap_Block *block_rows = (Heap_Block *)(uintptr_t)blocks.address;
  Heap_Outcome *outcome_rows = (Heap_Outcome *)(uintptr_t)outcomes.address + outcomes.count;
  unsigned char *arena_bytes = (unsigned char *)(uintptr_t)arena.address;
  for (uint64_t index = 0; index < steps.count; index++)
    if (heap_step_refused(heap_step_read(&step_rows[index]), index + 1, arena, blocks, error, &answer))
      return answer;
  Modus_Heap heap;
  memset(&heap, 0, sizeof heap);
  for (uint64_t index = 0; index < steps.count; index++) {
    // The caller can change its steps while the run reads them: each step is
    // read once and checked again before it runs.
    Heap_Step step = heap_step_read(&step_rows[index]);
    if (heap_step_refused(step, index + 1, arena, blocks, error, &answer))
      return answer;
    Heap_Outcome outcome;
    memset(&outcome, 0, sizeof outcome);
    outcome.status = (uint8_t)heap_step_run(&heap, step, arena_bytes, arena, block_rows, &outcome);
    outcome.start = heap.start ? (uint64_t)(heap.start - arena_bytes) : 0;
    outcome.capacity = heap.capacity;
    outcome.top = heap.top;
    outcome.live_bytes = heap.live_bytes;
    outcome.peak_bytes = heap.peak_bytes;
    outcome.refused_requests = heap.refused_requests;
    outcome.refused_releases = heap.refused_releases;
    outcome.has_free_blocks = heap.free_blocks != 0;
    outcome_rows[index] = outcome;
  }
  glue_append_count(outcomes_place, outcomes, steps.count);
  return glue_success((int64_t)steps.count);
}

// ---- The codec -------------------------------------------------------------------

// The refusal of the codec: data that it refuses, an output too small, or an
// arena that cannot pay its table. found holds the Codec_Refusal of a frame
// that it refuses, as c_programs.manifest numbers them.
static Modus_Answer refuse_codec(Modus_Error_Record *error, int64_t operation, long refusal, int64_t input_argument,
                                 uint64_t input_count, int64_t output_argument, uint64_t output_room,
                                 int64_t arena_argument, Glue_Place arena) {
  switch ((Codec_Refusal)refusal) {
  case CODEC_REFUSAL_BAD_ARGUMENT:
    return refuse_argument(error, operation, MODUS_ERROR_KIND_BAD_ADDRESS, MODUS_ERROR_UNIT_BYTES, 0, 0, 0, 0);
  case CODEC_REFUSAL_TRUNCATED:
  case CODEC_REFUSAL_BAD_MAGIC:
  case CODEC_REFUSAL_BAD_OFFSET:
  case CODEC_REFUSAL_SIZE_MISMATCH:
  case CODEC_REFUSAL_BAD_CHECKSUM:
    return glue_refuse(error, MODUS_CALL_OUTCOME_DATA_DAMAGED, operation, MODUS_ERROR_KIND_DAMAGED,
                       MODUS_ERROR_UNIT_BYTES, input_argument, 0, 0, -refusal);
  case CODEC_REFUSAL_OUTPUT_TOO_SMALL:
    return refuse_room(error, operation, MODUS_ERROR_UNIT_BYTES, output_argument, output_room, 0);
  case CODEC_REFUSAL_OUT_OF_MEMORY:
    return refuse_arena(error, operation, arena_argument, arena);
  case CODEC_REFUSAL_INPUT_TOO_LARGE:
    return refuse_argument(error, operation, MODUS_ERROR_KIND_TOO_LONG, MODUS_ERROR_UNIT_BYTES, input_argument,
                           (int64_t)input_count, 0xFFFFFFFFLL, 0);
  }
  return glue_refuse(error, MODUS_CALL_OUTCOME_ARGUMENT_REFUSED, operation, MODUS_ERROR_KIND_REFUSED,
                     MODUS_ERROR_UNIT_NONE, 0, 0, 0, -refusal);
}

Modus_Answer call_codec_compress(const Glue_Place *content_place, Glue_Place *frame_place, Glue_Place *arena_place,
                                 Modus_Error_Record *error) {
  const int64_t operation = EXPORT_CODEC_COMPRESS;
  Glue_Place content = glue_place_read(content_place);
  Glue_Place frame = glue_place_read(frame_place);
  Glue_Place arena = glue_place_read(arena_place);
  Border_Place places[] = {border_place(content, PLACE_READ, 1, 1), border_place(frame, PLACE_APPEND, 1, 2),
                           border_place(arena, PLACE_CHANGE, 1, 3)};
  Modus_Answer answer;
  if (places_refused(places, 3, operation, error, &answer))
    return answer;
  Modus_Heap heap;
  if (!glue_heap_open(&heap, arena))
    return refuse_arena(error, operation, 3, arena);
  uint64_t room = glue_append_room(frame);
  static unsigned char no_byte[1];
  unsigned char *output = room > 0 ? glue_append_at(frame) : no_byte;
  long result = codec_compress(&heap, (const unsigned char *)(uintptr_t)content.address, (size_t)content.count, output,
                               (size_t)room);
  glue_heap_close(&heap);
  if (result < 0)
    return refuse_codec(error, operation, result, 1, content.count, 2, room, 3, arena);
  glue_append_count(frame_place, frame, (uint64_t)result);
  return glue_success(result);
}

Modus_Answer call_codec_decompress(const Glue_Place *frame_place, Glue_Place *content_place,
                                   Modus_Error_Record *error) {
  const int64_t operation = EXPORT_CODEC_DECOMPRESS;
  Glue_Place frame = glue_place_read(frame_place);
  Glue_Place content = glue_place_read(content_place);
  Border_Place places[] = {border_place(frame, PLACE_READ, 1, 1), border_place(content, PLACE_APPEND, 1, 2)};
  Modus_Answer answer;
  if (places_refused(places, 2, operation, error, &answer))
    return answer;
  uint64_t room = glue_append_room(content);
  static unsigned char no_byte[1];
  unsigned char *output = room > 0 ? glue_append_at(content) : no_byte;
  long result =
      codec_decompress((const unsigned char *)(uintptr_t)frame.address, (size_t)frame.count, output, (size_t)room);
  if (result < 0)
    return refuse_codec(error, operation, result, 1, frame.count, 2, room, 0, (Glue_Place){0, 0, 0});
  glue_append_count(content_place, content, (uint64_t)result);
  return glue_success(result);
}

Modus_Answer call_codec_crc32(const Glue_Place *bytes_place, Modus_Error_Record *error) {
  Glue_Place bytes = glue_place_read(bytes_place);
  Border_Place places[] = {border_place(bytes, PLACE_READ, 1, 1)};
  Modus_Answer answer;
  if (places_refused(places, 1, EXPORT_CODEC_CRC32, error, &answer))
    return answer;
  return glue_success(codec_crc32((const unsigned char *)(uintptr_t)bytes.address, (size_t)bytes.count));
}

// ---- The scripting language ------------------------------------------------------

// The members of the enum Script_Status of c_programs.manifest, and the row
// of call_script_run (record Script_Summary).
typedef enum Script_Summary_Status {
  SCRIPT_SUMMARY_DONE = 0,
  SCRIPT_SUMMARY_SYNTAX_ERROR = 1,
  SCRIPT_SUMMARY_RUNTIME_ERROR = 2,
  SCRIPT_SUMMARY_OUT_OF_MEMORY = 3,
  SCRIPT_SUMMARY_STEP_LIMIT = 4,
  SCRIPT_SUMMARY_OUTPUT_OVERFLOW = 5,
} Script_Summary_Status;

typedef struct Script_Summary {
  uint8_t status;
  uint8_t heap_fault;
  uint8_t reserved[6];
  uint64_t output_bytes;
  uint64_t diagnostic_bytes;
  uint64_t heap_bytes_after_close;
} Script_Summary;
_Static_assert(sizeof(Script_Summary) == 32U, "Script_Summary size");

Modus_Answer call_script_run(const Glue_Text *script_place, Glue_Place *output_place, Glue_Place *diagnostic_place,
                             Glue_Place *arena_place, Glue_Place *summary_place, Modus_Error_Record *error) {
  const int64_t operation = EXPORT_SCRIPT_RUN;
  Glue_Text script = glue_text_read(script_place);
  Glue_Place output = glue_place_read(output_place);
  Glue_Place diagnostic = glue_place_read(diagnostic_place);
  Glue_Place arena = glue_place_read(arena_place);
  Glue_Place summary = glue_place_read(summary_place);
  Border_Place places[] = {border_text(script, 1), border_place(output, PLACE_APPEND, 1, 2),
                           border_place(diagnostic, PLACE_APPEND, 1, 3), border_place(arena, PLACE_CHANGE, 1, 4),
                           border_place(summary, PLACE_APPEND, sizeof(Script_Summary), 5)};
  Modus_Answer answer;
  if (places_refused(places, 5, operation, error, &answer))
    return answer;
  if (glue_append_room(summary) < 1)
    return refuse_room(error, operation, MODUS_ERROR_UNIT_RECORDS, 5, glue_append_room(summary), 1);
  Modus_Heap heap;
  if (!glue_heap_open(&heap, arena))
    return refuse_arena(error, operation, 4, arena);
  uint64_t output_room = glue_append_room(output);
  uint64_t diagnostic_room = glue_append_room(diagnostic);
  Script_Status status = script_run((const char *)script.address, (size_t)script.count,
                                    output_room > 0 ? (char *)glue_append_at(output) : 0, (size_t)output_room,
                                    diagnostic_room > 0 ? (char *)glue_append_at(diagnostic) : 0,
                                    (size_t)diagnostic_room, &heap);
  Script_Summary row;
  memset(&row, 0, sizeof row);
  row.heap_fault = (uint8_t)modus_heap_check(&heap);
  row.heap_bytes_after_close = glue_heap_close(&heap);
  row.output_bytes = script_output_length();
  row.diagnostic_bytes = script_diagnostic_length();
  switch (status) {
  case SCRIPT_STATUS_DONE:
    row.status = SCRIPT_SUMMARY_DONE;
    break;
  case SCRIPT_STATUS_SYNTAX_ERROR:
    row.status = SCRIPT_SUMMARY_SYNTAX_ERROR;
    break;
  case SCRIPT_STATUS_RUNTIME_ERROR:
    row.status = SCRIPT_SUMMARY_RUNTIME_ERROR;
    break;
  case SCRIPT_STATUS_OUT_OF_MEMORY:
    row.status = SCRIPT_SUMMARY_OUT_OF_MEMORY;
    break;
  case SCRIPT_STATUS_STEP_LIMIT:
    row.status = SCRIPT_SUMMARY_STEP_LIMIT;
    break;
  case SCRIPT_STATUS_OUTPUT_OVERFLOW:
    row.status = SCRIPT_SUMMARY_OUTPUT_OVERFLOW;
    break;
  case SCRIPT_STATUS_BAD_ARGUMENT:
    // The border above refuses each argument that the language refuses.
    return refuse_argument(error, operation, MODUS_ERROR_KIND_REFUSED, MODUS_ERROR_UNIT_NONE, 0, 0, 0, status);
  }
  glue_append_count(output_place, output, row.output_bytes);
  glue_append_count(diagnostic_place, diagnostic, row.diagnostic_bytes);
  ((Script_Summary *)(uintptr_t)summary.address)[summary.count] = row;
  glue_append_count(summary_place, summary, 1);
  return glue_success((int64_t)row.output_bytes);
}

// ---- The store: the VFS and the key-value store ------------------------------------

// The members of the enums Store_Operation and Handle_Problem of
// c_programs.manifest.
typedef enum Store_Operation {
  STORE_OPERATION_VFS_OPEN = 1,
  STORE_OPERATION_VFS_DELETE = 2,
  STORE_OPERATION_VFS_ACCESS = 3,
  STORE_OPERATION_VFS_FULL_PATHNAME = 4,
  STORE_OPERATION_VFS_RANDOMNESS = 5,
  STORE_OPERATION_VFS_CURRENT_TIME = 6,
  STORE_OPERATION_FILE_READ = 7,
  STORE_OPERATION_FILE_WRITE = 8,
  STORE_OPERATION_FILE_TRUNCATE = 9,
  STORE_OPERATION_FILE_SIZE = 10,
  STORE_OPERATION_FILE_LOCK = 11,
  STORE_OPERATION_FILE_UNLOCK = 12,
  STORE_OPERATION_FILE_RESERVED = 13,
  STORE_OPERATION_FILE_CLOSE = 14,
  STORE_OPERATION_KV_OPEN = 15,
  STORE_OPERATION_KV_BEGIN = 16,
  STORE_OPERATION_KV_PUT = 17,
  STORE_OPERATION_KV_GET = 18,
  STORE_OPERATION_KV_SUM = 19,
  STORE_OPERATION_KV_COMMIT = 20,
  STORE_OPERATION_KV_ROLLBACK = 21,
  STORE_OPERATION_KV_CHECK = 22,
  STORE_OPERATION_KV_CLOSE = 23,
  STORE_OPERATION_KV_ABANDON = 24,
  STORE_OPERATION_HEAP_REPORT = 25,
} Store_Operation;

typedef enum Handle_Problem {
  HANDLE_PROBLEM_NONE = 0,
  HANDLE_PROBLEM_NOT_OPEN = 1,
  HANDLE_PROBLEM_ALREADY_OPEN = 2,
} Handle_Problem;

// The rows of call_store_run (records Store_Step and Store_Outcome of
// c_programs.manifest; Store_Slot is Store_Vfs_Slot of store_vfs.h).
typedef struct Store_Step {
  uint8_t operation;
  uint8_t name_absent;
  uint8_t file;
  uint8_t store;
  int32_t word; // The flags of an open or an access, or the level of a lock.
  int64_t first;
  int64_t second;
  uint64_t input_offset;
  char name[STORE_VFS_NAME_LIMIT];
} Store_Step;
_Static_assert(sizeof(Store_Step) == 96U, "Store_Step size");

typedef struct Store_Outcome {
  int64_t code;
  int64_t value;
  int64_t second;
  uint8_t handle_problem;
  uint8_t reserved[7];
} Store_Outcome;
_Static_assert(sizeof(Store_Outcome) == 32U, "Store_Outcome size");

typedef struct Store_Run {
  Store_Vfs_Store store;
  sqlite3_vfs vfs;
  Modus_Heap heap;
  Store_Vfs_File files[STORE_RUN_HANDLE_LIMIT];
  uint8_t file_open[STORE_RUN_HANDLE_LIMIT];
  Kv_Store *stores[STORE_RUN_HANDLE_LIMIT];
  unsigned char *output;
  uint64_t output_used;
  const unsigned char *input;
} Store_Run;

static int store_operation_takes_name(Store_Operation operation) {
  switch (operation) {
  case STORE_OPERATION_VFS_OPEN:
  case STORE_OPERATION_VFS_DELETE:
  case STORE_OPERATION_VFS_ACCESS:
  case STORE_OPERATION_VFS_FULL_PATHNAME:
    return 1;
  case STORE_OPERATION_VFS_RANDOMNESS:
  case STORE_OPERATION_VFS_CURRENT_TIME:
  case STORE_OPERATION_FILE_READ:
  case STORE_OPERATION_FILE_WRITE:
  case STORE_OPERATION_FILE_TRUNCATE:
  case STORE_OPERATION_FILE_SIZE:
  case STORE_OPERATION_FILE_LOCK:
  case STORE_OPERATION_FILE_UNLOCK:
  case STORE_OPERATION_FILE_RESERVED:
  case STORE_OPERATION_FILE_CLOSE:
  case STORE_OPERATION_KV_OPEN:
  case STORE_OPERATION_KV_BEGIN:
  case STORE_OPERATION_KV_PUT:
  case STORE_OPERATION_KV_GET:
  case STORE_OPERATION_KV_SUM:
  case STORE_OPERATION_KV_COMMIT:
  case STORE_OPERATION_KV_ROLLBACK:
  case STORE_OPERATION_KV_CHECK:
  case STORE_OPERATION_KV_CLOSE:
  case STORE_OPERATION_KV_ABANDON:
  case STORE_OPERATION_HEAP_REPORT:
    return 0;
  }
  return 0;
}

// The bytes of the output that a step takes: a read, randomness and a full
// path each take the count of their step, whatever their result, so the
// caller finds the bytes of each step at a place that it knows before the
// run. The bytes that a step does not write are zero.
static uint64_t store_step_output_bytes(Store_Step step) {
  int appends = step.operation == STORE_OPERATION_FILE_READ || step.operation == STORE_OPERATION_VFS_RANDOMNESS ||
                step.operation == STORE_OPERATION_VFS_FULL_PATHNAME;
  return appends && step.second > 0 ? (uint64_t)step.second : 0;
}

// Reads one store step from caller-shared memory through volatile loads so
// the compiler never re-reads fields after validation.
static Store_Step store_step_read(const Store_Step *place) {
  const volatile Store_Step *shared = place;
  Store_Step copy;
  copy.operation = shared->operation;
  copy.name_absent = shared->name_absent;
  copy.file = shared->file;
  copy.store = shared->store;
  copy.word = shared->word;
  copy.first = shared->first;
  copy.second = shared->second;
  copy.input_offset = shared->input_offset;
  for (int index = 0; index < STORE_VFS_NAME_LIMIT; index++)
    copy.name[index] = shared->name[index];
  return copy;
}

// The refusal of one step at the border, or 0 when the step can run.
static int store_step_refused(Store_Step step, uint64_t row, Glue_Place input, Modus_Error_Record *error,
                              Modus_Answer *answer) {
  const int64_t operation = EXPORT_STORE_RUN;
  if (step.operation < STORE_OPERATION_VFS_OPEN || step.operation > STORE_OPERATION_HEAP_REPORT) {
    *answer = refuse_argument(error, operation, MODUS_ERROR_KIND_BAD_VALUE, MODUS_ERROR_UNIT_NONE, 4, step.operation,
                              STORE_OPERATION_HEAP_REPORT, (int64_t)row);
    return 1;
  }
  if (step.name_absent > 1 || (step.name_absent && !store_operation_takes_name((Store_Operation)step.operation))) {
    *answer = refuse_argument(error, operation, MODUS_ERROR_KIND_BAD_VALUE, MODUS_ERROR_UNIT_NONE, 4, step.name_absent,
                              store_operation_takes_name((Store_Operation)step.operation), (int64_t)row);
    return 1;
  }
  // The VFS takes the count of a read, a write, randomness and a full path as
  // an int of C.
  int counts_bytes = step.operation == STORE_OPERATION_FILE_READ || step.operation == STORE_OPERATION_FILE_WRITE ||
                     step.operation == STORE_OPERATION_VFS_RANDOMNESS ||
                     step.operation == STORE_OPERATION_VFS_FULL_PATHNAME;
  if (counts_bytes && !fits_int(step.second)) {
    *answer = refuse_argument(error, operation, MODUS_ERROR_KIND_BAD_VALUE, MODUS_ERROR_UNIT_BYTES, 4, step.second,
                              INT_MAX, (int64_t)row);
    return 1;
  }
  if (step.operation == STORE_OPERATION_FILE_WRITE && step.second > 0 &&
      (step.input_offset > input.count || (uint64_t)step.second > input.count - step.input_offset)) {
    *answer = refuse_argument(error, operation, MODUS_ERROR_KIND_OUT_OF_RANGE, MODUS_ERROR_UNIT_BYTES, 5,
                              (int64_t)step.input_offset, (int64_t)input.count,
                              (int64_t)row);
    return 1;
  }
  return 0;
}

// The refusal of the slots and the data, or 0 when each row names bytes of
// its own inside the data.
static int store_slots_refused(const Store_Vfs_Slot *slots, Glue_Place slots_place, Glue_Place data,
                               Modus_Error_Record *error, Modus_Answer *answer) {
  const int64_t operation = EXPORT_STORE_RUN;
  if (slots_place.count == 0) {
    *answer = refuse_argument(error, operation, MODUS_ERROR_KIND_EMPTY, MODUS_ERROR_UNIT_RECORDS, 2, 0, 0, 0);
    return 1;
  }
  for (uint64_t index = 0; index < slots_place.count; index++) {
    Store_Vfs_Slot slot = store_vfs_slot_read(&slots[index]);
    int64_t row = (int64_t)index + 1;
    if (slot.capacity <= 0) {
      *answer = refuse_argument(error, operation, MODUS_ERROR_KIND_BAD_VALUE, MODUS_ERROR_UNIT_BYTES, 2, slot.capacity,
                                0, row);
      return 1;
    }
    if (slot.offset > data.count || (uint64_t)slot.capacity > data.count - slot.offset) {
      *answer = refuse_argument(error, operation, MODUS_ERROR_KIND_OUT_OF_RANGE, MODUS_ERROR_UNIT_BYTES, 3,
                                (int64_t)slot.offset, (int64_t)data.count, row);
      return 1;
    }
    if (slot.size < 0 || slot.size > slot.capacity) {
      *answer = refuse_argument(error, operation, MODUS_ERROR_KIND_BAD_VALUE, MODUS_ERROR_UNIT_BYTES, 2, slot.size,
                                slot.capacity, row);
      return 1;
    }
    if (slot.exists > 1) {
      *answer = refuse_argument(error, operation, MODUS_ERROR_KIND_BAD_VALUE, MODUS_ERROR_UNIT_NONE, 2, slot.exists, 1,
                                row);
      return 1;
    }
    if (slot.exists && !memchr(slot.name, 0, sizeof slot.name)) {
      *answer = refuse_argument(error, operation, MODUS_ERROR_KIND_TOO_LONG, MODUS_ERROR_UNIT_BYTES, 2,
                                STORE_VFS_NAME_LIMIT, STORE_VFS_NAME_LIMIT - 1, row);
      return 1;
    }
    // An earlier row is read again into a copy and checked again: the
    // sums below then stay inside the data and do not wrap.
    for (uint64_t earlier = 0; earlier < index; earlier++) {
      Store_Vfs_Slot other = store_vfs_slot_read(&slots[earlier]);
      if (other.capacity <= 0 || other.offset > data.count || (uint64_t)other.capacity > data.count - other.offset) {
        *answer = refuse_argument(error, operation, MODUS_ERROR_KIND_OUT_OF_RANGE, MODUS_ERROR_UNIT_BYTES, 3,
                                  (int64_t)other.offset, (int64_t)data.count, (int64_t)earlier + 1);
        return 1;
      }
      uint64_t start = other.offset;
      uint64_t end = start + (uint64_t)other.capacity;
      if (slot.offset < end && start < slot.offset + (uint64_t)slot.capacity) {
        *answer = refuse_argument(error, operation, MODUS_ERROR_KIND_OVERLAP, MODUS_ERROR_UNIT_BYTES, 2,
                                  (int64_t)slot.offset, slot.capacity, row);
        return 1;
      }
    }
  }
  return 0;
}

// The bytes of the output that the step takes, set to zero, or 0 for a step
// that takes none.
static unsigned char *store_step_output(Store_Run *run, Store_Step step) {
  uint64_t count = store_step_output_bytes(step);
  if (count == 0)
    return 0;
  unsigned char *at = run->output + run->output_used;
  memset(at, 0, (size_t)count);
  run->output_used += count;
  return at;
}

static void store_step_run(Store_Run *run, Store_Step step, Store_Outcome *outcome) {
  char name_copy[STORE_VFS_NAME_LIMIT + 1];
  memcpy(name_copy, step.name, STORE_VFS_NAME_LIMIT);
  name_copy[STORE_VFS_NAME_LIMIT] = 0;
  const char *name = step.name_absent ? 0 : name_copy;
  sqlite3_vfs *vfs = &run->vfs;
  Store_Vfs_File *file = &run->files[step.file];
  sqlite3_file *base = &file->base;
  Kv_Store **store = &run->stores[step.store];
  Store_Operation operation = (Store_Operation)step.operation;
  switch (operation) {
  case STORE_OPERATION_FILE_READ:
  case STORE_OPERATION_FILE_WRITE:
  case STORE_OPERATION_FILE_TRUNCATE:
  case STORE_OPERATION_FILE_SIZE:
  case STORE_OPERATION_FILE_LOCK:
  case STORE_OPERATION_FILE_UNLOCK:
  case STORE_OPERATION_FILE_RESERVED:
  case STORE_OPERATION_FILE_CLOSE:
    if (!run->file_open[step.file]) {
      outcome->handle_problem = HANDLE_PROBLEM_NOT_OPEN;
      return;
    }
    break;
  case STORE_OPERATION_VFS_OPEN:
    if (run->file_open[step.file]) {
      outcome->handle_problem = HANDLE_PROBLEM_ALREADY_OPEN;
      return;
    }
    break;
  case STORE_OPERATION_KV_BEGIN:
  case STORE_OPERATION_KV_PUT:
  case STORE_OPERATION_KV_GET:
  case STORE_OPERATION_KV_SUM:
  case STORE_OPERATION_KV_COMMIT:
  case STORE_OPERATION_KV_ROLLBACK:
  case STORE_OPERATION_KV_CHECK:
  case STORE_OPERATION_KV_CLOSE:
  case STORE_OPERATION_KV_ABANDON:
    if (!*store) {
      outcome->handle_problem = HANDLE_PROBLEM_NOT_OPEN;
      return;
    }
    break;
  case STORE_OPERATION_KV_OPEN:
    if (*store) {
      outcome->handle_problem = HANDLE_PROBLEM_ALREADY_OPEN;
      return;
    }
    break;
  case STORE_OPERATION_VFS_DELETE:
  case STORE_OPERATION_VFS_ACCESS:
  case STORE_OPERATION_VFS_FULL_PATHNAME:
  case STORE_OPERATION_VFS_RANDOMNESS:
  case STORE_OPERATION_VFS_CURRENT_TIME:
  case STORE_OPERATION_HEAP_REPORT:
    break;
  }
  switch (operation) {
  case STORE_OPERATION_VFS_OPEN: {
    int out_flags = 0;
    outcome->code = vfs->xOpen(vfs, name, base, step.word, &out_flags);
    outcome->value = base->pMethods != 0;
    run->file_open[step.file] = base->pMethods != 0;
    return;
  }
  case STORE_OPERATION_VFS_DELETE:
    outcome->code = vfs->xDelete(vfs, name, 0);
    return;
  case STORE_OPERATION_VFS_ACCESS: {
    int result = -1;
    outcome->code = vfs->xAccess(vfs, name, step.word, &result);
    outcome->value = result;
    return;
  }
  case STORE_OPERATION_VFS_FULL_PATHNAME: {
    char *out = (char *)store_step_output(run, step);
    outcome->code = vfs->xFullPathname(vfs, name, (int)step.second, out);
    // The name of the step, not the output: the caller can change the
    // output while the run writes it.
    if (outcome->code == SQLITE_OK)
      outcome->value = (int64_t)strlen(name_copy);
    return;
  }
  case STORE_OPERATION_VFS_RANDOMNESS:
    outcome->code = vfs->xRandomness(vfs, (int)step.second, (char *)store_step_output(run, step));
    return;
  case STORE_OPERATION_VFS_CURRENT_TIME: {
    sqlite3_int64 milliseconds = 0;
    outcome->code = vfs->xCurrentTimeInt64(vfs, &milliseconds);
    outcome->value = milliseconds;
    return;
  }
  case STORE_OPERATION_FILE_READ: {
    // A read of no byte, or of a count that the VFS refuses, still names a
    // place, so the VFS checks the count and not the pointer.
    static unsigned char no_byte[1];
    unsigned char *out = store_step_output(run, step);
    outcome->code = base->pMethods->xRead(base, out ? out : no_byte, (int)step.second, step.first);
    return;
  }
  case STORE_OPERATION_FILE_WRITE: {
    static const unsigned char no_byte[1];
    const unsigned char *source = step.second > 0 ? run->input + step.input_offset : no_byte;
    outcome->code = base->pMethods->xWrite(base, source, (int)step.second, step.first);
    return;
  }
  case STORE_OPERATION_FILE_TRUNCATE:
    outcome->code = base->pMethods->xTruncate(base, step.first);
    return;
  case STORE_OPERATION_FILE_SIZE: {
    sqlite3_int64 size = -1;
    outcome->code = base->pMethods->xFileSize(base, &size);
    outcome->value = size;
    return;
  }
  case STORE_OPERATION_FILE_LOCK:
    outcome->code = base->pMethods->xLock(base, step.word);
    return;
  case STORE_OPERATION_FILE_UNLOCK:
    outcome->code = base->pMethods->xUnlock(base, step.word);
    return;
  case STORE_OPERATION_FILE_RESERVED: {
    int reserved = -1;
    outcome->code = base->pMethods->xCheckReservedLock(base, &reserved);
    outcome->value = reserved;
    return;
  }
  case STORE_OPERATION_FILE_CLOSE:
    outcome->code = base->pMethods->xClose(base);
    run->file_open[step.file] = 0;
    return;
  case STORE_OPERATION_KV_OPEN:
    outcome->code = kv_open(store, &run->heap, vfs, name_copy);
    return;
  case STORE_OPERATION_KV_BEGIN:
    outcome->code = kv_begin(*store);
    return;
  case STORE_OPERATION_KV_PUT:
    outcome->code = kv_put(*store, step.first, step.second);
    return;
  case STORE_OPERATION_KV_GET: {
    long long value = 0;
    outcome->code = kv_get(*store, step.first, &value);
    outcome->value = value;
    return;
  }
  case STORE_OPERATION_KV_SUM: {
    long long sum = 0;
    long long count = 0;
    outcome->code = kv_sum(*store, step.first, step.second, &sum, &count);
    outcome->value = sum;
    outcome->second = count;
    return;
  }
  case STORE_OPERATION_KV_COMMIT:
    outcome->code = kv_commit(*store, (long)step.first);
    return;
  case STORE_OPERATION_KV_ROLLBACK:
    outcome->code = kv_rollback(*store);
    return;
  case STORE_OPERATION_KV_CHECK: {
    long long records = 0;
    outcome->code = kv_check(*store, &records);
    outcome->value = records;
    return;
  }
  case STORE_OPERATION_KV_CLOSE:
    outcome->code = kv_close(*store);
    *store = 0;
    return;
  case STORE_OPERATION_KV_ABANDON:
    kv_abandon(*store);
    *store = 0;
    return;
  case STORE_OPERATION_HEAP_REPORT:
    outcome->value = (int64_t)run->heap.live_bytes;
    outcome->second = modus_heap_check(&run->heap);
    return;
  }
}

Modus_Answer call_store_run(int64_t random_seed, Glue_Place *slots_place, Glue_Place *data_place,
                            const Glue_Place *steps_place, const Glue_Place *input_place, Glue_Place *output_place,
                            Glue_Place *arena_place, Glue_Place *outcomes_place, Modus_Error_Record *error) {
  const int64_t operation = EXPORT_STORE_RUN;
  Glue_Place slots = glue_place_read(slots_place);
  Glue_Place data = glue_place_read(data_place);
  Glue_Place steps = glue_place_read(steps_place);
  Glue_Place input = glue_place_read(input_place);
  Glue_Place output = glue_place_read(output_place);
  Glue_Place arena = glue_place_read(arena_place);
  Glue_Place outcomes = glue_place_read(outcomes_place);
  Modus_Answer answer;
  Border_Place places[] = {border_place(slots, PLACE_CHANGE, sizeof(Store_Vfs_Slot), 2),
                           border_place(data, PLACE_CHANGE, 1, 3),
                           border_place(steps, PLACE_READ, sizeof(Store_Step), 4),
                           border_place(input, PLACE_READ, 1, 5),
                           border_place(output, PLACE_APPEND, 1, 6),
                           border_place(arena, PLACE_CHANGE, 1, 7),
                           border_place(outcomes, PLACE_APPEND, sizeof(Store_Outcome), 8)};
  if (places_refused(places, 7, operation, error, &answer))
    return answer;
  Store_Vfs_Slot *slot_rows = (Store_Vfs_Slot *)(uintptr_t)slots.address;
  const Store_Step *step_rows = (const Store_Step *)(uintptr_t)steps.address;
  if (store_slots_refused(slot_rows, slots, data, error, &answer))
    return answer;
  if (glue_append_room(outcomes) < steps.count)
    return refuse_room(error, operation, MODUS_ERROR_UNIT_RECORDS, 8, glue_append_room(outcomes), steps.count);
  // Each step takes at most INT_MAX bytes, and the sum stops as soon as it
  // passes the room: it stays below the room plus INT_MAX and never wraps.
  uint64_t output_needed = 0;
  for (uint64_t index = 0; index < steps.count; index++) {
    Store_Step step = store_step_read(&step_rows[index]);
    if (store_step_refused(step, index + 1, input, error, &answer))
      return answer;
    output_needed += store_step_output_bytes(step);
    if (output_needed > glue_append_room(output))
      return refuse_room(error, operation, MODUS_ERROR_UNIT_BYTES, 6, glue_append_room(output), output_needed);
  }

  Store_Run run_memory;
  Store_Run *run = &run_memory;
  memset(run, 0, sizeof *run);
  store_vfs_store_attach(&run->store, slot_rows, slots.count, (unsigned char *)(uintptr_t)data.address, data.count,
                         (unsigned long long)random_seed);
  store_vfs_make(&run->vfs, &run->store, "modus");
  // An arena that holds no heap leaves the heap unmade: each key-value store
  // that it cannot pay gives KV_STATUS_NO_MEMORY.
  if (!glue_heap_open(&run->heap, arena))
    memset(&run->heap, 0, sizeof run->heap);
  run->output = glue_append_at(output);
  run->input = (const unsigned char *)(uintptr_t)input.address;
  Store_Outcome *outcome_rows = (Store_Outcome *)(uintptr_t)outcomes.address + outcomes.count;
  uint64_t output_left = output_needed;
  for (uint64_t index = 0; index < steps.count; index++) {
    // The caller can change its steps while the run reads them: each step is
    // read once and checked again before it runs.
    Store_Step step = store_step_read(&step_rows[index]);
    if (store_step_refused(step, index + 1, input, error, &answer)) {
      glue_heap_close(&run->heap);
      return answer;
    }
    if (store_step_output_bytes(step) > output_left) {
      glue_heap_close(&run->heap);
      return refuse_room(error, operation, MODUS_ERROR_UNIT_BYTES, 6, output_left, store_step_output_bytes(step));
    }
    output_left -= store_step_output_bytes(step);
    Store_Outcome outcome;
    memset(&outcome, 0, sizeof outcome);
    store_step_run(run, step, &outcome);
    outcome_rows[index] = outcome;
  }
  // A file or a key-value store that is still open ends with the run, as at a
  // stop of the machine: the slots keep what the files wrote.
  glue_heap_close(&run->heap);
  glue_append_count(output_place, output, run->output_used);
  glue_append_count(outcomes_place, outcomes, steps.count);
  return glue_success((int64_t)steps.count);
}
