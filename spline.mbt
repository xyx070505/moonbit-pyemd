///|
/// Solve a tridiagonal linear system `sub[i]*x[i-1] + diag[i]*x[i] + sup[i]*x[i+1] = rhs[i]`
/// in `O(n)` using the Thomas algorithm with non-zero pivot protection.
fn solve_tridiagonal(
  sub : Array[Double],
  diag : Array[Double],
  sup : Array[Double],
  rhs : Array[Double],
) -> Result[Array[Double], PyEmdError] {
  let n = diag.length()
  if n == 0 {
    return Ok([])
  }
  let c_star = Array::make(n, 0.0)
  let d_star = Array::make(n, 0.0)
  if diag[0].abs() < 1.0e-30 {
    return Err(InvalidConfig("Singular tridiagonal spline matrix at row 0"))
  }
  c_star[0] = sup[0] / diag[0]
  d_star[0] = rhs[0] / diag[0]
  for i in 1..<n {
    let denom = diag[i] - sub[i] * c_star[i - 1]
    if denom.abs() < 1.0e-30 {
      return Err(
        InvalidConfig(
          "Singular tridiagonal spline matrix at row " + i.to_string(),
        ),
      )
    }
    c_star[i] = if i < n - 1 { sup[i] / denom } else { 0.0 }
    d_star[i] = (rhs[i] - sub[i] * d_star[i - 1]) / denom
  }
  let x = Array::make(n, 0.0)
  x[n - 1] = d_star[n - 1]
  let mut i = n - 2
  while i >= 0 {
    x[i] = d_star[i] - c_star[i] * x[i + 1]
    i = i - 1
  }
  Ok(x)
}

///|
/// Build polynomial coefficients `(a, b, c, d)` from knot values `ys`, interval widths `h`,
/// secant slopes `delta`, and nodal first derivatives `slopes`.
fn build_hermite_spline(
  kind : SplineKind,
  xs : Array[Double],
  ys : Array[Double],
  h : Array[Double],
  delta : Array[Double],
  slopes : Array[Double],
) -> CubicSpline {
  let m = xs.length() - 1
  let a = Array::make(m, 0.0)
  let b = Array::make(m, 0.0)
  let c = Array::make(m, 0.0)
  let d = Array::make(m, 0.0)
  for i in 0..<m {
    let hi = h[i]
    let di = delta[i]
    let k0 = slopes[i]
    let k1 = slopes[i + 1]
    a[i] = ys[i]
    b[i] = k0
    c[i] = (3.0 * di - 2.0 * k0 - k1) / hi
    d[i] = (k0 + k1 - 2.0 * di) / (hi * hi)
  }
  { kind, knots_x: xs.copy(), a, b, c, d, }
}

