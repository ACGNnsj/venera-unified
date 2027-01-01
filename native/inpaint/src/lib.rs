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

fn background_ring(
    values: &[u8],
    w: i32,
    h: i32,
    left: i32,
    top: i32,
    neighbors: &[(i32, i32, i32, i32)],
    flat_fill: bool,
) -> (i32, bool) {
    let mut ring: Vec<i32> = Vec::with_capacity((2 * w + 2 * h) as usize);
    let mut sample = |x: i32, y: i32| {
        let px = left + x;
        let py = top + y;
        let is_text = neighbors
            .iter()
            .any(|&(rl, rt, rr, rb)| px >= rl - 2 && px < rr + 2 && py >= rt - 2 && py < rb + 2);
        ring.push(if is_text {
            -1
        } else {
            values[(y * w + x) as usize] as i32
        });
    };

    for x in 0..w {
        sample(x, 0);
    }
    for y in 1..h {
        sample(w - 1, y);
    }
    for x in (0..=(w - 2)).rev() {
        sample(x, h - 1);
    }
    for y in (1..=(h - 2)).rev() {
        sample(0, y);
    }

    let mut count = 0i32;
    let mut histogram = [0i32; 256];
    for &value in &ring {
        if value < 0 {
            continue;
        }
        count += 1;
        histogram[value as usize] += 1;
    }
    if count < 8 {
        return (255, true);
    }
    let mut median = 255i32;
    let mut cumulative = 0i32;
    for m in 0..255 {
        cumulative += histogram[m];
        if cumulative * 2 >= count {
            median = m as i32;
            break;
        }
    }
    let tolerance = if flat_fill { 24 } else { 35 };
    let mut varied = 0i32;
    let mut abrupt = 0i32;
    let len = ring.len();
    for i in 0..len {
        let value = ring[i];
        let previous = ring[(i + len - 1) % len];
        if value < 0 {
            continue;
        }
        if (value - median).abs() > tolerance {
            varied += 1;
        }
        if previous >= 0 && (value - previous).abs() > tolerance {
            abrupt += 1;
        }
    }
    let unstable = (varied as f64) > (count as f64) * 0.33
        && (flat_fill || (abrupt as f64) > (count as f64) * 0.10);
    (median, unstable)
}

