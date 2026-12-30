///|
fn run() -> Result[String, @pyemd.PyEmdError] {
  // Rotating machinery bearing fault demodulation via deterministic EEMD + Hilbert envelope
  let fs = 256.0
  let n = 512
  let ts = match
    @pyemd.generate_signal("bearing_fault", sample_rate_hz=fs, samples=n) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  let cfg : @pyemd.EemdConfig = {
    emd: { ..@pyemd.EmdConfig::default(), max_imf: 5, },
    trials: 16,
    noise_width: 0.06,
    seed: 0xBEA71961UL,
  }
  let res = match @pyemd.eemd(ts.values, time=Some(ts.time), config=cfg) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  let cert = match
    @pyemd.audit(res, thresholds={
      ..@pyemd.AuditThresholds::default(),
      require_monotonic_residue: false,
      max_orthogonality_index: 0.5,
    }) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  let hht = match @pyemd.hilbert_huang_transform(res) {
    Err(e) => return Err(e)
    Ok(v) => v
  }

  // Demodulate IMF 0 (structural resonance carrier ~95 Hz) via reusable @pyemd.envelope_spectrum
  let mut peak_fault_hz = 0.0
  let mut carrier_hz = 0.0
  if !hht.modes.is_empty() {
    carrier_hz = hht.modes[0].mean_freq_hz
    let (freqs, mags) = match
      @pyemd.envelope_spectrum(res.imfs[0], sample_rate_hz=fs) {
      Err(e) => return Err(e)
      Ok(pair) => pair
    }
    let mut best_mag = -1.0
    let mut best_hz = 0.0
    // Search bearing fault repetition band 5 Hz .. 40 Hz
    for k in 1..<freqs.length() {
      let fk = freqs[k]
      if fk >= 5.0 && fk <= 40.0 && mags[k] > best_mag {
        best_mag = mags[k]
        best_hz = fk
      }
    }
    peak_fault_hz = best_hz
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
  Ok(out.stringify())
}

///|
fn main {
  match run() {
    Ok(s) => println(s)
    Err(e) => {
      let err_out : Json = {
        "ok": ToJson::to_json(false),
        "error": ToJson::to_json(e),
      }
      println(err_out.stringify())
    }
  }
}
