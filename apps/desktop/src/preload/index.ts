import { contextBridge, ipcRenderer, type IpcRendererEvent } from 'electron'
import type { CaptureRecoveryAction, LumiereRendererApi } from '../shared/capture-command'
import { IPC_EVENT, IPC_INVOKE } from '../shared/ipc-channels'
import type { OutputDelivery } from '../shared/platform-contract'
import type { AfterCaptureBehavior } from '../shared/settings-command'
import type { ShortcutUpdate } from '../shared/shortcut-command'
import type { SnapshotSubscription } from '../shared/snapshot-command'
import type { LumiereTrayApi, TrayMenuAction } from '../shared/tray-command'

function listen(
  channel: string,
  handler: (_event: IpcRendererEvent, payload: unknown) => void,
): SnapshotSubscription {
  let stopped = false
  const listener = (event: IpcRendererEvent, payload: unknown): void => {
    if (!stopped) handler(event, payload)
  }
  ipcRenderer.on(channel, listener)
  return (): void => {
    if (stopped) return
    stopped = true
    ipcRenderer.removeListener(channel, listener)
  }
}

// eslint-disable-next-line @typescript-eslint/no-unnecessary-type-parameters -- T constrains the IPC payload passed to callback.
function subscribe<T>(channel: string, callback: (value: T) => void): SnapshotSubscription {
  return listen(channel, (_event, payload) => {
    callback(payload as T)
  })
}

function subscribeVoid(channel: string, callback: () => void): SnapshotSubscription {
  return listen(channel, () => {
    callback()
  })
}

export const lumierePlatform: LumiereRendererApi = {
  platform: process.platform === 'darwin' ? 'macos' : 'windows',
  getCaptureSurfaceSnapshot: () => ipcRenderer.invoke(IPC_INVOKE.getCaptureSurfaceSnapshot),
  onCaptureSurfaceChanged: (callback) => subscribe(IPC_EVENT.captureSurfaceChanged, callback),
  captureDisplay: () => ipcRenderer.invoke(IPC_INVOKE.captureDisplay),
  captureRegion: () => ipcRenderer.invoke(IPC_INVOKE.captureRegion),
  getCaptureActivity: () => ipcRenderer.invoke(IPC_INVOKE.getCaptureActivity),
  onCaptureActivityChanged: (callback) => subscribe(IPC_EVENT.captureActivityChanged, callback),
  refreshCaptureSurface: () => ipcRenderer.invoke(IPC_INVOKE.refreshCaptureSurface),
  recoverCapture: (id: number, action: CaptureRecoveryAction) =>
    ipcRenderer.invoke(IPC_INVOKE.recoverCapture, id, action),
  onShowCaptureRequested: (callback) => subscribeVoid(IPC_EVENT.showCaptureRequested, callback),
  getSettingsSnapshot: () => ipcRenderer.invoke(IPC_INVOKE.getSettingsSnapshot),
  getAutostartSnapshot: () => ipcRenderer.invoke(IPC_INVOKE.getAutostartSnapshot),
  setAutostartEnabled: (enabled: boolean) =>
    ipcRenderer.invoke(IPC_INVOKE.setAutostartEnabled, enabled),
  openStartupSettings: () => ipcRenderer.invoke(IPC_INVOKE.openStartupSettings),
  chooseSaveDirectory: () => ipcRenderer.invoke(IPC_INVOKE.chooseSaveDirectory),
  setOutputDelivery: (delivery: OutputDelivery) =>
    ipcRenderer.invoke(IPC_INVOKE.setOutputDelivery, delivery),
  setAfterCaptureBehavior: (behavior: AfterCaptureBehavior) =>
    ipcRenderer.invoke(IPC_INVOKE.setAfterCaptureBehavior, behavior),
  setHideMainWindowDuringCapture: (enabled: boolean) =>
    ipcRenderer.invoke(IPC_INVOKE.setHideMainWindowDuringCapture, enabled),
  setHdrStatusReminders: (enabled: boolean) =>
    ipcRenderer.invoke(IPC_INVOKE.setHdrStatusReminders, enabled),
  setCaptureShortcut: (update: ShortcutUpdate) =>
    ipcRenderer.invoke(IPC_INVOKE.setCaptureShortcut, update),
  setShortcutRecording: (recording: boolean) =>
    ipcRenderer.invoke(IPC_INVOKE.setShortcutRecording, recording),
  onSettingsChanged: (callback) => subscribe(IPC_EVENT.settingsChanged, callback),
  onShowSettingsRequested: (callback) => subscribeVoid(IPC_EVENT.showSettingsRequested, callback),
  getUpdateSnapshot: () => ipcRenderer.invoke(IPC_INVOKE.getUpdateSnapshot),
  checkForUpdates: () => ipcRenderer.invoke(IPC_INVOKE.checkForUpdates),
  downloadUpdate: () => ipcRenderer.invoke(IPC_INVOKE.downloadUpdate),
  installUpdate: () => ipcRenderer.invoke(IPC_INVOKE.installUpdate),
  onUpdateChanged: (callback) => subscribe(IPC_EVENT.updateChanged, callback),
}

export const lumiereTray: LumiereTrayApi = {
  getSnapshot: () => ipcRenderer.invoke(IPC_INVOKE.getTrayMenuSnapshot),
  ready: () => ipcRenderer.invoke(IPC_INVOKE.trayMenuReady),
  activate: (action: TrayMenuAction) => ipcRenderer.invoke(IPC_INVOKE.trayMenuAction, action),
  dismiss: () => ipcRenderer.invoke(IPC_INVOKE.trayMenuDismiss),
  onChanged: (callback) => subscribe(IPC_EVENT.trayMenuChanged, callback),
  onOpened: (callback) => subscribeVoid(IPC_EVENT.trayMenuOpened, callback),
}

export function notifyRendererReady(): Promise<void> {
  return ipcRenderer.invoke(IPC_INVOKE.rendererReady)
}

contextBridge.exposeInMainWorld('lumierePlatform', lumierePlatform)
contextBridge.exposeInMainWorld('lumiereTray', lumiereTray)
contextBridge.exposeInMainWorld('lumiereRendererReady', notifyRendererReady)
