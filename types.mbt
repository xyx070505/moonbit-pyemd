///|
/// Minimum sample count required for Empirical Mode Decomposition and Hilbert-Huang analysis.
pub const PYEMD_MIN_SAMPLES : Int32 = 4

///|
/// Default deterministic SplitMix64 PRNG seed shared across JS, Wasm-GC, and Native backends.
pub const PYEMD_DEFAULT_SEED : UInt64 = 0x9E3779B97F4A7C15UL

///|
/// Structured fail-closed error diagnostics with 1-based line or sample indices where applicable.
#derive(Debug, Eq, ToJson)
pub(all) enum PyEmdError {
  /// Input signal is empty.
  EmptySignal(String)
  /// Input signal has fewer samples than required. Fields: `(actual, min_required)`.
  InsufficientSamples(Int32, Int32)
  /// Time axis length disagrees with signal sample length. Fields: `(time_len, signal_len)`.
  LengthMismatch(Int32, Int32)
  /// Non-finite IEEE-754 floating-point value (`NaN` or `±Inf`). Fields: `(field, index_1based)`.
  NonFiniteValue(String, Int32)
  /// Time axis is not strictly increasing. Fields: `(index_1based, prev_t, curr_t)`.
  NonMonotonicTime(Int32, Double, Double)
  /// Configuration or parameter value violates domain constraints.
  InvalidConfig(String)
  /// Fail-closed CSV/TSV/JSON parser diagnostic. Fields: `(line_1based, message)`.
  ParseError(Int32, String)
  /// Unknown built-in benchmark signal name.
  UnknownSignalName(String)
  /// Visualization or report rendering error.
  RenderError(String)
  /// Audit input validation error.
  AuditError(String)
}

///|
/// Envelope spline interpolation method.
#derive(Debug, Eq, ToJson)
pub(all) enum SplineKind {
  /// C² cubic spline with not-a-knot boundary conditions (matches SciPy `CubicSpline` & PyEMD `cubic`).
  NotAKnot
  /// C² natural cubic spline with zero second derivative at boundaries (`S''(x_0) = S''(x_{n-1}) = 0`).
  Natural
  /// C¹ Akima 1D piecewise cubic interpolation (matches SciPy `Akima1DInterpolator`, suppresses overshoot).
  Akima
  /// Piecewise linear envelope interpolation (matches PyEMD `linear`).
  PiecewiseLinear
}

///|
/// Boundary extrema extension strategy used to prevent spline endpoint divergence.
#derive(Debug, Eq, ToJson)
pub(all) enum ExtremaBoundary {
  /// Rilling (2003) / PyEMD mirror reflection of interior extrema around adaptive boundary pivot.
  Mirror
  /// Symmetric endpoint reflection strictly about `t[0]` and `t[n-1]`.
  Symmetric
  /// Direct endpoint clamping using signal boundary values without mirror reflection.
  Clamped
}

///|
/// Decomposition algorithm selector.
#derive(Debug, Eq, ToJson)
pub(all) enum DecomposeMethod {
  Emd
  Eemd
  Ceemdan
}

///|
/// Configuration for standard Empirical Mode Decomposition (`emd`), closely aligned with `laszukdawid/PyEMD`.
#derive(Debug, Eq, ToJson)
pub(all) struct EmdConfig {
  spline_kind : SplineKind
  boundary : ExtremaBoundary
  nbsym : Int32
  max_imf : Int32
  max_iteration : Int32
  std_thr : Double
  svar_thr : Double
  energy_ratio_thr : Double
  range_thr : Double
  total_power_thr : Double
  use_rilling : Bool
  rilling_theta1 : Double
  rilling_theta2 : Double
  rilling_alpha : Double
  s_number : Int32
  fixe : Int32
  extrema_detection : String
}

