///|
fn array_mean(xs : Array[Double]) -> Double {
  let n = xs.length()
  if n == 0 {
    return 0.0
  }
  let mut sum = 0.0
  for v in xs {
    sum = sum + v
  }
  sum / n.to_double()
}

///|
fn array_std(xs : Array[Double]) -> Double {
  let n = xs.length()
  if n == 0 {
    return 0.0
  }
  let m = array_mean(xs)
  let mut acc = 0.0
  for v in xs {
    let d = v - m
    acc = acc + d * d
  }
  (acc / n.to_double()).sqrt()
}

///|
fn array_range(xs : Array[Double]) -> Double {
  let n = xs.length()
  if n == 0 {
    return 0.0
  }
  let mut lo = xs[0]
  let mut hi = xs[0]
  for i in 1..<n {
    let v = xs[i]
    if v < lo {
      lo = v
    }
    if v > hi {
      hi = v
    }
  }
  hi - lo
}

///|
fn array_energy(xs : Array[Double]) -> Double {
  let mut acc = 0.0
  for v in xs {
    acc = acc + v * v
  }
  acc
}

///|
fn abs_int(x : Int32) -> Int32 {
  if x < 0 {
    -x
  } else {
    x
  }
}

///|
/// Check whether a candidate sequence still has enough extrema to extract another IMF.
fn has_enough_extrema(ext : ExtremaResult) -> Bool {
  ext.max_indices.length() + ext.min_indices.length() >= 3 &&
  ext.max_indices.length() >= 1 &&
  ext.min_indices.length() >= 1
}

///|
/// Compute upper and lower envelopes for `s` over `time` according to `config`.
fn compute_envelopes(
  time : Array[Double],
  s : Array[Double],
  ext : ExtremaResult,
  config : EmdConfig,
) -> Result[(Array[Double], Array[Double]), PyEmdError] {
  let (max_t, max_v, min_t, min_v) = extract_extrema_points(
    time,
    s,
    ext,
    config.extrema_detection,
  )
  let (ux, uy, lx, ly) = prepare_envelope_points(
    time,
    s,
    max_t,
    max_v,
    min_t,
    min_v,
    config.boundary,
    config.nbsym,
  )
  let upper_sp = match fit_cubic_spline(ux, uy, kind=config.spline_kind) {
    Err(e) => return Err(e)
    Ok(sp) => sp
  }
  let lower_sp = match fit_cubic_spline(lx, ly, kind=config.spline_kind) {
    Err(e) => return Err(e)
    Ok(sp) => sp
  }
  Ok((upper_sp.eval_array(time), lower_sp.eval_array(time)))
}

///|
/// Check proto-IMF condition: extrema count and zero-crossing count differ by at most 1,
/// and upper/lower envelopes satisfy local symmetry (`max_env >= 0` at maxima and `min_env <= 0` at minima).
fn is_proto_imf(
  ext : ExtremaResult,
  upper : Array[Double],
  lower : Array[Double],
) -> Bool {
  let n_ext = ext.max_indices.length() + ext.min_indices.length()
  let n_zc = ext.zero_crossings.length()
  if abs_int(n_ext - n_zc) > 1 {
    return false
  }
  let mut neg_upper = 0
  for idx in ext.max_indices {
    if upper[idx] < 0.0 {
      neg_upper = neg_upper + 1
    }
  }
  let mut pos_lower = 0
  for idx in ext.min_indices {
    if lower[idx] > 0.0 {
      pos_lower = pos_lower + 1
    }
  }
  neg_upper == 0 && pos_lower == 0
}

