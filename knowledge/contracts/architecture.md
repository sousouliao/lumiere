# Architecture Contract

## Platform Baseline

Lumiere targets Windows x64 and macOS arm64. Electron owns the desktop shell, tray,
global shortcuts, IPC, settings, and Windows `electron-updater` auto-updates;
React/TypeScript owns the shared desktop UI (`apps/desktop/src/renderer`). Platform
native resident Hosts own capture and fixed sRGB Visual Match conversion:

- **Windows**: Rust (`crates/capture-contract`, `crates/capture-windows`, `hosts/windows`) over WGC / D3D11 / DXGI.
- **macOS**: Swift (`hosts/macos`, macOS 15+) over ScreenCaptureKit and AppKit native region overlay.

## Module Boundaries

| Module | Responsibility |
|---|---|
| `apps/desktop/src/shared` | Shared renderer/main/preload contracts, IPC channel names, and validation |
| `apps/desktop/src/preload` | Isolated `contextBridge` exposing typed `lumierePlatform` and `lumiereTray` APIs |
| `apps/desktop/src/main` | Electron lifecycle, tray, custom tray popup, shortcuts, settings, Host supervision, `electron-updater` |
| `apps/desktop/src/renderer` | React components, generated tokens, typed product state (zero Electron/Node imports) |
| `crates/capture-contract` | Typed v5/v6 JSONL commands, validation and results |
| `crates/capture-windows` | Windows WGC target/frame lifetime, DXGI HDR state, D3D conversion, native Region, PNG and delivery |
| `hosts/windows/rust` | Windows Host executable, concurrent request dispatch, cancellation, structured stderr |
| `hosts/macos` | macOS Swift Host executable (ScreenCaptureKit HDR capture, Visual Match, native Region overlay) |
| `protocol/platform-host` | Cross-platform wire schemas and executable examples |

The Electron shell and active platform Host remain resident. The main window is created
on demand and destroyed on close; the custom dark tray menu window is preloaded and
hidden/reused for prompt popup response. The shell supervises one adjacent Host executable
over UTF-8 JSON Lines. Raw frames, textures, native handles and capture ownership never
cross that process seam.

## Renderer Security

- Enable `contextIsolation: true`, `sandbox: true`, and `nodeIntegration: false`.
- Load packaged local content only; deny unexpected navigation and new windows.
- Expose only named, validated IPC channels through `src/preload/index.ts`.
- Keep capture/conversion in native Hosts, never renderer Canvas or `desktopCapturer`.

## Distribution

- **Windows**: `electron-builder` packages a per-user Windows x64 NSIS installer with
  `lumiere-windows-host.exe` bundled under `extraResources/bin`. `electron-updater`
  checks GitHub Releases (`latest.yml`) after 30 seconds and every 6 hours, with explicit
  download and restart installation (`autoDownload = false`, `autoInstallOnAppQuit = false`).
- **macOS (personal unsigned/ad-hoc)**: `electron-builder` packages an arm64 DMG
  (`identity: null`) with `LumiereMacHost` bundled under `extraResources/bin`.
  In-app Squirrel auto-update is disabled without an Apple Developer signing identity.
