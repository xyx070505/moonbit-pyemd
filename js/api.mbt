///|
const SCHEMA_V1 : String = "moonbit.pyemd.v1"

///|
fn error_envelope(e : @pyemd.PyEmdError) -> Json {
  {
    "ok": ToJson::to_json(false),
    "schema": ToJson::to_json(SCHEMA_V1),
    "error": ToJson::to_json(e),
  }
}

///|
fn parse_seed_u64(seed_str : String) -> Result[UInt64, @pyemd.PyEmdError] {
  let trimmed = seed_str.trim().to_owned()
  if trimmed.is_empty() {
    return Ok(@pyemd.PYEMD_DEFAULT_SEED)
  }
  let v = @string.parse_uint64(trimmed) catch {
    _ =>
      return Err(
        @pyemd.PyEmdError::InvalidConfig(
          "Invalid uint64 seed \"" + trimmed + "\"",
        ),
      )
  }
  Ok(v)
}

///|
fn build_emd_config(
  spline_str : String,
  boundary_str : String,
  max_imf : Int32,
  use_rilling : Bool,
  s_number : Int32,
  fixe : Int32,
  extrema_det : String,
) -> Result[@pyemd.EmdConfig, @pyemd.PyEmdError] {
  let spline_kind = match @pyemd.parse_spline_kind(spline_str) {
    Err(e) => return Err(e)
    Ok(sk) => sk
  }
  let boundary = match @pyemd.parse_boundary_kind(boundary_str) {
    Err(e) => return Err(e)
    Ok(b) => b
  }
  let cfg : @pyemd.EmdConfig = {
    ..@pyemd.EmdConfig::default(),
    spline_kind,
    boundary,
    max_imf,
    use_rilling,
    s_number,
    fixe,
    extrema_detection: extrema_det,
  }
  match cfg.validate() {
    Err(e) => Err(e)
    Ok(_) => Ok(cfg)
  }
}

///|
fn dispatch_decompose(
  algo_str : String,
  ts : @pyemd.TimeSeries,
  emd_cfg : @pyemd.EmdConfig,
  trials : Int32,
  noise_width : Double,
  epsilon : Double,
  seed_str : String,
) -> Result[@pyemd.DecomposeResult, @pyemd.PyEmdError] {
  let seed = match parse_seed_u64(seed_str) {
    Err(e) => return Err(e)
    Ok(s) => s
  }
  match algo_str.trim().to_lower().to_owned() {
    "emd" => @pyemd.emd(ts.values, time=Some(ts.time), config=emd_cfg)
    "eemd" =>
      @pyemd.eemd(ts.values, time=Some(ts.time), config={
        emd: emd_cfg,
        trials,
        noise_width,
        seed,
      })
    "ceemdan" =>
      @pyemd.ceemdan(ts.values, time=Some(ts.time), config={
        emd: emd_cfg,
        trials,
        epsilon,
        seed,
      })
    other =>
      Err(
        @pyemd.PyEmdError::InvalidConfig(
          "Unknown decomposition algorithm \"" +
          other +
          "\"; expected emd|eemd|ceemdan",
        ),
      )
  }
}

///|
fn default_thresholds_for(
  res : @pyemd.DecomposeResult,
  max_rec_err : Double,
  max_io : Double,
  require_monotonic : Bool,
) -> @pyemd.AuditThresholds {
  let base = @pyemd.AuditThresholds::default()
  let req_mono = if require_monotonic {
    res.algorithm == Emd && !res.config_summary.contains("fixe=")
  } else {
    false
  }
  {
    ..base,
    max_reconstruction_error: max_rec_err,
    max_orthogonality_index: max_io,
    require_monotonic_residue: req_mono,
  }
}

///|
/// Return the list of built-in deterministic synthetic benchmark signals as JSON.
#export_name("list_signals_json")
pub fn list_signals_json() -> String {
  let out : Json = {
    "ok": ToJson::to_json(true),
    "schema": ToJson::to_json(SCHEMA_V1),
    "signals": ToJson::to_json(@pyemd.available_signals()),
  }
  out.stringify()
}