///|
/// Fit a Natural, Not-a-Knot, Akima 1D, or Piecewise-Linear spline through strictly increasing knots `(xs, ys)`.
pub fn fit_cubic_spline(
  xs : Array[Double],
  ys : Array[Double],
  kind~ : SplineKind = NotAKnot,
) -> Result[CubicSpline, PyEmdError] {
  let n = xs.length()
  if n < 2 {
    return Err(InsufficientSamples(n, 2))
  }
  if ys.length() != n {
    return Err(LengthMismatch(n, ys.length()))
  }
  for i in 0..<n {
    if !is_finite_double(xs[i]) {
      return Err(NonFiniteValue("spline_x", i + 1))
    }
    if !is_finite_double(ys[i]) {
      return Err(NonFiniteValue("spline_y", i + 1))
    }
    if i > 0 && xs[i] <= xs[i - 1] {
      return Err(NonMonotonicTime(i + 1, xs[i - 1], xs[i]))
    }
  }

  let m = n - 1
  let h = Array::makei(m, fn(i) { xs[i + 1] - xs[i] })
  let delta = Array::makei(m, fn(i) { (ys[i + 1] - ys[i]) / h[i] })

  // Piecewise linear or 2-point fallback
  if kind == PiecewiseLinear || n == 2 {
    let a = Array::makei(m, fn(i) { ys[i] })
    let b = Array::makei(m, fn(i) { delta[i] })
    let c = Array::make(m, 0.0)
    let d = Array::make(m, 0.0)
    return Ok({ kind, knots_x: xs.copy(), a, b, c, d, })
  }

  match kind {
    PiecewiseLinear => {
      let a = Array::makei(m, fn(i) { ys[i] })
      let b = Array::makei(m, fn(i) { delta[i] })
      let c = Array::make(m, 0.0)
      let d = Array::make(m, 0.0)
      Ok({ kind, knots_x: xs.copy(), a, b, c, d, })
    }
    Natural => {
      // Slope-form natural spline: S''(x_0) = 0 => 2*k_0 + k_1 = 3*delta_0
      // S''(x_{n-1}) = 0 => k_{n-2} + 2*k_{n-1} = 3*delta_{n-2}
      let sub = Array::make(n, 0.0)
      let diag = Array::make(n, 0.0)
      let sup = Array::make(n, 0.0)
      let rhs = Array::make(n, 0.0)
      diag[0] = 2.0
      sup[0] = 1.0
      rhs[0] = 3.0 * delta[0]
      for i in 1..<(n - 1) {
        sub[i] = h[i]
        diag[i] = 2.0 * (h[i - 1] + h[i])
        sup[i] = h[i - 1]
        rhs[i] = 3.0 * (h[i] * delta[i - 1] + h[i - 1] * delta[i])
      }
      sub[n - 1] = 1.0
      diag[n - 1] = 2.0
      rhs[n - 1] = 3.0 * delta[n - 2]
      match solve_tridiagonal(sub, diag, sup, rhs) {
        Err(e) => Err(e)
        Ok(slopes) =>
          Ok(build_hermite_spline(Natural, xs, ys, h, delta, slopes))
      }
    }
    NotAKnot =>
      if n == 3 {
        // Unique parabola through 3 knots (exact SciPy CubicSpline n=3 not-a-knot behavior)
        let h0 = h[0]
        let h1 = h[1]
        let inv_tot = 1.0 / (h0 + h1)
        let c0 = (delta[1] - delta[0]) * inv_tot
        let b0 = delta[0] - c0 * h0
        let b1 = b0 + 2.0 * c0 * h0
        Ok({
          kind: NotAKnot,
          knots_x: xs.copy(),
          a: [ys[0], ys[1]],
          b: [b0, b1],
          c: [c0, c0],
          d: [0.0, 0.0],
        })
      } else {
        // Exact tridiagonal not-a-knot slope system (matches scipy.interpolate.CubicSpline):
        // Row 0: h1*(h0+h1)*k0 + (h0+h1)^2*k1 = h1*(3*h0 + 2*h1)*delta0 + h0^2*delta1
        // Row n-1: (h_{m-2}+h_{m-1})^2*k_{n-2} + h_{m-2}*(h_{m-2}+h_{m-1})*k_{n-1}
        //          = h_{m-1}^2*delta_{m-2} + h_{m-2}*(2*h_{m-2} + 3*h_{m-1})*delta_{m-1}
        let sub = Array::make(n, 0.0)
        let diag = Array::make(n, 0.0)
        let sup = Array::make(n, 0.0)
        let rhs = Array::make(n, 0.0)

        let h0 = h[0]
        let h1 = h[1]
        let sum0 = h0 + h1
        diag[0] = h1 * sum0
        sup[0] = sum0 * sum0
        rhs[0] = h1 * (3.0 * h0 + 2.0 * h1) * delta[0] + h0 * h0 * delta[1]

        for i in 1..<(n - 1) {
          sub[i] = h[i]
          diag[i] = 2.0 * (h[i - 1] + h[i])
          sup[i] = h[i - 1]
          rhs[i] = 3.0 * (h[i] * delta[i - 1] + h[i - 1] * delta[i])
        }

        let ha = h[m - 2]
        let hb = h[m - 1]
        let sum_end = ha + hb
        sub[n - 1] = sum_end * sum_end
        diag[n - 1] = ha * sum_end
        rhs[n - 1] = hb * hb * delta[m - 2] +
          ha * (2.0 * ha + 3.0 * hb) * delta[m - 1]

        match solve_tridiagonal(sub, diag, sup, rhs) {
          Err(e) => Err(e)
          Ok(slopes) =>
            Ok(build_hermite_spline(NotAKnot, xs, ys, h, delta, slopes))
        }
      }
    Akima => {
      // Exact Akima (1970) 1D C1 cubic interpolation (matches scipy.interpolate.Akima1DInterpolator)
      // Pad secant slopes by 2 ghost intervals on both ends:
      // m[-1] = 2*m[0] - m[1], m[-2] = 2*m[-1] - m[0]
      // m[m]  = 2*m[m-1] - m[m-2], m[m+1] = 2*m[m] - m[m-1]
      let ext = Array::make(m + 4, 0.0)
      for i in 0..<m {
        ext[i + 2] = delta[i]
      }
      ext[1] = 2.0 * ext[2] - ext[3]
      ext[0] = 2.0 * ext[1] - ext[2]
      ext[m + 2] = 2.0 * ext[m + 1] - ext[m]
      ext[m + 3] = 2.0 * ext[m + 2] - ext[m + 1]

      let slopes = Array::make(n, 0.0)
      for i in 0..<n {
        let dm0 = (ext[i + 1] - ext[i]).abs()
        let dm1 = (ext[i + 3] - ext[i + 2]).abs()
        let wsum = dm0 + dm1
        if wsum < 1.0e-30 {
          slopes[i] = 0.5 * (ext[i + 1] + ext[i + 2])
        } else {
          slopes[i] = (dm1 * ext[i + 1] + dm0 * ext[i + 2]) / wsum
        }
      }
      Ok(build_hermite_spline(Akima, xs, ys, h, delta, slopes))
    }
  }
}

///|
/// Evaluate the fitted spline at a single coordinate `x` using binary search in `O(log n)`.
pub fn CubicSpline::eval(self : CubicSpline, x : Double) -> Double {
  let m = self.a.length()
  let mut lo = 0
  let mut hi = m - 1
  if x <= self.knots_x[0] {
    lo = 0
  } else if x >= self.knots_x[m] {
    lo = m - 1
  } else {
    while lo < hi {
      let mid = (lo + hi + 1) / 2
      if self.knots_x[mid] <= x {
        lo = mid
      } else {
        hi = mid - 1
      }
    }
  }
  let dx = x - self.knots_x[lo]
  self.a[lo] + dx * (self.b[lo] + dx * (self.c[lo] + dx * self.d[lo]))
}

///|
/// Evaluate the fitted spline across a monotonically non-decreasing array `ts` in `O(n + m)`.
pub fn CubicSpline::eval_array(
  self : CubicSpline,
  ts : Array[Double],
) -> Array[Double] {
  let n_eval = ts.length()
  let out = Array::make(n_eval, 0.0)
  let m = self.a.length()
  let mut seg = 0
  for i in 0..<n_eval {
    let x = ts[i]
    while seg < m - 1 && x >= self.knots_x[seg + 1] {
      seg = seg + 1
    }
    while seg > 0 && x < self.knots_x[seg] {
      seg = seg - 1
    }
    let dx = x - self.knots_x[seg]
    out[i] = self.a[seg] +
      dx * (self.b[seg] + dx * (self.c[seg] + dx * self.d[seg]))
  }
  out
}