fn otsu(lum: &[u8]) -> i32 {
    let mut hist = [0i32; 256];
    for &l in lum {
        hist[l as usize] += 1;
    }
    let total = lum.len() as i32;
    let mut sum = 0.0f64;
    for t in 0..256 {
        sum += (t as f64) * (hist[t] as f64);
    }
    let mut sum_b = 0.0f64;
    let mut w_b = 0i32;
    let mut max_var = -1.0f64;
    let mut threshold = 127i32;
    for t in 0..256 {
        w_b += hist[t as usize];
        if w_b == 0 {
            continue;
        }
        let w_f = total - w_b;
        if w_f == 0 {
            break;
        }
        sum_b += (t as f64) * (hist[t as usize] as f64);
        let m_b = sum_b / (w_b as f64);
        let m_f = (sum - sum_b) / (w_f as f64);
        let d = m_b - m_f;
        let between = (w_b as f64) * (w_f as f64) * d * d;
        if between > max_var {
            max_var = between;
            threshold = t;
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
    left: i32,
    top: i32,
    w: i32,
    h: i32,
    area_l: i32,
    area_t: i32,
    area_r: i32,
    area_b: i32,
) -> bool {
    let mut counts: HashMap<u32, i32> = HashMap::new();
    let mut outside: HashSet<u32> = HashSet::new();
    let mut count = 0i32;

    let step = 1.max((((w * h) as f64) / 12000.0).sqrt().ceil() as i32);
    let mut y = 0;
    while y < h {
        let mut x = 0;
        while x < w {
            if mask[(y * w + x) as usize] != 0 {
                let p = (((top + y) * img_w + left + x) * 4) as usize;
                let color = rgb_u32(img, p);
                if x < area_l || x >= area_r || y < area_t || y >= area_b {
                    outside.insert(color);
                } else {
                    count += 1;
                    *counts.entry(color).or_insert(0) += 1;
                }
            }
            x += step;
        }
        y += step;
    }
    if outside.is_empty() {
        return false;
    }
    let mut inks: Vec<(u32, i32)> = Vec::new();
    for (&color, &freq) in &counts {
        if freq < 12 || (freq as f64) < (count as f64) * 0.12 {
            continue;
        }
        let mut gap = 255i32;
        for &out_color in &outside {
            gap = gap.min(color_dist(color, out_color));
        }
        if gap >= 9 {
            inks.push((color, clamp_i(((gap as f64) * 0.55).round() as i32, 4, 36)));
        }
    }
    if inks.is_empty() {
        return false;
    }
    for y in 0..h {
        for x in 0..w {
            let i = (y * w + x) as usize;
            if mask[i] != 0 {
                let p = (((top + y) * img_w + left + x) * 4) as usize;
                let c = rgb_u32(img, p);
                if !inks.iter().any(|&(ink, tol)| color_dist(ink, c) <= tol) {
                    mask[i] = 0;
                }
            }
        }
    }
    true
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
        if across < lo[au] {
            lo[au] = across;
        }
        if across > hi[au] {
            hi[au] = across;
        }
    }
    let max_width = clamp_i(((short_side as f64) * 0.08).round() as i32, 2, 4) + 2;
    let mut anchors: Vec<usize> = Vec::new();
    for i in 0..span_u {
        if hi[i] >= lo[i] && hi[i] - lo[i] < max_width {
            anchors.push(i);
        }
    }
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
            if x < min_x {
                min_x = x;
            }
            if x > max_x {
                max_x = x;
            }
            if y < min_y {
                min_y = y;
            }
            if y > max_y {
                max_y = y;
            }
            let first_x = 0.max(x - 1);
            let last_x = (width - 1).min(x + 1);
            let row_start = 0.max((i as i32) - x - width);
            let row_end = (i as i32) - x + width;
            let mut row = row_start;
            while (row as usize) < n && row <= row_end {
                for next in (row + first_x)..=(row + last_x) {
                    let nu = next as usize;
                    if mask[nu] == 0 || seen[nu] != 0 {
                        continue;
                    }
                    seen[nu] = 1;
                    members.push(nu);
                }
                row += width;
            }
        }

        if (members.len() as i32) < minimum_pixels {
            for &i in &members {
                mask[i] = 0;
            }
            continue;
        }
        let horizontal = max_x - min_x >= max_y - min_y;
        let span = if horizontal {
            max_x - min_x + 1
        } else {
            max_y - min_y + 1
        };
        let edges = (min_x == 0) as i32
            + (max_x == width - 1) as i32
            + (min_y == 0) as i32
            + (max_y == height - 1) as i32;
        let crosses_window = edges >= 2;
        if span >= minimum_span || crosses_window {
            for v in profile.iter_mut().take(span as usize) {
                *v = 0;
            }
            for &i in &members {
                let ii = i as i32;
                let at = if horizontal {
                    ii % width - min_x
                } else {
                    ii / width - min_y
                };
                profile[at as usize] += 1;
            }
            let mut thin = 0i32;
            for &v in profile.iter().take(span as usize) {
                if v <= thin_width {
                    thin += 1;
                }
            }
            if crosses_window || (thin as f64) >= (span as f64) * 0.55 {
                let keep = protected.get_or_insert_with(|| vec![0u8; n]);
                let trace = if crosses_window {
                    crossing_line(&members, width, horizontal, span, short_side)
                } else {
                    None
                };
                let limit = (thin_width as f64) / 2.0 + 1.0;
                for &i in &members {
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
                continue;
            }
        }
        kept += members.len() as i32;
    }
    (kept, protected)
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
    left: i32,
    top: i32,
    rw: i32,
    rh: i32,
    mask: &[u8],
    bg_color: i32,
) {
    let best: u32 = if bg_color >= 0 {
        bg_color as u32
    } else {
        let mut colors = vec![0i32; 32768];
        let mut best_color = 0u32;
        let mut occurrences = 0i32;
        let mut sample = |x: i32, y: i32| {
            let i = (((top + y) * img_w + left + x) * 4) as usize;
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
        for x in 0..rw {
            sample(x, 0);
            sample(x, rh - 1);
        }
        for y in 1..(rh - 1) {
            sample(0, y);
            sample(rw - 1, y);
        }
        best_color
    };
    let red = ((best >> 16) & 255) as u8;
    let green = ((best >> 8) & 255) as u8;
    let blue = (best & 255) as u8;
    for y in 0..rh {
        let offset = (((y + top) * img_w + left) * 4) as usize;
        for x in 0..rw {
            if mask[(y * rw + x) as usize] == 0 {
                continue;
            }
            let i = offset + (x as usize) * 4;
            pixels[i] = red;
            pixels[i + 1] = green;
            pixels[i + 2] = blue;
        }
    }
}

fn fill_pattern(
    pixels: &mut [u8],
    img_w: i32,
    left: i32,
    top: i32,
    rw: i32,
    rh: i32,
    mask: &[u8],
) -> Option<Vec<u8>> {
    let w = rw;
    let h = rh;
    let mut samples: Vec<i32> = Vec::new();
    let step = 1.max((((w * h) as f64) / 160.0).sqrt().ceil() as i32);
    let mut min_lum = 255i32;
    let mut max_lum = 0i32;
    let mut y = 0;
    while y < h {
        let mut x = 0;
        while x < w {
            let at = y * w + x;
            if mask[at as usize] == 0 {
                samples.push(at);
                let value = pixels[(((top + y) * img_w + left + x) * 4) as usize] as i32;
                if value < min_lum {
                    min_lum = value;
                }
                if value > max_lum {
                    max_lum = value;
                }
            }
            x += step;
        }
        y += step;
    }
    if samples.len() < 24 || max_lum - min_lum < 64 {
        return None;
    }
    let middle = (max_lum + min_lum) / 2;
    let mut dark = 0i32;
    for &at in &samples {
        let i = (((top + at / w) * img_w + left + at % w) * 4) as usize;
        if (pixels[i] as i32) < middle {
            dark += 1;
        }
    }
    if (dark as f64) < (samples.len() as f64) * 0.15
        || (dark as f64) > (samples.len() as f64) * 0.85
    {
        return None;
    }
    let mut candidates: Vec<(f64, i32, i32)> = Vec::new();
    let distance = 36.min(w.min(h) / 2);
    for dy in -distance..=distance {
        for dx in -distance..=distance {
            if dx * dx + dy * dy < 36 {
                continue;
            }
            let mut score = 0i32;
            let mut count = 0i32;
            for &at in &samples {
                let x = at % w;
                let y = at / w;
                let sx = x + dx;
                let sy = y + dy;
                if sx < 0 || sx >= w || sy < 0 || sy >= h || mask[(sy * w + sx) as usize] != 0 {
                    continue;
                }
                let a = (((top + y) * img_w + left + x) * 4) as usize;
                let b = (((top + sy) * img_w + left + sx) * 4) as usize;
                score += (pixels[a] as i32 - pixels[b] as i32).abs()
                    + (pixels[a + 1] as i32 - pixels[b + 1] as i32).abs()
                    + (pixels[a + 2] as i32 - pixels[b + 2] as i32).abs();
                count += 1;
            }
            if (count as f64) >= (samples.len() as f64) * 0.35 && score < count * 24 {
                candidates.push(((score as f64) / (count as f64), dx, dy));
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
        for y in 0..h {
            for x in 0..w {
                let idx = (y * w + x) as usize;
                if remaining[idx] == 0 {
                    continue;
                }
                let sx = x + dx;
                let sy = y + dy;
                if sx < 0 || sx >= w || sy < 0 || sy >= h || mask[(sy * w + sx) as usize] != 0 {
                    continue;
                }
                let a = (((top + y) * img_w + left + x) * 4) as usize;
                let b = (((top + sy) * img_w + left + sx) * 4) as usize;
                pixels[a] = pixels[b];
                pixels[a + 1] = pixels[b + 1];
                pixels[a + 2] = pixels[b + 2];
                remaining[idx] = 0;
            }
        }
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

fn compute_mask_impl(
    img: &[u8],
    img_w: i32,
    img_h: i32,
    region_l: i32,
    region_t: i32,
    region_r: i32,
    region_b: i32,
    text_regions: &[(i32, i32, i32, i32)],
    flat_fill: bool,
    mask_out: &mut [u8],
) -> Option<(i32, i32, i32, i32, Option<u32>, i32)> {
    let region_w = region_r - region_l;
    let region_h = region_b - region_t;
    let pad = 4.max(((region_w.min(region_h) as f64) * 0.25).round() as i32);
    let left = clamp_i(region_l - pad, 0, img_w - 1);
    let top = clamp_i(region_t - pad, 0, img_h - 1);
    let right = clamp_i(region_r + pad, 1, img_w);
    let bottom = clamp_i(region_b + pad, 1, img_h);
    let rw = right - left;
    let rh = bottom - top;
    if rw < 6 || rh < 6 {
        return None;
    }
    let n = (rw * rh) as usize;
    if mask_out.len() < n {
        return None;
    }

    let mut lum = uninit_vec(n);
    for y in 0..rh {
        let src_row = (top + y) * img_w + left;
        let dst_row = y * rw;
        for x in 0..rw {
            let i = ((src_row + x) * 4) as usize;
            let v = 0.299 * (img[i] as f64)
                + 0.587 * (img[i + 1] as f64)
                + 0.114 * (img[i + 2] as f64);
            lum[(dst_row + x) as usize] = clamp_i(v.round() as i32, 0, 255) as u8;
        }
    }

    let neighbors: Vec<(i32, i32, i32, i32)> = text_regions
        .iter()
        .copied()
        .filter(|&(rl, rt, rr, rb)| {
            rr + 2 >= left && rl - 2 < right && rb + 2 >= top && rt - 2 < bottom
        })
        .collect();
    let (mut bg_lum, mut unstable_ring) =
        background_ring(&lum, rw, rh, left, top, &neighbors, flat_fill);

    let mut background_color: Option<u32> = None;
    let mut color_candidate: Option<u32> = None;
    {
        let mut histogram = [0i32; 32];
        let mut colors = [0i32; 4096];
        let mut dominant = 0u32;
        let mut occurrences = 0i32;
        let mut samples = 0i32;
        let y0 = top.max(region_t);
        let y1 = bottom.min(region_b);
        let x0 = left.max(region_l);
        let x1 = right.min(region_r);
        for y in y0..y1 {
            for x in x0..x1 {
                histogram[(lum[((y - top) * rw + x - left) as usize] / 8) as usize] += 1;
                let p = ((y * img_w + x) * 4) as usize;
                let r = img[p];
                let g = img[p + 1];
                let b = img[p + 2];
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
        for i in peak.saturating_sub(2)..=(peak + 2).min(31) {
            matching += histogram[i];
            sum += histogram[i] * ((i as i32) * 8 + 4);
        }
        let light_paper = peak >= 28 && bg_lum >= 96 && bg_lum < 224;
        if (unstable_ring || light_paper) && samples > 0 && matching * 3 >= samples * 2 {
            bg_lum = clamp_i(((sum as f64) / (matching as f64)).round() as i32, 0, 255);
            unstable_ring = false;
        }
        let dominant_lum = 0.299 * (((dominant >> 16) & 255) as f64)
            + 0.587 * (((dominant >> 8) & 255) as f64)
            + 0.114 * ((dominant & 255) as f64);
        if samples > 0 && occurrences * 2 > samples && (dominant_lum - bg_lum as f64).abs() <= 16.0
        {
            color_candidate = Some(dominant);
        }
        if samples > 0 && occurrences * 3 >= samples * 2 && (dominant_lum - bg_lum as f64).abs() <= 16.0
        {
            background_color = Some(dominant);
        }
    }

    let threshold = otsu(&lum);
    let (low_mean, high_mean) = class_means(&lum, threshold);
    let bg_is_high = (high_mean - bg_lum as f64).abs() <= (low_mean - bg_lum as f64).abs();
    let text_mean = if bg_is_high { low_mean } else { high_mean };

    let guard = clamp_i(
        1.max(((region_w.min(region_h) as f64) * 0.04).round() as i32),
        1,
        3,
    );
    let allowed_left = clamp_i(region_l - guard - left, 0, rw);
    let allowed_top = clamp_i(region_t - guard - top, 0, rh);
    let allowed_right = clamp_i(region_r + guard - left, 0, rw);
    let allowed_bottom = clamp_i(region_b + guard - top, 0, rh);

    let mut mask = vec![0u8; n];
    let mut mask_count = 0i32;
    let text_is_dark = text_mean < bg_lum as f64;
    for y in 0..rh {
        for x in 0..rw {
            let i = (y * rw + x) as usize;
            let l = lum[i] as i32;
            let is_text = if text_is_dark {
                l <= threshold && (bg_lum - l) >= MIN_MARGIN
            } else {
                l > threshold && (l - bg_lum) >= MIN_MARGIN
            };
            if is_text {
                mask[i] = 1;
            }
            if x < allowed_left || x >= allowed_right || y < allowed_top || y >= allowed_bottom {
                continue;
            }
            if is_text {
                mask_count += 1;
            }
        }
    }

    let allowed_area = 1.max((allowed_right - allowed_left) * (allowed_bottom - allowed_top));
    if mask_count == 0 && background_color.is_none() {
        if let Some(cand) = color_candidate {
            let cand_key = cand & 0xf0f0f0;
            let mut matching = 0i32;
            let mut samples = 0i32;
            for y in 0..rh {
                let step = if y == 0 || y == rh - 1 { 1 } else { rw - 1 };
                let mut x = 0;
                while x < rw {
                    let p = (((top + y) * img_w + left + x) * 4) as usize;
                    let color = rgb_u32(img, p);
                    if (color & 0xf0f0f0) == cand_key {
                        matching += 1;
                    }
                    samples += 1;
                    x += step;
                }
            }
            if matching * 3 >= samples * 2 {
                background_color = Some(cand);
            }
        }
    }
    if mask_count == 0 {
        if let Some(bg) = background_color {
            let red = (bg >> 16) as i32;
            let green = ((bg >> 8) & 255) as i32;
            let blue = (bg & 255) as i32;
            for y in 0..rh {
                for x in 0..rw {
                    let p = (((top + y) * img_w + left + x) * 4) as usize;
                    if (img[p] as i32 - red).abs() < 48
                        && (img[p + 1] as i32 - green).abs() < 48
                        && (img[p + 2] as i32 - blue).abs() < 48
                    {
                        continue;
                    }
                    mask[(y * rw + x) as usize] = 1;
                    if x >= allowed_left
                        && x < allowed_right
                        && y >= allowed_top
                        && y < allowed_bottom
                    {
                        mask_count += 1;
                    }
                }
            }
        }
    }
    if mask_count == 0 || (mask_count as f64) > (allowed_area as f64) * 0.85 {
        return None;
    }

    let separate_ink = isolate_lettering_color(
        img,
        img_w,
        &mut mask,
        left,
        top,
        rw,
        rh,
        allowed_left,
        allowed_top,
        allowed_right,
        allowed_bottom,
    );
    if unstable_ring && !separate_ink {
        return None;
    }
    let short_side = (allowed_right - allowed_left).min(allowed_bottom - allowed_top);
    let (kept, protected) = filter_components(&mut mask, rw, short_side, background_color.is_some());
    if kept == 0 {
        return None;
    }

    let radius = clamp_i(
        2.max(((rw.min(rh) as f64) * 0.03).round() as i32),
        2,
        5,
    );
    for y in 0..rh {
        for x in 0..rw {
            if x < allowed_left || x >= allowed_right || y < allowed_top || y >= allowed_bottom {
                mask[(y * rw + x) as usize] = 0;
            }
        }
    }
    let dilated = dilate(&mask, rw, rh, radius);
    let out = &mut mask_out[..n];
    let mut final_count = 0i32;
    for y in 0..rh {
        for x in 0..rw {
            let i = (y * rw + x) as usize;
            let prot = protected.as_ref().is_some_and(|p| p[i] == 1);
            let v = if x < allowed_left
                || x >= allowed_right
                || y < allowed_top
                || y >= allowed_bottom
                || prot
            {
                0
            } else {
                dilated[i]
            };
            out[i] = v;
            final_count += v as i32;
        }
    }

    {
        let mut colors = [0i32; 4096];
        let mut most = 0i32;
        let mut samples = 0i32;
        let mut paper: Option<u32> = None;
        for y in allowed_top..allowed_bottom {
            for x in allowed_left..allowed_right {
                if out[(y * rw + x) as usize] != 0 {
                    continue;
                }
                let p = (((top + y) * img_w + left + x) * 4) as usize;
                let r = img[p];
                let g = img[p + 1];
                let b = img[p + 2];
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
    }
    if let Some(bg) = background_color {
        let red = (bg >> 16) as i32;
        let green = ((bg >> 8) & 255) as i32;
        let blue = (bg & 255) as i32;
        let mut known = 0i32;
        let mut different = 0i32;
        for y in allowed_top..allowed_bottom {
            for x in allowed_left..allowed_right {
                if out[(y * rw + x) as usize] != 0 {
                    continue;
                }
                let p = (((top + y) * img_w + left + x) * 4) as usize;
                known += 1;
                if (img[p] as i32 - red).abs() > 24
                    || (img[p + 1] as i32 - green).abs() > 24
                    || (img[p + 2] as i32 - blue).abs() > 24
                {
                    different += 1;
                }
            }
        }
        if (different as f64) > (known as f64) * 0.08 {
            background_color = None;
        }
    }

    Some((left, top, rw, rh, background_color, final_count))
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
    if bg_color >= 0 {
        fill_with_background(pixels, img_w, left, top, rw, rh, mask, bg_color);
        return;
    }
    if let Some(remaining) = fill_pattern(pixels, img_w, left, top, rw, rh, mask) {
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
    match compute_mask_impl(
        img, img_w, img_h, region_l, region_t, region_r, region_b, &[], false, out,
    ) {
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
    let mut regions: Vec<(i32, i32, i32, i32)> = Vec::new();
    if !text_regions_ptr.is_null() && text_regions_count > 0 {
        let raw = core::slice::from_raw_parts(text_regions_ptr, (text_regions_count as usize) * 4);
        regions.reserve(text_regions_count as usize);
        for chunk in raw.chunks_exact(4) {
            regions.push((chunk[0], chunk[1], chunk[2], chunk[3]));
        }
    }
    let img = core::slice::from_raw_parts(pixels, expected);
    let out = core::slice::from_raw_parts_mut(mask_out, (img_w as usize) * (img_h as usize));
    match compute_mask_impl(
        img,
        img_w,
        img_h,
        region_l,
        region_t,
        region_r,
        region_b,
        &regions,
        flat_fill != 0,
        out,
    ) {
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
        let res = compute_mask_impl(&pixels, w, h, 24, 24, 76, 52, &[], false, &mut mask);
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
        let res = compute_mask_impl(&pixels, w, h, 25, 20, 115, 60, &[], false, &mut mask);
        let (left, top, rw, _rh, _, count) = res.expect("attached glyph should produce mask");
        assert!(count > 0);
        // Line pixel at (30, 40) should be protected (mask == 0)
        assert_eq!(mask[((40 - top) * rw + (30 - left)) as usize], 0);
        // Glyph pixel far from line at (62, 28) should be masked (mask == 1)
        assert_eq!(mask[((28 - top) * rw + (62 - left)) as usize], 1);
    }

    #[test]
    fn dense_neighbor_regions_do_not_poison_ring() {
        let (w, h) = (120, 120);
        let mut pixels = make_solid_image(w, h, 255, 255, 255);
        // Two adjacent vertical text columns
        let col1 = (20, 20, 46, 100);
        let col2 = (50, 20, 76, 100);
        fill_rect(&mut pixels, w, 26, 30, 40, 44, (10, 10, 10));
        fill_rect(&mut pixels, w, 26, 56, 40, 70, (10, 10, 10));
        fill_rect(&mut pixels, w, 56, 30, 70, 44, (10, 10, 10));
        fill_rect(&mut pixels, w, 56, 56, 70, 70, (10, 10, 10));
        let mut mask = vec![0u8; (w * h) as usize];
        let res = compute_mask_impl(
            &pixels,
            w,
            h,
            col1.0,
            col1.1,
            col1.2,
            col1.3,
            &[col1, col2],
            false,
            &mut mask,
        );
        assert!(res.is_some());
    }
}
