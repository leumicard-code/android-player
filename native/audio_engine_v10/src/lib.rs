// ============================================================================
// lib.rs — Audio Engine V10 Pure Rust 32-Bit Float Engine (Symphonia + AAudio)
// Exposed cleanly to Flutter via `dart:ffi` (`extern "C"`).
// ============================================================================

mod aaudio;
mod dsp;
mod waveform;

use std::ffi::{c_char, CStr};
use std::fs::File;
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, AtomicU32, AtomicU64, AtomicUsize, Ordering};
use std::sync::{mpsc, Arc, Mutex, OnceLock};
use std::thread;
use std::time::Duration;

use symphonia::core::audio::SampleBuffer;
use symphonia::core::codecs::{
    CodecParameters, DecoderOptions, CODEC_TYPE_AAC, CODEC_TYPE_ALAC, CODEC_TYPE_FLAC,
    CODEC_TYPE_MP3, CODEC_TYPE_NULL, CODEC_TYPE_OPUS, CODEC_TYPE_PCM_F32LE, CODEC_TYPE_PCM_S16LE,
    CODEC_TYPE_PCM_S24LE, CODEC_TYPE_PCM_S32LE, CODEC_TYPE_VORBIS,
};
use symphonia::core::errors::Error as SymphoniaError;
use symphonia::core::formats::{FormatOptions, SeekMode, SeekTo};
use symphonia::core::io::MediaSourceStream;
use symphonia::core::meta::{MetadataOptions, StandardTagKey};
use symphonia::core::probe::Hint;
use symphonia::core::units::Time;

use crate::dsp::{DspProcessor, SPECTRUM_BANDS};

// Lock-free SPSC stereo ring buffer (~2 seconds at 48 kHz = 192,000 floats)
const RING_CAP: usize = 262_144; // power of 2 for fast masking
const RING_MASK: usize = RING_CAP - 1;

struct SpscRingBuffer {
    data: Box<[f32]>,
    write_idx: AtomicUsize,
    read_idx: AtomicUsize,
}

impl SpscRingBuffer {
    fn new() -> Self {
        Self {
            data: vec![0.0; RING_CAP].into_boxed_slice(),
            write_idx: AtomicUsize::new(0),
            read_idx: AtomicUsize::new(0),
        }
    }

    fn clear(&self) {
        let w = self.write_idx.load(Ordering::Acquire);
        self.read_idx.store(w, Ordering::Release);
    }

    fn available_read(&self) -> usize {
        let w = self.write_idx.load(Ordering::Acquire);
        let r = self.read_idx.load(Ordering::Acquire);
        w.wrapping_sub(r)
    }

    fn available_write(&self) -> usize {
        RING_CAP.saturating_sub(self.available_read() + 4)
    }

    /// Producer-only push of interleaved stereo floats.
    unsafe fn push_slice(&self, src: &[f32]) -> usize {
        let avail = self.available_write();
        let count = (src.len().min(avail)) & !1; // always even (stereo frames)
        if count == 0 {
            return 0;
        }
        let w = self.write_idx.load(Ordering::Relaxed);
        let ptr = self.data.as_ptr() as *mut f32;
        for i in 0..count {
            *ptr.add((w + i) & RING_MASK) = src[i];
        }
        self.write_idx.store(w.wrapping_add(count), Ordering::Release);
        count
    }

    /// Consumer-only pop into interleaved stereo output buffer.
    unsafe fn pop_slice(&self, dst: &mut [f32]) -> usize {
        let avail = self.available_read();
        let count = (dst.len().min(avail)) & !1;
        if count == 0 {
            return 0;
        }
        let r = self.read_idx.load(Ordering::Relaxed);
        let ptr = self.data.as_ptr();
        for i in 0..count {
            dst[i] = *ptr.add((r + i) & RING_MASK);
        }
        self.read_idx.store(r.wrapping_add(count), Ordering::Release);
        count
    }
}

unsafe impl Sync for SpscRingBuffer {}
unsafe impl Send for SpscRingBuffer {}

#[derive(Default, Clone)]
struct TrackMeta {
    title: String,
    artist: String,
    badge: String,
}

enum DecodeCmd {
    Load(PathBuf),
    Seek(f64),
    Stop,
}

