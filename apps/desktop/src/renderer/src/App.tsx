import {
  ChevronLeft,
  ChevronRight,
  Image,
  Info,
  Monitor,
  Scan,
  SlidersHorizontal,
} from 'lucide-react'
import { useCallback, useEffect, useRef, useState } from 'react'
import { Button } from '@/components/motion/button/base'
import type { AutostartSnapshot } from '../../shared/autostart-command'
import type {
  CaptureActivity,
  CaptureCommandResult,
  CaptureCompletion,
  CaptureNotice,
  CaptureSurfaceSnapshot,
} from '../../shared/capture-command'
import type { OutputDelivery } from '../../shared/platform-contract'
import type { AfterCaptureBehavior, SettingsSnapshot } from '../../shared/settings-command'
import {
  formatShortcutAccelerator,
  type CaptureMode,
  type ShortcutUpdate,
} from '../../shared/shortcut-command'
import { CAPTURE_LOAD_FAILURE, resolveCaptureNotices } from './capture-notices'
import { observeSnapshot } from './observe-snapshot'
import { RecoveryActions } from './RecoveryActions'
import { SettingsView, type SettingsSection, type UpdateViewState } from './SettingsView'

type PanelSection = 'capture' | SettingsSection

const SECTION_TITLES: Record<PanelSection, string> = {
  capture: 'Capture',
  output: 'Output',
  workflow: 'Workflow',
  system: 'System',
}

export function App(): React.JSX.Element {
  return <ApplicationSurface />
}

