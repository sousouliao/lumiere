use super::annotations::{InkColor, StrokeWidth};
use super::geometry::Rect;
use windows::{
    Win32::{Foundation::FALSE, Graphics::DirectWrite::*},
    core::{Result, w},
};

pub(crate) const TEXT_MIN_WRAP_DIP: f64 = 120.0;

/// Open text session. Marked IME text stays out of `text` until the composition
/// is committed through `WM_CHAR`.
#[derive(Clone, Debug, PartialEq)]
pub(crate) struct TextSession {
    pub replacing: Option<u64>,
    pub origin: (f64, f64),
    pub wrap_width: f64,
    pub text: String,
    pub marked: String,
    pub caret_utf16: usize,
    pub anchor_utf16: usize,
    pub color: InkColor,
    pub width: StrokeWidth,
    pub font_px: f32,
    baseline: String,
    pending_high: Option<u16>,
}

impl TextSession {
    pub fn begin_new(
        origin: (f64, f64),
        wrap_width: f64,
        color: InkColor,
        width: StrokeWidth,
        font_px: f32,
    ) -> Self {
        Self {
            replacing: None,
            origin,
            wrap_width,
            text: String::new(),
            marked: String::new(),
            caret_utf16: 0,
            anchor_utf16: 0,
            color,
            width,
            font_px,
            baseline: String::new(),
            pending_high: None,
        }
    }

    pub fn begin_editing(
        id: u64,
        origin: (f64, f64),
        wrap_width: f64,
        text: String,
        color: InkColor,
        width: StrokeWidth,
        font_px: f32,
    ) -> Self {
        let caret = utf16_len(&text);
        Self {
            replacing: Some(id),
            origin,
            wrap_width,
            baseline: text.clone(),
            text,
            marked: String::new(),
            caret_utf16: caret,
            anchor_utf16: caret,
            color,
            width,
            font_px,
            pending_high: None,
        }
    }

    pub fn revert_to_baseline(&mut self) {
        self.text.clone_from(&self.baseline);
        let caret = utf16_len(&self.text);
        self.caret_utf16 = caret;
        self.anchor_utf16 = caret;
        self.marked.clear();
        self.pending_high = None;
    }

    pub fn display(&self) -> TextDisplay {
        let units = utf16_units(&self.text);
        let caret = self.caret_utf16.min(units.len());
        let marked_units = utf16_units(&self.marked);
        let mut combined = Vec::with_capacity(units.len() + marked_units.len());
        combined.extend_from_slice(&units[..caret]);
        let marked_start = combined.len();
        combined.extend_from_slice(&marked_units);
        combined.extend_from_slice(&units[caret..]);
        let caret_in_display = if self.marked.is_empty() {
            self.caret_utf16.min(combined.len())
        } else {
            marked_start + marked_units.len()
        };
        TextDisplay {
            text: String::from_utf16_lossy(&combined),
            caret_utf16: caret_in_display,
            marked: (!marked_units.is_empty()).then_some((marked_start, marked_units.len())),
            selection: self.selection_range(units.len()),
        }
    }

    pub fn insert_str(&mut self, value: &str) {
        self.pending_high = None;
        self.marked.clear();
        let mut units = utf16_units(&self.text);
        let (start, end) = self.selection_bounds(units.len());
        let inserted = utf16_units(value);
        units.splice(start..end, inserted.iter().copied());
        let caret = start + inserted.len();
        self.text = String::from_utf16_lossy(&units);
        self.caret_utf16 = caret;
        self.anchor_utf16 = caret;
    }

    pub fn push_utf16_unit(&mut self, unit: u16) {
        if let Some(high) = self.pending_high.take() {
            if is_low_surrogate(unit) {
                let decoded = decode_surrogate(high, unit);
                self.insert_str(&decoded);
                return;
            }
        }
        if is_high_surrogate(unit) {
            self.pending_high = Some(unit);
            return;
        }
        if let Some(ch) = char::from_u32(u32::from(unit)) {
            self.insert_str(&ch.to_string());
        }
    }

    pub fn backspace(&mut self) {
        self.pending_high = None;
        self.marked.clear();
        let mut units = utf16_units(&self.text);
        let (start, end) = self.selection_bounds(units.len());
        if start != end {
            units.drain(start..end);
            self.finish_edit(units, start);
            return;
        }
        if start == 0 {
            return;
        }
        let mut drop_from = start - 1;
        if drop_from > 0
            && is_low_surrogate(units[drop_from])
            && is_high_surrogate(units[drop_from - 1])
        {
            drop_from -= 1;
        }
        units.drain(drop_from..start);
        self.finish_edit(units, drop_from);
    }

