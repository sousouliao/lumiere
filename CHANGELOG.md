# Changelog

All notable user-visible changes to Lumiere are documented in this file.

## [Unreleased]

## [0.13.2] - 2026-12-04

Release platforms: Windows

### Changed

- Default fresh Windows installations to `<Drive>:\Lumiere` on the first available non-system fixed drive (falling back to the standard user folder on single-drive systems), while preserving existing installation paths on upgrades and `/D=` overrides.

### Fixed

- Read Windows `HKCU\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize\SystemUsesLightTheme` directly and listen for native `WM_SETTINGCHANGE` notifications so the tray icon reliably renders in white on dark taskbars under custom Windows themes.
- Enable `ManifestDPIAware` in the Windows NSIS installer and uninstaller so setup pages render crisply on 4K and high-DPI displays.

### Known limitations

- The Windows installer is not Authenticode signed; Windows may show an unknown-publisher or SmartScreen warning, or block execution. Verify the downloaded EXE against `SHA256SUMS` before running.
- Windows Graphics Capture retains its system capture border. Output remains sRGB Visual Match PNG, not HDR-preserved export.
- Automatic startup after Windows sign-in and changes made in Windows Startup Apps retain the installed-release verification limitation from v0.8.0.
- Public release artifacts are published for Windows x64; macOS arm64 remains an unsigned personal local build (`pnpm package:mac`).

## [0.13.1] - 2026-12-03

Release platforms: Windows

### Fixed

- Follow the Windows system taskbar theme (`SystemUsesLightTheme`) instead of the app theme when rendering the tray icon, preventing a dark silhouette on dark taskbars under custom light-app / dark-taskbar configurations.
- Premultiply BGRA color channels by alpha when tinting the Windows tray icon bitmap so transparent pixels and anti-aliased edges render cleanly.

### Known limitations

- The Windows installer is not Authenticode signed; Windows may show an unknown-publisher or SmartScreen warning, or block execution. Verify the downloaded EXE against `SHA256SUMS` before running.
- Windows Graphics Capture retains its system capture border. Output remains sRGB Visual Match PNG, not HDR-preserved export.
- Automatic startup after Windows sign-in and changes made in Windows Startup Apps retain the installed-release verification limitation from v0.8.0.
- Public release artifacts are published for Windows x64; macOS arm64 remains an unsigned personal local build (`pnpm package:mac`).

## [0.13.0] - 2026-12-03

Release platforms: Windows

### Added

- Migrate the desktop shell from Tauri 2 to Electron with a refined single-panel Capture layout, reusable dark tray menu popup, and `electron-updater` GitHub Release update checks.

### Changed

- Extend the desktop shell region capture request timeout to 310 seconds to match the native 300-second region selection and annotation lease.
- Replace Tauri `latest.json` updates with Electron `latest.yml` updates; existing v0.12.0 Tauri users must manually install v0.13.0 once before in-app updates resume between Electron releases.

### Known limitations

- The Windows installer is not Authenticode signed; Windows may show an unknown-publisher or SmartScreen warning, or block execution. Verify the downloaded EXE against `SHA256SUMS` before running.
- Windows Graphics Capture retains its system capture border. Output remains sRGB Visual Match PNG, not HDR-preserved export.
- Automatic startup after Windows sign-in and changes made in Windows Startup Apps retain the installed-release verification limitation from v0.8.0.
- Public release artifacts are published for Windows x64; macOS arm64 remains an unsigned personal local build (`pnpm package:mac`).

## [0.12.0] - 2026-11-19

Release platforms: Windows

### Added

- Add 8-way selection resize handles and drag-to-move repositioning after dragging a region or clicking a snapped window, locking the active display once selection adjustment begins.
- Add a native floating annotation toolbar in the region overlay with Rect (`R`), Highlight (`H`), Arrow (`A`), and Freehand (`P`) tools, 6 ink colors, 3 stroke weights, 3 Highlight dim levels (`40%`, `55%`, `72%`), object selection/move/resize/delete, and undo/redo history.

### Changed

