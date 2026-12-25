///|
/// Ensemble Empirical Mode Decomposition (`EEMD`, Wu & Huang 2009 / PyEMD) with deterministic
/// SplitMix64 + Box-Muller Gaussian white noise ensuring 100% cross-backend reproducibility.
pub fn eemd(
  signal : Array[Double],
  time~ : Array[Double]? = None,
  config~ : EemdConfig = EemdConfig::default(),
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
  let sig_std = array_std(signal)
  let summary = "trials=" +
    config.trials.to_string() +
    ",noise_width=" +
    config.noise_width.to_string() +
    ",seed=" +
    config.seed.to_string() +
    "," +
    format_emd_config_summary(config.emd)

  if sig_std < 1.0e-15 {
    return Ok({
      algorithm: Eemd,
      time: t,
      signal: signal.copy(),
      imfs: [],
      residue: signal.copy(),
      sift_iterations: [],
      config_summary: summary,
    })
  }

  // Zero noise width degenerates directly to standard EMD
  if config.noise_width == 0.0 {
    let base = match emd(signal, time=Some(t), config=config.emd) {
      Err(e) => return Err(e)
      Ok(r) => r
    }
    return Ok({ ..base, algorithm: Eemd, config_summary: summary, })
  }

  let rng = SplitMix64::new(config.seed)
  let noise_amp = config.noise_width * sig_std
  let accum_imfs : Array[Array[Double]] = []
  let accum_iters : Array[Int32] = []
  let trials_f = config.trials.to_double()

  for _trial in 0..<config.trials {
    let perturbed = Array::makei(n, fn(i) {
      signal[i] + noise_amp * rng.next_gaussian()
    })
    let res = match emd(perturbed, time=Some(t), config=config.emd) {
      Err(e) => return Err(e)
      Ok(r) => r
    }
    let m = res.imfs.length()
    while accum_imfs.length() < m {
      accum_imfs.push(Array::make(n, 0.0))
      accum_iters.push(0)
    }
    for k in 0..<m {
      let src = res.imfs[k]
      let dst = accum_imfs[k]
      for i in 0..<n {
        dst[i] = dst[i] + src[i]
      }
      accum_iters[k] = accum_iters[k] + res.sift_iterations[k]
    }
  }

  // Ensemble average IMFs and filter negligible trailing modes
  let imfs : Array[Array[Double]] = []
  let sift_iterations : Array[Int32] = []
  let orig_power = array_energy(signal)
  let max_imf_limit = if config.emd.max_imf > 0 {
    config.emd.max_imf
  } else {
    accum_imfs.length()
  }

  for k in 0..<accum_imfs.length() {
    if imfs.length() >= max_imf_limit {
      break
    }
    let avg = Array::makei(n, fn(i) { accum_imfs[k][i] / trials_f })
    if array_energy(avg) > 1.0e-24 * orig_power {
      imfs.push(avg)
      sift_iterations.push(accum_iters[k] / config.trials)
    }
  }

  // Compute exact additive reconstruction residue: residue = signal - sum(imfs)
  let residue = signal.copy()
  for imf in imfs {
    for i in 0..<n {
      residue[i] = residue[i] - imf[i]
    }
  }

  Ok({
    algorithm: Eemd,
    time: t,
    signal: signal.copy(),
    imfs,
    residue,
    sift_iterations,
    config_summary: summary,
  })
}

