# Current Project State

- Updated: 2026-12-15
- Source frontier: Desktop shell migrated from Tauri 2 to Electron (`electron-vite` + `electron-builder` + `electron-updater`), with both Windows Rust Host (`hosts/windows`) and macOS Swift ScreenCaptureKit Host (`hosts/macos`, now including window snapping, 8-way selection adjustment, and native inline annotation including Text) integrated over the shared v5/v6 JSONL protocol.
- Public release: [v0.13.2](https://github.com/sousouliao/lumiere/releases/tag/v0.13.2) (Windows x64 Electron NSIS build; commit `1238407`, verified via release run `47150037346`).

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
- `swift test --package-path hosts/macos`: **55 tests passed**, including text placement, blank discard, one-step undo, hit testing, upright Core Text drawing, and sRGB composite of committed text
- `swift build -c release --package-path hosts/macos` + live JSONL `getCapabilities` handshake: returned `hostStatus: "available"`, `captureModes: ["region", "display"]`, `platform: "macos"`
- `pnpm check` (layout, release metadata, icons, ESLint `--max-warnings 0`, Prettier, TypeScript node + web): **passed**
- `pnpm test`: **9 files / 69 tests passed**
- `pnpm build` (`electron-vite` main + preload + renderer): **passed**
- `pnpm package:mac`: produced `artifacts/release/Lumiere-0.8.0-arm64.dmg` and `Lumiere.app` with `Contents/Resources/bin/LumiereMacHost` and `Contents/Resources/icons/mac/` verified
- `cargo test -p lumiere-capture-contract -- --skip current_windows_requests_conform`: **8/8 passed**

On Windows (x64, Rust 1.96.0 + GitHub Actions `release.yml` run `47150037346`):
- `cargo fmt --all -- --check`, `cargo clippy --locked --workspace --all-targets -- -D warnings`, `cargo test --locked --workspace`, `cargo build --locked --release -p lumiere-windows-host`, `node scripts/verify-rust-protocol.mjs`: **passed**
- `pnpm package:windows`: produced `Lumiere-Setup-0.13.2-x64.exe` and `latest.yml`, published to [v0.13.2](https://github.com/sousouliao/lumiere/releases/tag/v0.13.2) with verified `SHA256SUMS` (`21bdca8182a63cf2b231ea787dc14554a38178edbcc679fc8102e4fa331e38e1`)
- Live Windows capture/tray/autostart/updater runtime acceptance remains for physical Windows validation.

## Next action

- **macOS**: In a region capture, confirm the text tool's IME candidate window sits on the caret, then export a line of Chinese text. `swift test --package-path hosts/macos` already covers placement, undo, upright drawing, and composite.
- **Windows**: On a named machine, verify [Issue #39](https://github.com/sousouliao/lumiere/issues/39): text input, IME candidate position, and exported glyphs. DirectWrite layout tests are in the Windows crate and have not been run here. [Issue #38](https://github.com/sousouliao/lumiere/issues/38) remains open for the NVIDIA Alt+Z banner and HDR freeze appearance.
