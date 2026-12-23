#ifdef __APPLE__
#include <TargetConditionals.h>
#if TARGET_OS_IOS
// 示例用的原生视图：把 WKWebView 登记为 kind "webview"。
//
// 参数（`platform_view("webview", id, params={...})`）：
//   url   要打开的网址
//   html  直接显示的 HTML（没有 url 时使用）
// 参数变化时不重建，只重新载入。框架本身不预先登记任何原生视图，应用按需登记。
#import <WebKit/WebKit.h>
#import <objc/runtime.h>
#include <moonbow/GPUI.h>

static void load(WKWebView *web, id params) {
  NSDictionary *options = [params isKindOfClass:NSDictionary.class] ? params : @{};
  NSString *url = options[@"url"];
  NSString *html = options[@"html"];
  NSString *loaded = objc_getAssociatedObject(web, "moonbow.source");
  NSString *source = url.length ? url : html ?: @"";
  if ([source isEqualToString:loaded]) return;
  objc_setAssociatedObject(web, "moonbow.source", source, OBJC_ASSOCIATION_COPY_NONATOMIC);
  if (url.length) {
    NSURL *target = [NSURL URLWithString:url];
    if (target) [web loadRequest:[NSURLRequest requestWithURL:target]];
  } else if (html.length) {
    [web loadHTMLString:html baseURL:nil];
  }
}

void moonbow_ios_register_webview(void) {
  gpui_ios_register_platform_view(@"webview", ^UIView *(GPUIPlatformViewRequest *request) {
    WKWebView *web = [[WKWebView alloc] initWithFrame:CGRectZero configuration:[[WKWebViewConfiguration alloc] init]];
    web.allowsBackForwardNavigationGestures = NO;
    load(web, request.params);
    __weak WKWebView *weak = web;
    [request onParams:^(id params) { if (weak) load(weak, params); }];
    [request onDispose:^{ [weak stopLoading]; }];
    return web;
  });
}
#endif
#endif
