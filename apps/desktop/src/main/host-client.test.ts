import { describe, expect, it } from 'vitest'
import { buildSurfaceSnapshot, parseResponseEnvelope, projectCaptureOutcome } from './host-client'
import { defaultSettings } from './settings-store'

describe('host-client protocol and projection', () => {
  it('validates response envelopes and rejects protocol drift', () => {
    expect(
      parseResponseEnvelope('{"version":6,"id":"one","result":{"status":"cancelled"}}', 6, 'one'),
    ).toEqual({ ok: true, result: { status: 'cancelled' } })

    expect(parseResponseEnvelope('{"version":5,"id":"one","result":{}}', 6, 'one').ok).toBe(false)
    expect(parseResponseEnvelope('{"version":6,"id":"other","result":{}}', 6, 'one').ok).toBe(false)
    expect(
      parseResponseEnvelope('{"version":6,"id":"one","result":{},"error":{}}', 6, 'one').ok,
    ).toBe(false)
  })

  it('projects clipboard success without claiming HDR preservation', () => {
    const result = projectCaptureOutcome({
      status: 'completed',
      deliveries: [{ target: 'clipboard', status: 'success' }],
    })
    expect(result).toEqual({
      status: 'success',
      feedback: 'Copied to clipboard',
    })
  })

  it('projects partial delivery with folder recovery', () => {
    const result = projectCaptureOutcome({
      status: 'completed',
      deliveries: [
        { target: 'clipboard', status: 'success' },
        {
          target: 'folder',
          status: 'failed',
          failure: { code: 'delivery-failed', message: 'raw native error' },
        },
      ],
    })
    expect(result.status).toBe('partial')
    if (result.status === 'partial') {
      expect(result.notice.recovery).toBe('folder')
      expect(result.filePath).toBeUndefined()
    }
  })

  it('projects partial clipboard failure while preserving saved filePath', () => {
    const filePath = '/tmp/Lumiere/capture.png'
    const result = projectCaptureOutcome({
      status: 'completed',
      deliveries: [
        {
          target: 'clipboard',
          status: 'failed',
          failure: { code: 'delivery-failed', message: 'raw clipboard error' },
        },
        { target: 'folder', status: 'success', filePath },
      ],
    })
    expect(result.status).toBe('partial')
    if (result.status === 'partial') {
      expect(result.filePath).toBe(filePath)
      expect(result.notice.recovery).toBeUndefined()
    }
  })

  it('projects failures, macOS permission denial, and cancellations without leaking diagnostics', () => {
    const failed = projectCaptureOutcome({
      status: 'failed',
      failure: { code: 'host-unavailable', message: 'raw native error' },
    })
    expect(failed.status).toBe('failed')
    expect(JSON.stringify(failed)).not.toContain('raw native error')

    const denied = projectCaptureOutcome({
      status: 'failed',
      failure: { code: 'permission-denied', message: 'Screen Recording denied' },
    })
    expect(denied.status).toBe('failed')
    if (denied.status === 'failed') {
      expect(denied.notice.recovery).toBe('permission')
    }

    expect(projectCaptureOutcome({ status: 'cancelled' })).toEqual({
      status: 'cancelled',
      feedback: 'Capture cancelled',
    })
  })

  it('builds surface snapshot notices for Windows and macOS permission state', () => {
    const settings = defaultSettings()
    const unavailable = buildSurfaceSnapshot(null, settings, 'windows')
    expect(unavailable.platform).toBe('windows')
    expect(unavailable.hostAvailable).toBe(false)
    expect(unavailable.blockingNotice?.tone).toBe('critical')

    const macDenied = buildSurfaceSnapshot(
      {
        hostStatus: 'unavailable',
        captureModes: [],
        hdrCapture: 'unavailable',
        unavailableReason: { code: 'permission-denied', message: 'Denied' },
      },
      settings,
      'macos',
    )
    expect(macDenied.platform).toBe('macos')
    expect(macDenied.output.location).toBe('~/Pictures/Lumiere')
    expect(macDenied.blockingNotice?.recovery).toBe('permission')

    const unvalidated = buildSurfaceSnapshot(
      { hostStatus: 'available', captureModes: ['region', 'display'], hdrCapture: 'unvalidated' },
      settings,
      'macos',
    )
    expect(unvalidated.hostAvailable).toBe(true)
    expect(unvalidated.hdrStatus).toBe('unvalidated')
    expect(unvalidated.advisoryNotice?.tone).toBe('caution')
  })
})
