//! Pure text-inpaint kernels as a light C ABI crate (no tokio, no FRB).
//!
//! Exact port of `lib/foundation/image_translation/inpaint.dart` (+
//! `inpaint_analysis.dart`): `computeMask` / `eraseWithMask` /
//! `fillWithBackground` / `_fillPattern` / `_fillNearest` / `_relax` (+ helpers).
//! Keeps legacy v1 C symbols intact (`inpaint_version() == 1`) alongside v2
//! symbols that pass neighboring text regions, `flat_fill`, and `background_color`.

use std::collections::{HashMap, HashSet};

const INF: i32 = 1 << 29;
const MIN_MARGIN: i32 = 24;

/// Uninitialized buffer. SAFETY: the caller must write every element before
/// any read; audited per call site (lum, dilate tmp/out, dist/src_of, snap
/// are all fully overwritten by their fill loops; mask/seen keep zero-init
/// because the pipeline sparsely writes them and reads the rest as zero).
fn uninit_vec<T>(n: usize) -> Vec<T> {
    let mut v: Vec<T> = Vec::with_capacity(n);
    unsafe {
        v.set_len(n);
    }
    v
}

#[no_mangle]
pub extern "C" fn inpaint_version() -> u32 {
    1
}

#[inline]
fn clamp_i(v: i32, lo: i32, hi: i32) -> i32 {
    if v < lo {
        lo
    } else if v > hi {
        hi
    } else {
        v
    }
}

#[inline]
fn bucket4(r: u8, g: u8, b: u8) -> usize {
    (((r as usize) >> 4) << 8) | (((g as usize) >> 4) << 4) | ((b as usize) >> 4)
}

#[inline]
fn bucket5(r: u8, g: u8, b: u8) -> usize {
    (((r as usize) >> 3) << 10) | (((g as usize) >> 3) << 5) | ((b as usize) >> 3)
}

#[inline]
fn rgb_u32(pixels: &[u8], i: usize) -> u32 {
    ((pixels[i] as u32) << 16) | ((pixels[i + 1] as u32) << 8) | (pixels[i + 2] as u32)
}

#[inline]
fn color_dist(a: u32, b: u32) -> i32 {
    let dr = ((a >> 16) as i32 - (b >> 16) as i32).abs();
    let dg = (((a >> 8) & 255) as i32 - ((b >> 8) & 255) as i32).abs();
    let db = ((a & 255) as i32 - (b & 255) as i32).abs();
    dr.max(dg.max(db))
}

#[derive(Clone, Copy)]
struct Window {
    left: i32,
    top: i32,
    rw: i32,
    rh: i32,
}

#[derive(Clone, Copy)]
struct Rect {
    l: i32,
    t: i32,
    r: i32,
    b: i32,
}

impl Rect {
    #[inline]
    fn contains(self, x: i32, y: i32) -> bool {
        x >= self.l && x < self.r && y >= self.t && y < self.b
    }
}

fn background_ring(
    values: &[u8],
    win: Window,
    neighbors: &[Rect],
    flat_fill: bool,
) -> (i32, bool) {
    let mut ring: Vec<i32> = Vec::with_capacity((2 * win.rw + 2 * win.rh) as usize);
    let mut sample = |x: i32, y: i32| {
        let px = win.left + x;
        let py = win.top + y;
        let is_text = neighbors
            .iter()
            .any(|r| px >= r.l - 2 && px < r.r + 2 && py >= r.t - 2 && py < r.b + 2);
        ring.push(if is_text {
            -1
        } else {
            values[(y * win.rw + x) as usize] as i32
        });
    };

    for x in 0..win.rw {
        sample(x, 0);
    }
    for y in 1..win.rh {
        sample(win.rw - 1, y);
    }
    for x in (0..=(win.rw - 2)).rev() {
        sample(x, win.rh - 1);
    }
    for y in (1..=(win.rh - 2)).rev() {
        sample(0, y);
    }

    let mut count = 0i32;
    let mut histogram = [0i32; 256];
    for &value in &ring {
        if value >= 0 {
            count += 1;
            histogram[value as usize] += 1;
        }
    }
    if count < 8 {
        return (255, true);
    }
    let median = histogram_median(&histogram, count);
    let tolerance = if flat_fill { 24 } else { 35 };
    let (varied, abrupt) = ring_variation(&ring, median, tolerance);
    let unstable = (varied as f64) > (count as f64) * 0.33
        && (flat_fill || (abrupt as f64) > (count as f64) * 0.10);
    (median, unstable)
}

fn histogram_median(histogram: &[i32; 256], count: i32) -> i32 {
    let mut cumulative = 0i32;
    for (m, &bin) in histogram.iter().enumerate().take(255) {
        cumulative += bin;
        if cumulative * 2 >= count {
            return m as i32;
        }
    }
    255
}

fn ring_variation(ring: &[i32], median: i32, tolerance: i32) -> (i32, i32) {
    let len = ring.len();
    let mut varied = 0i32;
    let mut abrupt = 0i32;
    for i in 0..len {
        let value = ring[i];
        if value < 0 {
            continue;
        }
        let previous = ring[(i + len - 1) % len];
        if (value - median).abs() > tolerance {
            varied += 1;
        }
        if previous >= 0 && (value - previous).abs() > tolerance {
            abrupt += 1;
        }
    }
    (varied, abrupt)
}

fn otsu(lum: &[u8]) -> i32 {
    let mut hist = [0i32; 256];
    for &l in lum {
        hist[l as usize] += 1;
    }
    let total = lum.len() as i32;
    let mut sum = 0.0f64;
    for (t, &bin) in hist.iter().enumerate() {
        sum += (t as f64) * (bin as f64);
    }
    let mut sum_b = 0.0f64;
    let mut w_b = 0i32;
    let mut max_var = -1.0f64;
    let mut threshold = 127i32;
    for (t, &bin) in hist.iter().enumerate() {
        w_b += bin;
        if w_b == 0 {
            continue;
        }
        let w_f = total - w_b;
        if w_f == 0 {
            break;
        }
        sum_b += (t as f64) * (bin as f64);
        let m_b = sum_b / (w_b as f64);
        let m_f = (sum - sum_b) / (w_f as f64);
        let d = m_b - m_f;
        let between = (w_b as f64) * (w_f as f64) * d * d;
        if between > max_var {
            max_var = between;
            threshold = t as i32;
        }
    }
    threshold
}

fn class_means(lum: &[u8], threshold: i32) -> (f64, f64) {
    let mut lo_sum: i64 = 0;
    let mut lo_n: i64 = 0;
    let mut hi_sum: i64 = 0;
    let mut hi_n: i64 = 0;
    for &l in lum {
        if (l as i32) <= threshold {
            lo_sum += l as i64;
            lo_n += 1;
        } else {
            hi_sum += l as i64;
            hi_n += 1;
        }
    }
    let lo = if lo_n == 0 {
        threshold as f64
    } else {
        (lo_sum as f64) / (lo_n as f64)
    };
    let hi = if hi_n == 0 {
        threshold as f64
    } else {
        (hi_sum as f64) / (hi_n as f64)
    };
    (lo, hi)
}

