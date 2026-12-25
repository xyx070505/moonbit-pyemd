///|
fn main {
  // Rotating machinery bearing fault demodulation via deterministic EEMD + Hilbert envelope
  let fs = 256.0
  let n = 512
  let ts = @pyemd.generate_signal("bearing_fault", sample_rate_hz=fs, samples=n).unwrap()
  let cfg : @pyemd.EemdConfig = {
    emd: { ..@pyemd.EmdConfig::default(), max_imf: 5, },
    trials: 16,
    noise_width: 0.06,
    seed: 0xBEA71961UL,
  }
  let res = @pyemd.eemd(ts.values, time=Some(ts.time), config=cfg).unwrap()
  let cert = @pyemd.audit(res, thresholds={
    ..@pyemd.AuditThresholds::default(),
    require_monotonic_residue: false,
    max_orthogonality_index: 0.5,
  }).unwrap()
  let hht = @pyemd.hilbert_huang_transform(res).unwrap()

  // Demodulate IMF 0 (structural resonance carrier ~95 Hz): compute FFT of its Hilbert amplitude envelope
  let mut peak_fault_hz = 0.0
  let mut carrier_hz = 0.0
  if !hht.modes.is_empty() {
    carrier_hz = hht.modes[0].mean_freq_hz
    let env = hht.modes[0].amplitude
    // Remove DC from envelope before FFT peak detection
    let mut env_mean = 0.0
    for v in env {
      env_mean = env_mean + v
    }
    env_mean = env_mean / n.to_double()
    let env_ac = Array::makei(n, fn(i) { env[i] - env_mean })
    let zeros = Array::make(n, 0.0)
    let (fr, fi) = @pyemd.fft_complex(env_ac, zeros).unwrap()
    let mut best_mag = -1.0
    let mut best_k = 1
    // Search bearing fault repetition band 5 Hz .. 40 Hz
    let k_lo = (5.0 * n.to_double() / fs).to_int()
    let k_hi = (40.0 * n.to_double() / fs).to_int()
    for k in k_lo..<=k_hi {
      let mag = fr[k] * fr[k] + fi[k] * fi[k]
      if mag > best_mag {
        best_mag = mag
        best_k = k
      }
    }
    peak_fault_hz = best_k.to_double() * fs / n.to_double()
  }

  let out : Json = {
    "demo": ToJson::to_json("bearing_fault_eemd_demodulation"),
    "samples": ToJson::to_json(n),
    "imf_count": ToJson::to_json(res.imfs.length()),
    "resonance_carrier_hz": ToJson::to_json(carrier_hz),
    "detected_fault_repetition_hz": ToJson::to_json(peak_fault_hz),
    "expected_fault_repetition_hz": ToJson::to_json(12.0),
    "certified": ToJson::to_json(cert.certified),
    "max_abs_reconstruction_error": ToJson::to_json(
      cert.max_abs_reconstruction_error,
    ),
    "digest_sha256_hex": ToJson::to_json(cert.digest_sha256_hex),
  }
  println(out.stringify())
}
