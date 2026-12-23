// 系统字体：Linux 用 fontconfig，Android 用 AFontMatcher，iOS 用 CoreText，鸿蒙用
// Native Drawing，Windows 取字体目录。
//
// 各平台的代码放在同一个文件里，用预处理分支区分，`moon.pkg` 里的 native-stub 在各平台
// 上写法一样。Linux 上要链接 fontconfig（-lfontconfig），编译时要有 fontconfig 的头文件；
// Android 从 API 29 起由 libandroid 提供字体匹配；iOS 要链接 CoreText 和 CoreFoundation
// （由 `build.js` 给出）。鸿蒙链接 libnative_drawing。macOS 的字体都在固定路径下。
//
// iOS 的字体不放在固定路径：模拟器的系统字体在 Xcode 的运行时目录里，真机上苹方还在
// 私有框架目录下，应用沙盒也未必让读。所以不猜路径，由 CoreText 说哪份字体、在哪里；
// 读不了文件时（见 `gpui_text_font_data`）改让 CoreText 把字体的各张表交出来。
//
// 在 macOS 主机上定义 `GPUI_TEXT_CORETEXT` 可以编译同一份 CoreText 代码，用来在本机验证
// iOS 的查询逻辑；定义 `GPUI_TEXT_FORCE_DATA` 则把所有字体当作文件读不了，走表重组的路径。

#include <stdint.h>
#include <string.h>

#if defined(__APPLE__)
#include <TargetConditionals.h>
#if TARGET_OS_IPHONE || defined(GPUI_TEXT_CORETEXT)
#define GPUI_CORETEXT 1
#endif
#endif

#if defined(_WIN32)
#include <windows.h>
#include <wchar.h>
#elif defined(GPUI_CORETEXT)
#include <CoreFoundation/CoreFoundation.h>
#include <CoreText/CoreText.h>
#include <fcntl.h>
#include <limits.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#elif defined(__ANDROID__)
#include <android/font.h>
#include <android/font_matcher.h>
#include <stdio.h>
#elif defined(__OHOS__)
#include <native_drawing/drawing_text_font_descriptor.h>
#elif !defined(__APPLE__)
#include <fontconfig/fontconfig.h>
#include <strings.h>
#endif

#include "moonbit.h"

#if defined(__OHOS__)

static moonbit_bytes_t make_bytes(const void *data, size_t length) {
  moonbit_bytes_t bytes = moonbit_make_bytes((int32_t)length, 0);
  memcpy(bytes, data, length);
  return bytes;
}

#elif !defined(_WIN32) && (!defined(__APPLE__) || defined(GPUI_CORETEXT))

// 查询结果：`路径\n指纹\n字体面`。指纹只有读不了文件时才有（见 CoreText 部分）；字体面
// 是匹配到的族名，Android 上是 `#` 加它在合集里的序号，用来从合集文件里认出匹配到的那个。
static moonbit_bytes_t make_found(const char *path, const char *fingerprint,
                                  const char *face) {
  size_t path_length = strlen(path);
  size_t fingerprint_length = strlen(fingerprint);
  size_t face_length = strlen(face);
  moonbit_bytes_t bytes = moonbit_make_bytes(
      (int32_t)(path_length + fingerprint_length + face_length + 2), 0);
  uint8_t *at = (uint8_t *)bytes;
  memcpy(at, path, path_length);
  at[path_length] = '\n';
  memcpy(at + path_length + 1, fingerprint, fingerprint_length);
  at[path_length + 1 + fingerprint_length] = '\n';
  memcpy(at + path_length + fingerprint_length + 2, face, face_length);
  return bytes;
}

#endif

// 鸿蒙 API 21 的 FontMgr 返回不透明的 Typeface，不能从中取得字体文件或表数据。
// 用空条件取所有系统字体描述符，把族名、路径成对交给 MoonBit，匹配时才映射文件
// 并用排版器自己的 cmap 检查字形。释放描述符前复制字符串。
MOONBIT_FFI_EXPORT void **gpui_text_ohos_fonts(void) {
#if defined(__OHOS__)
  OH_Drawing_FontDescriptor *query = OH_Drawing_CreateFontDescriptor();
  if (query == NULL) {
    return moonbit_empty_ref_array;
  }
  size_t count = 0;
  OH_Drawing_FontDescriptor *fonts = OH_Drawing_MatchFontDescriptors(query, &count);
  OH_Drawing_DestroyFontDescriptor(query);
  if (fonts == NULL) {
    return moonbit_empty_ref_array;
  }
  void **result = moonbit_make_ref_array_raw((int32_t)(2 * count));
  for (size_t i = 0; i < count; i++) {
    const char *family = fonts[i].fontFamily;
    const char *path = fonts[i].path;
    result[2 * i] = family ? make_bytes(family, strlen(family)) : moonbit_empty_int8_array;
    result[2 * i + 1] = path ? make_bytes(path, strlen(path)) : moonbit_empty_int8_array;
  }
  OH_Drawing_DestroyFontDescriptors(fonts, count);
  return result;
#else
  return moonbit_empty_ref_array;
#endif
}

#if defined(__ANDROID__)

// AFontMatcher 必须用一段非空的 UTF-16 文本查询。只问族名时用拉丁字母探测；
// emoji 走系统的无衬线族回退，带上 U+FE0F，优先选彩色字形。
MOONBIT_FFI_EXPORT moonbit_bytes_t gpui_text_find_font(moonbit_bytes_t family,
                                                       moonbit_bytes_t lang,
                                                       int32_t weight,
                                                       int32_t italic,
                                                       int32_t code) {
  const char *name = (const char *)family;
  int emoji = strcmp(name, "emoji") == 0;
  if (name[0] == 0 || emoji) {
    name = "sans-serif";
  }
  if (code == 0) {
    code = emoji ? 0x1F600 : 'A';
  }
  uint16_t text[3];
  uint32_t length = 0;
  if (code >= 0x10000) {
    uint32_t offset = (uint32_t)code - 0x10000;
    text[length++] = (uint16_t)(0xD800 + (offset >> 10));
    text[length++] = (uint16_t)(0xDC00 + (offset & 0x3FF));
  } else {
    text[length++] = (uint16_t)code;
  }
  if (emoji) {
    text[length++] = 0xFE0F;
  } else if (code >= 0x2000 && code <= 0x2BFF) {
    // 默认按文字呈现的符号：要文字字体
    text[length++] = 0xFE0E;
  }
  AFontMatcher *matcher = AFontMatcher_create();
  AFontMatcher_setStyle(matcher, (uint16_t)weight, italic != 0);
  if (lang[0] != 0) {
    AFontMatcher_setLocales(matcher, (const char *)lang);
  }
  AFont *font = AFontMatcher_match(matcher, name, text, length, NULL);
  AFontMatcher_destroy(matcher);
  // 路径只在关闭 AFont 前有效。NDK 保证文件可读，TTC 交给 moon_cosmic 加载
  // 全部字体面，可变字体的字重也由它在塑形时选择。
  char face[24];
  snprintf(face, sizeof face, "#%zu", AFont_getCollectionIndex(font));
  moonbit_bytes_t found = make_found(AFont_getFontFilePath(font), "", face);
  AFont_close(font);
  return found;
}