fn isolate_lettering_color(
    img: &[u8],
    img_w: i32,
    mask: &mut [u8],
    win: Window,
    area: Rect,
) -> (bool, Option<Vec<u8>>) {
    let mut counts: HashMap<u32, i32> = HashMap::new();
    let mut outside: HashSet<u32> = HashSet::new();
    let mut count = 0i32;

    let step = 1.max((((win.rw * win.rh) as f64) / 12000.0).sqrt().ceil() as i32);
    let mut y = 0;
    while y < win.rh {
        let mut x = 0;
        while x < win.rw {
            if mask[(y * win.rw + x) as usize] != 0 {
                let p = (((win.top + y) * img_w + win.left + x) * 4) as usize;
                let color = rgb_u32(img, p);
                if area.contains(x, y) {
                    count += 1;
                    *counts.entry(color).or_insert(0) += 1;
                } else {
                    outside.insert(color);
                }
            }
            x += step;
        }
        y += step;
    }
    if outside.is_empty() {
        return (false, None);
    }
    let mut inks: Vec<(u32, i32)> = Vec::new();
    for (&color, &freq) in &counts {
        if freq < 12 || (freq as f64) < (count as f64) * 0.12 {
            continue;
        }
        let gap = outside
            .iter()
            .map(|&out_color| color_dist(color, out_color))
            .min()
            .unwrap_or(255);
        if gap >= 9 {
            inks.push((color, clamp_i(((gap as f64) * 0.55).round() as i32, 4, 36)));
        }
    }
    if inks.is_empty() {
        return (false, None);
    }
    let n = (win.rw * win.rh) as usize;
    let mut excluded: Option<Vec<u8>> = None;
    for y in 0..win.rh {
        for x in 0..win.rw {
            let i = (y * win.rw + x) as usize;
            if mask[i] != 0 {
                let p = (((win.top + y) * img_w + win.left + x) * 4) as usize;
                let c = rgb_u32(img, p);
                if !inks.iter().any(|&(ink, tol)| color_dist(ink, c) <= tol) {
                    mask[i] = 0;
                    let min_ink = inks
                        .iter()
                        .map(|&(ink, _)| color_dist(ink, c))
                        .min()
                        .unwrap_or(255);
                    let min_out = outside
                        .iter()
                        .map(|&out_color| color_dist(out_color, c))
                        .min()
                        .unwrap_or(255);
                    if min_out <= min_ink {
                        excluded.get_or_insert_with(|| vec![0u8; n])[i] = 1;
                    }
                }
            }
        }
    }
    (true, excluded)
}

fn crossing_line(
    pixels: &[usize],
    width: i32,
    horizontal: bool,
    span: i32,
    short_side: i32,
) -> Option<Vec<f64>> {
    let span_u = span as usize;
    let mut lo = vec![1i32 << 30; span_u];
    let mut hi = vec![-1i32; span_u];
    for &i in pixels {
        let ii = i as i32;
        let axis = if horizontal { ii % width } else { ii / width };
        if axis >= span {
            return None;
        }
        let across = if horizontal { ii / width } else { ii % width };
        let au = axis as usize;
        lo[au] = lo[au].min(across);
        hi[au] = hi[au].max(across);
    }
    let max_width = clamp_i(((short_side as f64) * 0.08).round() as i32, 2, 4) + 2;
    let anchors: Vec<usize> = (0..span_u)
        .filter(|&i| hi[i] >= lo[i] && hi[i] - lo[i] < max_width)
        .collect();
    if (anchors.len() as f64) < (span as f64) * 0.18
        || anchors[0] > 2
        || (*anchors.last().unwrap() as i32) < span - 3
    {
        return None;
    }
    let center = |i: usize| ((lo[i] + hi[i]) as f64) / 2.0;
    let mut trace = vec![center(anchors[0]); span_u];
    let mut previous = anchors[0];
    for &next in anchors.iter().skip(1) {
        let delta = center(next) - center(previous);
        let dx = (next - previous) as i32;
        if dx > short_side * 2 || delta.abs() > (dx as f64) * 1.5 + 2.0 {
            return None;
        }
        for i in (previous + 1)..=next {
            trace[i] = center(previous) + delta * ((i - previous) as f64) / (dx as f64);
        }
        previous = next;
    }
    let tail = center(previous);
    for slot in trace.iter_mut().take(span_u).skip(previous) {
        *slot = tail;
    }
    Some(trace)
}

fn flood_component(
    mask: &[u8],
    seen: &mut [u8],
    width: i32,
    start: usize,
    members: &mut Vec<usize>,
) -> Rect {
    let n = mask.len();
    members.clear();
    members.push(start);
    seen[start] = 1;
    let mut min_x = (start as i32) % width;
    let mut max_x = min_x;
    let mut min_y = (start as i32) / width;
    let mut max_y = min_y;
    let mut pos = 0;
    while pos < members.len() {
        let i = members[pos];
        pos += 1;
        let x = (i as i32) % width;
        let y = (i as i32) / width;
        min_x = min_x.min(x);
        max_x = max_x.max(x);
        min_y = min_y.min(y);
        max_y = max_y.max(y);
        let first_x = 0.max(x - 1);
        let last_x = (width - 1).min(x + 1);
        let mut row = 0.max((i as i32) - x - width);
        let row_end = (i as i32) - x + width;
        while (row as usize) < n && row <= row_end {
            for next in (row + first_x)..=(row + last_x) {
                let nu = next as usize;
                if mask[nu] != 0 && seen[nu] == 0 {
                    seen[nu] = 1;
                    members.push(nu);
                }
            }
            row += width;
        }
    }
    Rect {
        l: min_x,
        t: min_y,
        r: max_x,
        b: max_y,
    }
}

fn mark_protected_rim(keep: &mut [u8], width: i32, height: i32, i: usize) {
    let x = (i as i32) % width;
    let y = (i as i32) / width;
    let l = 0.max(x - 1);
    let r = width.min(x + 2);
    let b = (height - 1).min(y + 1);
    for row in 0.max(y - 1)..=b {
        let base = (row * width) as usize;
        for col in l..r {
            keep[base + col as usize] = 1;
        }
    }
}

#[allow(clippy::too_many_arguments)]
fn protect_line_component(
    mask: &mut [u8],
    protected: &mut Option<Vec<u8>>,
    members: &[usize],
    width: i32,
    height: i32,
    horizontal: bool,
    span: i32,
    short_side: i32,
    thin_width: i32,
    crosses_window: bool,
) -> i32 {
    let n = mask.len();
    let keep = protected.get_or_insert_with(|| vec![0u8; n]);
    let trace = if crosses_window {
        crossing_line(members, width, horizontal, span, short_side)
    } else {
        None
    };
    let limit = (thin_width as f64) / 2.0 + 1.0;
    let mut kept = 0i32;
    for &i in members {
        if let Some(ref tr) = trace {
            let ii = i as i32;
            let axis = if horizontal { ii % width } else { ii / width } as usize;
            let across = if horizontal { ii / width } else { ii % width } as f64;
            if (across - tr[axis]).abs() > limit {
                kept += 1;
                continue;
            }
        }
        mask[i] = 0;
        mark_protected_rim(keep, width, height, i);
    }
    kept
}

