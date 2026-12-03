import { describe, expect, it, vi } from 'vitest'

vi.mock('electron', () => ({}))

import { isDarkSystemTrayTheme, tintTrayBitmap } from './tray-manager'

describe('tray-manager theme and bitmap helpers', () => {
  it('follows Windows system integrated UI theme independently of app theme', () => {
    expect(
      isDarkSystemTrayTheme({
        shouldUseDarkColors: false,
        shouldUseDarkColorsForSystemIntegratedUI: true,
      }),
    ).toBe(true)

    expect(
      isDarkSystemTrayTheme({
        shouldUseDarkColors: true,
        shouldUseDarkColorsForSystemIntegratedUI: false,
      }),
    ).toBe(false)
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
