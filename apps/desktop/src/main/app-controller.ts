import { dialog, shell } from 'electron'
import type {
  CaptureActivity,
  CaptureCommandResult,
  CaptureCompletion,
  CaptureRecoveryAction,
  CaptureSurfaceSnapshot,
} from '../shared/capture-command'
import { IPC_EVENT } from '../shared/ipc-channels'
import type { CaptureMode, LumierePlatform, OutputDelivery } from '../shared/platform-contract'
import type {
  AfterCaptureBehavior,
  SettingsSnapshot,
  ShortcutUpdateResult,
} from '../shared/settings-command'
import type { ShortcutUpdate } from '../shared/shortcut-command'
import type { TrayMenuAction } from '../shared/tray-command'
import type { UpdateCheckResult, UpdateSnapshot } from '../shared/update-command'
import type { AutostartService } from './autostart-service'
import {
  buildSurfaceSnapshot,
  failedCaptureResult,
  projectCaptureOutcome,
  type CaptureHostTransport,
} from './host-client'
import type { NotificationService } from './notification-service'
import type { PersistedSettings, SettingsStore } from './settings-store'
import type { ShortcutManager } from './shortcut-manager'
import type { TrayManager } from './tray-manager'
import type { UpdaterService } from './updater-service'
import type { MainWindowManager } from './windows/main-window'
import type { TrayPopupManager } from './windows/tray-popup'

export interface AppControllerDeps {
  platform: LumierePlatform
  defaultSaveDirectory: string
  host: CaptureHostTransport
  settingsStore: SettingsStore
  shortcuts: ShortcutManager
  autostart: AutostartService
  notifications: NotificationService
  mainWindow: MainWindowManager
  trayPopup: TrayPopupManager
  trayManager: TrayManager
  onQuit: () => void
}

export class AppController {
  private readonly deps: AppControllerDeps
  private updater: UpdaterService | null = null
  private activeMode: CaptureMode | null = null
  private completionId = 0
  private lastCompletion: CaptureCompletion | null = null
  private lastSurface: CaptureSurfaceSnapshot | null = null
  private updating = false
  private quitting = false

  public constructor(deps: AppControllerDeps) {
    this.deps = deps
  }

  public attachUpdater(updater: UpdaterService): void {
    this.updater = updater
  }

  public initialize(): void {
    this.deps.shortcuts.initialize(this.deps.settingsStore.get().captureShortcuts)
    this.deps.trayManager.init()
    if (this.deps.platform === 'windows') {
      const popupWindow = this.deps.trayPopup.prepare()
      this.deps.trayManager.attachSystemThemeWindow(popupWindow)
    }
    this.syncTraySnapshot()
    void this.refreshCaptureSurface()
  }

  public showMainWindow(view: 'capture' | 'settings'): void {
    if (this.quitting) return
    this.deps.mainWindow.show(view)
  }

  public getCaptureActivity(): CaptureActivity {
    return {
      activeMode: this.activeMode,
      lastCompletion: this.lastCompletion,
    }
  }

  public getSettingsSnapshot(): SettingsSnapshot {
    const persisted = this.deps.settingsStore.get()
    const registered = this.deps.shortcuts.getRegistered()
    const statusFor = (mode: CaptureMode) => {
      const accelerator = persisted.captureShortcuts[mode]
      if (accelerator === null) {
        return { accelerator: null, status: 'unconfigured' as const }
      }
      return {
        accelerator,
        status:
          registered[mode] === accelerator ? ('registered' as const) : ('unavailable' as const),
      }
    }

    return {
      outputDelivery: persisted.outputDelivery,
      availableOutputDeliveries: ['clipboard', 'folder', 'both'],
      saveDirectory: persisted.saveDirectory ?? this.deps.defaultSaveDirectory,
      captureShortcuts: {
        region: statusFor('region'),
        display: statusFor('display'),
      },
      afterCaptureBehavior: persisted.afterCaptureBehavior,
      hdrStatusReminders: persisted.hdrStatusReminders,
      hideMainWindowDuringCapture: persisted.hideMainWindowDuringCapture,
    }
  }

  public async getCaptureSurfaceSnapshot(): Promise<CaptureSurfaceSnapshot> {
    let capabilities = null
    if (!this.quitting && !this.updating) {
      try {
        capabilities = await this.deps.host.getCapabilities()
      } catch {
        capabilities = null
      }
    }
    return buildSurfaceSnapshot(capabilities, this.deps.settingsStore.get(), this.deps.platform)
  }

  public async refreshCaptureSurface(): Promise<CaptureSurfaceSnapshot> {
    const surface = await this.getCaptureSurfaceSnapshot()
    this.lastSurface = surface
    this.deps.mainWindow.send(IPC_EVENT.captureSurfaceChanged, surface)
    this.syncTraySnapshot()
    return surface
  }

