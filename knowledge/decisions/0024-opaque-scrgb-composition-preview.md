# 0024: Opaque scRGB Composition for the Region Preview

Date: 2026-12-15

Tracking: [GitHub Issue #38](https://github.com/sousouliao/lumiere/issues/38)

Status: Implemented in the presenter. Absence of the NVIDIA Alt+Z banner, and HDR
freeze appearance, are not hardware-verified.

## Decision

Windows Region preview still presents the retained WGC RGBA16F/scRGB frame at full
resolution with `RGB_FULL_G10_NONE_P709`. That frame is still neither tone-mapped
nor normalized a second time. The swap chain is no longer an HWND flip chain.

The preview window is a composition surface (`WS_EX_NOREDIRECTIONBITMAP`). The
presenter creates the FP16 flip-sequential swap chain with
`CreateSwapChainForComposition` and `DXGI_ALPHA_MODE_PREMULTIPLIED`, binds it to
a DirectComposition visual, and commits that tree once. Each redraw copies the
frozen texture, forces coverage alpha to 1 without changing RGB, then draws
selection UI with premultiplied source-over into that opaque plate. `Present`
submits the plate. There is no HWND flip fallback.

MailCraft associated premultiplied composition, on one maximized ordinary window,
with leaving NVIDIA's game classification. That log is not a Lumiere observation,
and DXGI does not define alpha mode as a switch that disables independent flip.
Opaque coverage is the local reason the plate stays a replacement: source-over
with alpha 1 does not become additive for scRGB values above 1, and a dimmed
region does not show the live desktop. Dimming, spotlight veils, and toolbar
translucency stay in the RGB values. Brush values do not change.

Export is unchanged: crop the same frozen texture and run the existing sRGB
Visual Match conversion. Display capture does not create this window.

This supersedes only the HWND independent-flip mechanism in
[ADR 0022](0022-fp16-native-region-preview.md). ADR 0022 still owns the scRGB
preview invariant and the export boundary. The research record is
[nvidia-overlay-altz-banner.md](../research/nvidia-overlay-altz-banner.md).

## Rationale And Trade-offs

A monitor-sized HWND flip present can be promoted to independent flip. That
promotion scans the frozen frame out without a second composition pass. MailCraft's
log associated the same promotion with the NVIDIA Alt+Z banner; NVIDIA has not
published that rule, and Lumiere has not reproduced it. Composition with
premultiplied alpha is the change that log associated with leaving the
classification.
On an opaque plate, source-over with alpha 1 replaces the destination, so scRGB
highlights and negative values stay in the color channels.

The swap-chain buffer cannot be a UAV, so coverage is sealed with one blended
draw that writes alpha only. A second full-frame FP16 target is unnecessary.

If the frozen picture no longer matches the desktop, this presentation change is
wrong even when the exported PNG is unchanged. That hardware check is still open.
Do not record the banner as fixed, and do not keep the composition path, until a
named Windows machine shows both: no Alt+Z banner, and a freeze that is only still.

## Verification Boundary

The GPU fixture checks unmasked scRGB pixels, the existing outside-mask scale,
opaque coverage after a partial-alpha source and after the mask, and unchanged
source PNG bytes. It does not run in ordinary CI. Banner absence and HDR stillness
require a named Windows machine and are not claimed here.
