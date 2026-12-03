import type { SnapshotSubscription } from './snapshot-command'

export type TrayMenuAction = 'region' | 'display' | 'open' | 'settings' | 'quit'

export interface TrayCaptureItem {
  label: string
  shortcut: string
  accelerator?: string
  enabled: boolean
}

export interface TrayMenuSnapshot {
  revision: number
  region: TrayCaptureItem
  display: TrayCaptureItem
}

export interface LumiereTrayApi {
  getSnapshot(): Promise<TrayMenuSnapshot>
  ready(): Promise<void>
  activate(action: TrayMenuAction): Promise<void>
  dismiss(): Promise<void>
  onChanged(listener: (snapshot: TrayMenuSnapshot) => void): SnapshotSubscription
  onOpened(listener: () => void): SnapshotSubscription
}