#elif !defined(_WIN32) && !defined(__APPLE__) && !defined(__OHOS__)

// moon_cosmic 只认 TrueType / OpenType 及其合集，位图字体和 Type 1 不要。
static int is_loadable_font(const char *path) {
  size_t length = strlen(path);
  if (length < 4) {
    return 0;
  }
  const char *extension = path + length - 4;
  return strcasecmp(extension, ".ttf") == 0 || strcasecmp(extension, ".otf") == 0 ||
         strcasecmp(extension, ".ttc") == 0 || strcasecmp(extension, ".otc") == 0;
}

// 字体文件路径；不是能加载的文件时返回 NULL。
static const char *font_path(FcPattern *font) {
  FcChar8 *file = NULL;
  if (FcPatternGetString(font, FC_FILE, 0, &file) != FcResultMatch) {
    return NULL;
  }
  return is_loadable_font((const char *)file) ? (const char *)file : NULL;
}

static moonbit_bytes_t found_font(FcPattern *font, const char *path) {
  FcChar8 *family = NULL;
  if (FcPatternGetString(font, FC_FAMILY, 0, &family) != FcResultMatch) {
    family = (FcChar8 *)"";
  }
  return make_found(path, "", (const char *)family);
}

static int is_color_font(FcPattern *font) {
#ifdef FC_COLOR
  FcBool color = FcFalse;
  return FcPatternGetBool(font, FC_COLOR, 0, &color) == FcResultMatch && color;
#else
  (void)font;
  return 0;
#endif
}

// 向 fontconfig 要一份字体（结果格式见 `make_found`），找不到返回空的 Bytes。
// `family` 是族名或 `sans-serif`、`monospace`、`emoji` 这样的通用族，可以为空；
// `lang` 是 `zh-cn` 这样的语言标签，可以为空；`weight` 取 CSS 字重，600 起算粗体；
// `code` 不为 0 时，只要有这个码点字形的字体，按 fontconfig 的偏好顺序取第一个，
// 为 0 时取最匹配的字体。不是要 emoji 字体时，彩色字体只在没有别的字体有这个字形时用。
MOONBIT_FFI_EXPORT moonbit_bytes_t gpui_text_find_font(moonbit_bytes_t family,
                                                       moonbit_bytes_t lang,
                                                       int32_t weight,
                                                       int32_t italic,
                                                       int32_t code) {
  moonbit_bytes_t found = moonbit_empty_int8_array;
  if (!FcInit()) {
    return found;
  }
  FcPattern *pattern = FcPatternCreate();
  if (pattern == NULL) {
    return found;
  }
  if (family[0] != 0) {
    FcPatternAddString(pattern, FC_FAMILY, (const FcChar8 *)family);
#ifdef FC_COLOR
    if (strcmp((const char *)family, "emoji") == 0) {
      FcPatternAddBool(pattern, FC_COLOR, FcTrue);
    }
#endif
  }
  if (lang[0] != 0) {
    FcPatternAddString(pattern, FC_LANG, (const FcChar8 *)lang);
  }
  FcPatternAddBool(pattern, FC_SCALABLE, FcTrue);
  FcPatternAddInteger(pattern, FC_WEIGHT,
                      weight >= 600 ? FC_WEIGHT_BOLD : FC_WEIGHT_REGULAR);
  FcPatternAddInteger(pattern, FC_SLANT, italic ? FC_SLANT_ITALIC : FC_SLANT_ROMAN);
  FcConfigSubstitute(NULL, pattern, FcMatchPattern);
  FcDefaultSubstitute(pattern);
  FcResult result;
  if (code == 0) {
    FcPattern *match = FcFontMatch(NULL, pattern, &result);
    if (match != NULL) {
      const char *path = font_path(match);
      if (path != NULL) {
        found = found_font(match, path);
      }
      FcPatternDestroy(match);
    }
  } else {
    // 排序时不裁掉“覆盖范围已经被前面字体包含”的字体：裁掉的话，排在彩色字体后面的
    // 文字字体可能整个不在结果里。
    FcFontSet *fonts = FcFontSort(NULL, pattern, FcFalse, NULL, &result);
    if (fonts != NULL) {
      int color_allowed = strcmp((const char *)family, "emoji") == 0;
      int matched = 0;
      for (int pass = color_allowed; pass < 2 && !matched; pass++) {
        for (int i = 0; i < fonts->nfont; i++) {
          FcCharSet *charset = NULL;
          if (FcPatternGetCharSet(fonts->fonts[i], FC_CHARSET, 0, &charset) !=
                  FcResultMatch ||
              !FcCharSetHasChar(charset, (FcChar32)code) ||
              (pass == 0 && is_color_font(fonts->fonts[i]))) {
            continue;
          }
          const char *path = font_path(fonts->fonts[i]);
          if (path != NULL) {
            found = found_font(fonts->fonts[i], path);
            matched = 1;
            break;
          }
        }
      }
      FcFontSetDestroy(fonts);
    }
  }
  FcPatternDestroy(pattern);
  return found;
}

#elif defined(GPUI_CORETEXT)