struct SharedAudioState {
    ring: SpscRingBuffer,
    dsp: Mutex<DspProcessor>,
    spectrum_out: Mutex<[f32; SPECTRUM_BANDS]>,
    meta: Mutex<TrackMeta>,
    is_playing: AtomicBool,
    decoder_eof: AtomicBool,
    eos_triggered: AtomicBool,
    aaudio_needs_reopen: AtomicBool,
    out_sample_rate: AtomicU32,
    position_ms: AtomicU64,
    duration_ms: AtomicU64,
    frames_played_since_seek: AtomicU64,
    seek_base_ms: AtomicU64,
}

struct EngineRuntime {
    shared: Arc<SharedAudioState>,
    cmd_tx: Mutex<mpsc::Sender<DecodeCmd>>,
    #[cfg(target_os = "android")]
    aaudio_stream: Mutex<usize>, // raw *mut AAudioStream stored as usize
}

static ENGINE: OnceLock<EngineRuntime> = OnceLock::new();

#[cfg(target_os = "android")]
extern "C" fn aaudio_callback(
    _stream: *mut aaudio::AAudioStream,
    user_data: *mut std::ffi::c_void,
    audio_data: *mut std::ffi::c_void,
    num_frames: i32,
) -> aaudio::aaudio_data_callback_result_t {
    if user_data.is_null() || audio_data.is_null() || num_frames <= 0 {
        return aaudio::AAUDIO_CALLBACK_RESULT_CONTINUE;
    }

    let shared = unsafe { &*(user_data as *const SharedAudioState) };
    let total_samples = (num_frames as usize) * 2;
    let out_slice = unsafe { std::slice::from_raw_parts_mut(audio_data as *mut f32, total_samples) };

    if !shared.is_playing.load(Ordering::Acquire) {
        out_slice.fill(0.0);
        return aaudio::AAUDIO_CALLBACK_RESULT_CONTINUE;
    }

    let popped = unsafe { shared.ring.pop_slice(out_slice) };
    if popped < total_samples {
        out_slice[popped..].fill(0.0);
        if popped == 0 && shared.decoder_eof.load(Ordering::Acquire) {
            shared.is_playing.store(false, Ordering::Release);
            shared.eos_triggered.store(true, Ordering::Release);
        }
    }

    if popped > 0 {
        let frames_consumed = (popped / 2) as u64;
        let total_frames = shared
            .frames_played_since_seek
            .fetch_add(frames_consumed, Ordering::Relaxed)
            + frames_consumed;
        let sr = shared.out_sample_rate.load(Ordering::Relaxed).max(8000) as u64;
        let base_ms = shared.seek_base_ms.load(Ordering::Relaxed);
        let pos_ms = base_ms + (total_frames * 1000) / sr;
        let dur_ms = shared.duration_ms.load(Ordering::Relaxed);
        shared.position_ms.store(
            if dur_ms > 0 { pos_ms.min(dur_ms) } else { pos_ms },
            Ordering::Relaxed,
        );
    }

    if let Ok(mut dsp) = shared.dsp.try_lock() {
        dsp.process_interleaved(out_slice);
        if let Ok(mut spec) = shared.spectrum_out.try_lock() {
            *spec = dsp.spectrum_bars;
        }
    }

    aaudio::AAUDIO_CALLBACK_RESULT_CONTINUE
}

#[cfg(target_os = "android")]
extern "C" fn aaudio_error_callback(
    _stream: *mut aaudio::AAudioStream,
    user_data: *mut std::ffi::c_void,
    _error: aaudio::aaudio_result_t,
) {
    if !user_data.is_null() {
        let shared = unsafe { &*(user_data as *const SharedAudioState) };
        // Android disconnected the stream (idle timeout, Bluetooth/headphone change, etc.)
        shared.aaudio_needs_reopen.store(true, Ordering::Release);
    }
}

