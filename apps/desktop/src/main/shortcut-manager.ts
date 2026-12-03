import { globalShortcut } from 'electron'
import type { CaptureMode } from '../shared/platform-contract'
import { normalizeShortcut, type PersistedShortcuts } from './settings-store'

export type ShortcutTriggerHandler = (mode: CaptureMode) => void

export class ShortcutManager {
  private readonly registered: PersistedShortcuts = { region: null, display: null }
  private recording = false
  private readonly onTrigger: ShortcutTriggerHandler

  public constructor(onTrigger: ShortcutTriggerHandler) {
    this.onTrigger = onTrigger
  }

  public getRegistered(): PersistedShortcuts {
    return { ...this.registered }
  }

  public isRecording(): boolean {
    return this.recording
  }

  public initialize(configured: PersistedShortcuts): void {
    for (const mode of ['region', 'display'] as const) {
      const value = configured[mode]
      if (!value) continue
      try {
        const canonical = normalizeShortcut(value)
        if (this.registerOne(mode, canonical)) {
          this.registered[mode] = canonical
        }
      } catch {
        this.registered[mode] = null
      }
    }
  }

  public applyChange(
    mode: CaptureMode,
    nextAccelerator: string | null,
    configured: PersistedShortcuts,
    persist: (next: PersistedShortcuts) => void,
  ): { ok: true } | { ok: false; message: string } {
    let canonical: string | null = null
    if (nextAccelerator !== null) {
      try {
        canonical = normalizeShortcut(nextAccelerator)
      } catch (error) {
        return {
          ok: false,
          message: error instanceof Error ? error.message : 'Shortcut accelerator is unsupported.',
        }
      }
    }

    const otherMode: CaptureMode = mode === 'region' ? 'display' : 'region'
    if (canonical !== null && configured[otherMode] === canonical) {
      return { ok: false, message: 'That shortcut is already used by Lumiere.' }
    }

    const oldRegistered = this.registered[mode]
    if (oldRegistered === canonical && configured[mode] === canonical) {
      return { ok: true }
    }

    if (canonical !== null && !this.registerOne(mode, canonical)) {
      return { ok: false, message: 'That shortcut is already used by another app.' }
    }

    const nextShortcuts: PersistedShortcuts = { ...configured, [mode]: canonical }
    try {
      persist(nextShortcuts)
    } catch (error) {
      if (canonical !== null) globalShortcut.unregister(canonical)
      return {
        ok: false,
        message: error instanceof Error ? error.message : 'Unable to save shortcut settings.',
      }
    }

    if (oldRegistered !== null) {
      globalShortcut.unregister(oldRegistered)
    }
    if (this.recording && canonical !== null) {
      globalShortcut.unregister(canonical)
    }
    this.registered[mode] = canonical
    return { ok: true }
  }

  public setRecording(recording: boolean, configured: PersistedShortcuts): void {
    if (this.recording === recording) return
    this.recording = recording
    if (recording) {
      for (const mode of ['region', 'display'] as const) {
        const value = this.registered[mode]
        if (value !== null) globalShortcut.unregister(value)
      }
      return
    }
    for (const mode of ['region', 'display'] as const) {
      const value = configured[mode]
      this.registered[mode] = value !== null && this.registerOne(mode, value) ? value : null
    }
  }

  public unregisterAll(): void {
    globalShortcut.unregisterAll()
    this.registered.region = null
    this.registered.display = null
  }

  private registerOne(mode: CaptureMode, accelerator: string): boolean {
    try {
      return globalShortcut.register(accelerator, () => {
        if (!this.recording) {
          this.onTrigger(mode)
        }
      })
    } catch {
      return false
    }
  }
}
