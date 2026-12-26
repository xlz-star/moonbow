// macOS、iOS：NSURLSessionWebSocketTask。每个客户端一个会话，每条连接一个任务，回调都在会话的
// 串行队列上。其他平台只留空实现供链接。

#include "../transport.h"

#if defined(__APPLE__)

#include "../../http/cupertino/session.h"

// 一条连接。`conn->platform` 持有它；它用到的 `conn` 在任务结束（`_done`）之前一直有效。
@interface MoonbowWebSocket : NSObject
@end

@implementation MoonbowWebSocket {
@public
  http_req *_conn;
  NSURLSessionWebSocketTask *_task;
  NSOperationQueue *_queue;
  int32_t _ping_ms;
  dispatch_source_t _ping;
  // 以下由 http_lock 保护，主线程和会话队列都会读写
  int32_t _buffered;
  BOOL _sent;
  BOOL _closing;
  NSURLSessionWebSocketCloseCode _code;
  NSData *_reason;
  // 以下只在会话队列上读写
  BOOL _done;
  BOOL _closed;
  BOOL _waiting_pong;
  BOOL _timed_out;
}

- (void)receive {
  [_task receiveMessageWithCompletionHandler:^(NSURLSessionWebSocketMessage *message,
                                               NSError *error) {
    // 出错时任务随后结束，在 didCompleteWithError 里统一处理
    if (error != nil || message == nil || self->_done) return;
    if (message.type == NSURLSessionWebSocketMessageTypeString) {
      NSData *data = [message.string dataUsingEncoding:NSUTF8StringEncoding];
      ws_push(self->_conn, WS_TEXT, data.bytes, data.length);
    } else {
      ws_push(self->_conn, WS_BINARY, message.data.bytes, message.data.length);
    }
    [self receive];
  }];
}

- (void)send:(NSURLSessionWebSocketMessage *)message size:(int32_t)size {
  http_lock();
  _buffered += size;
  _sent = YES;
  http_unlock();
  [_task sendMessage:message
      completionHandler:^(NSError *error) {
        http_lock();
        self->_buffered -= size;
        BOOL close = self->_closing && self->_buffered == 0;
        http_unlock();
        if (close && error == nil) [self finishClosing];
      }];
}

// cancelWithCloseCode 会丢掉还没发完的消息，等它们都交给系统再说。
- (void)close:(int32_t)code reason:(NSData *)reason {
  http_lock();
  _closing = YES;
  _code = (NSURLSessionWebSocketCloseCode)code;
  _reason = reason;
  BOOL now = _buffered == 0;
  http_unlock();
  if (now) [self finishClosing];
}

// 发送的完成回调只表示系统收下了消息，这时马上关闭，最后几条和关闭帧常常到不了对方。对方按次序
// 处理，收到 pong 就说明前面的消息都到了。对方一直不回应时，由 MoonBit 一侧的关闭时限断开。
- (void)finishClosing {
  http_lock();
  BOOL sent = _sent;
  http_unlock();
  if (!sent) {
    [_task cancelWithCloseCode:_code reason:_reason];
    return;
  }
  [_task sendPingWithPongReceiveHandler:^(NSError *error) {
    if (error == nil) [self->_task cancelWithCloseCode:self->_code reason:self->_reason];
  }];
}

- (void)startPing {
  dispatch_queue_t queue = dispatch_get_global_queue(QOS_CLASS_UTILITY, 0);
  _ping = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, queue);
  uint64_t interval = (uint64_t)_ping_ms * NSEC_PER_MSEC;
  dispatch_source_set_timer(_ping, dispatch_time(DISPATCH_TIME_NOW, (int64_t)interval), interval,
                            interval / 10);
  __weak MoonbowWebSocket *weak = self;
  NSOperationQueue *session_queue = _queue;
  dispatch_source_set_event_handler(_ping, ^{
    [session_queue addOperationWithBlock:^{
      [weak ping];
    }];
  });
  dispatch_resume(_ping);
}

