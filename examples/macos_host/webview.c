#ifdef __APPLE__
// `platform_view("webview", id, params={ "html": ... } 或 { "url": ... })` 的原生视图：WKWebView。
//
// 演示怎样给原生视图嵌入注册工厂：应用启动时（`main` 里调用下面的函数）调用平台层的
// `gpui_mbt_view_register_factory`，登记 `kind` 对应的创建函数和参数更新函数。创建函数返回
// 一个 `NSView`（不用自己 retain，平台层把它加进容器视图），失败返回 NULL，框架会收到
// `PlatformViewEvent::Failed`。
//
// 注册要从 MoonBit 显式调用：原生桩代码打进静态库，没有被引用的目标文件不会被链接，
// `__attribute__((constructor))` 不会执行。
#import <AppKit/AppKit.h>
#import <WebKit/WebKit.h>
#import <objc/runtime.h>

typedef NSView *(*gpui_view_create_fn)(const char *id, const char *params_json,
                                       const char *channel);
typedef void (*gpui_view_params_fn)(NSView *view, const char *params_json);
extern void gpui_mbt_view_register_factory(const char *kind, gpui_view_create_fn create,
                                           gpui_view_params_fn update);

static const void *webview_loaded_key = &webview_loaded_key;

static NSDictionary *webview_params(const char *params_json) {
  NSData *data = [NSData dataWithBytes:params_json length:strlen(params_json)];
  id parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
  return [parsed isKindOfClass:[NSDictionary class]] ? parsed : @{};
}

// 参数变了才重新加载：同一份内容不重复加载，页面里的状态不会丢。
static void webview_load(WKWebView *web, const char *params_json) {
  NSString *signature = @(params_json);
  if ([objc_getAssociatedObject(web, webview_loaded_key) isEqualToString:signature]) {
    return;
  }
  objc_setAssociatedObject(web, webview_loaded_key, signature, OBJC_ASSOCIATION_COPY_NONATOMIC);
  NSDictionary *params = webview_params(params_json);
  NSString *html = params[@"html"];
  NSString *url = params[@"url"];
  if ([html isKindOfClass:[NSString class]]) {
    [web loadHTMLString:html baseURL:nil];
  } else if ([url isKindOfClass:[NSString class]]) {
    NSURL *target = [NSURL URLWithString:url];
    if (target != nil) {
      [web loadRequest:[NSURLRequest requestWithURL:target]];
    }
  }
}

static NSView *webview_create(const char *id, const char *params_json, const char *channel) {
  WKWebViewConfiguration *config = [[[WKWebViewConfiguration alloc] init] autorelease];
  WKWebView *web = [[[WKWebView alloc] initWithFrame:NSMakeRect(0, 0, 100, 100)
                                       configuration:config] autorelease];
  web.allowsBackForwardNavigationGestures = NO;
  webview_load(web, params_json);
  return web;
}

static void webview_update(NSView *view, const char *params_json) {
  webview_load((WKWebView *)view, params_json);
}

void macos_host_register_webview(void) {
  gpui_mbt_view_register_factory("webview", webview_create, webview_update);
}
#else
void macos_host_register_webview(void) {}
#endif
