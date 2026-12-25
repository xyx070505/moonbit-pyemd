///|
fn max_abs_diff(a : Array[Double], b : Array[Double]) -> Double {
  let n = a.length()
  let mut m = 0.0
  for i in 0..<n {
    let d = (a[i] - b[i]).abs()
    if d > m {
      m = d
    }
  }
  m
}

///|
test "find_extrema detects strict peaks, valleys, flat plateaus, and zero crossings" {
  // Plateau max at indices 2..4 (midpoint 3), plateau min at indices 7..8 (midpoint 7)
  let s : Array[Double] = [
    -2.0, 0.5, 3.0, 3.0, 3.0, 0.0, -1.0, -4.0, -4.0, 1.0, 2.0, 0.0, -1.0,
  ]
  let ext = @pyemd.find_extrema(s)
  assert_eq(ext.max_indices, [3, 10])
  assert_eq(ext.min_indices, [7])
  assert_true(ext.zero_crossings.length() >= 4)
}

///|
test "extract_extrema_points parabol recovers exact quadratic peak vertex" {
  // y(t) = -(t - 2.3)^2 + 5.0 sampled at integers 0..5 -> discrete peak at 2, exact vertex at 2.3
  let t = [0.0, 1.0, 2.0, 3.0, 4.0, 5.0]
  let s = Array::makei(6, fn(i) {
    let x = i.to_double() - 2.3
    5.0 - x * x
  })
  let ext = @pyemd.find_extrema(s)
  assert_eq(ext.max_indices, [2])
  let (mt, mv, _, _) = @pyemd.extract_extrema_points(t, s, ext, "parabol")
  assert_eq(mt.length(), 1)
  assert_true((mt[0] - 2.3).abs() < 1.0e-12)
  assert_true((mv[0] - 5.0).abs() < 1.0e-12)
}

///|
test "not-a-knot cubic spline reproduces arbitrary cubic polynomial exactly on non-uniform knots" {
  // P(x) = 2x^3 - 3x^2 + 5x - 7
  let p = fn(x : Double) -> Double {
    2.0 * x * x * x - 3.0 * x * x + 5.0 * x - 7.0
  }
  let knots = [-1.5, -0.4, 0.3, 1.1, 2.6, 4.0]
  let ys = Array::makei(knots.length(), fn(i) { p(knots[i]) })
  let sp = @pyemd.fit_cubic_spline(knots, ys, kind=NotAKnot).unwrap()
  let ts = Array::makei(56, fn(i) { -1.5 + i.to_double() * 0.1 })
  let vals = sp.eval_array(ts)
  for i in 0..<ts.length() {
    let err = (vals[i] - p(ts[i])).abs()
    assert_true(err < 1.0e-11)
  }
  // Single eval matches eval_array
  assert_true((sp.eval(1.75) - p(1.75)).abs() < 1.0e-11)
}

///|
test "not-a-knot cubic spline with 3 knots reproduces exact quadratic" {
  let q = fn(x : Double) -> Double { 1.5 * x * x - 2.0 * x + 4.0 }
  let knots = [0.0, 1.2, 3.5]
  let ys = Array::makei(3, fn(i) { q(knots[i]) })
  let sp = @pyemd.fit_cubic_spline(knots, ys, kind=NotAKnot).unwrap()
  assert_true((sp.eval(0.6) - q(0.6)).abs() < 1.0e-12)
  assert_true((sp.eval(2.4) - q(2.4)).abs() < 1.0e-12)
}

