///|
fn is_power_of_two(n : Int32) -> Bool {
  n > 0 && (n & (n - 1)) == 0
}

///|
fn next_power_of_two(n : Int32) -> Int32 {
  let mut p = 1
  while p < n {
    p = p << 1
  }
  p
}

///|
/// In-place iterative radix-2 Cooley-Tukey FFT (`inverse = false` for forward DFT,
/// `inverse = true` for unscaled inverse sum; caller divides by `n`).
fn fft_radix2_inplace(
  re : Array[Double],
  im : Array[Double],
  inverse : Bool,
) -> Unit {
  let n = re.length()
  if n <= 1 {
    return
  }

  // Bit-reversal permutation
  let mut j = 0
  for i in 1..<n {
    let mut bit = n >> 1
    while (j & bit) != 0 {
      j = j ^ bit
      bit = bit >> 1
    }
    j = j ^ bit
    if i < j {
      let tr = re[i]
      re[i] = re[j]
      re[j] = tr
      let ti = im[i]
      im[i] = im[j]
      im[j] = ti
    }
  }

  let sign = if inverse { 1.0 } else { -1.0 }
  let mut len = 2
  while len <= n {
    let half = len >> 1
    let ang = sign * 2.0 * @math.PI / len.to_double()
    let wlen_re = @math.cos(ang)
    let wlen_im = @math.sin(ang)
    let mut i = 0
    while i < n {
      let mut w_re = 1.0
      let mut w_im = 0.0
      for k in 0..<half {
        let u_re = re[i + k]
        let u_im = im[i + k]
        let vr = re[i + k + half]
        let vi = im[i + k + half]
        let v_re = vr * w_re - vi * w_im
        let v_im = vr * w_im + vi * w_re
        re[i + k] = u_re + v_re
        im[i + k] = u_im + v_im
        re[i + k + half] = u_re - v_re
        im[i + k + half] = u_im - v_im
        let next_w_re = w_re * wlen_re - w_im * wlen_im
        let next_w_im = w_re * wlen_im + w_im * wlen_re
        w_re = next_w_re
        w_im = next_w_im
      }
      i = i + len
    }
    len = len << 1
  }
}

///|
/// Arbitrary-length forward DFT via Radix-2 Cooley-Tukey (for powers of 2) or Bluestein Chirp-Z `O(N log N)`.
pub fn fft_complex(
  re : Array[Double],
  im : Array[Double],
) -> Result[(Array[Double], Array[Double]), PyEmdError] {
  let n = re.length()
  if im.length() != n {
    return Err(LengthMismatch(n, im.length()))
  }
  if n == 0 {
    return Ok(([], []))
  }
  if n == 1 {
    return Ok((re.copy(), im.copy()))
  }
  if is_power_of_two(n) {
    let out_re = re.copy()
    let out_im = im.copy()
    fft_radix2_inplace(out_re, out_im, false)
    return Ok((out_re, out_im))
  }

  // Bluestein's Chirp-Z FFT for arbitrary length N (exact to < 1e-12 for prime/odd/composite N)
  let m = next_power_of_two(2 * n - 1)
  let chirp_re = Array::make(n, 0.0)
  let chirp_im = Array::make(n, 0.0)
  let two_n = 2L * n.to_int64()
  let n_d = n.to_double()
  for k in 0..<n {
    let k64 = k.to_int64()
    let sq_mod = (k64 * k64 % two_n).to_double()
    let angle = @math.PI * sq_mod / n_d
    chirp_re[k] = @math.cos(angle)
    chirp_im[k] = @math.sin(angle)
  }

  let a_re = Array::make(m, 0.0)
  let a_im = Array::make(m, 0.0)
  for k in 0..<n {
    // a[k] = x[k] * exp(-i * pi * k^2 / N) = x[k] * conj(chirp[k])
    a_re[k] = re[k] * chirp_re[k] + im[k] * chirp_im[k]
    a_im[k] = im[k] * chirp_re[k] - re[k] * chirp_im[k]
  }

  let b_re = Array::make(m, 0.0)
  let b_im = Array::make(m, 0.0)
  b_re[0] = 1.0
  b_im[0] = 0.0
  for k in 1..<n {
    b_re[k] = chirp_re[k]
    b_im[k] = chirp_im[k]
    b_re[m - k] = chirp_re[k]
    b_im[m - k] = chirp_im[k]
  }

  fft_radix2_inplace(a_re, a_im, false)
  fft_radix2_inplace(b_re, b_im, false)
  for k in 0..<m {
    let cr = a_re[k] * b_re[k] - a_im[k] * b_im[k]
    let ci = a_re[k] * b_im[k] + a_im[k] * b_re[k]
    a_re[k] = cr
    a_im[k] = ci
  }
  fft_radix2_inplace(a_re, a_im, true)

  let inv_m = 1.0 / m.to_double()
  let out_re = Array::make(n, 0.0)
  let out_im = Array::make(n, 0.0)
  for k in 0..<n {
    let cr = a_re[k] * inv_m
    let ci = a_im[k] * inv_m
    // X[k] = c[k] * exp(-i * pi * k^2 / N) = c[k] * conj(chirp[k])
    out_re[k] = cr * chirp_re[k] + ci * chirp_im[k]
    out_im[k] = ci * chirp_re[k] - cr * chirp_im[k]
  }
  Ok((out_re, out_im))
}

