import { Notification } from 'electron'

export class NotificationService {
  private active: Notification | null = null
  private disposed = false

  public show(title: string, body: string, onClick: () => void): void {
    if (this.disposed || !Notification.isSupported()) return
    this.clear()
    const notification = new Notification({ title, body, silent: true })
    notification.once('click', () => {
      onClick()
    })
    notification.once('close', () => {
      if (this.active === notification) this.active = null
    })
    this.active = notification
    notification.show()
  }

  public clear(): void {
    if (!this.active) return
    this.active.close()
    this.active = null
  }

  public shutdown(): void {
    this.disposed = true
    this.clear()
  }
}
