import { ipcMain } from 'electron'
import type { CaptureRecoveryAction } from '../shared/capture-command'
import { IPC_INVOKE } from '../shared/ipc-channels'
import {
  parseAfterCaptureBehavior,
  parseHdrStatusReminders,
  parseOutputDelivery,
} from '../shared/settings-command'
import type { ShortcutUpdate } from '../shared/shortcut-command'
import type { TrayMenuAction } from '../shared/tray-command'
import type { AppController } from './app-controller'
import type { MainWindowManager } from './windows/main-window'
import type { TrayPopupManager } from './windows/tray-popup'

const RECOVERY_ACTIONS = new Set<string>([
  'capture-again',
  'choose-folder',
  'open-settings',
  'open-screen-recording-settings',
  'refresh',
])
const TRAY_ACTIONS = new Set<string>(['region', 'display', 'open', 'settings', 'quit'])

function parseBoolean(value: unknown, label: string): boolean {
  if (typeof value !== 'boolean') {
    throw new Error(`${label} must be a boolean.`)
  }
  return value
}

function parseShortcutUpdate(value: unknown): ShortcutUpdate {
  if (typeof value !== 'object' || value === null || Array.isArray(value)) {
    throw new Error('Invalid shortcut update payload.')
  }
  const record = value as Record<string, unknown>
  if (record.mode !== 'region' && record.mode !== 'display') {
    throw new Error('Shortcut mode must be region or display.')
  }
  if (record.accelerator !== null && typeof record.accelerator !== 'string') {
    throw new Error('Shortcut accelerator must be a string or null.')
  }
  return { mode: record.mode, accelerator: record.accelerator }
}

export function registerIpcHandlers(
  controller: AppController,
  mainWindow: MainWindowManager,
  trayPopup: TrayPopupManager,
): void {
  ipcMain.handle(IPC_INVOKE.rendererReady, (event) => {
    mainWindow.handleRendererReady(event.sender)
  })

  ipcMain.handle(IPC_INVOKE.getCaptureSurfaceSnapshot, () => controller.getCaptureSurfaceSnapshot())
  ipcMain.handle(IPC_INVOKE.refreshCaptureSurface, () => controller.refreshCaptureSurface())
  ipcMain.handle(IPC_INVOKE.getCaptureActivity, () => controller.getCaptureActivity())
  ipcMain.handle(IPC_INVOKE.captureDisplay, () => controller.capture('display'))
  ipcMain.handle(IPC_INVOKE.captureRegion, () => controller.capture('region'))

  ipcMain.handle(IPC_INVOKE.recoverCapture, (_event, id: unknown, action: unknown) => {
    if (typeof id !== 'number' || !Number.isInteger(id)) {
      throw new Error('Invalid capture completion ID.')
    }
    if (typeof action !== 'string' || !RECOVERY_ACTIONS.has(action)) {
      throw new Error('Unknown recovery action.')
    }
    return controller.recoverCapture(id, action as CaptureRecoveryAction)
  })

  ipcMain.handle(IPC_INVOKE.getSettingsSnapshot, () => controller.getSettingsSnapshot())
  ipcMain.handle(IPC_INVOKE.chooseSaveDirectory, () => controller.chooseSaveDirectory())
  ipcMain.handle(IPC_INVOKE.setOutputDelivery, (_event, delivery: unknown) =>
    controller.setOutputDelivery(parseOutputDelivery(delivery)),
  )
  ipcMain.handle(IPC_INVOKE.setAfterCaptureBehavior, (_event, behavior: unknown) =>
    controller.setAfterCaptureBehavior(parseAfterCaptureBehavior(behavior)),
  )
  ipcMain.handle(IPC_INVOKE.setHideMainWindowDuringCapture, (_event, enabled: unknown) =>
    controller.setHideMainWindowDuringCapture(
      parseBoolean(enabled, 'Hide main window during capture'),
    ),
  )
  ipcMain.handle(IPC_INVOKE.setHdrStatusReminders, (_event, enabled: unknown) =>
    controller.setHdrStatusReminders(parseHdrStatusReminders(enabled)),
  )
  ipcMain.handle(IPC_INVOKE.setCaptureShortcut, (_event, update: unknown) =>
    controller.setCaptureShortcut(parseShortcutUpdate(update)),
  )
  ipcMain.handle(IPC_INVOKE.setShortcutRecording, (_event, recording: unknown) => {
    controller.setShortcutRecording(parseBoolean(recording, 'Shortcut recording'))
  })

  ipcMain.handle(IPC_INVOKE.getAutostartSnapshot, () => controller.getAutostartSnapshot())
  ipcMain.handle(IPC_INVOKE.setAutostartEnabled, (_event, enabled: unknown) =>
    controller.setAutostartEnabled(parseBoolean(enabled, 'Autostart enabled')),
  )
  ipcMain.handle(IPC_INVOKE.openStartupSettings, () => controller.openStartupSettings())

  ipcMain.handle(IPC_INVOKE.getUpdateSnapshot, () => controller.getUpdateSnapshot())
  ipcMain.handle(IPC_INVOKE.checkForUpdates, () => controller.checkForUpdates())
  ipcMain.handle(IPC_INVOKE.downloadUpdate, () => controller.downloadUpdate())
  ipcMain.handle(IPC_INVOKE.installUpdate, () => controller.installUpdate())

  ipcMain.handle(IPC_INVOKE.getTrayMenuSnapshot, () => trayPopup.getSnapshot())
  ipcMain.handle(IPC_INVOKE.trayMenuReady, () => {
    trayPopup.handleReady()
  })
  ipcMain.handle(IPC_INVOKE.trayMenuAction, (_event, action: unknown) => {
    if (typeof action !== 'string' || !TRAY_ACTIONS.has(action)) {
      throw new Error('Unknown tray action.')
    }
    controller.handleTrayAction(action as TrayMenuAction)
  })
  ipcMain.handle(IPC_INVOKE.trayMenuDismiss, () => {
    trayPopup.dismiss()
  })
}
