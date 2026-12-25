///|
/// Detect local maxima, local minima (with exact flat-plateau midpoint handling), and zero crossings.
/// Matches `laszukdawid/PyEMD` `find_extrema_simple` and `find_zero_crossings`.
pub fn find_extrema(signal : Array[Double]) -> ExtremaResult {
  let n = signal.length()
  let max_indices : Array[Int32] = []
  let min_indices : Array[Int32] = []
  let zero_crossings : Array[Int32] = []
  if n < 3 {
    return { max_indices, min_indices, zero_crossings, }
  }

  // Interior local extrema with flat plateau handling
  let mut i = 1
  while i < n - 1 {
    let cur = signal[i]
    let prev = signal[i - 1]
    let next = signal[i + 1]
    if cur > prev && cur > next {
      max_indices.push(i)
      i = i + 1
    } else if cur < prev && cur < next {
      min_indices.push(i)
      i = i + 1
    } else if cur == next && cur != prev {
      // Potential flat plateau starting at i
      let start = i
      let mut end = i + 1
      while end < n - 1 && signal[end + 1] == cur {
        end = end + 1
      }
      if end < n - 1 {
        let after = signal[end + 1]
        let mid = (start + end) / 2
        if cur > prev && cur > after {
          max_indices.push(mid)
        } else if cur < prev && cur < after {
          min_indices.push(mid)
        }
      }
      i = end + 1
    } else {
      i = i + 1
    }
  }

  // Zero-crossings (sign changes + exact zero touches crossing or resting at zero)
  let mut k = 0
  while k < n - 1 {
    let a = signal[k]
    let b = signal[k + 1]
    if (a > 0.0 && b < 0.0) || (a < 0.0 && b > 0.0) {
      zero_crossings.push(k)
      k = k + 1
    } else if a == 0.0 {
      // Exact zero run [k..end]
      let start = k
      let mut end = k
      while end + 1 < n && signal[end + 1] == 0.0 {
        end = end + 1
      }
      if start > 0 && end < n - 1 {
        // Count as zero crossing if signal crosses or touches zero in interior
        if signal[start - 1] * signal[end + 1] <= 0.0 {
          zero_crossings.push((start + end) / 2)
        }
      }
      k = end + 1
    } else {
      k = k + 1
    }
  }

  { max_indices, min_indices, zero_crossings, }
}

///|
/// Extract `(max_t, max_v, min_t, min_v)` using either `"simple"` index points or `"parabol"` 3-point
/// parabolic vertex refinement (matching PyEMD `find_extrema_parabol`).
pub fn extract_extrema_points(
  time : Array[Double],
  signal : Array[Double],
  extrema : ExtremaResult,
  detection : String,
) -> (Array[Double], Array[Double], Array[Double], Array[Double]) {
  let n = signal.length()
  let max_t : Array[Double] = []
  let max_v : Array[Double] = []
  let min_t : Array[Double] = []
  let min_v : Array[Double] = []

  if detection == "parabol" {
    for idx in extrema.max_indices {
      if idx > 0 && idx < n - 1 {
        let (tv, yv) = parabol_vertex(
          time[idx - 1],
          signal[idx - 1],
          time[idx],
          signal[idx],
          time[idx + 1],
          signal[idx + 1],
          true,
        )
        max_t.push(tv)
        max_v.push(yv)
      } else {
        max_t.push(time[idx])
        max_v.push(signal[idx])
      }
    }
    for idx in extrema.min_indices {
      if idx > 0 && idx < n - 1 {
        let (tv, yv) = parabol_vertex(
          time[idx - 1],
          signal[idx - 1],
          time[idx],
          signal[idx],
          time[idx + 1],
          signal[idx + 1],
          false,
        )
        min_t.push(tv)
        min_v.push(yv)
      } else {
        min_t.push(time[idx])
        min_v.push(signal[idx])
      }
    }
  } else {
    for idx in extrema.max_indices {
      max_t.push(time[idx])
      max_v.push(signal[idx])
    }
    for idx in extrema.min_indices {
      min_t.push(time[idx])
      min_v.push(signal[idx])
    }
  }
  (max_t, max_v, min_t, min_v)
}

