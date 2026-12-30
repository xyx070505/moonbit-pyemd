///|
fn run() -> Result[String, @pyemd.PyEmdError] {
  let ts = match
    @pyemd.generate_signal("chirp_combo", sample_rate_hz=256.0, samples=512) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  let res = match @pyemd.emd(ts.values, time=Some(ts.time)) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  let cert = match @pyemd.audit(res) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  let hht = match
    @pyemd.hilbert_huang_transform(res, n_freq_bins=64, n_time_bins=32) {
    Err(e) => return Err(e)
    Ok(v) => v
  }

  let mode_freqs : Array[Json] = []
  for mode in hht.modes {
    mode_freqs.push({
      "imf_index": ToJson::to_json(mode.imf_index),
      "mean_freq_hz": ToJson::to_json(mode.mean_freq_hz),
      "energy": ToJson::to_json(mode.energy),
    })
  }

  let out : Json = {
    "demo": ToJson::to_json("chirp_combo_emd_hht"),
    "sample_rate_hz": ToJson::to_json(ts.sample_rate_hz),
    "samples": ToJson::to_json(ts.values.length()),
    "imf_count": ToJson::to_json(res.imfs.length()),
    "certified": ToJson::to_json(cert.certified),
    "max_abs_reconstruction_error": ToJson::to_json(
      cert.max_abs_reconstruction_error,
    ),
    "index_of_orthogonality": ToJson::to_json(cert.index_of_orthogonality),
    "residue_is_monotonic": ToJson::to_json(cert.residue_is_monotonic),
    "digest_sha256_hex": ToJson::to_json(cert.digest_sha256_hex),
    "modes": Json::array(mode_freqs),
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