- Enter the interactive adjustment and annotation stage upon region drag release or single-click window lock; commit capture with `Done`, `Enter`, `Ctrl+C`, or double-clicking empty selection space, and extend the region capture lease to 300 seconds.

### Known limitations

- Native/GPU fixtures verify sRGB annotation compositing, selection geometry, and state transitions; full physical mixed-DPI display acceptance and broad desktop application coverage remain pending.
- Window snapping selects a rectangle from the frozen image of the current display. It does not recover covered content, combine a window across displays, or detect internal UI elements. Moving windows may change between frame capture and boundary collection.
- The Windows installer is not Authenticode signed; Windows may show an unknown-publisher or SmartScreen warning, or block execution. Updater integrity signatures do not establish publisher identity.
- Windows Graphics Capture retains its system capture border. Output remains sRGB Visual Match PNG, not HDR-preserved export.
- Windows x64 is the only supported platform. Automatic startup after Windows sign-in and changes made in Windows Startup Apps retain the installed-release verification limitation from v0.8.0.

## [0.11.0] - 2026-11-08

Release platforms: Windows

### Changed

- Suppress the mouse cursor during display and region capture sessions via native Windows Graphics Capture cursor policy, eliminating cursor clutter and frozen cursor ghosts under region selection.

### Known limitations

- Window snapping selects a rectangle from the frozen image of the current display. It does not recover covered content, combine a window across displays, or detect internal UI elements. Moving windows may change between frame capture and boundary collection.
- Native/GPU fixtures verify window snapping and synthetic double-click handling. Physical interaction in everyday applications and mixed-DPI display acceptance remain pending; the maintainer authorized publication with these checks deferred.
- The Windows installer is not Authenticode signed; Windows may show an unknown-publisher or SmartScreen warning, or block execution. Updater integrity signatures do not establish publisher identity.
- Windows Graphics Capture retains its system capture border. Output remains sRGB Visual Match PNG, not HDR-preserved export.
- Windows x64 is the only supported platform. Automatic startup after Windows sign-in and changes made in Windows Startup Apps retain the installed-release verification limitation from v0.8.0.

## [0.10.0] - 2026-10-15

Release platforms: Windows

### Added

- Automatically outline the application window under the pointer during region capture. Click to lock the window and double-click to capture it, or drag to select a custom region as before.

### Changed

- Keep window hover and locked previews undimmed, with visible bounds, dimensions and capture hints. Use Windows visible frame bounds to avoid including invisible resize borders.

### Known limitations

- Window snapping selects a rectangle from the frozen image of the current display. It does not recover covered content, combine a window across displays, or detect internal UI elements. Moving windows may change between frame capture and boundary collection.
- Native/GPU fixtures verify window snapping and synthetic double-click handling. Physical interaction in everyday applications and mixed-DPI display acceptance remain pending; the maintainer authorized publication with these checks deferred.
- The Windows installer is not Authenticode signed; Windows may show an unknown-publisher or SmartScreen warning, or block execution. Updater integrity signatures do not establish publisher identity.
- Windows Graphics Capture retains its system capture border. Output remains sRGB Visual Match PNG, not HDR-preserved export.
- Windows x64 is the only supported platform. Automatic startup after Windows sign-in and changes made in Windows Startup Apps retain the installed-release verification limitation from v0.8.0.

## [0.9.1] - 2026-10-12

Release platforms: Windows

### Changed

- Show available capture permission and engine status as warm-white badges with checkmarks.
- Keep the current version visible while checking or downloading updates. Use a compact Check button, animated loading indicators, and a coral new-version button to start downloading, followed by Restart to update.

### Fixed

- Increase the default and minimum window height so Capture settings fit without a scrollbar at normal zoom.
- Disable the browser context menu in the main window and Settings.

### Known limitations

- The Windows installer is not Authenticode signed; Windows may show an unknown-publisher or SmartScreen warning, or block execution. Updater integrity signatures do not establish publisher identity.
- Windows Graphics Capture retains its system capture border. Output remains sRGB Visual Match PNG, not HDR-preserved export.
- Windows x64 is the only supported platform. Automatic startup after Windows sign-in and changes made in Windows Startup Apps retain the installed-release verification limitation from v0.8.0.

