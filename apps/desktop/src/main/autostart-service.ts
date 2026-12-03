import { app, shell } from 'electron'
import type { AutostartSnapshot } from '../shared/autostart-command'

const TRAY_LAUNCH_ARGS = ['--tray']

export class AutostartService {
  public getSnapshot(): AutostartSnapshot {
    if (!app.isPackaged) {
      return { status: 'disabled' }
    }
    try {
      const settings = app.getLoginItemSettings({ args: TRAY_LAUNCH_ARGS })
      return { status: settings.openAtLogin ? 'enabled' : 'disabled' }
    } catch {
      return {
        status: 'unavailable',
        message: 'Unable to read Windows login startup registration.',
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
        message: 'Unable to update Windows login startup registration.',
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
