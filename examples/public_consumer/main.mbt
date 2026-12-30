///|
fn run() -> Result[String, @pyemd.PyEmdError] {
  // Exercise public API end-to-end as an external Mooncakes package consumer
  let ts = match
    @pyemd.generate_signal("two_tone", sample_rate_hz=256.0, samples=256) {
    Err(e) => return Err(e)
    Ok(v) => v
  }

  // 1. Unit-invariance CSV roundtrip (ms -> UTF-16 LE BOM Bytes -> normalized s)
  let csv_ms = match @pyemd.format_timeseries_csv(ts, output_unit="ms") {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  let utf16_bytes : Array[Byte] = [b'\xFF', b'\xFE']
  for ch in csv_ms {
    let code = ch.to_int()
    utf16_bytes.push((code & 0xFF).to_byte())
    utf16_bytes.push(((code >> 8) & 0xFF).to_byte())
  }
  let ts_parsed = match
    @pyemd.parse_timeseries_bytes(Bytes::from_array(utf16_bytes)) {
    Err(e) => return Err(e)
    Ok(v) => v
  }

  // 2. EMD + Audit + HHT
  let emd_res = match
    @pyemd.emd(ts_parsed.values, time=Some(ts_parsed.time)) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  let emd_cert = match @pyemd.audit(emd_res) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  let hht = match
    @pyemd.hilbert_huang_transform(emd_res, n_freq_bins=32, n_time_bins=32) {
    Err(e) => return Err(e)
    Ok(v) => v
  }

  // 3. Deterministic EEMD + CEEMDAN
  let eemd_res = match
    @pyemd.eemd(ts.values, time=Some(ts.time), config={
      emd: { ..@pyemd.EmdConfig::default(), max_imf: 3 },
      trials: 8,
      noise_width: 0.05,
      seed: 0x123456789ABCDEF0UL,
    }) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  let eemd_cert = match
    @pyemd.audit(eemd_res, thresholds={
      ..@pyemd.AuditThresholds::default(),
      require_monotonic_residue: false,
      max_orthogonality_index: 0.5,
    }) {
    Err(e) => return Err(e)
    Ok(v) => v
  }

  let ceemdan_res = match
    @pyemd.ceemdan(ts.values, time=Some(ts.time), config={
      emd: { ..@pyemd.EmdConfig::default(), max_imf: 3 },
      trials: 8,
      epsilon: 0.01,
      seed: 0x123456789ABCDEF0UL,
    }) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  let ceemdan_cert = match
    @pyemd.audit(ceemdan_res, thresholds={
      ..@pyemd.AuditThresholds::default(),
      require_monotonic_residue: false,
      max_orthogonality_index: 0.5,
    }) {
    Err(e) => return Err(e)
    Ok(v) => v
  }

  // 4. Selective IMF reconstruction, Hilbert envelope spectrum, snapshot JSON & diff gate
  let all_imf_idx = Array::makei(emd_res.imfs.length(), fn(i) { i })
  let rebuilt = match
    @pyemd.reconstruct_selected(emd_res, all_imf_idx, include_residue=true) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  let mut rec_sel_err = 0.0
  for i in 0..<ts.values.length() {
    let d = (rebuilt[i] - ts.values[i]).abs()
    if d > rec_sel_err {
      rec_sel_err = d
    }
  }
  let (env_freqs, env_mags) = match
    @pyemd.envelope_spectrum(emd_res.imfs[0], sample_rate_hz=ts.sample_rate_hz) {
    Err(e) => return Err(e)
    Ok(pair) => pair
  }
  let snap_json = ToJson::to_json(emd_res).stringify()
  let snap_parsed = match @pyemd.parse_decompose_snapshot_json(snap_json) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  let diff = match
    @pyemd.diff_results(emd_res, snap_parsed, tolerance=1.0e-12) {
    Err(e) => return Err(e)
    Ok(v) => v
  }

  // 5. Pure MoonBit SVG & offline HTML renderers
  let svg = match @pyemd.render_decomposition_svg(emd_res, emd_cert) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  let hht_svg = match @pyemd.render_hilbert_svg(hht) {
    Err(e) => return Err(e)
    Ok(v) => v
  }
  let html = match @pyemd.render_html_report(emd_res, emd_cert, hht) {
    Err(e) => return Err(e)
    Ok(v) => v
  }

  let out : Json = {
    "ok": ToJson::to_json(true),
    "emd_certified": ToJson::to_json(emd_cert.certified),
    "emd_imfs": ToJson::to_json(emd_res.imfs.length()),
    "emd_max_rec_err": ToJson::to_json(emd_cert.max_abs_reconstruction_error),
    "emd_io": ToJson::to_json(emd_cert.index_of_orthogonality),
    "emd_sha256": ToJson::to_json(emd_cert.digest_sha256_hex),
    "eemd_certified": ToJson::to_json(eemd_cert.certified),
    "eemd_sha256": ToJson::to_json(eemd_cert.digest_sha256_hex),
    "ceemdan_certified": ToJson::to_json(ceemdan_cert.certified),
    "ceemdan_sha256": ToJson::to_json(ceemdan_cert.digest_sha256_hex),
    "imf0_mean_freq_hz": ToJson::to_json(hht.modes[0].mean_freq_hz),
    "diff_passed": ToJson::to_json(diff.passed),
    "reconstruct_selected_err": ToJson::to_json(rec_sel_err),
    "envelope_bins": ToJson::to_json(env_freqs.length()),
    "envelope_mag_len": ToJson::to_json(env_mags.length()),
    "svg_bytes": ToJson::to_json(svg.length()),
    "hht_svg_bytes": ToJson::to_json(hht_svg.length()),
    "html_bytes": ToJson::to_json(html.length()),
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