///|
/// Arbitrary-length inverse DFT (scaled by `1 / N`), matching `scipy.fft.ifft`.
pub fn ifft_complex(
  re : Array[Double],
  im : Array[Double],
) -> Result[(Array[Double], Array[Double]), PyEmdError] {
  let n = re.length()
  if im.length() != n {
    return Err(LengthMismatch(n, im.length()))
  }
  if n == 0 {
    return Ok(([], []))
  }
  let conj_im = Array::makei(n, fn(i) { -im[i] })
  let (f_re, f_im) = match fft_complex(re, conj_im) {
    Err(e) => return Err(e)
    Ok(pair) => pair
  }
  let inv_n = 1.0 / n.to_double()
  let out_re = Array::makei(n, fn(i) { f_re[i] * inv_n })
  let out_im = Array::makei(n, fn(i) { -f_im[i] * inv_n })
  Ok((out_re, out_im))
}

///|
/// Compute the discrete-time complex analytic signal `z[n] = x[n] + i * H[x][n]` via FFT
/// using Marple (1999) spectral multiplier (matches `scipy.signal.hilbert` to `< 1e-11` for any length `N`).
pub fn hilbert_analytic(
  x : Array[Double],
) -> Result[(Array[Double], Array[Double]), PyEmdError] {
  let n = x.length()
  if n == 0 {
    return Err(EmptySignal("Cannot compute Hilbert transform of empty signal"))
  }
  for i in 0..<n {
    if !is_finite_double(x[i]) {
      return Err(NonFiniteValue("hilbert_input", i + 1))
    }
  }
  if n == 1 {
    return Ok((x.copy(), [0.0]))
  }
  let zeros = Array::make(n, 0.0)
  let (spec_re, spec_im) = match fft_complex(x, zeros) {
    Err(e) => return Err(e)
    Ok(pair) => pair
  }

  // Marple (1999) / scipy.signal.hilbert multiplier h[k]
  let h = Array::make(n, 0.0)
  h[0] = 1.0
  if n % 2 == 0 {
    let half = n / 2
    h[half] = 1.0
    for k in 1..<half {
      h[k] = 2.0
    }
  } else {
    let half = (n + 1) / 2
    for k in 1..<half {
      h[k] = 2.0
    }
  }

  for k in 0..<n {
    spec_re[k] = spec_re[k] * h[k]
    spec_im[k] = spec_im[k] * h[k]
  }
  ifft_complex(spec_re, spec_im)
}

///|
/// Unwrap a phase sequence in radians by removing `2*pi` discontinuities (matches `numpy.unwrap`).
/// Non-finite inputs are passed through safely without risking an infinite wrap loop.
pub fn unwrap_phase(wrapped : Array[Double]) -> Array[Double] {
  let n = wrapped.length()
  if n == 0 {
    return []
  }
  let out = Array::make(n, 0.0)
  out[0] = wrapped[0]
  let two_pi = 2.0 * @math.PI
  let mut offset = 0.0
  for i in 1..<n {
    if !is_finite_double(wrapped[i]) || !is_finite_double(wrapped[i - 1]) {
      out[i] = wrapped[i]
      continue
    }
    let mut diff = wrapped[i] - wrapped[i - 1]
    while diff > @math.PI {
      offset = offset - two_pi
      diff = diff - two_pi
    }
    while diff < -@math.PI {
      offset = offset + two_pi
      diff = diff + two_pi
    }
    out[i] = wrapped[i] + offset
  }
  out
}

