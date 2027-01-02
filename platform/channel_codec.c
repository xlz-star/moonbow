// channel_codec.h 的实现。纯 C，可在所有平台编译（Windows 插件、跨语言向量测试）。
#include "../include/moonbow/channel_codec.h"

#include <stdlib.h>
#include <string.h>

// ── UTF-8 ──

static int32_t utf8_bad(const uint8_t *data, int32_t length) {
  int32_t i = 0;
  while (i < length) {
    uint8_t b0 = data[i];
    if (b0 < 0x80) {
      i += 1;
    } else if (b0 >= 0xC2 && b0 <= 0xDF) {
      if (i + 1 >= length || (data[i + 1] & 0xC0) != 0x80) return 1;
      i += 2;
    } else if (b0 == 0xE0) {
      if (i + 2 >= length || data[i + 1] < 0xA0 || data[i + 1] > 0xBF ||
          (data[i + 2] & 0xC0) != 0x80)
        return 1;
      i += 3;
    } else if ((b0 >= 0xE1 && b0 <= 0xEC) || (b0 >= 0xEE && b0 <= 0xEF)) {
      if (i + 2 >= length || (data[i + 1] & 0xC0) != 0x80 ||
          (data[i + 2] & 0xC0) != 0x80)
        return 1;
      i += 3;
    } else if (b0 == 0xED) {
      if (i + 2 >= length || data[i + 1] < 0x80 || data[i + 1] > 0x9F ||
          (data[i + 2] & 0xC0) != 0x80)
        return 1;
      i += 3;
    } else if (b0 == 0xF0) {
      if (i + 3 >= length || data[i + 1] < 0x90 || data[i + 1] > 0xBF ||
          (data[i + 2] & 0xC0) != 0x80 || (data[i + 3] & 0xC0) != 0x80)
        return 1;
      i += 4;
    } else if (b0 >= 0xF1 && b0 <= 0xF3) {
      if (i + 3 >= length || (data[i + 1] & 0xC0) != 0x80 ||
          (data[i + 2] & 0xC0) != 0x80 || (data[i + 3] & 0xC0) != 0x80)
        return 1;
      i += 4;
    } else if (b0 == 0xF4) {
      if (i + 3 >= length || data[i + 1] < 0x80 || data[i + 1] > 0x8F ||
          (data[i + 2] & 0xC0) != 0x80 || (data[i + 3] & 0xC0) != 0x80)
        return 1;
      i += 4;
    } else {
      return 1;
    }
  }
  return 0;
}

int32_t moonbow_codec_validate_utf8(const uint8_t *data, int32_t length) {
  if (length < 0) return MOONBOW_CODEC_BAD_ARGUMENT;
  if (length > 0 && !data) return MOONBOW_CODEC_BAD_ARGUMENT;
  return utf8_bad(data, length) ? MOONBOW_CODEC_BAD_UTF8 : MOONBOW_CODEC_OK;
}

const char *moonbow_codec_error_name(int32_t code) {
  switch (code) {
    case MOONBOW_CODEC_OK: return "OK";
    case MOONBOW_CODEC_TRUNCATED: return "Truncated";
    case MOONBOW_CODEC_UNKNOWN_TAG: return "UnknownTag";
    case MOONBOW_CODEC_BAD_LENGTH: return "BadLength";
    case MOONBOW_CODEC_BAD_UTF8: return "BadUtf8";
    case MOONBOW_CODEC_DUPLICATE_KEY: return "DuplicateKey";
    case MOONBOW_CODEC_TOO_DEEP: return "TooDeep";
    case MOONBOW_CODEC_TRAILING_BYTES: return "TrailingBytes";
    case MOONBOW_CODEC_LONE_SURROGATE: return "LoneSurrogate";
    case MOONBOW_CODEC_TOO_LARGE: return "TooLarge";
    case MOONBOW_CODEC_OUT_OF_MEMORY: return "OutOfMemory";
    case MOONBOW_CODEC_BAD_ARGUMENT: return "BadArgument";
    default: return "Unknown";
  }
}

