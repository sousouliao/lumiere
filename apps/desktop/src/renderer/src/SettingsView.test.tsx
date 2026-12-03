import { renderToStaticMarkup } from 'react-dom/server'
import { describe, expect, it } from 'vitest'
import type { AutostartSnapshot } from '../../shared/autostart-command'
import type { LumierePlatform } from '../../shared/platform-contract'
import { SettingsView, type UpdateViewState } from './SettingsView'

const autostartProps = {
  autostart: null,
  autostartSaving: false,
  autostartError: null,
  onAutostartChange: () => undefined,
  onAutostartRefresh: () => undefined,
  onOpenStartupSettings: () => undefined,
}

function renderSystemSettings(
  platform: LumierePlatform,
  updateState: UpdateViewState,
  autostart: AutostartSnapshot | null = null,
  saving = false,
  error: string | null = null,
): string {
  return renderToStaticMarkup(
    <SettingsView
      {...autostartProps}
      autostart={autostart}
      autostartSaving={saving}
      autostartError={error}
      section="system"
      snapshot={null}
      surfaceSnapshot={null}
      platform={platform}
      isSaving={false}
      savingShortcut={null}
      error={null}
      updateState={updateState}
      onOutputDeliveryChange={() => undefined}
      onChooseSaveDirectory={() => undefined}
      onAfterCaptureBehaviorChange={() => undefined}
      onHideMainWindowDuringCaptureChange={() => undefined}
      onHdrStatusRemindersChange={() => undefined}
      onShortcutChange={() => Promise.resolve()}
      onShortcutRecordingChange={() => Promise.resolve()}
      onCheckForUpdates={() => undefined}
    />,
  )
}

