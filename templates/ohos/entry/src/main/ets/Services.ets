import { deviceInfo } from '@kit.BasicServicesKit'
import { ChannelError, GPUIMessenger } from './gpui/GPUIMessenger'
import { ChannelValue } from './gpui/GPUICodec'

export function registerServices(bus: GPUIMessenger): void {
  bus.setMethodHandler('system', async (method: string, value: ChannelValue): Promise<ChannelValue> => {
    if (method === 'version') return deviceInfo.osFullName
    throw new ChannelError('not_implemented', method)
  })
}
