import { spawn, type ChildProcessWithoutNullStreams } from 'node:child_process'
import { basename, dirname } from 'node:path'
import { createInterface, type Interface as ReadlineInterface } from 'node:readline'
import type {
  CaptureCommandResult,
  CaptureNotice,
  CaptureSurfaceSnapshot,
  ProductHdrStatus,
} from '../shared/capture-command'
import type {
  CaptureMode,
  DeliveryTarget,
  LumierePlatform,
  OutputDelivery,
} from '../shared/platform-contract'
import type { PersistedSettings } from './settings-store'

export type HostStatus = 'available' | 'unavailable'
export type HdrCaptureCapability = 'supported' | 'unvalidated' | 'unavailable'

export interface HostFailure {
  code: string
  message: string
  retryable?: boolean
}

export interface HostCapabilities {
  hostStatus: HostStatus
  captureModes: readonly CaptureMode[]
  hdrCapture: HdrCaptureCapability
  unavailableReason?: HostFailure
}

export type HostDeliveryResult =
  | { target: DeliveryTarget; status: 'success'; filePath?: string }
  | { target: DeliveryTarget; status: 'failed'; failure: HostFailure }

export type HostCaptureOutcome =
  | { status: 'cancelled' }
  | { status: 'failed'; failure: HostFailure }
  | {
      status: 'completed'
      sourceDynamicRange?: string
      outputProfile?: string
      deliveries: readonly HostDeliveryResult[]
    }

export interface CaptureRequestParams {
  delivery: OutputDelivery
  saveDirectory?: string
}

export interface CaptureHostTransport {
  isAlive(): boolean
  getCapabilities(): Promise<HostCapabilities>
  capture(
    requestId: string,
    mode: CaptureMode,
    params: CaptureRequestParams,
  ): Promise<HostCaptureOutcome>
  requestScreenCapturePermission?(): Promise<void>
  shutdown(): Promise<void>
}

interface PendingRequest {
  expectedVersion: number
  timer: NodeJS.Timeout
  resolve: (value: unknown) => void
  reject: (error: Error) => void
}

function isPlainRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value)
}

function decodeFailure(raw: unknown, fallbackCode: string, fallbackMessage: string): HostFailure {
  if (!isPlainRecord(raw)) {
    return { code: fallbackCode, message: fallbackMessage }
  }
  return {
    code: typeof raw.code === 'string' ? raw.code : fallbackCode,
    message: typeof raw.message === 'string' ? raw.message : fallbackMessage,
    retryable: typeof raw.retryable === 'boolean' ? raw.retryable : undefined,
  }
}

export function parseResponseEnvelope(
  line: string,
  expectedVersion: number,
  expectedId: string,
): { ok: true; result: unknown } | { ok: false; error: string } {
  let parsed: unknown
  try {
    parsed = JSON.parse(line)
  } catch {
    return { ok: false, error: 'Invalid Host JSON response' }
  }
  if (!isPlainRecord(parsed)) return { ok: false, error: 'Invalid Host response' }
  const keys = Object.keys(parsed)
  if (keys.length !== 3 || 'result' in parsed === 'error' in parsed) {
    return { ok: false, error: 'Invalid Host response envelope' }
  }
  if (parsed.id !== expectedId) {
    return { ok: false, error: 'Unknown Host response ID' }
  }
  if (parsed.version !== expectedVersion) {
    return { ok: false, error: 'Host response version mismatch' }
  }
  if ('error' in parsed) {
    const failure = parsed.error
    if (isPlainRecord(failure) && typeof failure.message === 'string') {
      return { ok: false, error: failure.message }
    }
    return { ok: false, error: 'Invalid Host error response' }
  }
  return { ok: true, result: parsed.result }
}

function decodeCapabilities(result: unknown): HostCapabilities {
  if (!isPlainRecord(result)) throw new Error('Invalid capabilities response')
  const hostStatus = result.hostStatus
  const hdrCapture = result.hdrCapture
  const rawModes = result.captureModes
  if (
    (hostStatus !== 'available' && hostStatus !== 'unavailable') ||
    (hdrCapture !== 'supported' && hdrCapture !== 'unvalidated' && hdrCapture !== 'unavailable') ||
    !Array.isArray(rawModes)
  ) {
    throw new Error('Invalid capabilities payload')
  }
  const captureModes = rawModes.filter(
    (mode): mode is CaptureMode => mode === 'region' || mode === 'display',
  )
  const unavailableReason = isPlainRecord(result.unavailableReason)
    ? decodeFailure(result.unavailableReason, 'host-unavailable', 'Capture host is unavailable')
    : undefined
  return { hostStatus, captureModes, hdrCapture, unavailableReason }
}