fn filter_components(
    mask: &mut [u8],
    width: i32,
    short_side: i32,
    uniform_paper: bool,
) -> (i32, Option<Vec<u8>>) {
    let n = mask.len();
    let height = (n as i32) / width;
    let minimum_pixels = if uniform_paper {
        2
    } else {
        6.max(((n as f64) * 0.0008).round() as i32)
    };
    let minimum_span = 16.max(((short_side as f64) * 1.65).ceil() as i32);
    let thin_width = clamp_i(((short_side as f64) * 0.08).round() as i32, 2, 4);
    let mut seen = vec![0u8; n];
    let mut members: Vec<usize> = Vec::new();
    let mut profile = vec![0i32; width.max(height) as usize];
    let mut protected: Option<Vec<u8>> = None;
    let mut kept = 0i32;

    for start in 0..n {
        if mask[start] == 0 || seen[start] != 0 {
            continue;
        }
        let bbox = flood_component(mask, &mut seen, width, start, &mut members);
        if (members.len() as i32) < minimum_pixels {
            for &i in &members {
                mask[i] = 0;
            }
            continue;
        }
        let horizontal = bbox.r - bbox.l >= bbox.b - bbox.t;
        let span = if horizontal {
            bbox.r - bbox.l + 1
        } else {
            bbox.b - bbox.t + 1
        };
        let crosses_window =
            (bbox.l == 0 && bbox.r == width - 1) || (bbox.t == 0 && bbox.b == height - 1);
        if span >= minimum_span || crosses_window {
            let thin = measure_thin_profile(
                &members,
                &mut profile,
                width,
                bbox,
                horizontal,
                span,
                thin_width,
            );
            if crosses_window || (thin as f64) >= (span as f64) * 0.55 {
                kept += protect_line_component(
                    mask,
                    &mut protected,
                    &members,
                    width,
                    height,
                    horizontal,
                    span,
                    short_side,
                    thin_width,
                    crosses_window,
                );
                continue;
            }
        }
        kept += members.len() as i32;
    }
    (kept, protected)
}

fn measure_thin_profile(
    members: &[usize],
    profile: &mut [i32],
    width: i32,
    bbox: Rect,
    horizontal: bool,
    span: i32,
    thin_width: i32,
) -> i32 {
    let span_u = span as usize;
    for v in profile.iter_mut().take(span_u) {
        *v = 0;
    }
    for &i in members {
        let ii = i as i32;
        let at = if horizontal {
            ii % width - bbox.l
        } else {
            ii / width - bbox.t
        };
        profile[at as usize] += 1;
    }
    profile
        .iter()
        .take(span_u)
        .filter(|&&v| v <= thin_width)
        .count() as i32
}

fn dilate(mask: &[u8], rw: i32, rh: i32, radius: i32) -> Vec<u8> {
    let n = (rw * rh) as usize;
    let mut tmp: Vec<u8> = uninit_vec(n);
    let mut pref = vec![0u32; (rw + 1) as usize];
    for y in 0..rh {
        let row = (y * rw) as usize;
        pref[0] = 0;
        for x in 0..rw {
            pref[(x + 1) as usize] = pref[x as usize] + mask[row + x as usize] as u32;
        }
        for x in 0..rw {
            let lo = (x - radius).max(0) as usize;
            let hi = (x + radius + 1).min(rw) as usize;
            tmp[row + x as usize] = if pref[hi] - pref[lo] > 0 { 1 } else { 0 };
        }
    }
    let mut out: Vec<u8> = uninit_vec(n);
    let mut cpref = vec![0u32; (rh + 1) as usize];
    for x in 0..rw {
        cpref[0] = 0;
        for y in 0..rh {
            cpref[(y + 1) as usize] = cpref[y as usize] + tmp[(y * rw + x) as usize] as u32;
        }
        for y in 0..rh {
            let lo = (y - radius).max(0) as usize;
            let hi = (y + radius + 1).min(rh) as usize;
            out[(y * rw + x) as usize] = if cpref[hi] - cpref[lo] > 0 { 1 } else { 0 };
        }
    }
    out
}

fn fill_with_background(
    pixels: &mut [u8],
    img_w: i32,
    win: Window,
    mask: &[u8],
    bg_color: i32,
) {
    let best: u32 = if bg_color >= 0 {
        bg_color as u32
    } else {
        dominant_border_color(pixels, img_w, win)
    };
    let red = ((best >> 16) & 255) as u8;
    let green = ((best >> 8) & 255) as u8;
    let blue = (best & 255) as u8;
    for y in 0..win.rh {
        let offset = (((y + win.top) * img_w + win.left) * 4) as usize;
        for x in 0..win.rw {
            if mask[(y * win.rw + x) as usize] == 0 {
                continue;
            }
            let i = offset + (x as usize) * 4;
            pixels[i] = red;
            pixels[i + 1] = green;
            pixels[i + 2] = blue;
        }
    }
}

fn dominant_border_color(pixels: &[u8], img_w: i32, win: Window) -> u32 {
    let mut colors = vec![0i32; 32768];
    let mut best_color = 0u32;
    let mut occurrences = 0i32;
    let mut sample = |x: i32, y: i32| {
        let i = (((win.top + y) * img_w + win.left + x) * 4) as usize;
        let r = pixels[i];
        let g = pixels[i + 1];
        let b = pixels[i + 2];
        let color = ((r as u32) << 16) | ((g as u32) << 8) | (b as u32);
        let bucket = bucket5(r, g, b);
        let count = colors[bucket] + 1;
        colors[bucket] = count;
        if count > occurrences {
            best_color = color;
            occurrences = count;
        }
    };
    for x in 0..win.rw {
        sample(x, 0);
        sample(x, win.rh - 1);
    }
    for y in 1..(win.rh - 1) {
        sample(0, y);
        sample(win.rw - 1, y);
    }
    best_color
}

fn sample_pattern_points(pixels: &[u8], img_w: i32, win: Window, mask: &[u8]) -> Option<Vec<i32>> {
    let mut samples: Vec<i32> = Vec::new();
    let step = 1.max((((win.rw * win.rh) as f64) / 160.0).sqrt().ceil() as i32);
    let mut min_lum = 255i32;
    let mut max_lum = 0i32;
    let mut y = 0;
    while y < win.rh {
        let mut x = 0;
        while x < win.rw {
            let at = y * win.rw + x;
            if mask[at as usize] == 0 {
                samples.push(at);
                let value = pixels[(((win.top + y) * img_w + win.left + x) * 4) as usize] as i32;
                min_lum = min_lum.min(value);
                max_lum = max_lum.max(value);
            }
            x += step;
        }
        y += step;
    }
    if samples.len() < 24 || max_lum - min_lum < 64 {
        return None;
    }
    let middle = (max_lum + min_lum) / 2;
    let dark = samples
        .iter()
        .filter(|&&at| {
            let i = (((win.top + at / win.rw) * img_w + win.left + at % win.rw) * 4) as usize;
            (pixels[i] as i32) < middle
        })
        .count();
    let ratio = (dark as f64) / (samples.len() as f64);
    if !(0.15..=0.85).contains(&ratio) {
        return None;
    }
    Some(samples)
}

fn score_pattern_offset(
    pixels: &[u8],
    img_w: i32,
    win: Window,
    mask: &[u8],
    samples: &[i32],
    dx: i32,
    dy: i32,
) -> Option<f64> {
    let mut score = 0i32;
    let mut count = 0i32;
    for &at in samples {
        let x = at % win.rw;
        let y = at / win.rw;
        let sx = x + dx;
        let sy = y + dy;
        if sx < 0 || sx >= win.rw || sy < 0 || sy >= win.rh || mask[(sy * win.rw + sx) as usize] != 0
        {
            continue;
        }
        let a = (((win.top + y) * img_w + win.left + x) * 4) as usize;
        let b = (((win.top + sy) * img_w + win.left + sx) * 4) as usize;
        score += (pixels[a] as i32 - pixels[b] as i32).abs()
            + (pixels[a + 1] as i32 - pixels[b + 1] as i32).abs()
            + (pixels[a + 2] as i32 - pixels[b + 2] as i32).abs();
        count += 1;
    }
    if (count as f64) >= (samples.len() as f64) * 0.35 && score < count * 24 {
        Some((score as f64) / (count as f64))
    } else {
        None
    }
}

