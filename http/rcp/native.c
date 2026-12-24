// 鸿蒙：HMS 的 Remote Communication Kit（rcp）C 接口。每个客户端一个 Rcp_Session
// （连接池），每个请求用 HMS_Rcp_Fetch 异步发送，正文分段经由二进制数据回调
// 收取，超过上限时让回调返回 0 中止传输；取消时 HMS_Rcp_CancelRequest。
// 其他平台只留空实现供链接。

#include "../transport.h"

#if defined(__OHOS__)

#include <RemoteCommunicationKit/rcp.h>
#include <deviceinfo.h>
#include <stdio.h>

// rcp 的错误码是这个基数加上 libcurl 的错误码
#define RCP_ERROR_BASE 1007900000u
#define RCP_ERROR_CANCELED 1007900992u

static void rcp_session_destroy(http_session *session) {
  Rcp_Session *handle = (Rcp_Session *)session->handle;
  if (handle != NULL) HMS_Rcp_CloseSession(&handle);
}

// 会话只保存配置的指针，每次发请求时再读，所以配置要和进程同寿命。
// 不设置 Cookie 和请求头，会话之间、请求之间不共享任何状态。
static const Rcp_SessionConfiguration rcp_session_config = {
    .type = RCP_SESSION_TYPE_HTTP,
    .connectionConfiguration = {.maxConnectionsPerHost = 6,
                                .maxTotalConnections = 64,
                                .maxCacheConnections = 16},
};

MOONBIT_FFI_EXPORT void *moonbow_rcp_session_new(void) {
  uint32_t error = 0;
  Rcp_Session *session = HMS_Rcp_CreateSession(&rcp_session_config, &error);
  return http_session_object(error == 0 ? session : NULL, rcp_session_destroy);
}

MOONBIT_FFI_EXPORT void moonbow_rcp_session_close(void *session) { http_session_close(session); }

typedef struct {
  http_session *session;
  Rcp_Request *request;
  Rcp_Headers *headers;
  Rcp_RequestContent content;
  Rcp_Configuration configuration;
  Rcp_ResponseCallbackObject callback;
  // 已经发出、还没有结束；由锁保护，取消时据此判断
  int32_t running;
} rcp_state;

static void rcp_free(http_req *req) {
  rcp_state *state = (rcp_state *)req->platform;
  if (state->request != NULL) {
    // 请求头、正文和配置归这里管理，先摘下来，免得销毁请求时重复释放
    state->request->headers = NULL;
    state->request->content = NULL;
    state->request->configuration = NULL;
    HMS_Rcp_DestroyRequest(state->request);
  }
  if (state->headers != NULL) HMS_Rcp_DestroyHeaders(state->headers);
  http_session_release(state->session);
  free(state);
}

static int32_t rcp_error(uint32_t code) {
  if (code == RCP_ERROR_CANCELED) return HTTP_CANCELED;
  if (code == 401) return HTTP_INVALID;
  if (code < RCP_ERROR_BASE) return HTTP_UNAVAILABLE;
  switch (code - RCP_ERROR_BASE) {
  case 1:
  case 3:
    return HTTP_INVALID;
  case 28:
    return HTTP_TIMEOUT;
  case 35:
  case 51:
  case 53:
  case 54:
  case 58:
  case 59:
  case 60:
  case 64:
  case 66:
  case 77:
  case 80:
  case 82:
  case 83:
  case 90:
  case 91:
  case 98:
    return HTTP_TLS;
  default:
    return HTTP_UNAVAILABLE;
  }
}

// 正文分段到达。返回值小于段长时 rcp 中止传输。
static size_t rcp_on_body(void *user, Rcp_Buffer *buffer) {
  http_req *req = (http_req *)user;
  if (buffer == NULL || buffer->length == 0) return 0;
  return http_push_body(req, buffer->buffer, buffer->length) ? buffer->length : 0;
}

static void rcp_on_response(void *user, Rcp_Response *response, uint32_t error) {
  http_req *req = (http_req *)user;
  rcp_state *state = (rcp_state *)req->platform;
  http_lock();
  state->running = 0;
  http_unlock();
  int32_t code = HTTP_OK;
  if (error != 0 || response == NULL) {
    code = rcp_error(error);
  } else {
    req->status = (uint32_t)response->statusCode;
    Rcp_HeaderEntry *entries = HMS_Rcp_GetHeaderEntries(response->headers);
    for (Rcp_HeaderEntry *entry = entries; entry != NULL; entry = entry->next) {
      for (Rcp_HeaderValue *value = entry->value; value != NULL; value = value->next) {
        const char *text = value->value != NULL ? value->value : "";
        http_add_header(req, entry->key, strlen(entry->key), text, strlen(text));
      }
    }
    if (entries != NULL) HMS_Rcp_DestroyHeaderEntries(entries);
    http_push_head(req);
    // 没有经由回调收到的正文（例如回调没有生效）在响应里
    if (req->received == 0 && response->body.length > 0 && !http_method_is(req, "HEAD")) {
      http_push_body(req, response->body.buffer, response->body.length);
    }
  }
  if (response != NULL && response->destroyResponse != NULL) response->destroyResponse(response);
  http_complete(req, code);
}

