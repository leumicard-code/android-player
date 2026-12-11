// ============================================================================
// waveform.rs — Fast Pure-Rust Symphonia Waveform Peak Scanner (128 Bars)
// ============================================================================

use std::fs::File;
use std::path::Path;

use symphonia::core::audio::SampleBuffer;
use symphonia::core::codecs::{DecoderOptions, CODEC_TYPE_NULL};
use symphonia::core::errors::Error as SymphoniaError;
use symphonia::core::formats::FormatOptions;
use symphonia::core::io::MediaSourceStream;
use symphonia::core::meta::MetadataOptions;
use symphonia::core::probe::Hint;

pub fn scan_waveform_peaks(path: &Path, bar_count: usize) -> Option<Vec<f32>> {
    if bar_count == 0 {
        return None;
    }
    let file = File::open(path).ok()?;
    let mss = MediaSourceStream::new(Box::new(file), Default::default());

    let mut hint = Hint::new();
    if let Some(ext) = path.extension().and_then(|e| e.to_str()) {
        hint.with_extension(ext);
    }

    let probed = symphonia::default::get_probe()
        .format(
            &hint,
            mss,
            &FormatOptions::default(),
            &MetadataOptions::default(),
        )
        .ok()?;

    let mut format = probed.format;
    let track = format
        .tracks()
        .iter()
        .find(|t| t.codec_params.codec != CODEC_TYPE_NULL)?;
    let track_id = track.id;

    let mut decoder = symphonia::default::get_codecs()
        .make(&track.codec_params, &DecoderOptions::default())
        .ok()?;

    let mut raw_blocks: Vec<f32> = Vec::with_capacity(4096);
    let mut sample_buf: Option<SampleBuffer<f32>> = None;

    // Limit total packets decoded for ultra-long files to keep scan snappy (<1.5s)
    let mut packet_count: usize = 0;

    loop {
        let packet = match format.next_packet() {
            Ok(p) => p,
            Err(SymphoniaError::IoError(_)) => break,
            Err(SymphoniaError::ResetRequired) => {
                decoder.reset();
                continue;
            }
            Err(_) => break,
        };

        if packet.track_id() != track_id {
            continue;
        }
        packet_count += 1;
        // For huge files (>12,000 packets, ~5+ min MP3), stride packets to stay fast
        if packet_count > 12000 && packet_count % 2 == 1 {
            continue;
        }

        let decoded = match decoder.decode(&packet) {
            Ok(d) => d,
            Err(_) => continue,
        };

        let spec = *decoded.spec();
        let ch = spec.channels.count().max(1);
        let duration = decoded.capacity() as u64;

        let buf = sample_buf.get_or_insert_with(|| SampleBuffer::<f32>::new(duration, spec));
        if buf.capacity() < decoded.capacity() * ch {
            *buf = SampleBuffer::<f32>::new(duration, spec);
        }
        buf.copy_interleaved_ref(decoded);
        let samples = buf.samples();

        if samples.is_empty() {
            continue;
        }

        // Compute one RMS+Peak value per packet (fast and faithful envelope)
        let mut sum_sq = 0.0_f32;
        let mut peak = 0.0_f32;
        let step = (ch * 4).max(1); // lightweight decimation inside packet
        let mut n = 0usize;
        let mut i = 0usize;
        while i < samples.len() {
            let s = samples[i].abs();
            if s.is_finite() {
                if s > peak {
                    peak = s;
                }
                sum_sq += s * s;
            }
            n += 1;
            i += step;
        }
        if n > 0 {
            let rms = (sum_sq / n as f32).sqrt();
            raw_blocks.push((rms * 0.65 + peak * 0.35).clamp(0.0, 1.0));
        }
    }

    if raw_blocks.is_empty() {
        return None;
    }

    let mut bars = vec![0.12_f32; bar_count];
    let len = raw_blocks.len();
    for i in 0..bar_count {
        let start = (i * len) / bar_count;
        let end = (((i + 1) * len) / bar_count).max(start + 1).min(len);
        let mut max_v = 0.0_f32;
        let mut sum_v = 0.0_f32;
        for &v in &raw_blocks[start..end] {
            if v > max_v {
                max_v = v;
            }
            sum_v += v;
        }
        let avg = sum_v / (end - start).max(1) as f32;
        bars[i] = max_v * 0.6 + avg * 0.4;
    }

    let global_max = bars.iter().copied().fold(0.001_f32, f32::max);
    for v in &mut bars {
        let norm = (*v / global_max).clamp(0.0, 1.0);
        *v = (0.10 + 0.90 * norm.powf(0.72)).clamp(0.10, 1.0);
    }

    Some(bars)
}
