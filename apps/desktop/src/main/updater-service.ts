import { autoUpdater } from 'electron-updater'
import type {
  UpdateCheckResult,
  UpdateSnapshot,
  WindowsUpdateState,
} from '../shared/update-command'

const INITIAL_CHECK_DELAY_MS = 30_000
const PERIODIC_CHECK_INTERVAL_MS = 6 * 60 * 60 * 1000

export interface UpdaterOptions {
  currentVersion: string
  enabled: boolean
  onStateChanged: (snapshot: UpdateSnapshot) => void
  prepareForInstall: () => Promise<void>
  resumeAfterInstallFailure: () => void
  finishInstallExit: () => void
}

export class UpdaterService {
  private readonly options: UpdaterOptions
  private state: WindowsUpdateState
  private availableVersion: string | undefined
  private initialTimer: NodeJS.Timeout | null = null
  private periodicTimer: NodeJS.Timeout | null = null
  private checkingPromise: Promise<UpdateCheckResult> | null = null
  private disposed = false

  public constructor(options: UpdaterOptions) {
    this.options = options
    this.state = options.enabled ? { status: 'idle' } : { status: 'disabled' }

    if (options.enabled) {
      autoUpdater.autoDownload = false
      autoUpdater.autoInstallOnAppQuit = false
      autoUpdater.autoRunAppAfterInstall = true
      this.bindEvents()
    }
  }

  public startSchedule(): void {
    if (!this.options.enabled || this.disposed) return
    this.initialTimer = setTimeout(() => {
      void this.checkForUpdates()
    }, INITIAL_CHECK_DELAY_MS)
    this.periodicTimer = setInterval(() => {
      void this.checkForUpdates()
    }, PERIODIC_CHECK_INTERVAL_MS)
  }

  public stopSchedule(): void {
    this.disposed = true
    if (this.initialTimer) {
      clearTimeout(this.initialTimer)
      this.initialTimer = null
    }
    if (this.periodicTimer) {
      clearInterval(this.periodicTimer)
      this.periodicTimer = null
    }
  }

  public getSnapshot(): UpdateSnapshot {
    return {
      currentVersion: this.options.currentVersion,
      windowsUpdate: this.state,
    }
  }

  public async checkForUpdates(): Promise<UpdateCheckResult> {
    if (!this.options.enabled) {
      return { ...this.getSnapshot(), status: 'idle' }
    }
    if (this.checkingPromise) {
      return this.checkingPromise
    }
    if (
      this.state.status === 'downloading' ||
      this.state.status === 'ready' ||
      this.state.status === 'installing'
    ) {
      return this.toCheckResult()
    }

    this.setState({ status: 'checking' })

    this.checkingPromise = (async (): Promise<UpdateCheckResult> => {
      try {
        const result = await autoUpdater.checkForUpdates()
        const nextVersion = result?.updateInfo.version
        if (result?.isUpdateAvailable && nextVersion) {
          this.availableVersion = nextVersion
          this.setState({ status: 'available', availableVersion: nextVersion })
          return {
            ...this.getSnapshot(),
            status: 'available',
            availableVersion: nextVersion,
          }
        }
        this.availableVersion = undefined
        this.setState({ status: 'up-to-date' })
        return { ...this.getSnapshot(), status: 'up-to-date' }
      } catch (error) {
        const message =
          error instanceof Error ? error.message : 'Unable to check for updates right now.'
        this.setState({ status: 'failed', message, retry: 'check' })
        return { ...this.getSnapshot(), status: 'failed' }
      } finally {
        this.checkingPromise = null
      }
    })()

    return this.checkingPromise
  }

  public async downloadUpdate(): Promise<UpdateSnapshot> {
    if (!this.options.enabled) return this.getSnapshot()
    const version = this.availableVersion
    if (!version) return this.getSnapshot()
    if (
      this.state.status === 'downloading' ||
      this.state.status === 'ready' ||
      this.state.status === 'installing'
    ) {
      return this.getSnapshot()
    }

    this.setState({ status: 'downloading', availableVersion: version, percent: 0 })
    try {
      await autoUpdater.downloadUpdate()
      this.setState({ status: 'ready', availableVersion: version })
    } catch (error) {
      const message =
        error instanceof Error ? error.message : 'Unable to download the update right now.'
      this.setState({
        status: 'failed',
        message,
        retry: 'download',
        availableVersion: version,
      })
    }
    return this.getSnapshot()
  }

  public async installUpdate(): Promise<UpdateSnapshot> {
    if (!this.options.enabled) return this.getSnapshot()
    const version = this.availableVersion
    if (!version || this.state.status !== 'ready') {
      if (
        this.state.status !== 'failed' ||
        this.state.retry !== 'install' ||
        !this.availableVersion
      ) {
        return this.getSnapshot()
      }
    }

    const targetVersion = version ?? this.availableVersion ?? this.options.currentVersion
    this.setState({ status: 'installing', availableVersion: targetVersion })

    try {
      await this.options.prepareForInstall()
    } catch (error) {
      const message =
        error instanceof Error ? error.message : 'Unable to prepare Lumiere for update.'
      this.setState({
        status: 'failed',
        message,
        retry: 'install',
        availableVersion: targetVersion,
      })
      return this.getSnapshot()
    }

    try {
      this.stopSchedule()
      this.options.finishInstallExit()
      autoUpdater.quitAndInstall(false, true)
    } catch (error) {
      this.disposed = false
      this.startSchedule()
      this.options.resumeAfterInstallFailure()
      const message =
        error instanceof Error ? error.message : 'Unable to launch the update installer.'
      this.setState({
        status: 'failed',
        message,
        retry: 'install',
        availableVersion: targetVersion,
      })
    }

    return this.getSnapshot()
  }

  private bindEvents(): void {
    autoUpdater.on('download-progress', (progress) => {
      if (this.state.status !== 'downloading' || !this.availableVersion) return
      const percent = Math.max(0, Math.min(100, Math.round(progress.percent)))
      this.setState({
        status: 'downloading',
        availableVersion: this.availableVersion,
        percent,
      })
    })
  }

  private setState(next: WindowsUpdateState): void {
    this.state = next
    this.options.onStateChanged(this.getSnapshot())
  }

  private toCheckResult(): UpdateCheckResult {
    const snapshot = this.getSnapshot()
    if (
      (this.state.status === 'available' ||
        this.state.status === 'downloading' ||
        this.state.status === 'ready' ||
        this.state.status === 'installing') &&
      this.availableVersion
    ) {
      return { ...snapshot, status: 'available', availableVersion: this.availableVersion }
    }
    if (this.state.status === 'up-to-date') {
      return { ...snapshot, status: 'up-to-date' }
    }
    if (this.state.status === 'failed') {
      return { ...snapshot, status: 'failed' }
    }
    return { ...snapshot, status: 'idle' }
  }
}