#[cfg(target_os = "android")]
fn open_aaudio_stream(shared: &Arc<SharedAudioState>) -> Option<(*mut aaudio::AAudioStream, u32)> {
    unsafe {
        let mut builder: *mut aaudio::AAudioStreamBuilder = std::ptr::null_mut();
        if aaudio::AAudio_createStreamBuilder(&mut builder) != aaudio::AAUDIO_OK || builder.is_null()
        {
            return None;
        }

        aaudio::AAudioStreamBuilder_setDirection(builder, aaudio::AAUDIO_DIRECTION_OUTPUT);
        aaudio::AAudioStreamBuilder_setSharingMode(builder, aaudio::AAUDIO_SHARING_MODE_SHARED);
        aaudio::AAudioStreamBuilder_setChannelCount(builder, 2);
        aaudio::AAudioStreamBuilder_setFormat(builder, aaudio::AAUDIO_FORMAT_PCM_FLOAT);
        aaudio::AAudioStreamBuilder_setPerformanceMode(
            builder,
            aaudio::AAUDIO_PERFORMANCE_MODE_LOW_LATENCY,
        );
        aaudio::AAudioStreamBuilder_setUsage(builder, aaudio::AAUDIO_USAGE_MEDIA);
        aaudio::AAudioStreamBuilder_setContentType(builder, aaudio::AAUDIO_CONTENT_TYPE_MUSIC);

        // Pass raw pointer to Arc's inner SharedAudioState (lives for program lifetime in OnceLock)
        let user_ptr = Arc::as_ptr(shared) as *mut std::ffi::c_void;
        aaudio::AAudioStreamBuilder_setDataCallback(builder, aaudio_callback, user_ptr);
        aaudio::AAudioStreamBuilder_setErrorCallback(builder, aaudio_error_callback, user_ptr);

        let mut stream: *mut aaudio::AAudioStream = std::ptr::null_mut();
        let res = aaudio::AAudioStreamBuilder_openStream(builder, &mut stream);
        aaudio::AAudioStreamBuilder_delete(builder);

        if res != aaudio::AAUDIO_OK || stream.is_null() {
            return None;
        }

        let actual_sr = aaudio::AAudioStream_getSampleRate(stream).max(44100) as u32;
        if aaudio::AAudioStream_requestStart(stream) != aaudio::AAUDIO_OK {
            let _ = aaudio::AAudioStream_close(stream);
            return None;
        }
        Some((stream, actual_sr))
    }
}

impl EngineRuntime {
    /// Ensures the Android AAudio output stream is open, connected, and running.
    /// Automatically recovers from idle disconnects, Bluetooth/headphone routing changes,
    /// or paused/stopped states.
    fn ensure_aaudio_running(&self) {
        #[cfg(target_os = "android")]
        {
            let Ok(mut guard) = self.aaudio_stream.lock() else {
                return;
            };
            let current_ptr = *guard as *mut aaudio::AAudioStream;
            let force_reopen = self.shared.aaudio_needs_reopen.swap(false, Ordering::AcqRel);

            if !current_ptr.is_null() && !force_reopen {
                let state = unsafe { aaudio::AAudioStream_getState(current_ptr) };
                if state == aaudio::AAUDIO_STREAM_STATE_STARTED
                    || state == aaudio::AAUDIO_STREAM_STATE_STARTING
                {
                    return;
                }
                if state == aaudio::AAUDIO_STREAM_STATE_PAUSED
                    || state == aaudio::AAUDIO_STREAM_STATE_STOPPED
                {
                    let res = unsafe { aaudio::AAudioStream_requestStart(current_ptr) };
                    if res == aaudio::AAUDIO_OK {
                        return;
                    }
                }
            }

            // Close stale or disconnected stream cleanly before opening a fresh one
            if !current_ptr.is_null() {
                unsafe {
                    let _ = aaudio::AAudioStream_requestStop(current_ptr);
                    let _ = aaudio::AAudioStream_close(current_ptr);
                }
                *guard = 0;
            }

            if let Some((new_stream, sr)) = open_aaudio_stream(&self.shared) {
                self.shared.out_sample_rate.store(sr, Ordering::Relaxed);
                if let Ok(mut dsp) = self.shared.dsp.lock() {
                    dsp.set_sample_rate(sr as f32);
                }
                *guard = new_stream as usize;
            }
        }
    }

    /// Cleanly releases the AAudio stream while idle/paused/stopped so Android never
    /// leaves a zombie stream open and battery drain drops to zero.
    fn release_aaudio_stream(&self) {
        #[cfg(target_os = "android")]
        {
            if let Ok(mut guard) = self.aaudio_stream.lock() {
                let current_ptr = *guard as *mut aaudio::AAudioStream;
                if !current_ptr.is_null() {
                    unsafe {
                        let _ = aaudio::AAudioStream_requestStop(current_ptr);
                        let _ = aaudio::AAudioStream_close(current_ptr);
                    }
                    *guard = 0;
                }
            }
            self.shared.aaudio_needs_reopen.store(false, Ordering::Release);
        }
    }
}