function ApplicationSurface(): React.JSX.Element {
  const platform = window.lumierePlatform.platform
  const [section, setSection] = useState<PanelSection>(() =>
    new URLSearchParams(window.location.search).get('view') === 'settings' ? 'output' : 'capture',
  )
  const [activity, setActivity] = useState<CaptureActivity>({
    activeMode: null,
    lastCompletion: null,
  })
  const [captureResult, setCaptureResult] = useState<CaptureCommandResult | null>(null)
  const [surfaceSnapshot, setSurfaceSnapshot] = useState<CaptureSurfaceSnapshot | null>(null)
  const [surfaceLoadFailed, setSurfaceLoadFailed] = useState(false)
  const [detailsOpen, setDetailsOpen] = useState(false)
  const [interactionHint, setInteractionHint] = useState<string | null>(null)

  const [settingsSnapshot, setSettingsSnapshot] = useState<SettingsSnapshot | null>(null)
  const [isSaving, setIsSaving] = useState(false)
  const [savingShortcut, setSavingShortcut] = useState<CaptureMode | null>(null)
  const [settingsError, setSettingsError] = useState<string | null>(null)
  const [updateState, setUpdateState] = useState<UpdateViewState>({ status: 'loading' })
  const [autostart, setAutostart] = useState<AutostartSnapshot | null>(null)
  const [autostartSaving, setAutostartSaving] = useState(false)
  const [autostartError, setAutostartError] = useState<string | null>(null)

  const autostartRequest = useRef(0)
  const autostartWriting = useRef(false)
  const recordingShortcut = useRef(false)
  const statusSummaryRef = useRef<HTMLButtonElement>(null)

  const refreshAutostart = useCallback(async (): Promise<void> => {
    if (autostartWriting.current) return
    const request = ++autostartRequest.current
    try {
      const next = await window.lumierePlatform.getAutostartSnapshot()
      if (request === autostartRequest.current) {
        setAutostart(next)
        setAutostartError(null)
      }
    } catch {
      if (request === autostartRequest.current) {
        setAutostart({
          status: 'unavailable',
          message: 'Unable to read launch at login. Try again.',
        })
      }
    }
  }, [])

  useEffect(() => {
    const stopSettingsListening = window.lumierePlatform.onShowSettingsRequested(() => {
      setDetailsOpen(false)
      setSection('output')
    })
    const stopCaptureViewListening = window.lumierePlatform.onShowCaptureRequested(() => {
      setSection('capture')
    })
    const stopCaptureListening = observeSnapshot({
      read: () => window.lumierePlatform.getCaptureActivity(),
      subscribe: (listener) => window.lumierePlatform.onCaptureActivityChanged(listener),
      onSnapshot: (next, source) => {
        setActivity(next)
        if (source === 'initial') return
        setCaptureResult(null)
        if (
          next.lastCompletion?.result.status === 'failed' ||
          next.lastCompletion?.result.status === 'partial'
        ) {
          setSection('capture')
        }
      },
    })
    const stopSurfaceListening = observeSnapshot({
      read: () => window.lumierePlatform.getCaptureSurfaceSnapshot(),
      subscribe: (listener) => window.lumierePlatform.onCaptureSurfaceChanged(listener),
      onSnapshot: (snapshot, source) => {
        setSurfaceSnapshot(snapshot)
        setSurfaceLoadFailed(false)
        if (source === 'event') setCaptureResult(null)
      },
      onError: () => {
        setSurfaceLoadFailed(true)
      },
    })
    const stopSettingsSnapshot = observeSnapshot({
      read: () => window.lumierePlatform.getSettingsSnapshot(),
      subscribe: (listener) => window.lumierePlatform.onSettingsChanged(listener),
      onSnapshot: setSettingsSnapshot,
      onError: () => {
        setSettingsError('Settings could not be loaded. Restart Lumiere and try again.')
      },
    })
    const stopUpdateListening = observeSnapshot({
      read: () => window.lumierePlatform.getUpdateSnapshot(),
      subscribe: (listener) => window.lumierePlatform.onUpdateChanged(listener),
      onSnapshot: (next) => {
        setUpdateState({ status: 'idle', ...next })
      },
    })
    return () => {
      stopSettingsListening()
      stopCaptureListening()
      stopCaptureViewListening()
      stopSurfaceListening()
      stopSettingsSnapshot()
      stopUpdateListening()
    }
  }, [])

  useEffect(() => {
    const requests = autostartRequest
    const refresh = (): void => {
      void refreshAutostart()
    }
    refresh()
    window.addEventListener('focus', refresh)
    return () => {
      window.removeEventListener('focus', refresh)
      ++requests.current
    }
  }, [refreshAutostart])

  const closeDetails = useCallback((): void => {
    setDetailsOpen(false)
    requestAnimationFrame(() => statusSummaryRef.current?.focus())
  }, [])

  useEffect(() => {
    const handleKeyDown = (event: KeyboardEvent): void => {
      if (recordingShortcut.current) return
      if (event.key === ',' && (platform === 'macos' ? event.metaKey : event.ctrlKey)) {
        event.preventDefault()
        setDetailsOpen(false)
        setSection('output')
        return
      }
      if (event.key === 'Escape' && detailsOpen) {
        event.preventDefault()
        closeDetails()
      }
    }
    window.addEventListener('keydown', handleKeyDown)
    return () => {
      window.removeEventListener('keydown', handleKeyDown)
    }
  }, [closeDetails, detailsOpen, platform])

  const captureDisplay = async (): Promise<void> => {
    setCaptureResult(null)
    setInteractionHint(null)
    try {
      await window.lumierePlatform.captureDisplay()
    } catch {
      setCaptureResult({
        status: 'failed',
        feedback: CAPTURE_LOAD_FAILURE.title,
        notice: CAPTURE_LOAD_FAILURE,
      })
    }
  }

  const captureRegion = async (): Promise<void> => {
    setCaptureResult(null)
    setInteractionHint(null)
    try {
      await window.lumierePlatform.captureRegion()
    } catch {
      setCaptureResult({
        status: 'failed',
        feedback: CAPTURE_LOAD_FAILURE.title,
        notice: CAPTURE_LOAD_FAILURE,
      })
    }
  }

  const setAutostartEnabled = async (enabled: boolean): Promise<void> => {
    if (autostartWriting.current) return
    autostartWriting.current = true
    const request = ++autostartRequest.current
    setAutostartSaving(true)
    setAutostartError(null)
    try {
      const next = await window.lumierePlatform.setAutostartEnabled(enabled)
      if (request === autostartRequest.current) setAutostart(next)
    } catch {
      if (request === autostartRequest.current) {
        setAutostartError(
          platform === 'macos'
            ? 'Unable to update launch at login. Try again or check Login Items in System Settings.'
            : 'Unable to update launch at login. Try again or check Windows Startup Apps.',
        )
      }
      try {
        const next = await window.lumierePlatform.getAutostartSnapshot()
        if (request === autostartRequest.current) setAutostart(next)
      } catch {
        if (request === autostartRequest.current) {
          setAutostart({
            status: 'unavailable',
            message: 'Unable to read launch at login. Try again.',
          })
        }
      }
    } finally {
      autostartWriting.current = false
      if (request === autostartRequest.current) setAutostartSaving(false)
    }
  }

  const openStartupSettings = async (): Promise<void> => {
    setAutostartError(null)
    try {
      await window.lumierePlatform.openStartupSettings()
    } catch {
      setAutostartError('Open Windows Settings → Apps → Startup to enable Lumiere.')
    }
  }

  const performWindowsUpdate = async (action: 'download' | 'install'): Promise<void> => {
    try {
      const next =
        action === 'download'
          ? await window.lumierePlatform.downloadUpdate()
          : await window.lumierePlatform.installUpdate()
      setUpdateState({ status: 'idle', ...next })
    } catch {
      setSettingsError('Unable to complete update. Please try again.')
    }
  }

  const checkForUpdates = async (): Promise<void> => {
    if (updateState.status === 'loading') return
    const { currentVersion } = updateState
    setUpdateState({ status: 'checking', currentVersion, windowsUpdate: { status: 'checking' } })
    setSettingsError(null)
    try {
      setUpdateState(await window.lumierePlatform.checkForUpdates())
    } catch {
      setUpdateState({
        status: 'failed',
        currentVersion,
        windowsUpdate: { status: 'failed', message: 'Unable to check for updates', retry: 'check' },
      })
    }
  }

  const setOutputDelivery = async (delivery: OutputDelivery): Promise<void> => {
    setIsSaving(true)
    setSettingsError(null)
    try {
      setSettingsSnapshot(await window.lumierePlatform.setOutputDelivery(delivery))
    } catch {
      setSettingsError('Unable to save output destination. Please try again.')
    } finally {
      setIsSaving(false)
    }
  }

  const chooseSaveDirectory = async (): Promise<void> => {
    setIsSaving(true)
    setSettingsError(null)
    try {
      setSettingsSnapshot(await window.lumierePlatform.chooseSaveDirectory())
    } catch {
      setSettingsError('Unable to change save folder. Please try again.')
    } finally {
      setIsSaving(false)
    }
  }

  const setAfterCaptureBehavior = async (behavior: AfterCaptureBehavior): Promise<void> => {
    setIsSaving(true)
    setSettingsError(null)
    try {
      setSettingsSnapshot(await window.lumierePlatform.setAfterCaptureBehavior(behavior))
    } catch {
      setSettingsError('Unable to save after-capture behavior. Please try again.')
    } finally {
      setIsSaving(false)
    }
  }

  const setHideMainWindowDuringCapture = async (enabled: boolean): Promise<void> => {
    setIsSaving(true)
    setSettingsError(null)
    try {
      setSettingsSnapshot(await window.lumierePlatform.setHideMainWindowDuringCapture(enabled))
    } catch {
      setSettingsError('Unable to save window hiding preference. Please try again.')
    } finally {
      setIsSaving(false)
    }
  }

  const setHdrStatusReminders = async (enabled: boolean): Promise<void> => {
    setIsSaving(true)
    setSettingsError(null)
    try {
      setSettingsSnapshot(await window.lumierePlatform.setHdrStatusReminders(enabled))
    } catch {
      setSettingsError('Unable to save HDR display alerts. Please try again.')
    } finally {
      setIsSaving(false)
    }
  }

  const setCaptureShortcut = async (update: ShortcutUpdate): Promise<void> => {
    setSavingShortcut(update.mode)
    setSettingsError(null)
    try {
      const result = await window.lumierePlatform.setCaptureShortcut(update)
      if (result.status === 'failed') {
        setSettingsError(result.message)
      } else {
        setSettingsSnapshot(result.snapshot)
      }
    } catch {
      setSettingsError('Unable to save shortcut. Please try again.')
    } finally {
      setSavingShortcut(null)
    }
  }

  const result = captureResult ?? activity.lastCompletion?.result ?? null
  const capturingMode = activity.activeMode
  const resolvedNotices = resolveCaptureNotices({
    loadFailed: surfaceLoadFailed,
    result,
    snapshot: surfaceSnapshot,
  })
  const { activeNotice, blockingNotice, detailNotice } = resolvedNotices
  const resultCompletion =
    activity.lastCompletion?.result === result ? activity.lastCompletion : null
  const completionNotice =
    resultCompletion?.result.status === 'failed' || resultCompletion?.result.status === 'partial'
      ? resultCompletion.result.notice
      : undefined
  const detailCompletion = detailNotice === completionNotice ? resultCompletion : null
  const captureBlocked = blockingNotice !== undefined
  const supportsRegionCapture =
    surfaceSnapshot?.hostAvailable === true && surfaceSnapshot.captureModes.includes('region')
  const supportsDisplayCapture =
    surfaceSnapshot?.hostAvailable === true && surfaceSnapshot.captureModes.includes('display')

  const regionShortcutLabel = settingsSnapshot?.captureShortcuts.region.accelerator
    ? formatShortcutAccelerator(settingsSnapshot.captureShortcuts.region.accelerator, platform)
    : null
  const displayShortcutLabel = settingsSnapshot?.captureShortcuts.display.accelerator
    ? formatShortcutAccelerator(settingsSnapshot.captureShortcuts.display.accelerator, platform)
    : null

  const selectSection = (next: PanelSection): void => {
    setDetailsOpen(false)
    setSection(next)
    if (next === 'system') {
      void refreshAutostart()
    }
  }

  const statusText = statusMessage({
    activeNotice,
    captureBlocked,
    interactionHint,
    capturingMode,
    result,
    snapshot: surfaceSnapshot,
  })
  const tone = statusTone(surfaceSnapshot, activeNotice)

  return (
    <main className={`app-shell app-shell--${platform}`}>
      <aside className="app-sidebar" aria-label="Lumiere navigation">
        <div className="sidebar-drag-spacer">
          {platform === 'windows' ? <span className="sidebar-brand">Lumiere</span> : null}
        </div>

        <nav className="sidebar-nav" aria-label="Sections">
          <button
            type="button"
            className="sidebar-item"
            aria-current={section === 'capture' ? 'page' : undefined}
            onClick={() => {
              selectSection('capture')
            }}
          >
            <Scan aria-hidden="true" size={15} strokeWidth={1.7} />
            <span>Capture</span>
          </button>

          <div className="sidebar-divider" role="separator" />

          <button
            type="button"
            className="sidebar-item"
            aria-current={section === 'output' ? 'page' : undefined}
            onClick={() => {
              selectSection('output')
            }}
          >
            <Image aria-hidden="true" size={15} strokeWidth={1.7} />
            <span>Output</span>
          </button>

          <button
            type="button"
            className="sidebar-item"
            aria-current={section === 'workflow' ? 'page' : undefined}
            onClick={() => {
              selectSection('workflow')
            }}
          >
            <SlidersHorizontal aria-hidden="true" size={15} strokeWidth={1.7} />
            <span>Workflow</span>
          </button>

          <button
            type="button"
            className="sidebar-item"
            aria-current={section === 'system' ? 'page' : undefined}
            onClick={() => {
              selectSection('system')
            }}
          >
            <Info aria-hidden="true" size={15} strokeWidth={1.7} />
            <span>System</span>
          </button>
        </nav>

        <footer className="sidebar-footer">
          {detailNotice ? (
            <button
              ref={statusSummaryRef}
              type="button"
              className="sidebar-status sidebar-status--interactive"
              aria-expanded={detailsOpen}
              onClick={() => {
                setSection('capture')
                setDetailsOpen(true)
              }}
            >
              <span className={`status-dot status-dot--${tone}`} />
              <span className="sidebar-status-text" aria-live="polite" title={statusText}>
                {statusText}
              </span>
              <ChevronRight aria-hidden="true" size={13} strokeWidth={1.7} />
            </button>
          ) : (
            <div className="sidebar-status">
              <span className={`status-dot status-dot--${tone}`} />
              <span className="sidebar-status-text" aria-live="polite" title={statusText}>
                {statusText}
              </span>
            </div>
          )}
        </footer>
      </aside>

      <section className="app-stage" aria-label={SECTION_TITLES[section]}>
        <header className="stage-header">
          <h1 className="stage-title">{SECTION_TITLES[section]}</h1>
        </header>

        <div className="stage-body">
          {section === 'capture' ? (
            <CaptureStage
              snapshot={surfaceSnapshot}
              blockingNotice={blockingNotice}
              detailNotice={detailNotice}
              detailsOpen={detailsOpen}
              completionNotice={completionNotice}
              resultCompletion={resultCompletion}
              detailCompletion={detailCompletion}
              capturingMode={capturingMode}
              captureBlocked={captureBlocked}
              supportsRegionCapture={supportsRegionCapture}
              supportsDisplayCapture={supportsDisplayCapture}
              regionShortcutLabel={regionShortcutLabel}
              displayShortcutLabel={displayShortcutLabel}
              onCaptureRegion={() => void captureRegion()}
              onCaptureDisplay={() => void captureDisplay()}
              onInteractionHint={setInteractionHint}
              onCloseDetails={closeDetails}
              onOpenOutput={() => {
                selectSection('output')
              }}
              onOpenWorkflow={() => {
                selectSection('workflow')
              }}
            />
          ) : (
            <SettingsView
              section={section}
              autostart={autostart}
              autostartSaving={autostartSaving}
              autostartError={autostartError}
              onAutostartChange={(enabled) => void setAutostartEnabled(enabled)}
              onAutostartRefresh={() => void refreshAutostart()}
              onOpenStartupSettings={() => void openStartupSettings()}
              snapshot={settingsSnapshot}
              surfaceSnapshot={surfaceSnapshot}
              platform={platform}
              isSaving={isSaving}
              savingShortcut={savingShortcut}
              error={settingsError}
              updateState={updateState}
              onOutputDeliveryChange={(delivery) => void setOutputDelivery(delivery)}
              onChooseSaveDirectory={() => void chooseSaveDirectory()}
              onAfterCaptureBehaviorChange={(behavior) => void setAfterCaptureBehavior(behavior)}
              onHideMainWindowDuringCaptureChange={(enabled) =>
                void setHideMainWindowDuringCapture(enabled)
              }
              onHdrStatusRemindersChange={(enabled) => void setHdrStatusReminders(enabled)}
              onShortcutChange={setCaptureShortcut}
              onShortcutRecordingChange={(recording) => {
                recordingShortcut.current = recording
                if (recording) setSettingsError(null)
                return window.lumierePlatform.setShortcutRecording(recording)
              }}
              onCheckForUpdates={() => void checkForUpdates()}
              onDownloadUpdate={() => void performWindowsUpdate('download')}
              onInstallUpdate={() => void performWindowsUpdate('install')}
              captureBusy={capturingMode !== null}
            />
          )}
        </div>
      </section>
    </main>
  )
}

