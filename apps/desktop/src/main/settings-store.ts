import { mkdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs'
import { dirname, isAbsolute } from 'node:path'
import type { CaptureMode, OutputDelivery } from '../shared/platform-contract'
import {
  afterCaptureBehaviorOptions,
  outputDeliveryOptions,
  type AfterCaptureBehavior,
} from '../shared/settings-command'

export interface PersistedShortcuts {
  region: string | null
  display: string | null
}

export interface PersistedSettings {
  version: 6
  outputDelivery: OutputDelivery
  saveDirectory: string | null
  captureShortcuts: PersistedShortcuts
  afterCaptureBehavior: AfterCaptureBehavior
  hdrStatusReminders: boolean
  hideMainWindowDuringCapture: boolean
}

const MODIFIERS = ['Command', 'Control', 'Alt', 'Shift'] as const
const PRIMARY_MODIFIERS = new Set<string>(['Command', 'Control', 'Alt'])
const NAMED_KEYS = new Set<string>(['Down', 'Left', 'Right', 'Up', 'Space'])

const VERSION_KEYS: Record<number, readonly string[]> = {
  1: ['version', 'outputDelivery'],
  2: ['version', 'outputDelivery', 'captureShortcuts'],
  3: ['version', 'outputDelivery', 'captureShortcuts', 'afterCaptureBehavior'],
  4: [
    'version',
    'outputDelivery',
    'captureShortcuts',
    'afterCaptureBehavior',
    'hdrStatusReminders',
  ],
  5: [
    'version',
    'outputDelivery',
    'captureShortcuts',
    'afterCaptureBehavior',
    'hdrStatusReminders',
    'saveDirectory',
  ],
  6: [
    'version',
    'outputDelivery',
    'captureShortcuts',
    'afterCaptureBehavior',
    'hdrStatusReminders',
    'saveDirectory',
    'hideMainWindowDuringCapture',
  ],
}

export function defaultSettings(): PersistedSettings {
  return {
    version: 6,
    outputDelivery: 'both',
    saveDirectory: null,
    captureShortcuts: { region: null, display: null },
    afterCaptureBehavior: 'do-nothing',
    hdrStatusReminders: true,
    hideMainWindowDuringCapture: true,
  }
}

export function normalizeShortcut(value: string): string {
  if (value.length === 0 || value.length > 80) {
    throw new Error('Shortcut accelerator is unsupported.')
  }
  const parts = value.split('+')
  const key = parts.pop()
  if (!key || parts.length === 0) {
    throw new Error('Shortcut accelerator is unsupported.')
  }
  const isFunctionKey =
    key.startsWith('F') &&
    /^[1-9]\d?$/.test(key.slice(1)) &&
    Number(key.slice(1)) >= 1 &&
    Number(key.slice(1)) <= 24
  const supportedKey =
    (key.length === 1 && ((key >= 'A' && key <= 'Z') || (key >= '0' && key <= '9'))) ||
    NAMED_KEYS.has(key) ||
    isFunctionKey

  if (!supportedKey) {
    throw new Error('Shortcut accelerator is unsupported.')
  }

  const seen = new Set<string>()
  let hasPrimary = false
  for (const part of parts) {
    if (!(MODIFIERS as readonly string[]).includes(part) || seen.has(part)) {
      throw new Error('Shortcut accelerator is unsupported.')
    }
    seen.add(part)
    if (PRIMARY_MODIFIERS.has(part)) hasPrimary = true
  }
  if (!hasPrimary) {
    throw new Error('Shortcut accelerator is unsupported.')
  }

  const canonical = MODIFIERS.filter((mod) => seen.has(mod))
  return [...canonical, key].join('+')
}

function isPlainRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value)
}

function parseShortcutSlot(value: unknown): string | null {
  if (value === null) return null
  if (typeof value !== 'string') throw new Error('Invalid shortcut value')
  return normalizeShortcut(value)
}

function parseShortcuts(value: unknown): PersistedShortcuts {
  if (!isPlainRecord(value)) throw new Error('Invalid shortcuts object')
  const keys = Object.keys(value)
  if (keys.length !== 2 || !('region' in value) || !('display' in value)) {
    throw new Error('Invalid shortcuts shape')
  }
  return {
    region: parseShortcutSlot(value.region),
    display: parseShortcutSlot(value.display),
  }
}

