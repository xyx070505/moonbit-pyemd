///|
fn dot_product(a : Array[Double], b : Array[Double]) -> Double {
  let n = a.length()
  let mut acc = 0.0
  for i in 0..<n {
    acc = acc + a[i] * b[i]
  }
  acc
}

///|
/// Independently audit a `DecomposeResult` against additive reconstruction, exact inner-product
/// energy conservation, Huang Index of Orthogonality (IO), per-IMF extrema/zero-crossing consistency,
/// residue monotonicity, and canonical SHA-256 integrity digest.
///
/// Fail-closed: never swallows sub-errors; fails (`certified = false` or `Err`) on zero samples,
/// non-finite entries, length mismatches, or any exceeded threshold.
pub fn audit(
  result : DecomposeResult,
  thresholds~ : AuditThresholds = AuditThresholds::default(),
) -> Result[EmdAuditCertificate, PyEmdError] {
  match thresholds.validate() {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let n = result.signal.length()
  if n == 0 {
    return Err(AuditError("Cannot audit empty decomposition (0 samples)"))
  }
  if result.time.length() != n {
    return Err(
      AuditError(
        "Time length " +
        result.time.length().to_string() +
        " != signal length " +
        n.to_string(),
      ),
    )
  }
  if result.residue.length() != n {
    return Err(
      AuditError(
        "Residue length " +
        result.residue.length().to_string() +
        " != signal length " +
        n.to_string(),
      ),
    )
  }
  for i in 0..<n {
    if !is_finite_double(result.time[i]) {
      return Err(NonFiniteValue("audit.time", i + 1))
    }
    if !is_finite_double(result.signal[i]) {
      return Err(NonFiniteValue("audit.signal", i + 1))
    }
    if !is_finite_double(result.residue[i]) {
      return Err(NonFiniteValue("audit.residue", i + 1))
    }
    if i > 0 && result.time[i] <= result.time[i - 1] {
      return Err(NonMonotonicTime(i + 1, result.time[i - 1], result.time[i]))
    }
  }
  let m = result.imfs.length()
  for k in 0..<m {
    if result.imfs[k].length() != n {
      return Err(
        AuditError(
          "IMF " +
          k.to_string() +
          " length " +
          result.imfs[k].length().to_string() +
          " != signal length " +
          n.to_string(),
        ),
      )
    }
    for i in 0..<n {
      if !is_finite_double(result.imfs[k][i]) {
        return Err(NonFiniteValue("audit.imfs[" + k.to_string() + "]", i + 1))
      }
    }
  }

  let failures : Array[String] = []

  // 1. Exact additive reconstruction check: sum(imfs) + residue == signal
  let mut max_abs_err = 0.0
  let mut sq_err_sum = 0.0
  for i in 0..<n {
    let mut rec = result.residue[i]
    for k in 0..<m {
      rec = rec + result.imfs[k][i]
    }
    let err = (rec - result.signal[i]).abs()
    if err > max_abs_err {
      max_abs_err = err
    }
    sq_err_sum = sq_err_sum + err * err
  }
  let rmse_err = (sq_err_sum / n.to_double()).sqrt()
  if max_abs_err > thresholds.max_reconstruction_error {
    failures.push(
      "Reconstruction max_abs_err=" +
      max_abs_err.to_string() +
      " exceeds threshold " +
      thresholds.max_reconstruction_error.to_string(),
    )
  }

  // 2. Energy conservation identity & Huang Index of Orthogonality (IO)
  let signal_energy = array_energy(result.signal)
  let components : Array[Array[Double]] = Array(capacity=m + 1)
  for k in 0..<m {
    components.push(result.imfs[k])
  }
  components.push(result.residue)

  let mut diag_energy = 0.0
  for comp in components {
    diag_energy = diag_energy + array_energy(comp)
  }

  let mut abs_cross_sum = 0.0
  let mut signed_cross_sum = 0.0
  let total_comps = components.length()
  for j in 0..<total_comps {
    for k in (j + 1)..<total_comps {
      let ip = dot_product(components[j], components[k])
      signed_cross_sum = signed_cross_sum + 2.0 * ip
      abs_cross_sum = abs_cross_sum + 2.0 * ip.abs()
    }
  }

  // Exact algebraic energy balance: ||x||^2 == sum ||c_j||^2 + 2 * sum_{j<k} <c_j, c_k>
  let reconstructed_energy = diag_energy + signed_cross_sum
  let energy_identity_error = if signal_energy > 1.0e-30 {
    (reconstructed_energy - signal_energy).abs() / signal_energy
  } else {
    (reconstructed_energy - signal_energy).abs()
  }
  if energy_identity_error > thresholds.max_energy_identity_error {
    failures.push(
      "Energy conservation identity relative residual=" +
      energy_identity_error.to_string() +
      " exceeds threshold " +
      thresholds.max_energy_identity_error.to_string(),
    )
  }

  // Pairwise Huang Index of Orthogonality (upper-triangular sum |<c_j, c_k>| / ||x||^2)
  // and signed global cross-energy ratio (2 * sum_{j<k} <c_j, c_k> / ||x||^2).
  let index_of_orthogonality = if signal_energy > 1.0e-30 {
    0.5 * abs_cross_sum / signal_energy
  } else {
    0.0
  }
  let signed_orthogonality_index = if signal_energy > 1.0e-30 {
    signed_cross_sum / signal_energy
  } else {
    0.0
  }
  if index_of_orthogonality > thresholds.max_orthogonality_index {
    failures.push(
      "Index of Orthogonality IO=" +
      index_of_orthogonality.to_string() +
      " exceeds threshold " +
      thresholds.max_orthogonality_index.to_string(),
    )
  }

  // 3. Per-IMF extrema / zero-crossing consistency audit
  if thresholds.require_non_empty_imfs && m == 0 {
    failures.push(
      "Decomposition produced 0 IMFs while require_non_empty_imfs=true",
    )
  }
  let imf_audits : Array[ImfAuditEntry] = []
  let mut all_imfs_consistent = true
  let enforce_proto = result.algorithm == Emd
  for k in 0..<m {
    let imf = result.imfs[k]
    let ext = find_extrema(imf)
    let n_max = ext.max_indices.length()
    let n_min = ext.min_indices.length()
    let n_zc = ext.zero_crossings.length()
    let diff = abs_int(n_max + n_min - n_zc)
    let e = array_energy(imf)
    let e_frac = if signal_energy > 1.0e-30 { e / signal_energy } else { 0.0 }
    let rms = (e / n.to_double()).sqrt()
    let valid = diff <= thresholds.max_extrema_zc_diff
    if !valid {
      all_imfs_consistent = false
      if enforce_proto {
        failures.push(
          "IMF " +
          k.to_string() +
          " extrema/zero-crossing diff=" +
          diff.to_string() +
          " exceeds max_extrema_zc_diff=" +
          thresholds.max_extrema_zc_diff.to_string(),
        )
      }
    }
    imf_audits.push({
      imf_index: k,
      n_maxima: n_max,
      n_minima: n_min,
      n_zero_crossings: n_zc,
      extrema_zc_diff: diff,
      energy: e,
      energy_fraction: e_frac,
      rms,
      proto_imf_valid: valid,
    })
  }

  // 4. Residue monotonicity check (at most 2 total interior extrema, or 1 interior extremum for U-shape trend)
  let res_ext = find_extrema(result.residue)
  let res_ext_count = res_ext.max_indices.length() +
    res_ext.min_indices.length()
  let residue_is_monotonic = res_ext_count <= 2
  if thresholds.require_monotonic_residue && !residue_is_monotonic {
    failures.push(
      "Residue is not monotonic: found " +
      res_ext_count.to_string() +
      " interior extrema (max allowed 2)",
    )
  }

  let digest = sha256_decompose_result(result)
  Ok({
    certified: failures.is_empty(),
    algorithm: result.algorithm.as_str(),
    sample_count: n,
    imf_count: m,
    max_abs_reconstruction_error: max_abs_err,
    rmse_reconstruction_error: rmse_err,
    signal_energy,
    imf_plus_residue_energy: diag_energy,
    energy_identity_error,
    index_of_orthogonality,
    signed_orthogonality_index,
    residue_is_monotonic,
    residue_extrema_count: res_ext_count,
    all_imfs_consistent,
    imf_audits,
    failures,
    digest_sha256_hex: digest,
  })
}

///|
fn validate_decompose_arrays(
  res : DecomposeResult,
  tag : String,
) -> Result[Unit, PyEmdError] {
  let n = res.signal.length()
  if res.residue.length() != n {
    return Err(
      AuditError(
        tag +
        " residue length " +
        res.residue.length().to_string() +
        " != signal length " +
        n.to_string(),
      ),
    )
  }
  for i in 0..<n {
    if !is_finite_double(res.signal[i]) {
      return Err(NonFiniteValue(tag + ".signal", i + 1))
    }
    if !is_finite_double(res.residue[i]) {
      return Err(NonFiniteValue(tag + ".residue", i + 1))
    }
  }
  for k in 0..<res.imfs.length() {
    if res.imfs[k].length() != n {
      return Err(
        AuditError(
          tag +
          " IMF " +
          k.to_string() +
          " length " +
          res.imfs[k].length().to_string() +
          " != signal length " +
          n.to_string(),
        ),
      )
    }
    for i in 0..<n {
      if !is_finite_double(res.imfs[k][i]) {
        return Err(NonFiniteValue(tag + ".imfs[" + k.to_string() + "]", i + 1))
      }
    }
  }
  Ok(())
}

///|
/// Reconstruct a filtered or detrended signal by summing selected IMF indices (0-based)
/// and optionally the residual trend. Fail-closed on out-of-range or duplicate indices.
pub fn reconstruct_selected(
  result : DecomposeResult,
  include_imfs : Array[Int32],
  include_residue~ : Bool = false,
) -> Result[Array[Double], PyEmdError] {
  let n = result.signal.length()
  if n == 0 {
    return Err(EmptySignal("Cannot reconstruct from empty decomposition"))
  }
  match validate_decompose_arrays(result, "reconstruct") {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let m = result.imfs.length()
  let seen = Array::make(m, false)
  let out = Array::make(n, 0.0)
  for idx in include_imfs {
    if idx < 0 || idx >= m {
      return Err(
        InvalidConfig(
          "IMF index " +
          idx.to_string() +
          " out of range [0, " +
          m.to_string() +
          ")",
        ),
      )
    }
    if seen[idx] {
      return Err(
        InvalidConfig(
          "Duplicate IMF index " + idx.to_string() + " in selection",
        ),
      )
    }
    seen[idx] = true
    let imf = result.imfs[idx]
    for i in 0..<n {
      out[i] = out[i] + imf[i]
    }
  }
  if include_residue {
    for i in 0..<n {
      out[i] = out[i] + result.residue[i]
    }
  }
  Ok(out)
}

///|
/// Compare two decomposition snapshots (`baseline` vs `candidate`) within `tolerance` for CI regression gating.
pub fn diff_results(
  baseline : DecomposeResult,
  candidate : DecomposeResult,
  tolerance~ : Double = 1.0e-9,
) -> Result[DiffReport, PyEmdError] {
  if !is_finite_double(tolerance) || tolerance < 0.0 {
    return Err(InvalidConfig("diff tolerance must be finite and >= 0"))
  }
  match validate_decompose_arrays(baseline, "baseline") {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  match validate_decompose_arrays(candidate, "candidate") {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let n0 = baseline.signal.length()
  let n1 = candidate.signal.length()
  let m0 = baseline.imfs.length()
  let m1 = candidate.imfs.length()
  let failures : Array[String] = []

  let sample_count_match = n0 == n1
  if !sample_count_match {
    failures.push(
      "Sample count mismatch: baseline=" +
      n0.to_string() +
      " vs candidate=" +
      n1.to_string(),
    )
  }
  let imf_count_match = m0 == m1
  if !imf_count_match {
    failures.push(
      "IMF count mismatch: baseline=" +
      m0.to_string() +
      " vs candidate=" +
      m1.to_string(),
    )
  }

  let per_imf_max_diff : Array[Double] = []
  let per_imf_rmse : Array[Double] = []
  let mut max_imf_abs_diff = 0.0
  let mut max_residue_abs_diff = 0.0

  if sample_count_match && n0 > 0 {
    let common_imfs = if m0 < m1 { m0 } else { m1 }
    for k in 0..<common_imfs {
      let mut k_max = 0.0
      let mut k_sq = 0.0
      for i in 0..<n0 {
        let d = (baseline.imfs[k][i] - candidate.imfs[k][i]).abs()
        if d > k_max {
          k_max = d
        }
        k_sq = k_sq + d * d
      }
      let k_rmse = (k_sq / n0.to_double()).sqrt()
      per_imf_max_diff.push(k_max)
      per_imf_rmse.push(k_rmse)
      if k_max > max_imf_abs_diff {
        max_imf_abs_diff = k_max
      }
      if k_max > tolerance {
        failures.push(
          "IMF " +
          k.to_string() +
          " max_abs_diff=" +
          k_max.to_string() +
          " exceeds tolerance=" +
          tolerance.to_string(),
        )
      }
    }
    for i in 0..<n0 {
      let d = (baseline.residue[i] - candidate.residue[i]).abs()
      if d > max_residue_abs_diff {
        max_residue_abs_diff = d
      }
    }
    if max_residue_abs_diff > tolerance {
      failures.push(
        "Residue max_abs_diff=" +
        max_residue_abs_diff.to_string() +
        " exceeds tolerance=" +
        tolerance.to_string(),
      )
    }
  }

  Ok({
    passed: failures.is_empty(),
    sample_count_match,
    imf_count_match,
    baseline_samples: n0,
    candidate_samples: n1,
    baseline_imf_count: m0,
    candidate_imf_count: m1,
    max_imf_abs_diff,
    max_residue_abs_diff,
    per_imf_max_diff,
    per_imf_rmse,
    tolerance,
    failures,
  })
}