///|
/// Construct the default PyEMD-compatible `EmdConfig` (Not-a-Knot cubic spline, Rilling mirror boundary).
pub fn EmdConfig::default() -> EmdConfig {
  {
    spline_kind: NotAKnot,
    boundary: Mirror,
    nbsym: 2,
    max_imf: -1,
    max_iteration: 1000,
    std_thr: 0.2,
    svar_thr: 0.001,
    energy_ratio_thr: 0.2,
    range_thr: 0.001,
    total_power_thr: 0.005,
    use_rilling: false,
    rilling_theta1: 0.05,
    rilling_theta2: 0.5,
    rilling_alpha: 0.05,
    s_number: 0,
    fixe: 0,
    extrema_detection: "simple",
  }
}

///|
/// Construct an `EmdConfig` using Rilling (2003) `(theta1, theta2, alpha)` envelope-ratio stopping criterion.
pub fn EmdConfig::rilling(
  theta1~ : Double = 0.05,
  theta2~ : Double = 0.5,
  alpha~ : Double = 0.05,
  spline_kind~ : SplineKind = NotAKnot,
  max_imf~ : Int32 = -1,
) -> EmdConfig {
  let d = EmdConfig::default()
  {
    ..d,
    spline_kind,
    max_imf,
    use_rilling: true,
    rilling_theta1: theta1,
    rilling_theta2: theta2,
    rilling_alpha: alpha,
  }
}

///|
/// Construct an `EmdConfig` using Huang's S-number stopping criterion (consecutive stable proto-IMF iterations).
pub fn EmdConfig::with_s_number(
  s_number : Int32,
  spline_kind~ : SplineKind = NotAKnot,
  max_imf~ : Int32 = -1,
) -> EmdConfig {
  let d = EmdConfig::default()
  { ..d, spline_kind, max_imf, s_number, }
}

///|
/// Configuration for Ensemble EMD (`eemd`) with deterministic SplitMix64 + Box-Muller noise.
#derive(Debug, Eq, ToJson)
pub(all) struct EemdConfig {
  emd : EmdConfig
  trials : Int32
  noise_width : Double
  seed : UInt64
}

///|
/// Construct default `EemdConfig` (`trials = 100`, `noise_width = 0.05`, deterministic seed).
pub fn EemdConfig::default() -> EemdConfig {
  {
    emd: EmdConfig::default(),
    trials: 100,
    noise_width: 0.05,
    seed: PYEMD_DEFAULT_SEED,
  }
}

///|
/// Configuration for Complete Ensemble EMD with Adaptive Noise (`ceemdan`, Torres et al. 2011).
#derive(Debug, Eq, ToJson)
pub(all) struct CeemdanConfig {
  emd : EmdConfig
  trials : Int32
  epsilon : Double
  seed : UInt64
}

///|
/// Construct default `CeemdanConfig` (`trials = 100`, `epsilon = 0.005`, deterministic seed).
pub fn CeemdanConfig::default() -> CeemdanConfig {
  {
    emd: EmdConfig::default(),
    trials: 100,
    epsilon: 0.005,
    seed: PYEMD_DEFAULT_SEED,
  }
}

///|
/// Validated 1D time-series container with canonical time axis normalized to seconds.
#derive(Debug, Eq, ToJson)
pub(all) struct TimeSeries {
  time : Array[Double]
  values : Array[Double]
  time_unit : String
  sample_rate_hz : Double
  label : String
}

///|
/// Extrema and zero-crossing indices detected on a 1D sequence.
#derive(Debug, Eq, ToJson)
pub(all) struct ExtremaResult {
  max_indices : Array[Int32]
  min_indices : Array[Int32]
  zero_crossings : Array[Int32]
}

///|
/// Fitted piecewise cubic polynomial `a + b*(x - x_i) + c*(x - x_i)^2 + d*(x - x_i)^3` on each interval `[x_i, x_{i+1}]`.
#derive(Debug, Eq, ToJson)
pub(all) struct CubicSpline {
  kind : SplineKind
  knots_x : Array[Double]
  a : Array[Double]
  b : Array[Double]
  c : Array[Double]
  d : Array[Double]
}