///|
/// Complete Ensemble Empirical Mode Decomposition with Adaptive Noise (`CEEMDAN`, Torres et al. 2011 / PyEMD).
/// Pre-decomposes white noise realizations into modes `E_k(w^(j))` and extracts noise-assisted adaptive
/// modes sequentially, guaranteeing exact additive reconstruction `sum(imfs) + residue == signal`.
pub fn ceemdan(
  signal : Array[Double],
  time~ : Array[Double]? = None,
  config~ : CeemdanConfig = CeemdanConfig::default(),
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
  let sig_std = array_std(signal)
  let summary = "trials=" +
    config.trials.to_string() +
    ",epsilon=" +
    config.epsilon.to_string() +
    ",seed=" +
    config.seed.to_string() +
    "," +
    format_emd_config_summary(config.emd)

  if sig_std < 1.0e-15 {
    return Ok({
      algorithm: Ceemdan,
      time: t,
      signal: signal.copy(),
      imfs: [],
      residue: signal.copy(),
      sift_iterations: [],
      config_summary: summary,
    })
  }

  if config.epsilon == 0.0 {
    let base = match emd(signal, time=Some(t), config=config.emd) {
      Err(e) => return Err(e)
      Ok(r) => r
    }
    return Ok({ ..base, algorithm: Ceemdan, config_summary: summary, })
  }

  let rng = SplitMix64::new(config.seed)
  let trials = config.trials
  let trials_f = trials.to_double()
  let one_imf_cfg = { ..config.emd, max_imf: 1, }

  // 1. Pre-generate deterministic white noise realizations and pre-compute their EMD modes E_k(w^(j))
  let noises : Array[Array[Double]] = []
  let noise_imfs : Array[Array[Array[Double]]] = []
  for _j in 0..<trials {
    let w = rng.gaussian_array(n)
    // Normalize each noise realization to exact unit std for stable adaptive scaling
    let w_std = array_std(w)
    if w_std > 1.0e-15 {
      for i in 0..<n {
        w[i] = w[i] / w_std
      }
    }
    let w_dec = match emd(w, time=Some(t), config=config.emd) {
      Err(e) => return Err(e)
      Ok(r) => r
    }
    noises.push(w)
    noise_imfs.push(w_dec.imfs)
  }

  let imfs : Array[Array[Double]] = []
  let sift_iterations : Array[Int32] = []
  let residue = signal.copy()
  let orig_range = array_range(signal)
  let orig_power = array_energy(signal)
  let max_imf_limit = if config.emd.max_imf > 0 {
    config.emd.max_imf
  } else {
    64
  }

  // 2. Stage 1: First CEEMDAN mode IMF_1 = mean_j E_1(signal + eps_0 * w^(j))
  let init_ext = find_extrema(residue)
  if !has_enough_extrema(init_ext) {
    return Ok({
      algorithm: Ceemdan,
      time: t,
      signal: signal.copy(),
      imfs,
      residue,
      sift_iterations,
      config_summary: summary,
    })
  }

  let eps0 = config.epsilon * sig_std
  let imf1 = Array::make(n, 0.0)
  let mut iter1_sum = 0
  for j in 0..<trials {
    let w = noises[j]
    let perturbed = Array::makei(n, fn(i) { residue[i] + eps0 * w[i] })
    let dec = match emd(perturbed, time=Some(t), config=one_imf_cfg) {
      Err(e) => return Err(e)
      Ok(r) => r
    }
    if !dec.imfs.is_empty() {
      let c1 = dec.imfs[0]
      for i in 0..<n {
        imf1[i] = imf1[i] + c1[i]
      }
      iter1_sum = iter1_sum + dec.sift_iterations[0]
    }
  }
  for i in 0..<n {
    imf1[i] = imf1[i] / trials_f
    residue[i] = residue[i] - imf1[i]
  }
  imfs.push(imf1)
  sift_iterations.push(iter1_sum / trials)

  // 3. Stage k >= 2: IMF_k = mean_j E_1(r_{k-1} + eps_{k-1} * E_{k-1}(w^(j)))
  let mut stage = 1
  while imfs.length() < max_imf_limit {
    let ext = find_extrema(residue)
    if !has_enough_extrema(ext) {
      break
    }
    let res_range = array_range(residue)
    if res_range / orig_range < config.emd.range_thr {
      break
    }
    let res_std = array_std(residue)
    if res_std < 1.0e-15 {
      break
    }

    let eps_k = config.epsilon * res_std
    let imf_k = Array::make(n, 0.0)
    let mut iter_sum = 0
    let mut active_trials = 0

    for j in 0..<trials {
      let modes_j = noise_imfs[j]
      let perturbed = if stage - 1 < modes_j.length() {
        let nm = modes_j[stage - 1]
        let nm_std = array_std(nm)
        let scale = if nm_std > 1.0e-15 { eps_k / nm_std } else { 0.0 }
        Array::makei(n, fn(i) { residue[i] + scale * nm[i] })
      } else {
        residue.copy()
      }
      let dec = match emd(perturbed, time=Some(t), config=one_imf_cfg) {
        Err(e) => return Err(e)
        Ok(r) => r
      }
      if !dec.imfs.is_empty() {
        let c = dec.imfs[0]
        for i in 0..<n {
          imf_k[i] = imf_k[i] + c[i]
        }
        iter_sum = iter_sum + dec.sift_iterations[0]
        active_trials = active_trials + 1
      }
    }

    if active_trials == 0 {
      break
    }
    let denom = active_trials.to_double()
    for i in 0..<n {
      imf_k[i] = imf_k[i] / denom
    }
    if array_energy(imf_k) < 1.0e-28 * orig_power {
      break
    }
    for i in 0..<n {
      residue[i] = residue[i] - imf_k[i]
    }
    imfs.push(imf_k)
    sift_iterations.push(iter_sum / active_trials)
    stage = stage + 1
  }

  Ok({
    algorithm: Ceemdan,
    time: t,
    signal: signal.copy(),
    imfs,
    residue,
    sift_iterations,
    config_summary: summary,
  })
}