// 查询时用的字号。系统字体按字号分 Text、Display 两种光学尺寸（苹方也是），取
// 常用的正文字号，选中的是 Text。字号不影响返回的文件。
#define QUERY_FONT_SIZE 17.0

// sfnt 表的四字符标签。
#define SFNT_TAG(a, b, c, d) \
  (((uint32_t)(a) << 24) | ((uint32_t)(b) << 16) | ((uint32_t)(c) << 8) | (uint32_t)(d))

static CFStringRef copy_cfstring(const char *utf8) {
  return CFStringCreateWithCString(NULL, utf8, kCFStringEncodingUTF8);
}

static int has_name(CTFontRef font, CFStringRef name) {
  CFStringRef names[3] = {CTFontCopyFamilyName(font), CTFontCopyFullName(font),
                          CTFontCopyPostScriptName(font)};
  int found = 0;
  for (int i = 0; i < 3; i++) {
    if (names[i] == NULL) {
      continue;
    }
    if (CFStringCompare(names[i], name, kCFCompareCaseInsensitive) ==
        kCFCompareEqualTo) {
      found = 1;
    }
    CFRelease(names[i]);
  }
  return found;
}

// 没有任何字体有这个字符时，CoreText 给的是 `.LastResort`：每个码点画一个方框。
static int is_last_resort(CTFontRef font) {
  CFStringRef name = CTFontCopyPostScriptName(font);
  if (name == NULL) {
    return 0;
  }
  int result =
      CFStringCompare(name, CFSTR("LastResort"), 0) == kCFCompareEqualTo;
  CFRelease(name);
  return result;
}

// 通用族对应系统的字体：`sans-serif` 是系统 UI 字体（SF），`monospace` 是系统的等宽
// 字体（Menlo），`emoji` 是 Apple Color Emoji；其他按族名找。CTFontCreateWithName
// 找不到时悄悄给 Helvetica，名字对不上的当作没找到。
static CTFontRef create_base_font(const char *family) {
  if (family[0] == 0 || strcmp(family, "sans-serif") == 0) {
    return CTFontCreateUIFontForLanguage(kCTFontUIFontSystem, QUERY_FONT_SIZE,
                                         NULL);
  }
  if (strcmp(family, "monospace") == 0) {
    return CTFontCreateUIFontForLanguage(kCTFontUIFontUserFixedPitch,
                                         QUERY_FONT_SIZE, NULL);
  }
  CFStringRef name =
      copy_cfstring(strcmp(family, "emoji") == 0 ? "AppleColorEmoji" : family);
  if (name == NULL) {
    return NULL;
  }
  CTFontRef font = CTFontCreateWithName(name, QUERY_FONT_SIZE, NULL);
  if (font != NULL && !has_name(font, name)) {
    CFRelease(font);
    font = NULL;
  }
  CFRelease(name);
  return font;
}

// 按字重、斜体取同一族的样式。系统 UI 字体是可变字体，粗体和常规体是同一个文件；
// 没有这个样式（比如 emoji 没有斜体）时保持原字体，调用方会发现文件已经加载过。
static CTFontRef apply_traits(CTFontRef font, int32_t weight, int32_t italic) {
  CTFontSymbolicTraits traits = 0;
  if (weight >= 600) {
    traits |= kCTFontTraitBold;
  }
  if (italic) {
    traits |= kCTFontTraitItalic;
  }
  if (traits == 0) {
    return font;
  }
  CTFontRef styled = CTFontCreateCopyWithSymbolicTraits(font, 0.0, NULL, traits, traits);
  if (styled == NULL) {
    return font;
  }
  CFRelease(font);
  return styled;
}

static int covers_code(CTFontRef font, int32_t code) {
  if (is_last_resort(font)) {
    return 0;
  }
  CFCharacterSetRef set = CTFontCopyCharacterSet(font);
  if (set == NULL) {
    return 0;
  }
  int result = CFCharacterSetIsLongCharacterMember(set, (UTF32Char)code);
  CFRelease(set);
  return result;
}

// CoreText 的字体回退：`font` 没有 `code` 的字形时，系统会按语言和文字挑一份有的。
static CTFontRef create_font_for_code(CTFontRef font, const char *lang, int32_t code) {
  if (code < 0 || code > 0x10FFFF) {
    return NULL;
  }
  UniChar units[2];
  CFIndex length = 1;
  if (code >= 0x10000) {
    uint32_t offset = (uint32_t)code - 0x10000;
    units[0] = (UniChar)(0xD800 + (offset >> 10));
    units[1] = (UniChar)(0xDC00 + (offset & 0x3FF));
    length = 2;
  } else {
    units[0] = (UniChar)code;
  }
  CFStringRef text = CFStringCreateWithCharacters(NULL, units, length);
  CFStringRef language = lang[0] != 0 ? copy_cfstring(lang) : NULL;
  CTFontRef found = NULL;
  if (text != NULL) {
    found = CTFontCreateForStringWithLanguage(font, text, CFRangeMake(0, length), language);
  }
  if (language != NULL) {
    CFRelease(language);
  }
  if (text != NULL) {
    CFRelease(text);
  }
  if (found != NULL && !covers_code(found, code)) {
    CFRelease(found);
    found = NULL;
  }
  return found;
}

// 默认按文字呈现的符号，系统回退给了彩色字体时，再从这些文字字体里找。
static CTFontRef create_text_symbol_font(int32_t code) {
  static const char *const names[] = {"AppleSymbols", "ZapfDingbatsITC",
                                      "Menlo-Regular", "HiraginoSans-W3"};
  for (size_t i = 0; i < sizeof names / sizeof names[0]; i++) {
    CTFontRef font = create_base_font(names[i]);
    if (font != NULL && covers_code(font, code)) {
      return font;
    }
    if (font != NULL) {
      CFRelease(font);
    }
  }
  return NULL;
}