fn format_codec_badge(params: &CodecParameters, path: &PathBuf) -> String {
    let codec_name = match params.codec {
        CODEC_TYPE_FLAC => "FLAC",
        CODEC_TYPE_MP3 => "MP3",
        CODEC_TYPE_AAC => "AAC",
        CODEC_TYPE_ALAC => "ALAC",
        CODEC_TYPE_VORBIS => "OGG",
        CODEC_TYPE_OPUS => "Opus",
        CODEC_TYPE_PCM_S16LE
        | CODEC_TYPE_PCM_S24LE
        | CODEC_TYPE_PCM_S32LE
        | CODEC_TYPE_PCM_F32LE => "WAV",
        _ => path
            .extension()
            .and_then(|e| e.to_str())
            .map(|s| match s.to_ascii_lowercase().as_str() {
                "flac" => "FLAC",
                "mp3" => "MP3",
                "wav" => "WAV",
                "m4a" | "aac" => "AAC",
                "ogg" => "OGG",
                "opus" => "Opus",
                _ => "PCM",
            })
            .unwrap_or("PCM"),
    };

    let mut parts = Vec::new();
    if let Some(bits) = params.bits_per_sample {
        if bits >= 24 && (codec_name == "FLAC" || codec_name == "WAV" || codec_name == "ALAC") {
            parts.push(format!("{codec_name} {bits}b"));
        } else {
            parts.push(codec_name.to_string());
        }
    } else {
        parts.push(codec_name.to_string());
    }

    if let Some(sr) = params.sample_rate {
        if sr % 1000 == 0 {
            parts.push(format!("{}kHz", sr / 1000));
        } else {
            parts.push(format!("{:.1}kHz", sr as f64 / 1000.0));
        }
    }
    parts.join(" ")
}

struct ActiveDecoder {
    format: Box<dyn symphonia::core::formats::FormatReader>,
    decoder: Box<dyn symphonia::core::codecs::Decoder>,
    track_id: u32,
    src_sr: f64,
    sample_buf: Option<SampleBuffer<f32>>,
    resample_phase: f64,
    prev_l: f32,
    prev_r: f32,
    pending: Vec<f32>,
    pending_off: usize,
}

impl ActiveDecoder {
    fn open(path: &PathBuf, shared: &SharedAudioState) -> Option<Self> {
        let file = File::open(path).ok()?;
        let mss = MediaSourceStream::new(Box::new(file), Default::default());

        let mut hint = Hint::new();
        if let Some(ext) = path.extension().and_then(|e| e.to_str()) {
            hint.with_extension(ext);
        }

        let mut probed = symphonia::default::get_probe()
            .format(
                &hint,
                mss,
                &FormatOptions {
                    enable_gapless: true,
                    ..Default::default()
                },
                &MetadataOptions::default(),
            )
            .ok()?;

        // Extract embedded tags (ID3 / Vorbis / FLAC / MP4)
        let mut title = String::new();
        let mut artist = String::new();

        if let Some(meta_rev) = probed.metadata.get().and_then(|m| m.current().cloned()) {
            for tag in meta_rev.tags() {
                match tag.std_key {
                    Some(StandardTagKey::TrackTitle) if title.is_empty() => {
                        title = tag.value.to_string();
                    }
                    Some(StandardTagKey::Artist) | Some(StandardTagKey::AlbumArtist)
                        if artist.is_empty() =>
                    {
                        artist = tag.value.to_string();
                    }
                    _ => {}
                }
            }
        }
        if let Some(meta_rev) = probed.format.metadata().current() {
            for tag in meta_rev.tags() {
                match tag.std_key {
                    Some(StandardTagKey::TrackTitle) if title.is_empty() => {
                        title = tag.value.to_string();
                    }
                    Some(StandardTagKey::Artist) | Some(StandardTagKey::AlbumArtist)
                        if artist.is_empty() =>
                    {
                        artist = tag.value.to_string();
                    }
                    _ => {}
                }
            }
        }

        let track = probed
            .format
            .tracks()
            .iter()
            .find(|t| t.codec_params.codec != CODEC_TYPE_NULL)?
            .clone();

        let src_sr = track.codec_params.sample_rate.unwrap_or(44100) as f64;
        let duration_ms = match (track.codec_params.n_frames, track.codec_params.time_base) {
            (Some(n_frames), Some(tb)) => {
                let t = tb.calc_time(n_frames);
                (t.seconds * 1000) + (t.frac * 1000.0) as u64
            }
            (Some(n_frames), None) => ((n_frames as f64 / src_sr) * 1000.0) as u64,
            _ => 0,
        };

        let badge = format_codec_badge(&track.codec_params, path);
        if let Ok(mut m) = shared.meta.lock() {
            m.title = title;
            m.artist = artist;
            m.badge = badge;
        }
        shared.duration_ms.store(duration_ms, Ordering::Relaxed);
        shared.position_ms.store(0, Ordering::Relaxed);
        shared.seek_base_ms.store(0, Ordering::Relaxed);
        shared.frames_played_since_seek.store(0, Ordering::Relaxed);

        let decoder = symphonia::default::get_codecs()
            .make(&track.codec_params, &DecoderOptions::default())
            .ok()?;

        Some(Self {
            format: probed.format,
            decoder,
            track_id: track.id,
            src_sr,
            sample_buf: None,
            resample_phase: 0.0,
            prev_l: 0.0,
            prev_r: 0.0,
            pending: Vec::with_capacity(8192),
            pending_off: 0,
        })
    }