function validateSaveDirectory(value: unknown): string | null {
  if (value === null) return null
  if (typeof value !== 'string' || value.length === 0 || !isAbsolute(value)) {
    throw new Error('Invalid save directory')
  }
  return value
}

export function parseSettings(raw: unknown): PersistedSettings {
  if (!isPlainRecord(raw)) throw new Error('Invalid settings')
  const version = raw.version
  if (typeof version !== 'number' || !Number.isInteger(version) || !(version in VERSION_KEYS)) {
    throw new Error('Unsupported settings version')
  }
  const expectedKeys = VERSION_KEYS[version]
  const actualKeys = Object.keys(raw)
  if (actualKeys.length !== expectedKeys.length || expectedKeys.some((key) => !(key in raw))) {
    throw new Error('Invalid settings shape')
  }

  const outputDelivery = raw.outputDelivery
  if (
    typeof outputDelivery !== 'string' ||
    !outputDeliveryOptions.includes(outputDelivery as OutputDelivery)
  ) {
    throw new Error('Invalid output delivery')
  }

  const captureShortcuts =
    version >= 2 ? parseShortcuts(raw.captureShortcuts) : { region: null, display: null }

  let afterCaptureBehavior: AfterCaptureBehavior = 'do-nothing'
  if (version >= 3) {
    const rawBehavior = raw.afterCaptureBehavior
    if (
      typeof rawBehavior !== 'string' ||
      !(afterCaptureBehaviorOptions as readonly string[]).includes(rawBehavior)
    ) {
      throw new Error('Invalid after-capture behavior')
    }
    afterCaptureBehavior = rawBehavior as AfterCaptureBehavior
  }

  let hdrStatusReminders = true
  if (version >= 4) {
    if (typeof raw.hdrStatusReminders !== 'boolean') {
      throw new Error('Invalid hdrStatusReminders')
    }
    hdrStatusReminders = raw.hdrStatusReminders
  }

  const saveDirectory = version >= 5 ? validateSaveDirectory(raw.saveDirectory) : null

  let hideMainWindowDuringCapture = true
  if (version >= 6) {
    if (typeof raw.hideMainWindowDuringCapture !== 'boolean') {
      throw new Error('Invalid hideMainWindowDuringCapture')
    }
    hideMainWindowDuringCapture = raw.hideMainWindowDuringCapture
  }

  return {
    version: 6,
    outputDelivery: outputDelivery as OutputDelivery,
    saveDirectory,
    captureShortcuts,
    afterCaptureBehavior,
    hdrStatusReminders,
    hideMainWindowDuringCapture,
  }
}

export function validateSettings(settings: PersistedSettings): void {
  validateSaveDirectory(settings.saveDirectory)
  for (const mode of ['region', 'display'] as const satisfies readonly CaptureMode[]) {
    const accelerator = settings.captureShortcuts[mode]
    if (accelerator !== null) normalizeShortcut(accelerator)
  }
}

export class SettingsStore {
  private readonly filePath: string
  private current: PersistedSettings

  public constructor(filePath: string) {
    this.filePath = filePath
    this.current = SettingsStore.loadFromDisk(filePath)
  }

  public get(): PersistedSettings {
    return {
      ...this.current,
      captureShortcuts: { ...this.current.captureShortcuts },
    }
  }

  public save(next: PersistedSettings): PersistedSettings {
    validateSettings(next)
    const normalized: PersistedSettings = {
      ...next,
      version: 6,
      captureShortcuts: {
        region: next.captureShortcuts.region
          ? normalizeShortcut(next.captureShortcuts.region)
          : null,
        display: next.captureShortcuts.display
          ? normalizeShortcut(next.captureShortcuts.display)
          : null,
      },
    }
    const dir = dirname(this.filePath)
    mkdirSync(dir, { recursive: true })
    const tempPath = `${this.filePath}.tmp`
    writeFileSync(tempPath, `${JSON.stringify(normalized, null, 2)}\n`, 'utf8')
    renameSync(tempPath, this.filePath)
    this.current = normalized
    return this.get()
  }

  private static loadFromDisk(filePath: string): PersistedSettings {
    try {
      const content = readFileSync(filePath, 'utf8')
      const parsed: unknown = JSON.parse(content)
      return parseSettings(parsed)
    } catch {
      return defaultSettings()
    }
  }
}