function decodeCaptureOutcome(result: unknown): HostCaptureOutcome {
  if (!isPlainRecord(result) || typeof result.status !== 'string') {
    throw new Error('Invalid capture outcome')
  }
  if (result.status === 'cancelled') {
    return { status: 'cancelled' }
  }
  if (result.status === 'failed') {
    const rawFailure = result.failure ?? result.error
    return {
      status: 'failed',
      failure: decodeFailure(rawFailure, 'unexpected-failure', 'Capture failed'),
    }
  }
  if (result.status === 'completed' && Array.isArray(result.deliveries)) {
    const deliveries: HostDeliveryResult[] = []
    for (const item of result.deliveries) {
      if (!isPlainRecord(item)) continue
      const target = item.target
      if (target !== 'clipboard' && target !== 'folder') continue
      if (item.status === 'success') {
        deliveries.push({
          target,
          status: 'success',
          filePath: typeof item.filePath === 'string' ? item.filePath : undefined,
        })
      } else if (item.status === 'failed') {
        const rawFailure = item.failure ?? item.error
        deliveries.push({
          target,
          status: 'failed',
          failure: decodeFailure(rawFailure, 'delivery-failed', 'Delivery failed'),
        })
      }
    }
    return { status: 'completed', deliveries }
  }
  throw new Error('Unexpected capture outcome shape')
}

export class JsonlHostClient implements CaptureHostTransport {
  private readonly executablePath: string
  private child: ChildProcessWithoutNullStreams | null = null
  private reader: ReadlineInterface | null = null
  private pending = new Map<string, PendingRequest>()
  private nextId = 1
  private alive = false

  public constructor(executablePath: string) {
    this.executablePath = executablePath
  }

  public isAlive(): boolean {
    return this.alive && this.child !== null
  }

  public async getCapabilities(): Promise<HostCapabilities> {
    const result = await this.sendRequest(
      `shell-${String(this.nextId++)}`,
      5,
      'getCapabilities',
      {},
    )
    return decodeCapabilities(result)
  }

  public async capture(
    requestId: string,
    mode: CaptureMode,
    params: CaptureRequestParams,
  ): Promise<HostCaptureOutcome> {
    const version = mode === 'region' ? 6 : 5
    const method = mode === 'region' ? 'captureRegion' : 'captureDisplay'
    const payload: Record<string, unknown> = { delivery: params.delivery }
    if (params.delivery !== 'clipboard' && params.saveDirectory) {
      payload.saveDirectory = params.saveDirectory
    }
    const result = await this.sendRequest(requestId, version, method, payload)
    return decodeCaptureOutcome(result)
  }

  public async requestScreenCapturePermission(): Promise<void> {
    await this.sendRequest(
      `shell-${String(this.nextId++)}`,
      5,
      'requestScreenCapturePermission',
      {},
    )
  }

  public async shutdown(): Promise<void> {
    this.alive = false
    const child = this.child
    this.child = null
    const reader = this.reader
    this.reader = null
    reader?.close()
    this.failAllPending('Native capture host stopped')
    if (!child) return

    try {
      child.stdin.end()
    } catch {
      // Ignore already-closed stdin.
    }

    await new Promise<void>((resolve) => {
      if (child.exitCode !== null || child.killed) {
        resolve()
        return
      }
      let settled = false
      const done = (): void => {
        if (settled) return
        settled = true
        clearTimeout(killTimer)
        clearTimeout(forceTimer)
        resolve()
      }
      const forceTimer = setTimeout(() => {
        try {
          child.kill('SIGKILL')
        } catch {
          // Ignore kill errors on exited process.
        }
        done()
      }, 14_000)
      const killTimer = setTimeout(() => {
        try {
          child.kill()
        } catch {
          done()
        }
      }, 12_000)
      child.once('exit', done)
      child.once('error', done)
    })
  }

