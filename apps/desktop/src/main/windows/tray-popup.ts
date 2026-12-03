import { BrowserWindow, screen, type Rectangle } from 'electron'
import type { CaptureSurfaceSnapshot } from '../../shared/capture-command'
import { IPC_EVENT } from '../../shared/ipc-channels'
import type { CaptureMode, LumierePlatform } from '../../shared/platform-contract'
import type { SettingsSnapshot } from '../../shared/settings-command'
import { formatShortcutAccelerator } from '../../shared/shortcut-command'
import type { TrayCaptureItem, TrayMenuSnapshot } from '../../shared/tray-command'
import { attachNavigationGuard, resolveRendererUrl } from './main-window'

const POPUP_WIDTH = 278
const POPUP_HEIGHT = 184

export function buildTrayMenuSnapshot(
  surface: CaptureSurfaceSnapshot | null,
  settings: SettingsSnapshot,
  busy: boolean,
  previousRevision: number,
  platform: LumierePlatform = 'windows',
): TrayMenuSnapshot {
  const buildItem = (mode: CaptureMode): TrayCaptureItem => {
    const shortcutSlot = settings.captureShortcuts[mode]
    const label = mode === 'region' ? 'Capture Region' : 'Capture Display'
    const registeredAccelerator =
      shortcutSlot.status === 'registered' && shortcutSlot.accelerator
        ? shortcutSlot.accelerator
        : undefined
    const shortcut = registeredAccelerator
      ? formatShortcutAccelerator(registeredAccelerator, platform)
      : ''
    const enabled =
      surface !== null && surface.hostAvailable && !busy && surface.captureModes.includes(mode)
    return registeredAccelerator
      ? { label, shortcut, accelerator: registeredAccelerator, enabled }
      : { label, shortcut, enabled }
  }

  return {
    revision: previousRevision + 1,
    region: buildItem('region'),
    display: buildItem('display'),
  }
}

function itemsEqual(a: TrayCaptureItem, b: TrayCaptureItem): boolean {
  return a.label === b.label && a.shortcut === b.shortcut && a.enabled === b.enabled
}

export class TrayPopupManager {
  private window: BrowserWindow | null = null
  private ready = false
  private requested = false
  private snapshot: TrayMenuSnapshot = {
    revision: 0,
    region: { label: 'Capture Region', shortcut: '', enabled: false },
    display: { label: 'Capture Display', shortcut: '', enabled: false },
  }
  private readonly preloadPath: string

  public constructor(preloadPath: string) {
    this.preloadPath = preloadPath
  }

  public getSnapshot(): TrayMenuSnapshot {
    return this.snapshot
  }

  public updateSnapshot(
    surface: CaptureSurfaceSnapshot | null,
    settings: SettingsSnapshot,
    busy: boolean,
    platform: LumierePlatform = 'windows',
  ): void {
    const next = buildTrayMenuSnapshot(surface, settings, busy, this.snapshot.revision, platform)
    if (
      itemsEqual(this.snapshot.region, next.region) &&
      itemsEqual(this.snapshot.display, next.display)
    ) {
      return
    }
    this.snapshot = next
    const win = this.getWindow()
    if (win) {
      win.webContents.send(IPC_EVENT.trayMenuChanged, next)
    }
  }

  public prepare(): BrowserWindow {
    const existing = this.getWindow()
    if (existing) return existing

    this.ready = false
    const win = new BrowserWindow({
      width: POPUP_WIDTH,
      height: POPUP_HEIGHT,
      title: 'Lumiere menu',
      frame: false,
      transparent: true,
      hasShadow: false,
      resizable: false,
      skipTaskbar: true,
      alwaysOnTop: true,
      show: false,
      backgroundColor: '#00000000',
      webPreferences: {
        preload: this.preloadPath,
        contextIsolation: true,
        sandbox: true,
        nodeIntegration: false,
      },
    })

    attachNavigationGuard(win.webContents)

    win.on('blur', () => {
      this.dismiss()
    })

    win.on('close', (event) => {
      if (this.window === win) {
        event.preventDefault()
        this.dismiss()
      }
    })

    win.on('closed', () => {
      if (this.window === win) {
        this.window = null
        this.ready = false
      }
    })

    this.window = win
    const entry = resolveRendererUrl('view=tray-menu')
    if (entry.type === 'url') {
      void win.loadURL(entry.target)
    } else {
      void win.loadFile(entry.target, { search: '?view=tray-menu' })
    }
    return win
  }

  public handleReady(): void {
    this.ready = true
    if (this.requested) {
      this.present()
    }
  }

  public toggle(anchorBounds: Rectangle): void {
    const existing = this.getWindow()
    if (existing?.isVisible()) {
      this.dismiss()
      return
    }

    const win = this.prepare()
    const cursor = screen.getCursorScreenPoint()
    const display = screen.getDisplayNearestPoint(cursor)
    const work = display.workArea

    const anchorX = anchorBounds.width > 0 ? anchorBounds.x : cursor.x
    const anchorY = anchorBounds.height > 0 ? anchorBounds.y : cursor.y

    const maxX = Math.max(work.x, work.x + work.width - POPUP_WIDTH)
    const x = Math.round(Math.min(Math.max(anchorX - 8, work.x), maxX))

    const isTopBar = anchorY < work.y + work.height / 2
    const rawY = isTopBar
      ? anchorY + anchorBounds.height + 4
      : Math.min(anchorY, work.y + work.height) - POPUP_HEIGHT + 4
    const maxY = Math.max(work.y, work.y + work.height - POPUP_HEIGHT + 4)
    const y = Math.round(Math.min(Math.max(rawY, work.y), maxY))

    win.setBounds({ x, y, width: POPUP_WIDTH, height: POPUP_HEIGHT })
    this.requested = true
    if (this.ready) {
      this.present()
    }
  }

  public dismiss(): void {
    this.requested = false
    const win = this.getWindow()
    if (win?.isVisible()) {
      win.hide()
    }
  }

  public destroy(): void {
    const win = this.getWindow()
    this.window = null
    this.ready = false
    this.requested = false
    win?.destroy()
  }

  private getWindow(): BrowserWindow | null {
    if (this.window?.isDestroyed()) {
      this.window = null
    }
    return this.window
  }

  private present(): void {
    const win = this.getWindow()
    if (!win) return
    win.webContents.send(IPC_EVENT.trayMenuOpened)
    win.show()
    win.focus()
  }
}