interface CaptureStageProps {
  snapshot: CaptureSurfaceSnapshot | null
  blockingNotice: CaptureNotice | undefined
  detailNotice: CaptureNotice | undefined
  detailsOpen: boolean
  completionNotice: CaptureNotice | undefined
  resultCompletion: CaptureCompletion | null
  detailCompletion: CaptureCompletion | null
  capturingMode: CaptureMode | null
  captureBlocked: boolean
  supportsRegionCapture: boolean
  supportsDisplayCapture: boolean
  regionShortcutLabel: string | null
  displayShortcutLabel: string | null
  onCaptureRegion: () => void
  onCaptureDisplay: () => void
  onInteractionHint: (hint: string | null) => void
  onCloseDetails: () => void
  onOpenOutput: () => void
  onOpenWorkflow: () => void
}

function CaptureStage({
  snapshot,
  blockingNotice,
  detailNotice,
  detailsOpen,
  completionNotice,
  resultCompletion,
  detailCompletion,
  capturingMode,
  captureBlocked,
  supportsRegionCapture,
  supportsDisplayCapture,
  regionShortcutLabel,
  displayShortcutLabel,
  onCaptureRegion,
  onCaptureDisplay,
  onInteractionHint,
  onCloseDetails,
  onOpenOutput,
  onOpenWorkflow,
}: CaptureStageProps): React.JSX.Element {
  if (detailsOpen && detailNotice) {
    return (
      <NoticeDetails
        notice={detailNotice}
        completion={detailCompletion}
        disabled={capturingMode !== null}
        onBack={onCloseDetails}
        onOpenWorkflow={onOpenWorkflow}
      />
    )
  }

  return (
    <div className="capture-stage">
      {blockingNotice ? (
        <BlockingRecovery
          notice={blockingNotice}
          completion={blockingNotice === completionNotice ? resultCompletion : null}
          disabled={capturingMode !== null}
        />
      ) : (
        <div className="capture-cards">
          <Button
            variant="secondary"
            size="lg"
            pressScale={0.985}
            hoverScale={1}
            className="capture-card capture-card--region"
            disabled={captureBlocked || !supportsRegionCapture || capturingMode !== null}
            onClick={onCaptureRegion}
            onFocus={() => {
              onInteractionHint('Drag to select an area')
            }}
            onBlur={() => {
              onInteractionHint(null)
            }}
            onPointerEnter={() => {
              onInteractionHint('Drag to select an area')
            }}
            onPointerLeave={() => {
              onInteractionHint(null)
            }}
          >
            <span className="capture-card-top">
              <Scan aria-hidden="true" size={20} strokeWidth={1.6} />
              {capturingMode === 'region' ? (
                <span className="capture-pulse" aria-hidden="true" />
              ) : null}
            </span>
            <span className="capture-card-bottom">
              <span className="capture-card-label">
                {capturingMode === 'region' ? 'Capturing…' : 'Capture region'}
              </span>
              {regionShortcutLabel ? (
                <kbd className="capture-card-kbd">{regionShortcutLabel}</kbd>
              ) : null}
            </span>
          </Button>

          <Button
            variant="secondary"
            size="lg"
            pressScale={0.985}
            hoverScale={1}
            className="capture-card"
            disabled={captureBlocked || !supportsDisplayCapture || capturingMode !== null}
            onClick={onCaptureDisplay}
            onFocus={() => {
              onInteractionHint('Capture the active display')
            }}
            onBlur={() => {
              onInteractionHint(null)
            }}
            onPointerEnter={() => {
              onInteractionHint('Capture the active display')
            }}
            onPointerLeave={() => {
              onInteractionHint(null)
            }}
          >
            <span className="capture-card-top">
              <Monitor aria-hidden="true" size={20} strokeWidth={1.6} />
              {capturingMode === 'display' ? (
                <span className="capture-pulse" aria-hidden="true" />
              ) : null}
            </span>
            <span className="capture-card-bottom">
              <span className="capture-card-label">
                {capturingMode === 'display' ? 'Capturing…' : 'Capture display'}
              </span>
              {displayShortcutLabel ? (
                <kbd className="capture-card-kbd">{displayShortcutLabel}</kbd>
              ) : null}
            </span>
          </Button>
        </div>
      )}

      <button
        type="button"
        className="output-summary-card"
        aria-label="Current output. Open output settings"
        onClick={onOpenOutput}
      >
        <span className="output-summary-copy">
          <span className="output-summary-header">
            <span className="output-label">Output</span>
            <span className="output-value">{snapshot?.output.label ?? 'Clipboard and folder'}</span>
          </span>
          <span className="output-location">
            {snapshot?.output.location ?? '~/Pictures/Lumiere'}
          </span>
        </span>
        <ChevronRight aria-hidden="true" size={15} strokeWidth={1.6} className="output-chevron" />
      </button>
    </div>
  )
}