///|
/// Generate a built-in synthetic signal formatted as canonical CSV in the requested time unit.
#export_name("generate_signal_csv_json")
pub fn generate_signal_csv_json(
  name : String,
  sample_rate_hz : Double,
  samples : Int32,
  output_unit : String,
) -> String {
  let out : Json = match
    @pyemd.generate_signal(name, sample_rate_hz~, samples~) {
    Err(e) => error_envelope(e)
    Ok(ts) =>
      match @pyemd.format_timeseries_csv(ts, output_unit~) {
        Err(e) => error_envelope(e)
        Ok(csv) =>
          {
            "ok": ToJson::to_json(true),
            "schema": ToJson::to_json(SCHEMA_V1),
            "label": ToJson::to_json(ts.label),
            "samples": ToJson::to_json(ts.values.length()),
            "csv": ToJson::to_json(csv),
          }
      }
  }
  out.stringify()
}

///|
/// Parse CSV/TSV/JSON time-series, run EMD/EEMD/CEEMDAN + Audit, and return versioned JSON.
#export_name("run_decompose_csv_json")
pub fn run_decompose_csv_json(
  algo_str : String,
  csv_text : String,
  default_sr : Double,
  spline_str : String,
  boundary_str : String,
  max_imf : Int32,
  trials : Int32,
  noise_width : Double,
  epsilon : Double,
  seed_str : String,
  use_rilling : Bool,
  s_number : Int32,
  fixe : Int32,
  extrema_det : String,
) -> String {
  let out : Json = match
    @pyemd.parse_timeseries(csv_text, default_sample_rate_hz=default_sr) {
    Err(e) => error_envelope(e)
    Ok(ts) =>
      match
        build_emd_config(
          spline_str, boundary_str, max_imf, use_rilling, s_number, fixe, extrema_det,
        ) {
        Err(e) => error_envelope(e)
        Ok(emd_cfg) =>
          match
            dispatch_decompose(
              algo_str, ts, emd_cfg, trials, noise_width, epsilon, seed_str,
            ) {
            Err(e) => error_envelope(e)
            Ok(res) => {
              let thr = default_thresholds_for(res, 1.0e-11, 0.5, max_imf < 0)
              match @pyemd.audit(res, thresholds=thr) {
                Err(e) => error_envelope(e)
                Ok(cert) =>
                  {
                    "ok": ToJson::to_json(true),
                    "schema": ToJson::to_json(SCHEMA_V1),
                    "label": ToJson::to_json(ts.label),
                    "time_unit": ToJson::to_json(ts.time_unit),
                    "sample_rate_hz": ToJson::to_json(ts.sample_rate_hz),
                    "result": ToJson::to_json(res),
                    "audit": ToJson::to_json(cert),
                  }
              }
            }
          }
      }
  }
  out.stringify()
}

///|
/// Run EMD/EEMD/CEEMDAN + Audit on a built-in synthetic signal and return versioned JSON.
#export_name("run_decompose_signal_json")
pub fn run_decompose_signal_json(
  algo_str : String,
  signal_name : String,
  sample_rate_hz : Double,
  samples : Int32,
  spline_str : String,
  boundary_str : String,
  max_imf : Int32,
  trials : Int32,
  noise_width : Double,
  epsilon : Double,
  seed_str : String,
  use_rilling : Bool,
  s_number : Int32,
  fixe : Int32,
  extrema_det : String,
) -> String {
  let out : Json = match
    @pyemd.generate_signal(signal_name, sample_rate_hz~, samples~) {
    Err(e) => error_envelope(e)
    Ok(ts) =>
      match
        build_emd_config(
          spline_str, boundary_str, max_imf, use_rilling, s_number, fixe, extrema_det,
        ) {
        Err(e) => error_envelope(e)
        Ok(emd_cfg) =>
          match
            dispatch_decompose(
              algo_str, ts, emd_cfg, trials, noise_width, epsilon, seed_str,
            ) {
            Err(e) => error_envelope(e)
            Ok(res) => {
              let thr = default_thresholds_for(res, 1.0e-11, 0.5, max_imf < 0)
              match @pyemd.audit(res, thresholds=thr) {
                Err(e) => error_envelope(e)
                Ok(cert) =>
                  {
                    "ok": ToJson::to_json(true),
                    "schema": ToJson::to_json(SCHEMA_V1),
                    "label": ToJson::to_json(ts.label),
                    "time_unit": ToJson::to_json(ts.time_unit),
                    "sample_rate_hz": ToJson::to_json(ts.sample_rate_hz),
                    "result": ToJson::to_json(res),
                    "audit": ToJson::to_json(cert),
                  }
              }
            }
          }
      }
  }
  out.stringify()
}

