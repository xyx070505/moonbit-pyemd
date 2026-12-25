///|
/// List all 8 built-in deterministic synthetic engineering & scientific benchmark signals.
pub fn available_signals() -> Array[String] {
  [
    "two_tone", "chirp_combo", "ecg_wander", "bearing_fault", "mode_mixing", "pure_cosine",
    "monotonic_trend", "seismic_packet",
  ]
}

///|
/// Generate one of the 8 built-in deterministic benchmark signals:
/// - `"two_tone"`: 5 Hz + 25 Hz amplitude-modulated superposition + linear trend (Huang 1998 benchmark)
/// - `"chirp_combo"`: Linear chirp (4 -> 20 Hz) + 1.5 Hz carrier + quadratic trend
/// - `"ecg_wander"`: Synthetic P-QRS-T cardiac waveform + 0.35 Hz respiratory baseline wander + 50 Hz hum
/// - `"bearing_fault"`: Rotating bearing inner-race 12 Hz fault impulses modulating 95 Hz structural resonance
/// - `"mode_mixing"`: 4 Hz carrier with intermittent 35 Hz Gaussian burst (Wu & Huang 2009 EEMD/CEEMDAN test)
/// - `"pure_cosine"`: Pure 8 Hz cosine wave (exact single-IMF & instantaneous frequency verification)
/// - `"monotonic_trend"`: Strictly monotonic cubic polynomial (0-IMF residue-only test)
/// - `"seismic_packet"`: Dispersive Ricker-like seismic wave packet + low-frequency drift
pub fn generate_signal(
  name : String,
  sample_rate_hz~ : Double = 256.0,
  samples~ : Int32 = 512,
) -> Result[TimeSeries, PyEmdError] {
  if !is_finite_double(sample_rate_hz) || sample_rate_hz <= 0.0 {
    return Err(InvalidConfig("sample_rate_hz must be finite and > 0"))
  }
  if samples < PYEMD_MIN_SAMPLES {
    return Err(InsufficientSamples(samples, PYEMD_MIN_SAMPLES))
  }
  let n = samples
  let time = Array::makei(n, fn(i) { i.to_double() / sample_rate_hz })
  let duration = (n - 1).to_double() / sample_rate_hz
  let values = Array::make(n, 0.0)
  let two_pi = 2.0 * @math.PI

  match name {
    "two_tone" =>
      for i in 0..<n {
        let t = time[i]
        let high = 1.0 * @math.cos(two_pi * 25.0 * t)
        let low = 1.6 * @math.cos(two_pi * 5.0 * t + 0.4)
        let trend = 0.45 * (t / duration) - 0.2
        values[i] = high + low + trend
      }
    "chirp_combo" =>
      for i in 0..<n {
        let t = time[i]
        let f0 = 4.0
        let f1 = 20.0
        let chirp_phase = two_pi * (f0 * t + 0.5 * (f1 - f0) * t * t / duration)
        let chirp = 1.1 * @math.cos(chirp_phase)
        let slow = 1.4 * @math.sin(two_pi * 1.5 * t)
        let u = t / duration
        let trend = 0.6 * u * u - 0.3 * u + 0.1
        values[i] = chirp + slow + trend
      }
    "ecg_wander" =>
      // Synthetic 72 BPM (1.2 Hz) P-QRS-T cardiac complex + 0.35 Hz respiratory baseline wander + 50 Hz hum
      for i in 0..<n {
        let t = time[i]
        let period = 1.0 / 1.2
        let cyc = t - (t / period).floor() * period
        let p_wave = 0.14 *
          @math.exp(-((cyc - 0.18) / 0.032) * ((cyc - 0.18) / 0.032))
        let q_wave = -0.16 *
          @math.exp(-((cyc - 0.28) / 0.011) * ((cyc - 0.28) / 0.011))
        let r_wave = 1.35 *
          @math.exp(-((cyc - 0.305) / 0.012) * ((cyc - 0.305) / 0.012))
        let s_wave = -0.26 *
          @math.exp(-((cyc - 0.335) / 0.013) * ((cyc - 0.335) / 0.013))
        let t_wave = 0.32 *
          @math.exp(-((cyc - 0.50) / 0.055) * ((cyc - 0.50) / 0.055))
        let clean_ecg = p_wave + q_wave + r_wave + s_wave + t_wave
        let wander = 0.42 * @math.sin(two_pi * 0.35 * t + 0.25) +
          0.18 * (t / duration)
        let hum = 0.08 * @math.sin(two_pi * 50.0 * t)
        values[i] = clean_ecg + wander + hum
      }
    "bearing_fault" => {
      // Rotating machinery bearing fault: 12 Hz periodic impacts exciting 95 Hz structural resonance + 3 Hz shaft + noise
      let rng = SplitMix64::new(0xB3A4196FA0170001UL)
      let f_fault = 12.0
      let period = 1.0 / f_fault
      for i in 0..<n {
        let t = time[i]
        let local_t = t - (t / period).floor() * period
        let impact = 1.6 *
          @math.exp(-42.0 * local_t) *
          @math.sin(two_pi * 95.0 * local_t)
        let shaft = 0.85 * @math.sin(two_pi * 3.0 * t + 0.2) +
          0.35 * @math.cos(two_pi * 6.0 * t)
        let noise = 0.05 * rng.next_gaussian()
        values[i] = impact + shaft + noise
      }
    }
    "mode_mixing" =>
      // 4 Hz continuous carrier + intermittent 35 Hz bursts at 0.35*T and 0.72*T
      for i in 0..<n {
        let t = time[i]
        let carrier = 1.2 * @math.sin(two_pi * 4.0 * t)
        let d1 = (t - 0.35 * duration) / (0.045 * duration)
        let d2 = (t - 0.72 * duration) / (0.045 * duration)
        let burst_env = @math.exp(-d1 * d1) + 0.9 * @math.exp(-d2 * d2)
        let burst = 0.75 * burst_env * @math.sin(two_pi * 35.0 * t)
        values[i] = carrier + burst
      }
    "pure_cosine" =>
      for i in 0..<n {
        let t = time[i]
        values[i] = 1.5 * @math.cos(two_pi * 8.0 * t)
      }
    "monotonic_trend" =>
      for i in 0..<n {
        let u = time[i] / duration
        values[i] = 1.5 * u * u * u + 0.8 * u + 0.5
      }
    "seismic_packet" =>
      for i in 0..<n {
        let t = time[i]
        let tau = t - 0.45 * duration
        let fp = 14.0
        let arg = @math.PI * fp * tau
        let arg2 = arg * arg
        let ricker = (1.0 - 2.0 * arg2) * @math.exp(-arg2)
        let drift = 0.55 * @math.cos(two_pi * 1.2 * t) + 0.3 * (t / duration)
        values[i] = 1.5 * ricker + drift
      }
    _ => return Err(UnknownSignalName(name))
  }

  Ok({ time, values, time_unit: "s", sample_rate_hz, label: name, })
}