///|
/// 3-point Lagrange parabolic vertex `(t_v, y_v)` bounded strictly within `(t0, t2)`.
fn parabol_vertex(
  t0 : Double,
  y0 : Double,
  t1 : Double,
  y1 : Double,
  t2 : Double,
  y2 : Double,
  is_max : Bool,
) -> (Double, Double) {
  let h0 = t1 - t0
  let h1 = t2 - t1
  let denom = h0 * h1 * (h0 + h1)
  if denom.abs() < 1.0e-30 {
    return (t1, y1)
  }
  // Fit y(u) = a*u^2 + b*u + y1 with u = t - t1
  let a = (h0 * (y2 - y1) - h1 * (y1 - y0)) / denom
  let b = (h0 * h0 * (y2 - y1) + h1 * h1 * (y1 - y0)) / denom
  if a.abs() < 1.0e-30 {
    return (t1, y1)
  }
  if is_max && a >= 0.0 {
    return (t1, y1)
  }
  if !is_max && a <= 0.0 {
    return (t1, y1)
  }
  let u = -b / (2.0 * a)
  if u <= -h0 || u >= h1 {
    return (t1, y1)
  }
  let tv = t1 + u
  let yv = a * u * u + b * u + y1
  if (is_max && yv >= y1) || (!is_max && yv <= y1) {
    (tv, yv)
  } else {
    (t1, y1)
  }
}

///|
/// Deduplicate and enforce strict monotonic ascending knots `(xs, ys)` before spline fitting.
fn sanitize_envelope_knots(
  xs : Array[Double],
  ys : Array[Double],
  t_start : Double,
  t_end : Double,
  s_start : Double,
  s_end : Double,
  is_upper : Bool,
) -> (Array[Double], Array[Double]) {
  let out_x : Array[Double] = []
  let out_y : Array[Double] = []
  let n = xs.length()
  for i in 0..<n {
    let x = xs[i]
    let y = ys[i]
    if out_x.is_empty() {
      out_x.push(x)
      out_y.push(y)
    } else {
      let last_x = out_x[out_x.length() - 1]
      if x > last_x + 1.0e-15 {
        out_x.push(x)
        out_y.push(y)
      } else if (x - last_x).abs() <= 1.0e-15 {
        // Merge duplicate knot by choosing the enveloping value
        let prev_y = out_y[out_y.length() - 1]
        out_y[out_y.length() - 1] = if is_upper {
          if y > prev_y {
            y
          } else {
            prev_y
          }
        } else if y < prev_y {
          y
        } else {
          prev_y
        }
      }
    }
  }

  // Ensure domain [t_start, t_end] is fully covered by knots
  if out_x.is_empty() {
    return ([t_start, t_end], [s_start, s_end])
  }
  if out_x[0] > t_start {
    let first_y = out_y[0]
    let edge_y = if is_upper {
      if s_start > first_y {
        s_start
      } else {
        first_y
      }
    } else if s_start < first_y {
      s_start
    } else {
      first_y
    }
    let nx : Array[Double] = [t_start]
    let ny : Array[Double] = [edge_y]
    for i in 0..<out_x.length() {
      nx.push(out_x[i])
      ny.push(out_y[i])
    }
    out_x.clear()
    out_y.clear()
    for i in 0..<nx.length() {
      out_x.push(nx[i])
      out_y.push(ny[i])
    }
  }
  let last_idx = out_x.length() - 1
  if out_x[last_idx] < t_end {
    let last_y = out_y[last_idx]
    let edge_y = if is_upper {
      if s_end > last_y {
        s_end
      } else {
        last_y
      }
    } else if s_end < last_y {
      s_end
    } else {
      last_y
    }
    out_x.push(t_end)
    out_y.push(edge_y)
  }
  (out_x, out_y)
}