///|
/// Result of EMD, EEMD, or CEEMDAN decomposition (`signal = sum(imfs) + residue`).
#derive(Debug, Eq, ToJson)
pub(all) struct DecomposeResult {
  algorithm : DecomposeMethod
  time : Array[Double]
  signal : Array[Double]
  imfs : Array[Array[Double]]
  residue : Array[Double]
  sift_iterations : Array[Int32]
  config_summary : String
}

///|
/// Instantaneous Hilbert analytic attributes of a single Intrinsic Mode Function (IMF).
#derive(Debug, Eq, ToJson)
pub(all) struct HilbertMode {
  imf_index : Int32
  analytic_real : Array[Double]
  analytic_imag : Array[Double]
  amplitude : Array[Double]
  phase_wrapped : Array[Double]
  phase_unwrapped : Array[Double]
  instantaneous_freq_hz : Array[Double]
  mean_freq_hz : Double
  energy : Double
}

///|
/// Complete Hilbert-Huang Transform time-frequency and marginal spectrum output.
#derive(Debug, Eq, ToJson)
pub(all) struct HilbertSpectrum {
  time : Array[Double]
  sample_rate_hz : Double
  modes : Array[HilbertMode]
  freq_bins_hz : Array[Double]
  marginal_spectrum : Array[Double]
  time_bin_centers : Array[Double]
  time_freq_matrix : Array[Array[Double]]
  max_freq_hz : Double
}

///|
/// Per-IMF diagnostic metrics computed independently during `audit()`.
#derive(Debug, Eq, ToJson)
pub(all) struct ImfAuditEntry {
  imf_index : Int32
  n_maxima : Int32
  n_minima : Int32
  n_zero_crossings : Int32
  extrema_zc_diff : Int32
  energy : Double
  energy_fraction : Double
  rms : Double
  proto_imf_valid : Bool
}

///|
/// Configurable fail-closed thresholds for `audit()`.
#derive(Debug, Eq, ToJson)
pub(all) struct AuditThresholds {
  max_reconstruction_error : Double
  max_energy_identity_error : Double
  max_orthogonality_index : Double
  max_extrema_zc_diff : Int32
  require_monotonic_residue : Bool
  require_non_empty_imfs : Bool
}

///|
/// Default strict audit thresholds (`max_reconstruction_error = 1e-11`, `max_orthogonality_index = 0.35`).
pub fn AuditThresholds::default() -> AuditThresholds {
  {
    max_reconstruction_error: 1.0e-11,
    max_energy_identity_error: 1.0e-10,
    max_orthogonality_index: 0.35,
    max_extrema_zc_diff: 2,
    require_monotonic_residue: true,
    require_non_empty_imfs: false,
  }
}

///|
/// Validate `AuditThresholds` fail-closed so NaN or negative gates can never bypass certification.
pub fn AuditThresholds::validate(
  self : AuditThresholds,
) -> Result[Unit, PyEmdError] {
  if !is_finite_double(self.max_reconstruction_error) ||
    self.max_reconstruction_error < 0.0 {
    return Err(
      InvalidConfig(
        "AuditThresholds.max_reconstruction_error must be finite and >= 0",
      ),
    )
  }
  if !is_finite_double(self.max_energy_identity_error) ||
    self.max_energy_identity_error < 0.0 {
    return Err(
      InvalidConfig(
        "AuditThresholds.max_energy_identity_error must be finite and >= 0",
      ),
    )
  }
  if !is_finite_double(self.max_orthogonality_index) ||
    self.max_orthogonality_index < 0.0 {
    return Err(
      InvalidConfig(
        "AuditThresholds.max_orthogonality_index must be finite and >= 0",
      ),
    )
  }
  if self.max_extrema_zc_diff < 0 {
    return Err(
      InvalidConfig("AuditThresholds.max_extrema_zc_diff must be >= 0"),
    )
  }
  Ok(())
}

