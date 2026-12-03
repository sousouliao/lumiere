/** Stop is synchronous; `ready` is optional for synchronous Electron preload subscriptions. */
export type SnapshotSubscription = (() => void) & { ready?: Promise<void> }