///|
/// Run decomposition + Hilbert-Huang Transform on CSV/TSV/JSON text and return JSON.
#export_name("run_hht_csv_json")
pub fn run_hht_csv_json(
  algo_str : String,
  csv_text : String,
  default_sr : Double,
  spline_str : String,
  boundary_str : String,
  max_imf : Int32,
  trials : Int32,
  noise_width : Double,
  epsilon : Double,
  seed_str : String,
  use_rilling : Bool,
  s_number : Int32,
  fixe : Int32,
  extrema_det : String,
  n_freq_bins : Int32,
  n_time_bins : Int32,
  max_freq_hz : Double,
) -> String {
  let out : Json = match
    @pyemd.parse_timeseries(csv_text, default_sample_rate_hz=default_sr) {
    Err(e) => error_envelope(e)
    Ok(ts) =>
      match
        build_emd_config(
          spline_str, boundary_str, max_imf, use_rilling, s_number, fixe, extrema_det,
        ) {
        Err(e) => error_envelope(e)
        Ok(emd_cfg) =>
          match
            dispatch_decompose(
              algo_str, ts, emd_cfg, trials, noise_width, epsilon, seed_str,
            ) {
            Err(e) => error_envelope(e)
            Ok(res) =>
              match
                @pyemd.hilbert_huang_transform(
                  res,
                  n_freq_bins~,
                  n_time_bins~,
                  max_freq_hz~,
                ) {
                Err(e) => error_envelope(e)
                Ok(hht) =>
                  match
                    @pyemd.audit(
                      res,
                      thresholds=default_thresholds_for(
                        res,
                        1.0e-11,
                        0.5,
                        max_imf < 0,
                      ),
                    ) {
                    Err(e) => error_envelope(e)
                    Ok(cert) =>
                      {
                        "ok": ToJson::to_json(true),
                        "schema": ToJson::to_json(SCHEMA_V1),
                        "label": ToJson::to_json(ts.label),
                        "audit": ToJson::to_json(cert),
                        "spectrum": ToJson::to_json(hht),
                      }
                  }
              }
          }
      }
  }
  out.stringify()
}

///|
/// Run decomposition + Hilbert-Huang Transform on a built-in synthetic signal and return JSON.
#export_name("run_hht_signal_json")
pub fn run_hht_signal_json(
  algo_str : String,
  signal_name : String,
  sample_rate_hz : Double,
  samples : Int32,
  spline_str : String,
  boundary_str : String,
  max_imf : Int32,
  trials : Int32,
  noise_width : Double,
  epsilon : Double,
  seed_str : String,
  use_rilling : Bool,
  s_number : Int32,
  fixe : Int32,
  extrema_det : String,
  n_freq_bins : Int32,
  n_time_bins : Int32,
  max_freq_hz : Double,
) -> String {
  let out : Json = match
    @pyemd.generate_signal(signal_name, sample_rate_hz~, samples~) {
    Err(e) => error_envelope(e)
    Ok(ts) =>
      match
        build_emd_config(
          spline_str, boundary_str, max_imf, use_rilling, s_number, fixe, extrema_det,
        ) {
        Err(e) => error_envelope(e)
        Ok(emd_cfg) =>
          match
            dispatch_decompose(
              algo_str, ts, emd_cfg, trials, noise_width, epsilon, seed_str,
            ) {
            Err(e) => error_envelope(e)
            Ok(res) =>
              match
                @pyemd.hilbert_huang_transform(
                  res,
                  n_freq_bins~,
                  n_time_bins~,
                  max_freq_hz~,
                ) {
                Err(e) => error_envelope(e)
                Ok(hht) =>
                  match
                    @pyemd.audit(
                      res,
                      thresholds=default_thresholds_for(
                        res,
                        1.0e-11,
                        0.5,
                        max_imf < 0,
                      ),
                    ) {
                    Err(e) => error_envelope(e)
                    Ok(cert) =>
                      {
                        "ok": ToJson::to_json(true),
                        "schema": ToJson::to_json(SCHEMA_V1),
                        "label": ToJson::to_json(ts.label),
                        "audit": ToJson::to_json(cert),
                        "spectrum": ToJson::to_json(hht),
                      }
                  }
              }
          }
      }
  }
  out.stringify()
}

