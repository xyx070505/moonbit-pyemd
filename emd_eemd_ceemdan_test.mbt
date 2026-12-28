///|
test "emd on pure cosine extracts single clean IMF with exact additive reconstruction" {
  let ts = @pyemd.generate_signal(
    "pure_cosine",
    sample_rate_hz=256.0,
    samples=256,
  ).unwrap()
  let res = @pyemd.emd(ts.values, time=Some(ts.time)).unwrap()
  assert_true(res.imfs.length() >= 1)
  let cert = @pyemd.audit(res).unwrap()
  assert_eq(cert.failures, [])
  assert_true(cert.certified)
  assert_true(cert.max_abs_reconstruction_error < 1.0e-12)
  assert_true(cert.energy_identity_error < 1.0e-12)
  // First IMF captures > 95% of pure cosine energy
  assert_true(cert.imf_audits[0].energy_fraction > 0.95)
}

///|
test "emd separates two_tone (25 Hz + 5 Hz + trend) with certified audit" {
  let ts = @pyemd.generate_signal("two_tone", sample_rate_hz=256.0, samples=512).unwrap()
  let res = @pyemd.emd(ts.values, time=Some(ts.time)).unwrap()
  assert_true(res.imfs.length() >= 2)
  let cert = @pyemd.audit(res).unwrap()
  assert_eq(cert.failures, [])
  assert_true(cert.certified)
  assert_true(cert.max_abs_reconstruction_error < 1.0e-12)
  assert_true(cert.residue_is_monotonic)
  assert_true(cert.index_of_orthogonality < 0.25)

  // Verify Hilbert mean instantaneous frequencies match 25 Hz (IMF 1) and 5 Hz (IMF 2)
  let hht = @pyemd.hilbert_huang_transform(res).unwrap()
  assert_true((hht.modes[0].mean_freq_hz - 25.0).abs() < 1.5)
  assert_true((hht.modes[1].mean_freq_hz - 5.0).abs() < 1.0)
}

///|
test "emd handles monotonic_trend and constant signal with 0 IMFs and exact residue" {
  let mono = @pyemd.generate_signal(
    "monotonic_trend",
    sample_rate_hz=128.0,
    samples=128,
  ).unwrap()
  let r_mono = @pyemd.emd(mono.values, time=Some(mono.time)).unwrap()
  assert_eq(r_mono.imfs.length(), 0)
  assert_true(max_abs_diff(r_mono.residue, mono.values) < 1.0e-14)
  let c_mono = @pyemd.audit(r_mono).unwrap()
  assert_true(c_mono.certified)
  assert_true(c_mono.residue_is_monotonic)

  let const_sig = Array::make(32, 42.5)
  let r_const = @pyemd.emd(const_sig).unwrap()
  assert_eq(r_const.imfs.length(), 0)
  assert_true(max_abs_diff(r_const.residue, const_sig) < 1.0e-14)
}

///|
test "emd supports Rilling, S-number, FIXE, all 4 splines, all 3 boundaries, and parabol extrema" {
  let ts = @pyemd.generate_signal(
    "chirp_combo",
    sample_rate_hz=256.0,
    samples=256,
  ).unwrap()
  let configs : Array[@pyemd.EmdConfig] = [
    @pyemd.EmdConfig::rilling(),
    @pyemd.EmdConfig::with_s_number(4),
    { ..@pyemd.EmdConfig::default(), fixe: 6, max_imf: 3, },
    { ..@pyemd.EmdConfig::default(), spline_kind: Natural, },
    { ..@pyemd.EmdConfig::default(), spline_kind: Akima, },
    { ..@pyemd.EmdConfig::default(), spline_kind: PiecewiseLinear, },
    { ..@pyemd.EmdConfig::default(), boundary: Symmetric, },
    { ..@pyemd.EmdConfig::default(), boundary: Clamped, },
    { ..@pyemd.EmdConfig::default(), extrema_detection: "parabol", },
  ]
  for cfg in configs {
    let res = @pyemd.emd(ts.values, time=Some(ts.time), config=cfg).unwrap()
    assert_true(res.imfs.length() >= 1)
    let thr = {
      ..@pyemd.AuditThresholds::default(),
      require_monotonic_residue: cfg.max_imf < 0,
      max_orthogonality_index: 0.65,
      max_extrema_zc_diff: 4,
    }
    let cert = @pyemd.audit(res, thresholds=thr).unwrap()
    assert_true(cert.max_abs_reconstruction_error < 1.0e-11)
    assert_true(cert.energy_identity_error < 1.0e-10)
    assert_eq(cert.failures, [])
    assert_true(cert.certified)
  }
}

///|
test "emd is invariant under positive amplitude scaling" {
  let ts = @pyemd.generate_signal("two_tone", sample_rate_hz=256.0, samples=256).unwrap()
  let scale = 1000.0
  let scaled = Array::makei(ts.values.length(), fn(i) { ts.values[i] * scale })
  let r1 = @pyemd.emd(ts.values, time=Some(ts.time)).unwrap()
  let r2 = @pyemd.emd(scaled, time=Some(ts.time)).unwrap()
  assert_eq(r1.imfs.length(), r2.imfs.length())
  for k in 0..<r1.imfs.length() {
    for i in 0..<ts.values.length() {
      let expected = r1.imfs[k][i] * scale
      assert_true((r2.imfs[k][i] - expected).abs() < 1.0e-8)
    }
  }
  for i in 0..<ts.values.length() {
    assert_true((r2.residue[i] - r1.residue[i] * scale).abs() < 1.0e-8)
  }
}