    pub fn delete_forward(&mut self) {
        self.pending_high = None;
        self.marked.clear();
        let mut units = utf16_units(&self.text);
        let (start, end) = self.selection_bounds(units.len());
        if start != end {
            units.drain(start..end);
            self.finish_edit(units, start);
            return;
        }
        if start >= units.len() {
            return;
        }
        let mut drop_to = start + 1;
        if is_high_surrogate(units[start])
            && drop_to < units.len()
            && is_low_surrogate(units[drop_to])
        {
            drop_to += 1;
        }
        units.drain(start..drop_to);
        self.finish_edit(units, start);
    }

    pub fn move_caret(&mut self, delta: i32, extending: bool) {
        self.pending_high = None;
        self.marked.clear();
        let units = utf16_units(&self.text);
        let mut caret = self.caret_utf16.min(units.len());
        let step = if delta < 0 { -1 } else { 1 };
        for _ in 0..delta.unsigned_abs() {
            caret = step_utf16(&units, caret, step);
        }
        self.caret_utf16 = caret;
        if !extending {
            self.anchor_utf16 = caret;
        }
    }

    pub fn move_to_edge(&mut self, end: bool, extending: bool) {
        self.pending_high = None;
        self.marked.clear();
        self.caret_utf16 = if end { utf16_len(&self.text) } else { 0 };
        if !extending {
            self.anchor_utf16 = self.caret_utf16;
        }
    }

    pub fn move_vertical(&mut self, down: bool) {
        let display = self.display();
        let Some((x, y, height)) = caret_metrics(
            &display.text,
            self.wrap_width,
            self.font_px,
            display.caret_utf16,
        ) else {
            return;
        };
        let target_y = if down {
            y + height + 1.0
        } else {
            (y - 1.0).max(0.0)
        };
        if let Some(index) =
            hit_test_index(&display.text, self.wrap_width, self.font_px, x, target_y)
        {
            self.caret_utf16 = index;
            self.anchor_utf16 = index;
            self.marked.clear();
        }
    }

    pub fn place_caret_at(&mut self, point: (f64, f64)) {
        let local_x = (point.0 - self.origin.0) as f32;
        let local_y = (point.1 - self.origin.1) as f32;
        let display = self.display();
        if let Some(index) = hit_test_index(
            &display.text,
            self.wrap_width,
            self.font_px,
            local_x.max(0.0),
            local_y.max(0.0),
        ) {
            self.caret_utf16 = index.min(utf16_len(&self.text));
            self.anchor_utf16 = self.caret_utf16;
            self.marked.clear();
        }
    }

    pub fn caret_point(&self) -> (f64, f64) {
        let display = self.display();
        if let Some((x, y, _)) = caret_metrics(
            &display.text,
            self.wrap_width,
            self.font_px,
            display.caret_utf16,
        ) {
            return (self.origin.0 + f64::from(x), self.origin.1 + f64::from(y));
        }
        (self.origin.0, self.origin.1)
    }

    pub fn contains_point(&self, point: (f64, f64), scale: f64) -> bool {
        let bounds = ink_rect(
            self.origin,
            self.wrap_width,
            &self.display().text,
            self.font_px,
        );
        let pad = 6.0 * scale;
        point.0 >= bounds.left - pad
            && point.0 <= bounds.right + pad
            && point.1 >= bounds.top - pad
            && point.1 <= bounds.bottom + pad
    }

    fn selection_bounds(&self, length: usize) -> (usize, usize) {
        let start = self.caret_utf16.min(self.anchor_utf16).min(length);
        let end = self.caret_utf16.max(self.anchor_utf16).min(length);
        (start, end)
    }

    fn selection_range(&self, length: usize) -> Option<(usize, usize)> {
        let (start, end) = self.selection_bounds(length);
        (end > start).then_some((start, end - start))
    }

    fn finish_edit(&mut self, units: Vec<u16>, caret: usize) {
        self.text = String::from_utf16_lossy(&units);
        self.caret_utf16 = caret;
        self.anchor_utf16 = caret;
    }
}

#[derive(Clone, Debug, PartialEq)]
pub(crate) struct TextDisplay {
    pub text: String,
    pub caret_utf16: usize,
    pub marked: Option<(usize, usize)>,
    pub selection: Option<(usize, usize)>,
}

pub(crate) fn text_frame(click: (f64, f64), selection: Rect, scale: f64) -> ((f64, f64), f64) {
    let minimum = TEXT_MIN_WRAP_DIP * scale.max(1.0);
    let y = click.1.clamp(selection.top, selection.bottom);
    let selection_width = selection.width().max(1.0);
    if selection_width <= minimum {
        return ((selection.left, y), selection_width);
    }
    let available = selection.right - click.0;
    if available >= minimum {
        return ((click.0, y), available);
    }
    ((selection.right - minimum, y), minimum)
}