- (void)ping {
  if (_done) return;
  if (_waiting_pong) {
    _timed_out = YES;
    [_task cancel];
    return;
  }
  _waiting_pong = YES;
  [_task sendPingWithPongReceiveHandler:^(NSError *error) {
    if (error == nil) self->_waiting_pong = NO;
  }];
}

- (void)openedWithProtocol:(NSString *)protocol {
  const char *text = protocol.UTF8String;
  ws_push(_conn, WS_OPENED, text, text == NULL ? 0 : strlen(text));
  [self receive];
  if (_ping_ms > 0) [self startPing];
}

- (void)closedWithCode:(NSURLSessionWebSocketCloseCode)code reason:(NSData *)reason {
  if (_closed) return;
  _closed = YES;
  ws_push_closed(_conn, (uint32_t)code, reason.bytes, reason.length);
}

- (void)completedWithError:(NSError *)error {
  _done = YES;
  if (_ping != nil) dispatch_source_cancel(_ping);
  NSHTTPURLResponse *response = (NSHTTPURLResponse *)_task.response;
  NSInteger status = [response isKindOfClass:[NSHTTPURLResponse class]] ? response.statusCode : 0;
  int32_t code = HTTP_UNAVAILABLE;
  if (_closed) {
    code = HTTP_OK;
  } else if (_timed_out) {
    code = HTTP_TIMEOUT;
  } else if (status != 0 && status != 101) {
    code = WS_REJECTED + (int32_t)status;
  } else if ([error.domain isEqualToString:NSPOSIXErrorDomain] && error.code == EMSGSIZE) {
    code = HTTP_TOO_LARGE;
  } else if (error != nil) {
    code = cupertino_error(error);
  }
  http_complete(_conn, code);
}

@end

// 会话的委托，把回调交给任务对应的连接。
@interface MoonbowWebSocketDelegate : NSObject <NSURLSessionWebSocketDelegate>
@end

@implementation MoonbowWebSocketDelegate

- (void)URLSession:(NSURLSession *)session
          webSocketTask:(NSURLSessionWebSocketTask *)task
    didOpenWithProtocol:(NSString *)protocol {
  MoonbowWebSocket *socket = cupertino_attached(task);
  [socket openedWithProtocol:protocol];
}

- (void)URLSession:(NSURLSession *)session
       webSocketTask:(NSURLSessionWebSocketTask *)task
    didCloseWithCode:(NSURLSessionWebSocketCloseCode)code
              reason:(NSData *)reason {
  MoonbowWebSocket *socket = cupertino_attached(task);
  [socket closedWithCode:code reason:reason];
}

- (void)URLSession:(NSURLSession *)session
                          task:(NSURLSessionTask *)task
    willPerformHTTPRedirection:(NSHTTPURLResponse *)response
                    newRequest:(NSURLRequest *)request
             completionHandler:(void (^)(NSURLRequest *))completionHandler {
  // 不跟随重定向，各端一致
  completionHandler(nil);
}

- (void)URLSession:(NSURLSession *)session
                    task:(NSURLSessionTask *)task
    didCompleteWithError:(NSError *)error {
  MoonbowWebSocket *socket = cupertino_attached(task);
  [socket completedWithError:error];
}

@end

static MoonbowWebSocket *cupertino_socket(http_req *conn) {
  return (__bridge MoonbowWebSocket *)conn->platform;
}

MOONBIT_FFI_EXPORT void *moonbow_ws_cupertino_session_new(void) {
  return cupertino_session_object([[MoonbowWebSocketDelegate alloc] init]);
}

MOONBIT_FFI_EXPORT void moonbow_ws_cupertino_session_close(void *session) {
  http_session_close(session);
}

static void cupertino_free(http_req *conn) {
  if (conn->platform == NULL) return;
  MoonbowWebSocket *socket = (__bridge_transfer MoonbowWebSocket *)conn->platform;
  // 连接和任务互相持有，在这里断开
  cupertino_attach(socket->_task, nil);
}