describe('SettingsView', () => {
  it.each([
    [null, false, false, 'Checking…'],
    [{ status: 'disabled' }, false, true, 'Start in the system tray'],
    [{ status: 'enabled' }, true, true, 'Start in the system tray'],
    [{ status: 'blocked' }, false, false, 'Disabled in Windows'],
    [
      { status: 'unavailable', message: 'Could not read startup status' },
      false,
      false,
      'Could not read startup status',
    ],
  ] as const)(
    'renders the actual login registration state %s',
    (snapshot, checked, enabled, hint) => {
      const markup = renderSystemSettings(
        'windows',
        { status: 'idle', currentVersion: '0.7.1' },
        snapshot,
      )
      const control = /<button[^>]*aria-label="Launch at login"[^>]*>/.exec(markup)?.[0]
      expect(control).toBeDefined()
      expect(control).toContain(`aria-checked="${String(checked)}"`)
      expect(control?.includes('disabled=""')).toBe(!enabled)
      expect(markup).toContain(hint)
      if (snapshot?.status === 'blocked') expect(markup).toContain('Windows settings')
      if (snapshot?.status === 'unavailable') expect(markup).toContain('Try again')
    },
  )

  it('uses menu bar wording on macOS for launch at login', () => {
    const markup = renderSystemSettings(
      'macos',
      { status: 'idle', currentVersion: '0.12.0' },
      { status: 'enabled' },
    )
    expect(markup).toContain('Start in the menu bar')
  })

  it('disables login registration while saving and reports a failure separately', () => {
    const markup = renderSystemSettings(
      'windows',
      { status: 'idle', currentVersion: '0.7.1' },
      { status: 'disabled' },
      true,
      'Launch at login could not be changed.',
    )
    expect(/<button[^>]*aria-label="Launch at login"[^>]*>/.exec(markup)?.[0]).toContain(
      'disabled=""',
    )
    expect(markup).toContain('Saving…')
    expect(markup).toContain('role="alert">Launch at login could not be changed.')
  })

  it.each([
    [true, false, false],
    [false, false, false],
    [false, true, false],
    [true, false, true],
  ])('renders capture hiding checked=%s saving=%s loading=%s', (checked, saving, loading) => {
    const markup = renderToStaticMarkup(
      <SettingsView
        {...autostartProps}
        section="workflow"
        snapshot={
          loading
            ? null
            : {
                outputDelivery: 'clipboard',
                availableOutputDeliveries: ['clipboard'],
                saveDirectory: 'C:\\Screenshots',
                captureShortcuts: {
                  region: { accelerator: null, status: 'unconfigured' },
                  display: { accelerator: null, status: 'unconfigured' },
                },
                afterCaptureBehavior: 'do-nothing',
                hdrStatusReminders: true,
                hideMainWindowDuringCapture: checked,
              }
        }
        surfaceSnapshot={null}
        platform="windows"
        isSaving={saving}
        savingShortcut={null}
        error={null}
        updateState={{ status: 'idle', currentVersion: '0.8.0' }}
        onOutputDeliveryChange={() => undefined}
        onChooseSaveDirectory={() => undefined}
        onAfterCaptureBehaviorChange={() => undefined}
        onHideMainWindowDuringCaptureChange={() => undefined}
        onHdrStatusRemindersChange={() => undefined}
        onShortcutChange={() => Promise.resolve()}
        onShortcutRecordingChange={() => Promise.resolve()}
        onCheckForUpdates={() => undefined}
      />,
    )
    const control = /<button[^>]*aria-label="Hide Lumiere during capture"[^>]*>/.exec(markup)?.[0]
    expect(control).toBeDefined()
    expect(control).toContain('role="switch"')
    expect(control).toContain(`aria-checked="${String(checked)}"`)
    expect(control?.includes('disabled=""')).toBe(saving || loading)
  })

  it('formats shortcuts with native macOS symbols on macOS and Super on Windows', () => {
    const baseSnapshot = {
      outputDelivery: 'both' as const,
      availableOutputDeliveries: ['clipboard', 'folder', 'both'] as const,
      saveDirectory: '~/Pictures/Lumiere',
      captureShortcuts: {
        region: { accelerator: 'Command+1', status: 'registered' as const },
        display: { accelerator: null, status: 'unconfigured' as const },
      },
      afterCaptureBehavior: 'do-nothing' as const,
      hdrStatusReminders: true,
      hideMainWindowDuringCapture: true,
    }
    const macMarkup = renderToStaticMarkup(
      <SettingsView
        {...autostartProps}
        section="workflow"
        snapshot={baseSnapshot}
        surfaceSnapshot={null}
        platform="macos"
        isSaving={false}
        savingShortcut={null}
        error={null}
        updateState={{ status: 'idle', currentVersion: '0.12.0' }}
        onOutputDeliveryChange={() => undefined}
        onChooseSaveDirectory={() => undefined}
        onAfterCaptureBehaviorChange={() => undefined}
        onHideMainWindowDuringCaptureChange={() => undefined}
        onHdrStatusRemindersChange={() => undefined}
        onShortcutChange={() => Promise.resolve()}
        onShortcutRecordingChange={() => Promise.resolve()}
        onCheckForUpdates={() => undefined}
      />,
    )
    expect(macMarkup).toContain('>⌘1<')
    expect(macMarkup).not.toContain('Super+1')

    const winMarkup = renderToStaticMarkup(
      <SettingsView
        {...autostartProps}
        section="workflow"
        snapshot={baseSnapshot}
        surfaceSnapshot={null}
        platform="windows"
        isSaving={false}
        savingShortcut={null}
        error={null}
        updateState={{ status: 'idle', currentVersion: '0.12.0' }}
        onOutputDeliveryChange={() => undefined}
        onChooseSaveDirectory={() => undefined}
        onAfterCaptureBehaviorChange={() => undefined}
        onHideMainWindowDuringCaptureChange={() => undefined}
        onHdrStatusRemindersChange={() => undefined}
        onShortcutChange={() => Promise.resolve()}
        onShortcutRecordingChange={() => Promise.resolve()}
        onCheckForUpdates={() => undefined}
      />,
    )
    expect(winMarkup).toContain('>Super+1<')
  })

  it('renders accessible output settings controls without legacy back navigation', () => {
    const markup = renderToStaticMarkup(
      <SettingsView
        {...autostartProps}
        section="output"
        snapshot={{
          outputDelivery: 'clipboard',
          availableOutputDeliveries: ['clipboard'],
          saveDirectory: '/Users/example/Pictures/Screenshots',
          captureShortcuts: {
            region: { accelerator: null, status: 'unconfigured' },
            display: { accelerator: null, status: 'unconfigured' },
          },
          afterCaptureBehavior: 'do-nothing',
          hdrStatusReminders: true,
          hideMainWindowDuringCapture: true,
        }}
        surfaceSnapshot={{
          platform: 'windows',
          hostAvailable: true,
          captureModes: ['display'],
          hdrStatus: 'ready',
          output: {
            delivery: 'clipboard',
            label: 'Clipboard',
            location: '~/Pictures/Lumiere',
          },
        }}
        platform="windows"
        isSaving={false}
        savingShortcut={null}
        error={null}
        updateState={{ status: 'idle', currentVersion: '0.2.0' }}
        onOutputDeliveryChange={() => undefined}
        onChooseSaveDirectory={() => undefined}
        onAfterCaptureBehaviorChange={() => undefined}
        onHideMainWindowDuringCaptureChange={() => undefined}
        onHdrStatusRemindersChange={() => undefined}
        onShortcutChange={() => Promise.resolve()}
        onShortcutRecordingChange={() => Promise.resolve()}
        onCheckForUpdates={() => undefined}
      />,
    )

    expect(markup).not.toContain('aria-label="Back to capture"')
    expect(markup).toContain('Default destination')
    expect(markup).toContain('aria-haspopup="listbox"')
    expect(markup).toContain('Clipboard and folder')
    const options = markup.match(/<button\b[^>]*role="option"[^>]*>[\s\S]*?<\/button>/g) ?? []
    expect(options).toHaveLength(3)
    expect(options[0]).toContain('>Clipboard<')
    expect(options[0]).toContain('aria-selected="true"')
    expect(options[0]).toContain('tabindex="-1"')
    expect(options[0]).not.toContain('disabled=""')
    expect(options[1]).toContain('>Folder<')
    expect(options[2]).toContain('>Clipboard and folder<')
    for (const option of options.slice(1)) {
      expect(option).toContain('aria-selected="false"')
      expect(option).toContain('disabled=""')
    }
    expect(markup).not.toContain('<select')
    expect(markup).toContain('Save folder')
    expect(markup).toContain(
      'aria-label="Choose save folder. Current folder: /Users/example/Pictures/Screenshots"',
    )
    expect(markup).toContain('/Users/example/Pictures/Screenshots')
    expect(markup).toContain('…/Pictures/Screenshots')
    expect(markup).toContain('lucide-chevron-right')
    expect(markup).toContain('File naming')
    expect(markup).toContain('Lumiere-2026-08-25-162345.png')
  })

  it('shows the real version without update actions when Windows updates are disabled', () => {
    const markup = renderSystemSettings('windows', {
      status: 'idle',
      currentVersion: '0.2.0',
    })

    expect(markup).toContain('settings-row-hint">0.2.0')
    expect(markup).not.toContain('Check for updates')
  })

  it.each([
    [{ status: 'idle' }, 'Check'],
    [{ status: 'checking' }, 'Checking'],
    [{ status: 'up-to-date' }, 'Check'],
    [{ status: 'failed', retry: 'check', message: 'Unable to check for updates' }, 'Try again'],
    [{ status: 'available', availableVersion: '0.6.1' }, '0.6.1'],
    [{ status: 'downloading', availableVersion: '0.6.1', percent: 42 }, 'Downloading'],
    [{ status: 'ready', availableVersion: '0.6.1' }, 'Restart to update'],
    [
      { status: 'failed', retry: 'download', message: 'Unable to download or verify the update' },
      'Try again',
    ],
  ] as const)(
    'shows the Windows %s update action in the existing version row',
    (windowsUpdate, text) => {
      const markup = renderSystemSettings('windows', {
        status: 'idle',
        currentVersion: '0.6.0',
        windowsUpdate,
      })
      expect(markup).toContain(text)
      expect(markup).toContain('aria-live="polite"')
      expect(markup).toContain('settings-row-hint">0.6.0</span>')
      const button = /<button[^>]*update-check-button[\s\S]*?<\/button>/.exec(markup)?.[0]
      expect(button).not.toContain('…')
      const loading = windowsUpdate.status === 'checking' || windowsUpdate.status === 'downloading'
      expect(markup).toContain(`aria-busy="${String(loading)}"`)
      if (loading) expect(markup).toContain('<svg aria-hidden="true" width="14"')
      if (['available', 'downloading', 'ready'].includes(windowsUpdate.status)) {
        expect(markup).toContain('update-check-button--primary')
      }
      expect(markup).not.toContain('View update')
    },
  )
})
