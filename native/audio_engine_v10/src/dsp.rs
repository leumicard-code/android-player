// ============================================================================
// dsp.rs — Pure 32-Bit Float (F32) Audiophile DSP Pipeline & 64-Band RTA FFT
//   • 10-Band Peaking Biquad Graphic EQ (29 Hz .. 15,011 Hz)
//   • Smart Anti-Clipping Auto-Headroom
//   • Pure F32 Mid/Side Stereo Stage Widener
//   • Soft-Knee Studio Punch Compressor
//   • Schroeder/Freeverb Acoustic Room Ambience
//   • Transparent Dynamic Peak Limiter (bypassed when clean)
//   • 1024-Point Hann-Windowed FFT -> 64 Logarithmic RTA Bands (-75 dB floor)
// ============================================================================

use std::f32::consts::PI;
use std::sync::Arc;

use rustfft::num_complex::Complex;
use rustfft::{Fft, FftPlanner};

pub const EQ_FREQUENCIES: [f32; 10] = [
    29.0, 59.0, 119.0, 237.0, 474.0, 947.0, 1889.0, 3770.0, 7523.0, 15011.0,
];
pub const SPECTRUM_BANDS: usize = 64;
const FFT_SIZE: usize = 1024;

#[derive(Clone, Copy)]
struct Biquad {
    b0: f32,
    b1: f32,
    b2: f32,
    a1: f32,
    a2: f32,
    z1_l: f32,
    z2_l: f32,
    z1_r: f32,
    z2_r: f32,
    bypass: bool,
}

impl Biquad {
    fn identity() -> Self {
        Self {
            b0: 1.0,
            b1: 0.0,
            b2: 0.0,
            a1: 0.0,
            a2: 0.0,
            z1_l: 0.0,
            z2_l: 0.0,
            z1_r: 0.0,
            z2_r: 0.0,
            bypass: true,
        }
    }

    fn set_peaking(&mut self, sample_rate: f32, freq: f32, q: f32, gain_db: f32) {
        if gain_db.abs() < 0.02 || freq >= sample_rate * 0.46 {
            self.bypass = true;
            self.b0 = 1.0;
            self.b1 = 0.0;
            self.b2 = 0.0;
            self.a1 = 0.0;
            self.a2 = 0.0;
            return;
        }
        self.bypass = false;
        let a = 10.0_f32.powf(gain_db / 40.0);
        let w0 = 2.0 * PI * freq / sample_rate;
        let cos_w0 = w0.cos();
        let sin_w0 = w0.sin();
        let alpha = sin_w0 / (2.0 * q);

        let b0 = 1.0 + alpha * a;
        let b1 = -2.0 * cos_w0;
        let b2 = 1.0 - alpha * a;
        let a0 = 1.0 + alpha / a;
        let a1 = -2.0 * cos_w0;
        let a2 = 1.0 - alpha / a;

        let inv_a0 = 1.0 / a0;
        self.b0 = b0 * inv_a0;
        self.b1 = b1 * inv_a0;
        self.b2 = b2 * inv_a0;
        self.a1 = a1 * inv_a0;
        self.a2 = a2 * inv_a0;
    }

    #[inline(always)]
    fn process(&mut self, l: f32, r: f32) -> (f32, f32) {
        if self.bypass {
            return (l, r);
        }
        let out_l = self.b0 * l + self.z1_l;
        self.z1_l = self.b1 * l - self.a1 * out_l + self.z2_l;
        self.z2_l = self.b2 * l - self.a2 * out_l;

        let out_r = self.b0 * r + self.z1_r;
        self.z1_r = self.b1 * r - self.a1 * out_r + self.z2_r;
        self.z2_r = self.b2 * r - self.a2 * out_r;
        (out_l, out_r)
    }

    fn reset(&mut self) {
        self.z1_l = 0.0;
        self.z2_l = 0.0;
        self.z1_r = 0.0;
        self.z2_r = 0.0;
    }
}

struct CombFilter {
    buf: Vec<f32>,
    idx: usize,
    filter_store: f32,
}

impl CombFilter {
    fn new(size: usize) -> Self {
        Self {
            buf: vec![0.0; size.max(16)],
            idx: 0,
            filter_store: 0.0,
        }
    }

    #[inline(always)]
    fn process(&mut self, input: f32, feedback: f32, damp: f32) -> f32 {
        let out = self.buf[self.idx];
        self.filter_store = out * (1.0 - damp) + self.filter_store * damp;
        self.buf[self.idx] = input + self.filter_store * feedback;
        self.idx += 1;
        if self.idx >= self.buf.len() {
            self.idx = 0;
        }
        out
    }