///|
/// Check Rilling (2003) stopping criterion `(theta1, theta2, alpha)` on mean envelope `m`
/// and half-amplitude `a = 0.5*(upper - lower)`.
fn check_rilling_stop(
  upper : Array[Double],
  lower : Array[Double],
  ext : ExtremaResult,
  config : EmdConfig,
) -> Bool {
  let n_ext = ext.max_indices.length() + ext.min_indices.length()
  let n_zc = ext.zero_crossings.length()
  if abs_int(n_ext - n_zc) > 1 {
    return false
  }
  let n = upper.length()
  let mut max_ratio = 0.0
  let mut exceed_theta1 = 0
  let mut max_amp = 0.0
  for i in 0..<n {
    let amp = 0.5 * (upper[i] - lower[i]).abs()
    if amp > max_amp {
      max_amp = amp
    }
  }
  let floor_amp = if max_amp > 0.0 { max_amp * 1.0e-12 } else { 1.0e-15 }
  for i in 0..<n {
    let mean_val = 0.5 * (upper[i] + lower[i]).abs()
    let amp = 0.5 * (upper[i] - lower[i]).abs()
    let denom = if amp > floor_amp { amp } else { floor_amp }
    let sigma = mean_val / denom
    if sigma > max_ratio {
      max_ratio = sigma
    }
    if sigma > config.rilling_theta1 {
      exceed_theta1 = exceed_theta1 + 1
    }
  }
  let frac = exceed_theta1.to_double() / n.to_double()
  frac <= config.rilling_alpha && max_ratio < config.rilling_theta2
}

///|
/// Check PyEMD Cauchy/SD, scaled-variance, and envelope-energy convergence criteria.
fn check_pyemd_stop(
  prev_h : Array[Double],
  curr_h : Array[Double],
  upper : Array[Double],
  lower : Array[Double],
  ext : ExtremaResult,
  config : EmdConfig,
) -> Bool {
  if !is_proto_imf(ext, upper, lower) {
    return false
  }
  let n = prev_h.length()
  let mut diff_sq = 0.0
  let mut prev_sq = 0.0
  let mut mean_diff = 0.0
  for i in 0..<n {
    let d = prev_h[i] - curr_h[i]
    diff_sq = diff_sq + d * d
    prev_sq = prev_sq + prev_h[i] * prev_h[i]
    mean_diff = mean_diff + d
  }
  mean_diff = mean_diff / n.to_double()

  // Cauchy / Huang SD criterion
  let sd = if prev_sq > 1.0e-30 { diff_sq / prev_sq } else { 0.0 }
  if sd > config.std_thr {
    return false
  }

  // Scaled variance criterion (PyEMD svar_thr)
  let mut var_diff = 0.0
  for i in 0..<n {
    let d = prev_h[i] - curr_h[i] - mean_diff
    var_diff = var_diff + d * d
  }
  var_diff = var_diff / n.to_double()
  let rng = array_range(curr_h)
  let svar = if rng > 1.0e-15 { var_diff / (rng * rng) } else { 0.0 }
  if svar > config.svar_thr {
    return false
  }

  // Mean-envelope to amplitude energy ratio check
  let mut mean_env_sq = 0.0
  let mut amp_sq = 0.0
  for i in 0..<n {
    let m = 0.5 * (upper[i] + lower[i])
    let a = 0.5 * (upper[i] - lower[i])
    mean_env_sq = mean_env_sq + m * m
    amp_sq = amp_sq + a * a
  }
  let env_ratio = if amp_sq > 1.0e-30 {
    (mean_env_sq / amp_sq).sqrt()
  } else {
    0.0
  }
  env_ratio <= config.energy_ratio_thr
}

///|
/// Sift a single Intrinsic Mode Function (IMF) from `residue` over `time`.
/// Returns `(imf, iterations_used)`.
fn sift_one_imf(
  time : Array[Double],
  residue : Array[Double],
  config : EmdConfig,
) -> Result[(Array[Double], Int32), PyEmdError] {
  let n = residue.length()
  let mut h = residue.copy()
  let mut s_streak = 0
  let mut prev_n_ext = -1
  let mut prev_n_zc = -1
  let mut iters = 0

  while iters < config.max_iteration {
    let ext = find_extrema(h)
    if !has_enough_extrema(ext) {
      break
    }
    let (upper, lower) = match compute_envelopes(time, h, ext, config) {
      Err(e) => return Err(e)
      Ok(pair) => pair
    }

    let next_h = Array::makei(n, fn(i) { h[i] - 0.5 * (upper[i] + lower[i]) })
    iters = iters + 1

    // Fixed iteration count mode (PyEMD FIXE)
    if config.fixe > 0 {
      h = next_h
      if iters >= config.fixe {
        break
      }
      continue
    }

    let next_ext = find_extrema(next_h)
    if !has_enough_extrema(next_ext) {
      h = next_h
      break
    }

    // S-number mode (Huang 2003 / PyEMD FIXE_H)
    if config.s_number > 0 {
      let n_ext = next_ext.max_indices.length() + next_ext.min_indices.length()
      let n_zc = next_ext.zero_crossings.length()
      if abs_int(n_ext - n_zc) <= 1 {
        if n_ext == prev_n_ext && n_zc == prev_n_zc {
          s_streak = s_streak + 1
        } else {
          s_streak = 1
          prev_n_ext = n_ext
          prev_n_zc = n_zc
        }
      } else {
        s_streak = 0
        prev_n_ext = -1
        prev_n_zc = -1
      }
      h = next_h
      if s_streak >= config.s_number {
        break
      }
      continue
    }

    // Rilling (2003) envelope ratio stopping criterion
    if config.use_rilling {
      let stop = check_rilling_stop(upper, lower, ext, config)
      h = next_h
      if stop {
        break
      }
      continue
    }

    // Default PyEMD Cauchy/SD + scaled variance + proto-IMF criterion
    let stop = check_pyemd_stop(h, next_h, upper, lower, next_ext, config)
    h = next_h
    if stop {
      break
    }
  }

  Ok((h, iters))
}

