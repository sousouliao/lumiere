import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import type { SnapshotSubscription } from '../../shared/snapshot-command'
import { observeSnapshot } from './observe-snapshot'

function deferred<T>() {
  let resolve!: (value: T) => void
  let reject!: (error: Error) => void
  const promise = new Promise<T>((accept, fail) => {
    resolve = accept
    reject = fail
  })
  return { promise, resolve, reject }
}

function createMockChannel() {
  const invoke = vi.fn<() => Promise<unknown>>()
  const stopNative = vi.fn<() => void>()
  let handler: ((value: unknown) => void) | undefined

  const subscribe = (
    listener: (value: unknown) => void,
    ready: Promise<void> = Promise.resolve(),
  ): SnapshotSubscription => {
    let stopped = false
    handler = (value) => {
      if (!stopped) listener(value)
    }
    const stop = () => {
      stopped = true
      stopNative()
    }
    return Object.assign(stop, { ready })
  }

  return {
    invoke,
    stopNative,
    subscribe,
    emit: (value: unknown) => {
      handler?.(value)
    },
  }
}

describe('snapshot observation', () => {
  beforeEach(() => vi.resetAllMocks())
  afterEach(() => vi.restoreAllMocks())

  it('applies events ahead of late initial snapshots', async () => {
    const channel = createMockChannel()
    const registration = deferred<undefined>()
    const initial = deferred<unknown>()
    channel.invoke.mockReturnValue(initial.promise)
    const onSnapshot = vi.fn()
    const stop = observeSnapshot<unknown>({
      read: () => channel.invoke(),
      subscribe: (listener) =>
        channel.subscribe(
          listener,
          registration.promise.then(() => undefined),
        ),
      onSnapshot,
    })
    expect(channel.invoke).not.toHaveBeenCalled()
    registration.resolve(undefined)
    await vi.waitFor(() => {
      expect(channel.invoke).toHaveBeenCalledOnce()
    })
    channel.emit({ state: 'new' })
    initial.resolve({ state: 'old' })
    await initial.promise
    await Promise.resolve()
    expect(onSnapshot.mock.calls).toEqual([[{ state: 'new' }, 'event']])
    stop()
    expect(channel.stopNative).toHaveBeenCalledOnce()
  })

  it('applies an initial snapshot after registration and continues listening', async () => {
    const channel = createMockChannel()
    channel.invoke.mockResolvedValue({ state: 'initial' })
    const onSnapshot = vi.fn()
    const stop = observeSnapshot({
      read: () => channel.invoke(),
      subscribe: (listener) => channel.subscribe(listener),
      onSnapshot,
    })
    await vi.waitFor(() => {
      expect(onSnapshot).toHaveBeenCalledWith({ state: 'initial' }, 'initial')
    })
    channel.emit({ state: 'changed' })
    expect(onSnapshot).toHaveBeenLastCalledWith({ state: 'changed' }, 'event')
    stop()
  })

  it('releases a pending registration after unmount without reading or applying events', async () => {
    const channel = createMockChannel()
    const registration = deferred<undefined>()
    const onSnapshot = vi.fn()
    const stop = observeSnapshot({
      read: () => channel.invoke(),
      subscribe: (listener) =>
        channel.subscribe(
          listener,
          registration.promise.then(() => undefined),
        ),
      onSnapshot,
    })
    stop()
    registration.resolve(undefined)
    await vi.waitFor(() => {
      expect(channel.stopNative).toHaveBeenCalledOnce()
    })
    channel.emit({ state: 'late' })
    expect(channel.invoke).not.toHaveBeenCalled()
    expect(onSnapshot).not.toHaveBeenCalled()
  })

  it('ignores a read failure after a live snapshot', async () => {
    const channel = createMockChannel()
    const initial = deferred<unknown>()
    channel.invoke.mockReturnValue(initial.promise)
    const onError = vi.fn()
    const stop = observeSnapshot({
      read: () => channel.invoke(),
      subscribe: (listener) => channel.subscribe(listener),
      onSnapshot: vi.fn(),
      onError,
    })
    await vi.waitFor(() => {
      expect(channel.invoke).toHaveBeenCalledOnce()
    })
    channel.emit({ state: 'new' })
    initial.reject(new Error('stale read failed'))
    await initial.promise.catch(() => undefined)
    await Promise.resolve()
    expect(onError).not.toHaveBeenCalled()
    stop()
  })

  it('ignores an in-flight snapshot after unmount', async () => {
    const channel = createMockChannel()
    const initial = deferred<unknown>()
    channel.invoke.mockReturnValue(initial.promise)
    const onSnapshot = vi.fn()
    const stop = observeSnapshot({
      read: () => channel.invoke(),
      subscribe: (listener) => channel.subscribe(listener),
      onSnapshot,
    })
    await vi.waitFor(() => {
      expect(channel.invoke).toHaveBeenCalledOnce()
    })
    stop()
    initial.resolve({ state: 'late' })
    await initial.promise
    await Promise.resolve()
    expect(onSnapshot).not.toHaveBeenCalled()
    expect(channel.stopNative).toHaveBeenCalledOnce()
  })

  it('reports a subscription failure without issuing a snapshot request', async () => {
    const channel = createMockChannel()
    const error = new Error('registration failed')
    const onError = vi.fn()
    observeSnapshot({
      read: () => channel.invoke(),
      subscribe: (listener) => channel.subscribe(listener, Promise.reject(error)),
      onSnapshot: vi.fn(),
      onError,
    })
    await vi.waitFor(() => {
      expect(onError).toHaveBeenCalledWith(error)
    })
    expect(channel.invoke).not.toHaveBeenCalled()
  })

  it('supports plain function subscriptions without a ready property (contextBridge)', async () => {
    let emit: ((value: unknown) => void) | undefined
    const stopSpy = vi.fn()
    const onSnapshot = vi.fn()
    const stop = observeSnapshot<unknown>({
      read: () => Promise.resolve({ state: 'initial' }),
      subscribe: (listener) => {
        emit = listener
        return () => {
          stopSpy()
        }
      },
      onSnapshot,
    })
    await vi.waitFor(() => {
      expect(onSnapshot).toHaveBeenCalledWith({ state: 'initial' }, 'initial')
    })
    emit?.({ state: 'live' })
    expect(onSnapshot).toHaveBeenLastCalledWith({ state: 'live' }, 'event')
    stop()
    expect(stopSpy).toHaveBeenCalledOnce()
  })

  it('reports an initial read failure and still accepts later events', async () => {
    const channel = createMockChannel()
    const error = new Error('read failed')
    channel.invoke.mockRejectedValue(error)
    const onSnapshot = vi.fn()
    const onError = vi.fn()
    const stop = observeSnapshot({
      read: () => channel.invoke(),
      subscribe: (listener) => channel.subscribe(listener),
      onSnapshot,
      onError,
    })
    await vi.waitFor(() => {
      expect(onError).toHaveBeenCalledWith(error)
    })
    channel.emit({ state: 'recovered' })
    expect(onSnapshot).toHaveBeenCalledWith({ state: 'recovered' }, 'event')
    stop()
  })
})
