import { deviceInfo } from '@kit.BasicServicesKit'
import { ChannelError, GPUIMessenger } from './gpui/GPUIMessenger'
import { ChannelValue } from './gpui/GPUICodec'
import { GPUIPlatformViews } from './gpui/GPUIPlatformViews'
import { webViewBuilder } from './WebViewKind'

export function registerServices(bus: GPUIMessenger): void {
  bus.setMethodHandler('system', async (method: string, value: ChannelValue): Promise<ChannelValue> => {
    if (method === 'version') return deviceInfo.osFullName
    throw new ChannelError('not_implemented', method)
  })
  // 原生视图的 kind 由应用注册，框架默认不带任何工厂
  GPUIPlatformViews.shared().register('webview', wrapBuilder(webViewBuilder))
}
