import {
  Menu,
  nativeImage,
  nativeTheme,
  Tray,
  type MenuItemConstructorOptions,
  type NativeImage,
  type Rectangle,
} from 'electron'
import type { TrayMenuAction, TrayMenuSnapshot } from '../shared/tray-command'

export function isDarkSystemTrayTheme(
  theme: Pick<
    typeof nativeTheme,
    'shouldUseDarkColors' | 'shouldUseDarkColorsForSystemIntegratedUI'
  > = nativeTheme,
): boolean {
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
    nativeTheme.removeListener('updated', this.onThemeUpdated)
    this.tray?.destroy()
    this.tray = null
    this.lastDarkTheme = null
  }

  private refreshIcon(): void {
    if (!this.tray) return
    const darkTheme = isDarkSystemTrayTheme()
    if (this.lastDarkTheme === darkTheme) return
    this.lastDarkTheme = darkTheme
    this.tray.setImage(loadTrayIcon(this.options.iconPath, darkTheme))
  }
}