// ── 值工具 ──

static void value_clear(MoonbowValue *value) {
  if (!value) return;
  switch (value->kind) {
    case MOONBOW_VALUE_STRING:
      free(value->as.string.data);
      break;
    case MOONBOW_VALUE_BYTES:
      free(value->as.bytes.data);
      break;
    case MOONBOW_VALUE_LIST:
      if (value->as.list.items) {
        for (int32_t i = 0; i < value->as.list.count; ++i) value_clear(&value->as.list.items[i]);
        free(value->as.list.items);
      }
      break;
    case MOONBOW_VALUE_MAP:
      if (value->as.map.entries) {
        for (int32_t i = 0; i < value->as.map.count; ++i) {
          free(value->as.map.entries[i].key);
          if (value->as.map.entries[i].value) {
            value_clear(value->as.map.entries[i].value);
            free(value->as.map.entries[i].value);
          }
        }
        free(value->as.map.entries);
      }
      break;
    default:
      break;
  }
  memset(value, 0, sizeof(*value));
}

void moonbow_codec_free(MoonbowValue *value) { value_clear(value); }
void moonbow_codec_free_bytes(void *data) { free(data); }

void moonbow_value_set_null(MoonbowValue *value) {
  if (value) value->kind = MOONBOW_VALUE_NULL;
}

int32_t moonbow_value_set_bool(MoonbowValue *value, int32_t boolean) {
  if (!value) return MOONBOW_CODEC_BAD_ARGUMENT;
  value->kind = MOONBOW_VALUE_BOOL;
  value->as.boolean = boolean ? 1 : 0;
  return 0;
}

int32_t moonbow_value_set_int(MoonbowValue *value, int64_t integer) {
  if (!value) return MOONBOW_CODEC_BAD_ARGUMENT;
  value->kind = MOONBOW_VALUE_INT;
  value->as.integer = integer;
  return 0;
}

int32_t moonbow_value_set_double(MoonbowValue *value, double number) {
  if (!value) return MOONBOW_CODEC_BAD_ARGUMENT;
  value->kind = MOONBOW_VALUE_DOUBLE;
  value->as.number = number;
  return 0;
}

int32_t moonbow_value_set_string(MoonbowValue *value, const char *data, int32_t length) {
  if (!value || length < 0 || (length > 0 && !data)) return MOONBOW_CODEC_BAD_ARGUMENT;
  char *copy = (char *)malloc((size_t)length + 1);
  if (!copy) return MOONBOW_CODEC_OUT_OF_MEMORY;
  if (length > 0) memcpy(copy, data, (size_t)length);
  copy[length] = '\0';
  value->kind = MOONBOW_VALUE_STRING;
  value->as.string.data = copy;
  value->as.string.length = length;
  return 0;
}

int32_t moonbow_value_set_bytes(MoonbowValue *value, const uint8_t *data, int32_t length) {
  if (!value || length < 0 || (length > 0 && !data)) return MOONBOW_CODEC_BAD_ARGUMENT;
  uint8_t *copy = NULL;
  if (length > 0) {
    copy = (uint8_t *)malloc((size_t)length);
    if (!copy) return MOONBOW_CODEC_OUT_OF_MEMORY;
    memcpy(copy, data, (size_t)length);
  }
  value->kind = MOONBOW_VALUE_BYTES;
  value->as.bytes.data = copy;
  value->as.bytes.length = length;
  return 0;
}

int32_t moonbow_value_set_list(MoonbowValue *value) {
  if (!value) return MOONBOW_CODEC_BAD_ARGUMENT;
  value->kind = MOONBOW_VALUE_LIST;
  value->as.list.items = NULL;
  value->as.list.count = 0;
  return 0;
}

int32_t moonbow_value_set_map(MoonbowValue *value) {
  if (!value) return MOONBOW_CODEC_BAD_ARGUMENT;
  value->kind = MOONBOW_VALUE_MAP;
  value->as.map.entries = NULL;
  value->as.map.count = 0;
  return 0;
}