///|
/// Decompose CSV/TSV/JSON time-series and audit against explicit gate thresholds.
#export_name("audit_csv_json")
pub fn audit_csv_json(
  algo_str : String,
  csv_text : String,
  default_sr : Double,
  spline_str : String,
  boundary_str : String,
  max_imf : Int32,
  trials : Int32,
  noise_width : Double,
  epsilon : Double,
  seed_str : String,
  use_rilling : Bool,
  s_number : Int32,
  fixe : Int32,
  extrema_det : String,
  max_rec_err : Double,
  max_io : Double,
  require_monotonic : Bool,
) -> String {
  let out : Json = match
    @pyemd.parse_timeseries(csv_text, default_sample_rate_hz=default_sr) {
    Err(e) => error_envelope(e)
    Ok(ts) =>
      match
        build_emd_config(
          spline_str, boundary_str, max_imf, use_rilling, s_number, fixe, extrema_det,
        ) {
        Err(e) => error_envelope(e)
        Ok(emd_cfg) =>
          match
            dispatch_decompose(
              algo_str, ts, emd_cfg, trials, noise_width, epsilon, seed_str,
            ) {
            Err(e) => error_envelope(e)
            Ok(res) => {
              let thr : @pyemd.AuditThresholds = {
                ..@pyemd.AuditThresholds::default(),
                max_reconstruction_error: max_rec_err,
                max_orthogonality_index: max_io,
                require_monotonic_residue: require_monotonic,
              }
              match @pyemd.audit(res, thresholds=thr) {
                Err(e) => error_envelope(e)
                Ok(cert) =>
                  {
                    "ok": ToJson::to_json(true),
                    "schema": ToJson::to_json(SCHEMA_V1),
                    "label": ToJson::to_json(ts.label),
                    "audit": ToJson::to_json(cert),
                  }
              }
            }
          }
      }
  }
  out.stringify()
}

///|
/// Decompose built-in synthetic signal and audit against explicit gate thresholds.
#export_name("audit_signal_json")
pub fn audit_signal_json(
  algo_str : String,
  signal_name : String,
  sample_rate_hz : Double,
  samples : Int32,
  spline_str : String,
  boundary_str : String,
  max_imf : Int32,
  trials : Int32,
  noise_width : Double,
  epsilon : Double,
  seed_str : String,
  use_rilling : Bool,
  s_number : Int32,
  fixe : Int32,
  extrema_det : String,
  max_rec_err : Double,
  max_io : Double,
  require_monotonic : Bool,
) -> String {
  let out : Json = match
    @pyemd.generate_signal(signal_name, sample_rate_hz~, samples~) {
    Err(e) => error_envelope(e)
    Ok(ts) =>
      match
        build_emd_config(
          spline_str, boundary_str, max_imf, use_rilling, s_number, fixe, extrema_det,
        ) {
        Err(e) => error_envelope(e)
        Ok(emd_cfg) =>
          match
            dispatch_decompose(
              algo_str, ts, emd_cfg, trials, noise_width, epsilon, seed_str,
            ) {
            Err(e) => error_envelope(e)
            Ok(res) => {
              let thr : @pyemd.AuditThresholds = {
                ..@pyemd.AuditThresholds::default(),
                max_reconstruction_error: max_rec_err,
                max_orthogonality_index: max_io,
                require_monotonic_residue: require_monotonic,
              }
              match @pyemd.audit(res, thresholds=thr) {
                Err(e) => error_envelope(e)
                Ok(cert) =>
                  {
                    "ok": ToJson::to_json(true),
                    "schema": ToJson::to_json(SCHEMA_V1),
                    "label": ToJson::to_json(ts.label),
                    "audit": ToJson::to_json(cert),
                  }
              }
            }
          }
      }
  }
  out.stringify()
}

