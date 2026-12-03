import { describe, expect, it, vi } from 'vitest'

vi.mock('electron', () => ({}))

import {
  isDarkSystemTrayTheme,
  parseWindowsSystemUsesLightTheme,
  tintTrayBitmap,
} from './tray-manager'

describe('tray-manager theme and bitmap helpers', () => {
  it('parses Windows SystemUsesLightTheme registry output', () => {
    const darkOutput = [
      'HKEY_CURRENT_USER\\Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize',
      '    SystemUsesLightTheme    REG_DWORD    0x0',
    ].join('\r\n')
    const lightOutput = [
      'HKEY_CURRENT_USER\\Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize',
      '    SystemUsesLightTheme    REG_DWORD    0x1',
    ].join('\r\n')

    expect(parseWindowsSystemUsesLightTheme(darkOutput)).toBe(true)
    expect(parseWindowsSystemUsesLightTheme(lightOutput)).toBe(false)
    expect(parseWindowsSystemUsesLightTheme('ERROR: The system was unable to find the key.')).toBe(
      null,
    )
  })

  it('prefers explicit Windows taskbar registry theme over Electron nativeTheme', () => {
    expect(
      isDarkSystemTrayTheme(
        {
          shouldUseDarkColors: false,
          shouldUseDarkColorsForSystemIntegratedUI: false,
        },
        true,
      ),
    ).toBe(true)

    expect(
      isDarkSystemTrayTheme(
        {
          shouldUseDarkColors: true,
          shouldUseDarkColorsForSystemIntegratedUI: true,
        },
        false,
      ),
    ).toBe(false)

    expect(
      isDarkSystemTrayTheme(
        {
          shouldUseDarkColors: false,
          shouldUseDarkColorsForSystemIntegratedUI: true,
        },
        null,
      ),
    ).toBe(true)
  })

  it('tints tray bitmap using premultiplied BGRA channels', () => {
    const source = Buffer.from([
      // Fully transparent pixel
      90, 102, 232, 0,
      // Half-transparent edge pixel
      90, 102, 232, 128,
      // Fully opaque silhouette pixel
      90, 102, 232, 255,
    ])

    const darkTray = tintTrayBitmap(source, true)
    expect(Array.from(darkTray)).toEqual([0, 0, 0, 0, 128, 128, 128, 128, 255, 255, 255, 255])

    const lightTray = tintTrayBitmap(source, false)
    expect(Array.from(lightTray)).toEqual([0, 0, 0, 0, 14, 15, 16, 128, 27, 29, 31, 255])
  })
})
