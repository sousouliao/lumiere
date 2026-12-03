import type { LumiereRendererApi } from '../../shared/capture-command'
import type { LumiereTrayApi } from '../../shared/tray-command'

declare global {
  interface Window {
    lumierePlatform: LumiereRendererApi
    lumiereTray: LumiereTrayApi
    lumiereRendererReady?: () => Promise<void>
  }
}

export {}