///|
/// Prepare extended upper and lower envelope knots using Rilling (2003) / PyEMD mirror,
/// symmetric, or clamped boundary conditions to suppress endpoint divergence.
pub fn prepare_envelope_points(
  time : Array[Double],
  signal : Array[Double],
  max_t : Array[Double],
  max_v : Array[Double],
  min_t : Array[Double],
  min_v : Array[Double],
  boundary : ExtremaBoundary,
  nbsym : Int32,
) -> (Array[Double], Array[Double], Array[Double], Array[Double]) {
  let n = signal.length()
  let t_start = time[0]
  let t_end = time[n - 1]
  let s_start = signal[0]
  let s_end = signal[n - 1]
  let nmax = max_t.length()
  let nmin = min_t.length()

  if boundary == Clamped || nbsym == 0 || nmax == 0 || nmin == 0 {
    let (ux, uy) = sanitize_envelope_knots(
      max_t, max_v, t_start, t_end, s_start, s_end, true,
    )
    let (lx, ly) = sanitize_envelope_knots(
      min_t, min_v, t_start, t_end, s_start, s_end, false,
    )
    return (ux, uy, lx, ly)
  }

  // Left boundary reflection
  let lmax_t : Array[Double] = []
  let lmax_v : Array[Double] = []
  let lmin_t : Array[Double] = []
  let lmin_v : Array[Double] = []

  if boundary == Symmetric {
    let kmax = if nbsym < nmax { nbsym } else { nmax }
    let kmin = if nbsym < nmin { nbsym } else { nmin }
    for j in 0..<kmax {
      let idx = kmax - 1 - j
      lmax_t.push(2.0 * t_start - max_t[idx])
      lmax_v.push(max_v[idx])
    }
    for j in 0..<kmin {
      let idx = kmin - 1 - j
      lmin_t.push(2.0 * t_start - min_t[idx])
      lmin_v.push(min_v[idx])
    }
    // Rilling (2003) / PyEMD Mirror boundary condition
  } else if max_t[0] < min_t[0] {
    if s_start > min_v[0] {
      // Mirror around first maximum
      let lsym = max_t[0]
      let avail_max = nmax - 1
      let kmax = if nbsym < avail_max { nbsym } else { avail_max }
      for j in 0..<kmax {
        let idx = kmax - j // indices kmax .. 1
        lmax_t.push(2.0 * lsym - max_t[idx])
        lmax_v.push(max_v[idx])
      }
      let kmin = if nbsym < nmin { nbsym } else { nmin }
      for j in 0..<kmin {
        let idx = kmin - 1 - j
        lmin_t.push(2.0 * lsym - min_t[idx])
        lmin_v.push(min_v[idx])
      }
    } else {
      // Endpoint acts as a minimum pivot at t_start
      let lsym = t_start
      let kmax = if nbsym < nmax { nbsym } else { nmax }
      for j in 0..<kmax {
        let idx = kmax - 1 - j
        lmax_t.push(2.0 * lsym - max_t[idx])
        lmax_v.push(max_v[idx])
      }
      let kmin = if nbsym - 1 < nmin { nbsym - 1 } else { nmin }
      for j in 0..<kmin {
        let idx = kmin - 1 - j
        lmin_t.push(2.0 * lsym - min_t[idx])
        lmin_v.push(min_v[idx])
      }
      lmin_t.push(t_start)
      lmin_v.push(s_start)
    }
  } else if s_start < max_v[0] {
    // Mirror around first minimum
    let lsym = min_t[0]
    let kmax = if nbsym < nmax { nbsym } else { nmax }
    for j in 0..<kmax {
      let idx = kmax - 1 - j
      lmax_t.push(2.0 * lsym - max_t[idx])
      lmax_v.push(max_v[idx])
    }
    let avail_min = nmin - 1
    let kmin = if nbsym < avail_min { nbsym } else { avail_min }
    for j in 0..<kmin {
      let idx = kmin - j
      lmin_t.push(2.0 * lsym - min_t[idx])
      lmin_v.push(min_v[idx])
    }
  } else {
    // Endpoint acts as a maximum pivot at t_start
    let lsym = t_start
    let kmax = if nbsym - 1 < nmax { nbsym - 1 } else { nmax }
    for j in 0..<kmax {
      let idx = kmax - 1 - j
      lmax_t.push(2.0 * lsym - max_t[idx])
      lmax_v.push(max_v[idx])
    }
    lmax_t.push(t_start)
    lmax_v.push(s_start)
    let kmin = if nbsym < nmin { nbsym } else { nmin }
    for j in 0..<kmin {
      let idx = kmin - 1 - j
      lmin_t.push(2.0 * lsym - min_t[idx])
      lmin_v.push(min_v[idx])
    }
  }

  // Right boundary reflection
  let rmax_t : Array[Double] = []
  let rmax_v : Array[Double] = []
  let rmin_t : Array[Double] = []
  let rmin_v : Array[Double] = []

  if boundary == Symmetric {
    let kmax = if nbsym < nmax { nbsym } else { nmax }
    let kmin = if nbsym < nmin { nbsym } else { nmin }
    for j in 0..<kmax {
      let idx = nmax - 1 - j
      rmax_t.push(2.0 * t_end - max_t[idx])
      rmax_v.push(max_v[idx])
    }
    for j in 0..<kmin {
      let idx = nmin - 1 - j
      rmin_t.push(2.0 * t_end - min_t[idx])
      rmin_v.push(min_v[idx])
    }
  } else if max_t[nmax - 1] > min_t[nmin - 1] {
    if s_end > min_v[nmin - 1] {
      // Mirror around last maximum
      let rsym = max_t[nmax - 1]
      let avail_max = nmax - 1
      let kmax = if nbsym < avail_max { nbsym } else { avail_max }
      for j in 0..<kmax {
        let idx = nmax - 2 - j
        rmax_t.push(2.0 * rsym - max_t[idx])
        rmax_v.push(max_v[idx])
      }
      let kmin = if nbsym < nmin { nbsym } else { nmin }
      for j in 0..<kmin {
        let idx = nmin - 1 - j
        rmin_t.push(2.0 * rsym - min_t[idx])
        rmin_v.push(min_v[idx])
      }
    } else {
      // Endpoint acts as minimum pivot at t_end
      let rsym = t_end
      let kmax = if nbsym < nmax { nbsym } else { nmax }
      for j in 0..<kmax {
        let idx = nmax - 1 - j
        rmax_t.push(2.0 * rsym - max_t[idx])
        rmax_v.push(max_v[idx])
      }
      rmin_t.push(t_end)
      rmin_v.push(s_end)
      let kmin = if nbsym - 1 < nmin { nbsym - 1 } else { nmin }
      for j in 0..<kmin {
        let idx = nmin - 1 - j
        rmin_t.push(2.0 * rsym - min_t[idx])
        rmin_v.push(min_v[idx])
      }
    }
  } else if s_end < max_v[nmax - 1] {
    // Mirror around last minimum
    let rsym = min_t[nmin - 1]
    let kmax = if nbsym < nmax { nbsym } else { nmax }
    for j in 0..<kmax {
      let idx = nmax - 1 - j
      rmax_t.push(2.0 * rsym - max_t[idx])
      rmax_v.push(max_v[idx])
    }
    let avail_min = nmin - 1
    let kmin = if nbsym < avail_min { nbsym } else { avail_min }
    for j in 0..<kmin {
      let idx = nmin - 2 - j
      rmin_t.push(2.0 * rsym - min_t[idx])
      rmin_v.push(min_v[idx])
    }
  } else {
    // Endpoint acts as maximum pivot at t_end
    let rsym = t_end
    rmax_t.push(t_end)
    rmax_v.push(s_end)
    let kmax = if nbsym - 1 < nmax { nbsym - 1 } else { nmax }
    for j in 0..<kmax {
      let idx = nmax - 1 - j
      rmax_t.push(2.0 * rsym - max_t[idx])
      rmax_v.push(max_v[idx])
    }
    let kmin = if nbsym < nmin { nbsym } else { nmin }
    for j in 0..<kmin {
      let idx = nmin - 1 - j
      rmin_t.push(2.0 * rsym - min_t[idx])
      rmin_v.push(min_v[idx])
    }
  }

  // Assemble left + interior + right
  let full_max_t : Array[Double] = []
  let full_max_v : Array[Double] = []
  for i in 0..<lmax_t.length() {
    full_max_t.push(lmax_t[i])
    full_max_v.push(lmax_v[i])
  }
  for i in 0..<nmax {
    full_max_t.push(max_t[i])
    full_max_v.push(max_v[i])
  }
  for i in 0..<rmax_t.length() {
    full_max_t.push(rmax_t[i])
    full_max_v.push(rmax_v[i])
  }

  let full_min_t : Array[Double] = []
  let full_min_v : Array[Double] = []
  for i in 0..<lmin_t.length() {
    full_min_t.push(lmin_t[i])
    full_min_v.push(lmin_v[i])
  }
  for i in 0..<nmin {
    full_min_t.push(min_t[i])
    full_min_v.push(min_v[i])
  }
  for i in 0..<rmin_t.length() {
    full_min_t.push(rmin_t[i])
    full_min_v.push(rmin_v[i])
  }

  let (ux, uy) = sanitize_envelope_knots(
    full_max_t, full_max_v, t_start, t_end, s_start, s_end, true,
  )
  let (lx, ly) = sanitize_envelope_knots(
    full_min_t, full_min_v, t_start, t_end, s_start, s_end, false,
  )
  (ux, uy, lx, ly)
}