    fn seek(&mut self, seconds: f64, shared: &SharedAudioState) {
        let clamped = seconds.max(0.0);
        let secs = clamped.floor() as u64;
        let frac = clamped - secs as f64;
        let _ = self.format.seek(
            SeekMode::Coarse,
            SeekTo::Time {
                time: Time::new(secs, frac),
                track_id: Some(self.track_id),
            },
        );
        self.decoder.reset();
        self.pending.clear();
        self.pending_off = 0;
        self.resample_phase = 0.0;
        shared.ring.clear();
        let target_ms = (clamped * 1000.0) as u64;
        shared.seek_base_ms.store(target_ms, Ordering::Relaxed);
        shared.position_ms.store(target_ms, Ordering::Relaxed);
        shared.frames_played_since_seek.store(0, Ordering::Relaxed);
        shared.decoder_eof.store(false, Ordering::Release);
        shared.eos_triggered.store(false, Ordering::Release);
    }

    /// Decodes next packet and converts/resamples to interleaved stereo `f32` at `out_sr`.
    /// Returns `false` on EOF.
    fn decode_next_into_pending(&mut self, out_sr: f64) -> bool {
        self.pending.clear();
        self.pending_off = 0;

        loop {
            let packet = match self.format.next_packet() {
                Ok(p) => p,
                Err(SymphoniaError::IoError(_)) => return false,
                Err(SymphoniaError::ResetRequired) => {
                    self.decoder.reset();
                    continue;
                }
                Err(_) => return false,
            };

            if packet.track_id() != self.track_id {
                continue;
            }

            let decoded = match self.decoder.decode(&packet) {
                Ok(d) => d,
                Err(_) => continue,
            };

            let spec = *decoded.spec();
            let ch = spec.channels.count().max(1);
            let dur = decoded.capacity() as u64;
            let buf = self
                .sample_buf
                .get_or_insert_with(|| SampleBuffer::<f32>::new(dur, spec));
            if buf.capacity() < decoded.capacity() * ch {
                *buf = SampleBuffer::<f32>::new(dur, spec);
            }
            buf.copy_interleaved_ref(decoded);
            let src = buf.samples();
            let src_frames = src.len() / ch;
            if src_frames == 0 {
                continue;
            }

            // Fast path when sample rates match (zero resampling needed)
            if (self.src_sr - out_sr).abs() < 1.0 {
                self.pending.reserve(src_frames * 2);
                if ch == 2 {
                    self.pending.extend_from_slice(src);
                } else if ch == 1 {
                    for &s in src {
                        self.pending.push(s);
                        self.pending.push(s);
                    }
                } else {
                    for f in 0..src_frames {
                        self.pending.push(src[f * ch]);
                        self.pending.push(src[f * ch + 1]);
                    }
                }
                let last_idx = (src_frames - 1) * ch;
                self.prev_l = src[last_idx];
                self.prev_r = if ch > 1 { src[last_idx + 1] } else { src[last_idx] };
                return true;
            }

            // Linear-interpolated stereo resampler (handles 44.1/48/96/192 kHz cleanly)
            let step = self.src_sr / out_sr;
            let est_out = ((src_frames as f64) / step).ceil() as usize + 4;
            self.pending.reserve(est_out * 2);

            let mut pos = self.resample_phase;
            while pos < src_frames as f64 {
                let idx = pos.floor() as isize;
                let frac = (pos - idx as f64) as f32;

                let (l0, r0) = if idx < 0 {
                    (self.prev_l, self.prev_r)
                } else {
                    let i = (idx as usize) * ch;
                    (src[i], if ch > 1 { src[i + 1] } else { src[i] })
                };
                let (l1, r1) = if (idx + 1) as usize >= src_frames {
                    let i = (src_frames - 1) * ch;
                    (src[i], if ch > 1 { src[i + 1] } else { src[i] })
                } else if idx + 1 < 0 {
                    (self.prev_l, self.prev_r)
                } else {
                    let i = ((idx + 1) as usize) * ch;
                    (src[i], if ch > 1 { src[i + 1] } else { src[i] })
                };

                self.pending.push(l0 + (l1 - l0) * frac);
                self.pending.push(r0 + (r1 - r0) * frac);
                pos += step;
            }
            self.resample_phase = pos - src_frames as f64;
            let last_idx = (src_frames - 1) * ch;
            self.prev_l = src[last_idx];
            self.prev_r = if ch > 1 { src[last_idx + 1] } else { src[last_idx] };
            return true;
        }
    }
}

