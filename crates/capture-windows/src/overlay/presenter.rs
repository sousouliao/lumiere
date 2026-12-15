use super::{
    annotations::{AnnotationKind, AnnotationStore, RenderStyle, draw_annotations},
    geometry::Rect,
    text::TextSession,
    theme::RenderResources,
    toolbar::{ToolbarLayout, ToolbarState},
};
use crate::graphics::Device;
use windows::{
    Win32::{
        Foundation::{E_FAIL, HWND},
        Graphics::{
            Direct2D::{Common::*, *},
            Direct3D::{Fxc::*, *},
            Direct3D11::*,
            DirectComposition::*,
            DirectWrite::*,
            Dxgi::{Common::*, *},
        },
    },
    core::{Error, Interface, Result, s, w},
};
use windows_numerics::Vector2;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(super) enum Phase {
    Hover,
    Drag,
    Ready,
    Capture,
}

pub(super) struct Presenter {
    coverage: Coverage,
    composition: Composition,
    plate: ID2D1Bitmap1,
    context: ID2D1DeviceContext,
    swap: IDXGISwapChain1,
    immediate: ID3D11DeviceContext,
    source: Option<ID3D11Texture2D>,
    target: ID3D11Texture2D,
    text_factory: IDWriteFactory,
    text: IDWriteTextFormat,
    status_text: IDWriteTextFormat,
    key_text: IDWriteTextFormat,
    resources: RenderResources,
    scale: f32,
    width: f32,
    height: f32,
}