///|
/// Independently audit an existing decomposition JSON snapshot.
#export_name("audit_snapshot_json")
pub fn audit_snapshot_json(
  snapshot_text : String,
  max_rec_err : Double,
  max_io : Double,
  require_monotonic : Bool,
) -> String {
  let out : Json = match @pyemd.parse_decompose_snapshot_json(snapshot_text) {
    Err(e) => error_envelope(e)
    Ok(res) => {
      let thr : @pyemd.AuditThresholds = {
        ..@pyemd.AuditThresholds::default(),
        max_reconstruction_error: max_rec_err,
        max_orthogonality_index: max_io,
        require_monotonic_residue: require_monotonic,
      }
      match @pyemd.audit(res, thresholds=thr) {
        Err(e) => error_envelope(e)
        Ok(cert) =>
          {
            "ok": ToJson::to_json(true),
            "schema": ToJson::to_json(SCHEMA_V1),
            "audit": ToJson::to_json(cert),
          }
      }
    }
  }
  out.stringify()
}

///|
/// Diff two decomposition JSON snapshots within `tolerance` and return versioned `DiffReport` JSON.
#export_name("diff_snapshots_json")
pub fn diff_snapshots_json(
  baseline_text : String,
  candidate_text : String,
  tolerance : Double,
) -> String {
  let out : Json = match @pyemd.parse_decompose_snapshot_json(baseline_text) {
    Err(e) => error_envelope(e)
    Ok(base) =>
      match @pyemd.parse_decompose_snapshot_json(candidate_text) {
        Err(e) => error_envelope(e)
        Ok(cand) =>
          match @pyemd.diff_results(base, cand, tolerance~) {
            Err(e) => error_envelope(e)
            Ok(report) =>
              {
                "ok": ToJson::to_json(true),
                "schema": ToJson::to_json(SCHEMA_V1),
                "diff": ToJson::to_json(report),
              }
          }
      }
  }
  out.stringify()
}

///|
/// Render IMF stack SVG (`kind = "imf"`) or Hilbert spectrum SVG (`kind = "hht"`) from CSV/TSV/JSON.
#export_name("render_svg_csv")
pub fn render_svg_csv(
  algo_str : String,
  csv_text : String,
  default_sr : Double,
  kind : String,
  title : String,
  spline_str : String,
  boundary_str : String,
  max_imf : Int32,
  trials : Int32,
  noise_width : Double,
  epsilon : Double,
  seed_str : String,
  use_rilling : Bool,
  s_number : Int32,
  fixe : Int32,
  extrema_det : String,
  n_freq_bins : Int32,
  n_time_bins : Int32,
  max_freq_hz : Double,
) -> String {
  match @pyemd.parse_timeseries(csv_text, default_sample_rate_hz=default_sr) {
    Err(e) => error_envelope(e).stringify()
    Ok(ts) =>
      match
        build_emd_config(
          spline_str, boundary_str, max_imf, use_rilling, s_number, fixe, extrema_det,
        ) {
        Err(e) => error_envelope(e).stringify()
        Ok(emd_cfg) =>
          match
            dispatch_decompose(
              algo_str, ts, emd_cfg, trials, noise_width, epsilon, seed_str,
            ) {
            Err(e) => error_envelope(e).stringify()
            Ok(res) =>
              if kind == "hht" {
                match
                  @pyemd.hilbert_huang_transform(
                    res,
                    n_freq_bins~,
                    n_time_bins~,
                    max_freq_hz~,
                  ) {
                  Err(e) => error_envelope(e).stringify()
                  Ok(hht) =>
                    match @pyemd.render_hilbert_svg(hht, title~) {
                      Err(e) => error_envelope(e).stringify()
                      Ok(svg) => svg
                    }
                }
              } else if kind == "imf" {
                match
                  @pyemd.audit(
                    res,
                    thresholds=default_thresholds_for(
                      res,
                      1.0e-11,
                      0.5,
                      max_imf < 0,
                    ),
                  ) {
                  Err(e) => error_envelope(e).stringify()
                  Ok(cert) =>
                    match @pyemd.render_decomposition_svg(res, cert, title~) {
                      Err(e) => error_envelope(e).stringify()
                      Ok(svg) => svg
                    }
                }
              } else {
                error_envelope(
                  @pyemd.PyEmdError::InvalidConfig(
                    "Unknown SVG kind \"" + kind + "\"; expected imf|hht",
                  ),
                ).stringify()
              }
          }
      }
  }
}