// 返回找到的 CTFont（调用方释放），找不到返回 NULL。
static CTFontRef query_font(moonbit_bytes_t family, moonbit_bytes_t lang,
                            int32_t weight, int32_t italic, int32_t code) {
  CTFontRef font = create_base_font((const char *)family);
  if (font == NULL) {
    return NULL;
  }
  if (strcmp((const char *)family, "emoji") != 0) {
    font = apply_traits(font, weight, italic);
  }
  if (code != 0) {
    CTFontRef covering = create_font_for_code(font, (const char *)lang, code);
    CFRelease(font);
    if (covering != NULL && strcmp((const char *)family, "emoji") != 0 &&
        (CTFontGetSymbolicTraits(covering) & kCTFontTraitColorGlyphs)) {
      CTFontRef text_font = create_text_symbol_font(code);
      if (text_font != NULL) {
        CFRelease(covering);
        covering = text_font;
      }
    }
    return covering;
  }
  return font;
}

static int is_readable(const char *path) {
#if defined(GPUI_TEXT_FORCE_DATA)
  (void)path;
  return 0;
#else
  int fd = open(path, O_RDONLY | O_CLOEXEC);
  if (fd < 0) {
    return 0;
  }
  close(fd);
  return 1;
#endif
}

// FNV-1a，把一张表的内容（缺表时是缺表这件事）混进指纹。
static void mix_bytes(uint64_t *hash, const uint8_t *bytes, size_t length) {
  for (size_t i = 0; i < length; i++) {
    *hash = (*hash ^ bytes[i]) * 1099511628211ULL;
  }
}

static void mix_table(uint64_t *hash, CTFontRef font, CTFontTableTag tag) {
  uint8_t tag_bytes[4] = {(uint8_t)(tag >> 24), (uint8_t)(tag >> 16),
                          (uint8_t)(tag >> 8), (uint8_t)tag};
  mix_bytes(hash, tag_bytes, sizeof tag_bytes);
  CFDataRef table = CTFontCopyTable(font, tag, kCTFontTableOptionNoOptions);
  if (table == NULL) {
    return;
  }
  mix_bytes(hash, CFDataGetBytePtr(table), (size_t)CFDataGetLength(table));
  CFRelease(table);
}

// 字体的指纹：同一份字体文件里的各个字体、各个字重的实例，只要是同一个字体就一样；
// 不同的字体不一样。取头部几张小表（`head` 有边界框和修改时间，`maxp` 有字形数，
// `hhea`、`OS/2` 有度量和字重）。系统 UI 字体是可变字体，常规体和粗体在 CoreText
// 里是两个名字，却是同一份字体数据，用名字区分就会把它加载两次。
static uint64_t font_fingerprint(CTFontRef font) {
  uint64_t hash = 14695981039346656037ULL;
  mix_table(&hash, font, SFNT_TAG('h', 'e', 'a', 'd'));
  mix_table(&hash, font, SFNT_TAG('m', 'a', 'x', 'p'));
  mix_table(&hash, font, SFNT_TAG('h', 'h', 'e', 'a'));
  mix_table(&hash, font, SFNT_TAG('O', 'S', '/', '2'));
  return hash;
}

// 苹方的 `hvgl` 轮廓和彩色表情的 `emjc` 位图都要交给 CoreText 绘制。
// CoreText 不让按名字取以 `.` 开头的系统字体面，所以查询到这样的字体时登记下来，
// 光栅化时按指纹（见 `font_fingerprint`）从字体数据里认出同一个字体面。表里 `font`
// 为 NULL 的项记的是认不出的字体面。
#define MAX_REGISTERED 128

typedef struct {
  uint64_t fingerprint;
  CTFontRef font;
} RegisteredFont;

static RegisteredFont registered_fonts[MAX_REGISTERED];
static int registered_count = 0;

static int has_hvgl(CTFontRef font) {
  CFArrayRef tags = CTFontCopyAvailableTables(font, kCTFontTableOptionNoOptions);
  if (tags == NULL) {
    return 0;
  }
  int found = 0;
  for (CFIndex i = 0; i < CFArrayGetCount(tags); i++) {
    if ((CTFontTableTag)(uintptr_t)CFArrayGetValueAtIndex(tags, i) ==
        SFNT_TAG('h', 'v', 'g', 'l')) {
      found = 1;
    }
  }
  CFRelease(tags);
  return found;
}

static void register_raster_font(CTFontRef font) {
  if (registered_count >= MAX_REGISTERED ||
      (!(CTFontGetSymbolicTraits(font) & kCTFontTraitColorGlyphs) && !has_hvgl(font))) {
    return;
  }
  uint64_t fingerprint = font_fingerprint(font);
  for (int i = 0; i < registered_count; i++) {
    if (registered_fonts[i].fingerprint == fingerprint) {
      if (registered_fonts[i].font == NULL) {
        registered_fonts[i].font = (CTFontRef)CFRetain(font);
      }
      return;
    }
  }
  registered_fonts[registered_count].fingerprint = fingerprint;
  registered_fonts[registered_count].font = (CTFontRef)CFRetain(font);
  registered_count++;
}

// 向 CoreText 要一份字体的位置（UTF-8，不带结尾的 0），找不到返回空的 Bytes。
// `family` 是 `sans-serif`（系统 UI 字体）、`monospace`、`emoji` 这样的通用族，或者
// 族名；`lang` 是 `zh-Hans` 这样的语言标签，只在 `code` 不为 0 时有用，可以为空；
// `weight` 取 CSS 字重，600 起算粗体；`code` 不为 0 时找一份有这个码点字形的字体。
//
// 结果格式见 `make_found`。文件打不开（应用沙盒不让读，或者字体不是文件）时带字体的
// 指纹，调用方改用 `gpui_text_font_data` 取字体数据，指纹用来识别同一份字体；没有文件
// 路径的字体，路径部分是 `coretext:` 加 PostScript 名。
MOONBIT_FFI_EXPORT moonbit_bytes_t gpui_text_find_font(moonbit_bytes_t family,
                                                       moonbit_bytes_t lang,
                                                       int32_t weight,
                                                       int32_t italic,
                                                       int32_t code) {
  moonbit_bytes_t found = moonbit_empty_int8_array;
  CTFontRef font = query_font(family, lang, weight, italic, code);
  if (font == NULL) {
    return found;
  }
  register_raster_font(font);
  char path[PATH_MAX];
  path[0] = 0;
  CFTypeRef url = CTFontCopyAttribute(font, kCTFontURLAttribute);
  if (url != NULL) {
    if (CFGetTypeID(url) == CFURLGetTypeID()) {
      if (!CFURLGetFileSystemRepresentation((CFURLRef)url, true, (UInt8 *)path,
                                            sizeof path)) {
        path[0] = 0;
      }
    }
    CFRelease(url);
  }
  char family_name[256];
  family_name[0] = 0;
  CFStringRef family_string = CTFontCopyFamilyName(font);
  if (family_string != NULL) {
    if (!CFStringGetCString(family_string, family_name, sizeof family_name,
                            kCFStringEncodingUTF8)) {
      family_name[0] = 0;
    }
    CFRelease(family_string);
  }
  if (path[0] != 0 && is_readable(path)) {
    found = make_found(path, "", family_name);
  } else {
    char name[256];
    name[0] = 0;
    CFStringRef postscript = CTFontCopyPostScriptName(font);
    if (postscript != NULL) {
      if (!CFStringGetCString(postscript, name, sizeof name, kCFStringEncodingUTF8)) {
        name[0] = 0;
      }
      CFRelease(postscript);
    }
    if (path[0] == 0 && name[0] != 0) {
      snprintf(path, sizeof path, "coretext:%s", name);
    }
    if (path[0] != 0) {
      char fingerprint[24];
      snprintf(fingerprint, sizeof fingerprint, "%016llx",
               (unsigned long long)font_fingerprint(font));
      found = make_found(path, fingerprint, family_name);
    }
  }
  CFRelease(font);
  return found;
}