impl Presenter {
    pub fn new(
        device: &Device,
        window: HWND,
        surface: &ID3D11Texture2D,
        width: u32,
        height: u32,
        scale: f32,
        white_scale: f32,
    ) -> Result<Self> {
        // SAFETY: The current worker owns the window, device/context, textures and all created COM resources.
        unsafe {
            let dxgi: IDXGIDevice = device.native.cast()?;
            let factory: IDXGIFactory2 = dxgi.GetAdapter()?.GetParent()?;
            let swap = factory.CreateSwapChainForComposition(
                &device.native,
                &DXGI_SWAP_CHAIN_DESC1 {
                    Width: width,
                    Height: height,
                    Format: DXGI_FORMAT_R16G16B16A16_FLOAT,
                    SampleDesc: DXGI_SAMPLE_DESC {
                        Count: 1,
                        Quality: 0,
                    },
                    BufferUsage: DXGI_USAGE_RENDER_TARGET_OUTPUT,
                    BufferCount: 2,
                    Scaling: DXGI_SCALING_STRETCH,
                    SwapEffect: DXGI_SWAP_EFFECT_FLIP_SEQUENTIAL,
                    AlphaMode: DXGI_ALPHA_MODE_PREMULTIPLIED,
                    ..Default::default()
                },
                None,
            )?;
            swap.cast::<IDXGISwapChain3>()?
                .SetColorSpace1(DXGI_COLOR_SPACE_RGB_FULL_G10_NONE_P709)?;
            let composition_device: IDCompositionDevice = DCompositionCreateDevice(&dxgi)?;
            let visual = composition_device.CreateVisual()?;
            visual.SetContent(&swap)?;
            let composition_target = composition_device.CreateTargetForHwnd(window, true)?;
            composition_target.SetRoot(&visual)?;
            composition_device.Commit()?;
            let target_texture = swap.GetBuffer::<ID3D11Texture2D>(0)?;
            let coverage = Coverage::new(&device.native, &target_texture, width, height)?;
            let context = D2D1CreateDevice(&dxgi, None)?
                .CreateDeviceContext(D2D1_DEVICE_CONTEXT_OPTIONS_NONE)?;
            let plate = context.CreateBitmapFromDxgiSurface(
                &swap.GetBuffer::<IDXGISurface>(0)?,
                Some(&D2D1_BITMAP_PROPERTIES1 {
                    pixelFormat: D2D1_PIXEL_FORMAT {
                        format: DXGI_FORMAT_R16G16B16A16_FLOAT,
                        alphaMode: D2D1_ALPHA_MODE_PREMULTIPLIED,
                    },
                    dpiX: 96.0,
                    dpiY: 96.0,
                    bitmapOptions: D2D1_BITMAP_OPTIONS_TARGET | D2D1_BITMAP_OPTIONS_CANNOT_DRAW,
                    ..Default::default()
                }),
            )?;
            context.SetTarget(&plate);
            context.SetDpi(96.0, 96.0);
            let text_factory: IDWriteFactory = DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED)?;
            let text = text_format(&text_factory, 11.0 * scale, DWRITE_FONT_WEIGHT_NORMAL)?;
            let status_text = text_format(&text_factory, 12.0 * scale, DWRITE_FONT_WEIGHT_MEDIUM)?;
            let key_text = text_format(&text_factory, 10.0 * scale, DWRITE_FONT_WEIGHT_MEDIUM)?;
            let resources = RenderResources::new(&context, white_scale, false)?;
            Ok(Self {
                coverage,
                composition: Composition {
                    visual,
                    _target: composition_target,
                    _device: composition_device,
                },
                plate,
                context,
                swap,
                immediate: device.context.clone(),
                source: Some(surface.clone()),
                target: target_texture,
                text_factory,
                text,
                status_text,
                key_text,
                resources,
                scale,
                width: width as f32,
                height: height as f32,
            })
        }
    }

    #[allow(clippy::too_many_arguments)]
    pub fn draw(
        &self,
        selection: Option<Rect>,
        pointer: (f64, f64),
        phase: Phase,
        annotations: &AnnotationStore,
        draft: Option<&AnnotationKind>,
        text_session: Option<&TextSession>,
        toolbar: Option<(&ToolbarState, &ToolbarLayout)>,
    ) -> Result<()> {
        self.render(
            selection,
            pointer,
            phase,
            annotations,
            draft,
            text_session,
            toolbar,
        )?;
        // SAFETY: The worker owns the completed swap-chain back buffer.
        unsafe { self.swap.Present(0, DXGI_PRESENT::default()).ok() }
    }

    #[allow(clippy::too_many_arguments)]
    fn render(
        &self,
        selection: Option<Rect>,
        pointer: (f64, f64),
        phase: Phase,
        annotations: &AnnotationStore,
        draft: Option<&AnnotationKind>,
        text_session: Option<&TextSession>,
        toolbar: Option<(&ToolbarState, &ToolbarLayout)>,
    ) -> Result<()> {
        let capturing = phase == Phase::Capture;
        let ready = phase == Phase::Ready;
        let source = self.source.as_ref().ok_or_else(|| {
            windows::core::Error::new(
                windows::Win32::Foundation::E_FAIL,
                "No frozen Region surface",
            )
        })?;
        let scale = self.scale;
        let valid = selection.is_some_and(|r| r.is_valid_selection(f64::from(scale)));
        let hint = (!capturing && !ready)
            .then(|| {
                let mut segments = Vec::with_capacity(3);
                if selection.is_none() {
                    segments.push(PillSegment::Text("Drag to select", PillTone::Primary));
                } else if phase == Phase::Hover {
                    segments.push(PillSegment::Text("Click to annotate", PillTone::Primary));
                    segments.push(PillSegment::Text(
                        "Double-click to capture",
                        PillTone::Primary,
                    ));
                } else if valid {
                    segments.push(PillSegment::Text("Release to annotate", PillTone::Primary));
                } else {
                    segments.push(PillSegment::Text("Keep dragging", PillTone::Primary));
                }
                segments.push(PillSegment::KeyShortcut {
                    key: "Esc",
                    label: "Cancel",
                });
                self.pill(
                    &segments,
                    &self.text,
                    PillStyle {
                        padding: (12.0, 6.0),
                        radius: 8.0,
                        divider_gap: 10.0,
                        divider_inset: 6.0,
                        dot: false,
                    },
                )
            })
            .transpose()?;
        let readout = selection
            .map(|r| {
                let crop = r.crop(
                    (f64::from(self.width), f64::from(self.height)),
                    (self.width as u32, self.height as u32),
                );
                if capturing {
                    self.pill(
                        &[PillSegment::Text("Capturing…", PillTone::Primary)],
                        &self.status_text,
                        PillStyle {
                            padding: (10.0, 7.0),
                            radius: 7.0,
                            divider_gap: 0.0,
                            divider_inset: 0.0,
                            dot: true,
                        },
                    )
                } else if let Some(crop) = crop {
                    let size_label = format!("{} × {}", crop.width, crop.height);
                    let tone = if valid {
                        PillTone::Primary
                    } else {
                        PillTone::Caution
                    };
                    let mut segments = vec![PillSegment::Text(&size_label, tone)];
                    if !valid {
                        segments.push(PillSegment::Text("Too small", PillTone::Caution));
                    }
                    self.pill(
                        &segments,
                        &self.text,
                        PillStyle {
                            padding: (8.0, 5.0),
                            radius: 6.0,
                            divider_gap: 8.0,
                            divider_inset: 5.0,
                            dot: false,
                        },
                    )
                } else {
                    self.pill(
                        &[PillSegment::Text("Too small", PillTone::Caution)],
                        &self.text,
                        PillStyle {
                            padding: (8.0, 5.0),
                            radius: 6.0,
                            divider_gap: 0.0,
                            divider_inset: 0.0,
                            dot: false,
                        },
                    )
                }
            })
            .transpose()?;

        // SAFETY: All drawing resources belong to this worker; geometry is bounded to the target.
        unsafe {
            let c = &self.context;
            // Same-size FP16 GPU copy preserves scRGB, including HDR and negative values.
            // Only this composition plate receives UI; the frozen source is read-only.
            self.immediate.CopyResource(&self.target, source);
            // Coverage is sealed before Direct2D so translucency is baked into RGB.
            self.seal_coverage()?;
            c.BeginDraw();
            let draw_result = (|| -> Result<()> {
                if let Some(r) = selection.filter(|_| phase != Phase::Hover) {
                    // Dim only outside the selection; the four rectangles never overlap.
                    let fill = |bounds: D2D_RECT_F| {
                        if bounds.right > bounds.left && bounds.bottom > bounds.top {
                            c.FillRectangle(&bounds, &self.resources.dim_outer);
                        }
                    };
                    let (left, top, right, bottom) =
                        (r.left as f32, r.top as f32, r.right as f32, r.bottom as f32);
                    fill(rect(0.0, 0.0, self.width, top));
                    fill(rect(0.0, top, left, bottom));
                    fill(rect(right, top, self.width, bottom));
                    fill(rect(0.0, bottom, self.width, self.height));

                    if (ready || capturing)
                        && (annotations.has_annotations()
                            || draft.is_some()
                            || text_session.is_some())
                    {
                        draw_annotations(
                            c,
                            &self.resources,
                            &self.text_factory,
                            r,
                            annotations,
                            if capturing { None } else { draft },
                            if capturing { None } else { text_session },
                            RenderStyle {
                                origin: (0.0, 0.0),
                                scale,
                                show_selection_chrome: !capturing,
                            },
                        )?;
                    }
                }

                if !capturing && !ready && (selection.is_none() || !valid) {
                    c.DrawLine(
                        Vector2 {
                            X: pointer.0 as f32,
                            Y: 0.0,
                        },
                        Vector2 {
                            X: pointer.0 as f32,
                            Y: self.height,
                        },
                        &self.resources.accent_base,
                        scale,
                        None,
                    );
                    c.DrawLine(
                        Vector2 {
                            X: 0.0,
                            Y: pointer.1 as f32,
                        },
                        Vector2 {
                            X: self.width,
                            Y: pointer.1 as f32,
                        },
                        &self.resources.accent_base,
                        scale,
                        None,
                    );
                }

                if let Some(r) = selection {
                    // Keep the 1 DIP stroke inside the crop, including at display edges.
                    let inset = scale.min((r.right - r.left).min(r.bottom - r.top) as f32) / 2.0;
                    c.DrawRectangle(
                        &rect(
                            r.left as f32 + inset,
                            r.top as f32 + inset,
                            r.right as f32 - inset,
                            r.bottom as f32 - inset,
                        ),
                        if valid {
                            &self.resources.accent_base
                        } else {
                            &self.resources.caution
                        },
                        inset * 2.0,
                        None,
                    );

                    if ready {
                        let half = 3.0 * scale;
                        for (_, pos) in r.handle_points() {
                            let hx = (pos.0 as f32).clamp(half, (self.width - half).max(half));
                            let hy = (pos.1 as f32).clamp(half, (self.height - half).max(half));
                            let handle_rect = rect(hx - half, hy - half, hx + half, hy + half);
                            c.FillRectangle(&handle_rect, &self.resources.text_primary);
                            c.DrawRectangle(&handle_rect, &self.resources.accent_base, scale, None);
                        }
                    }

                    if let Some(pill) = &readout {
                        let edge = 8.0 * scale;
                        let x =
                            (r.left as f32).clamp(edge, (self.width - pill.width - edge).max(edge));
                        let y = if ready {
                            let above = r.top as f32 - edge - pill.height;
                            if above >= edge {
                                above
                            } else {
                                (r.top as f32 + edge)
                                    .clamp(edge, (self.height - pill.height - edge).max(edge))
                            }
                        } else {
                            let below = r.bottom as f32 + edge;
                            let bottom_limit = self.height
                                - 16.0 * scale
                                - hint.as_ref().map_or(0.0, |hint| hint.height + edge);
                            if below + pill.height <= bottom_limit {
                                below
                            } else {
                                (r.top as f32 - edge - pill.height)
                                    .clamp(edge, (self.height - pill.height - edge).max(edge))
                            }
                        };
                        self.draw_pill(pill, (x, y), capturing);
                    }
                }

                if let Some(hint) = &hint {
                    self.draw_pill(
                        hint,
                        (
                            ((self.width - hint.width) / 2.0).max(0.0),
                            (self.height - 16.0 * scale - hint.height).max(0.0),
                        ),
                        false,
                    );
                }

                if ready && let Some((tb_state, tb_layout)) = toolbar {
                    tb_layout.draw(
                        c,
                        &self.resources,
                        &self.text_factory,
                        &self.text,
                        (tb_state, annotations, scale),
                    )?;
                }
                Ok(())
            })();
            let end_result = c.EndDraw(None, None);
            draw_result?;
            end_result
        }
    }

    pub fn attach(
        &mut self,
        surface: &ID3D11Texture2D,
        scale: f32,
        white_scale: f32,
    ) -> Result<()> {
        self.detach();
        if self.scale != scale {
            self.text = text_format(&self.text_factory, 11.0 * scale, DWRITE_FONT_WEIGHT_NORMAL)?;
            self.status_text =
                text_format(&self.text_factory, 12.0 * scale, DWRITE_FONT_WEIGHT_MEDIUM)?;
            self.key_text =
                text_format(&self.text_factory, 10.0 * scale, DWRITE_FONT_WEIGHT_MEDIUM)?;
            self.scale = scale;
        }
        self.resources.update_white_scale(white_scale)?;
        self.source = Some(surface.clone());
        Ok(())
    }

    fn measure_text(
        &self,
        text: &str,
        format: &IDWriteTextFormat,
    ) -> Result<(IDWriteTextLayout, f32, f32)> {
        let utf16: Vec<u16> = text.encode_utf16().collect();
        // SAFETY: Text/layout resources are worker-owned; input lives through layout creation.
        unsafe {
            let layout =
                self.text_factory
                    .CreateTextLayout(&utf16, format, self.width, self.height)?;
            let mut metrics = DWRITE_TEXT_METRICS::default();
            layout.GetMetrics(&mut metrics)?;
            Ok((
                layout,
                metrics.widthIncludingTrailingWhitespace.ceil(),
                metrics.height.ceil(),
            ))
        }
    }

    fn pill(
        &self,
        segments: &[PillSegment<'_>],
        format: &IDWriteTextFormat,
        style: PillStyle,
    ) -> Result<Pill> {
        let (padding_x, padding_y) = (style.padding.0 * self.scale, style.padding.1 * self.scale);
        let divider_gap = style.divider_gap * self.scale;
        let divider_inset = style.divider_inset * self.scale;
        let cap_pad_x = 5.0 * self.scale;
        let cap_pad_y = 2.0 * self.scale;
        let key_gap = 6.0 * self.scale;

        let mut measured = Vec::with_capacity(segments.len());
        let mut content_width = 0.0f32;
        let mut content_height = 0.0f32;

        for (index, segment) in segments.iter().enumerate() {
            if index > 0 {
                content_width += divider_gap * 2.0 + self.scale;
            }
            match *segment {
                PillSegment::Text(label, tone) => {
                    let (layout, width, height) = self.measure_text(label, format)?;
                    content_width += width;
                    content_height = content_height.max(height);
                    measured.push(MeasuredSegment::Text {
                        layout,
                        width,
                        height,
                        tone,
                    });
                }
                PillSegment::KeyShortcut { key, label } => {
                    let (key_layout, key_w, key_h) = self.measure_text(key, &self.key_text)?;
                    let (label_layout, label_w, label_h) = self.measure_text(label, format)?;
                    let cap_w = key_w + cap_pad_x * 2.0;
                    let cap_h = key_h + cap_pad_y * 2.0;
                    let seg_w = cap_w + key_gap + label_w;
                    let seg_h = cap_h.max(label_h);
                    content_width += seg_w;
                    content_height = content_height.max(seg_h);
                    measured.push(MeasuredSegment::KeyShortcut {
                        key_layout,
                        key_size: (key_w, key_h),
                        cap_size: (cap_w, cap_h),
                        label_layout,
                        label_height: label_h,
                        gap: key_gap,
                        width: seg_w,
                    });
                }
            }
        }

        Ok(Pill {
            segments: measured,
            width: content_width
                + padding_x * 2.0
                + if style.dot { 17.0 * self.scale } else { 0.0 },
            height: content_height + padding_y * 2.0,
            padding: (padding_x, padding_y),
            radius: style.radius * self.scale,
            divider_gap,
            divider_inset,
        })
    }

    fn tone_brush(&self, tone: PillTone) -> &ID2D1SolidColorBrush {
        match tone {
            PillTone::Primary => &self.resources.text_primary,
            PillTone::Caution => &self.resources.caution,
        }
    }

    fn draw_pill(&self, pill: &Pill, position: (f32, f32), dot: bool) {
        // SAFETY: Called only inside the worker's BeginDraw/EndDraw pair with owned resources.
        unsafe {
            let (x, y) = position;
            let rounded = D2D1_ROUNDED_RECT {
                rect: rect(x, y, x + pill.width, y + pill.height),
                radiusX: pill.radius,
                radiusY: pill.radius,
            };
            self.context
                .FillRoundedRectangle(&rounded, &self.resources.bar_bg);
            self.context.DrawRoundedRectangle(
                &rounded,
                &self.resources.border_default,
                self.scale,
                None,
            );
            if dot {
                self.context.FillEllipse(
                    &D2D1_ELLIPSE {
                        point: Vector2 {
                            X: x + pill.padding.0 + 3.5 * self.scale,
                            Y: y + pill.height / 2.0,
                        },
                        radiusX: 3.5 * self.scale,
                        radiusY: 3.5 * self.scale,
                    },
                    &self.resources.accent_base,
                );
            }

            let mid_y = y + pill.height / 2.0;
            let mut cursor_x = x + pill.padding.0 + if dot { 15.0 * self.scale } else { 0.0 };

            for (index, segment) in pill.segments.iter().enumerate() {
                if index > 0 {
                    let divider_x = cursor_x + pill.divider_gap + self.scale * 0.5;
                    self.context.DrawLine(
                        Vector2 {
                            X: divider_x,
                            Y: y + pill.divider_inset,
                        },
                        Vector2 {
                            X: divider_x,
                            Y: y + pill.height - pill.divider_inset,
                        },
                        &self.resources.border_default,
                        self.scale,
                        None,
                    );
                    cursor_x += pill.divider_gap * 2.0 + self.scale;
                }

                match segment {
                    MeasuredSegment::Text {
                        layout,
                        width,
                        height,
                        tone,
                    } => {
                        self.context.DrawTextLayout(
                            Vector2 {
                                X: cursor_x,
                                Y: mid_y - height / 2.0,
                            },
                            layout,
                            self.tone_brush(*tone),
                            D2D1_DRAW_TEXT_OPTIONS_NONE,
                        );
                        cursor_x += width;
                    }
                    MeasuredSegment::KeyShortcut {
                        key_layout,
                        key_size,
                        cap_size,
                        label_layout,
                        label_height,
                        gap,
                        width,
                    } => {
                        let cap_top = mid_y - cap_size.1 / 2.0;
                        let cap_rect = D2D1_ROUNDED_RECT {
                            rect: rect(
                                cursor_x,
                                cap_top,
                                cursor_x + cap_size.0,
                                cap_top + cap_size.1,
                            ),
                            radiusX: 4.0 * self.scale,
                            radiusY: 4.0 * self.scale,
                        };
                        self.context
                            .FillRoundedRectangle(&cap_rect, &self.resources.subbar_bg);
                        self.context.DrawRoundedRectangle(
                            &cap_rect,
                            &self.resources.border_default,
                            self.scale,
                            None,
                        );
                        self.context.DrawTextLayout(
                            Vector2 {
                                X: cursor_x + (cap_size.0 - key_size.0) / 2.0,
                                Y: mid_y - key_size.1 / 2.0,
                            },
                            key_layout,
                            &self.resources.text_primary,
                            D2D1_DRAW_TEXT_OPTIONS_NONE,
                        );
                        self.context.DrawTextLayout(
                            Vector2 {
                                X: cursor_x + cap_size.0 + gap,
                                Y: mid_y - label_height / 2.0,
                            },
                            label_layout,
                            &self.resources.text_secondary,
                            D2D1_DRAW_TEXT_OPTIONS_NONE,
                        );
                        cursor_x += width;
                    }
                }
            }
        }
    }

    pub fn detach(&mut self) {
        // SAFETY: Worker-exclusive context use; release bindings before dropping its frozen texture.
        unsafe {
            self.immediate.ClearState();
            self.immediate.Flush();
        }
        self.source = None;
    }
}