int32_t moonbow_codec_clone(const MoonbowValue *source, MoonbowValue *out) {
  if (!source || !out) return MOONBOW_CODEC_BAD_ARGUMENT;
  value_clear(out);
  switch (source->kind) {
    case MOONBOW_VALUE_NULL:
      moonbow_value_set_null(out);
      return 0;
    case MOONBOW_VALUE_BOOL:
      return moonbow_value_set_bool(out, source->as.boolean);
    case MOONBOW_VALUE_INT:
      return moonbow_value_set_int(out, source->as.integer);
    case MOONBOW_VALUE_DOUBLE:
      return moonbow_value_set_double(out, source->as.number);
    case MOONBOW_VALUE_STRING:
      return moonbow_value_set_string(out, source->as.string.data, source->as.string.length);
    case MOONBOW_VALUE_BYTES:
      return moonbow_value_set_bytes(out, source->as.bytes.data, source->as.bytes.length);
    case MOONBOW_VALUE_LIST: {
      int32_t count = source->as.list.count;
      if (count < 0) return MOONBOW_CODEC_BAD_ARGUMENT;
      moonbow_value_set_list(out);
      if (count == 0) return 0;
      out->as.list.items = (MoonbowValue *)calloc((size_t)count, sizeof(MoonbowValue));
      if (!out->as.list.items) return MOONBOW_CODEC_OUT_OF_MEMORY;
      for (int32_t i = 0; i < count; ++i) {
        int32_t rc = moonbow_codec_clone(&source->as.list.items[i], &out->as.list.items[i]);
        if (rc != 0) {
          out->as.list.count = i;
          value_clear(out);
          return rc;
        }
        out->as.list.count = i + 1;
      }
      return 0;
    }
    case MOONBOW_VALUE_MAP: {
      int32_t count = source->as.map.count;
      if (count < 0) return MOONBOW_CODEC_BAD_ARGUMENT;
      moonbow_value_set_map(out);
      if (count == 0) return 0;
      out->as.map.entries = (MoonbowMapEntry *)calloc((size_t)count, sizeof(MoonbowMapEntry));
      if (!out->as.map.entries) return MOONBOW_CODEC_OUT_OF_MEMORY;
      for (int32_t i = 0; i < count; ++i) {
        const MoonbowMapEntry *src = &source->as.map.entries[i];
        MoonbowMapEntry *dst = &out->as.map.entries[i];
        dst->key = (char *)malloc((size_t)src->key_length + 1);
        dst->value = (MoonbowValue *)calloc(1, sizeof(MoonbowValue));
        if (!dst->key || !dst->value) {
          out->as.map.count = i + 1;
          value_clear(out);
          return MOONBOW_CODEC_OUT_OF_MEMORY;
        }
        if (src->key_length > 0) memcpy(dst->key, src->key, (size_t)src->key_length);
        dst->key[src->key_length] = '\0';
        dst->key_length = src->key_length;
        out->as.map.count = i + 1;
        int32_t rc = moonbow_codec_clone(src->value, dst->value);
        if (rc != 0) {
          value_clear(out);
          return rc;
        }
      }
      return 0;
    }
    default:
      return MOONBOW_CODEC_BAD_ARGUMENT;
  }
}

int32_t moonbow_value_list_push(MoonbowValue *list, const MoonbowValue *item) {
  if (!list || !item || list->kind != MOONBOW_VALUE_LIST || !item) return MOONBOW_CODEC_BAD_ARGUMENT;
  int32_t count = list->as.list.count;
  if (count == MOONBOW_CODEC_MAX_LENGTH) return MOONBOW_CODEC_TOO_LARGE;
  size_t next = (size_t)count + 1;
  MoonbowValue *items = (MoonbowValue *)realloc(list->as.list.items, next * sizeof(MoonbowValue));
  if (!items) return MOONBOW_CODEC_OUT_OF_MEMORY;
  list->as.list.items = items;
  memset(&items[count], 0, sizeof(MoonbowValue));
  int32_t rc = moonbow_codec_clone(item, &items[count]);
  if (rc != 0) return rc;
  list->as.list.count = count + 1;
  return 0;
}