typedef struct {
  CTFontTableTag tag;
  CFDataRef data;
  size_t length;
  size_t offset;
} FontTable;

static int compare_tables(const void *a, const void *b) {
  CTFontTableTag left = ((const FontTable *)a)->tag;
  CTFontTableTag right = ((const FontTable *)b)->tag;
  return left < right ? -1 : (left > right ? 1 : 0);
}

static void put_u16(uint8_t *at, uint32_t value) {
  at[0] = (uint8_t)(value >> 8);
  at[1] = (uint8_t)value;
}

static void put_u32(uint8_t *at, uint32_t value) {
  put_u16(at, value >> 16);
  put_u16(at + 2, value & 0xFFFF);
}

// 把 CoreText 里的一个字体拼成一份独立的 sfnt 字体数据（TrueType / OpenType），
// 参数同 `gpui_text_find_font`。读不了字体文件时用它：TTC 里的字体只拿这一个，
// 常规体、粗体用同一份可变字体数据时由调用方按指纹去重。表的校验和不填，字体解析器
// 不检查。失败返回空的 Bytes。
MOONBIT_FFI_EXPORT moonbit_bytes_t gpui_text_font_data(moonbit_bytes_t family,
                                                       moonbit_bytes_t lang,
                                                       int32_t weight,
                                                       int32_t italic,
                                                       int32_t code) {
  moonbit_bytes_t result = moonbit_empty_int8_array;
  CTFontRef font = query_font(family, lang, weight, italic, code);
  if (font == NULL) {
    return result;
  }
  CFArrayRef tags = CTFontCopyAvailableTables(font, kCTFontTableOptionNoOptions);
  CFIndex count = tags == NULL ? 0 : CFArrayGetCount(tags);
  FontTable *tables = count > 0 && count <= 0xFFFF ? calloc((size_t)count, sizeof(FontTable)) : NULL;
  if (tables != NULL) {
    int outline_cff = 0;
    size_t total = 12 + 16 * (size_t)count;
    int ok = 1;
    for (CFIndex i = 0; i < count; i++) {
      FontTable *table = &tables[i];
      table->tag = (CTFontTableTag)(uintptr_t)CFArrayGetValueAtIndex(tags, i);
      table->data = CTFontCopyTable(font, table->tag, kCTFontTableOptionNoOptions);
      if (table->data == NULL) {
        ok = 0;
        continue;
      }
      table->length = (size_t)CFDataGetLength(table->data);
      if (table->tag == SFNT_TAG('C', 'F', 'F', ' ') || table->tag == SFNT_TAG('C', 'F', 'F', '2')) {
        outline_cff = 1;
      }
    }
    qsort(tables, (size_t)count, sizeof(FontTable), compare_tables);
    for (CFIndex i = 0; i < count && ok; i++) {
      tables[i].offset = total;
      total += (tables[i].length + 3) & ~(size_t)3;
      ok = total < INT32_MAX;
    }
    if (ok) {
      moonbit_bytes_t bytes = moonbit_make_bytes((int32_t)total, 0);
      uint32_t entry_selector = 0;
      while (((uint32_t)2 << entry_selector) <= (uint32_t)count) {
        entry_selector++;
      }
      uint32_t search_range = (1U << entry_selector) * 16;
      put_u32(bytes, outline_cff ? SFNT_TAG('O', 'T', 'T', 'O') : 0x00010000);
      put_u16(bytes + 4, (uint32_t)count);
      put_u16(bytes + 6, search_range);
      put_u16(bytes + 8, entry_selector);
      put_u16(bytes + 10, (uint32_t)count * 16 - search_range);
      for (CFIndex i = 0; i < count; i++) {
        uint8_t *record = bytes + 12 + 16 * (size_t)i;
        put_u32(record, tables[i].tag);
        put_u32(record + 8, (uint32_t)tables[i].offset);
        put_u32(record + 12, (uint32_t)tables[i].length);
        memcpy(bytes + tables[i].offset, CFDataGetBytePtr(tables[i].data), tables[i].length);
      }
      result = bytes;
    }
    for (CFIndex i = 0; i < count; i++) {
      if (tables[i].data != NULL) {
        CFRelease(tables[i].data);
      }
    }
    free(tables);
  }
  if (tags != NULL) {
    CFRelease(tags);
  }
  CFRelease(font);
  return result;
}

static uint32_t get_u32(const uint8_t *at) {
  return ((uint32_t)at[0] << 24) | ((uint32_t)at[1] << 16) | ((uint32_t)at[2] << 8) | at[3];
}

static uint32_t get_u16(const uint8_t *at) {
  return ((uint32_t)at[0] << 8) | at[1];
}