///|
/// Independent conservation, orthogonality, IMF-consistency, and cryptographic integrity audit certificate.
#derive(Debug, Eq, ToJson)
pub(all) struct EmdAuditCertificate {
  certified : Bool
  algorithm : String
  sample_count : Int32
  imf_count : Int32
  max_abs_reconstruction_error : Double
  rmse_reconstruction_error : Double
  signal_energy : Double
  imf_plus_residue_energy : Double
  energy_identity_error : Double
  index_of_orthogonality : Double
  signed_orthogonality_index : Double
  residue_is_monotonic : Bool
  residue_extrema_count : Int32
  all_imfs_consistent : Bool
  imf_audits : Array[ImfAuditEntry]
  failures : Array[String]
  digest_sha256_hex : String
}

///|
/// Regression snapshot diff report comparing baseline and candidate decompositions.
#derive(Debug, Eq, ToJson)
pub(all) struct DiffReport {
  passed : Bool
  sample_count_match : Bool
  imf_count_match : Bool
  baseline_samples : Int32
  candidate_samples : Int32
  baseline_imf_count : Int32
  candidate_imf_count : Int32
  max_imf_abs_diff : Double
  max_residue_abs_diff : Double
  per_imf_max_diff : Array[Double]
  per_imf_rmse : Array[Double]
  tolerance : Double
  failures : Array[String]
}

///|
/// Return `true` iff `x` is neither NaN nor ±Infinity.
pub fn is_finite_double(x : Double) -> Bool {
  !x.is_nan() && !x.is_inf()
}

///|
/// Validate `EmdConfig` fail-closed.
pub fn EmdConfig::validate(self : EmdConfig) -> Result[Unit, PyEmdError] {
  if self.nbsym < 0 || self.nbsym > 16 {
    return Err(InvalidConfig("nbsym must be in [0, 16]"))
  }
  if self.max_iteration < 1 {
    return Err(InvalidConfig("max_iteration must be >= 1"))
  }
  if self.max_imf == 0 || self.max_imf < -1 {
    return Err(InvalidConfig("max_imf must be -1 (unlimited) or >= 1"))
  }
  if !is_finite_double(self.std_thr) || self.std_thr <= 0.0 {
    return Err(InvalidConfig("std_thr must be finite and > 0"))
  }
  if !is_finite_double(self.svar_thr) || self.svar_thr <= 0.0 {
    return Err(InvalidConfig("svar_thr must be finite and > 0"))
  }
  if !is_finite_double(self.energy_ratio_thr) || self.energy_ratio_thr <= 0.0 {
    return Err(InvalidConfig("energy_ratio_thr must be finite and > 0"))
  }
  if !is_finite_double(self.range_thr) || self.range_thr < 0.0 {
    return Err(InvalidConfig("range_thr must be finite and >= 0"))
  }
  if !is_finite_double(self.total_power_thr) || self.total_power_thr < 0.0 {
    return Err(InvalidConfig("total_power_thr must be finite and >= 0"))
  }
  if !is_finite_double(self.rilling_theta1) ||
    !is_finite_double(self.rilling_theta2) ||
    !is_finite_double(self.rilling_alpha) ||
    self.rilling_theta1 <= 0.0 ||
    self.rilling_theta2 < self.rilling_theta1 ||
    self.rilling_alpha < 0.0 ||
    self.rilling_alpha > 1.0 {
    return Err(
      InvalidConfig(
        "Rilling parameters require 0 < theta1 <= theta2 and 0 <= alpha <= 1",
      ),
    )
  }
  if self.s_number < 0 {
    return Err(InvalidConfig("s_number must be >= 0"))
  }
  if self.fixe < 0 {
    return Err(InvalidConfig("fixe must be >= 0"))
  }
  let active_stop_modes = (if self.use_rilling { 1 } else { 0 }) +
    (if self.s_number > 0 { 1 } else { 0 }) +
    (if self.fixe > 0 { 1 } else { 0 })
  if active_stop_modes > 1 {
    return Err(
      InvalidConfig(
        "Conflicting sifting stopping criteria: specify at most one of use_rilling, s_number, or fixe",
      ),
    )
  }
  if self.extrema_detection != "simple" && self.extrema_detection != "parabol" {
    return Err(
      InvalidConfig(
        "extrema_detection must be \"simple\" or \"parabol\", got \"" +
        self.extrema_detection +
        "\"",
      ),
    )
  }
  Ok(())
}