///|
/// Render IMF stack SVG (`kind = "imf"`) or Hilbert spectrum SVG (`kind = "hht"`) from a built-in signal.
#export_name("render_svg_signal")
pub fn render_svg_signal(
  algo_str : String,
  signal_name : String,
  sample_rate_hz : Double,
  samples : Int32,
  kind : String,
  title : String,
  spline_str : String,
  boundary_str : String,
  max_imf : Int32,
  trials : Int32,
  noise_width : Double,
  epsilon : Double,
  seed_str : String,
  use_rilling : Bool,
  s_number : Int32,
  fixe : Int32,
  extrema_det : String,
  n_freq_bins : Int32,
  n_time_bins : Int32,
  max_freq_hz : Double,
) -> String {
  match @pyemd.generate_signal(signal_name, sample_rate_hz~, samples~) {
    Err(e) => error_envelope(e).stringify()
    Ok(ts) =>
      match
        build_emd_config(
          spline_str, boundary_str, max_imf, use_rilling, s_number, fixe, extrema_det,
        ) {
        Err(e) => error_envelope(e).stringify()
        Ok(emd_cfg) =>
          match
            dispatch_decompose(
              algo_str, ts, emd_cfg, trials, noise_width, epsilon, seed_str,
            ) {
            Err(e) => error_envelope(e).stringify()
            Ok(res) =>
              if kind == "hht" {
                match
                  @pyemd.hilbert_huang_transform(
                    res,
                    n_freq_bins~,
                    n_time_bins~,
                    max_freq_hz~,
                  ) {
                  Err(e) => error_envelope(e).stringify()
                  Ok(hht) =>
                    match @pyemd.render_hilbert_svg(hht, title~) {
                      Err(e) => error_envelope(e).stringify()
                      Ok(svg) => svg
                    }
                }
              } else if kind == "imf" {
                match
                  @pyemd.audit(
                    res,
                    thresholds=default_thresholds_for(
                      res,
                      1.0e-11,
                      0.5,
                      max_imf < 0,
                    ),
                  ) {
                  Err(e) => error_envelope(e).stringify()
                  Ok(cert) =>
                    match @pyemd.render_decomposition_svg(res, cert, title~) {
                      Err(e) => error_envelope(e).stringify()
                      Ok(svg) => svg
                    }
                }
              } else {
                error_envelope(
                  @pyemd.PyEmdError::InvalidConfig(
                    "Unknown SVG kind \"" + kind + "\"; expected imf|hht",
                  ),
                ).stringify()
              }
          }
      }
  }
}

