// Moonbow 通道的二进制值编解码（C 侧）。与 channel/codec.mbt、Android/iOS/OHOS 宿主
// 使用同一线上格式：一个值恰好是一条消息，多字节整数小端，长度用最短的无符号
// LEB128（至多 5 字节，<= 0x7FFFFFFF），容器最多嵌套 128 层。
//
//   tag 0x00 null | 0x01 false | 0x02 true | 0x03 int(int64) | 0x04 double(IEEE754)
//       0x05 string(len + UTF-8) | 0x06 bytes(len + 原始字节)
//       0x07 list(count + value...) | 0x08 map(count + (len + UTF-8 key, value)...)
//
// 解码是严格的：拒绝未知 tag、截断、非最短 LEB128、非法 UTF-8、重复键、过深嵌套和
// 结尾多余字节。编码与 `Value` 的语义一致。
#ifndef MOONBOW_CHANNEL_CODEC_H
#define MOONBOW_CHANNEL_CODEC_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define MOONBOW_CODEC_MAX_DEPTH 128
#define MOONBOW_CODEC_MAX_LENGTH 0x7FFFFFFF

typedef enum MoonbowCodecError {
  MOONBOW_CODEC_OK = 0,
  MOONBOW_CODEC_TRUNCATED = 1,
  MOONBOW_CODEC_UNKNOWN_TAG = 2,
  MOONBOW_CODEC_BAD_LENGTH = 3,
  MOONBOW_CODEC_BAD_UTF8 = 4,
  MOONBOW_CODEC_DUPLICATE_KEY = 5,
  MOONBOW_CODEC_TOO_DEEP = 6,
  MOONBOW_CODEC_TRAILING_BYTES = 7,
  MOONBOW_CODEC_LONE_SURROGATE = 8,
  MOONBOW_CODEC_TOO_LARGE = 9,
  MOONBOW_CODEC_OUT_OF_MEMORY = 10,
  MOONBOW_CODEC_BAD_ARGUMENT = 11
} MoonbowCodecError;

typedef enum MoonbowValueKind {
  MOONBOW_VALUE_NULL = 0,
  MOONBOW_VALUE_BOOL = 1,
  MOONBOW_VALUE_INT = 2,
  MOONBOW_VALUE_DOUBLE = 3,
  MOONBOW_VALUE_STRING = 4,
  MOONBOW_VALUE_BYTES = 5,
  MOONBOW_VALUE_LIST = 6,
  MOONBOW_VALUE_MAP = 7
} MoonbowValueKind;

typedef struct MoonbowValue MoonbowValue;

typedef struct MoonbowMapEntry {
  char *key;          // 以 NUL 结尾，长度见 key_length（可含 NUL）
  int32_t key_length;
  MoonbowValue *value;
} MoonbowMapEntry;

struct MoonbowValue {
  MoonbowValueKind kind;
  union {
    int32_t boolean;            // 0 或 1
    int64_t integer;
    double number;
    struct {
      char *data;               // 以 NUL 结尾
      int32_t length;
    } string;
    struct {
      uint8_t *data;
      int32_t length;
    } bytes;
    struct {
      MoonbowValue *items;
      int32_t count;
    } list;
    struct {
      MoonbowMapEntry *entries;
      int32_t count;
    } map;
  } as;
};

// ── 值与编解码 ──
// 解码成功时 `out` 由调用者用 moonbow_codec_free 释放；失败时 `out` 仍为空值。
// `error_offset` 可为 NULL：截断/非法 UTF-8/未知 tag/坏长度/尾部多余字节时写入偏移。
int32_t moonbow_codec_decode(
  const uint8_t *data, int32_t length, MoonbowValue *out, int32_t *error_offset);

// 编码成功时 `*out_data` 由 libc malloc 分配，调用者用 moonbow_codec_free_bytes 释放。
int32_t moonbow_codec_encode(
  const MoonbowValue *value, uint8_t **out_data, int32_t *out_length);

// 释放值里的全部内存并把 kind 复位为 null。对已释放或零初始化的值重复调用安全。
void moonbow_codec_free(MoonbowValue *value);
void moonbow_codec_free_bytes(void *data);

// 深拷贝。目标需已初始化（通常由调用者清零）。
int32_t moonbow_codec_clone(const MoonbowValue *source, MoonbowValue *out);

// ── 构造与访问 ──
void moonbow_value_set_null(MoonbowValue *value);
int32_t moonbow_value_set_bool(MoonbowValue *value, int32_t boolean);
int32_t moonbow_value_set_int(MoonbowValue *value, int64_t integer);
int32_t moonbow_value_set_double(MoonbowValue *value, double number);
// 复制字符串/字节；C 字符串数据里可以有 NUL，长度以 length 为准。
int32_t moonbow_value_set_string(MoonbowValue *value, const char *data, int32_t length);
int32_t moonbow_value_set_bytes(MoonbowValue *value, const uint8_t *data, int32_t length);
// 清空成空 list/map，之后可用 push/set 追加。
int32_t moonbow_value_set_list(MoonbowValue *value);
int32_t moonbow_value_set_map(MoonbowValue *value);
// 追加一个深拷贝的元素；返回 0 成功，负数为错误。
int32_t moonbow_value_list_push(MoonbowValue *list, const MoonbowValue *item);
// 追加或覆盖键；value 会被深拷贝。键已存在时替换旧值并保留原位置。
int32_t moonbow_value_map_set(
  MoonbowValue *map, const char *key, int32_t key_length, const MoonbowValue *item);
// 按 C 字符串键查找（不依赖 key 是否含 NUL）；找不到返回 NULL。
const MoonbowValue *moonbow_value_map_get(const MoonbowValue *map, const char *key);
const MoonbowValue *moonbow_value_map_get_n(
  const MoonbowValue *map, const char *key, int32_t key_length);

// ── 小工具：错误名与 UTF-8 检查 ──
const char *moonbow_codec_error_name(int32_t code);
// 返回 0 表示合法 UTF-8（不允许过长编码、代理码点和超出 U+10FFFF）。
int32_t moonbow_codec_validate_utf8(const uint8_t *data, int32_t length);

#ifdef __cplusplus
}
#endif

#endif  // MOONBOW_CHANNEL_CODEC_H