fn apply_pattern_offset(
    pixels: &mut [u8],
    img_w: i32,
    win: Window,
    mask: &[u8],
    remaining: &mut [u8],
    dx: i32,
    dy: i32,
) {
    for y in 0..win.rh {
        for x in 0..win.rw {
            let idx = (y * win.rw + x) as usize;
            if remaining[idx] == 0 {
                continue;
            }
            let sx = x + dx;
            let sy = y + dy;
            if sx < 0
                || sx >= win.rw
                || sy < 0
                || sy >= win.rh
                || mask[(sy * win.rw + sx) as usize] != 0
            {
                continue;
            }
            let a = (((win.top + y) * img_w + win.left + x) * 4) as usize;
            let b = (((win.top + sy) * img_w + win.left + sx) * 4) as usize;
            pixels[a] = pixels[b];
            pixels[a + 1] = pixels[b + 1];
            pixels[a + 2] = pixels[b + 2];
            pixels[a + 3] = pixels[b + 3];
            remaining[idx] = 0;
        }
    }
}

fn fill_pattern(
    pixels: &mut [u8],
    img_w: i32,
    win: Window,
    mask: &[u8],
) -> Option<Vec<u8>> {
    let samples = sample_pattern_points(pixels, img_w, win, mask)?;
    let mut candidates: Vec<(f64, i32, i32)> = Vec::new();
    let distance = 36.min(win.rw.min(win.rh) / 2);
    for dy in -distance..=distance {
        for dx in -distance..=distance {
            if dx * dx + dy * dy < 36 {
                continue;
            }
            if let Some(avg) = score_pattern_offset(pixels, img_w, win, mask, &samples, dx, dy) {
                candidates.push((avg, dx, dy));
            }
        }
    }
    if candidates.is_empty() {
        return None;
    }
    candidates.sort_by(|a, b| {
        a.0.total_cmp(&b.0)
            .then_with(|| a.2.cmp(&b.2))
            .then_with(|| a.1.cmp(&b.1))
    });
    let mut remaining = mask.to_vec();
    for &(_, dx, dy) in candidates.iter().take(12) {
        apply_pattern_offset(pixels, img_w, win, mask, &mut remaining, dx, dy);
    }
    Some(remaining)
}

fn fill_nearest(
    pixels: &mut [u8],
    img_w: i32,
    left: i32,
    top: i32,
    rw: i32,
    rh: i32,
    mask: &[u8],
) {
    let n = (rw * rh) as usize;
    let mut dist: Vec<i32> = uninit_vec(n);
    let mut src_of: Vec<i32> = uninit_vec(n);
    for i in 0..n {
        if mask[i] == 0 {
            dist[i] = 0;
            let x = (i as i32) % rw;
            let y = (i as i32) / rw;
            src_of[i] = (top + y) * img_w + (left + x);
        } else {
            dist[i] = INF;
            src_of[i] = -1;
        }
    }

    #[inline]
    fn consider(dist: &mut [i32], src_of: &mut [i32], i: usize, from: usize, step: i32) {
        if dist[from] >= INF {
            return;
        }
        let nd = dist[from] + step;
        if nd < dist[i] {
            dist[i] = nd;
            src_of[i] = src_of[from];
        }
    }

    for y in 0..rh {
        for x in 0..rw {
            let i = (y * rw + x) as usize;
            if mask[i] == 0 {
                continue;
            }
            if x > 0 {
                consider(&mut dist, &mut src_of, i, i - 1, 3);
            }
            if y > 0 {
                consider(&mut dist, &mut src_of, i, (i as i32 - rw) as usize, 3);
            }
            if x > 0 && y > 0 {
                consider(&mut dist, &mut src_of, i, (i as i32 - rw - 1) as usize, 4);
            }
            if x < rw - 1 && y > 0 {
                consider(&mut dist, &mut src_of, i, (i as i32 - rw + 1) as usize, 4);
            }
        }
    }
    for y in (0..rh).rev() {
        for x in (0..rw).rev() {
            let i = (y * rw + x) as usize;
            if mask[i] == 0 {
                continue;
            }
            if x < rw - 1 {
                consider(&mut dist, &mut src_of, i, i + 1, 3);
            }
            if y < rh - 1 {
                consider(&mut dist, &mut src_of, i, (i as i32 + rw) as usize, 3);
            }
            if x < rw - 1 && y < rh - 1 {
                consider(&mut dist, &mut src_of, i, (i as i32 + rw + 1) as usize, 4);
            }
            if x > 0 && y < rh - 1 {
                consider(&mut dist, &mut src_of, i, (i as i32 + rw - 1) as usize, 4);
            }
        }
    }

    for y in 0..rh {
        for x in 0..rw {
            let i = (y * rw + x) as usize;
            if mask[i] == 0 {
                continue;
            }
            let src = src_of[i];
            if src < 0 {
                continue;
            }
            let di = (((top + y) * img_w + (left + x)) * 4) as usize;
            let si = (src * 4) as usize;
            pixels[di] = pixels[si];
            pixels[di + 1] = pixels[si + 1];
            pixels[di + 2] = pixels[si + 2];
            pixels[di + 3] = pixels[si + 3];
        }
    }
}

fn relax(
    pixels: &mut [u8],
    img_w: i32,
    left: i32,
    top: i32,
    rw: i32,
    rh: i32,
    mask: &[u8],
    passes: i32,
) {
    for _ in 0..passes {
        let mut snap: Vec<u8> = uninit_vec((rw * rh * 4) as usize);
        for y in 0..rh {
            let di = (((top + y) * img_w + left) * 4) as usize;
            let oi = (y * rw * 4) as usize;
            let len = (rw * 4) as usize;
            snap[oi..oi + len].copy_from_slice(&pixels[di..di + len]);
        }
        for y in 0..rh {
            for x in 0..rw {
                let i = (y * rw + x) as usize;
                if mask[i] == 0 {
                    continue;
                }
                let mut r = 0i32;
                let mut g = 0i32;
                let mut b = 0i32;
                let mut a = 0i32;
                let mut c = 0i32;
                if x - 1 >= 0 {
                    let oi = (y * rw + x - 1) as usize * 4;
                    r += snap[oi] as i32;
                    g += snap[oi + 1] as i32;
                    b += snap[oi + 2] as i32;
                    a += snap[oi + 3] as i32;
                    c += 1;
                }
                if x + 1 < rw {
                    let oi = (y * rw + x + 1) as usize * 4;
                    r += snap[oi] as i32;
                    g += snap[oi + 1] as i32;
                    b += snap[oi + 2] as i32;
                    a += snap[oi + 3] as i32;
                    c += 1;
                }
                if y - 1 >= 0 {
                    let oi = ((y - 1) * rw + x) as usize * 4;
                    r += snap[oi] as i32;
                    g += snap[oi + 1] as i32;
                    b += snap[oi + 2] as i32;
                    a += snap[oi + 3] as i32;
                    c += 1;
                }
                if y + 1 < rh {
                    let oi = ((y + 1) * rw + x) as usize * 4;
                    r += snap[oi] as i32;
                    g += snap[oi + 1] as i32;
                    b += snap[oi + 2] as i32;
                    a += snap[oi + 3] as i32;
                    c += 1;
                }
                if c == 0 {
                    continue;
                }
                let di = (((top + y) * img_w + (left + x)) * 4) as usize;
                pixels[di] = ((r as f64) / (c as f64)).round() as u8;
                pixels[di + 1] = ((g as f64) / (c as f64)).round() as u8;
                pixels[di + 2] = ((b as f64) / (c as f64)).round() as u8;
                pixels[di + 3] = ((a as f64) / (c as f64)).round() as u8;
            }
        }
    }
}