    fn clear(&mut self) {
        self.buf.fill(0.0);
        self.filter_store = 0.0;
        self.idx = 0;
    }
}

struct AllpassFilter {
    buf: Vec<f32>,
    idx: usize,
}

impl AllpassFilter {
    fn new(size: usize) -> Self {
        Self {
            buf: vec![0.0; size.max(16)],
            idx: 0,
        }
    }

    #[inline(always)]
    fn process(&mut self, input: f32) -> f32 {
        let buf_out = self.buf[self.idx];
        let out = -input + buf_out;
        self.buf[self.idx] = input + buf_out * 0.5;
        self.idx += 1;
        if self.idx >= self.buf.len() {
            self.idx = 0;
        }
        out
    }

    fn clear(&mut self) {
        self.buf.fill(0.0);
        self.idx = 0;
    }
}

struct RoomReverb {
    combs_l: [CombFilter; 4],
    combs_r: [CombFilter; 4],
    allpass_l: [AllpassFilter; 2],
    allpass_r: [AllpassFilter; 2],
}

impl RoomReverb {
    fn new(sample_rate: f32) -> Self {
        let scale = (sample_rate / 44100.0).clamp(0.5, 4.0);
        let s = |n: usize| ((n as f32 * scale) as usize).max(32);
        Self {
            combs_l: [
                CombFilter::new(s(1116)),
                CombFilter::new(s(1188)),
                CombFilter::new(s(1277)),
                CombFilter::new(s(1356)),
            ],
            combs_r: [
                CombFilter::new(s(1139)),
                CombFilter::new(s(1211)),
                CombFilter::new(s(1300)),
                CombFilter::new(s(1379)),
            ],
            allpass_l: [AllpassFilter::new(s(556)), AllpassFilter::new(s(441))],
            allpass_r: [AllpassFilter::new(s(579)), AllpassFilter::new(s(464))],
        }
    }

    #[inline(always)]
    fn process(&mut self, l: f32, r: f32, amount: f32) -> (f32, f32) {
        let wet_gain = amount * 0.28;
        let feedback = 0.58 + amount * 0.24;
        let damp = 0.48;
        let mono_in = (l + r) * 0.015;

        let mut out_l = 0.0_f32;
        let mut out_r = 0.0_f32;
        for c in &mut self.combs_l {
            out_l += c.process(mono_in, feedback, damp);
        }
        for c in &mut self.combs_r {
            out_r += c.process(mono_in, feedback, damp);
        }
        for ap in &mut self.allpass_l {
            out_l = ap.process(out_l);
        }
        for ap in &mut self.allpass_r {
            out_r = ap.process(out_r);
        }
        (l + out_l * wet_gain, r + out_r * wet_gain)
    }

    fn clear(&mut self) {
        for c in &mut self.combs_l {
            c.clear();
        }
        for c in &mut self.combs_r {
            c.clear();
        }
        for ap in &mut self.allpass_l {
            ap.clear();
        }
        for ap in &mut self.allpass_r {
            ap.clear();
        }
    }
}

pub struct DspProcessor {
    sample_rate: f32,
    eq_gains: [f32; 10],
    filters: [Biquad; 10],
    auto_headroom: bool,
    stereo_width: f32,
    punch_enabled: bool,
    room_reverb_amount: f32,
    volume: f32,
    muted: bool,

    pre_gain: f32,
    limiter_active: bool,
    comp_env: f32,
    reverb: RoomReverb,

    // Pre-volume 1024-bin FFT Analyzer -> 64 log bands
    fft: Arc<dyn Fft<f32>>,
    hann_window: Vec<f32>,
    fft_ring: Vec<f32>,
    fft_pos: usize,
    fft_scratch: Vec<Complex<f32>>,
    fft_buf: Vec<Complex<f32>>,
    pub spectrum_bars: [f32; SPECTRUM_BANDS],
    band_edges: [(usize, usize); SPECTRUM_BANDS],
}

impl DspProcessor {
    pub fn new(sample_rate: f32) -> Self {
        let sr = sample_rate.max(8000.0);
        let mut planner = FftPlanner::<f32>::new();
        let fft = planner.plan_fft_forward(FFT_SIZE);

        let hann_window: Vec<f32> = (0..FFT_SIZE)
            .map(|i| 0.5 * (1.0 - (2.0 * PI * i as f32 / (FFT_SIZE - 1) as f32).cos()))
            .collect();

        let band_edges = compute_log_band_edges(FFT_SIZE / 2);

        let mut dsp = Self {
            sample_rate: sr,
            eq_gains: [0.0; 10],
            filters: [Biquad::identity(); 10],
            auto_headroom: true,
            stereo_width: 0.0,
            punch_enabled: false,
            room_reverb_amount: 0.0,
            volume: 0.85,
            muted: false,
            pre_gain: 1.0,
            limiter_active: false,
            comp_env: 0.0,
            reverb: RoomReverb::new(sr),
            fft,
            hann_window,
            fft_ring: vec![0.0; FFT_SIZE],
            fft_pos: 0,
            fft_scratch: vec![Complex::new(0.0, 0.0); FFT_SIZE],
            fft_buf: vec![Complex::new(0.0, 0.0); FFT_SIZE],
            spectrum_bars: [0.0; SPECTRUM_BANDS],
            band_edges,
        };
        dsp.recalculate_all();
        dsp
    }

