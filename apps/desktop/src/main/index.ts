import { app } from 'electron'
import { existsSync } from 'node:fs'
import { join, resolve } from 'node:path'
import type { LumierePlatform } from '../shared/platform-contract'
import { AppController } from './app-controller'
import { AutostartService } from './autostart-service'
import { JsonlHostClient, type CaptureHostTransport } from './host-client'
import { registerIpcHandlers } from './ipc-handlers'
import { NotificationService } from './notification-service'
import { SettingsStore } from './settings-store'
import { ShortcutManager } from './shortcut-manager'
import { TrayManager } from './tray-manager'
import { UpdaterService } from './updater-service'
import { MainWindowManager } from './windows/main-window'
import { TrayPopupManager } from './windows/tray-popup'

const PLATFORM: LumierePlatform = process.platform === 'darwin' ? 'macos' : 'windows'

function resolveIconPath(subdir: 'windows' | 'mac', fileName: string): string {
  if (app.isPackaged) {
    return join(process.resourcesPath, 'icons', subdir, fileName)
  }
  return resolve(import.meta.dirname, '../../resources/icons', subdir, fileName)
}

function resolveHostTransport(): CaptureHostTransport {
  if (PLATFORM === 'macos') {
    if (app.isPackaged) {
      return new JsonlHostClient(join(process.resourcesPath, 'bin', 'LumiereMacHost'))
    }
    const releaseHost = resolve(
      import.meta.dirname,
      '../../../../hosts/macos/.build/release/LumiereMacHost',
    )
    if (existsSync(releaseHost)) {
      return new JsonlHostClient(releaseHost)
    }
    return new JsonlHostClient(
      resolve(import.meta.dirname, '../../../../hosts/macos/.build/debug/LumiereMacHost'),
    )
  }

  if (app.isPackaged) {
    return new JsonlHostClient(join(process.resourcesPath, 'bin', 'lumiere-windows-host.exe'))
  }
  const debugHost = resolve(
    import.meta.dirname,
    '../../../../target/debug/lumiere-windows-host.exe',
  )
  if (existsSync(debugHost)) {
    return new JsonlHostClient(debugHost)
  }
  return new JsonlHostClient(
    resolve(import.meta.dirname, '../../../../target/release/lumiere-windows-host.exe'),
  )
}

const singleInstance = app.requestSingleInstanceLock()
if (!singleInstance) {
  app.quit()
} else {
  let controller: AppController | null = null
  let isExiting = false

  app.on('second-instance', () => {
    controller?.showMainWindow('capture')
  })

  app.on('activate', () => {
    controller?.showMainWindow('capture')
  })

  // Keep the app resident in the tray when the on-demand main window closes.
  app.on('window-all-closed', () => {
    // Intentionally do nothing.
  })

  app.on('before-quit', (event) => {
    if (isExiting || !controller) return
    event.preventDefault()
    isExiting = true
    void controller.shutdown().finally(() => {
      app.exit(0)
    })
  })

  void app.whenReady().then(() => {
    const preloadPath = join(import.meta.dirname, '../preload/index.js')
    const settingsPath = join(app.getPath('userData'), 'settings.json')
    const defaultSaveDirectory = join(app.getPath('pictures'), 'Lumiere')

    const settingsStore = new SettingsStore(settingsPath)
    const autostart = new AutostartService()
    const notifications = new NotificationService()
    const windowIcon =
      PLATFORM === 'macos'
        ? resolveIconPath('mac', 'app.icns')
        : resolveIconPath('windows', 'app.ico')
    const trayIcon =
      PLATFORM === 'macos'
        ? resolveIconPath('mac', 'trayTemplate.png')
        : resolveIconPath('windows', 'tray.png')

    const mainWindow = new MainWindowManager(preloadPath, windowIcon)
    const trayPopup = new TrayPopupManager(preloadPath)

    const shortcuts = new ShortcutManager((mode) => {
      void appController.capture(mode)
    })

    const trayManager = new TrayManager({
      iconPath: trayIcon,
      onOpenMain: () => {
        appController.showMainWindow('capture')
      },
      onToggleMenu: (bounds) => {
        trayPopup.toggle(bounds)
      },
    })

    const appController = new AppController({
      platform: PLATFORM,
      defaultSaveDirectory,
      host: resolveHostTransport(),
      settingsStore,
      shortcuts,
      autostart,
      notifications,
      mainWindow,
      trayPopup,
      trayManager,
      onQuit: () => {
        app.quit()
      },
    })

    const updater = new UpdaterService({
      currentVersion: app.getVersion(),
      enabled: app.isPackaged && PLATFORM === 'windows',
      onStateChanged: (snapshot) => {
        appController.handleUpdateStateChanged(snapshot)
      },
      prepareForInstall: () => appController.prepareForUpdateInstall(),
      resumeAfterInstallFailure: () => {
        isExiting = false
        appController.resumeAfterUpdateFailure()
      },
      finishInstallExit: () => {
        isExiting = true
        notifications.clear()
      },
    })

    appController.attachUpdater(updater)
    registerIpcHandlers(appController, mainWindow, trayPopup)
    appController.initialize()
    updater.startSchedule()

    controller = appController

    const startInTray =
      process.argv.includes('--tray') ||
      (PLATFORM === 'macos' && app.getLoginItemSettings().wasOpenedAtLogin)
    if (!startInTray) {
      appController.showMainWindow('capture')
    }
  })
}