fn compute_luminance(img: &[u8], img_w: i32, win: Window) -> Vec<u8> {
    let mut lum = uninit_vec((win.rw * win.rh) as usize);
    for y in 0..win.rh {
        let src_row = (win.top + y) * img_w + win.left;
        let dst_row = y * win.rw;
        for x in 0..win.rw {
            let i = ((src_row + x) * 4) as usize;
            let v = 0.299 * (img[i] as f64)
                + 0.587 * (img[i + 1] as f64)
                + 0.114 * (img[i + 2] as f64);
            lum[(dst_row + x) as usize] = clamp_i(v.round() as i32, 0, 255) as u8;
        }
    }
    lum
}

fn analyze_interior_paper(
    img: &[u8],
    img_w: i32,
    lum: &[u8],
    win: Window,
    region: Rect,
    bg_lum: &mut i32,
    unstable_ring: &mut bool,
) -> (Option<u32>, Option<u32>) {
    let mut histogram = [0i32; 32];
    let mut colors = [0i32; 4096];
    let mut dominant = 0u32;
    let mut occurrences = 0i32;
    let mut samples = 0i32;
    let y0 = win.top.max(region.t);
    let y1 = (win.top + win.rh).min(region.b);
    let x0 = win.left.max(region.l);
    let x1 = (win.left + win.rw).min(region.r);
    for y in y0..y1 {
        for x in x0..x1 {
            histogram[(lum[((y - win.top) * win.rw + x - win.left) as usize] / 8) as usize] += 1;
            let p = ((y * img_w + x) * 4) as usize;
            let (r, g, b) = (img[p], img[p + 1], img[p + 2]);
            let color = ((r as u32) << 16) | ((g as u32) << 8) | (b as u32);
            let bk = bucket4(r, g, b);
            let count = colors[bk] + 1;
            colors[bk] = count;
            if count > occurrences {
                dominant = color;
                occurrences = count;
            }
            samples += 1;
        }
    }
    let mut peak = 0usize;
    for i in 1..32 {
        if histogram[i] > histogram[peak] {
            peak = i;
        }
    }
    let mut matching = 0i32;
    let mut sum = 0i32;
    for (i, &bin) in histogram
        .iter()
        .enumerate()
        .take((peak + 2).min(31) + 1)
        .skip(peak.saturating_sub(2))
    {
        matching += bin;
        sum += bin * ((i as i32) * 8 + 4);
    }
    let light_paper = peak >= 28 && *bg_lum >= 96 && *bg_lum < 224;
    if (*unstable_ring || light_paper) && samples > 0 && matching * 3 >= samples * 2 {
        *bg_lum = clamp_i(((sum as f64) / (matching as f64)).round() as i32, 0, 255);
        *unstable_ring = false;
    }
    let dominant_lum = 0.299 * (((dominant >> 16) & 255) as f64)
        + 0.587 * (((dominant >> 8) & 255) as f64)
        + 0.114 * ((dominant & 255) as f64);
    let close = samples > 0 && (dominant_lum - *bg_lum as f64).abs() <= 16.0;
    let candidate = (close && occurrences * 2 > samples).then_some(dominant);
    let background = (close && occurrences * 3 >= samples * 2).then_some(dominant);
    (background, candidate)
}

fn threshold_mask(
    lum: &[u8],
    win: Window,
    allowed: Rect,
    bg_lum: i32,
    threshold: i32,
    text_is_dark: bool,
) -> (Vec<u8>, i32) {
    let mut mask = vec![0u8; (win.rw * win.rh) as usize];
    let mut mask_count = 0i32;
    for y in 0..win.rh {
        for x in 0..win.rw {
            let i = (y * win.rw + x) as usize;
            let l = lum[i] as i32;
            let is_text = if text_is_dark {
                l <= threshold && (bg_lum - l) >= MIN_MARGIN
            } else {
                l > threshold && (l - bg_lum) >= MIN_MARGIN
            };
            if is_text {
                mask[i] = 1;
                if allowed.contains(x, y) {
                    mask_count += 1;
                }
            }
        }
    }
    (mask, mask_count)
}

fn confirm_border_paper(img: &[u8], img_w: i32, win: Window, cand: u32) -> bool {
    let cand_key = cand & 0xf0f0f0;
    let mut matching = 0i32;
    let mut samples = 0i32;
    for y in 0..win.rh {
        let step = if y == 0 || y == win.rh - 1 {
            1
        } else {
            win.rw - 1
        };
        let mut x = 0;
        while x < win.rw {
            let p = (((win.top + y) * img_w + win.left + x) * 4) as usize;
            if (rgb_u32(img, p) & 0xf0f0f0) == cand_key {
                matching += 1;
            }
            samples += 1;
            x += step;
        }
    }
    matching * 3 >= samples * 2
}

fn fallback_colored_ink(
    img: &[u8],
    img_w: i32,
    win: Window,
    allowed: Rect,
    mask: &mut [u8],
    bg: u32,
) -> i32 {
    let red = (bg >> 16) as i32;
    let green = ((bg >> 8) & 255) as i32;
    let blue = (bg & 255) as i32;
    let mut mask_count = 0i32;
    for y in 0..win.rh {
        for x in 0..win.rw {
            let p = (((win.top + y) * img_w + win.left + x) * 4) as usize;
            if (img[p] as i32 - red).abs() < 48
                && (img[p + 1] as i32 - green).abs() < 48
                && (img[p + 2] as i32 - blue).abs() < 48
            {
                continue;
            }
            mask[(y * win.rw + x) as usize] = 1;
            if allowed.contains(x, y) {
                mask_count += 1;
            }
        }
    }
    mask_count
}

