import {
  Menu,
  nativeImage,
  nativeTheme,
  Tray,
  type BrowserWindow,
  type MenuItemConstructorOptions,
  type NativeImage,
  type Rectangle,
} from 'electron'
import { execFile, execFileSync } from 'node:child_process'
import type { TrayMenuAction, TrayMenuSnapshot } from '../shared/tray-command'

const WINDOWS_PERSONALIZE_REG_KEY =
  'HKCU\\Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize'
const WINDOWS_SYSTEM_LIGHT_THEME_VALUE = 'SystemUsesLightTheme'
const WM_SETTINGCHANGE = 0x001a

export function parseWindowsSystemUsesLightTheme(output: string): boolean | null {
  const match = /SystemUsesLightTheme\s+REG_DWORD\s+(0x[0-9a-f]+|\d+)/i.exec(output)
  if (!match?.[1]) return null
  const value = Number.parseInt(match[1], match[1].toLowerCase().startsWith('0x') ? 16 : 10)
  if (Number.isNaN(value)) return null
  return value === 0
}

function readWindowsSystemTrayIsDarkSync(): boolean | null {
  if (process.platform !== 'win32') return null
  try {
    const output = execFileSync(
      'reg.exe',
      ['query', WINDOWS_PERSONALIZE_REG_KEY, '/v', WINDOWS_SYSTEM_LIGHT_THEME_VALUE],
      { encoding: 'utf8', windowsHide: true },
    )
    return parseWindowsSystemUsesLightTheme(output)
  } catch {
    return null
  }
}

function readWindowsSystemTrayIsDarkAsync(): Promise<boolean | null> {
  if (process.platform !== 'win32') return Promise.resolve(null)
  return new Promise((resolve) => {
    execFile(
      'reg.exe',
      ['query', WINDOWS_PERSONALIZE_REG_KEY, '/v', WINDOWS_SYSTEM_LIGHT_THEME_VALUE],
      { encoding: 'utf8', windowsHide: true },
      (error, stdout) => {
        if (error) {
          resolve(null)
          return
        }
        resolve(parseWindowsSystemUsesLightTheme(stdout))
      },
    )
  })
}

export function isDarkSystemTrayTheme(
  theme: Pick<
    typeof nativeTheme,
    'shouldUseDarkColors' | 'shouldUseDarkColorsForSystemIntegratedUI'
  > = nativeTheme,
  windowsSystemIsDark: boolean | null = readWindowsSystemTrayIsDarkSync(),
): boolean {
  if (windowsSystemIsDark !== null) return windowsSystemIsDark
  return theme.shouldUseDarkColorsForSystemIntegratedUI
}

export function tintTrayBitmap(sourceBitmap: Buffer, darkTheme: boolean): Buffer {
  const bitmap = Buffer.from(sourceBitmap)
  const [r, g, b] = darkTheme ? [255, 255, 255] : [31, 29, 27]
  for (let i = 0; i + 3 < bitmap.length; i += 4) {
    const alpha = bitmap[i + 3] ?? 0
    bitmap[i] = Math.round((b * alpha) / 255)
    bitmap[i + 1] = Math.round((g * alpha) / 255)
    bitmap[i + 2] = Math.round((r * alpha) / 255)
  }
  return bitmap
}

function loadTrayIcon(iconPath: string, darkTheme: boolean): NativeImage {
  const source = nativeImage.createFromPath(iconPath)
  if (source.isEmpty()) return source

  if (process.platform === 'darwin') {
    source.setTemplateImage(true)
    return source
  }

  const size = source.getSize()
  const bitmap = tintTrayBitmap(source.toBitmap(), darkTheme)
  return nativeImage.createFromBitmap(bitmap, size)
}

export interface TrayManagerOptions {
  iconPath: string
  onOpenMain: () => void
  onToggleMenu: (bounds: Rectangle) => void
}

