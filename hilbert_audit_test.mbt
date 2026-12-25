///|
test "fft_complex and ifft_complex round-trip across power-of-2, composite, and prime lengths" {
  let lengths = [8, 16, 32, 53, 75, 100, 127, 256, 257]
  for n in lengths {
    let re = Array::makei(n, fn(i) {
      let x = i.to_double()
      @math.sin(0.31 * x) + 0.7 * @math.cos(1.13 * x)
    })
    let im = Array::makei(n, fn(i) {
      let x = i.to_double()
      0.4 * @math.cos(0.57 * x) - 0.2 * @math.sin(0.89 * x)
    })
    let (fr, fi) = @pyemd.fft_complex(re, im).unwrap()
    let (rr, ri) = @pyemd.ifft_complex(fr, fi).unwrap()
    assert_true(max_abs_diff(rr, re) < 1.0e-11)
    assert_true(max_abs_diff(ri, im) < 1.0e-11)
  }
}

///|
test "hilbert_analytic recovers exact quadrature sinusoid, constant envelope, and instantaneous frequency" {
  // Test both power-of-2 (N=256) and prime length (N=251) with exact periodic cycles
  for n in [256, 251] {
    let fs = n.to_double()
    let freq = 16.0
    let amp = 2.5
    let t = Array::makei(n, fn(i) { i.to_double() / fs })
    let x = Array::makei(n, fn(i) {
      amp * @math.cos(2.0 * @math.PI * freq * t[i])
    })
    let (ar, ai) = @pyemd.hilbert_analytic(x).unwrap()
    // Real part equals original signal exactly
    assert_true(max_abs_diff(ar, x) < 1.0e-11)
    // Imaginary part equals exact quadrature sine for both radix-2 (256) and Bluestein prime (251)
    let expected_im = Array::makei(n, fn(i) {
      amp * @math.sin(2.0 * @math.PI * freq * t[i])
    })
    assert_true(max_abs_diff(ai, expected_im) < 1.0e-11)
    // Instantaneous amplitude & frequency exact across interior
    let wrapped = Array::makei(n, fn(i) { @math.atan2(ai[i], ar[i]) })
    let unwrapped = @pyemd.unwrap_phase(wrapped)
    let inst_f = @pyemd.instantaneous_frequency(unwrapped, t).unwrap()
    for i in 1..<(n - 1) {
      let a = (ar[i] * ar[i] + ai[i] * ai[i]).sqrt()
      assert_true((a - amp).abs() < 1.0e-11)
      assert_true((inst_f[i] - freq).abs() < 1.0e-10)
    }
  }
}

///|
test "hilbert_huang_transform tracks rising linear chirp frequency across time" {
  let ts = @pyemd.generate_signal(
    "chirp_combo",
    sample_rate_hz=256.0,
    samples=512,
  ).unwrap()
  let res = @pyemd.emd(ts.values, time=Some(ts.time)).unwrap()
  let hht = @pyemd.hilbert_huang_transform(res, n_freq_bins=64, n_time_bins=32).unwrap()
  assert_eq(hht.modes.length(), res.imfs.length())
  assert_eq(hht.freq_bins_hz.length(), 64)
  assert_eq(hht.marginal_spectrum.length(), 64)
  assert_eq(hht.time_freq_matrix.length(), 64)
  assert_eq(hht.time_freq_matrix[0].length(), 32)

  // First IMF is the 4 -> 20 Hz chirp; mean instantaneous frequency in second half > first half
  let f = hht.modes[0].instantaneous_freq_hz
  let mut early = 0.0
  let mut late = 0.0
  for i in 40..<160 {
    early = early + f[i]
  }
  for i in 340..<460 {
    late = late + f[i]
  }
  early = early / 120.0
  late = late / 120.0
  assert_true(late > early + 6.0)
}

///|
test "audit fails closed on tampered reconstruction, non-monotonic residue, strict IO, and empty input" {
  let ts = @pyemd.generate_signal("two_tone", sample_rate_hz=256.0, samples=256).unwrap()
  let res = @pyemd.emd(ts.values, time=Some(ts.time)).unwrap()
  let ok_cert = @pyemd.audit(res).unwrap()
  assert_true(ok_cert.certified)
  assert_eq(ok_cert.digest_sha256_hex.length(), 64)

  // 1. Tamper residue -> must fail reconstruction check
  let bad_res_arr = res.residue.copy()
  bad_res_arr[10] = bad_res_arr[10] + 0.01
  let tampered : @pyemd.DecomposeResult = { ..res, residue: bad_res_arr, }
  let c_tampered = @pyemd.audit(tampered).unwrap()
  assert_false(c_tampered.certified)
  assert_true(c_tampered.max_abs_reconstruction_error >= 0.009)
  assert_true(c_tampered.failures.length() >= 1)

  // 2. Non-monotonic oscillatory signal placed into residue -> must fail monotonicity
  let non_mono : @pyemd.DecomposeResult = {
    ..res,
    imfs: [],
    residue: res.signal.copy(),
  }
  let c_non_mono = @pyemd.audit(non_mono).unwrap()
  assert_false(c_non_mono.certified)
  assert_false(c_non_mono.residue_is_monotonic)

  // 3. Impossible IO threshold -> must fail IO gate
  let c_io = @pyemd.audit(res, thresholds={
    ..@pyemd.AuditThresholds::default(),
    max_orthogonality_index: 1.0e-9,
  }).unwrap()
  assert_false(c_io.certified)

  // 4. Empty decomposition (0 samples) -> must return Err (never certified!)
  let empty_dec : @pyemd.DecomposeResult = {
    algorithm: Emd,
    time: [],
    signal: [],
    imfs: [],
    residue: [],
    sift_iterations: [],
    config_summary: "",
  }
  assert_true(@pyemd.audit(empty_dec) is Err(_))
}

///|
test "diff_results passes identical snapshots and fails perturbed or shape-mismatched snapshots" {
  let ts = @pyemd.generate_signal("two_tone", sample_rate_hz=256.0, samples=128).unwrap()
  let r1 = @pyemd.emd(ts.values, time=Some(ts.time)).unwrap()
  let same = @pyemd.diff_results(r1, r1, tolerance=1.0e-12).unwrap()
  assert_true(same.passed)
  assert_eq(same.max_imf_abs_diff, 0.0)

  // Perturb IMF 0 by 1e-5
  let imfs2 = r1.imfs.map(fn(a) { a.copy() })
  imfs2[0][5] = imfs2[0][5] + 1.0e-5
  let r2 : @pyemd.DecomposeResult = { ..r1, imfs: imfs2, }
  let d_fail = @pyemd.diff_results(r1, r2, tolerance=1.0e-6).unwrap()
  assert_false(d_fail.passed)
  assert_true((d_fail.max_imf_abs_diff - 1.0e-5).abs() < 1.0e-12)
  let d_pass = @pyemd.diff_results(r1, r2, tolerance=1.0e-4).unwrap()
  assert_true(d_pass.passed)
}
