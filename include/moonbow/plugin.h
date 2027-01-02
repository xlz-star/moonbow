// Moonbow Windows 原生插件 ABI（版本 1）。插件的 C 源由 `mb build` 用 MSVC 编译并链接进
// 应用，入口函数名写在 moonbow-plugin.json 的 windows.plugin 里。
//
// 线程与生命周期约定：
// - 插件入口在创建第一个窗口之前、UI 主线程上调用一次，只能在这里注册处理器和保存 api/host 指针。
//   传给入口的 api 指针（含 plugin_id）由生成代码保存在静态存储里，宿主生命周期内一直有效。
// - 处理器在框架的工作线程池（默认 4 个线程）执行，任意时刻可能有多个处理器并行。
//   插件不得在工作线程调用 MoonBit。
// - 回复、事件、结束可以从任意线程提交。框架把结果排入队列，只在 UI 主线程下一轮事件
//   循环里交给 MoonBit；不重入调用方，不阻塞输入与动画。
// - 每个请求只能有一个终态：binary/method 用 reply_ok 或 reply_error；stream 用若干
//   reply_event 后以 reply_end 或 reply_error 结束（reply_ok 在 stream 上等同 reply_event）。
// - 取消后（moonbow_plugin_is_cancelled 返回非 0）提交的回复会被丢弃；请求句柄在终态或取消
//   之后失效，宿主销毁后不得再调用任何 API。
// - 插件入口返回 0 表示成功，非 0 表示失败；框架记录日志并继续加载其他插件。
#ifndef MOONBOW_PLUGIN_H
#define MOONBOW_PLUGIN_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define MOONBOW_PLUGIN_ABI_VERSION 1

// 请求种类，与 @channel 的 kind 一致。
#define MOONBOW_PLUGIN_KIND_BINARY 0
#define MOONBOW_PLUGIN_KIND_METHOD 1
#define MOONBOW_PLUGIN_KIND_STREAM 2

// 日志级别（api.log）。
#define MOONBOW_PLUGIN_LOG_DEBUG 0
#define MOONBOW_PLUGIN_LOG_INFO 1
#define MOONBOW_PLUGIN_LOG_WARN 2
#define MOONBOW_PLUGIN_LOG_ERROR 3

// 常见返回值。
#define MOONBOW_PLUGIN_OK 0
#define MOONBOW_PLUGIN_ERR_ARGUMENT (-1)
#define MOONBOW_PLUGIN_ERR_DUPLICATE (-2)
#define MOONBOW_PLUGIN_ERR_UNAVAILABLE (-3)
#define MOONBOW_PLUGIN_ERR_OUT_OF_MEMORY (-4)

typedef struct MoonbowPluginRequest MoonbowPluginRequest;

// 请求到达。`action` 是 MethodChannel 的方法名（binary/stream 为空串），`data` 是参数
// 负载（UTF-8 字符串按 channel_codec 编码），只在本次回调期间有效，需要异步使用请复制。
// 返回值目前忽略；回复用 moonbow_plugin_reply_*。
typedef void (*MoonbowRequestHandler)(
  MoonbowPluginRequest *req, const char *action, const uint8_t *data, int32_t len,
  void *user_data);

// host 主动发给 MoonBit 消息处理器（MessageChannel::set_handler / send）的回复回调。
// 在 UI 主线程调用，不要阻塞或直接调用 MoonBit；data 只在回调期间有效。
typedef void (*MoonbowMessageReply)(
  void *user_data, int32_t ok, const uint8_t *data, int32_t len, const char *code,
  const char *message);

typedef struct MoonbowPluginApi {
  uint32_t abi_version;  // MOONBOW_PLUGIN_ABI_VERSION
  const char *plugin_id; // 当前插件的完整包名
  void *host;            // 传给 register_handler / log / moonbow_plugin_send_message
  // 注册通道处理器：kind 为 MOONBOW_PLUGIN_KIND_*。成功返回 0；同一 (channel, kind)
  // 重复注册或参数非法返回负数并记日志。
  int32_t (*register_handler)(
    void *host, const char *channel, int32_t kind, MoonbowRequestHandler handler,
    void *user_data);
  // 任意线程可调用；level 见 MOONBOW_PLUGIN_LOG_*。message 为 UTF-8。
  void (*log)(void *host, int32_t level, const char *message);
} MoonbowPluginApi;

// 插件入口签名。moonbow-plugin.json 的 windows.plugin 必须是 C 标识符并对应下面的函数。
typedef int32_t (*MoonbowPluginEntry)(const MoonbowPluginApi *api);

// 请求信息与回复。均可从任意线程调用（req 在终态/取消前有效）。
int32_t moonbow_plugin_request_kind(const MoonbowPluginRequest *req);
// 请求的通道名（UTF-8，宿主生命周期内有效；请求结束后不要保存返回值）。
const char *moonbow_plugin_request_channel(const MoonbowPluginRequest *req);
void moonbow_plugin_reply_ok(
  MoonbowPluginRequest *req, const uint8_t *data, int32_t len);
void moonbow_plugin_reply_error(
  MoonbowPluginRequest *req, const char *code, const char *message);
void moonbow_plugin_reply_event(
  MoonbowPluginRequest *req, const uint8_t *data, int32_t len);
void moonbow_plugin_reply_end(MoonbowPluginRequest *req);
// 返回 1 表示已被取消（或宿主正在退出），0 表示仍有效。
int32_t moonbow_plugin_is_cancelled(MoonbowPluginRequest *req);

// 宿主主动向 MoonBit 的 MessageChannel 处理器发送消息。返回请求编号（>0），失败返回负数。
// 回复（若有）通过 reply 回调在 UI 主线程交给插件；reply 可为 NULL。
int64_t moonbow_plugin_send_message(
  void *host, const char *channel, const uint8_t *data, int32_t len,
  MoonbowMessageReply reply, void *user_data);

#ifdef __cplusplus
}
#endif

#endif  // MOONBOW_PLUGIN_H