function BlockingRecovery({
  notice,
  completion,
  disabled,
}: {
  notice: CaptureNotice
  completion: CaptureCompletion | null
  disabled: boolean
}): React.JSX.Element {
  const [refreshing, setRefreshing] = useState(false)
  const [refreshError, setRefreshError] = useState<string | null>(null)
  const refresh = async (): Promise<void> => {
    setRefreshing(true)
    setRefreshError(null)
    try {
      await window.lumierePlatform.refreshCaptureSurface()
    } catch {
      setRefreshError('Unable to check capture availability. Please try again.')
    } finally {
      setRefreshing(false)
    }
  }
  return (
    <div className="blocking-recovery" role="status">
      <div className="notice-copy">
        <h2>{notice.title}</h2>
        <p>{notice.detail}</p>
      </div>
      {completion &&
      (completion.result.status === 'failed' || completion.result.status === 'partial') ? (
        <RecoveryActions key={completion.id} completion={completion} disabled={disabled} />
      ) : notice.tone === 'critical' ? (
        <div className="capture-recovery-actions">
          {notice.recovery === 'permission' ? (
            <Button
              variant="ghost"
              size="sm"
              hoverScale={1}
              pressScale={1}
              className="capture-recovery-action"
              disabled={disabled || refreshing}
              onClick={() =>
                void window.lumierePlatform.recoverCapture(0, 'open-screen-recording-settings')
              }
            >
              Screen Recording settings…
            </Button>
          ) : null}
          <Button
            variant="ghost"
            size="sm"
            hoverScale={1}
            pressScale={1}
            className="capture-recovery-action"
            disabled={disabled || refreshing}
            onClick={() => void refresh()}
          >
            {refreshing ? 'Checking…' : 'Check again'}
          </Button>
        </div>
      ) : null}
      {refreshError ? (
        <p className="capture-recovery-error" role="alert">
          {refreshError}
        </p>
      ) : null}
    </div>
  )
}