///|
/// Build a human-readable configuration summary string for audit metadata.
fn format_emd_config_summary(config : EmdConfig) -> String {
  let stop_mode = if config.fixe > 0 {
    "fixe=" + config.fixe.to_string()
  } else if config.s_number > 0 {
    "s_number=" + config.s_number.to_string()
  } else if config.use_rilling {
    "rilling"
  } else {
    "pyemd_cauchy"
  }
  "spline=" +
  config.spline_kind.as_str() +
  ",stop=" +
  stop_mode +
  ",nbsym=" +
  config.nbsym.to_string() +
  ",extrema=" +
  config.extrema_detection
}

///|
/// Standard Empirical Mode Decomposition (`EMD`) returning Intrinsic Mode Functions (`imfs`)
/// and monotonic `residue` satisfying exact additive reconstruction `sum(imfs) + residue == signal`.
pub fn emd(
  signal : Array[Double],
  time~ : Array[Double]? = None,
  config~ : EmdConfig = EmdConfig::default(),
) -> Result[DecomposeResult, PyEmdError] {
  match config.validate() {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let t = match validate_signal_and_time(signal, time) {
    Err(e) => return Err(e)
    Ok(valid_t) => valid_t
  }

  let n = signal.length()
  let residue = signal.copy()
  let orig_range = array_range(signal)
  let orig_power = array_energy(signal)
  let imfs : Array[Array[Double]] = []
  let sift_iterations : Array[Int32] = []

  // Constant or near-zero signal has zero oscillatory IMFs
  if orig_range < 1.0e-15 || orig_power < 1.0e-30 {
    return Ok({
      algorithm: Emd,
      time: t,
      signal: signal.copy(),
      imfs,
      residue,
      sift_iterations,
      config_summary: format_emd_config_summary(config),
    })
  }

  let max_imf_limit = if config.max_imf > 0 { config.max_imf } else { 64 }

  while imfs.length() < max_imf_limit {
    let ext = find_extrema(residue)
    if !has_enough_extrema(ext) {
      break
    }

    // Scale-invariant relative range & power termination on residue (after at least 1 IMF)
    if !imfs.is_empty() {
      let res_range = array_range(residue)
      let res_power = array_energy(residue)
      if res_range / orig_range < config.range_thr {
        break
      }
      if res_power / orig_power < config.total_power_thr {
        // Only stop if mean-removed power is also negligible (preserves DC-offset signals)
        let r_mean = array_mean(residue)
        let mut ac_power = 0.0
        for v in residue {
          let d = v - r_mean
          ac_power = ac_power + d * d
        }
        if ac_power / orig_power < config.total_power_thr {
          break
        }
      }
    }

    let (imf, iters) = match sift_one_imf(t, residue, config) {
      Err(e) => return Err(e)
      Ok(pair) => pair
    }

    // Guard against degenerate zero-energy IMF loop
    if array_energy(imf) < 1.0e-30 * orig_power {
      break
    }

    for i in 0..<n {
      residue[i] = residue[i] - imf[i]
    }
    imfs.push(imf)
    sift_iterations.push(iters)
  }

  Ok({
    algorithm: Emd,
    time: t,
    signal: signal.copy(),
    imfs,
    residue,
    sift_iterations,
    config_summary: format_emd_config_summary(config),
  })
}