## [0.9.0] - 2026-10-11

Release platforms: Windows

### Added

- Add a Capture setting to hide the main window while taking a screenshot, then restore it after capture. Existing settings are preserved.

### Changed

- Keep the frozen desktop undimmed when region selection starts, and dim only the area outside a drawn selection.
- Preserve the frozen preview's HDR-aware brightness and colors while keeping the existing sRGB Visual Match PNG output.
- Use clearer coral selection guides and remove the crosshair when the selection is confirmed.
- Refine interface text and capture notices for clearer feedback.

### Fixed

- Prevent stale initial snapshots from replacing newer capture, settings and update states.
- Reuse capture targets and support checks to avoid repeated native handle growth and reduce region startup work.
- Retry brief clipboard contention when copying screenshots, including consecutive large images.
- Avoid flashing the waiting-for-selection state after releasing a region selection.

### Known limitations

- The Windows installer is not Authenticode signed; Windows may show an unknown-publisher or SmartScreen warning, or block execution. Updater integrity signatures do not establish publisher identity.
- Windows Graphics Capture retains its system capture border. Output remains sRGB Visual Match PNG, not HDR-preserved export.
- Windows x64 is the only supported platform. Capture color and latency measurements are scoped to the observed displays and fixtures, not a universal hardware guarantee.
- Automatic startup after Windows sign-in and changes made in Windows Startup Apps retain the installed-release verification limitation from v0.8.0.

## [0.8.0] - 2026-10-09

Release platforms: Windows

### Added

- Add an optional Launch at login switch in System settings. It is off by default and starts Lumiere in the tray for the current Windows user without administrator privileges.
- Show when Windows has disabled startup and provide a shortcut to Windows Startup Apps. Updates preserve startup state, and uninstall removes Lumiere's startup registration.

### Known limitations

- Automatic startup after Windows sign-in and changes made in Windows Startup Apps await maintainer verification on the installed release.
- The Windows installer is not Authenticode signed; Windows may show an unknown-publisher or SmartScreen warning, or block execution. Updater integrity signatures do not establish publisher identity.
- Windows Graphics Capture retains its system capture border. Output remains sRGB Visual Match PNG, not HDR-preserved export.
- Windows x64 is the only supported platform.

## [0.7.1] - 2026-10-09

Release platforms: Windows

### Changed

- Match the region selection overlay to the dark design, with coral borders, live pixel dimensions, small-selection hints and capture progress feedback.
- Refresh the tray menu with a compact dark layout, keyboard navigation, registered shortcuts and positioning aligned to the tray icon.
- Preload and reuse the tray menu for faster opening; its hidden WebView remains resident between uses.
- Adapt the tray icon to the Windows system theme: white on dark taskbars and dark on light taskbars, with notification-driven updates.

### Fixed

- Align the Windows settings back button and title with the desktop design.

### Known limitations

- The Windows installer is not Authenticode signed; Windows may show an unknown-publisher or SmartScreen warning, or block execution. Updater integrity signatures do not establish publisher identity.
- Windows Graphics Capture retains its system capture border. Output remains sRGB Visual Match PNG, not HDR-preserved export.
- Windows x64 is the only supported platform.

## [0.7.0] - 2026-10-08

Release platforms: Windows

### Changed

- Replace the Windows desktop runtime with Tauri and Rust while retaining the existing interface, screenshot modes, settings and shortcuts.
- Reduce installer size and background memory use by opening the interface only when needed and releasing it when closed.

### Fixed

- Preserve settings, installation location and user-owned files when upgrading from the previous Windows client, and safely remove replaced application files.
- Verify in-app updates with signed installer bytes and versions, and wait for the previous client to exit before replacing it.
- Keep update controls visible while checking for updates and after the check completes.

### Known limitations

- The Windows installer is not Authenticode signed; Windows may show an unknown-publisher or SmartScreen warning, or block execution. Updater integrity signatures do not establish publisher identity.
- Windows Graphics Capture retains its system capture border. Output remains sRGB Visual Match PNG, not HDR-preserved export.
- Windows x64 is the only supported platform. Existing v0.5.0 clients require a manual upgrade to obtain in-app updates.