const MoonbowValue *moonbow_value_map_get_n(
  const MoonbowValue *map, const char *key, int32_t key_length) {
  if (!map || map->kind != MOONBOW_VALUE_MAP || !key || key_length < 0) return NULL;
  for (int32_t i = 0; i < map->as.map.count; ++i) {
    const MoonbowMapEntry *entry = &map->as.map.entries[i];
    if (entry->key_length == key_length &&
        (key_length == 0 || memcmp(entry->key, key, (size_t)key_length) == 0))
      return entry->value;
  }
  return NULL;
}

const MoonbowValue *moonbow_value_map_get(const MoonbowValue *map, const char *key) {
  if (!key) return NULL;
  return moonbow_value_map_get_n(map, key, (int32_t)strlen(key));
}

int32_t moonbow_value_map_set(
  MoonbowValue *map, const char *key, int32_t key_length, const MoonbowValue *item) {
  if (!map || map->kind != MOONBOW_VALUE_MAP || !key || key_length < 0 || !item)
    return MOONBOW_CODEC_BAD_ARGUMENT;
  for (int32_t i = 0; i < map->as.map.count; ++i) {
    MoonbowMapEntry *entry = &map->as.map.entries[i];
    if (entry->key_length == key_length &&
        (key_length == 0 || memcmp(entry->key, key, (size_t)key_length) == 0)) {
      MoonbowValue copy;
      memset(&copy, 0, sizeof(copy));
      int32_t rc = moonbow_codec_clone(item, &copy);
      if (rc != 0) return rc;
      value_clear(entry->value);
      *entry->value = copy;
      return 0;
    }
  }
  if (map->as.map.count == MOONBOW_CODEC_MAX_LENGTH) return MOONBOW_CODEC_TOO_LARGE;
  int32_t count = map->as.map.count;
  size_t next = (size_t)count + 1;
  MoonbowMapEntry *entries =
    (MoonbowMapEntry *)realloc(map->as.map.entries, next * sizeof(MoonbowMapEntry));
  if (!entries) return MOONBOW_CODEC_OUT_OF_MEMORY;
  map->as.map.entries = entries;
  char *key_copy = (char *)malloc((size_t)key_length + 1);
  MoonbowValue *value_copy = (MoonbowValue *)calloc(1, sizeof(MoonbowValue));
  if (!key_copy || !value_copy) {
    free(key_copy);
    free(value_copy);
    return MOONBOW_CODEC_OUT_OF_MEMORY;
  }
  if (key_length > 0) memcpy(key_copy, key, (size_t)key_length);
  key_copy[key_length] = '\0';
  int32_t rc = moonbow_codec_clone(item, value_copy);
  if (rc != 0) {
    free(key_copy);
    free(value_copy);
    return rc;
  }
  entries[count].key = key_copy;
  entries[count].key_length = key_length;
  entries[count].value = value_copy;
  map->as.map.count = count + 1;
  return 0;
}

// ── 编码 ──

typedef struct Encoder {
  uint8_t *data;
  size_t length;
  size_t capacity;
  int32_t error;
} Encoder;

static int32_t encoder_reserve(Encoder *e, size_t extra) {
  if (e->error) return e->error;
  if (extra > (size_t)MOONBOW_CODEC_MAX_LENGTH - e->length) {
    e->error = MOONBOW_CODEC_TOO_LARGE;
    return e->error;
  }
  size_t need = e->length + extra;
  if (need <= e->capacity) return 0;
  size_t cap = e->capacity ? e->capacity : 64;
  while (cap < need) {
    if (cap > ((size_t)MOONBOW_CODEC_MAX_LENGTH) / 2) {
      cap = need;
      break;
    }
    cap *= 2;
  }
  uint8_t *next = (uint8_t *)realloc(e->data, cap);
  if (!next) {
    e->error = MOONBOW_CODEC_OUT_OF_MEMORY;
    return e->error;
  }
  e->data = next;
  e->capacity = cap;
  return 0;
}