// 字体数据里第 `index` 个字体的表目录：返回目录里表的个数和第一条记录的位置；格式
// 不对返回 0。
static size_t face_directory(const uint8_t *data, size_t length, int32_t index,
                             size_t *records) {
  size_t face = 0;
  if (length >= 16 && memcmp(data, "ttcf", 4) == 0) {
    if (index < 0 || (uint32_t)index >= get_u32(data + 8)) {
      return 0;
    }
    if (12 + 4 * (size_t)index + 4 > length) {
      return 0;
    }
    face = get_u32(data + 12 + 4 * (size_t)index);
  } else if (index != 0) {
    return 0;
  }
  if (face + 12 > length) {
    return 0;
  }
  size_t count = get_u16(data + face + 4);
  if (face + 12 + 16 * count > length) {
    return 0;
  }
  *records = face + 12;
  return count;
}

// 在表目录里找表 `tag`，返回表的内容；没有时 `size` 为 0。
static const uint8_t *face_table(const uint8_t *data, size_t length, size_t records,
                                 size_t count, uint32_t tag, size_t *size) {
  *size = 0;
  for (size_t i = 0; i < count; i++) {
    const uint8_t *record = data + records + 16 * i;
    if (get_u32(record) != tag) {
      continue;
    }
    size_t offset = get_u32(record + 8);
    size_t table_size = get_u32(record + 12);
    if (offset <= length && table_size <= length - offset) {
      *size = table_size;
      return data + offset;
    }
    return NULL;
  }
  return NULL;
}

// 字体数据里第 `index` 个字体的指纹，算法同 `font_fingerprint`；格式不对返回 0。
static uint64_t face_fingerprint(const uint8_t *data, size_t length, int32_t index) {
  size_t records;
  size_t count = face_directory(data, length, index, &records);
  if (count == 0) {
    return 0;
  }
  static const uint32_t tags[4] = {SFNT_TAG('h', 'e', 'a', 'd'), SFNT_TAG('m', 'a', 'x', 'p'),
                                   SFNT_TAG('h', 'h', 'e', 'a'), SFNT_TAG('O', 'S', '/', '2')};
  uint64_t hash = 14695981039346656037ULL;
  for (int t = 0; t < 4; t++) {
    uint8_t tag_bytes[4] = {(uint8_t)(tags[t] >> 24), (uint8_t)(tags[t] >> 16),
                            (uint8_t)(tags[t] >> 8), (uint8_t)tags[t]};
    mix_bytes(&hash, tag_bytes, sizeof tag_bytes);
    size_t size;
    const uint8_t *table = face_table(data, length, records, count, tags[t], &size);
    if (table != NULL) {
      mix_bytes(&hash, table, size);
    }
  }
  return hash;
}

// 字体的 PostScript 名（`name` 表的 6 号记录，只收 ASCII）；没有时返回 0。
static int face_postscript_name(const uint8_t *data, size_t length, int32_t index,
                                char *name, size_t capacity) {
  size_t records;
  size_t count = face_directory(data, length, index, &records);
  size_t size;
  const uint8_t *table = count == 0 ? NULL : face_table(data, length, records, count,
                                                         SFNT_TAG('n', 'a', 'm', 'e'), &size);
  if (table == NULL || size < 6) {
    return 0;
  }
  size_t entries = get_u16(table + 2);
  size_t storage = get_u16(table + 4);
  for (size_t i = 0; i < entries && 6 + 12 * (i + 1) <= size; i++) {
    const uint8_t *record = table + 6 + 12 * i;
    if (get_u16(record + 6) != 6) {
      continue;
    }
    size_t platform = get_u16(record);
    size_t string_length = get_u16(record + 8);
    size_t string_offset = storage + get_u16(record + 10);
    if (string_offset > size || string_length > size - string_offset) {
      continue;
    }
    const uint8_t *string = table + string_offset;
    size_t step = platform == 1 ? 1 : 2;
    size_t out = 0;
    for (size_t k = 0; k + step <= string_length && out + 1 < capacity; k += step) {
      uint8_t byte = step == 2 ? string[k + 1] : string[k];
      if ((step == 2 && string[k] != 0) || byte < 0x20 || byte > 0x7E) {
        out = 0;
        break;
      }
      name[out++] = (char)byte;
    }
    if (out > 0) {
      name[out] = 0;
      return 1;
    }
  }
  return 0;
}

// `font` 的 PostScript 名是 `name`，字形数和字体数据里第 `index` 个字体的一样。
static int same_glyph_space(CTFontRef font, const char *name, const uint8_t *data,
                            size_t length, int32_t index) {
  CFStringRef actual = CTFontCopyPostScriptName(font);
  CFStringRef wanted = copy_cfstring(name);
  int same = actual != NULL && wanted != NULL &&
             CFStringCompare(actual, wanted, kCFCompareCaseInsensitive) == kCFCompareEqualTo;
  if (actual != NULL) {
    CFRelease(actual);
  }
  if (wanted != NULL) {
    CFRelease(wanted);
  }
  if (!same) {
    return 0;
  }
  size_t records;
  size_t count = face_directory(data, length, index, &records);
  size_t size;
  const uint8_t *maxp = count == 0 ? NULL : face_table(data, length, records, count,
                                                        SFNT_TAG('m', 'a', 'x', 'p'), &size);
  return maxp != NULL && size >= 6 && (CFIndex)get_u16(maxp + 4) == CTFontGetGlyphCount(font);
}