#[derive(Clone, Copy)]
enum PillTone {
    Primary,
    Caution,
}

#[derive(Clone, Copy)]
struct PillStyle {
    padding: (f32, f32),
    radius: f32,
    divider_gap: f32,
    divider_inset: f32,
    dot: bool,
}

enum PillSegment<'a> {
    Text(&'a str, PillTone),
    KeyShortcut { key: &'a str, label: &'a str },
}

enum MeasuredSegment {
    Text {
        layout: IDWriteTextLayout,
        width: f32,
        height: f32,
        tone: PillTone,
    },
    KeyShortcut {
        key_layout: IDWriteTextLayout,
        key_size: (f32, f32),
        cap_size: (f32, f32),
        label_layout: IDWriteTextLayout,
        label_height: f32,
        gap: f32,
        width: f32,
    },
}

struct Pill {
    segments: Vec<MeasuredSegment>,
    width: f32,
    height: f32,
    padding: (f32, f32),
    radius: f32,
    divider_gap: f32,
    divider_inset: f32,
}

fn text_format(
    factory: &IDWriteFactory,
    size: f32,
    weight: DWRITE_FONT_WEIGHT,
) -> Result<IDWriteTextFormat> {
    // SAFETY: The factory and returned format remain owned by the current worker.
    unsafe {
        let format = factory.CreateTextFormat(
            w!("Inter"),
            None,
            weight,
            DWRITE_FONT_STYLE_NORMAL,
            DWRITE_FONT_STRETCH_NORMAL,
            size,
            w!("en-us"),
        )?;
        format.SetWordWrapping(DWRITE_WORD_WRAPPING_NO_WRAP)?;
        Ok(format)
    }
}