///|
test "natural cubic spline satisfies knot interpolation, C2 continuity, and zero endpoint curvature" {
  let knots = [0.0, 0.8, 1.5, 2.7, 4.0]
  let ys = [0.0, 1.2, -0.4, 0.9, 0.1]
  let sp = @pyemd.fit_cubic_spline(knots, ys, kind=Natural).unwrap()
  // Exact interpolation at every knot
  for i in 0..<knots.length() {
    assert_true((sp.eval(knots[i]) - ys[i]).abs() < 1.0e-12)
  }
  // Natural boundary condition: S''(x_0) = 2*c_0 == 0 and S''(x_{n-1}) = 2*c_{m-1} + 6*d_{m-1}*h_{m-1} == 0
  assert_true(sp.c[0].abs() < 1.0e-12)
  let m = sp.c.length()
  let h_last = knots[m] - knots[m - 1]
  let d2_end = 2.0 * sp.c[m - 1] + 6.0 * sp.d[m - 1] * h_last
  assert_true(d2_end.abs() < 1.0e-12)
  // Interior C1 and C2 continuity across every interior knot
  for i in 0..<(m - 1) {
    let hi = knots[i + 1] - knots[i]
    let d1_left = sp.b[i] + 2.0 * sp.c[i] * hi + 3.0 * sp.d[i] * hi * hi
    let d1_right = sp.b[i + 1]
    assert_true((d1_left - d1_right).abs() < 1.0e-11)
    let d2_left = 2.0 * sp.c[i] + 6.0 * sp.d[i] * hi
    let d2_right = 2.0 * sp.c[i + 1]
    assert_true((d2_left - d2_right).abs() < 1.0e-11)
  }
}

///|
test "akima spline suppresses overshoot on flat step transition and matches knots" {
  let knots = [0.0, 1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0]
  let ys = [0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0, 1.0]
  let sp = @pyemd.fit_cubic_spline(knots, ys, kind=Akima).unwrap()
  for i in 0..<knots.length() {
    assert_true((sp.eval(knots[i]) - ys[i]).abs() < 1.0e-12)
  }
  // Flat regions [0, 2] and [3, 7] must stay flat with zero ringing
  assert_true(sp.eval(0.5).abs() < 1.0e-12)
  assert_true(sp.eval(1.5).abs() < 1.0e-12)
  assert_true((sp.eval(4.5) - 1.0).abs() < 1.0e-12)
  assert_true((sp.eval(5.5) - 1.0).abs() < 1.0e-12)
}

///|
test "piecewise linear spline interpolates linearly and spline rejects invalid inputs" {
  let sp = @pyemd.fit_cubic_spline(
    [0.0, 2.0, 4.0],
    [1.0, 5.0, 1.0],
    kind=PiecewiseLinear,
  ).unwrap()
  assert_true((sp.eval(1.0) - 3.0).abs() < 1.0e-12)
  assert_true((sp.eval(3.0) - 3.0).abs() < 1.0e-12)

  assert_true(@pyemd.fit_cubic_spline([0.0], [1.0]) is Err(_))
  assert_true(@pyemd.fit_cubic_spline([0.0, 1.0], [1.0]) is Err(_))
  assert_true(
    @pyemd.fit_cubic_spline([0.0, 2.0, 1.0], [1.0, 2.0, 3.0]) is Err(_),
  )
  let nan = 0.0 / 0.0
  assert_true(@pyemd.fit_cubic_spline([0.0, 1.0], [1.0, nan]) is Err(_))
}

///|
test "prepare_envelope_points covers full time span with strictly increasing knots" {
  let ts = @pyemd.generate_signal("two_tone", sample_rate_hz=256.0, samples=256).unwrap()
  let ext = @pyemd.find_extrema(ts.values)
  let (mt, mv, nt, nv) = @pyemd.extract_extrema_points(
    ts.time,
    ts.values,
    ext,
    "simple",
  )
  for bnd in [@pyemd.ExtremaBoundary::Mirror, Symmetric, Clamped] {
    let (ux, _, lx, _) = @pyemd.prepare_envelope_points(
      ts.time,
      ts.values,
      mt,
      mv,
      nt,
      nv,
      bnd,
      2,
    )
    assert_true(ux[0] <= ts.time[0])
    assert_true(ux[ux.length() - 1] >= ts.time[ts.time.length() - 1])
    assert_true(lx[0] <= ts.time[0])
    assert_true(lx[lx.length() - 1] >= ts.time[ts.time.length() - 1])
    for i in 1..<ux.length() {
      assert_true(ux[i] > ux[i - 1])
    }
    for i in 1..<lx.length() {
      assert_true(lx[i] > lx[i - 1])
    }
  }
}
