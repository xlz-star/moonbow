// macOS、iOS：NSURLSession。每个客户端一个临时会话（连接池），每个请求一个
// 数据任务，任务自己的委托在会话的串行队列上收响应。其他平台只留空实现供链接。

#include "../transport.h"

#if defined(__APPLE__)

#import <Foundation/Foundation.h>
#include <TargetConditionals.h>

// 系统把多条 Set-Cookie 合并成一个值，用逗号分隔。Expires 属性里也有逗号，
// 只有逗号后面紧跟 `名字=` 时才算下一条。
static void cupertino_split_cookies(http_req *req, NSString *name, NSString *combined) {
  NSCharacterSet *space = [NSCharacterSet characterSetWithCharactersInString:@" \t"];
  NSCharacterSet *tchar = [NSCharacterSet
      characterSetWithCharactersInString:@"!#$%&'*+-.^_`|~0123456789"
                                         @"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ"];
  NSMutableArray<NSString *> *cookies = [NSMutableArray array];
  NSMutableString *current = nil;
  for (NSString *piece in [combined componentsSeparatedByString:@","]) {
    if (current == nil) {
      current = [piece mutableCopy];
      continue;
    }
    NSString *head = [piece stringByTrimmingCharactersInSet:space];
    NSRange equals = [head rangeOfString:@"="];
    BOOL next = equals.location != NSNotFound && equals.location > 0 &&
                [[head substringToIndex:equals.location]
                    rangeOfCharacterFromSet:tchar.invertedSet]
                        .location == NSNotFound;
    if (next) {
      [cookies addObject:current];
      current = [head mutableCopy];
    } else {
      [current appendString:@","];
      [current appendString:piece];
    }
  }
  if (current != nil) [cookies addObject:current];
  const char *n = name.UTF8String;
  for (NSString *cookie in cookies) {
    NSString *trimmed = [cookie stringByTrimmingCharactersInSet:space];
    if (trimmed.length == 0) continue;
    const char *value = trimmed.UTF8String;
    http_add_header(req, n, strlen(n), value, strlen(value));
  }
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

@interface MoonbowHttpTask : NSObject <NSURLSessionDataDelegate>
- (instancetype)initWithRequest:(http_req *)req;
@end

@implementation MoonbowHttpTask {
  http_req *_req;
}

- (instancetype)initWithRequest:(http_req *)req {
  self = [super init];
  _req = req;
  return self;
}

- (void)URLSession:(NSURLSession *)session
                          task:(NSURLSessionTask *)task
    willPerformHTTPRedirection:(NSHTTPURLResponse *)response
                    newRequest:(NSURLRequest *)request
             completionHandler:(void (^)(NSURLRequest *))completionHandler {
  // 传 nil 时把 3xx 响应本身（连同正文）交回
  completionHandler(_req->follow ? request : nil);
}

- (void)URLSession:(NSURLSession *)session
              dataTask:(NSURLSessionDataTask *)dataTask
    didReceiveResponse:(NSURLResponse *)response
     completionHandler:(void (^)(NSURLSessionResponseDisposition))completionHandler {
  http_req *req = _req;
  NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
  if (![http isKindOfClass:[NSHTTPURLResponse class]]) {
    completionHandler(NSURLSessionResponseCancel);
    return;
  }
  req->status = (uint32_t)http.statusCode;
  http_clear_headers(req);
  // 字典不保留顺序，按名字排序，结果稳定
  NSDictionary *fields = http.allHeaderFields;
  NSArray *names = [fields.allKeys sortedArrayUsingSelector:@selector(caseInsensitiveCompare:)];
  for (NSString *name in names) {
    NSString *value = fields[name];
    if (![name isKindOfClass:[NSString class]] || ![value isKindOfClass:[NSString class]]) continue;
    if ([name caseInsensitiveCompare:@"Set-Cookie"] == NSOrderedSame) {
      cupertino_split_cookies(req, name, value);
      continue;
    }
    const char *n = name.UTF8String;
    const char *v = value.UTF8String;
    http_add_header(req, n, strlen(n), v, strlen(v));
  }
  http_push_head(req);
  completionHandler(NSURLSessionResponseAllow);
}

- (void)URLSession:(NSURLSession *)session
          dataTask:(NSURLSessionDataTask *)dataTask
    didReceiveData:(NSData *)data {
  http_req *req = _req;
  __block int ok = 1;
  [data enumerateByteRangesUsingBlock:^(const void *bytes, NSRange range, BOOL *stop) {
    if (!http_push_body(req, bytes, range.length)) {
      ok = 0;
      *stop = YES;
    }
  }];
  if (!ok) [dataTask cancel];
}

- (void)URLSession:(NSURLSession *)session
                    task:(NSURLSessionTask *)task
    didCompleteWithError:(NSError *)error {
  http_req *req = _req;
  http_complete(req, error == nil ? HTTP_OK : cupertino_error(error));
}

@end

static void cupertino_session_destroy(http_session *session) {
  NSURLSession *urlSession = (__bridge_transfer NSURLSession *)session->handle;
  [urlSession finishTasksAndInvalidate];
}

MOONBIT_FFI_EXPORT void *moonbow_cupertino_session_new(void) {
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
    NSOperationQueue *queue = [[NSOperationQueue alloc] init];
    queue.maxConcurrentOperationCount = 1;
    NSURLSession *session = [NSURLSession sessionWithConfiguration:config
                                                          delegate:nil
                                                     delegateQueue:queue];
    return http_session_object((__bridge_retained void *)session, cupertino_session_destroy);
  }
}

