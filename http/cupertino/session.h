// http/cupertino 和 websocket/cupertino 共用：NSURLSession 会话和错误分类。
#ifndef MOONBOW_CUPERTINO_SESSION_H
#define MOONBOW_CUPERTINO_SESSION_H

#import <Foundation/Foundation.h>
#import <objc/runtime.h>

#include "../transport.h"

// 任务自己的委托（`NSURLSessionTask.delegate`）要 macOS 12，桌面应用最低支持 11.0。所以整个会话
// 共用一个委托，收到回调再按任务取出它对应的对象。
static char cupertino_task_key;

static void cupertino_attach(NSURLSessionTask *task, id owner) {
  objc_setAssociatedObject(task, &cupertino_task_key, owner, OBJC_ASSOCIATION_RETAIN);
}

static id cupertino_attached(NSURLSessionTask *task) {
  return objc_getAssociatedObject(task, &cupertino_task_key);
}

static int32_t cupertino_error(NSError *error) {
  if (![error.domain isEqualToString:NSURLErrorDomain]) return HTTP_UNAVAILABLE;
  switch (error.code) {
  case NSURLErrorTimedOut:
    return HTTP_TIMEOUT;
  case NSURLErrorCancelled:
    return HTTP_CANCELED;
  case NSURLErrorBadURL:
  case NSURLErrorUnsupportedURL:
    return HTTP_INVALID;
  case NSURLErrorSecureConnectionFailed:
  case NSURLErrorServerCertificateHasBadDate:
  case NSURLErrorServerCertificateUntrusted:
  case NSURLErrorServerCertificateHasUnknownRoot:
  case NSURLErrorServerCertificateNotYetValid:
  case NSURLErrorClientCertificateRejected:
  case NSURLErrorClientCertificateRequired:
    return HTTP_TLS;
  default:
    return HTTP_UNAVAILABLE;
  }
}

static void cupertino_session_destroy(http_session *session) {
  NSURLSession *urlSession = (__bridge_transfer NSURLSession *)session->handle;
  [urlSession finishTasksAndInvalidate];
}

// 新建会话，返回给 MoonBit 的句柄。`delegate` 收所有任务的回调，都在会话自己的串行队列上。
static void *cupertino_session_object(id<NSURLSessionDelegate> delegate) {
  @autoreleasepool {
    // 临时会话不落盘；再关掉缓存、Cookie 和凭据存储，不与系统共享任何状态
    NSURLSessionConfiguration *config = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    config.requestCachePolicy = NSURLRequestReloadIgnoringLocalAndRemoteCacheData;
    config.URLCache = nil;
    config.HTTPCookieStorage = nil;
    config.HTTPCookieAcceptPolicy = NSHTTPCookieAcceptPolicyNever;
    config.HTTPShouldSetCookies = NO;
    config.URLCredentialStorage = nil;
    config.waitsForConnectivity = NO;
    // 默认 7 天，会切断一直开着的 WebSocket；请求和连接的时限由调用方计算
    config.timeoutIntervalForResource = 10 * 365 * 86400.0;
    NSOperationQueue *queue = [[NSOperationQueue alloc] init];
    queue.maxConcurrentOperationCount = 1;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:config
                                                          delegate:delegate
                                                     delegateQueue:queue];
    return http_session_object((__bridge_retained void *)session, cupertino_session_destroy);
  }
}

#endif