fn spawn_decoder_thread(shared: Arc<SharedAudioState>, cmd_rx: mpsc::Receiver<DecodeCmd>) {
    thread::spawn(move || {
        let mut active: Option<ActiveDecoder> = None;

        loop {
            // Drain all pending control commands first
            while let Ok(cmd) = cmd_rx.try_recv() {
                match cmd {
                    DecodeCmd::Load(path) => {
                        shared.ring.clear();
                        shared.decoder_eof.store(false, Ordering::Release);
                        shared.eos_triggered.store(false, Ordering::Release);
                        if let Ok(mut dsp) = shared.dsp.lock() {
                            dsp.reset_state();
                        }
                        active = ActiveDecoder::open(&path, &shared);
                        if active.is_none() {
                            shared.decoder_eof.store(true, Ordering::Release);
                        }
                    }
                    DecodeCmd::Seek(sec) => {
                        if let Some(ref mut dec) = active {
                            dec.seek(sec, &shared);
                        }
                    }
                    DecodeCmd::Stop => {
                        active = None;
                        shared.ring.clear();
                        shared.position_ms.store(0, Ordering::Relaxed);
                        shared.seek_base_ms.store(0, Ordering::Relaxed);
                        shared.frames_played_since_seek.store(0, Ordering::Relaxed);
                        shared.decoder_eof.store(false, Ordering::Release);
                        shared.eos_triggered.store(false, Ordering::Release);
                        if let Ok(mut dsp) = shared.dsp.lock() {
                            dsp.reset_state();
                        }
                    }
                }
            }

            let Some(ref mut dec) = active else {
                // Idle: wait for next command without burning CPU
                if let Ok(cmd) = cmd_rx.recv_timeout(Duration::from_millis(50)) {
                    match cmd {
                        DecodeCmd::Load(path) => {
                            shared.ring.clear();
                            shared.decoder_eof.store(false, Ordering::Release);
                            shared.eos_triggered.store(false, Ordering::Release);
                            if let Ok(mut dsp) = shared.dsp.lock() {
                                dsp.reset_state();
                            }
                            active = ActiveDecoder::open(&path, &shared);
                        }
                        DecodeCmd::Stop => {}
                        DecodeCmd::Seek(_) => {}
                    }
                }
                continue;
            };

            if shared.decoder_eof.load(Ordering::Acquire) {
                thread::sleep(Duration::from_millis(15));
                continue;
            }

            // Fill ring buffer when there is space
            if shared.ring.available_write() < 4096 {
                thread::sleep(Duration::from_millis(8));
                continue;
            }

            if dec.pending_off >= dec.pending.len() {
                let out_sr = shared.out_sample_rate.load(Ordering::Relaxed).max(44100) as f64;
                if !dec.decode_next_into_pending(out_sr) {
                    shared.decoder_eof.store(true, Ordering::Release);
                    continue;
                }
            }

            let rem = &dec.pending[dec.pending_off..];
            let pushed = unsafe { shared.ring.push_slice(rem) };
            dec.pending_off += pushed;
            if pushed == 0 {
                thread::sleep(Duration::from_millis(6));
            }
        }
    });
}

fn get_or_init_engine() -> &'static EngineRuntime {
    ENGINE.get_or_init(|| {
        let shared = Arc::new(SharedAudioState {
            ring: SpscRingBuffer::new(),
            dsp: Mutex::new(DspProcessor::new(48000.0)),
            spectrum_out: Mutex::new([0.0; SPECTRUM_BANDS]),
            meta: Mutex::new(TrackMeta::default()),
            is_playing: AtomicBool::new(false),
            decoder_eof: AtomicBool::new(false),
            eos_triggered: AtomicBool::new(false),
            aaudio_needs_reopen: AtomicBool::new(false),
            out_sample_rate: AtomicU32::new(48000),
            position_ms: AtomicU64::new(0),
            duration_ms: AtomicU64::new(0),
            frames_played_since_seek: AtomicU64::new(0),
            seek_base_ms: AtomicU64::new(0),
        });

        let (tx, rx) = mpsc::channel::<DecodeCmd>();
        spawn_decoder_thread(Arc::clone(&shared), rx);

        EngineRuntime {
            shared,
            cmd_tx: Mutex::new(tx),
            #[cfg(target_os = "android")]
            aaudio_stream: Mutex::new(0),
        }
    })
}

