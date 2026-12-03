import { app, type BrowserWindow } from 'electron'
import { existsSync } from 'node:fs'
import { createRequire } from 'node:module'
import { join, resolve } from 'node:path'

export type MacosGlassMode = 'liquid-glass' | 'vibrancy' | 'solid'

interface LiquidGlassOptions {
  cornerRadius?: number
  tintRed?: number
  tintGreen?: number
  tintBlue?: number
  tintAlpha?: number
}

// Dark warm-charcoal tint matching Lumiere's darkroom palette (#141312 at 72% alpha).
const MACOS_LIQUID_GLASS_OPTIONS: Readonly<Required<LiquidGlassOptions>> = {
  cornerRadius: 16,
  tintRed: 20 / 255,
  tintGreen: 19 / 255,
  tintBlue: 18 / 255,
  tintAlpha: 0.72,
}

interface LiquidGlassNativeModule {
  applyLiquidGlass: (windowHandle: Buffer, options?: LiquidGlassOptions) => string
}

const nativeRequire = createRequire(import.meta.url)

let cachedAddon: LiquidGlassNativeModule | null | undefined

function resolveAddonPath(): string {
  if (app.isPackaged) {
    return join(process.resourcesPath, 'native', 'lumiere_liquid_glass.node')
  }
  return resolve(import.meta.dirname, '../../native/macos/build/lumiere_liquid_glass.node')
}

function loadLiquidGlassAddon(): LiquidGlassNativeModule | null {
  if (cachedAddon !== undefined) return cachedAddon
  if (process.platform !== 'darwin') {
    cachedAddon = null
    return null
  }
  const addonPath = resolveAddonPath()
  if (!existsSync(addonPath)) {
    cachedAddon = null
    return null
  }
  try {
    const loaded = nativeRequire(addonPath) as Partial<LiquidGlassNativeModule>
    cachedAddon =
      typeof loaded.applyLiquidGlass === 'function' ? (loaded as LiquidGlassNativeModule) : null
  } catch (error) {
    process.stderr.write(
      `${JSON.stringify({
        level: 'warn',
        event: 'macos-glass-addon-load-failed',
        error: error instanceof Error ? error.message : String(error),
      })}\n`,
    )
    cachedAddon = null
  }
  return cachedAddon
}

export function applyMacosWindowGlass(win: BrowserWindow): MacosGlassMode {
  if (process.platform !== 'darwin' || win.isDestroyed()) {
    return 'solid'
  }

  const addon = loadLiquidGlassAddon()
  if (addon) {
    try {
      const mode = addon.applyLiquidGlass(win.getNativeWindowHandle(), MACOS_LIQUID_GLASS_OPTIONS)
      if (mode === 'liquid-glass') {
        return 'liquid-glass'
      }
    } catch (error) {
      process.stderr.write(
        `${JSON.stringify({
          level: 'warn',
          event: 'macos-glass-apply-failed',
          error: error instanceof Error ? error.message : String(error),
        })}\n`,
      )
    }
  }

  try {
    win.setVibrancy('sidebar')
    return 'vibrancy'
  } catch {
    return 'solid'
  }
}