///|
/// Compute instantaneous frequency `f(t) = (1 / 2*pi) * d(phase)/dt` in Hz using second-order
/// central finite differences in the interior and one-sided differences at boundaries (`numpy.gradient`).
pub fn instantaneous_frequency(
  phase_unwrapped : Array[Double],
  time : Array[Double],
) -> Result[Array[Double], PyEmdError] {
  let n = phase_unwrapped.length()
  if time.length() != n {
    return Err(LengthMismatch(time.length(), n))
  }
  if n < 2 {
    return Err(InsufficientSamples(n, 2))
  }
  let inv_two_pi = 1.0 / (2.0 * @math.PI)
  let freq = Array::make(n, 0.0)
  // Forward difference at index 0
  let dt0 = time[1] - time[0]
  if dt0 <= 0.0 {
    return Err(NonMonotonicTime(2, time[0], time[1]))
  }
  freq[0] = (phase_unwrapped[1] - phase_unwrapped[0]) / dt0 * inv_two_pi

  // Non-uniform second-order Lagrange derivative in interior (matches numpy.gradient(y, x))
  for i in 1..<(n - 1) {
    let hs = time[i] - time[i - 1]
    let hd = time[i + 1] - time[i]
    if hs <= 0.0 {
      return Err(NonMonotonicTime(i + 1, time[i - 1], time[i]))
    }
    if hd <= 0.0 {
      return Err(NonMonotonicTime(i + 2, time[i], time[i + 1]))
    }
    let deriv = (
        hs * hs * phase_unwrapped[i + 1] +
        (hd * hd - hs * hs) * phase_unwrapped[i] -
        hd * hd * phase_unwrapped[i - 1]
      ) /
      (hs * hd * (hs + hd))
    freq[i] = deriv * inv_two_pi
  }

  // Backward difference at index n - 1
  let dtn = time[n - 1] - time[n - 2]
  if dtn <= 0.0 {
    return Err(NonMonotonicTime(n, time[n - 2], time[n - 1]))
  }
  freq[n - 1] = (phase_unwrapped[n - 1] - phase_unwrapped[n - 2]) /
    dtn *
    inv_two_pi
  Ok(freq)
}

///|
/// Estimate mean sample rate in Hz from a strictly increasing time array in seconds.
pub fn estimate_sample_rate(time : Array[Double]) -> Double {
  let n = time.length()
  if n < 2 {
    return 1.0
  }
  let span = time[n - 1] - time[0]
  if span <= 0.0 {
    return 1.0
  }
  (n - 1).to_double() / span
}

///|
/// Compute the single-sided Hilbert envelope demodulation amplitude spectrum `(freqs_hz, magnitudes)`
/// of a real signal (analytic envelope `|z(t)|` -> DC removal -> arbitrary-length FFT), matching
/// `np.fft.rfftfreq(n, 1/fs)` and `np.abs(np.fft.rfft(np.abs(scipy.signal.hilbert(x)) - mean))`.
pub fn envelope_spectrum(
  signal : Array[Double],
  sample_rate_hz~ : Double = 1.0,
) -> Result[(Array[Double], Array[Double]), PyEmdError] {
  let n = signal.length()
  if n < 2 {
    return Err(InsufficientSamples(n, 2))
  }
  if !is_finite_double(sample_rate_hz) || sample_rate_hz <= 0.0 {
    return Err(InvalidConfig("sample_rate_hz must be finite and > 0"))
  }
  let (ar, ai) = match hilbert_analytic(signal) {
    Err(e) => return Err(e)
    Ok(pair) => pair
  }
  let env = Array::makei(n, fn(i) { (ar[i] * ar[i] + ai[i] * ai[i]).sqrt() })
  let mut mean = 0.0
  for v in env {
    mean = mean + v
  }
  mean = mean / n.to_double()
  let env_ac = Array::makei(n, fn(i) { env[i] - mean })
  let zeros = Array::make(n, 0.0)
  let (fr, fi) = match fft_complex(env_ac, zeros) {
    Err(e) => return Err(e)
    Ok(pair) => pair
  }
  let n_bins = n / 2 + 1
  let df = sample_rate_hz / n.to_double()
  let freqs = Array::makei(n_bins, fn(k) { k.to_double() * df })
  let mags = Array::makei(n_bins, fn(k) {
    (fr[k] * fr[k] + fi[k] * fi[k]).sqrt()
  })
  Ok((freqs, mags))
}