fn refine_background_color(
    img: &[u8],
    img_w: i32,
    win: Window,
    allowed: Rect,
    out: &[u8],
    mut background_color: Option<u32>,
) -> Option<u32> {
    let mut colors = [0i32; 4096];
    let mut most = 0i32;
    let mut samples = 0i32;
    let mut paper: Option<u32> = None;
    for y in allowed.t..allowed.b {
        for x in allowed.l..allowed.r {
            if out[(y * win.rw + x) as usize] != 0 {
                continue;
            }
            let p = (((win.top + y) * img_w + win.left + x) * 4) as usize;
            let (r, g, b) = (img[p], img[p + 1], img[p + 2]);
            let color = ((r as u32) << 16) | ((g as u32) << 8) | (b as u32);
            let bk = bucket4(r, g, b);
            let count = colors[bk] + 1;
            colors[bk] = count;
            samples += 1;
            if count > most {
                paper = Some(color);
                most = count;
            }
        }
    }
    if samples >= 8 && most * 3 >= samples * 2 {
        background_color = paper;
    }
    let bg = background_color?;
    let (red, green, blue) = (
        (bg >> 16) as i32,
        ((bg >> 8) & 255) as i32,
        (bg & 255) as i32,
    );
    let mut known = 0i32;
    let mut different = 0i32;
    for y in allowed.t..allowed.b {
        for x in allowed.l..allowed.r {
            if out[(y * win.rw + x) as usize] != 0 {
                continue;
            }
            let p = (((win.top + y) * img_w + win.left + x) * 4) as usize;
            known += 1;
            if (img[p] as i32 - red).abs() > 24
                || (img[p + 1] as i32 - green).abs() > 24
                || (img[p + 2] as i32 - blue).abs() > 24
                || img[p + 3] < 255
            {
                different += 1;
            }
        }
    }
    if (different as f64) > (known as f64) * 0.08 {
        None
    } else {
        Some(bg)
    }
}

fn clip_and_count_mask(
    dilated: &[u8],
    win: Window,
    allowed: Rect,
    protected: Option<&[u8]>,
    excluded: Option<&[u8]>,
    out: &mut [u8],
) -> i32 {
    let mut final_count = 0i32;
    for y in 0..win.rh {
        for x in 0..win.rw {
            let i = (y * win.rw + x) as usize;
            let blocked = !allowed.contains(x, y)
                || protected.is_some_and(|p| p[i] == 1)
                || excluded.is_some_and(|e| e[i] == 1);
            let v = if blocked { 0 } else { dilated[i] };
            out[i] = v;
            final_count += v as i32;
        }
    }
    final_count
}

fn compute_mask_impl(
    img: &[u8],
    img_w: i32,
    img_h: i32,
    region: Rect,
    text_regions: &[Rect],
    flat_fill: bool,
    mask_out: &mut [u8],
) -> Option<(i32, i32, i32, i32, Option<u32>, i32)> {
    let region_w = region.r - region.l;
    let region_h = region.b - region.t;
    let pad = 4.max(((region_w.min(region_h) as f64) * 0.25).round() as i32);
    let left = clamp_i(region.l - pad, 0, img_w - 1);
    let top = clamp_i(region.t - pad, 0, img_h - 1);
    let right = clamp_i(region.r + pad, 1, img_w);
    let bottom = clamp_i(region.b + pad, 1, img_h);
    let win = Window {
        left,
        top,
        rw: right - left,
        rh: bottom - top,
    };
    if win.rw < 6 || win.rh < 6 {
        return None;
    }
    let n = (win.rw * win.rh) as usize;
    if mask_out.len() < n {
        return None;
    }

    let lum = compute_luminance(img, img_w, win);
    let neighbors: Vec<Rect> = text_regions
        .iter()
        .copied()
        .filter(|r| r.r + 2 >= left && r.l - 2 < right && r.b + 2 >= top && r.t - 2 < bottom)
        .collect();
    let (mut bg_lum, mut unstable_ring) = background_ring(&lum, win, &neighbors, flat_fill);
    let (mut background_color, color_candidate) =
        analyze_interior_paper(img, img_w, &lum, win, region, &mut bg_lum, &mut unstable_ring);

    let threshold = otsu(&lum);
    let (low_mean, high_mean) = class_means(&lum, threshold);
    let bg_is_high = (high_mean - bg_lum as f64).abs() <= (low_mean - bg_lum as f64).abs();
    let text_mean = if bg_is_high { low_mean } else { high_mean };

    let guard = clamp_i(
        1.max(((region_w.min(region_h) as f64) * 0.04).round() as i32),
        1,
        3,
    );
    let allowed = Rect {
        l: clamp_i(region.l - guard - left, 0, win.rw),
        t: clamp_i(region.t - guard - top, 0, win.rh),
        r: clamp_i(region.r + guard - left, 0, win.rw),
        b: clamp_i(region.b + guard - top, 0, win.rh),
    };

    let (mut mask, mut mask_count) =
        threshold_mask(&lum, win, allowed, bg_lum, threshold, text_mean < bg_lum as f64);
    let allowed_area = 1.max((allowed.r - allowed.l) * (allowed.b - allowed.t));
    if mask_count == 0 && background_color.is_none() {
        if let Some(cand) = color_candidate {
            if confirm_border_paper(img, img_w, win, cand) {
                background_color = Some(cand);
            }
        }
    }
    if mask_count == 0 {
        if let Some(bg) = background_color {
            mask_count = fallback_colored_ink(img, img_w, win, allowed, &mut mask, bg);
        }
    }
    if mask_count == 0 || (mask_count as f64) > (allowed_area as f64) * 0.85 {
        return None;
    }

    let (separate_ink, excluded) = isolate_lettering_color(img, img_w, &mut mask, win, allowed);
    if unstable_ring && !separate_ink {
        return None;
    }
    let short_side = (allowed.r - allowed.l).min(allowed.b - allowed.t);
    let (kept, protected) =
        filter_components(&mut mask, win.rw, short_side, background_color.is_some());
    if kept == 0 {
        return None;
    }

    let radius = clamp_i(
        2.max(((win.rw.min(win.rh) as f64) * 0.03).round() as i32),
        2,
        5,
    );
    for y in 0..win.rh {
        for x in 0..win.rw {
            if !allowed.contains(x, y) {
                mask[(y * win.rw + x) as usize] = 0;
            }
        }
    }
    let dilated = dilate(&mask, win.rw, win.rh, radius);
    let out = &mut mask_out[..n];
    let final_count = clip_and_count_mask(
        &dilated,
        win,
        allowed,
        protected.as_deref(),
        excluded.as_deref(),
        out,
    );
    let final_bg = refine_background_color(img, img_w, win, allowed, out, background_color);

    Some((win.left, win.top, win.rw, win.rh, final_bg, final_count))
}

fn erase_impl(
    pixels: &mut [u8],
    img_w: i32,
    left: i32,
    top: i32,
    rw: i32,
    rh: i32,
    mask: &[u8],
    bg_color: i32,
) {
    let win = Window { left, top, rw, rh };
    if bg_color >= 0 {
        fill_with_background(pixels, img_w, win, mask, bg_color);
        return;
    }
    if let Some(remaining) = fill_pattern(pixels, img_w, win, mask) {
        fill_nearest(pixels, img_w, left, top, rw, rh, &remaining);
        relax(pixels, img_w, left, top, rw, rh, &remaining, 2);
    } else {
        fill_nearest(pixels, img_w, left, top, rw, rh, mask);
        relax(pixels, img_w, left, top, rw, rh, mask, 2);
    }
}

// Legacy v1 C symbol (4-element out_params, empty neighbors, flat_fill=false).
#[no_mangle]
pub unsafe extern "C" fn inpaint_compute_mask(
    pixels: *const u8,
    pix_len: usize,
    img_w: i32,
    img_h: i32,
    region_l: i32,
    region_t: i32,
    region_r: i32,
    region_b: i32,
    mask_out: *mut u8,
    out_params: *mut i32,
) -> i32 {
    if pixels.is_null() || mask_out.is_null() || out_params.is_null() || img_w <= 0 || img_h <= 0 {
        return -1;
    }
    let expected = (img_w as usize) * (img_h as usize) * 4;
    if expected > pix_len {
        return -1;
    }
    let img = core::slice::from_raw_parts(pixels, expected);
    let out = core::slice::from_raw_parts_mut(mask_out, (img_w as usize) * (img_h as usize));
    let region = Rect {
        l: region_l,
        t: region_t,
        r: region_r,
        b: region_b,
    };
    match compute_mask_impl(img, img_w, img_h, region, &[], false, out) {
        Some((left, top, rw, rh, _, count)) => {
            *out_params.add(0) = left;
            *out_params.add(1) = top;
            *out_params.add(2) = rw;
            *out_params.add(3) = rh;
            count
        }
        None => -1,
    }
}