impl Drop for Presenter {
    fn drop(&mut self) {
        // SAFETY: Release D2D, visual, and pipeline references before the owned swap chain.
        unsafe {
            self.context.SetTarget(None);
            let _ = self.composition.visual.SetContent(None);
            self.immediate.ClearState();
            self.immediate.Flush();
        }
    }
}

struct Composition {
    visual: IDCompositionVisual,
    // The target and device stay alive for the visual. Nothing else reads them.
    _target: IDCompositionTarget,
    _device: IDCompositionDevice,
}

struct Coverage {
    vertex: ID3D11VertexShader,
    pixel: ID3D11PixelShader,
    blend: ID3D11BlendState,
    view: ID3D11RenderTargetView,
    width: f32,
    height: f32,
}

impl Coverage {
    fn new(
        device: &ID3D11Device,
        target: &ID3D11Texture2D,
        width: u32,
        height: u32,
    ) -> Result<Self> {
        // SAFETY: The worker owns the device and the swap-chain buffer these objects reference.
        unsafe {
            let vertex_blob = compile_coverage(s!("vs_main"), s!("vs_4_0"))?;
            let pixel_blob = compile_coverage(s!("ps_main"), s!("ps_4_0"))?;
            let mut vertex = None;
            device.CreateVertexShader(blob_bytes(&vertex_blob), None, Some(&mut vertex))?;
            let mut pixel = None;
            device.CreatePixelShader(blob_bytes(&pixel_blob), None, Some(&mut pixel))?;
            let mut blend_desc = D3D11_BLEND_DESC::default();
            blend_desc.RenderTarget[0] = D3D11_RENDER_TARGET_BLEND_DESC {
                BlendEnable: windows::core::BOOL(1),
                SrcBlend: D3D11_BLEND_ZERO,
                DestBlend: D3D11_BLEND_ONE,
                BlendOp: D3D11_BLEND_OP_ADD,
                SrcBlendAlpha: D3D11_BLEND_ONE,
                DestBlendAlpha: D3D11_BLEND_ZERO,
                BlendOpAlpha: D3D11_BLEND_OP_ADD,
                RenderTargetWriteMask: D3D11_COLOR_WRITE_ENABLE_ALL.0 as u8,
            };
            let mut blend = None;
            device.CreateBlendState(&blend_desc, Some(&mut blend))?;
            let mut view = None;
            device.CreateRenderTargetView(target, None, Some(&mut view))?;
            Ok(Self {
                vertex: vertex.ok_or_else(|| Error::new(E_FAIL, "No coverage vertex shader"))?,
                pixel: pixel.ok_or_else(|| Error::new(E_FAIL, "No coverage pixel shader"))?,
                blend: blend.ok_or_else(|| Error::new(E_FAIL, "No coverage blend state"))?,
                view: view.ok_or_else(|| Error::new(E_FAIL, "No coverage render target"))?,
                width: width as f32,
                height: height as f32,
            })
        }
    }
}