pub(crate) fn text_is_blank(text: &str) -> bool {
    text.chars().all(char::is_whitespace)
}

pub(crate) fn ink_rect(origin: (f64, f64), wrap_width: f64, text: &str, font_px: f32) -> Rect {
    let (width, height) = measure(text, wrap_width, font_px)
        .unwrap_or_else(|| fallback_size(text, wrap_width, font_px));
    Rect {
        left: origin.0,
        top: origin.1,
        right: origin.0 + width.max(1.0),
        bottom: origin.1 + height.max(1.0),
    }
}

pub(crate) fn measure(text: &str, wrap_width: f64, font_px: f32) -> Option<(f64, f64)> {
    if text.is_empty() {
        return Some((1.0, f64::from(font_px) * 1.25));
    }
    let factory = shared_factory()?;
    // SAFETY: `factory` is a live shared DirectWrite factory.
    let layout = unsafe { create_layout(&factory, text, wrap_width, font_px) }.ok()?;
    // SAFETY: `layout` stays alive for this measurement.
    unsafe { layout_size(&layout, wrap_width, font_px) }.ok()
}

fn shared_factory() -> Option<IDWriteFactory> {
    // SAFETY: The shared DirectWrite factory is free-threaded and process-owned.
    unsafe { DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED).ok() }
}

pub(crate) unsafe fn create_layout(
    factory: &IDWriteFactory,
    text: &str,
    wrap_width: f64,
    font_px: f32,
) -> Result<IDWriteTextLayout> {
    // SAFETY: Caller owns the factory. The layout borrows it for drawing.
    unsafe {
        let format = factory.CreateTextFormat(
            w!("Segoe UI"),
            None,
            DWRITE_FONT_WEIGHT_REGULAR,
            DWRITE_FONT_STYLE_NORMAL,
            DWRITE_FONT_STRETCH_NORMAL,
            font_px.max(1.0),
            w!("en-us"),
        )?;
        format.SetWordWrapping(DWRITE_WORD_WRAPPING_WRAP)?;
        let units = utf16_units(text);
        factory.CreateTextLayout(
            &units,
            &format,
            wrap_width.max(1.0) as f32,
            (font_px.max(1.0) * 64.0).max(4096.0),
        )
    }
}

unsafe fn layout_size(
    layout: &IDWriteTextLayout,
    wrap_width: f64,
    font_px: f32,
) -> Result<(f64, f64)> {
    // SAFETY: `layout` is a live DirectWrite object.
    unsafe {
        let mut count = 0u32;
        let _ = layout.GetLineMetrics(None, &mut count);
        let height = if count == 0 {
            f64::from(font_px) * 1.25
        } else {
            let mut lines = vec![DWRITE_LINE_METRICS::default(); count as usize];
            layout.GetLineMetrics(Some(&mut lines), &mut count)?;
            lines
                .iter()
                .take(count as usize)
                .map(|line| f64::from(line.height))
                .sum::<f64>()
                .max(f64::from(font_px))
        };
        let mut metrics = DWRITE_TEXT_METRICS::default();
        layout.GetMetrics(&mut metrics)?;
        let width = f64::from(metrics.width).clamp(1.0, wrap_width.max(1.0));
        Ok((width, height.max(1.0)))
    }
}

fn caret_metrics(
    text: &str,
    wrap_width: f64,
    font_px: f32,
    caret: usize,
) -> Option<(f32, f32, f32)> {
    let factory = shared_factory()?;
    // SAFETY: `factory` is a live shared DirectWrite factory.
    let layout = unsafe { create_layout(&factory, text, wrap_width, font_px) }.ok()?;
    let mut x = 0.0f32;
    let mut y = 0.0f32;
    let mut hit = DWRITE_HIT_TEST_METRICS::default();
    // SAFETY: `layout` is a live DirectWrite object for this caret query.
    unsafe {
        layout
            .HitTestTextPosition(caret as u32, false, &mut x, &mut y, &mut hit)
            .ok()?;
    }
    let height = if hit.height > 0.0 {
        hit.height
    } else {
        font_px * 1.25
    };
    Some((x, y, height))
}

fn hit_test_index(text: &str, wrap_width: f64, font_px: f32, x: f32, y: f32) -> Option<usize> {
    if text.is_empty() {
        return Some(0);
    }
    let factory = shared_factory()?;
    // SAFETY: `factory` is a live shared DirectWrite factory.
    let layout = unsafe { create_layout(&factory, text, wrap_width, font_px) }.ok()?;
    let mut trailing = FALSE;
    let mut inside = FALSE;
    let mut hit = DWRITE_HIT_TEST_METRICS::default();
    // SAFETY: `layout` is a live DirectWrite object for this hit test.
    unsafe {
        layout
            .HitTestPoint(x, y, &mut trailing, &mut inside, &mut hit)
            .ok()?;
    }
    let mut index = hit.textPosition as usize;
    if trailing != FALSE {
        index += hit.length as usize;
    }
    Some(index)
}