///|
/// Render self-contained offline HTML5 analysis report from CSV/TSV/JSON time-series.
#export_name("render_html_csv")
pub fn render_html_csv(
  algo_str : String,
  csv_text : String,
  default_sr : Double,
  title : String,
  spline_str : String,
  boundary_str : String,
  max_imf : Int32,
  trials : Int32,
  noise_width : Double,
  epsilon : Double,
  seed_str : String,
  use_rilling : Bool,
  s_number : Int32,
  fixe : Int32,
  extrema_det : String,
  n_freq_bins : Int32,
  n_time_bins : Int32,
  max_freq_hz : Double,
) -> String {
  match @pyemd.parse_timeseries(csv_text, default_sample_rate_hz=default_sr) {
    Err(e) => error_envelope(e).stringify()
    Ok(ts) =>
      match
        build_emd_config(
          spline_str, boundary_str, max_imf, use_rilling, s_number, fixe, extrema_det,
        ) {
        Err(e) => error_envelope(e).stringify()
        Ok(emd_cfg) =>
          match
            dispatch_decompose(
              algo_str, ts, emd_cfg, trials, noise_width, epsilon, seed_str,
            ) {
            Err(e) => error_envelope(e).stringify()
            Ok(res) =>
              match
                @pyemd.audit(
                  res,
                  thresholds=default_thresholds_for(
                    res,
                    1.0e-11,
                    0.5,
                    max_imf < 0,
                  ),
                ) {
                Err(e) => error_envelope(e).stringify()
                Ok(cert) =>
                  match
                    @pyemd.hilbert_huang_transform(
                      res,
                      n_freq_bins~,
                      n_time_bins~,
                      max_freq_hz~,
                    ) {
                    Err(e) => error_envelope(e).stringify()
                    Ok(hht) =>
                      match @pyemd.render_html_report(res, cert, hht, title~) {
                        Err(e) => error_envelope(e).stringify()
                        Ok(html) => html
                      }
                  }
              }
          }
      }
  }
}

///|
/// Render self-contained offline HTML5 analysis report from a built-in synthetic signal.
#export_name("render_html_signal")
pub fn render_html_signal(
  algo_str : String,
  signal_name : String,
  sample_rate_hz : Double,
  samples : Int32,
  title : String,
  spline_str : String,
  boundary_str : String,
  max_imf : Int32,
  trials : Int32,
  noise_width : Double,
  epsilon : Double,
  seed_str : String,
  use_rilling : Bool,
  s_number : Int32,
  fixe : Int32,
  extrema_det : String,
  n_freq_bins : Int32,
  n_time_bins : Int32,
  max_freq_hz : Double,
) -> String {
  match @pyemd.generate_signal(signal_name, sample_rate_hz~, samples~) {
    Err(e) => error_envelope(e).stringify()
    Ok(ts) =>
      match
        build_emd_config(
          spline_str, boundary_str, max_imf, use_rilling, s_number, fixe, extrema_det,
        ) {
        Err(e) => error_envelope(e).stringify()
        Ok(emd_cfg) =>
          match
            dispatch_decompose(
              algo_str, ts, emd_cfg, trials, noise_width, epsilon, seed_str,
            ) {
            Err(e) => error_envelope(e).stringify()
            Ok(res) =>
              match
                @pyemd.audit(
                  res,
                  thresholds=default_thresholds_for(
                    res,
                    1.0e-11,
                    0.5,
                    max_imf < 0,
                  ),
                ) {
                Err(e) => error_envelope(e).stringify()
                Ok(cert) =>
                  match
                    @pyemd.hilbert_huang_transform(
                      res,
                      n_freq_bins~,
                      n_time_bins~,
                      max_freq_hz~,
                    ) {
                    Err(e) => error_envelope(e).stringify()
                    Ok(hht) =>
                      match @pyemd.render_html_report(res, cert, hht, title~) {
                        Err(e) => error_envelope(e).stringify()
                        Ok(html) => html
                      }
                  }
              }
          }
      }
  }
}

///|
fn parse_json_double_array(
  raw : String,
  field : String,
) -> Result[Array[Double], @pyemd.PyEmdError] {
  let j = @json.parse(raw) catch {
    e =>
      return Err(
        @pyemd.PyEmdError::ParseError(
          1,
          "Invalid JSON for " + field + ": " + e.to_string(),
        ),
      )
  }
  match j {
    Array(arr) => {
      let out : Array[Double] = Array(capacity=arr.length())
      for item in arr {
        match item {
          Number(v, ..) => out.push(v)
          _ =>
            return Err(
              @pyemd.PyEmdError::ParseError(1, "Non-numeric entry in " + field),
            )
        }
      }
      Ok(out)
    }
    _ => Err(@pyemd.PyEmdError::ParseError(1, field + " must be a JSON array"))
  }
}