MOONBIT_FFI_EXPORT void moonbow_cupertino_session_close(void *session) {
  http_session_close(session);
}

static void cupertino_free(http_req *req) {
  if (req->platform != NULL) CFRelease(req->platform);
}

MOONBIT_FFI_EXPORT void *moonbow_cupertino_start(void *session_object, moonbit_bytes_t url,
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
  @autoreleasepool {
    NSURL *target = [NSURL URLWithString:[NSString stringWithUTF8String:req->url]];
    if (target == nil) return object;
    NSTimeInterval timeout = timeout_ms / 1000.0;
    NSMutableURLRequest *request =
        [NSMutableURLRequest requestWithURL:target
                                cachePolicy:NSURLRequestReloadIgnoringLocalAndRemoteCacheData
                            timeoutInterval:timeout];
    request.HTTPMethod = [NSString stringWithUTF8String:req->verb];
    request.HTTPShouldHandleCookies = NO;
    size_t at = 0;
    const char *name, *value;
    while (http_next_header(req, &at, &name, &value)) {
      [request addValue:[NSString stringWithUTF8String:value]
          forHTTPHeaderField:[NSString stringWithUTF8String:name]];
    }
    if (http_sends_body(req)) {
      request.HTTPBody = [NSData dataWithBytes:req->body length:req->body_len];
    }
    NSURLSession *urlSession = (__bridge NSURLSession *)session->handle;
    NSURLSessionDataTask *task = [urlSession dataTaskWithRequest:request];
    task.delegate = [[MoonbowHttpTask alloc] initWithRequest:req];
    req->platform = (__bridge_retained void *)task;
    req->platform_free = cupertino_free;
  }
  return object;
}

MOONBIT_FFI_EXPORT void *moonbow_cupertino_stream(void *object) {
  http_req *req = http_req_of(object);
  void *stream = http_open_stream(req);
  if (req->platform == NULL) {
    http_complete(req, req->canceled ? HTTP_CANCELED : HTTP_INVALID);
  } else {
    [(__bridge NSURLSessionTask *)req->platform resume];
  }
  return stream;
}

MOONBIT_FFI_EXPORT void moonbow_cupertino_cancel(void *object) {
  http_req *req = http_req_of(object);
  req->canceled = 1;
  if (req->platform != NULL) [(__bridge NSURLSessionTask *)req->platform cancel];
}

MOONBIT_FFI_EXPORT moonbit_bytes_t moonbow_cupertino_info(void) {
  @autoreleasepool {
    NSBundle *bundle = [NSBundle mainBundle];
    NSDictionary *info = bundle.infoDictionary;
    NSString *name = info[@"CFBundleDisplayName"] ?: info[@"CFBundleName"];
    NSString *ident = bundle.bundleIdentifier;
    if (ident == nil) {
      // 没有打包的命令行程序：用进程名，去掉 moon 加的 .exe
      ident = [NSProcessInfo processInfo].processName;
      if ([ident hasSuffix:@".exe"]) ident = [ident substringToIndex:ident.length - 4];
    }
    NSString *version = info[@"CFBundleShortVersionString"];
    NSOperatingSystemVersion os = [NSProcessInfo processInfo].operatingSystemVersion;
    NSString *os_version =
        os.patchVersion > 0
            ? [NSString stringWithFormat:@"%ld.%ld.%ld", (long)os.majorVersion,
                                         (long)os.minorVersion, (long)os.patchVersion]
            : [NSString stringWithFormat:@"%ld.%ld", (long)os.majorVersion, (long)os.minorVersion];
    const char *fields[5] = {
        [name isKindOfClass:[NSString class]] ? name.UTF8String : "",
        ident.UTF8String,
        [version isKindOfClass:[NSString class]] ? version.UTF8String : "",
#if TARGET_OS_IPHONE
        "iOS",
#else
        "macOS",
#endif
        os_version.UTF8String,
    };
    return http_info_bytes(fields);
  }
}

#else

HTTP_EXPORT_UNAVAILABLE(moonbow_cupertino)

#endif
