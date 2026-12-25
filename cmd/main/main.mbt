///|
fn main {
  let ts = @pyemd.generate_signal(
    "chirp_combo",
    sample_rate_hz=256.0,
    samples=512,
  ).unwrap()
  let res = @pyemd.emd(ts.values, time=Some(ts.time)).unwrap()
  let cert = @pyemd.audit(res).unwrap()
  let hht = @pyemd.hilbert_huang_transform(res, n_freq_bins=64, n_time_bins=32).unwrap()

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
  println(out.stringify())
}