static void encoder_byte(Encoder *e, uint8_t byte) {
  if (e->error) return;
  if (encoder_reserve(e, 1) != 0) return;
  e->data[e->length++] = byte;
}

static void encoder_u64(Encoder *e, uint64_t value) {
  if (e->error) return;
  if (encoder_reserve(e, 8) != 0) return;
  for (int i = 0; i < 8; ++i) e->data[e->length++] = (uint8_t)(value >> (i * 8));
}

static void encoder_len(Encoder *e, int32_t n) {
  if (e->error) return;
  if (n < 0) {
    e->error = MOONBOW_CODEC_BAD_ARGUMENT;
    return;
  }
  if (n < 0x80) {
    encoder_byte(e, (uint8_t)n);
  } else {
    uint32_t value = (uint32_t)n;
    while (value >= 0x80) {
      encoder_byte(e, (uint8_t)((value & 0x7F) | 0x80));
      value >>= 7;
    }
    encoder_byte(e, (uint8_t)value);
  }
}

static void encoder_string(Encoder *e, const char *data, int32_t length) {
  if (e->error) return;
  if (length < 0 || (length > 0 && !data)) {
    e->error = MOONBOW_CODEC_BAD_ARGUMENT;
    return;
  }
  if (utf8_bad((const uint8_t *)data, length)) {
    e->error = MOONBOW_CODEC_BAD_UTF8;
    return;
  }
  encoder_len(e, length);
  if (e->error) return;
  if (length > 0) {
    if (encoder_reserve(e, (size_t)length) != 0) return;
    memcpy(e->data + e->length, data, (size_t)length);
    e->length += (size_t)length;
  }
}

static void encode_value(Encoder *e, const MoonbowValue *value, int32_t depth) {
  if (e->error) return;
  if (!value) {
    e->error = MOONBOW_CODEC_BAD_ARGUMENT;
    return;
  }
  switch (value->kind) {
    case MOONBOW_VALUE_NULL:
      encoder_byte(e, 0x00);
      break;
    case MOONBOW_VALUE_BOOL:
      encoder_byte(e, value->as.boolean ? 0x02 : 0x01);
      break;
    case MOONBOW_VALUE_INT: {
      encoder_byte(e, 0x03);
      uint64_t bits;
      memcpy(&bits, &value->as.integer, sizeof(bits));
      encoder_u64(e, bits);
      break;
    }
    case MOONBOW_VALUE_DOUBLE: {
      encoder_byte(e, 0x04);
      uint64_t bits;
      memcpy(&bits, &value->as.number, sizeof(bits));
      encoder_u64(e, bits);
      break;
    }
    case MOONBOW_VALUE_STRING:
      encoder_byte(e, 0x05);
      encoder_string(e, value->as.string.data, value->as.string.length);
      break;
    case MOONBOW_VALUE_BYTES:
      encoder_byte(e, 0x06);
      encoder_len(e, value->as.bytes.length);
      if (e->error) break;
      if (value->as.bytes.length > 0) {
        if (!value->as.bytes.data) {
          e->error = MOONBOW_CODEC_BAD_ARGUMENT;
          break;
        }
        if (encoder_reserve(e, (size_t)value->as.bytes.length) != 0) break;
        memcpy(e->data + e->length, value->as.bytes.data, (size_t)value->as.bytes.length);
        e->length += (size_t)value->as.bytes.length;
      } else if (value->as.bytes.length < 0) {
        e->error = MOONBOW_CODEC_BAD_ARGUMENT;
      }
      break;
    case MOONBOW_VALUE_LIST:
      if (depth >= MOONBOW_CODEC_MAX_DEPTH) {
        e->error = MOONBOW_CODEC_TOO_DEEP;
        break;
      }
      if (value->as.list.count < 0) {
        e->error = MOONBOW_CODEC_BAD_ARGUMENT;
        break;
      }
      encoder_byte(e, 0x07);
      encoder_len(e, value->as.list.count);
      for (int32_t i = 0; i < value->as.list.count && !e->error; ++i)
        encode_value(e, &value->as.list.items[i], depth + 1);
      break;
    case MOONBOW_VALUE_MAP:
      if (depth >= MOONBOW_CODEC_MAX_DEPTH) {
        e->error = MOONBOW_CODEC_TOO_DEEP;
        break;
      }
      if (value->as.map.count < 0) {
        e->error = MOONBOW_CODEC_BAD_ARGUMENT;
        break;
      }
      encoder_byte(e, 0x08);
      encoder_len(e, value->as.map.count);
      for (int32_t i = 0; i < value->as.map.count && !e->error; ++i) {
        const MoonbowMapEntry *entry = &value->as.map.entries[i];
        encoder_string(e, entry->key, entry->key_length);
        encode_value(e, entry->value, depth + 1);
      }
      break;
    default:
      e->error = MOONBOW_CODEC_BAD_ARGUMENT;
      break;
  }
}