///|
/// Direct oracle harness export: fit spline (`not_a_knot|natural|akima|linear`) and evaluate on `eval_xs`.
#export_name("eval_spline_oracle_json")
pub fn eval_spline_oracle_json(
  kind_str : String,
  xs_json : String,
  ys_json : String,
  eval_xs_json : String,
) -> String {
  let out : Json = match @pyemd.parse_spline_kind(kind_str) {
    Err(e) => error_envelope(e)
    Ok(kind) =>
      match parse_json_double_array(xs_json, "xs") {
        Err(e) => error_envelope(e)
        Ok(xs) =>
          match parse_json_double_array(ys_json, "ys") {
            Err(e) => error_envelope(e)
            Ok(ys) =>
              match parse_json_double_array(eval_xs_json, "eval_xs") {
                Err(e) => error_envelope(e)
                Ok(eval_xs) =>
                  match @pyemd.fit_cubic_spline(xs, ys, kind~) {
                    Err(e) => error_envelope(e)
                    Ok(sp) =>
                      {
                        "ok": ToJson::to_json(true),
                        "schema": ToJson::to_json(SCHEMA_V1),
                        "values": ToJson::to_json(sp.eval_array(eval_xs)),
                      }
                  }
              }
          }
      }
  }
  out.stringify()
}

///|
/// Direct oracle harness export: compute Hilbert analytic signal, amplitude, unwrapped phase, and inst. frequency.
#export_name("hilbert_oracle_json")
pub fn hilbert_oracle_json(xs_json : String, ts_json : String) -> String {
  let out : Json = match parse_json_double_array(xs_json, "xs") {
    Err(e) => error_envelope(e)
    Ok(xs) =>
      match parse_json_double_array(ts_json, "ts") {
        Err(e) => error_envelope(e)
        Ok(ts) =>
          match @pyemd.hilbert_analytic(xs) {
            Err(e) => error_envelope(e)
            Ok((ar, ai)) => {
              let n = xs.length()
              let amp = Array::makei(n, fn(i) {
                (ar[i] * ar[i] + ai[i] * ai[i]).sqrt()
              })
              let wrapped = Array::makei(n, fn(i) { @math.atan2(ai[i], ar[i]) })
              let unwrapped = @pyemd.unwrap_phase(wrapped)
              match @pyemd.instantaneous_frequency(unwrapped, ts) {
                Err(e) => error_envelope(e)
                Ok(inst_f) =>
                  {
                    "ok": ToJson::to_json(true),
                    "schema": ToJson::to_json(SCHEMA_V1),
                    "real": ToJson::to_json(ar),
                    "imag": ToJson::to_json(ai),
                    "amplitude": ToJson::to_json(amp),
                    "phase_unwrapped": ToJson::to_json(unwrapped),
                    "instantaneous_freq_hz": ToJson::to_json(inst_f),
                  }
              }
            }
          }
      }
  }
  out.stringify()
}

///|
/// Direct oracle harness export: compute Hilbert envelope demodulation amplitude spectrum.
#export_name("envelope_spectrum_oracle_json")
pub fn envelope_spectrum_oracle_json(
  xs_json : String,
  sample_rate_hz : Double,
) -> String {
  let out : Json = match parse_json_double_array(xs_json, "xs") {
    Err(e) => error_envelope(e)
    Ok(xs) =>
      match @pyemd.envelope_spectrum(xs, sample_rate_hz~) {
        Err(e) => error_envelope(e)
        Ok((freqs, mags)) =>
          {
            "ok": ToJson::to_json(true),
            "schema": ToJson::to_json(SCHEMA_V1),
            "freqs_hz": ToJson::to_json(freqs),
            "magnitudes": ToJson::to_json(mags),
          }
      }
  }
  out.stringify()
}