// 字体数据里的某个字体面对应的 CoreText 字体：认不出来时是 NULL。按指纹认，不记字体
// 数据的地址（调用方借给我们的 Bytes 释放后地址可能给别的字体）。先看登记过的
// 系统字体里有没有指纹相同的（以 `.` 开头的隐藏字体面只能这样拿到），再按 PostScript
// 名取（苹方的 PingFangSC-Medium 这样的公开字体面）；按名字取的结果，成功和失败都
// 记进同一张表，不重复向 CoreText 要。CTFontCreateWithName 找不到名字时悄悄给别的
// 字体，所以要核对名字和字形数。
static CTFontRef face_font(const uint8_t *data, size_t length, int32_t index) {
  uint64_t fingerprint = face_fingerprint(data, length, index);
  if (fingerprint == 0) {
    return NULL;
  }
  for (int i = 0; i < registered_count; i++) {
    if (registered_fonts[i].fingerprint == fingerprint) {
      return registered_fonts[i].font;
    }
  }
  CTFontRef font = NULL;
  char name[256];
  if (face_postscript_name(data, length, index, name, sizeof name) && name[0] != '.') {
    CFStringRef cf_name = copy_cfstring(name);
    if (cf_name != NULL) {
      font = CTFontCreateWithName(cf_name, QUERY_FONT_SIZE, NULL);
      CFRelease(cf_name);
    }
    // 同名的字体面表内容未必逐字节相同（CoreText 给的可能是同一字体的另一个实例），
    // 字形编号一致就够了：核对 PostScript 名和字形数
    if (font != NULL && !same_glyph_space(font, name, data, length, index)) {
      CFRelease(font);
      font = NULL;
    }
  }
  if (registered_count == MAX_REGISTERED) {
    if (font != NULL) CFRelease(font);
    return NULL;
  }
  registered_fonts[registered_count].fingerprint = fingerprint;
  registered_fonts[registered_count].font = font;
  registered_count++;
  return font;
}

#define MAX_SIZED 32

typedef struct {
  CTFontRef base;
  uint32_t size_bits;
  int32_t weight;
  CTFontRef font;
} SizedFont;

static SizedFont sized_fonts[MAX_SIZED];
static int sized_next = 0;