int32_t moonbow_codec_encode(
  const MoonbowValue *value, uint8_t **out_data, int32_t *out_length) {
  if (!value || !out_data || !out_length) return MOONBOW_CODEC_BAD_ARGUMENT;
  *out_data = NULL;
  *out_length = 0;
  Encoder e;
  memset(&e, 0, sizeof(e));
  encode_value(&e, value, 0);
  if (e.error) {
    free(e.data);
    return e.error;
  }
  if (e.length > (size_t)MOONBOW_CODEC_MAX_LENGTH) {
    free(e.data);
    return MOONBOW_CODEC_TOO_LARGE;
  }
  if (!e.data) {
    e.data = (uint8_t *)malloc(1);
    if (!e.data) return MOONBOW_CODEC_OUT_OF_MEMORY;
  }
  *out_data = e.data;
  *out_length = (int32_t)e.length;
  return 0;
}

// ── 解码 ──

typedef struct Decoder {
  const uint8_t *data;
  int32_t length;
  int32_t pos;
  int32_t error;
  int32_t error_offset;
} Decoder;

static void decoder_fail(Decoder *d, int32_t code, int32_t offset) {
  if (!d->error) {
    d->error = code;
    d->error_offset = offset;
  }
}

static int32_t decoder_need(Decoder *d, int32_t n) {
  if (n < 0 || n > d->length - d->pos) {
    decoder_fail(d, MOONBOW_CODEC_TRUNCATED, d->pos);
    return 0;
  }
  return 1;
}

static uint8_t decoder_byte(Decoder *d) {
  if (!decoder_need(d, 1)) return 0;
  return d->data[d->pos++];
}

static uint64_t decoder_u64(Decoder *d) {
  if (!decoder_need(d, 8)) return 0;
  const uint8_t *p = d->data + d->pos;
  d->pos += 8;
  uint64_t value = 0;
  for (int i = 0; i < 8; ++i) value |= ((uint64_t)p[i]) << (i * 8);
  return value;
}

static int32_t decoder_len(Decoder *d) {
  int32_t start = d->pos;
  uint32_t result = 0;
  for (int i = 0; i < 5; ++i) {
    if (!decoder_need(d, 1)) return 0;
    int b = d->data[d->pos++];
    if (i == 4 && b > 0x07) {
      decoder_fail(d, MOONBOW_CODEC_BAD_LENGTH, start);
      return 0;
    }
    result |= ((uint32_t)(b & 0x7F)) << (i * 7);
    if (b < 0x80) {
      if (i != 0 && b == 0) {
        decoder_fail(d, MOONBOW_CODEC_BAD_LENGTH, start);
        return 0;
      }
      return (int32_t)result;
    }
  }
  decoder_fail(d, MOONBOW_CODEC_BAD_LENGTH, start);
  return 0;
}