  private ensureRunning(): ChildProcessWithoutNullStreams {
    if (this.alive && this.child) return this.child
    const child = spawn(this.executablePath, [], {
      stdio: ['pipe', 'pipe', 'pipe'],
      windowsHide: true,
    })
    this.child = child
    this.alive = true

    child.stderr.on('data', (chunk: Buffer) => {
      process.stderr.write(chunk)
    })

    const reader = createInterface({ input: child.stdout, crlfDelay: Infinity })
    this.reader = reader
    reader.on('line', (line) => {
      this.handleLine(line)
    })

    child.once('error', (error) => {
      this.alive = false
      if (this.child === child) this.child = null
      this.reader?.close()
      this.reader = null
      this.failAllPending(error.message)
    })

    child.once('exit', () => {
      this.alive = false
      this.child = null
      this.reader?.close()
      this.reader = null
      this.failAllPending('Native capture host exited')
    })

    return child
  }

  private handleLine(line: string): void {
    let parsed: unknown
    try {
      parsed = JSON.parse(line)
    } catch {
      void this.shutdown()
      return
    }
    if (!isPlainRecord(parsed) || typeof parsed.id !== 'string') {
      void this.shutdown()
      return
    }
    const entry = this.pending.get(parsed.id)
    if (!entry) {
      void this.shutdown()
      return
    }
    this.pending.delete(parsed.id)
    clearTimeout(entry.timer)

    const envelope = parseResponseEnvelope(line, entry.expectedVersion, parsed.id)
    if (!envelope.ok) {
      entry.reject(new Error(envelope.error))
      return
    }
    entry.resolve(envelope.result)
  }

  private sendRequest(
    id: string,
    version: number,
    method: string,
    params: Record<string, unknown>,
  ): Promise<unknown> {
    if (this.pending.has(id)) {
      return Promise.reject(new Error('Duplicate Host request ID'))
    }
    const child = this.ensureRunning()
    const timeoutMs = method === 'captureRegion' ? 310_000 : 15_000

    return new Promise((resolve, reject) => {
      const timer = setTimeout(() => {
        this.pending.delete(id)
        void this.shutdown()
        reject(new Error('Native capture host timed out'))
      }, timeoutMs)

      this.pending.set(id, { expectedVersion: version, timer, resolve, reject })

      const payload = `${JSON.stringify({ version, id, method, params })}\n`
      child.stdin.write(payload, 'utf8', (error) => {
        if (error) {
          this.pending.delete(id)
          clearTimeout(timer)
          void this.shutdown()
          reject(error)
        }
      })
    })
  }

  private failAllPending(reason: string): void {
    for (const [, entry] of this.pending) {
      clearTimeout(entry.timer)
      entry.reject(new Error(reason))
    }
    this.pending.clear()
  }
}

function makeNotice(
  tone: CaptureNotice['tone'],
  title: string,
  detail: string,
  recovery?: CaptureNotice['recovery'],
): CaptureNotice {
  return recovery ? { tone, title, detail, recovery } : { tone, title, detail }
}

function permissionNotice(): CaptureNotice {
  return makeNotice(
    'critical',
    'Screen Recording permission is required',
    'Allow Lumiere in System Settings → Privacy & Security → Screen & System Audio Recording, then restart Lumiere.',
    'permission',
  )
}

export function failedCaptureResult(notice: CaptureNotice): CaptureCommandResult {
  return { status: 'failed', feedback: notice.title, notice }
}

