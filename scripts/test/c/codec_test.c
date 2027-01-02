// channel_codec.h 的本地/Windows 自动测试。argv[1] 是 codec_vectors.txt。
#include <moonbow/channel_codec.h>

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int failures = 0;

#define CHECK(cond) do { \
  if (!(cond)) { \
    fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond); \
    failures += 1; \
  } \
} while (0)

static int hex_digit(int c) {
  if (c >= '0' && c <= '9') return c - '0';
  if (c >= 'a' && c <= 'f') return c - 'a' + 10;
  if (c >= 'A' && c <= 'F') return c - 'A' + 10;
  return -1;
}

static int parse_hex(const char *text, uint8_t **out, int32_t *out_length) {
  size_t length = strlen(text);
  uint8_t *data = (uint8_t *)malloc(length / 2 + 1);
  if (!data) return -1;
  int32_t count = 0;
  int high = -1;
  for (size_t i = 0; i < length; ++i) {
    int c = (unsigned char)text[i];
    if (c == ' ' || c == '\t' || c == '\r' || c == '\n') continue;
    int digit = hex_digit(c);
    if (digit < 0) {
      free(data);
      return -1;
    }
    if (high < 0) high = digit;
    else {
      data[count++] = (uint8_t)((high << 4) | digit);
      high = -1;
    }
  }
  if (high >= 0) {
    free(data);
    return -1;
  }
  *out = data;
  *out_length = count;
  return 0;
}

static int bytes_equal(const uint8_t *a, int32_t alen, const uint8_t *b, int32_t blen) {
  return alen == blen && (alen == 0 || memcmp(a, b, (size_t)alen) == 0);
}

static int check_vectors(const char *file) {
  FILE *stream = fopen(file, "r");
  if (!stream) {
    fprintf(stderr, "cannot open %s\n", file);
    return 1;
  }
  static char line[1 << 20];
  int count = 0;
  while (fgets(line, sizeof(line), stream)) {
    char *p = line;
    while (*p == ' ' || *p == '\t') ++p;
    if (*p == '#' || *p == '\n' || *p == '\r' || *p == '\0') continue;
    char *kind = strtok(p, " \t\r\n");
    char *name = strtok(NULL, " \t\r\n");
    char *hex = strtok(NULL, "\r\n");
    if (!kind || !name || !hex) {
      fprintf(stderr, "bad vector line: %s", line);
      failures += 1;
      continue;
    }
    uint8_t *data = NULL;
    int32_t length = 0;
    if (strcmp(hex, "-") == 0) {
      data = (uint8_t *)malloc(1);
      length = 0;
    } else if (parse_hex(hex, &data, &length) != 0) {
      fprintf(stderr, "bad hex in %s\n", name);
      failures += 1;
      continue;
    }
    count += 1;
    MoonbowValue value;
    memset(&value, 0, sizeof(value));
    int32_t offset = 0;
    int32_t rc = moonbow_codec_decode(data, length, &value, &offset);
    if (strcmp(kind, "ok") == 0) {
      if (rc != 0) {
        fprintf(stderr, "FAIL decode %s: %s (offset %d)\n", name, moonbow_codec_error_name(rc), (int)offset);
        failures += 1;
      } else {
        uint8_t *encoded = NULL;
        int32_t encoded_length = 0;
        int32_t erc = moonbow_codec_encode(&value, &encoded, &encoded_length);
        if (erc != 0) {
          fprintf(stderr, "FAIL encode %s: %s\n", name, moonbow_codec_error_name(erc));
          failures += 1;
        } else if (!bytes_equal(data, length, encoded, encoded_length)) {
          fprintf(stderr, "FAIL roundtrip %s: %d bytes -> %d bytes\n", name, (int)length, (int)encoded_length);
          failures += 1;
        }
        moonbow_codec_free_bytes(encoded);
      }
      moonbow_codec_free(&value);
    } else {
      const char *expected = name;
      char expected_name[64];
      size_t expected_length = strcspn(expected, "(");
      if (expected_length >= sizeof(expected_name)) expected_length = sizeof(expected_name) - 1;
      memcpy(expected_name, expected, expected_length);
      expected_name[expected_length] = '\0';
      if (rc == 0) {
        fprintf(stderr, "FAIL decode %s: expected %s, got OK (hex %s)\n", hex, expected_name, hex);
        failures += 1;
      } else if (strcmp(moonbow_codec_error_name(rc), expected_name) != 0) {
        fprintf(stderr, "FAIL error %s: expected %s, got %s (offset %d)\n", name, expected_name,
                moonbow_codec_error_name(rc), (int)offset);
        failures += 1;
      }
      moonbow_codec_free(&value);
    }
    free(data);
  }
  fclose(stream);
  if (count < 50) {
    fprintf(stderr, "too few vectors: %d\n", count);
    failures += 1;
  }
  return 0;
}

