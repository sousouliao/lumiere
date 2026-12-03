import { app, shell } from 'electron'
import type { AutostartSnapshot } from '../shared/autostart-command'

const TRAY_LAUNCH_ARGS = ['--tray']

function platformLabel(): string {
  return process.platform === 'darwin' ? 'macOS' : 'Windows'
}

export class AutostartService {
  public getSnapshot(): AutostartSnapshot {
    if (!app.isPackaged) {
      return { status: 'disabled' }
    }
    try {
      const settings = app.getLoginItemSettings({ args: TRAY_LAUNCH_ARGS })
      if (!settings.openAtLogin) {
        return { status: 'disabled' }
      }
      if (process.platform === 'win32' && !settings.executableWillLaunchAtLogin) {
        return { status: 'blocked' }
      }
      return { status: 'enabled' }
    } catch {
      return {
        status: 'unavailable',
        message: `Unable to read ${platformLabel()} login startup registration.`,
      }
    }
  }

  public setEnabled(enabled: boolean): AutostartSnapshot {
    if (!app.isPackaged) {
      return {
        status: 'unavailable',
        message: 'Launch at login is only available in packaged builds.',
      }
    }
    try {
      app.setLoginItemSettings({
        openAtLogin: enabled,
        args: TRAY_LAUNCH_ARGS,
      })
      return this.getSnapshot()
    } catch {
      return {
        status: 'unavailable',
        message: `Unable to update ${platformLabel()} login startup registration.`,
      }
    }
  }

  public async openStartupSettings(): Promise<void> {
    if (process.platform === 'win32') {
      await shell.openExternal('ms-settings:startupapps')
    } else if (process.platform === 'darwin') {
      await shell.openExternal('x-apple.systempreferences:com.apple.LoginItems-Settings.extension')
    }
  }
}