export function projectCaptureOutcome(outcome: HostCaptureOutcome): CaptureCommandResult {
  if (outcome.status === 'cancelled') {
    return { status: 'cancelled', feedback: 'Capture cancelled' }
  }
  if (outcome.status === 'failed') {
    switch (outcome.failure.code) {
      case 'permission-denied':
        return failedCaptureResult(permissionNotice())
      case 'capture-unavailable':
      case 'capture_unavailable':
        return failedCaptureResult(
          makeNotice(
            'caution',
            'Capture failed',
            'Display configuration changed. Try capturing again.',
          ),
        )
      case 'host-unavailable':
      case 'host_unavailable':
        return failedCaptureResult(
          makeNotice(
            'critical',
            'Capture service is unavailable',
            'Try again, or restart Lumiere if the issue persists.',
          ),
        )
      case 'delivery-unavailable':
      case 'delivery_unavailable':
      case 'delivery-failed':
      case 'delivery_failed':
        return failedCaptureResult(
          makeNotice(
            'caution',
            'Unable to output screenshot',
            'Check destination settings, then try again.',
            'output',
          ),
        )
      default:
        return failedCaptureResult(
          makeNotice(
            'critical',
            'Capture failed',
            'Try again. Restart Lumiere if the issue persists.',
          ),
        )
    }
  }

  const deliveries = outcome.deliveries
  const clipboardOk = deliveries.some(
    (item) => item.target === 'clipboard' && item.status === 'success',
  )
  const folderSuccess = deliveries.find(
    (item): item is Extract<HostDeliveryResult, { status: 'success' }> =>
      item.target === 'folder' && item.status === 'success' && typeof item.filePath === 'string',
  )
  const filePath = folderSuccess?.filePath
  const folderOk = filePath !== undefined

  if (deliveries.length > 0 && deliveries.every((item) => item.status === 'success')) {
    const folderName = filePath ? basename(dirname(filePath)) || 'Lumiere' : 'Lumiere'
    const feedback =
      clipboardOk && folderOk
        ? `Copied and saved to “${folderName}”`
        : clipboardOk
          ? 'Copied to clipboard'
          : `Saved to “${folderName}”`
    return filePath ? { status: 'success', feedback, filePath } : { status: 'success', feedback }
  }

  if (clipboardOk || folderOk) {
    const feedback = clipboardOk
      ? 'Copied to clipboard, but unable to save file'
      : 'Saved to file, but unable to copy to clipboard'
    const notice = makeNotice(
      'caution',
      feedback,
      clipboardOk
        ? 'Choose a writable folder to save captures.'
        : 'Your saved file is safe. Capture again to copy.',
      clipboardOk ? 'folder' : undefined,
    )
    return filePath
      ? { status: 'partial', feedback, notice, filePath }
      : { status: 'partial', feedback, notice }
  }

  return failedCaptureResult(
    makeNotice(
      'caution',
      'Unable to output screenshot',
      'Check destination settings, then try again.',
      'output',
    ),
  )
}

export function buildSurfaceSnapshot(
  capabilities: HostCapabilities | null,
  settings: PersistedSettings,
  platform: LumierePlatform = 'windows',
): CaptureSurfaceSnapshot {
  const hostAvailable = capabilities?.hostStatus === 'available'
  const captureModes = capabilities ? capabilities.captureModes : []
  const hdrStatus: ProductHdrStatus =
    capabilities?.hdrCapture === 'supported'
      ? 'ready'
      : capabilities?.hdrCapture === 'unvalidated'
        ? 'unvalidated'
        : 'unavailable'

  const label =
    settings.outputDelivery === 'both'
      ? 'Clipboard and folder'
      : settings.outputDelivery === 'folder'
        ? 'Folder'
        : 'Clipboard'

  const defaultLocation =
    platform === 'macos' ? '~/Pictures/Lumiere' : '%USERPROFILE%\\Pictures\\Lumiere'
  const location =
    settings.outputDelivery === 'clipboard'
      ? 'Ready for paste'
      : (settings.saveDirectory ?? defaultLocation)

  const snapshot: CaptureSurfaceSnapshot = {
    platform,
    hostAvailable,
    captureModes,
    hdrStatus,
    output: {
      delivery: settings.outputDelivery,
      label,
      location,
    },
  }

  if (!hostAvailable) {
    snapshot.blockingNotice =
      capabilities?.unavailableReason?.code === 'permission-denied'
        ? permissionNotice()
        : makeNotice(
            'critical',
            'Capture service is unavailable',
            'Try again, or restart Lumiere if the issue persists.',
          )
  } else if (settings.hdrStatusReminders && hdrStatus !== 'ready') {
    snapshot.advisoryNotice = makeNotice(
      'caution',
      hdrStatus === 'unvalidated'
        ? 'This display has not been verified'
        : 'HDR-aware capture is unavailable for this display',
      'The display under the pointer will use sRGB Visual Match.',
    )
  }

  return snapshot
}