static void check_nested_and_constructors(void) {
  // 128 层 list 合法，129 层 TooDeep；与 MoonBit 的 MAX_DEPTH 一致。
  uint8_t deep[300];
  MoonbowValue root;
  memset(&root, 0, sizeof(root));
  int32_t length = 0;
  for (int depth = 127; depth >= 0; --depth) {
    deep[length++] = 0x07;
    deep[length++] = 0x01;
  }
  deep[length - 1] = 0x00;
  int32_t rc = moonbow_codec_decode(deep, length, &root, NULL);
  CHECK(rc == MOONBOW_CODEC_OK);
  // 129 层：在 128 层外面再包一层 list。
  uint8_t deeper[302];
  deeper[0] = 0x07;
  deeper[1] = 0x01;
  memcpy(deeper + 2, deep, (size_t)length);
  MoonbowValue tmp;
  memset(&tmp, 0, sizeof(tmp));
  rc = moonbow_codec_decode(deeper, length + 2, &tmp, NULL);
  CHECK(rc == MOONBOW_CODEC_TOO_DEEP);
  moonbow_codec_free(&root);

  // 构造值与访问器：map、list、字符串/字节深拷贝。
  MoonbowValue map;
  memset(&map, 0, sizeof(map));
  moonbow_value_set_map(&map);
  MoonbowValue value;
  memset(&value, 0, sizeof(value));
  moonbow_value_set_string(&value, "move", 4);
  CHECK(moonbow_value_map_set(&map, "method", 6, &value) == 0);
  moonbow_codec_free(&value);
  memset(&value, 0, sizeof(value));
  moonbow_value_set_int(&value, -2);
  CHECK(moonbow_value_map_set(&map, "n", 1, &value) == 0);
  moonbow_codec_free(&value);
  memset(&value, 0, sizeof(value));
  moonbow_value_set_list(&value);
  MoonbowValue inner;
  memset(&inner, 0, sizeof(inner));
  moonbow_value_set_bytes(&inner, (const uint8_t *)"\x01\x02", 2);
  CHECK(moonbow_value_list_push(&value, &inner) == 0);
  moonbow_codec_free(&inner);
  CHECK(moonbow_value_map_set(&map, "args", 4, &value) == 0);
  moonbow_codec_free(&value);
  const MoonbowValue *method = moonbow_value_map_get(&map, "method");
  CHECK(method && method->kind == MOONBOW_VALUE_STRING && method->as.string.length == 4);
  CHECK(method && memcmp(method->as.string.data, "move", 4) == 0);
  const MoonbowValue *args = moonbow_value_map_get(&map, "args");
  CHECK(args && args->kind == MOONBOW_VALUE_LIST && args->as.list.count == 1);
  CHECK(args && args->as.list.items[0].kind == MOONBOW_VALUE_BYTES &&
        args->as.list.items[0].as.bytes.length == 2);

  uint8_t *encoded = NULL;
  int32_t encoded_length = 0;
  CHECK(moonbow_codec_encode(&map, &encoded, &encoded_length) == 0);
  MoonbowValue decoded;
  memset(&decoded, 0, sizeof(decoded));
  CHECK(moonbow_codec_decode(encoded, encoded_length, &decoded, NULL) == 0);
  MoonbowValue clone;
  memset(&clone, 0, sizeof(clone));
  CHECK(moonbow_codec_clone(&decoded, &clone) == 0);
  moonbow_codec_free(&decoded);
  moonbow_codec_free(&clone);
  moonbow_codec_free_bytes(encoded);
  moonbow_codec_free(&map);

  // 编码拒绝非法 UTF-8。
  MoonbowValue bad;
  memset(&bad, 0, sizeof(bad));
  moonbow_value_set_string(&bad, "\xFF", 1);
  uint8_t *out = NULL;
  int32_t out_len = 0;
  CHECK(moonbow_codec_encode(&bad, &out, &out_len) == MOONBOW_CODEC_BAD_UTF8);
  moonbow_codec_free(&bad);

  // 非最短 LEB128、尾部多余字节、非法 UTF-8 的偏移。
  static const uint8_t bad_len[] = {0x05, 0x80, 0x00};
  MoonbowValue out_value;
  int32_t offset = -1;
  CHECK(moonbow_codec_decode(bad_len, 3, &out_value, &offset) == MOONBOW_CODEC_BAD_LENGTH);
  CHECK(offset == 1);
  static const uint8_t trailing[] = {0x02, 0xFF};
  CHECK(moonbow_codec_decode(trailing, 2, &out_value, &offset) == MOONBOW_CODEC_TRAILING_BYTES);
  CHECK(offset == 1);
  static const uint8_t bad_utf8[] = {0x05, 0x01, 0xFF};
  CHECK(moonbow_codec_decode(bad_utf8, 3, &out_value, &offset) == MOONBOW_CODEC_BAD_UTF8);
  CHECK(offset == 2);
  CHECK(moonbow_codec_validate_utf8((const uint8_t *)"你好", 6) == 0);
  CHECK(moonbow_codec_validate_utf8((const uint8_t *)"\xC0\x80", 2) != 0);
}

int main(int argc, char **argv) {
  if (argc < 2) {
    fprintf(stderr, "usage: codec_test <codec_vectors.txt>\n");
    return 2;
  }
  check_vectors(argv[1]);
  check_nested_and_constructors();
  if (failures) {
    fprintf(stderr, "codec_test: %d failure(s)\n", failures);
    return 1;
  }
  printf("codec_test: ok\n");
  return 0;
}