// 按字号和字重取字体：字号、字重换一次就是一个新字体，缓存最近用过的。
static CTFontRef sized_font(CTFontRef base, float size, int32_t weight) {
  uint32_t size_bits;
  memcpy(&size_bits, &size, sizeof size_bits);
  for (int i = 0; i < MAX_SIZED; i++) {
    if (sized_fonts[i].font != NULL && sized_fonts[i].base == base &&
        sized_fonts[i].size_bits == size_bits && sized_fonts[i].weight == weight) {
      return sized_fonts[i].font;
    }
  }
  CTFontDescriptorRef attributes = NULL;
  if (weight > 0) {
    int32_t axis_tag = (int32_t)SFNT_TAG('w', 'g', 'h', 't');
    CFNumberRef axis = CFNumberCreate(NULL, kCFNumberSInt32Type, &axis_tag);
    double value = (double)weight;
    CFNumberRef number = CFNumberCreate(NULL, kCFNumberDoubleType, &value);
    CFDictionaryRef variation = CFDictionaryCreate(
        NULL, (const void **)&axis, (const void **)&number, 1,
        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    const void *keys[1] = {kCTFontVariationAttribute};
    const void *values[1] = {variation};
    CFDictionaryRef dictionary = CFDictionaryCreate(
        NULL, keys, values, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    attributes = CTFontDescriptorCreateWithAttributes(dictionary);
    CFRelease(dictionary);
    CFRelease(variation);
    CFRelease(number);
    CFRelease(axis);
  }
  CTFontRef font = CTFontCreateCopyWithAttributes(base, (CGFloat)size, NULL, attributes);
  if (attributes != NULL) {
    CFRelease(attributes);
  }
  if (font == NULL) {
    return NULL;
  }
  SizedFont *slot = &sized_fonts[sized_next];
  sized_next = (sized_next + 1) % MAX_SIZED;
  if (slot->font != NULL) {
    CFRelease(slot->font);
  }
  slot->base = base;
  slot->size_bits = size_bits;
  slot->weight = weight;
  slot->font = font;
  return font;
}

// 用 CoreText 把一个字形画成 8 位覆盖率或非预乘 sRGB RGBA 位图。
// 返回 16 字节的头（四个小端
// Int32：位图左边缘相对字形原点的距离、顶边在基线上方的距离、宽、高）加位图，位图
// 一行紧接一行、自上而下。失败或者字形没有笔画（空格）时返回空的 Bytes。
// `size` 是设备像素的字号；`weight` 设可变字体的 `wght` 轴；`x_bin` 是水平子像素
// 位置（四分之一像素的个数）；`italic` 不为 0 时按 14 度倾斜。
// 用到的字体要先经过 `gpui_text_find_font` 查询过，登记在案。
#define MAX_GLYPH_SIDE 1024

MOONBIT_FFI_EXPORT moonbit_bytes_t gpui_text_rasterize_glyph(moonbit_bytes_t data,
                                                             int32_t index,
                                                             int32_t glyph,
                                                             float size,
                                                             int32_t weight,
                                                             int32_t x_bin,
                                                             int32_t italic) {
  moonbit_bytes_t result = moonbit_empty_int8_array;
  if (glyph < 0 || glyph > 0xFFFF || !(size > 0.0f)) {
    return result;
  }
  CTFontRef base = face_font(data, (size_t)Moonbit_array_length(data), index);
  if (base == NULL) {
    return result;
  }
  int color = (CTFontGetSymbolicTraits(base) & kCTFontTraitColorGlyphs) != 0;
  CTFontRef font = sized_font(base, size, color ? 0 : weight);
  if (font == NULL) {
    return result;
  }
  CGGlyph id = (CGGlyph)glyph;
  CGRect bounds = CTFontGetBoundingRectsForGlyphs(font, kCTFontOrientationHorizontal, &id, NULL, 1);
  CGAffineTransform skew = CGAffineTransformMake(1.0, 0.0, italic ? 0.24933 : 0.0, 1.0, 0.0, 0.0);
  if (CGRectIsNull(bounds) || CGRectIsEmpty(bounds)) {
    return result;
  }
  bounds = CGRectApplyAffineTransform(bounds, skew);
  double offset = (double)(x_bin & 3) * 0.25;
  int32_t left = (int32_t)floor(CGRectGetMinX(bounds) + offset) - 1;
  int32_t right = (int32_t)ceil(CGRectGetMaxX(bounds) + offset) + 1;
  int32_t bottom = (int32_t)floor(CGRectGetMinY(bounds)) - 1;
  int32_t top = (int32_t)ceil(CGRectGetMaxY(bounds)) + 1;
  int32_t width = right - left;
  int32_t height = top - bottom;
  if (width <= 0 || height <= 0 || width > MAX_GLYPH_SIDE || height > MAX_GLYPH_SIDE) {
    return result;
  }
  // 位图直接画进要返回的 Bytes（头后面），不另分配再拷贝
  size_t stride = (size_t)width * (color ? 4 : 1);
  moonbit_bytes_t bytes = moonbit_make_bytes(16 + (int32_t)stride * height, 0);
  CGColorSpaceRef space = color ? CGColorSpaceCreateWithName(kCGColorSpaceSRGB) : NULL;
  CGBitmapInfo info = color ? kCGBitmapByteOrder32Big | kCGImageAlphaPremultipliedLast
                            : kCGImageAlphaOnly;
  CGContextRef context = CGBitmapContextCreate(bytes + 16, (size_t)width, (size_t)height,
                                               8, stride, space, info);
  if (space != NULL) CGColorSpaceRelease(space);
  if (context == NULL) {
    moonbit_decref(bytes);
    return result;
  }
  // 不要系统的字体平滑：它会把笔画加粗，和别的字形的粗细对不上
  CGContextSetAllowsFontSmoothing(context, false);
  CGContextSetShouldSmoothFonts(context, false);
  CGContextSetAllowsAntialiasing(context, true);
  CGContextSetShouldAntialias(context, true);
  CGContextSetAllowsFontSubpixelPositioning(context, true);
  CGContextSetShouldSubpixelPositionFonts(context, true);
  CGContextSetAllowsFontSubpixelQuantization(context, false);
  CGContextSetShouldSubpixelQuantizeFonts(context, false);
  if (!color) CGContextSetGrayFillColor(context, 1.0, 1.0);
  CGContextTranslateCTM(context, (CGFloat)(offset - left), (CGFloat)(-bottom));
  CGContextConcatCTM(context, skew);
  CGPoint origin = CGPointMake(0.0, 0.0);
  CTFontDrawGlyphs(font, &id, &origin, 1, context);
  CGContextRelease(context);
  if (color) {
    // CoreGraphics 输出预乘 RGBA，彩色图集和着色器使用直通 alpha。
    uint8_t *end = bytes + 16 + stride * height;
    for (uint8_t *p = bytes + 16; p < end; p += 4) {
      unsigned a = p[3];
      if (a == 0 || a == 255) continue;
      for (int c = 0; c < 3; c++) {
        p[c] = p[c] >= a ? 255 : (uint8_t)((p[c] * 255 + a / 2) / a);
      }
    }
  }
  int32_t header[4] = {left, top, width, height};
  for (int i = 0; i < 4; i++) {
    uint32_t value = (uint32_t)header[i];
    bytes[4 * i] = (uint8_t)value;
    bytes[4 * i + 1] = (uint8_t)(value >> 8);
    bytes[4 * i + 2] = (uint8_t)(value >> 16);
    bytes[4 * i + 3] = (uint8_t)(value >> 24);
  }
  return bytes;
}

#else

// macOS 和 Windows 直接按路径加载系统字体，鸿蒙从描述符中选择。
MOONBIT_FFI_EXPORT moonbit_bytes_t gpui_text_find_font(moonbit_bytes_t family,
                                                       moonbit_bytes_t lang,
                                                       int32_t weight,
                                                       int32_t italic,
                                                       int32_t code) {
  (void)family;
  (void)lang;
  (void)weight;
  (void)italic;
  (void)code;
  return moonbit_empty_int8_array;
}

#endif

#if !defined(GPUI_CORETEXT)

// 只有 iOS 要用 CoreText 光栅化字形；其他平台的字体都是 moon_skrifa 画得了的。
MOONBIT_FFI_EXPORT moonbit_bytes_t gpui_text_rasterize_glyph(moonbit_bytes_t data,
                                                             int32_t index,
                                                             int32_t glyph,
                                                             float size,
                                                             int32_t weight,
                                                             int32_t x_bin,
                                                             int32_t italic) {
  (void)data;
  (void)index;
  (void)glyph;
  (void)size;
  (void)weight;
  (void)x_bin;
  (void)italic;
  return moonbit_empty_int8_array;
}

// 只有 iOS 要从 CoreText 取字体数据；其他平台的字体都是读得了的文件。
MOONBIT_FFI_EXPORT moonbit_bytes_t gpui_text_font_data(moonbit_bytes_t family,
                                                       moonbit_bytes_t lang,
                                                       int32_t weight,
                                                       int32_t italic,
                                                       int32_t code) {
  (void)family;
  (void)lang;
  (void)weight;
  (void)italic;
  (void)code;
  return moonbit_empty_int8_array;
}

#endif

// Windows 的字体目录（UTF-8，不带结尾的 0）：`user` 为 0 是系统目录
// （`%WINDIR%\Fonts`），为 1 是当前用户安装字体的目录
// （`%LOCALAPPDATA%\Microsoft\Windows\Fonts`）。取不到或者不是 Windows 时返回空的 Bytes。
MOONBIT_FFI_EXPORT moonbit_bytes_t gpui_text_windows_font_dir(int32_t user) {
#if defined(_WIN32)
  wchar_t dir[MAX_PATH + 64];
  size_t used;
  const wchar_t *suffix;
  if (user) {
    DWORD length = GetEnvironmentVariableW(L"LOCALAPPDATA", dir, MAX_PATH);
    if (length == 0 || length >= MAX_PATH) {
      return moonbit_empty_int8_array;
    }
    used = length;
    suffix = L"\\Microsoft\\Windows\\Fonts";
  } else {
    UINT length = GetWindowsDirectoryW(dir, MAX_PATH);
    if (length == 0 || length >= MAX_PATH) {
      return moonbit_empty_int8_array;
    }
    used = length;
    suffix = L"\\Fonts";
  }
  wmemcpy(dir + used, suffix, wcslen(suffix) + 1);
  int wide_length = (int)wcslen(dir);
  int length = WideCharToMultiByte(CP_UTF8, 0, dir, wide_length, NULL, 0, NULL, NULL);
  if (length <= 0) {
    return moonbit_empty_int8_array;
  }
  moonbit_bytes_t bytes = moonbit_make_bytes(length, 0);
  WideCharToMultiByte(CP_UTF8, 0, dir, wide_length, (char *)bytes, length, NULL, NULL);
  return bytes;
#else
  (void)user;
  return moonbit_empty_int8_array;
#endif
}