///|
/// Compute the Hilbert-Huang Transform (`HHT`) for every IMF in a `DecomposeResult`, producing
/// instantaneous amplitude, unwrapped phase, instantaneous frequency, marginal Hilbert spectrum `h(f)`,
/// and binned 2D time-frequency energy matrix `H(f, t)`.
pub fn hilbert_huang_transform(
  result : DecomposeResult,
  n_freq_bins~ : Int32 = 64,
  n_time_bins~ : Int32 = 64,
  max_freq_hz~ : Double = 0.0,
) -> Result[HilbertSpectrum, PyEmdError] {
  let n = result.time.length()
  if n < 2 {
    return Err(InsufficientSamples(n, 2))
  }
  for i in 0..<n {
    if !is_finite_double(result.time[i]) {
      return Err(NonFiniteValue("hht.time", i + 1))
    }
    if i > 0 && result.time[i] <= result.time[i - 1] {
      return Err(NonMonotonicTime(i + 1, result.time[i - 1], result.time[i]))
    }
  }
  for k in 0..<result.imfs.length() {
    if result.imfs[k].length() != n {
      return Err(LengthMismatch(result.imfs[k].length(), n))
    }
  }
  if n_freq_bins < 4 || n_freq_bins > 2048 {
    return Err(InvalidConfig("n_freq_bins must be in [4, 2048]"))
  }
  if n_time_bins < 4 || n_time_bins > 2048 {
    return Err(InvalidConfig("n_time_bins must be in [4, 2048]"))
  }
  if !is_finite_double(max_freq_hz) || max_freq_hz < 0.0 {
    return Err(InvalidConfig("max_freq_hz must be finite and >= 0"))
  }

  let fs = estimate_sample_rate(result.time)
  let nyquist = 0.5 * fs
  let f_max = if max_freq_hz > 0.0 { max_freq_hz } else { nyquist }

  let modes : Array[HilbertMode] = []
  for k in 0..<result.imfs.length() {
    let imf = result.imfs[k]
    let (ar, ai) = match hilbert_analytic(imf) {
      Err(e) => return Err(e)
      Ok(pair) => pair
    }
    let amp = Array::makei(n, fn(i) { (ar[i] * ar[i] + ai[i] * ai[i]).sqrt() })
    let wrapped = Array::makei(n, fn(i) { @math.atan2(ai[i], ar[i]) })
    let unwrapped = unwrap_phase(wrapped)
    let inst_f = match instantaneous_frequency(unwrapped, result.time) {
      Err(e) => return Err(e)
      Ok(f) => f
    }

    // Energy-weighted mean instantaneous frequency (excluding 1 boundary sample on each side if n >= 6)
    let lo = if n >= 6 { 1 } else { 0 }
    let hi = if n >= 6 { n - 1 } else { n }
    let mut w_sum = 0.0
    let mut f_sum = 0.0
    let mut energy = 0.0
    for i in 0..<n {
      let a2 = amp[i] * amp[i]
      energy = energy + imf[i] * imf[i]
      if i >= lo && i < hi && inst_f[i] >= 0.0 && inst_f[i] <= nyquist {
        w_sum = w_sum + a2
        f_sum = f_sum + a2 * inst_f[i]
      }
    }
    let mean_freq_hz = if w_sum > 1.0e-30 { f_sum / w_sum } else { 0.0 }
    modes.push({
      imf_index: k,
      analytic_real: ar,
      analytic_imag: ai,
      amplitude: amp,
      phase_wrapped: wrapped,
      phase_unwrapped: unwrapped,
      instantaneous_freq_hz: inst_f,
      mean_freq_hz,
      energy,
    })
  }

  let df = f_max / n_freq_bins.to_double()
  let freq_bins_hz = Array::makei(n_freq_bins, fn(b) {
    (b.to_double() + 0.5) * df
  })
  let t0 = result.time[0]
  let t_span = result.time[n - 1] - t0
  let dt_bin = if t_span > 0.0 { t_span / n_time_bins.to_double() } else { 1.0 }
  let time_bin_centers = Array::makei(n_time_bins, fn(tb) {
    t0 + (tb.to_double() + 0.5) * dt_bin
  })

  let marginal = Array::make(n_freq_bins, 0.0)
  let matrix = Array::makei(n_freq_bins, fn(_) { Array::make(n_time_bins, 0.0) })
  // Exact local trapezoidal time-step weights (handles both uniform and non-uniform sampling)
  let dt_weights = Array::makei(n, fn(i) {
    if i == 0 {
      0.5 * (result.time[1] - result.time[0])
    } else if i == n - 1 {
      0.5 * (result.time[n - 1] - result.time[n - 2])
    } else {
      0.5 * (result.time[i + 1] - result.time[i - 1])
    }
  })

  for mode in modes {
    for i in 0..<n {
      let f = mode.instantaneous_freq_hz[i]
      if f >= 0.0 && f <= f_max {
        let mut fb = (f / df).to_int()
        if fb >= n_freq_bins {
          fb = n_freq_bins - 1
        }
        if fb < 0 {
          fb = 0
        }
        let mut tb = ((result.time[i] - t0) / dt_bin).to_int()
        if tb >= n_time_bins {
          tb = n_time_bins - 1
        }
        if tb < 0 {
          tb = 0
        }
        let power = mode.amplitude[i] * mode.amplitude[i]
        marginal[fb] = marginal[fb] + power * dt_weights[i]
        matrix[fb][tb] = matrix[fb][tb] + power
      }
    }
  }

  Ok({
    time: result.time.copy(),
    sample_rate_hz: fs,
    modes,
    freq_bins_hz,
    marginal_spectrum: marginal,
    time_bin_centers,
    time_freq_matrix: matrix,
    max_freq_hz: f_max,
  })
}