static void decoder_string(Decoder *d, MoonbowValue *out) {
  int32_t n = decoder_len(d);
  if (d->error) return;
  if (!decoder_need(d, n)) return;
  int32_t start = d->pos;
  if (utf8_bad(d->data + start, n)) {
    decoder_fail(d, MOONBOW_CODEC_BAD_UTF8, start);
    return;
  }
  char *copy = (char *)malloc((size_t)n + 1);
  if (!copy) {
    decoder_fail(d, MOONBOW_CODEC_OUT_OF_MEMORY, start);
    return;
  }
  if (n > 0) memcpy(copy, d->data + start, (size_t)n);
  copy[n] = '\0';
  d->pos = start + n;
  out->kind = MOONBOW_VALUE_STRING;
  out->as.string.data = copy;
  out->as.string.length = n;
}

static uint32_t hash_bytes(const char *data, int32_t length) {
  uint32_t hash = 2166136261u;
  for (int32_t i = 0; i < length; ++i) {
    hash ^= (uint8_t)data[i];
    hash *= 16777619u;
  }
  return hash;
}

static void decoder_value(Decoder *d, MoonbowValue *out, int32_t depth) {
  if (d->error) return;
  int32_t tag_offset = d->pos;
  uint8_t tag = decoder_byte(d);
  if (d->error) return;
  memset(out, 0, sizeof(*out));
  switch (tag) {
    case 0x00:
      out->kind = MOONBOW_VALUE_NULL;
      return;
    case 0x01:
      out->kind = MOONBOW_VALUE_BOOL;
      out->as.boolean = 0;
      return;
    case 0x02:
      out->kind = MOONBOW_VALUE_BOOL;
      out->as.boolean = 1;
      return;
    case 0x03: {
      uint64_t bits = decoder_u64(d);
      if (d->error) return;
      out->kind = MOONBOW_VALUE_INT;
      memcpy(&out->as.integer, &bits, sizeof(bits));
      return;
    }
    case 0x04: {
      uint64_t bits = decoder_u64(d);
      if (d->error) return;
      out->kind = MOONBOW_VALUE_DOUBLE;
      memcpy(&out->as.number, &bits, sizeof(bits));
      return;
    }
    case 0x05:
      decoder_string(d, out);
      return;
    case 0x06: {
      int32_t n = decoder_len(d);
      if (d->error) return;
      if (!decoder_need(d, n)) return;
      int32_t start = d->pos;
      uint8_t *copy = NULL;
      if (n > 0) {
        copy = (uint8_t *)malloc((size_t)n);
        if (!copy) {
          decoder_fail(d, MOONBOW_CODEC_OUT_OF_MEMORY, start);
          return;
        }
        memcpy(copy, d->data + start, (size_t)n);
      }
      d->pos = start + n;
      out->kind = MOONBOW_VALUE_BYTES;
      out->as.bytes.data = copy;
      out->as.bytes.length = n;
      return;
    }
    case 0x07: {
      if (depth >= MOONBOW_CODEC_MAX_DEPTH) {
        decoder_fail(d, MOONBOW_CODEC_TOO_DEEP, tag_offset);
        return;
      }
      int32_t count = decoder_len(d);
      if (d->error) return;
      if (!decoder_need(d, count)) return;
      if ((size_t)count > SIZE_MAX / sizeof(MoonbowValue)) {
        decoder_fail(d, MOONBOW_CODEC_OUT_OF_MEMORY, d->pos);
        return;
      }
      MoonbowValue *items = NULL;
      if (count > 0) {
        items = (MoonbowValue *)calloc((size_t)count, sizeof(MoonbowValue));
        if (!items) {
          decoder_fail(d, MOONBOW_CODEC_OUT_OF_MEMORY, d->pos);
          return;
        }
      }
      out->kind = MOONBOW_VALUE_LIST;
      out->as.list.items = items;
      out->as.list.count = 0;
      for (int32_t i = 0; i < count; ++i) {
        decoder_value(d, &items[i], depth + 1);
        out->as.list.count = i + 1;
        if (d->error) {
          value_clear(out);
          return;
        }
      }
      return;
    }
    case 0x08: {
      if (depth >= MOONBOW_CODEC_MAX_DEPTH) {
        decoder_fail(d, MOONBOW_CODEC_TOO_DEEP, tag_offset);
        return;
      }
      int32_t count = decoder_len(d);
      if (d->error) return;
      if (count > (d->length - d->pos) / 2) {
        decoder_fail(d, MOONBOW_CODEC_TRUNCATED, d->pos);
        return;
      }
      if ((size_t)count > SIZE_MAX / sizeof(MoonbowMapEntry)) {
        decoder_fail(d, MOONBOW_CODEC_OUT_OF_MEMORY, d->pos);
        return;
      }
      MoonbowMapEntry *entries = NULL;
      uint32_t *table = NULL;
      uint32_t mask = 0;
      if (count > 0) {
        entries = (MoonbowMapEntry *)calloc((size_t)count, sizeof(MoonbowMapEntry));
        size_t table_size = 16;
        while (table_size < (size_t)count * 2) table_size *= 2;
        table = (uint32_t *)calloc(table_size, sizeof(uint32_t));
        if (!entries || !table) {
          free(entries);
          free(table);
          decoder_fail(d, MOONBOW_CODEC_OUT_OF_MEMORY, d->pos);
          return;
        }
        mask = (uint32_t)table_size - 1;
      }
      out->kind = MOONBOW_VALUE_MAP;
      out->as.map.entries = entries;
      out->as.map.count = 0;
      for (int32_t i = 0; i < count; ++i) {
        MoonbowValue key;
        memset(&key, 0, sizeof(key));
        decoder_string(d, &key);
        if (d->error) {
          value_clear(out);
          free(table);
          return;
        }
        MoonbowMapEntry *entry = &entries[i];
        entry->key = key.as.string.data;
        entry->key_length = key.as.string.length;
        entry->value = (MoonbowValue *)calloc(1, sizeof(MoonbowValue));
        if (!entry->value) {
          decoder_fail(d, MOONBOW_CODEC_OUT_OF_MEMORY, d->pos);
          out->as.map.count = i + 1;
          value_clear(out);
          free(table);
          return;
        }
        out->as.map.count = i + 1;
        // 与 codec.mbt 一致：键的值先解码，再检查键是否重复。
        decoder_value(d, entry->value, depth + 1);
        if (d->error) {
          value_clear(out);
          free(table);
          return;
        }
        uint32_t slot = hash_bytes(entry->key, entry->key_length) & mask;
        int duplicate = 0;
        while (table[slot] != 0) {
          uint32_t other_index = table[slot] - 1;
          const MoonbowMapEntry *other = &entries[other_index];
          if (other->key_length == entry->key_length &&
              (entry->key_length == 0 ||
               memcmp(other->key, entry->key, (size_t)entry->key_length) == 0)) {
            duplicate = 1;
            break;
          }
          slot = (slot + 1) & mask;
        }
        if (duplicate) {
          decoder_fail(d, MOONBOW_CODEC_DUPLICATE_KEY, d->pos);
          value_clear(out);
          free(table);
          return;
        }
        table[slot] = (uint32_t)i + 1;
      }
      free(table);
      return;
    }
    default:
      decoder_fail(d, MOONBOW_CODEC_UNKNOWN_TAG, tag_offset);
      return;
  }
}

int32_t moonbow_codec_decode(
  const uint8_t *data, int32_t length, MoonbowValue *out, int32_t *error_offset) {
  if (error_offset) *error_offset = 0;
  if (!out || length < 0 || (length > 0 && !data)) return MOONBOW_CODEC_BAD_ARGUMENT;
  memset(out, 0, sizeof(*out));
  Decoder d;
  d.data = data;
  d.length = length;
  d.pos = 0;
  d.error = 0;
  d.error_offset = 0;
  if (length == 0) {
    if (error_offset) *error_offset = 0;
    return MOONBOW_CODEC_TRUNCATED;
  }
  decoder_value(&d, out, 0);
  if (!d.error && d.pos != length) decoder_fail(&d, MOONBOW_CODEC_TRAILING_BYTES, d.pos);
  if (d.error) {
    value_clear(out);
    if (error_offset) *error_offset = d.error_offset;
    return d.error;
  }
  return MOONBOW_CODEC_OK;
}
