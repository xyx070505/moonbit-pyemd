///|
fn run() -> Result[String, @pyemd.PyEmdError] {
  // Biomedical ECG baseline wander & 50 Hz powerline separation via CEEMDAN
  let fs = 256.0
  let n = 512
  let ts = match
    @pyemd.generate_signal("ecg_wander", sample_rate_hz=fs, samples=n) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  let cfg : @pyemd.CeemdanConfig = {
    emd: { ..@pyemd.EmdConfig::default(), max_imf: 6, },
    trials: 16,
    epsilon: 0.015,
    seed: 0xEC600001UL,
  }
  let res = match @pyemd.ceemdan(ts.values, time=Some(ts.time), config=cfg) {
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

  // Reconstruct denoised cardiac signal via selective IMF reconstruction (0.7 Hz .. 40 Hz)
  let kept_indices : Array[Int32] = []
  for k in 0..<hht.modes.length() {
    let mf = hht.modes[k].mean_freq_hz
    if mf >= 0.7 && mf <= 40.0 {
      kept_indices.push(k)
    }
  }
  let denoised = match
    @pyemd.reconstruct_selected(res, kept_indices, include_residue=false) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  // Baseline wander estimate = original - denoised
  let mut wander_energy = 0.0
  let mut denoised_energy = 0.0
  for i in 0..<n {
    let w = ts.values[i] - denoised[i]
    wander_energy = wander_energy + w * w
    denoised_energy = denoised_energy + denoised[i] * denoised[i]
  }

  let out : Json = {
    "demo": ToJson::to_json("ecg_baseline_wander_ceemdan"),
    "samples": ToJson::to_json(n),
    "imf_count": ToJson::to_json(res.imfs.length()),
    "kept_ecg_imfs": ToJson::to_json(kept_indices),
    "denoised_energy": ToJson::to_json(denoised_energy),
    "removed_wander_and_hum_energy": ToJson::to_json(wander_energy),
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