  public async capture(mode: CaptureMode): Promise<CaptureCommandResult> {
    if (this.activeMode !== null || this.updating || this.quitting) {
      return failedCaptureResult({
        tone: 'caution',
        title: 'A capture is already in progress',
        detail: 'Wait for it to finish, then try again.',
      })
    }

    const requestId = `capture-${String(this.completionId + 1)}`
    const settings = this.deps.settingsStore.get()
    this.activeMode = mode
    this.deps.notifications.clear()
    this.broadcastActivity()
    this.syncTraySnapshot()

    let hiddenForCapture = false
    let result: CaptureCommandResult = failedCaptureResult({
      tone: 'critical',
      title: 'Capture failed',
      detail: 'Try again. Restart Lumiere if the issue continues.',
    })

    try {
      if (settings.hideMainWindowDuringCapture) {
        hiddenForCapture = await this.deps.mainWindow.hideForCapture()
      }

      const outcome = await this.deps.host.capture(requestId, mode, {
        delivery: settings.outputDelivery,
        saveDirectory:
          settings.outputDelivery !== 'clipboard' && settings.saveDirectory
            ? settings.saveDirectory
            : undefined,
      })
      result = projectCaptureOutcome(outcome)
    } catch (error) {
      const message = error instanceof Error ? error.message : String(error)
      process.stderr.write(
        `${JSON.stringify({ level: 'warn', event: 'capture-request-failed', requestId, mode, error: message })}\n`,
      )
    } finally {
      if (hiddenForCapture && !this.isQuitting()) {
        this.deps.mainWindow.restoreAfterCapture()
      }
      this.activeMode = null
      this.completionId += 1
      this.lastCompletion = { id: this.completionId, mode, result }
      this.broadcastActivity()
      this.syncTraySnapshot()
    }

    if (this.isQuitting()) return result

    const foreground = this.deps.mainWindow.isFocused()
    if (!foreground && (result.status === 'failed' || result.status === 'partial')) {
      const title = result.status === 'partial' ? 'Screenshot needs attention' : result.notice.title
      const body = result.status === 'partial' ? result.feedback : result.notice.detail
      this.deps.notifications.show(title, body, () => {
        this.showMainWindow('capture')
      })
    }

    if (
      settings.afterCaptureBehavior === 'show-in-folder' &&
      'filePath' in result &&
      result.filePath
    ) {
      shell.showItemInFolder(result.filePath)
    }

    await this.refreshCaptureSurface()
    return result
  }

  private isQuitting(): boolean {
    return this.quitting
  }

  public async recoverCapture(id: number, action: CaptureRecoveryAction): Promise<void> {
    if (action === 'open-screen-recording-settings') {
      if (this.deps.platform === 'macos') {
        await this.deps.host.requestScreenCapturePermission?.().catch(() => undefined)
        await shell.openExternal(
          'x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture',
        )
      }
      return
    }
    const completion = this.lastCompletion
    if (this.activeMode !== null || completion?.id !== id) {
      throw new Error('Capture recovery is no longer current')
    }
    switch (action) {
      case 'capture-again':
        await this.capture(completion.mode)
        return
      case 'open-settings':
        this.showMainWindow('settings')
        return
      case 'choose-folder':
        await this.chooseSaveDirectory()
        return
      case 'refresh':
        await this.refreshCaptureSurface()
        return
    }
  }

  public async chooseSaveDirectory(): Promise<SettingsSnapshot> {
    const parent = this.deps.mainWindow.getWindow()
    const options: Electron.OpenDialogOptions = {
      title: 'Choose save folder',
      properties: ['openDirectory', 'createDirectory'],
    }
    const selection = parent
      ? await dialog.showOpenDialog(parent, options)
      : await dialog.showOpenDialog(options)
    const selected = selection.canceled ? undefined : selection.filePaths[0]
    if (!selected) {
      return this.getSettingsSnapshot()
    }
    const snapshot = this.mutateSettings((next) => {
      next.saveDirectory = selected
    })
    await this.refreshCaptureSurface()
    return snapshot
  }

  public async setOutputDelivery(delivery: OutputDelivery): Promise<SettingsSnapshot> {
    const snapshot = this.mutateSettings((next) => {
      next.outputDelivery = delivery
    })
    await this.refreshCaptureSurface()
    return snapshot
  }

  public setAfterCaptureBehavior(behavior: AfterCaptureBehavior): SettingsSnapshot {
    return this.mutateSettings((next) => {
      next.afterCaptureBehavior = behavior
    })
  }

  public setHideMainWindowDuringCapture(enabled: boolean): SettingsSnapshot {
    return this.mutateSettings((next) => {
      next.hideMainWindowDuringCapture = enabled
    })
  }

  public async setHdrStatusReminders(enabled: boolean): Promise<SettingsSnapshot> {
    const snapshot = this.mutateSettings((next) => {
      next.hdrStatusReminders = enabled
    })
    await this.refreshCaptureSurface()
    return snapshot
  }