fn fallback_size(text: &str, wrap_width: f64, font_px: f32) -> (f64, f64) {
    let line_height = f64::from(font_px) * 1.25;
    if text.is_empty() {
        return (1.0, line_height);
    }
    let lines = text.split('\n').count().max(1);
    let longest = text
        .split('\n')
        .map(|line| line.chars().count())
        .max()
        .unwrap_or(1);
    let width = (longest as f64 * f64::from(font_px) * 0.6)
        .min(wrap_width.max(1.0))
        .max(1.0);
    (width, line_height * lines as f64)
}

fn utf16_units(text: &str) -> Vec<u16> {
    text.encode_utf16().collect()
}

fn utf16_len(text: &str) -> usize {
    text.encode_utf16().count()
}

fn is_high_surrogate(unit: u16) -> bool {
    (0xD800..=0xDBFF).contains(&unit)
}

fn is_low_surrogate(unit: u16) -> bool {
    (0xDC00..=0xDFFF).contains(&unit)
}

fn decode_surrogate(high: u16, low: u16) -> String {
    let code = 0x10000 + (((u32::from(high) - 0xD800) << 10) | (u32::from(low) - 0xDC00));
    char::from_u32(code)
        .map(|ch| ch.to_string())
        .unwrap_or_else(|| "\u{FFFD}".to_string())
}

fn step_utf16(units: &[u16], index: usize, delta: i32) -> usize {
    if delta < 0 {
        if index == 0 {
            return 0;
        }
        let prev = index - 1;
        if prev > 0 && is_low_surrogate(units[prev]) && is_high_surrogate(units[prev - 1]) {
            return prev - 1;
        }
        return prev;
    }
    if index >= units.len() {
        return units.len();
    }
    if is_high_surrogate(units[index])
        && index + 1 < units.len()
        && is_low_surrogate(units[index + 1])
    {
        return index + 2;
    }
    index + 1
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn text_frame_keeps_a_minimum_wrap_inside_the_selection() {
        let selection = Rect {
            left: 0.0,
            top: 0.0,
            right: 400.0,
            bottom: 300.0,
        };
        let (origin, wrap) = text_frame((350.0, 40.0), selection, 1.0);
        assert!((origin.0 - 280.0).abs() < 0.01);
        assert!((wrap - 120.0).abs() < 0.01);

        let (origin, wrap) = text_frame((40.0, 40.0), selection, 1.0);
        assert!((origin.0 - 40.0).abs() < 0.01);
        assert!((wrap - 360.0).abs() < 0.01);

        let narrow = Rect {
            left: 10.0,
            top: 0.0,
            right: 80.0,
            bottom: 40.0,
        };
        let (origin, wrap) = text_frame((70.0, 12.0), narrow, 1.0);
        assert!((origin.0 - 10.0).abs() < 0.01);
        assert!((wrap - 70.0).abs() < 0.01);
    }

    #[test]
    fn session_revert_and_backspace_stay_inside_the_session() {
        let mut session = TextSession::begin_new(
            (0.0, 0.0),
            200.0,
            InkColor::Coral,
            StrokeWidth::Medium,
            22.0,
        );
        session.insert_str("Hi");
        session.backspace();
        assert_eq!(session.text, "H");
        session.revert_to_baseline();
        assert!(session.text.is_empty());
        assert!(session.marked.is_empty());
    }

    #[test]
    fn directwrite_wraps_a_long_line() {
        let font_px = 22.0;
        let wrap = 48.0;
        let long = "A".repeat(40);
        let laid = measure(&long, wrap, font_px).expect("DirectWrite layout");
        assert!(laid.0 <= wrap + 1.0);
        assert!(
            laid.1 > f64::from(font_px) * 1.8,
            "wrapped text must be taller than one line, got {}",
            laid.1
        );
        let single = measure("A", 400.0, font_px).expect("DirectWrite layout");
        assert!(single.1 < laid.1);
    }

    #[test]
    fn marked_text_is_preview_only() {
        let mut session =
            TextSession::begin_new((0.0, 0.0), 200.0, InkColor::Chalk, StrokeWidth::Large, 32.0);
        session.marked = "ni".to_string();
        let display = session.display();
        assert_eq!(display.text, "ni");
        assert_eq!(session.text, "");
        assert_eq!(display.marked, Some((0, 2)));
    }
}