MOONBIT_FFI_EXPORT void *moonbow_ws_cupertino_connect(void *session_object, moonbit_bytes_t url,
                                                      moonbit_bytes_t headers, int32_t max_bytes,
                                                      int32_t ping_ms) {
  http_req *conn;
  void *object = ws_conn_object(url, headers, max_bytes, &conn);
  http_session *session = http_session_of(session_object);
  if (session == NULL) {
    conn->canceled = 1;
    return object;
  }
  @autoreleasepool {
    NSURL *target = [NSURL URLWithString:[NSString stringWithUTF8String:conn->url]];
    if (target == nil) return object;
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:target];
    // 连接时限由 MoonBit 一侧计算
    request.timeoutInterval = 86400;
    request.HTTPShouldHandleCookies = NO;
    size_t at = 0;
    const char *name, *value;
    while (http_next_header(conn, &at, &name, &value)) {
      [request addValue:[NSString stringWithUTF8String:value]
          forHTTPHeaderField:[NSString stringWithUTF8String:name]];
    }
    NSURLSession *url_session = (__bridge NSURLSession *)session->handle;
    MoonbowWebSocket *socket = [[MoonbowWebSocket alloc] init];
    socket->_conn = conn;
    socket->_task = [url_session webSocketTaskWithRequest:request];
    socket->_task.maximumMessageSize = max_bytes;
    cupertino_attach(socket->_task, socket);
    socket->_queue = url_session.delegateQueue;
    socket->_ping_ms = ping_ms;
    conn->platform = (__bridge_retained void *)socket;
    conn->platform_free = cupertino_free;
  }
  return object;
}

MOONBIT_FFI_EXPORT void *moonbow_ws_cupertino_stream(void *object) {
  http_req *conn = http_req_of(object);
  void *stream = http_open_stream(conn);
  if (conn->platform == NULL) {
    http_complete(conn, conn->canceled ? HTTP_CANCELED : HTTP_INVALID);
  } else {
    [cupertino_socket(conn)->_task resume];
  }
  return stream;
}

MOONBIT_FFI_EXPORT void moonbow_ws_cupertino_send(void *object, moonbit_bytes_t data,
                                                  int32_t text) {
  http_req *conn = http_req_of(object);
  int32_t size = Moonbit_array_length(data);
  @autoreleasepool {
    NSURLSessionWebSocketMessage *message;
    if (text) {
      NSString *string = [[NSString alloc] initWithBytes:data
                                                  length:(NSUInteger)size
                                                encoding:NSUTF8StringEncoding];
      message = [[NSURLSessionWebSocketMessage alloc] initWithString:string];
    } else {
      message = [[NSURLSessionWebSocketMessage alloc]
          initWithData:[NSData dataWithBytes:data length:(NSUInteger)size]];
    }
    [cupertino_socket(conn) send:message size:size];
  }
}

MOONBIT_FFI_EXPORT int32_t moonbow_ws_cupertino_buffered(void *object) {
  MoonbowWebSocket *socket = cupertino_socket(http_req_of(object));
  http_lock();
  int32_t buffered = socket->_buffered;
  http_unlock();
  return buffered;
}

MOONBIT_FFI_EXPORT void moonbow_ws_cupertino_close(void *object, int32_t code,
                                                   moonbit_bytes_t reason) {
  @autoreleasepool {
    NSData *data = [NSData dataWithBytes:reason length:(NSUInteger)Moonbit_array_length(reason)];
    [cupertino_socket(http_req_of(object)) close:code reason:data];
  }
}

MOONBIT_FFI_EXPORT void moonbow_ws_cupertino_abort(void *object) {
  http_req *conn = http_req_of(object);
  conn->canceled = 1;
  if (conn->platform != NULL) [cupertino_socket(conn)->_task cancel];
}

#else

WS_EXPORT_UNSUPPORTED(moonbow_ws_cupertino)

#endif