///|
/// Validate `EemdConfig` fail-closed.
pub fn EemdConfig::validate(self : EemdConfig) -> Result[Unit, PyEmdError] {
  match self.emd.validate() {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  if self.trials < 1 {
    return Err(InvalidConfig("EEMD trials must be >= 1"))
  }
  if !is_finite_double(self.noise_width) || self.noise_width < 0.0 {
    return Err(InvalidConfig("EEMD noise_width must be finite and >= 0"))
  }
  Ok(())
}

///|
/// Validate `CeemdanConfig` fail-closed.
pub fn CeemdanConfig::validate(
  self : CeemdanConfig,
) -> Result[Unit, PyEmdError] {
  match self.emd.validate() {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  if self.trials < 1 {
    return Err(InvalidConfig("CEEMDAN trials must be >= 1"))
  }
  if !is_finite_double(self.epsilon) || self.epsilon < 0.0 {
    return Err(InvalidConfig("CEEMDAN epsilon must be finite and >= 0"))
  }
  Ok(())
}

///|
/// Canonical method string tag (`"emd"`, `"eemd"`, `"ceemdan"`).
pub fn DecomposeMethod::as_str(self : DecomposeMethod) -> String {
  match self {
    Emd => "emd"
    Eemd => "eemd"
    Ceemdan => "ceemdan"
  }
}

///|
/// Canonical spline kind string tag.
pub fn SplineKind::as_str(self : SplineKind) -> String {
  match self {
    NotAKnot => "not_a_knot"
    Natural => "natural"
    Akima => "akima"
    PiecewiseLinear => "linear"
  }
}

///|
/// Parse a spline kind tag fail-closed.
pub fn parse_spline_kind(raw : String) -> Result[SplineKind, PyEmdError] {
  match raw {
    "cubic" | "not_a_knot" | "not-a-knot" => Ok(NotAKnot)
    "natural" => Ok(Natural)
    "akima" => Ok(Akima)
    "linear" | "piecewise_linear" => Ok(PiecewiseLinear)
    _ =>
      Err(
        InvalidConfig(
          "Unknown spline kind \"" +
          raw +
          "\"; expected cubic|not_a_knot|natural|akima|linear",
        ),
      )
  }
}

///|
/// Parse a boundary extension tag fail-closed.
pub fn parse_boundary_kind(raw : String) -> Result[ExtremaBoundary, PyEmdError] {
  match raw {
    "mirror" => Ok(Mirror)
    "symmetric" => Ok(Symmetric)
    "clamped" => Ok(Clamped)
    _ =>
      Err(
        InvalidConfig(
          "Unknown boundary kind \"" +
          raw +
          "\"; expected mirror|symmetric|clamped",
        ),
      )
  }
}

///|
/// Validate signal and optional time array, returning a validated time grid.
pub fn validate_signal_and_time(
  signal : Array[Double],
  time : Array[Double]?,
) -> Result[Array[Double], PyEmdError] {
  let n = signal.length()
  if n == 0 {
    return Err(EmptySignal("Input signal is empty"))
  }
  if n < PYEMD_MIN_SAMPLES {
    return Err(InsufficientSamples(n, PYEMD_MIN_SAMPLES))
  }
  for i in 0..<n {
    if !is_finite_double(signal[i]) {
      return Err(NonFiniteValue("signal", i + 1))
    }
  }
  match time {
    None => Ok(Array::makei(n, fn(i) { i.to_double() }))
    Some(t) => {
      if t.length() != n {
        return Err(LengthMismatch(t.length(), n))
      }
      for i in 0..<n {
        if !is_finite_double(t[i]) {
          return Err(NonFiniteValue("time", i + 1))
        }
        if i > 0 && t[i] <= t[i - 1] {
          return Err(NonMonotonicTime(i + 1, t[i - 1], t[i]))
        }
      }
      Ok(t.copy())
    }
  }
}