///|
test "eemd is 100% deterministic with fixed seed and preserves exact reconstruction" {
  let ts = @pyemd.generate_signal(
    "mode_mixing",
    sample_rate_hz=256.0,
    samples=256,
  ).unwrap()
  let cfg : @pyemd.EemdConfig = {
    emd: { ..@pyemd.EmdConfig::default(), max_imf: 4, },
    trials: 12,
    noise_width: 0.08,
    seed: 123456789UL,
  }
  let r1 = @pyemd.eemd(ts.values, time=Some(ts.time), config=cfg).unwrap()
  let r2 = @pyemd.eemd(ts.values, time=Some(ts.time), config=cfg).unwrap()
  let d = @pyemd.diff_results(r1, r2, tolerance=0.0).unwrap()
  assert_true(d.passed)
  assert_eq(d.max_imf_abs_diff, 0.0)
  assert_eq(d.max_residue_abs_diff, 0.0)

  let c1 = @pyemd.audit(r1, thresholds={
    ..@pyemd.AuditThresholds::default(),
    require_monotonic_residue: false,
    max_orthogonality_index: 0.6,
    max_extrema_zc_diff: 8,
  }).unwrap()
  let c2 = @pyemd.audit(r2, thresholds={
    ..@pyemd.AuditThresholds::default(),
    require_monotonic_residue: false,
    max_orthogonality_index: 0.6,
    max_extrema_zc_diff: 8,
  }).unwrap()
  assert_eq(c1.digest_sha256_hex, c2.digest_sha256_hex)
  assert_true(c1.max_abs_reconstruction_error < 1.0e-12)
  assert_eq(c1.failures, [])
  assert_true(c1.certified)
}

///|
test "ceemdan is deterministic and guarantees exact additive reconstruction on ecg_wander" {
  let ts = @pyemd.generate_signal(
    "ecg_wander",
    sample_rate_hz=256.0,
    samples=256,
  ).unwrap()
  let cfg : @pyemd.CeemdanConfig = {
    emd: { ..@pyemd.EmdConfig::default(), max_imf: 4, },
    trials: 10,
    epsilon: 0.02,
    seed: 0xCAFEBABE12345678UL,
  }
  let r1 = @pyemd.ceemdan(ts.values, time=Some(ts.time), config=cfg).unwrap()
  let r2 = @pyemd.ceemdan(ts.values, time=Some(ts.time), config=cfg).unwrap()
  assert_true(r1.imfs.length() >= 2)
  let diff = @pyemd.diff_results(r1, r2, tolerance=0.0).unwrap()
  assert_true(diff.passed)
  let cert = @pyemd.audit(r1, thresholds={
    ..@pyemd.AuditThresholds::default(),
    require_monotonic_residue: false,
    max_orthogonality_index: 0.6,
    max_extrema_zc_diff: 12,
  }).unwrap()
  assert_true(cert.max_abs_reconstruction_error < 1.0e-12)
  assert_true(cert.energy_identity_error < 1.0e-12)
  assert_eq(cert.failures, [])
  assert_true(cert.certified)
}

///|
test "emd/eemd/ceemdan reject invalid inputs and configs fail-closed" {
  assert_true(@pyemd.emd([]) is Err(_))
  assert_true(@pyemd.emd([1.0, 2.0, 3.0]) is Err(_))
  let nan = 0.0 / 0.0
  assert_true(@pyemd.emd([1.0, nan, 2.0, 3.0]) is Err(_))
  assert_true(
    @pyemd.emd([1.0, 2.0, 1.0, 2.0], time=Some([0.0, 1.0, 1.0, 2.0])) is Err(_),
  )
  assert_true(@pyemd.emd([1.0, 2.0, 1.0, 2.0], time=Some([0.0, 1.0])) is Err(_))
  assert_true(
    @pyemd.emd([1.0, 2.0, 1.0, 2.0], config={
      ..@pyemd.EmdConfig::default(),
      extrema_detection: "invalid",
    })
    is Err(_),
  )
  assert_true(
    @pyemd.eemd([1.0, 2.0, 1.0, 2.0], config={
      ..@pyemd.EemdConfig::default(),
      trials: 0,
    })
    is Err(_),
  )
  assert_true(
    @pyemd.ceemdan([1.0, 2.0, 1.0, 2.0], config={
      ..@pyemd.CeemdanConfig::default(),
      epsilon: -0.1,
    })
    is Err(_),
  )
  // Conflicting stopping criteria fail closed
  assert_true(
    @pyemd.emd([1.0, -1.0, 1.0, -1.0], config={
      ..@pyemd.EmdConfig::default(),
      use_rilling: true,
      fixe: 4,
    })
    is Err(_),
  )
  assert_true(
    @pyemd.emd([1.0, -1.0, 1.0, -1.0], config={
      ..@pyemd.EmdConfig::default(),
      s_number: 3,
      fixe: 4,
    })
    is Err(_),
  )
}
