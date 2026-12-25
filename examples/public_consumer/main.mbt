///|
fn main {
  // Exercise public API end-to-end as an external Mooncakes package consumer
  let ts = @pyemd.generate_signal(
    "two_tone",
    sample_rate_hz=256.0,
    samples=256,
  ).unwrap()

  // 1. Unit-invariance CSV roundtrip (ms -> normalized s)
  let csv_ms = @pyemd.format_timeseries_csv(ts, output_unit="ms").unwrap()
  let ts_parsed = @pyemd.parse_timeseries(csv_ms).unwrap()

  // 2. EMD + Audit + HHT
  let emd_res = @pyemd.emd(ts_parsed.values, time=Some(ts_parsed.time)).unwrap()
  let emd_cert = @pyemd.audit(emd_res).unwrap()
  let hht = @pyemd.hilbert_huang_transform(
    emd_res,
    n_freq_bins=32,
    n_time_bins=32,
  ).unwrap()

  // 3. Deterministic EEMD + CEEMDAN
  let eemd_res = @pyemd.eemd(
    ts.values,
    time=Some(ts.time),
    config={
      emd: { ..@pyemd.EmdConfig::default(), max_imf: 3 },
      trials: 8,
      noise_width: 0.05,
      seed: 0x123456789ABCDEF0UL,
    },
  ).unwrap()
  let eemd_cert = @pyemd.audit(
    eemd_res,
    thresholds={
      ..@pyemd.AuditThresholds::default(),
      require_monotonic_residue: false,
      max_orthogonality_index: 0.5,
    },
  ).unwrap()

  let ceemdan_res = @pyemd.ceemdan(
    ts.values,
    time=Some(ts.time),
    config={
      emd: { ..@pyemd.EmdConfig::default(), max_imf: 3 },
      trials: 8,
      epsilon: 0.01,
      seed: 0x123456789ABCDEF0UL,
    },
  ).unwrap()
  let ceemdan_cert = @pyemd.audit(
    ceemdan_res,
    thresholds={
      ..@pyemd.AuditThresholds::default(),
      require_monotonic_residue: false,
      max_orthogonality_index: 0.5,
    },
  ).unwrap()

  // 4. Snapshot JSON round-trip & diff gate
  let snap_json = ToJson::to_json(emd_res).stringify()
  let snap_parsed = @pyemd.parse_decompose_snapshot_json(snap_json).unwrap()
  let diff = @pyemd.diff_results(emd_res, snap_parsed, tolerance=1.0e-12).unwrap()

  // 5. Pure MoonBit SVG & offline HTML renderers
  let svg = @pyemd.render_decomposition_svg(emd_res, emd_cert).unwrap()
  let hht_svg = @pyemd.render_hilbert_svg(hht).unwrap()
  let html = @pyemd.render_html_report(emd_res, emd_cert, hht).unwrap()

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
    "svg_bytes": ToJson::to_json(svg.length()),
    "hht_svg_bytes": ToJson::to_json(hht_svg.length()),
    "html_bytes": ToJson::to_json(html.length()),
  }
  println(out.stringify())
}