impl Presenter {
    fn seal_coverage(&self) -> Result<()> {
        // SAFETY: The worker owns the plate, the coverage pipeline, and this immediate context.
        unsafe {
            self.context.SetTarget(None);
            let views = [Some(self.coverage.view.clone())];
            self.immediate.OMSetRenderTargets(Some(&views), None);
            self.immediate.RSSetViewports(Some(&[D3D11_VIEWPORT {
                TopLeftX: 0.0,
                TopLeftY: 0.0,
                Width: self.coverage.width,
                Height: self.coverage.height,
                MinDepth: 0.0,
                MaxDepth: 1.0,
            }]));
            self.immediate
                .OMSetBlendState(&self.coverage.blend, None, 0xffff_ffff);
            self.immediate.IASetInputLayout(None);
            self.immediate
                .IASetPrimitiveTopology(D3D_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
            self.immediate.VSSetShader(&self.coverage.vertex, None);
            self.immediate.PSSetShader(&self.coverage.pixel, None);
            self.immediate.Draw(3, 0);
            self.immediate.OMSetRenderTargets(None, None);
            self.immediate.OMSetBlendState(None, None, 0xffff_ffff);
            self.immediate.VSSetShader(None, None);
            self.immediate.PSSetShader(None, None);
            self.immediate.Flush();
            self.context.SetTarget(&self.plate);
        }
        Ok(())
    }
}

const COVERAGE_HLSL: &[u8] = b"\
struct VsOut { float4 position : SV_Position; };
VsOut vs_main(uint id : SV_VertexID) {
    VsOut output;
    float2 uv = float2(float((id << 1) & 2), float(id & 2));
    output.position = float4(uv.x * 2.0 - 1.0, 1.0 - uv.y * 2.0, 0.0, 1.0);
    return output;
}
float4 ps_main() : SV_Target { return float4(0.0, 0.0, 0.0, 1.0); }
";

fn compile_coverage(
    entry: windows::core::PCSTR,
    profile: windows::core::PCSTR,
) -> Result<ID3DBlob> {
    let mut code = None;
    let mut errors = None;
    // SAFETY: The HLSL bytes outlive this call. The compiler writes into the local blobs.
    let compiled = unsafe {
        D3DCompile(
            COVERAGE_HLSL.as_ptr().cast(),
            COVERAGE_HLSL.len(),
            s!("coverage.hlsl"),
            None,
            None::<&ID3DInclude>,
            entry,
            profile,
            D3DCOMPILE_OPTIMIZATION_LEVEL3,
            0,
            &mut code,
            Some(&mut errors),
        )
    };
    if let Err(error) = compiled {
        let detail = errors
            .as_ref()
            .map(|blob| String::from_utf8_lossy(blob_bytes(blob)).trim().to_string());
        return Err(Error::new(
            error.code(),
            detail.unwrap_or_else(|| error.to_string()),
        ));
    }
    code.ok_or_else(|| Error::new(E_FAIL, "Coverage shader produced no bytecode"))
}

fn blob_bytes(blob: &ID3DBlob) -> &[u8] {
    // SAFETY: `blob` is a live compiler output. The slice is only used while that blob is borrowed.
    unsafe { std::slice::from_raw_parts(blob.GetBufferPointer().cast(), blob.GetBufferSize()) }
}

fn rect(left: f32, top: f32, right: f32, bottom: f32) -> D2D_RECT_F {
    D2D_RECT_F {
        left,
        top,
        right,
        bottom,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{
        capture::FrozenFrame,
        graphics::{display_color, rgba16f_to_rgba8},
        interop::{Apartment, DpiScope, cursor_monitor},
        overlay::Overlay,
    };
    use half::f16;
    use windows::Win32::System::WinRT::RO_INIT_MULTITHREADED;

    #[test]
    #[ignore = "Real D3D/Direct2D FP16 presentation/readback; run explicitly"]
    fn fp16_preview_preserves_background_and_png_bytes() {
        let _apartment = Apartment::initialize(RO_INIT_MULTITHREADED).unwrap();
        let _dpi = DpiScope::physical_coordinates().unwrap();
        let device = Device::create().unwrap();
        let monitor = cursor_monitor().unwrap();
        let display = display_color(&monitor).unwrap();
        println!(
            "GPU fixture target: {}, range={:?}, outputScale={}",
            monitor.name, display.range, display.scale
        );
        let texture = device.texture(128, 96, false).unwrap();
        let pack = |values: [f32; 4]| -> Vec<u8> {
            values
                .into_iter()
                .flat_map(|v| f16::from_f32(v).to_le_bytes())
                .collect()
        };
        let pixel = pack([1.5, 0.25, -0.25, 1.0]);
        let source = pixel.repeat(128 * 96);
        // SAFETY: Owned same-size texture, initialized bytes and tightly packed FP16 rows.
        unsafe {
            device
                .context
                .UpdateSubresource(&texture, 0, None, source.as_ptr().cast(), 128 * 8, 0)
        };
        let frame = FrozenFrame {
            texture,
            width: 128,
            height: 96,
            color: display,
            monitor,
        };
        let overlay = Overlay::new(&frame).unwrap();
        let mut presenter =
            Presenter::new(&device, overlay.window.0, &frame.texture, 128, 96, 1.0, 1.0).unwrap();
        let expected_pixel = |bytes: &[u8], x: usize, y: usize| {
            bytes[(y * 128 + x) * 8..(y * 128 + x + 1) * 8].to_vec()
        };
        let store = AnnotationStore::default();
        for output_scale in [1.0, 0.25] {
            let baseline =
                crate::delivery::encode_png(128, 96, &rgba16f_to_rgba8(&source, 128, output_scale))
                    .unwrap();
            presenter
                .attach(&frame.texture, 1.0, output_scale.recip())
                .unwrap();
            let selection = Some(Rect {
                left: 16.0,
                top: 16.0,
                right: 80.0,
                bottom: 56.0,
            });
            for (selection, phase) in [
                (None, Phase::Hover),
                (selection, Phase::Hover),
                (selection, Phase::Drag),
                (selection, Phase::Ready),
                (selection, Phase::Capture),
                (None, Phase::Hover),
            ] {
                // Read before Present rotates the flip-model back buffers.
                presenter
                    .render(selection, (-1.0, -1.0), phase, &store, None, None, None)
                    .unwrap();
                let rendered = device.readback(&presenter.target, 128, 96, None).unwrap();
                assert_eq!(
                    expected_pixel(&rendered, 40, 40),
                    pixel,
                    "Unmasked scRGB pixels must retain HDR and negative values"
                );
                if selection.is_some() && phase != Phase::Hover {
                    let outside = expected_pixel(&rendered, 100, 90);
                    let red = f16::from_le_bytes([outside[0], outside[1]]).to_f32();
                    let alpha = f16::from_le_bytes([outside[6], outside[7]]).to_f32();
                    assert!(
                        (red - 1.5 * 0.45).abs() < 0.002,
                        "Mask must dim only the composition target"
                    );
                    assert!((alpha - 1.0).abs() < 0.002, "Masked coverage stays opaque");
                } else {
                    assert_eq!(
                        expected_pixel(&rendered, 100, 90),
                        pixel,
                        "No residual mask on the next draw"
                    );
                }
                let retained = device.readback(&frame.texture, 128, 96, None).unwrap();
                assert_eq!(retained, source);
                assert_eq!(
                    crate::delivery::encode_png(
                        128,
                        96,
                        &rgba16f_to_rgba8(&retained, 128, output_scale)
                    )
                    .unwrap(),
                    baseline
                );
            }
        }
        let partial = pack([1.5, 0.25, -0.25, 0.25]);
        let partial_source = partial.repeat(128 * 96);
        // SAFETY: Same owned texture and tightly packed FP16 rows as the fixture above.
        unsafe {
            device.context.UpdateSubresource(
                &frame.texture,
                0,
                None,
                partial_source.as_ptr().cast(),
                128 * 8,
                0,
            );
        }
        presenter.attach(&frame.texture, 1.0, 1.0).unwrap();
        presenter
            .render(None, (-1.0, -1.0), Phase::Hover, &store, None, None, None)
            .unwrap();
        let sealed = device.readback(&presenter.target, 128, 96, None).unwrap();
        let expect = pack([1.5, 0.25, -0.25, 1.0]);
        assert_eq!(
            expected_pixel(&sealed, 40, 40),
            expect,
            "Coverage seal forces alpha to 1 without changing scRGB color"
        );
    }
}
