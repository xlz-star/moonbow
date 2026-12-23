import { webview } from '@kit.ArkWeb'
import { ChannelError, GPUIMessenger, EventSink } from './gpui/GPUIMessenger'
import { ChannelValue } from './gpui/GPUICodec'
import { GPUIPlatformView } from './gpui/GPUIPlatformViews'

// 示例自带的原生视图 kind "webview"，不属于框架。参数（Moonbow 一侧 platform_view 的 params）：
//   url   要加载的地址
//   html  直接给出的 HTML 文本
//   page  "demo"：内置演示页（离线可用）
// 通道 moonbow/platform_view/webview/<id>：
//   方法 loadUrl(url) / reload / goBack / goForward / runJavaScript(script)
//   事件 页面加载完成时发出地址字符串

const DEMO_PAGE = `<!doctype html><html><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<style>body{font:16px sans-serif;margin:0;padding:12px;background:#fffbeb;color:#1c1917}
h1{font-size:18px;margin:0 0 8px}p{margin:0 0 10px;line-height:1.5}
button{font-size:16px;padding:8px 14px}#n{font-weight:700}</style></head><body>
<h1>ArkWeb 嵌入 Moonbow</h1>
<p>这个页面是宿主一侧的 Web 组件。滚动页面时它的位置跟着 Moonbow 的布局走。</p>
<p>点击次数：<span id="n">0</span></p>
<p><button onclick="document.getElementById('n').textContent=++window.c">点我</button></p>
<p>下面是一段长文字，用来在网页里滚动。</p>
<p>鸿蒙 HarmonyOS NEXT 的 XComponent 画布之上叠着 ArkUI 的 Web 组件，外层容器按框架给出的裁剪矩形和圆角裁剪，
被 Moonbow 弹层盖住的部分挖空，触摸只交给没有被盖住的区域。</p>
<p>鸿蒙 HarmonyOS NEXT 的 XComponent 画布之上叠着 ArkUI 的 Web 组件，外层容器按框架给出的裁剪矩形和圆角裁剪，
被 Moonbow 弹层盖住的部分挖空，触摸只交给没有被盖住的区域。</p>
<script>window.c=0</script></body></html>`

class WebHandle {
  readonly controller: webview.WebviewController = new webview.WebviewController()
  sink?: EventSink
}

@Component
struct GPUIWebView {
  @ObjectLink view: GPUIPlatformView
  private handle: WebHandle = new WebHandle()

  aboutToAppear(): void {
    const messenger = GPUIMessenger.shared()
    const handle = this.handle
    messenger.setMethodHandler(this.view.channel,
      async (method: string, value: ChannelValue): Promise<ChannelValue> => {
        if (method === 'loadUrl' && typeof value === 'string') {
          handle.controller.loadUrl(value)
        } else if (method === 'reload') {
          handle.controller.refresh()
        } else if (method === 'goBack') {
          handle.controller.backward()
        } else if (method === 'goForward') {
          handle.controller.forward()
        } else if (method === 'runJavaScript' && typeof value === 'string') {
          return await handle.controller.runJavaScript(value)
        } else {
          throw new ChannelError('not_implemented', method)
        }
        return null
      })
    messenger.setStreamHandler(this.view.channel, (value: ChannelValue, sink: EventSink): () => void => {
      handle.sink = sink
      return (): void => { handle.sink = undefined }
    })
    this.view.ready()
  }

  aboutToDisappear(): void {
    GPUIMessenger.shared().setMethodHandler(this.view.channel, null)
    GPUIMessenger.shared().setStreamHandler(this.view.channel, null)
  }

  build() {
    // 同步渲染：网页作为 ArkUI 的画布节点和其它组件一起合成，外层容器的裁剪、圆角、透明度才对它生效
    Web({ src: '', controller: this.handle.controller, renderMode: RenderMode.SYNC_RENDER })
      .width('100%')
      .height('100%')
      .javaScriptAccess(true)
      .domStorageAccess(true)
      .onControllerAttached(() => this.load())
      .onPageEnd((event) => {
        this.handle.sink?.emit(event.url)
      })
      .onErrorReceive((event) => {
        this.view.fail(`${event.error.getErrorInfo()}`)
      })
  }

  private load(): void {
    const url = this.view.stringParam('url', '')
    const html = this.view.stringParam('html', '')
    const controller = this.handle.controller
    try {
      if (url.length > 0) controller.loadUrl(url)
      else if (html.length > 0) controller.loadData(html, 'text/html', 'UTF-8')
      else controller.loadData(DEMO_PAGE, 'text/html', 'UTF-8', 'about:blank')
    } catch (error) {
      this.view.fail(String(error))
    }
  }
}

@Builder
export function webViewBuilder(view: GPUIPlatformView) {
  GPUIWebView({ view: view })
}