// Extended v2 C symbol: accepts packed neighbor text regions, flat_fill flag,
// and writes 5 i32s to out_params: [left, top, rw, rh, bg_color (-1 if none)].
#[no_mangle]
pub unsafe extern "C" fn inpaint_compute_mask_v2(
    pixels: *const u8,
    pix_len: usize,
    img_w: i32,
    img_h: i32,
    region_l: i32,
    region_t: i32,
    region_r: i32,
    region_b: i32,
    text_regions_ptr: *const i32,
    text_regions_count: i32,
    flat_fill: i32,
    mask_out: *mut u8,
    out_params: *mut i32,
) -> i32 {
    if pixels.is_null() || mask_out.is_null() || out_params.is_null() || img_w <= 0 || img_h <= 0 {
        return -1;
    }
    let expected = (img_w as usize) * (img_h as usize) * 4;
    if expected > pix_len {
        return -1;
    }
    let mut regions: Vec<Rect> = Vec::new();
    if !text_regions_ptr.is_null() && text_regions_count > 0 {
        let raw = core::slice::from_raw_parts(text_regions_ptr, (text_regions_count as usize) * 4);
        regions.reserve(text_regions_count as usize);
        for chunk in raw.chunks_exact(4) {
            regions.push(Rect {
                l: chunk[0],
                t: chunk[1],
                r: chunk[2],
                b: chunk[3],
            });
        }
    }
    let img = core::slice::from_raw_parts(pixels, expected);
    let out = core::slice::from_raw_parts_mut(mask_out, (img_w as usize) * (img_h as usize));
    let region = Rect {
        l: region_l,
        t: region_t,
        r: region_r,
        b: region_b,
    };
    match compute_mask_impl(img, img_w, img_h, region, &regions, flat_fill != 0, out) {
        Some((left, top, rw, rh, bg_color, count)) => {
            *out_params.add(0) = left;
            *out_params.add(1) = top;
            *out_params.add(2) = rw;
            *out_params.add(3) = rh;
            *out_params.add(4) = bg_color.map_or(-1, |c| c as i32);
            count
        }
        None => -1,
    }
}

#[no_mangle]
pub unsafe extern "C" fn inpaint_fill(
    pixels: *mut u8,
    img_w: i32,
    left: i32,
    top: i32,
    rw: i32,
    rh: i32,
    mask: *const u8,
) {
    if pixels.is_null() || mask.is_null() || rw <= 0 || rh <= 0 {
        return;
    }
    let n = (rw * rh) as usize;
    let m = core::slice::from_raw_parts(mask, n);
    let last = (((top + rh - 1) * img_w + (left + rw - 1)) * 4 + 4) as usize;
    let pix = core::slice::from_raw_parts_mut(pixels, last);
    fill_nearest(pix, img_w, left, top, rw, rh, m);
}

#[no_mangle]
pub unsafe extern "C" fn inpaint_relax(
    pixels: *mut u8,
    pix_len: usize,
    img_w: i32,
    left: i32,
    top: i32,
    rw: i32,
    rh: i32,
    mask: *const u8,
    passes: i32,
) {
    if pixels.is_null() || mask.is_null() || rw <= 0 || rh <= 0 || passes <= 0 {
        return;
    }
    let n = (rw * rh) as usize;
    let m = core::slice::from_raw_parts(mask, n);
    let pix = core::slice::from_raw_parts_mut(pixels, pix_len);
    relax(pix, img_w, left, top, rw, rh, m, passes);
}

// Legacy v1 C symbol (pattern fill + nearest + 2 relaxation passes).
#[no_mangle]
pub unsafe extern "C" fn inpaint_erase(
    pixels: *mut u8,
    pix_len: usize,
    img_w: i32,
    left: i32,
    top: i32,
    rw: i32,
    rh: i32,
    mask: *const u8,
) {
    inpaint_erase_v2(pixels, pix_len, img_w, left, top, rw, rh, mask, -1);
}

// Extended v2 C symbol: uses solid background fill when bg_color >= 0,
// otherwise pattern fill + nearest + 2 relaxation passes.
#[no_mangle]
pub unsafe extern "C" fn inpaint_erase_v2(
    pixels: *mut u8,
    pix_len: usize,
    img_w: i32,
    left: i32,
    top: i32,
    rw: i32,
    rh: i32,
    mask: *const u8,
    bg_color: i32,
) {
    if pixels.is_null() || mask.is_null() || rw <= 0 || rh <= 0 {
        return;
    }
    let n = (rw * rh) as usize;
    let m = core::slice::from_raw_parts(mask, n);
    let pix = core::slice::from_raw_parts_mut(pixels, pix_len);
    erase_impl(pix, img_w, left, top, rw, rh, m, bg_color);
}

#[cfg(test)]
mod tests {
    use super::*;

    fn make_solid_image(w: i32, h: i32, r: u8, g: u8, b: u8) -> Vec<u8> {
        let mut pixels = vec![0u8; (w * h * 4) as usize];
        for px in pixels.chunks_exact_mut(4) {
            px[0] = r;
            px[1] = g;
            px[2] = b;
            px[3] = 255;
        }
        pixels
    }

    fn fill_rect(pixels: &mut [u8], w: i32, l: i32, t: i32, r: i32, b: i32, rgb: (u8, u8, u8)) {
        for y in t..b {
            for x in l..r {
                let i = ((y * w + x) * 4) as usize;
                pixels[i] = rgb.0;
                pixels[i + 1] = rgb.1;
                pixels[i + 2] = rgb.2;
            }
        }
    }

    #[test]
    fn equal_luminance_colored_ink_is_masked_and_erased() {
        let (w, h) = (120, 80);
        // Green paper (0, 150, 0) ~ lum 88; red-ish ink (255, 20, 0) ~ lum 88.
        let mut pixels = make_solid_image(w, h, 0, 150, 0);
        fill_rect(&mut pixels, w, 30, 30, 44, 46, (255, 20, 0));
        fill_rect(&mut pixels, w, 54, 30, 68, 46, (255, 20, 0));
        let mut mask = vec![0u8; (w * h) as usize];
        let region = Rect {
            l: 24,
            t: 24,
            r: 76,
            b: 52,
        };
        let res = compute_mask_impl(&pixels, w, h, region, &[], false, &mut mask);
        let (left, top, rw, rh, bg, count) = res.expect("colored ink mask should not be None");
        assert!(count > 0);
        assert_eq!(bg, Some(0x009600));
        erase_impl(
            &mut pixels,
            w,
            left,
            top,
            rw,
            rh,
            &mask[..(rw * rh) as usize],
            bg.unwrap() as i32,
        );
        let p = ((36 * w + 36) * 4) as usize;
        assert_eq!((pixels[p], pixels[p + 1], pixels[p + 2]), (0, 150, 0));
    }

