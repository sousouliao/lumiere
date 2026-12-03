import { describe, expect, it, vi } from 'vitest'
import type { CaptureSurfaceSnapshot } from '../../shared/capture-command'
import type { SettingsSnapshot } from '../../shared/settings-command'

vi.mock('electron', () => ({}))

import { buildTrayMenuSnapshot } from './tray-popup'

const baseSettings: SettingsSnapshot = {
  outputDelivery: 'both',
  availableOutputDeliveries: ['clipboard', 'folder', 'both'],
  saveDirectory: 'C:\\Pictures\\Lumiere',
  captureShortcuts: {
    region: { accelerator: 'Control+Shift+4', status: 'registered' },
    display: { accelerator: 'Command+Shift+5', status: 'unavailable' },
  },
  afterCaptureBehavior: 'do-nothing',
  hdrStatusReminders: true,
  hideMainWindowDuringCapture: true,
}

const baseSurface: CaptureSurfaceSnapshot = {
  platform: 'windows',
  hostAvailable: true,
  captureModes: ['region'],
  hdrStatus: 'ready',
  output: {
    delivery: 'both',
    label: 'Clipboard and folder',
    location: 'C:\\Pictures\\Lumiere',
  },
}

describe('tray-popup snapshot builder', () => {
  it('enables capture items only when host is available, idle, and mode is supported', () => {
    const idle = buildTrayMenuSnapshot(baseSurface, baseSettings, false, 0, 'windows')
    expect(idle.revision).toBe(1)
    expect(idle.region.enabled).toBe(true)
    expect(idle.display.enabled).toBe(false)

    const busy = buildTrayMenuSnapshot(baseSurface, baseSettings, true, 1, 'windows')
    expect(busy.region.enabled).toBe(false)

    const offline = buildTrayMenuSnapshot(
      { ...baseSurface, hostAvailable: false },
      baseSettings,
      false,
      2,
      'windows',
    )
    expect(offline.region.enabled).toBe(false)
  })

  it('displays only registered shortcuts formatted for the active platform', () => {
    const winMenu = buildTrayMenuSnapshot(baseSurface, baseSettings, false, 0, 'windows')
    expect(winMenu.region.shortcut).toBe('Ctrl+Shift+4')
    expect(winMenu.display.shortcut).toBe('')

    const macMenu = buildTrayMenuSnapshot(
      { ...baseSurface, platform: 'macos', captureModes: ['region', 'display'] },
      {
        ...baseSettings,
        captureShortcuts: {
          region: { accelerator: 'Command+Shift+4', status: 'registered' },
          display: { accelerator: 'Command+Shift+5', status: 'unavailable' },
        },
      },
      false,
      0,
      'macos',
    )
    expect(macMenu.region.shortcut).toBe('⌘⇧4')
    expect(macMenu.display.shortcut).toBe('')
  })
})