    pub fn set_sample_rate(&mut self, sr: f32) {
        let clamped = sr.clamp(8000.0, 192000.0);
        if (self.sample_rate - clamped).abs() > 1.0 {
            self.sample_rate = clamped;
            self.reverb = RoomReverb::new(clamped);
            self.recalculate_all();
        }
    }

    pub fn reset_state(&mut self) {
        for f in &mut self.filters {
            f.reset();
        }
        self.comp_env = 0.0;
        self.reverb.clear();
        self.fft_ring.fill(0.0);
        self.fft_pos = 0;
        self.spectrum_bars.fill(0.0);
    }

    pub fn set_eq_band(&mut self, band: usize, gain_db: f32) {
        if band < 10 {
            self.eq_gains[band] = gain_db.clamp(-12.0, 12.0);
            self.filters[band].set_peaking(
                self.sample_rate,
                EQ_FREQUENCIES[band],
                1.41,
                self.eq_gains[band],
            );
            self.update_headroom();
        }
    }

    pub fn set_auto_headroom(&mut self, enabled: bool) {
        self.auto_headroom = enabled;
        self.update_headroom();
    }

    pub fn set_stereo_widening(&mut self, amount: f32) {
        self.stereo_width = amount.clamp(0.0, 1.0);
        self.update_headroom();
    }

    pub fn set_punch_enabled(&mut self, enabled: bool) {
        self.punch_enabled = enabled;
        self.update_headroom();
    }

    pub fn set_room_reverb(&mut self, amount: f32) {
        self.room_reverb_amount = amount.clamp(0.0, 1.0);
    }

    pub fn set_volume(&mut self, vol: f32) {
        self.volume = vol.clamp(0.0, 1.5);
        self.update_limiter_state();
    }

    pub fn set_muted(&mut self, muted: bool) {
        self.muted = muted;
    }

    pub fn is_limiter_active(&self) -> bool {
        self.limiter_active
    }

    fn recalculate_all(&mut self) {
        for i in 0..10 {
            self.filters[i].set_peaking(
                self.sample_rate,
                EQ_FREQUENCIES[i],
                1.41,
                self.eq_gains[i],
            );
        }
        self.update_headroom();
    }

    fn update_limiter_state(&mut self) {
        let max_eq = self.eq_gains.iter().copied().fold(0.0_f32, f32::max);
        let unprotected = !self.auto_headroom
            && (max_eq > 0.05 || self.punch_enabled || self.stereo_width > 0.01);
        self.limiter_active = self.volume > 1.001 || unprotected;
    }

    fn update_headroom(&mut self) {
        let eq_gain = if !self.auto_headroom {
            1.0
        } else {
            let max_boost = self.eq_gains.iter().copied().fold(0.0_f32, f32::max);
            if max_boost > 0.0 {
                10.0_f32.powf(-max_boost / 20.0)
            } else {
                1.0
            }
        };
        let stereo_comp = if self.auto_headroom && self.stereo_width > 0.005 {
            1.0 / (1.0 + 0.25 * self.stereo_width)
        } else {
            1.0
        };
        let punch_makeup = if self.punch_enabled { 1.15 } else { 1.0 };
        self.pre_gain = eq_gain * stereo_comp * punch_makeup;
        self.update_limiter_state();
    }

