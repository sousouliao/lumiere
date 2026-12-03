import { mkdtempSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { afterEach, describe, expect, it } from 'vitest'
import { defaultSettings, normalizeShortcut, parseSettings, SettingsStore } from './settings-store'

describe('settings-store', () => {
  const tempDirs: string[] = []

  afterEach(() => {
    for (const dir of tempDirs.splice(0)) {
      rmSync(dir, { recursive: true, force: true })
    }
  })

  it('migrates v1 through v5 settings to v6 and rejects unknown fields', () => {
    for (let version = 1; version <= 5; version += 1) {
      const raw: Record<string, unknown> = { version, outputDelivery: 'folder' }
      if (version >= 2) {
        raw.captureShortcuts = { region: 'Shift+Control+R', display: null }
      }
      if (version >= 3) {
        raw.afterCaptureBehavior = 'show-in-folder'
      }
      if (version >= 4) {
        raw.hdrStatusReminders = false
      }
      if (version >= 5) {
        raw.saveDirectory = join(tmpdir(), 'Lumiere-Screenshots')
      }

      const parsed = parseSettings(raw)
      expect(parsed.version).toBe(6)
      expect(parsed.outputDelivery).toBe('folder')
      expect(parsed.hideMainWindowDuringCapture).toBe(true)
      expect(parsed.hdrStatusReminders).toBe(version < 4)
      expect(parsed.afterCaptureBehavior).toBe(version >= 3 ? 'show-in-folder' : 'do-nothing')
      if (version >= 2) {
        expect(parsed.captureShortcuts.region).toBe('Control+Shift+R')
      }
      expect(parsed.saveDirectory).toBe(version >= 5 ? join(tmpdir(), 'Lumiere-Screenshots') : null)

      expect(() => parseSettings({ ...raw, unexpected: true })).toThrow()
    }
  })

  it('normalizes canonical Electron shortcuts and rejects invalid accelerators', () => {
    expect(normalizeShortcut('Shift+Control+R')).toBe('Control+Shift+R')
    expect(normalizeShortcut('Alt+Shift+F12')).toBe('Alt+Shift+F12')
    for (const invalid of ['R', 'Shift+R', 'Control+Control+R', 'Alt+F01', 'Control+Delete']) {
      expect(() => normalizeShortcut(invalid)).toThrow()
    }
  })

  it('round-trips hideMainWindowDuringCapture and requires a boolean', () => {
    expect(defaultSettings().hideMainWindowDuringCapture).toBe(true)
    const dir = mkdtempSync(join(tmpdir(), 'lumiere-settings-'))
    tempDirs.push(dir)
    const filePath = join(dir, 'settings.json')

    for (const enabled of [false, true]) {
      const store = new SettingsStore(filePath)
      const next = store.get()
      next.hideMainWindowDuringCapture = enabled
      store.save(next)

      const reloaded = new SettingsStore(filePath)
      expect(reloaded.get().hideMainWindowDuringCapture).toBe(enabled)

      for (const invalid of [null, 'false', 0]) {
        expect(() => parseSettings({ ...next, hideMainWindowDuringCapture: invalid })).toThrow()
      }
    }
  })
})