function NoticeDetails({
  notice,
  completion,
  disabled,
  onBack,
  onOpenWorkflow,
}: {
  notice: CaptureNotice
  completion: CaptureCompletion | null
  disabled: boolean
  onBack: () => void
  onOpenWorkflow: () => void
}): React.JSX.Element {
  return (
    <div className="notice-details">
      <Button
        variant="ghost"
        size="sm"
        hoverScale={1}
        pressScale={0.98}
        className="notice-details-back"
        onClick={onBack}
      >
        <ChevronLeft aria-hidden="true" size={15} strokeWidth={1.6} />
        Back
      </Button>
      <div className="notice-copy">
        <h2>{notice.title}</h2>
        <p>{notice.detail}</p>
      </div>
      {completion ? (
        <RecoveryActions completion={completion} disabled={disabled} />
      ) : (
        <Button
          variant="ghost"
          size="sm"
          hoverScale={1}
          pressScale={0.98}
          className="notice-details-action"
          onClick={onOpenWorkflow}
        >
          Alert settings
        </Button>
      )}
    </div>
  )
}

interface StatusMessageInput {
  snapshot: CaptureSurfaceSnapshot | null
  result: CaptureCommandResult | null
  activeNotice: CaptureNotice | undefined
  captureBlocked: boolean
  interactionHint: string | null
  capturingMode: CaptureMode | null
}

function statusMessage({
  activeNotice,
  captureBlocked,
  interactionHint,
  capturingMode,
  result,
  snapshot,
}: StatusMessageInput): string {
  if (capturingMode) {
    return capturingMode === 'region' ? 'Capturing region…' : 'Capturing display…'
  }
  if (result && result.status !== 'cancelled') {
    return result.feedback
  }
  if (captureBlocked) {
    return 'Capture unavailable'
  }
  if (activeNotice) {
    return activeNotice.title
  }
  if (interactionHint) {
    return interactionHint
  }
  if (!snapshot) {
    return 'Checking…'
  }
  if (snapshot.hdrStatus === 'ready') {
    return 'HDR ready'
  }
  return 'Capture ready'
}

function statusTone(
  snapshot: CaptureSurfaceSnapshot | null,
  activeNotice: CaptureNotice | undefined,
): 'ready' | 'caution' | 'critical' {
  if (activeNotice?.tone === 'critical') {
    return 'critical'
  }
  if (!snapshot || activeNotice) {
    return 'caution'
  }
  return 'ready'
}