## [0.6.0] - 2026-10-08

Release platforms: Windows

### Added

- Check for Windows updates in the app, download on request with progress, then restart into the new version without an installer wizard.

### Changed

- Select Windows Regions over a full-resolution native frozen-frame overlay instead of an encoded Electron preview.

### Fixed

- Sharpen the Windows installer and place drive-root installations in a Lumiere subdirectory.
- Remove rounded corners from the screenshot selection window.
- Remove the HDR and output-semantics note from System settings.

### Known limitations

- The Windows installer and updates remain unsigned; Windows may display warnings or block execution. The system capture border remains.
- Existing v0.5.0 installations require one manual upgrade before in-app updates are available.
- Native Region has been tested on a single 4K HDR display at 150% scaling; broader display configurations and installation on a clean Windows machine remain unverified.
- Recorded Region latency covers a software visibility/focus endpoint, not the full display-presentation latency.

## [0.5.0] - 2026-09-11

Release platforms: macOS, Windows

### Added

- Download an official unsigned x64 Windows installer alongside the existing Apple Silicon and Intel macOS disk images.

### Changed

- On Windows, start silently in the system tray, move Region selection between displays, prepare Region previews faster, and surface capture failures without interrupting successful captures.

### Known limitations

- The Windows installer is not code signed, so Windows may show a SmartScreen or unknown-publisher warning; verify it against `SHA256SUMS` before running it.
- Windows retains the system capture border and does not enable automatic updates because the unsigned installer omits production package identity and updater metadata.
- The macOS app is ad-hoc signed and not notarized, so first launch requires the documented manual Gatekeeper exception.
- HDR-preserved export is not supported; the official output is sRGB Visual Match.

## [0.4.0] - 2026-09-10

Release platforms: macOS

### Changed

- Run Lumiere as a menu-bar app that starts silently without a Dock icon or main window; open the interface explicitly from `Open Lumiere` or `Settings…`.
- Keep menu-bar capture commands and global shortcuts available after the main window is closed.
- Show the permission recovery interface on launch whenever Screen Recording access is missing, while leaving the system permission prompt behind an explicit user action.

### Known limitations

- The app is ad-hoc signed and not notarized, so first launch requires the documented manual Gatekeeper exception.
- HDR-preserved export is not supported; the official output is sRGB Visual Match.
- This release includes macOS artifacts only; the updated Windows tray behavior has not yet received current runtime verification.

## [0.3.2] - 2026-09-10

Release platforms: macOS

### Fixed

- Request Screen Recording access directly after a permission reset, so Lumiere appears in System Settings without requiring a screenshot shortcut.
- Recognize the first post-grant relaunch as the required restart instead of asking users to restart Lumiere twice.

## [0.3.1] - 2026-09-10

Release platforms: macOS

### Fixed

- Recover Screen Recording access after an app upgrade with a guided, Lumiere-only permission reset and restart flow.

### Known limitations

- The app is ad-hoc signed and not notarized, so first launch requires the documented manual Gatekeeper exception.
- HDR-preserved export is not supported; the official output is sRGB Visual Match.
- Updating the ad-hoc-signed app can still require granting Screen Recording permission again; Lumiere now guides the recovery after a failed capture.

## [0.3.0] - 2026-09-09

Release platforms: macOS

### Added

- Check for a newer Lumiere version from System settings and open the latest GitHub Release for manual download.

### Known limitations

- Update checks and downloads require access to GitHub; downloading and installing updates remain manual.
- The app is ad-hoc signed and not notarized, so first launch requires the documented manual Gatekeeper exception.
- HDR-preserved export is not supported; the official output is sRGB Visual Match.
- Updating the ad-hoc-signed app may require granting Screen Recording permission again; see the macOS installation guide for recovery steps.

## [0.2.0] - 2026-09-09

Release platforms: macOS

### Added

- Move between displays during Region selection; the preview and captured region follow the pointer to the new display.
- Recover from screenshot failures in the main window, with silent system notifications for background failures and partial delivery.

### Changed

