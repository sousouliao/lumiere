# Current Project State

- Updated: 2026-12-03
- Source frontier: Desktop shell migrated from Tauri 2 to Electron (`electron-vite` + `electron-builder` + `electron-updater`), with both Windows Rust Host (`hosts/windows`) and macOS Swift ScreenCaptureKit Host (`hosts/macos`, now including window snapping, 8-way selection adjustment, and native inline annotation) integrated over the shared v5/v6 JSONL protocol.
- Public release: [v0.13.1](https://github.com/sousouliao/lumiere/releases/tag/v0.13.1) (Windows x64 Electron NSIS build; commit `5fdffab`, verified via release run `47141545787`).

## Product

Electron / React 19 owns the cross-platform desktop shell; native resident JSONL Hosts
own HDR-aware capture, sRGB Visual Match conversion, and native frozen-frame Region
selection:

- **Windows x64**: Rust (`crates/capture-windows` + `hosts/windows`) over WGC / D3D11 / DXGI, packaged via `electron-builder` NSIS with `electron-updater` GitHub Release auto-updates.
- **macOS arm64 (personal unsigned/ad-hoc)**: Swift (`hosts/macos`, macOS 15+) over ScreenCaptureKit and AppKit overlay, packaged via `electron-builder` DMG (`identity: null`) with native `hiddenInset` title bar, template menu bar icon, and Screen Recording permission recovery guidance.

Shell and Host remain resident, while the main window opens on demand and is destroyed
on close. The custom dark tray menu window is preloaded and reused.

## Verification

On macOS (arm64, macOS 27.2, Swift 6.4):
- `swift test --package-path hosts/macos`: **41/41 passed**
- `swift build -c release --package-path hosts/macos` + live JSONL `getCapabilities` handshake: returned `hostStatus: "available"`, `captureModes: ["region", "display"]`, `platform: "macos"`
- `pnpm check` (layout, release metadata, icons, ESLint `--max-warnings 0`, Prettier, TypeScript node + web): **passed**
- `pnpm test`: **9 files / 69 tests passed**
- `pnpm build` (`electron-vite` main + preload + renderer): **passed**
- `pnpm package:mac`: produced `artifacts/release/Lumiere-0.8.0-arm64.dmg` and `Lumiere.app` with `Contents/Resources/bin/LumiereMacHost` and `Contents/Resources/icons/mac/` verified
- `cargo test -p lumiere-capture-contract -- --skip current_windows_requests_conform`: **8/8 passed**

On Windows (x64, Rust 1.96.0 + GitHub Actions `release.yml` run `47141545787`):
- `cargo fmt --all -- --check`, `cargo clippy --locked --workspace --all-targets -- -D warnings`, `cargo test --locked --workspace`, `cargo build --locked --release -p lumiere-windows-host`, `node scripts/verify-rust-protocol.mjs`: **passed**
- `pnpm package:windows`: produced `Lumiere-Setup-0.13.1-x64.exe` and `latest.yml`, published to [v0.13.1](https://github.com/sousouliao/lumiere/releases/tag/v0.13.1) with verified `SHA256SUMS` (`cc95c5178e7303ebaae1f617d0247a1bed9018662cf3cede3be96076bee2f0d6`)
- Live Windows capture/tray/autostart/updater runtime acceptance remains for physical Windows validation.

## Next action

- **macOS**: Pull `main`, run `swift test --package-path hosts/macos` and `pnpm package:mac`, then verify window snapping, 8-way selection adjustment, inline annotation tools, and HDR/Retina export.
- **Windows**: Update to or install `Lumiere-Setup-0.13.1-x64.exe` and verify taskbar-theme tray icon rendering, tray popup, global shortcuts, Display/Region HDR capture, launch at login, and `electron-updater`.