  public setCaptureShortcut(update: ShortcutUpdate): ShortcutUpdateResult {
    const current = this.deps.settingsStore.get()
    const outcome = this.deps.shortcuts.applyChange(
      update.mode,
      update.accelerator,
      current.captureShortcuts,
      (nextShortcuts) => {
        this.deps.settingsStore.save({ ...current, captureShortcuts: nextShortcuts })
      },
    )
    if (!outcome.ok) {
      return { status: 'failed', message: outcome.message }
    }
    const snapshot = this.getSettingsSnapshot()
    this.deps.mainWindow.send(IPC_EVENT.settingsChanged, snapshot)
    this.syncTraySnapshot()
    return { status: 'success', snapshot }
  }

  public setShortcutRecording(recording: boolean): void {
    this.deps.shortcuts.setRecording(recording, this.deps.settingsStore.get().captureShortcuts)
  }

  public getAutostartSnapshot() {
    return this.deps.autostart.getSnapshot()
  }

  public setAutostartEnabled(enabled: boolean) {
    return this.deps.autostart.setEnabled(enabled)
  }

  public async openStartupSettings(): Promise<void> {
    await this.deps.autostart.openStartupSettings()
  }

  public getUpdateSnapshot(): UpdateSnapshot {
    return (
      this.updater?.getSnapshot() ?? {
        currentVersion: '0.0.0',
        windowsUpdate: { status: 'disabled' },
      }
    )
  }

  public async checkForUpdates(): Promise<UpdateCheckResult> {
    if (!this.updater) {
      return { ...this.getUpdateSnapshot(), status: 'idle' }
    }
    return this.updater.checkForUpdates()
  }

  public async downloadUpdate(): Promise<UpdateSnapshot> {
    if (!this.updater) return this.getUpdateSnapshot()
    return this.updater.downloadUpdate()
  }

  public async installUpdate(): Promise<UpdateSnapshot> {
    if (!this.updater) return this.getUpdateSnapshot()
    return this.updater.installUpdate()
  }

  public handleUpdateStateChanged(snapshot: UpdateSnapshot): void {
    this.deps.mainWindow.send(IPC_EVENT.updateChanged, snapshot)
  }

  public async prepareForUpdateInstall(): Promise<void> {
    if (this.activeMode !== null || this.updating || this.quitting) {
      throw new Error('Finish the capture before restarting to update')
    }
    this.updating = true
    this.deps.notifications.clear()
    this.syncTraySnapshot()
    try {
      await this.deps.host.shutdown()
    } catch (error) {
      this.updating = false
      this.syncTraySnapshot()
      throw error
    }
  }

  public resumeAfterUpdateFailure(): void {
    this.updating = false
    this.syncTraySnapshot()
  }

  public handleTrayAction(action: TrayMenuAction): void {
    if (action === 'region' || action === 'display') {
      const snapshot = this.deps.trayPopup.getSnapshot()
      if (!snapshot[action].enabled) {
        throw new Error('Capture is currently unavailable')
      }
    }

    this.deps.trayPopup.dismiss()

    switch (action) {
      case 'region':
        void this.capture('region')
        return
      case 'display':
        void this.capture('display')
        return
      case 'open':
        this.showMainWindow('capture')
        return
      case 'settings':
        this.showMainWindow('settings')
        return
      case 'quit':
        this.deps.onQuit()
        return
    }
  }

  public async shutdown(): Promise<void> {
    if (this.quitting) return
    this.quitting = true
    this.updater?.stopSchedule()
    this.deps.shortcuts.unregisterAll()
    this.deps.notifications.shutdown()
    this.deps.trayPopup.destroy()
    this.deps.mainWindow.destroy()
    this.deps.trayManager.destroy()
    await this.deps.host.shutdown()
  }

  private mutateSettings(mutate: (next: PersistedSettings) => void): SettingsSnapshot {
    const next = this.deps.settingsStore.get()
    mutate(next)
    this.deps.settingsStore.save(next)
    const snapshot = this.getSettingsSnapshot()
    this.deps.mainWindow.send(IPC_EVENT.settingsChanged, snapshot)
    this.syncTraySnapshot()
    return snapshot
  }

  private broadcastActivity(): void {
    this.deps.mainWindow.send(IPC_EVENT.captureActivityChanged, this.getCaptureActivity())
  }

  private syncTraySnapshot(): void {
    const busy = this.activeMode !== null || this.updating
    this.deps.trayPopup.updateSnapshot(
      this.lastSurface,
      this.getSettingsSnapshot(),
      busy,
      this.deps.platform,
    )
    if (this.deps.platform === 'macos') {
      this.deps.trayManager.updateNativeMenu(this.deps.trayPopup.getSnapshot(), (action) => {
        this.handleTrayAction(action)
      })
    }
  }
}