// ============================================================================
// C ABI Exports for Flutter `dart:ffi`
// ============================================================================

#[no_mangle]
pub extern "C" fn ae_init() -> i32 {
    let _ = get_or_init_engine();
    1
}

#[no_mangle]
pub extern "C" fn ae_load_file(path: *const c_char) -> i32 {
    if path.is_null() {
        return 0;
    }
    let Ok(cstr) = unsafe { CStr::from_ptr(path) }.to_str() else {
        return 0;
    };
    let eng = get_or_init_engine();
    eng.shared.is_playing.store(false, Ordering::Release);
    eng.shared.decoder_eof.store(false, Ordering::Release);
    eng.shared.eos_triggered.store(false, Ordering::Release);
    if let Ok(tx) = eng.cmd_tx.lock() {
        let _ = tx.send(DecodeCmd::Load(PathBuf::from(cstr)));
    }
    // Ensure a live, healthy AAudio output stream (recovers from idle disconnect or device change)
    eng.ensure_aaudio_running();
    // Brief pre-buffer wait so metadata/duration and initial audio frames populate immediately
    thread::sleep(Duration::from_millis(50));
    eng.shared.is_playing.store(true, Ordering::Release);
    1
}

#[no_mangle]
pub extern "C" fn ae_play() -> i32 {
    let eng = get_or_init_engine();
    eng.ensure_aaudio_running();
    eng.shared.is_playing.store(true, Ordering::Release);
    1
}

#[no_mangle]
pub extern "C" fn ae_pause() -> i32 {
    let eng = get_or_init_engine();
    eng.shared.is_playing.store(false, Ordering::Release);
    eng.release_aaudio_stream();
    1
}

#[no_mangle]
pub extern "C" fn ae_stop() -> i32 {
    let eng = get_or_init_engine();
    eng.shared.is_playing.store(false, Ordering::Release);
    eng.release_aaudio_stream();
    if let Ok(tx) = eng.cmd_tx.lock() {
        let _ = tx.send(DecodeCmd::Stop);
    }
    if let Ok(mut spec) = eng.shared.spectrum_out.lock() {
        spec.fill(0.0);
    }
    1
}

#[no_mangle]
pub extern "C" fn ae_seek(seconds: f64) -> i32 {
    let eng = get_or_init_engine();
    if let Ok(tx) = eng.cmd_tx.lock() {
        let _ = tx.send(DecodeCmd::Seek(seconds));
    }
    1
}

#[no_mangle]
pub extern "C" fn ae_is_playing() -> i32 {
    let eng = get_or_init_engine();
    if eng.shared.is_playing.load(Ordering::Acquire) {
        1
    } else {
        0
    }
}

#[no_mangle]
pub extern "C" fn ae_take_eos() -> i32 {
    let eng = get_or_init_engine();
    // Auto-recover mid-song if Bluetooth / headphones were connected or disconnected
    if eng.shared.is_playing.load(Ordering::Acquire)
        && eng.shared.aaudio_needs_reopen.load(Ordering::Acquire)
    {
        eng.ensure_aaudio_running();
    }
    if eng.shared.eos_triggered.swap(false, Ordering::AcqRel) {
        eng.release_aaudio_stream();
        1
    } else {
        0
    }
}

#[no_mangle]
pub extern "C" fn ae_get_position() -> f64 {
    let eng = get_or_init_engine();
    eng.shared.position_ms.load(Ordering::Relaxed) as f64 / 1000.0
}

#[no_mangle]
pub extern "C" fn ae_get_duration() -> f64 {
    let eng = get_or_init_engine();
    eng.shared.duration_ms.load(Ordering::Relaxed) as f64 / 1000.0
}

#[no_mangle]
pub extern "C" fn ae_set_volume(vol: f64) {
    let eng = get_or_init_engine();
    if let Ok(mut dsp) = eng.shared.dsp.lock() {
        dsp.set_volume(vol as f32);
    }
}