- Open Region selection faster with a smaller preview while retaining full-resolution output from the same frozen frame.
- Download separate, smaller disk images for Apple Silicon (`arm64`) and Intel (`x64`) Macs.
- Keep successful captures and cancellation quiet, with a shared busy state across capture buttons, shortcuts, and the menu bar.

### Fixed

- Refresh HDR availability when the pointer moves between displays.
- Keep failure details and recovery controls within the main window's fixed size.

### Known limitations

- The app is ad-hoc signed and not notarized, so first launch requires the documented manual Gatekeeper exception.
- HDR-preserved export is not supported; the official output is sRGB Visual Match.
- This release includes macOS artifacts only; Windows signing and runtime verification remain in progress.
- Updating the ad-hoc-signed app may require granting Screen Recording permission again; see the macOS installation guide for recovery steps.

## [0.2.0-preview.1] - 2026-09-04

Release platforms: Windows

### Added

- First unsigned Windows preview for x64 PCs running Windows 10 or newer.
- Assisted per-user installation with a selectable destination and desktop and Start menu shortcuts.
- Display and frozen-frame Region capture with Clipboard, folder, and combined delivery.

### Known limitations

- The installer is unsigned and Windows will show an unknown-publisher warning; verify `SHA256SUMS` before running it.
- Production borderless capture identity and automatic updates are intentionally disabled in this preview.
- HDR-preserved export is not supported; the official output is sRGB Visual Match.

## [0.1.0] - 2026-09-03

Release platforms: macOS

### Added

- First direct macOS release for Apple Silicon and Intel Macs running macOS 15 or newer.
- Display and frozen-frame Region capture with target-aware HDR status and compatible RGBA8/sRGB Visual Match output.
- Clipboard, folder, and combined delivery with configurable save location and optional reveal-after-capture behavior.
- Configurable global shortcuts, menu-bar commands, and non-blocking HDR status reminders.

### Known limitations

- The app is ad-hoc signed and not notarized, so first launch requires the documented manual Gatekeeper exception.
- HDR-preserved export is not supported; the official output is sRGB Visual Match.
- Windows release artifacts are not included in this version.

[0.13.2]: https://github.com/sousouliao/lumiere/compare/v0.13.1...v0.13.2
[0.13.1]: https://github.com/sousouliao/lumiere/compare/v0.13.0...v0.13.1
[0.13.0]: https://github.com/sousouliao/lumiere/compare/v0.12.0...v0.13.0
[0.12.0]: https://github.com/sousouliao/lumiere/compare/v0.11.0...v0.12.0
[0.11.0]: https://github.com/sousouliao/lumiere/compare/v0.10.0...v0.11.0
[0.10.0]: https://github.com/sousouliao/lumiere/compare/v0.9.1...v0.10.0
[0.9.1]: https://github.com/sousouliao/lumiere/compare/v0.9.0...v0.9.1
[0.9.0]: https://github.com/sousouliao/lumiere/compare/v0.8.0...v0.9.0
[0.8.0]: https://github.com/sousouliao/lumiere/compare/v0.7.1...v0.8.0
[0.7.1]: https://github.com/sousouliao/lumiere/compare/v0.7.0...v0.7.1
[0.7.0]: https://github.com/sousouliao/lumiere/compare/v0.6.0...v0.7.0
[0.6.0]: https://github.com/Mournerliao/lumiere/compare/v0.5.0...v0.6.0
[0.5.0]: https://github.com/Mournerliao/lumiere/compare/v0.4.0...v0.5.0
[0.4.0]: https://github.com/Mournerliao/lumiere/compare/v0.3.2...v0.4.0
[0.3.2]: https://github.com/Mournerliao/lumiere/compare/v0.3.1...v0.3.2
[0.3.1]: https://github.com/Mournerliao/lumiere/compare/v0.3.0...v0.3.1
[0.3.0]: https://github.com/Mournerliao/lumiere/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/Mournerliao/lumiere/compare/v0.2.0-preview.1...v0.2.0
[0.2.0-preview.1]: https://github.com/Mournerliao/lumiere/compare/v0.1.0...v0.2.0-preview.1
[0.1.0]: https://github.com/Mournerliao/lumiere/releases/tag/v0.1.0
