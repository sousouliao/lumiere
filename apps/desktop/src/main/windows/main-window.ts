import { BrowserWindow, type WebContents } from 'electron'
import { join } from 'node:path'
import { pathToFileURL } from 'node:url'
import { IPC_EVENT } from '../../shared/ipc-channels'
import { applyMacosWindowGlass } from './macos-glass'

const WINDOW_WIDTH = 568
const WINDOW_HEIGHT = 380
const MIN_WIDTH = 520
const MIN_HEIGHT = 360
const BACKGROUND_COLOR = '#1f1d1b'
const CAPTURE_HIDE_SETTLE_MS = 60
const PACKAGED_ENTRY_PATH = join(import.meta.dirname, '../renderer/index.html')

export function resolveRendererUrl(query?: string): { type: 'url' | 'file'; target: string } {
  const devUrl = process.env.ELECTRON_RENDERER_URL
  if (devUrl) {
    const suffix = query ? `?${query}` : ''
    return { type: 'url', target: `${devUrl}${suffix}` }
  }
  return {
    type: 'file',
    target: PACKAGED_ENTRY_PATH,
  }
}

export function attachNavigationGuard(webContents: WebContents): void {
  const packagedEntryUrl = pathToFileURL(PACKAGED_ENTRY_PATH).href
  webContents.setWindowOpenHandler(() => ({ action: 'deny' }))
  webContents.on('will-navigate', (event, url) => {
    const devUrl = process.env.ELECTRON_RENDERER_URL
    try {
      if (devUrl && new URL(url).origin === new URL(devUrl).origin) return
      const parsed = new URL(url)
      if (
        parsed.protocol === 'file:' &&
        `${parsed.origin}${parsed.pathname}` === packagedEntryUrl
      ) {
        return
      }
    } catch {
      // Malformed URL is denied below.
    }
    event.preventDefault()
  })
}

export class MainWindowManager {
  private window: BrowserWindow | null = null
  private readonly preloadPath: string
  private readonly iconPath: string | undefined

  public constructor(preloadPath: string, iconPath?: string) {
    this.preloadPath = preloadPath
    this.iconPath = iconPath
  }

  public getWindow(): BrowserWindow | null {
    if (this.window?.isDestroyed()) {
      this.window = null
    }
    return this.window
  }

  public isFocused(): boolean {
    return this.getWindow()?.isFocused() ?? false
  }

  public show(view: 'capture' | 'settings'): void {
    const existing = this.getWindow()
    if (existing) {
      if (existing.isMinimized()) existing.restore()
      existing.setOpacity(1)
      existing.show()
      existing.focus()
      existing.webContents.send(
        view === 'settings' ? IPC_EVENT.showSettingsRequested : IPC_EVENT.showCaptureRequested,
      )
      return
    }

    const isMac = process.platform === 'darwin'
    const win = new BrowserWindow({
      width: WINDOW_WIDTH,
      height: WINDOW_HEIGHT,
      minWidth: MIN_WIDTH,
      minHeight: MIN_HEIGHT,
      title: 'Lumiere',
      show: false,
      transparent: isMac,
      hasShadow: true,
      backgroundColor: isMac ? '#00000000' : BACKGROUND_COLOR,
      icon: this.iconPath,
      titleBarStyle: isMac ? 'hiddenInset' : 'hidden',
      ...(isMac
        ? {
            trafficLightPosition: { x: 18, y: 18 },
          }
        : {}),
      ...(process.platform === 'win32'
        ? {
            titleBarOverlay: {
              color: BACKGROUND_COLOR,
              symbolColor: '#d7d1c9',
              height: 36,
            },
          }
        : {}),
      webPreferences: {
        preload: this.preloadPath,
        contextIsolation: true,
        sandbox: true,
        nodeIntegration: false,
      },
    })

    if (isMac) {
      applyMacosWindowGlass(win)
    }

    attachNavigationGuard(win.webContents)
    win.on('closed', () => {
      if (this.window === win) this.window = null
    })

    this.window = win
    const query = view === 'settings' ? 'view=settings' : undefined
    const entry = resolveRendererUrl(query)
    if (entry.type === 'url') {
      void win.loadURL(entry.target)
    } else {
      void win.loadFile(entry.target, query ? { search: `?${query}` } : undefined)
    }
  }

  public handleRendererReady(sender: WebContents): void {
    const win = this.getWindow()
    if (win?.webContents.id !== sender.id) return
    win.setOpacity(1)
    win.show()
    win.focus()
  }

  public send(channel: string, payload: unknown): void {
    const win = this.getWindow()
    if (!win) return
    win.webContents.send(channel, payload)
  }

  public async hideForCapture(): Promise<boolean> {
    const win = this.getWindow()
    if (!win?.isVisible() || win.isMinimized()) {
      return false
    }
    win.setOpacity(0)
    win.hide()
    await new Promise<void>((resolve) => {
      setTimeout(resolve, CAPTURE_HIDE_SETTLE_MS)
    })
    return true
  }

  public restoreAfterCapture(): void {
    const win = this.getWindow()
    if (!win) return
    win.show()
    win.setOpacity(1)
    win.focus()
  }

  public destroy(): void {
    const win = this.getWindow()
    if (!win) return
    this.window = null
    win.destroy()
  }
}