    /// Processes interleaved stereo `f32` samples in-place through the full 32-Bit Float chain.
    pub fn process_interleaved(&mut self, samples: &mut [f32]) {
        let vol = if self.muted { 0.0 } else { self.volume };
        let pre = self.pre_gain;
        let width_b = -0.35 * self.stereo_width;
        let use_stereo = self.stereo_width > 0.005;
        let use_punch = self.punch_enabled;
        let rev_amt = self.room_reverb_amount;
        let use_reverb = rev_amt > 0.005;
        let use_limiter = self.limiter_active;

        let attack_coeff = (-1.0 / (0.008 * self.sample_rate)).exp();
        let release_coeff = (-1.0 / (0.090 * self.sample_rate)).exp();

        let mut compute_fft_now = false;

        for frame in samples.chunks_exact_mut(2) {
            // 1. Smart Pre-Gain
            let mut l = frame[0] * pre;
            let mut r = frame[1] * pre;

            // 2. 10-Band Peaking Graphic EQ
            for f in &mut self.filters {
                let (nl, nr) = f.process(l, r);
                l = nl;
                r = nr;
            }

            // 3. Optional Soft-Knee Studio Punch Compressor
            if use_punch {
                let peak = l.abs().max(r.abs());
                let coeff = if peak > self.comp_env {
                    attack_coeff
                } else {
                    release_coeff
                };
                self.comp_env = coeff * self.comp_env + (1.0 - coeff) * peak;
                if self.comp_env > 0.42 {
                    let over = self.comp_env - 0.42;
                    let gain_red = (0.42 + over * 0.65) / self.comp_env;
                    l *= gain_red;
                    r *= gain_red;
                }
            }

            // 4. Optional Mid/Side Stereo Stage Widener
            if use_stereo {
                let nl = l + width_b * r;
                let nr = width_b * l + r;
                l = nl;
                r = nr;
            }

            // 5. Optional Acoustic Room Ambience
            if use_reverb {
                let (nl, nr) = self.reverb.process(l, r, rev_amt);
                l = nl;
                r = nr;
            }

            // 6. Pre-volume FFT Tap (keeps visualizer independent of master volume)
            self.fft_ring[self.fft_pos] = (l + r) * 0.5;
            self.fft_pos += 1;
            if self.fft_pos >= FFT_SIZE {
                self.fft_pos = 0;
                compute_fft_now = true;
            }

            // 7. Master Volume
            l *= vol;
            r *= vol;

            // 8. Dynamic Transparent Peak Limiter (soft safety clip > 0.92 or hard protect at +/-0.99)
            if use_limiter {
                l = soft_limit(l);
                r = soft_limit(r);
            } else {
                l = l.clamp(-0.995, 0.995);
                r = r.clamp(-0.995, 0.995);
            }

            frame[0] = l;
            frame[1] = r;
        }

        if compute_fft_now {
            self.run_fft();
        }
    }

    fn run_fft(&mut self) {
        for i in 0..FFT_SIZE {
            let idx = (self.fft_pos + i) % FFT_SIZE;
            self.fft_buf[i] = Complex::new(self.fft_ring[idx] * self.hann_window[i], 0.0);
        }
        self.fft
            .process_with_scratch(&mut self.fft_buf, &mut self.fft_scratch);

        let inv_n = 2.0 / FFT_SIZE as f32;
        let floor_db = -75.0_f32;

        for (b, &(start, end)) in self.band_edges.iter().enumerate() {
            let mut max_mag = 0.0_f32;
            let mut sum_mag = 0.0_f32;
            let mut cnt = 0usize;
            for k in start..end {
                let mag = self.fft_buf[k].norm() * inv_n;
                if mag > max_mag {
                    max_mag = mag;
                }
                sum_mag += mag;
                cnt += 1;
            }
            let avg = if cnt > 0 { sum_mag / cnt as f32 } else { 0.0 };
            let combined = (max_mag * 0.65 + avg * 0.35).max(1e-6);
            let db = 20.0 * combined.log10();
            let norm = ((db - floor_db) / -floor_db).clamp(0.0, 1.0);
            let curved = norm.powf(1.08);
            let prev = self.spectrum_bars[b];
            self.spectrum_bars[b] = if curved > prev {
                prev * 0.25 + curved * 0.75
            } else {
                prev * 0.72 + curved * 0.28
            };
        }
    }
}

#[inline(always)]
fn soft_limit(x: f32) -> f32 {
    if x.abs() <= 0.88 {
        x
    } else {
        let sign = x.signum();
        let excess = (x.abs() - 0.88) / 0.12;
        sign * (0.88 + 0.115 * excess.tanh())
    }
}

fn compute_log_band_edges(nyquist_bins: usize) -> [(usize, usize); SPECTRUM_BANDS] {
    let mut edges = [(1usize, 2usize); SPECTRUM_BANDS];
    let min_bin = 1.0_f32;
    let max_bin = (nyquist_bins.saturating_sub(2)).max(4) as f32;
    let ratio = max_bin / min_bin;

    for i in 0..SPECTRUM_BANDS {
        let f0 = min_bin * ratio.powf(i as f32 / SPECTRUM_BANDS as f32);
        let f1 = min_bin * ratio.powf((i + 1) as f32 / SPECTRUM_BANDS as f32);
        let start = (f0.floor() as usize).clamp(1, nyquist_bins - 1);
        let end = (f1.ceil() as usize).max(start + 1).min(nyquist_bins);
        edges[i] = (start, end);
    }
    edges
}