MOONBIT_FFI_EXPORT void *moonbow_rcp_start(void *session_object, moonbit_bytes_t url,
                                           moonbit_bytes_t verb, moonbit_bytes_t headers,
                                           moonbit_bytes_t body, int32_t timeout_ms,
                                           int32_t max_bytes, int32_t follow) {
  http_req *req;
  void *object = http_req_object(url, verb, headers, body, timeout_ms, max_bytes, follow, &req);
  http_session *session = http_session_of(session_object);
  if (session == NULL) {
    req->canceled = 1;
    return object;
  }
  if (session->handle == NULL) return object;
  rcp_state *state = (rcp_state *)http_alloc(sizeof(rcp_state));
  state->session = session;
  http_session_retain(session);
  req->platform = state;
  req->platform_free = rcp_free;
  state->request = HMS_Rcp_CreateRequest(req->url);
  if (state->request == NULL) return object;
  state->request->method = req->verb;
  state->headers = HMS_Rcp_CreateHeaders();
  size_t at = 0;
  const char *name, *value;
  while (http_next_header(req, &at, &name, &value)) {
    HMS_Rcp_SetHeaderValue(state->headers, name, value);
  }
  state->request->headers = state->headers;
  if (http_sends_body(req)) {
    // 正文不复制，请求结束前一直由 req 持有
    state->content.type = RCP_CONTENT_TYPE_STRING;
    state->content.data.contentStr.buffer = (const char *)req->body;
    state->content.data.contentStr.length = (uint32_t)req->body_len;
    state->request->content = &state->content;
  }
  state->configuration.transferConfiguration.autoRedirect = follow != 0;
  state->configuration.transferConfiguration.timeout.connectMs = (uint32_t)timeout_ms;
  state->configuration.transferConfiguration.timeout.transferMs = (uint32_t)timeout_ms;
  state->configuration.proxyConfiguration.proxyType = RCP_PROXY_SYSTEM;
  state->configuration.securityConfiguration.remoteValidationType = RCP_REMOTE_VALIDATION_SYSTEM;
  state->request->configuration = &state->configuration;
  Rcp_OnBinaryReceiveCallback on_body = {rcp_on_body, req};
  HMS_Rcp_SetRequestOnBinaryDataRecvCallback(state->request, on_body);
  state->callback.callback = rcp_on_response;
  state->callback.usrCtx = req;
  return object;
}

MOONBIT_FFI_EXPORT void *moonbow_rcp_stream(void *object) {
  http_req *req = http_req_of(object);
  void *stream = http_open_stream(req);
  rcp_state *state = (rcp_state *)req->platform;
  if (state == NULL || state->request == NULL) {
    http_complete(req, req->canceled ? HTTP_CANCELED : state == NULL ? HTTP_UNAVAILABLE
                                                                      : HTTP_INVALID);
    return stream;
  }
  state->running = 1;
  uint32_t error =
      HMS_Rcp_Fetch((Rcp_Session *)state->session->handle, state->request, &state->callback);
  if (error != 0) {
    state->running = 0;
    http_complete(req, rcp_error(error));
  }
  return stream;
}

MOONBIT_FFI_EXPORT void moonbow_rcp_cancel(void *object) {
  http_req *req = http_req_of(object);
  req->canceled = 1;
  rcp_state *state = (rcp_state *)req->platform;
  if (state == NULL) return;
  http_lock();
  int32_t running = state->running;
  http_unlock();
  if (running) HMS_Rcp_CancelRequest((Rcp_Session *)state->session->handle, state->request);
}

// 当前应用的包名，取不到时为空。主进程的名字就是包名，其他进程是“包名:后缀”。
// 不用 OH_NativeBundle_GetCurrentApplicationInfo：没有签名的应用取不到指纹，它会返回
// 已经释放的 bundleName，其他失败分支返回没有初始化的指针，调用方都分辨不出来。
static void rcp_bundle_name(char *name, size_t size) {
  FILE *file = fopen("/proc/self/cmdline", "rb");
  size_t len = file != NULL ? fread(name, 1, size - 1, file) : 0;
  if (file != NULL) fclose(file);
  name[len] = 0;
  name[strcspn(name, ":")] = 0;
}

MOONBIT_FFI_EXPORT moonbit_bytes_t moonbow_rcp_info(void) {
  // C 接口取不到显示名和版本号，只有包名
  char name[256];
  rcp_bundle_name(name, sizeof(name));
  const char *os = OH_GetDistributionOSName();
  const char *version = OH_GetDistributionOSVersion();
  const char *fields[5] = {"", name, "", os != NULL && os[0] ? os : "OpenHarmony",
                           version != NULL ? version : ""};
  return http_info_bytes(fields);
}

#else

HTTP_EXPORT_UNAVAILABLE(moonbow_rcp)

#endif