    #[test]
    fn crossing_line_is_protected_while_attached_glyph_erased() {
        let (w, h) = (140, 80);
        let mut pixels = make_solid_image(w, h, 250, 250, 250);
        // Thin horizontal line crossing entire window at y = 40..42
        fill_rect(&mut pixels, w, 0, 40, w, 42, (15, 15, 15));
        // Thick glyph attached to the line in the middle
        fill_rect(&mut pixels, w, 55, 26, 72, 54, (15, 15, 15));
        let mut mask = vec![0u8; (w * h) as usize];
        let region = Rect {
            l: 25,
            t: 20,
            r: 115,
            b: 60,
        };
        let res = compute_mask_impl(&pixels, w, h, region, &[], false, &mut mask);
        let (left, top, rw, _rh, _, count) = res.expect("attached glyph should produce mask");
        assert!(count > 0);
        // Line pixel at (30, 40) should be protected (mask == 0)
        assert_eq!(mask[((40 - top) * rw + (30 - left)) as usize], 0);
        // Glyph pixel far from line at (62, 28) should be masked (mask == 1)
        assert_eq!(mask[((28 - top) * rw + (62 - left)) as usize], 1);
    }

    #[test]
    fn pigment_separation_protects_contrasting_line_from_dilation() {
        let (w, h) = (140, 80);
        let mut pixels = make_solid_image(w, h, 250, 250, 250);
        // Red glyph on white paper, crossed by a 2px black horizontal line.
        fill_rect(&mut pixels, w, 55, 26, 75, 54, (200, 20, 20));
        fill_rect(&mut pixels, w, 0, 40, w, 42, (15, 15, 15));
        let mut mask = vec![0u8; (w * h) as usize];
        let region = Rect {
            l: 25,
            t: 20,
            r: 115,
            b: 60,
        };
        let res = compute_mask_impl(&pixels, w, h, region, &[], false, &mut mask);
        let (left, top, rw, _rh, _, count) = res.expect("red glyph should produce mask");
        assert!(count > 0);
        // Black line pixel crossing right through the red glyph must stay unmasked (0).
        assert_eq!(mask[((40 - top) * rw + (64 - left)) as usize], 0);
        assert_eq!(mask[((41 - top) * rw + (64 - left)) as usize], 0);
        // Red glyph pixels above and below the line must be masked (1).
        assert_eq!(mask[((30 - top) * rw + (64 - left)) as usize], 1);
        assert_eq!(mask[((50 - top) * rw + (64 - left)) as usize], 1);
    }

    #[test]
    fn dense_neighbor_regions_exclude_ring_ink() {
        let (w, h) = (120, 120);
        let mut pixels = make_solid_image(w, h, 240, 240, 240);
        let col1 = Rect {
            l: 30,
            t: 20,
            r: 56,
            b: 100,
        };
        let left_neighbor = Rect {
            l: 12,
            t: 20,
            r: 28,
            b: 100,
        };
        let right_neighbor = Rect {
            l: 58,
            t: 20,
            r: 74,
            b: 100,
        };
        // Put alternating dark stripes on both left (x=23..28) and right (x=58..63)
        // neighbors so they land directly on col1's sampling ring (left=23, right=63).
        for y in (16..104).step_by(4) {
            fill_rect(&mut pixels, w, 20, y, 28, y + 2, (15, 15, 15));
            fill_rect(&mut pixels, w, 58, y, 66, y + 2, (15, 15, 15));
        }
        fill_rect(&mut pixels, w, 36, 30, 50, 44, (15, 15, 15));
        fill_rect(&mut pixels, w, 36, 56, 50, 70, (15, 15, 15));

        let mut mask = vec![0u8; (w * h) as usize];
        let win = Window {
            left: 23,
            top: 13,
            rw: 40,
            rh: 94,
        };
        let lum = compute_luminance(&pixels, w, win);
        let (_, unstable_without) = background_ring(&lum, win, &[], true);
        let (_, unstable_with) =
            background_ring(&lum, win, &[col1, left_neighbor, right_neighbor], true);
        assert!(unstable_without);
        assert!(!unstable_with);
        let res = compute_mask_impl(
            &pixels,
            w,
            h,
            col1,
            &[col1, left_neighbor, right_neighbor],
            true,
            &mut mask,
        );
        assert!(res.is_some());
    }

    #[test]
    fn pigment_separation_allows_dilation_over_aa_edges() {
        let (w, h) = (140, 80);
        let mut pixels = make_solid_image(w, h, 250, 250, 250);
        fill_rect(&mut pixels, w, 55, 26, 75, 54, (200, 20, 20));
        fill_rect(&mut pixels, w, 54, 26, 55, 54, (210, 66, 66));
        fill_rect(&mut pixels, w, 0, 40, 140, 42, (15, 15, 15));
        let mut mask = vec![0u8; (w * h) as usize];
        let (left, top, rw, _rh, _, _) = compute_mask_impl(
            &pixels,
            w,
            h,
            Rect {
                l: 25,
                t: 20,
                r: 115,
                b: 60,
            },
            &[],
            false,
            &mut mask,
        )
        .expect("mask");
        assert_eq!(mask[((40 - top) * rw + (64 - left)) as usize], 0);
        assert_eq!(mask[((30 - top) * rw + (54 - left)) as usize], 1);
        assert_eq!(mask[((50 - top) * rw + (54 - left)) as usize], 1);
    }

    #[test]
    fn corner_glyph_touching_adjacent_edges_is_masked() {
        let (w, h) = (120, 80);
        let mut pixels = make_solid_image(w, h, 255, 255, 255);
        fill_rect(&mut pixels, w, 0, 0, 14, 20, (15, 15, 15));
        fill_rect(&mut pixels, w, 28, 10, 40, 30, (15, 15, 15));
        let mut mask = vec![0u8; (w * h) as usize];
        let (left, top, rw, _rh, _, _) = compute_mask_impl(
            &pixels,
            w,
            h,
            Rect {
                l: 0,
                t: 0,
                r: 50,
                b: 40,
            },
            &[],
            false,
            &mut mask,
        )
        .expect("mask");
        assert_eq!(mask[((10 - top) * rw + (7 - left)) as usize], 1);
    }

    #[test]
    fn transparent_paper_preserves_alpha() {
        let (w, h) = (120, 80);
        let mut pixels = vec![0u8; (w * h * 4) as usize];
        fill_rect(&mut pixels, w, 30, 30, 44, 46, (255, 255, 255));
        fill_rect(&mut pixels, w, 54, 30, 68, 46, (255, 255, 255));
        let mut mask = vec![0u8; (w * h) as usize];
        let (left, top, rw, rh, bg, _) = compute_mask_impl(
            &pixels,
            w,
            h,
            Rect {
                l: 24,
                t: 24,
                r: 76,
                b: 52,
            },
            &[],
            false,
            &mut mask,
        )
        .expect("mask");
        assert!(bg.is_none());
        let win = Window { left, top, rw, rh };
        let used_mask = &mask[..(rw * rh) as usize];
        let remaining = fill_pattern(&mut pixels, w, win, used_mask);
        let fill_mask = remaining.as_deref().unwrap_or(used_mask);
        fill_nearest(&mut pixels, w, left, top, rw, rh, fill_mask);
        relax(&mut pixels, w, left, top, rw, rh, fill_mask, 2);
        let p = ((36 * w + 36) * 4) as usize;
        assert_eq!(pixels[p + 3], 0);
    }
}