export class TrayManager {
  private tray: Tray | null = null
  private lastDarkTheme: boolean | null = null
  private refreshGeneration = 0
  private themeWindow: BrowserWindow | null = null
  private readonly options: TrayManagerOptions
  private readonly onThemeUpdated: () => void

  public constructor(options: TrayManagerOptions) {
    this.options = options
    this.onThemeUpdated = (): void => {
      this.refreshIcon()
    }
  }

  public init(): void {
    if (this.tray) return
    const darkTheme = isDarkSystemTrayTheme()
    this.lastDarkTheme = darkTheme
    const icon = loadTrayIcon(this.options.iconPath, darkTheme)
    const tray = new Tray(icon)
    tray.setToolTip('Lumiere')

    if (process.platform !== 'darwin') {
      tray.on('right-click', (_event, bounds) => {
        this.options.onToggleMenu(bounds)
      })

      tray.on('click', () => {
        this.options.onOpenMain()
      })

      nativeTheme.on('updated', this.onThemeUpdated)
    }

    this.tray = tray
  }

  public attachSystemThemeWindow(window: BrowserWindow): void {
    if (process.platform !== 'win32') return
    if (this.themeWindow === window) return
    this.detachSystemThemeWindow()
    this.themeWindow = window
    window.hookWindowMessage(WM_SETTINGCHANGE, this.onThemeUpdated)
    window.once('closed', () => {
      if (this.themeWindow === window) {
        this.themeWindow = null
      }
    })
  }

  public updateNativeMenu(
    snapshot: TrayMenuSnapshot,
    onAction: (action: TrayMenuAction) => void,
  ): void {
    if (process.platform !== 'darwin' || !this.tray) return
    const template: MenuItemConstructorOptions[] = [
      {
        label: snapshot.region.label,
        enabled: snapshot.region.enabled,
        ...(snapshot.region.accelerator
          ? { accelerator: snapshot.region.accelerator, registerAccelerator: false }
          : {}),
        click: () => {
          onAction('region')
        },
      },
      {
        label: snapshot.display.label,
        enabled: snapshot.display.enabled,
        ...(snapshot.display.accelerator
          ? { accelerator: snapshot.display.accelerator, registerAccelerator: false }
          : {}),
        click: () => {
          onAction('display')
        },
      },
      { type: 'separator' },
      {
        label: 'Open Lumiere',
        click: () => {
          onAction('open')
        },
      },
      {
        label: 'Settings…',
        click: () => {
          onAction('settings')
        },
      },
      { type: 'separator' },
      {
        label: 'Quit Lumiere',
        click: () => {
          onAction('quit')
        },
      },
    ]
    this.tray.setContextMenu(Menu.buildFromTemplate(template))
  }

  public destroy(): void {
    this.refreshGeneration += 1
    nativeTheme.removeListener('updated', this.onThemeUpdated)
    this.detachSystemThemeWindow()
    this.tray?.destroy()
    this.tray = null
    this.lastDarkTheme = null
  }

  private detachSystemThemeWindow(): void {
    const window = this.themeWindow
    this.themeWindow = null
    if (!window || window.isDestroyed()) return
    window.unhookWindowMessage(WM_SETTINGCHANGE)
  }

  private applyDarkTheme(darkTheme: boolean): void {
    if (!this.tray || this.lastDarkTheme === darkTheme) return
    this.lastDarkTheme = darkTheme
    this.tray.setImage(loadTrayIcon(this.options.iconPath, darkTheme))
  }

  private refreshIcon(): void {
    if (!this.tray) return
    if (process.platform !== 'win32') {
      this.applyDarkTheme(isDarkSystemTrayTheme(nativeTheme, null))
      return
    }
    const generation = ++this.refreshGeneration
    void readWindowsSystemTrayIsDarkAsync().then((windowsSystemIsDark) => {
      if (generation !== this.refreshGeneration) return
      this.applyDarkTheme(isDarkSystemTrayTheme(nativeTheme, windowsSystemIsDark))
    })
  }
}