#[no_mangle]
pub extern "C" fn ae_set_mute(muted: i32) {
    let eng = get_or_init_engine();
    if let Ok(mut dsp) = eng.shared.dsp.lock() {
        dsp.set_muted(muted != 0);
    }
}

#[no_mangle]
pub extern "C" fn ae_set_eq_band(band: i32, gain_db: f64) {
    if !(0..10).contains(&band) {
        return;
    }
    let eng = get_or_init_engine();
    if let Ok(mut dsp) = eng.shared.dsp.lock() {
        dsp.set_eq_band(band as usize, gain_db as f32);
    }
}

#[no_mangle]
pub extern "C" fn ae_set_auto_headroom(enabled: i32) {
    let eng = get_or_init_engine();
    if let Ok(mut dsp) = eng.shared.dsp.lock() {
        dsp.set_auto_headroom(enabled != 0);
    }
}

#[no_mangle]
pub extern "C" fn ae_set_stereo_widening(amount: f32) {
    let eng = get_or_init_engine();
    if let Ok(mut dsp) = eng.shared.dsp.lock() {
        dsp.set_stereo_widening(amount);
    }
}

#[no_mangle]
pub extern "C" fn ae_set_punch_enabled(enabled: i32) {
    let eng = get_or_init_engine();
    if let Ok(mut dsp) = eng.shared.dsp.lock() {
        dsp.set_punch_enabled(enabled != 0);
    }
}

#[no_mangle]
pub extern "C" fn ae_set_room_reverb(amount: f32) {
    let eng = get_or_init_engine();
    if let Ok(mut dsp) = eng.shared.dsp.lock() {
        dsp.set_room_reverb(amount);
    }
}

#[no_mangle]
pub extern "C" fn ae_is_limiter_active() -> i32 {
    let eng = get_or_init_engine();
    if let Ok(dsp) = eng.shared.dsp.lock() {
        if dsp.is_limiter_active() {
            1
        } else {
            0
        }
    } else {
        0
    }
}

#[no_mangle]
pub extern "C" fn ae_get_spectrum(out_ptr: *mut f32, count: usize) -> i32 {
    if out_ptr.is_null() || count == 0 {
        return 0;
    }
    let eng = get_or_init_engine();
    let n = count.min(SPECTRUM_BANDS);
    if let Ok(spec) = eng.shared.spectrum_out.try_lock() {
        let out = unsafe { std::slice::from_raw_parts_mut(out_ptr, n) };
        out.copy_from_slice(&spec[..n]);
        1
    } else {
        0
    }
}

fn copy_str_to_buf(s: &str, buf: *mut u8, max_len: usize) -> usize {
    if buf.is_null() || max_len == 0 {
        return 0;
    }
    let bytes = s.as_bytes();
    let n = bytes.len().min(max_len);
    unsafe {
        std::ptr::copy_nonoverlapping(bytes.as_ptr(), buf, n);
    }
    n
}

#[no_mangle]
pub extern "C" fn ae_get_stream_badge(buf: *mut u8, max_len: usize) -> usize {
    let eng = get_or_init_engine();
    if let Ok(m) = eng.shared.meta.lock() {
        copy_str_to_buf(&m.badge, buf, max_len)
    } else {
        0
    }
}

#[no_mangle]
pub extern "C" fn ae_get_title(buf: *mut u8, max_len: usize) -> usize {
    let eng = get_or_init_engine();
    if let Ok(m) = eng.shared.meta.lock() {
        copy_str_to_buf(&m.title, buf, max_len)
    } else {
        0
    }
}

#[no_mangle]
pub extern "C" fn ae_get_artist(buf: *mut u8, max_len: usize) -> usize {
    let eng = get_or_init_engine();
    if let Ok(m) = eng.shared.meta.lock() {
        copy_str_to_buf(&m.artist, buf, max_len)
    } else {
        0
    }
}

#[no_mangle]
pub extern "C" fn ae_scan_waveform(path: *const c_char, out_peaks: *mut f32, count: usize) -> i32 {
    if path.is_null() || out_peaks.is_null() || count == 0 {
        return 0;
    }
    let Ok(cstr) = unsafe { CStr::from_ptr(path) }.to_str() else {
        return 0;
    };
    if let Some(peaks) = waveform::scan_waveform_peaks(&PathBuf::from(cstr), count) {
        let out = unsafe { std::slice::from_raw_parts_mut(out_peaks, count) };
        out.copy_from_slice(&peaks[..count]);
        1
    } else {
        0
    }
}
