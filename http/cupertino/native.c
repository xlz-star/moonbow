// macOS、iOS：NSURLSession。每个客户端一个临时会话（连接池），每个请求一个
// 数据任务，会话的委托在自己的串行队列上收响应。其他平台只留空实现供链接。

#include "../transport.h"

#if defined(__APPLE__)

#include <TargetConditionals.h>
#include "session.h"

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

// 任务对应的请求，任务结束之前一直有效。
static http_req *cupertino_req(NSURLSessionTask *task) {
  return (http_req *)[(NSValue *)cupertino_attached(task) pointerValue];
}

@interface MoonbowHttpDelegate : NSObject <NSURLSessionDataDelegate>
@end

@implementation MoonbowHttpDelegate

- (void)URLSession:(NSURLSession *)session
                          task:(NSURLSessionTask *)task
    willPerformHTTPRedirection:(NSHTTPURLResponse *)response
                    newRequest:(NSURLRequest *)request
             completionHandler:(void (^)(NSURLRequest *))completionHandler {
  // 传 nil 时把 3xx 响应本身（连同正文）交回
  completionHandler(cupertino_req(task)->follow ? request : nil);
}

- (void)URLSession:(NSURLSession *)session
              dataTask:(NSURLSessionDataTask *)dataTask
    didReceiveResponse:(NSURLResponse *)response
     completionHandler:(void (^)(NSURLSessionResponseDisposition))completionHandler {
  http_req *req = cupertino_req(dataTask);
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
  http_req *req = cupertino_req(dataTask);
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
  http_complete(cupertino_req(task), error == nil ? HTTP_OK : cupertino_error(error));
}

@end

MOONBIT_FFI_EXPORT void *moonbow_cupertino_session_new(void) {
  return cupertino_session_object([[MoonbowHttpDelegate alloc] init]);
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
    cupertino_attach(task, [NSValue valueWithPointer:req]);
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
