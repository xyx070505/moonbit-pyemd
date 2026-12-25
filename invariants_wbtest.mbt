///|
test "wb sha256 matches official FIPS 180-4 test vectors" {
  // SHA-256("")
  assert_eq(
    sha256_hex(Bytes::from_array([])),
    "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
  )
  // SHA-256("abc")
  assert_eq(
    sha256_hex(Bytes::from_array([b'a', b'b', b'c'])),
    "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
  )
}

///|
test "wb splitmix64 box-muller produces zero-mean unit-variance deterministic sequence" {
  let rng1 = SplitMix64::new(PYEMD_DEFAULT_SEED)
  let rng2 = SplitMix64::new(PYEMD_DEFAULT_SEED)
  let xs1 = rng1.gaussian_array(4000)
  let xs2 = rng2.gaussian_array(4000)
  for i in 0..<4000 {
    assert_eq(xs1[i], xs2[i])
    assert_true(is_finite_double(xs1[i]))
  }
  let m = array_mean(xs1)
  let s = array_std(xs1)
  assert_true(m.abs() < 0.06)
  assert_true((s - 1.0).abs() < 0.06)
}

///|
test "wb thomas tridiagonal solver solves known 4x4 system accurately" {
  // [2 -1  0  0] [x0]   [1]
  // [-1 2 -1  0] [x1] = [0]
  // [0 -1  2 -1] [x2]   [0]
  // [0  0 -1  2] [x3]   [1]
  // Exact solution: x = [1, 1, 1, 1]
  let sol = solve_tridiagonal(
    [0.0, -1.0, -1.0, -1.0],
    [2.0, 2.0, 2.0, 2.0],
    [-1.0, -1.0, -1.0, 0.0],
    [1.0, 0.0, 0.0, 1.0],
  ).unwrap()
  for v in sol {
    assert_true((v - 1.0).abs() < 1.0e-12)
  }
}

///|
test "wb all 8 built-in benchmark signals pass emd and exact reconstruction" {
  for name in available_signals() {
    let ts = generate_signal(name, sample_rate_hz=256.0, samples=256).unwrap()
    let res = emd(ts.values, time=Some(ts.time)).unwrap()
    let cert = audit(res, thresholds={
      ..AuditThresholds::default(),
      max_orthogonality_index: 0.5,
      max_extrema_zc_diff: 3,
    }).unwrap()
    assert_true(cert.max_abs_reconstruction_error < 1.0e-12)
    assert_true(cert.energy_identity_error < 1.0e-12)
    assert_eq(cert.failures, [])
    assert_true(cert.certified)
  }
}
