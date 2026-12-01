import { afterEach, describe, expect, it, vi } from 'vitest'
import { postToNative, type NativeEvent } from '../src/bridge/protocol.ts'

afterEach(() => {
  delete window.webkit
  vi.restoreAllMocks()
})

describe('原生事件桥', () => {
  it('把强类型事件投递到 Taro WebKit handler', () => {
    const messages: NativeEvent[] = []
    const handler = { postMessage: (message: NativeEvent) => messages.push(message) }
    Object.defineProperty(window, 'webkit', {
      configurable: true,
      value: { messageHandlers: { taroEditor: handler } },
    })
    const event = {
      type: 'ready',
      payload: { version: 1 },
    } satisfies NativeEvent

    postToNative(event)
    expect(messages).toEqual([event])
  })

  it('浏览器预览环境没有 handler 时安全降级', () => {
    expect(window.webkit?.messageHandlers?.taroEditor).toBeUndefined()
    expect(() => postToNative({ type: 'ready', payload: { version: 1 } })).not.toThrow()
  })

  it('dirty 与模式事件保持宿主文档版本绑定', () => {
    const messages: NativeEvent[] = []
    Object.defineProperty(window, 'webkit', {
      configurable: true,
      value: {
        messageHandlers: {
          taroEditor: { postMessage: (message: NativeEvent) => messages.push(message) },
        },
      },
    })
    postToNative({ type: 'dirtyChanged', payload: { docVersion: 4, dirty: true } })
    postToNative({ type: 'modeChanged', payload: { docVersion: 4, mode: 'source' } })
    expect(messages).toEqual([
      { type: 'dirtyChanged', payload: { docVersion: 4, dirty: true } },
      { type: 'modeChanged', payload: { docVersion: 4, mode: 'source' } },
    ])
  })
})
