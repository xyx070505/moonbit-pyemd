///|
fn xml_escape(s : String) -> String {
  let sb = StringBuilder(capacity=s.length() + 16)
  for ch in s {
    match ch {
      '&' => sb.write_string("&amp;")
      '<' => sb.write_string("&lt;")
      '>' => sb.write_string("&gt;")
      '"' => sb.write_string("&quot;")
      '\'' => sb.write_string("&#39;")
      _ => sb.write_char(ch)
    }
  }
  sb.to_string()
}

///|
fn fmt_fixed(v : Double, decimals : Int32) -> String {
  if !is_finite_double(v) {
    return "0.0"
  }
  let mut scale = 1.0
  for _ in 0..<decimals {
    scale = scale * 10.0
  }
  let neg = v < 0.0
  let abs_v = v.abs()
  let scaled = (abs_v * scale + 0.5).floor().to_int64()
  let int_scale = scale.to_int64()
  let whole = scaled / int_scale
  let frac = scaled % int_scale
  let sb = StringBuilder(capacity=24)
  if neg && scaled > 0L {
    sb.write_char('-')
  }
  sb.write_string(whole.to_string())
  if decimals > 0 {
    sb.write_char('.')
    let frac_s = frac.to_string()
    let pad = decimals - frac_s.length()
    for _ in 0..<pad {
      sb.write_char('0')
    }
    sb.write_string(frac_s)
  }
  sb.to_string()
}

///|
fn fmt_sci(v : Double) -> String {
  if v == 0.0 {
    return "0.00e+0"
  }
  let abs_v = v.abs()
  let exp_f = (@math.ln(abs_v) / @math.ln(10.0)).floor()
  let exp_i = exp_f.to_int()
  let mant = v / @math.pow(10.0, exp_f)
  let sign_e = if exp_i >= 0 { "+" } else { "" }
  fmt_fixed(mant, 2) + "e" + sign_e + exp_i.to_string()
}

///|
fn polyline_points(
  time : Array[Double],
  vals : Array[Double],
  x0 : Double,
  y0 : Double,
  w : Double,
  h : Double,
  max_points : Int32,
) -> (String, Double, Double) {
  let n = vals.length()
  let mut lo = vals[0]
  let mut hi = vals[0]
  for v in vals {
    if v < lo {
      lo = v
    }
    if v > hi {
      hi = v
    }
  }
  let pad = if (hi - lo).abs() < 1.0e-12 { 1.0 } else { 0.08 * (hi - lo) }
  let ymin = lo - pad
  let ymax = hi + pad
  let yspan = ymax - ymin
  let t0 = time[0]
  let tspan = if time[n - 1] > t0 { time[n - 1] - t0 } else { 1.0 }

  let stride = if n > max_points {
    (n + max_points - 1) / max_points
  } else {
    1
  }
  let sb = StringBuilder(capacity=n * 14)
  let mut i = 0
  let mut first = true
  while i < n {
    let px = x0 + (time[i] - t0) / tspan * w
    let py = y0 + h - (vals[i] - ymin) / yspan * h
    if !first {
      sb.write_char(' ')
    }
    sb.write_string(fmt_fixed(px, 1))
    sb.write_char(',')
    sb.write_string(fmt_fixed(py, 1))
    first = false
    if i == n - 1 {
      break
    }
    i = i + stride
    if i >= n {
      i = n - 1
    }
  }
  (sb.to_string(), lo, hi)
}

///|
/// Render a publication-grade pure MoonBit SVG chart displaying stacked Original Signal,
/// all extracted IMFs, Residue, and Audit Certificate telemetry banner.
pub fn render_decomposition_svg(
  result : DecomposeResult,
  cert : EmdAuditCertificate,
  title~ : String = "MoonBit PyEMD Decomposition",
  max_points~ : Int32 = 600,
) -> Result[String, PyEmdError] {
  let n = result.signal.length()
  if n < 2 {
    return Err(RenderError("Need at least 2 samples to render SVG"))
  }
  if max_points < 16 {
    return Err(RenderError("max_points must be >= 16"))
  }

  let m = result.imfs.length()
  let total_panels = m + 2 // Signal + IMFs + Residue
  let width = 960.0
  let header_h = 78.0
  let panel_h = 92.0
  let panel_gap = 14.0
  let footer_h = 34.0
  let height = header_h +
    total_panels.to_double() * (panel_h + panel_gap) +
    footer_h

  let plot_x = 84.0
  let plot_w = width - plot_x - 32.0
  let palette : Array[String] = [
    "#38bdf8", "#34d399", "#fbbf24", "#f472b6", "#a78bfa", "#fb7185", "#2dd4bf",
    "#f97316",
  ]

  let sb = StringBuilder(capacity=total_panels * 2048 + 2048)
  sb.write_string("<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 ")
  sb.write_string(fmt_fixed(width, 0))
  sb.write_char(' ')
  sb.write_string(fmt_fixed(height, 0))
  sb.write_string("\" width=\"")
  sb.write_string(fmt_fixed(width, 0))
  sb.write_string("\" height=\"")
  sb.write_string(fmt_fixed(height, 0))
  sb.write_string("\">\n")

  // Background & header banner
  sb.write_string("<rect width=\"100%\" height=\"100%\" fill=\"#0f172a\"/>\n")
  sb.write_string(
    "<rect x=\"16\" y=\"12\" width=\"928\" height=\"56\" rx=\"8\" fill=\"#1e293b\" stroke=\"#334155\"/>\n",
  )
  sb.write_string(
    "<text x=\"30\" y=\"36\" fill=\"#f8fafc\" font-family=\"ui-monospace,Consolas,monospace\" font-size=\"16\" font-weight=\"700\">",
  )
  sb.write_string(xml_escape(title))
  sb.write_string("</text>\n")

  let badge_bg = if cert.certified { "#065f46" } else { "#7f1d1d" }
  let badge_fg = if cert.certified { "#6ee7b7" } else { "#fca5a5" }
  let badge_txt = if cert.certified {
    "AUDIT CERTIFIED"
  } else {
    "AUDIT FAILED"
  }
  sb.write_string(
    "<rect x=\"772\" y=\"21\" width=\"158\" height=\"24\" rx=\"6\" fill=\"" +
    badge_bg +
    "\"/>\n",
  )
  sb.write_string(
    "<text x=\"851\" y=\"37\" text-anchor=\"middle\" fill=\"" +
    badge_fg +
    "\" font-family=\"ui-monospace,Consolas,monospace\" font-size=\"12\" font-weight=\"700\">" +
    badge_txt +
    "</text>\n",
  )

  sb.write_string(
    "<text x=\"30\" y=\"56\" fill=\"#94a3b8\" font-family=\"ui-monospace,Consolas,monospace\" font-size=\"11\">",
  )
  sb.write_string("method=")
  sb.write_string(cert.algorithm.to_upper())
  sb.write_string(" | N=")
  sb.write_string(cert.sample_count.to_string())
  sb.write_string(" | IMFs=")
  sb.write_string(cert.imf_count.to_string())
  sb.write_string(" | max_rec_err=")
  sb.write_string(fmt_sci(cert.max_abs_reconstruction_error))
  sb.write_string(" | IO=")
  sb.write_string(fmt_fixed(cert.index_of_orthogonality, 4))
  sb.write_string(" | sha256=")
  sb.write_string(
    cert.digest_sha256_hex.clamped_view(start=0, end=12).to_owned(),
  )
  sb.write_string("</text>\n")

  // Helper closure to emit a single waveform panel
  let emit_panel = fn(
    panel_idx : Int32,
    panel_label : String,
    meta : String,
    vals : Array[Double],
    stroke : String,
  ) -> Unit {
    let py = header_h + panel_idx.to_double() * (panel_h + panel_gap)
    sb.write_string("<rect x=\"")
    sb.write_string(fmt_fixed(plot_x, 1))
    sb.write_string("\" y=\"")
    sb.write_string(fmt_fixed(py, 1))
    sb.write_string("\" width=\"")
    sb.write_string(fmt_fixed(plot_w, 1))
    sb.write_string("\" height=\"")
    sb.write_string(fmt_fixed(panel_h, 1))
    sb.write_string("\" rx=\"4\" fill=\"#111827\" stroke=\"#334155\"/>\n")

    // Zero guideline
    let (pts, lo, hi) = polyline_points(
      result.time,
      vals,
      plot_x,
      py + 16.0,
      plot_w,
      panel_h - 22.0,
      max_points,
    )
    let mid_y = py + 16.0 + (panel_h - 22.0) * 0.5
    sb.write_string("<line x1=\"")
    sb.write_string(fmt_fixed(plot_x, 1))
    sb.write_string("\" y1=\"")
    sb.write_string(fmt_fixed(mid_y, 1))
    sb.write_string("\" x2=\"")
    sb.write_string(fmt_fixed(plot_x + plot_w, 1))
    sb.write_string("\" y2=\"")
    sb.write_string(fmt_fixed(mid_y, 1))
    sb.write_string("\" stroke=\"#1f2937\" stroke-dasharray=\"4,4\"/>\n")

    // Left axis label & range
    sb.write_string("<text x=\"76\" y=\"")
    sb.write_string(fmt_fixed(py + 38.0, 1))
    sb.write_string(
      "\" text-anchor=\"end\" fill=\"#e2e8f0\" font-family=\"ui-monospace,Consolas,monospace\" font-size=\"12\" font-weight=\"700\">",
    )
    sb.write_string(xml_escape(panel_label))
    sb.write_string("</text>\n")
    sb.write_string("<text x=\"76\" y=\"")
    sb.write_string(fmt_fixed(py + 56.0, 1))
    sb.write_string(
      "\" text-anchor=\"end\" fill=\"#64748b\" font-family=\"ui-monospace,Consolas,monospace\" font-size=\"9\">",
    )
    sb.write_string("[" + fmt_fixed(lo, 2) + "," + fmt_fixed(hi, 2) + "]")
    sb.write_string("</text>\n")

    // Panel top-right metadata
    sb.write_string("<text x=\"")
    sb.write_string(fmt_fixed(plot_x + plot_w - 6.0, 1))
    sb.write_string("\" y=\"")
    sb.write_string(fmt_fixed(py + 13.0, 1))
    sb.write_string(
      "\" text-anchor=\"end\" fill=\"#94a3b8\" font-family=\"ui-monospace,Consolas,monospace\" font-size=\"10\">",
    )
    sb.write_string(xml_escape(meta))
    sb.write_string("</text>\n")

    // Waveform polyline
    sb.write_string("<polyline fill=\"none\" stroke=\"")
    sb.write_string(stroke)
    sb.write_string("\" stroke-width=\"1.4\" points=\"")
    sb.write_string(pts)
    sb.write_string("\"/>\n")
  }

  // Panel 0: Original signal
  emit_panel(
    0,
    "Signal x(t)",
    "energy=" + fmt_fixed(cert.signal_energy, 2),
    result.signal,
    "#f8fafc",
  )

  // Panels 1..m: Each IMF
  for k in 0..<m {
    let color = palette[k % palette.length()]
    let meta = if k < cert.imf_audits.length() {
      let a = cert.imf_audits[k]
      "E=" +
      fmt_fixed(a.energy_fraction * 100.0, 1) +
      "% | ext=" +
      (a.n_maxima + a.n_minima).to_string() +
      " zc=" +
      a.n_zero_crossings.to_string()
    } else {
      ""
    }
    emit_panel(k + 1, "IMF " + (k + 1).to_string(), meta, result.imfs[k], color)
  }

  // Final panel: Residue
  let res_meta = if cert.residue_is_monotonic {
    "monotonic (ext=" + cert.residue_extrema_count.to_string() + ")"
  } else {
    "non-monotonic (ext=" + cert.residue_extrema_count.to_string() + ")"
  }
  emit_panel(m + 1, "Residue r(t)", res_meta, result.residue, "#f59e0b")

  // Time axis footer
  let foot_y = height - 12.0
  sb.write_string("<text x=\"")
  sb.write_string(fmt_fixed(plot_x, 1))
  sb.write_string("\" y=\"")
  sb.write_string(fmt_fixed(foot_y, 1))
  sb.write_string(
    "\" fill=\"#94a3b8\" font-family=\"ui-monospace,Consolas,monospace\" font-size=\"10\">t0=",
  )
  sb.write_string(fmt_fixed(result.time[0], 3))
  sb.write_string(" s</text>\n")
  sb.write_string("<text x=\"")
  sb.write_string(fmt_fixed(plot_x + plot_w, 1))
  sb.write_string("\" y=\"")
  sb.write_string(fmt_fixed(foot_y, 1))
  sb.write_string(
    "\" text-anchor=\"end\" fill=\"#94a3b8\" font-family=\"ui-monospace,Consolas,monospace\" font-size=\"10\">t_end=",
  )
  sb.write_string(fmt_fixed(result.time[n - 1], 3))
  sb.write_string(" s</text>\n")
  sb.write_string("</svg>\n")
  Ok(sb.to_string())
}

///|
/// Map normalized energy `[0, 1]` to a perceptually uniform viridis-inspired hex RGB color.
fn viridis_hex(u_raw : Double) -> String {
  let u = if u_raw < 0.0 { 0.0 } else if u_raw > 1.0 { 1.0 } else { u_raw }
  // 5-stop piecewise linear RGB approximation of Viridis
  let stops_r : Array[Double] = [68.0, 59.0, 33.0, 94.0, 253.0]
  let stops_g : Array[Double] = [1.0, 82.0, 145.0, 201.0, 231.0]
  let stops_b : Array[Double] = [84.0, 139.0, 140.0, 98.0, 37.0]
  let scaled = u * 4.0
  let mut idx = scaled.floor().to_int()
  if idx >= 4 {
    idx = 3
  }
  let frac = scaled - idx.to_double()
  let r = (stops_r[idx] + frac * (stops_r[idx + 1] - stops_r[idx]) + 0.5).to_int()
  let g = (stops_g[idx] + frac * (stops_g[idx + 1] - stops_g[idx]) + 0.5).to_int()
  let b = (stops_b[idx] + frac * (stops_b[idx + 1] - stops_b[idx]) + 0.5).to_int()
  let hex_byte = fn(v : Int32) -> String {
    let cl = if v < 0 { 0 } else if v > 255 { 255 } else { v }
    let hi = hex_chars[(cl >> 4) & 0xF].to_int().unsafe_to_char()
    let lo = hex_chars[cl & 0xF].to_int().unsafe_to_char()
    let s = StringBuilder(capacity=2)
    s.write_char(hi)
    s.write_char(lo)
    s.to_string()
  }
  "#" + hex_byte(r) + hex_byte(g) + hex_byte(b)
}

///|
/// Render a pure MoonBit SVG Hilbert-Huang Time-Frequency Spectrum heatmap alongside the Marginal Spectrum `h(f)`.
pub fn render_hilbert_svg(
  spectrum : HilbertSpectrum,
  title~ : String = "Hilbert-Huang Time-Frequency Spectrum",
) -> Result[String, PyEmdError] {
  let nf = spectrum.freq_bins_hz.length()
  let nt = spectrum.time_bin_centers.length()
  if nf == 0 || nt == 0 {
    return Err(RenderError("Empty Hilbert spectrum matrix"))
  }

  let width = 960.0
  let height = 420.0
  let map_x = 76.0
  let map_y = 66.0
  let map_w = 620.0
  let map_h = 300.0
  let marg_x = 724.0
  let marg_w = 204.0

  let mut max_cell = 0.0
  for fb in 0..<nf {
    for tb in 0..<nt {
      let v = spectrum.time_freq_matrix[fb][tb]
      if v > max_cell {
        max_cell = v
      }
    }
  }
  let log_max = @math.ln(1.0 + max_cell)

  let mut max_marg = 0.0
  for v in spectrum.marginal_spectrum {
    if v > max_marg {
      max_marg = v
    }
  }

  let sb = StringBuilder(capacity=nf * nt * 40 + 4096)
  sb.write_string(
    "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 960 420\" width=\"960\" height=\"420\">\n",
  )
  sb.write_string("<rect width=\"100%\" height=\"100%\" fill=\"#0f172a\"/>\n")
  sb.write_string(
    "<text x=\"24\" y=\"34\" fill=\"#f8fafc\" font-family=\"ui-monospace,Consolas,monospace\" font-size=\"15\" font-weight=\"700\">",
  )
  sb.write_string(xml_escape(title))
  sb.write_string("</text>\n")
  sb.write_string(
    "<text x=\"24\" y=\"52\" fill=\"#94a3b8\" font-family=\"ui-monospace,Consolas,monospace\" font-size=\"11\">",
  )
  sb.write_string("fs=")
  sb.write_string(fmt_fixed(spectrum.sample_rate_hz, 1))
  sb.write_string(" Hz | f_max=")
  sb.write_string(fmt_fixed(spectrum.max_freq_hz, 1))
  sb.write_string(" Hz | modes=")
  sb.write_string(spectrum.modes.length().to_string())
  sb.write_string(" | grid=")
  sb.write_string(nf.to_string() + "x" + nt.to_string())
  sb.write_string("</text>\n")

  // Heatmap frame
  sb.write_string(
    "<rect x=\"76\" y=\"66\" width=\"620\" height=\"300\" fill=\"#111827\" stroke=\"#334155\"/>\n",
  )
  let cell_w = map_w / nt.to_double()
  let cell_h = map_h / nf.to_double()
  for fb in 0..<nf {
    let row = spectrum.time_freq_matrix[fb]
    let cy = map_y + map_h - (fb + 1).to_double() * cell_h
    for tb in 0..<nt {
      let val = row[tb]
      if val > 0.0 && log_max > 0.0 {
        let norm = @math.ln(1.0 + val) / log_max
        let cx = map_x + tb.to_double() * cell_w
        sb.write_string("<rect x=\"")
        sb.write_string(fmt_fixed(cx, 1))
        sb.write_string("\" y=\"")
        sb.write_string(fmt_fixed(cy, 1))
        sb.write_string("\" width=\"")
        sb.write_string(fmt_fixed(cell_w + 0.5, 1))
        sb.write_string("\" height=\"")
        sb.write_string(fmt_fixed(cell_h + 0.5, 1))
        sb.write_string("\" fill=\"")
        sb.write_string(viridis_hex(norm))
        sb.write_string("\"/>\n")
      }
    }
  }

  // Frequency axis ticks (5 ticks)
  for tick in 0..<5 {
    let frac = tick.to_double() / 4.0
    let f_val = frac * spectrum.max_freq_hz
    let ty = map_y + map_h - frac * map_h
    sb.write_string("<text x=\"70\" y=\"")
    sb.write_string(fmt_fixed(ty + 4.0, 1))
    sb.write_string(
      "\" text-anchor=\"end\" fill=\"#94a3b8\" font-family=\"ui-monospace,Consolas,monospace\" font-size=\"10\">",
    )
    sb.write_string(fmt_fixed(f_val, 1) + " Hz")
    sb.write_string("</text>\n")
  }

  // Time axis labels
  let n_t = spectrum.time.length()
  let t0 = if n_t > 0 { spectrum.time[0] } else { 0.0 }
  let t1 = if n_t > 0 { spectrum.time[n_t - 1] } else { 1.0 }
  sb.write_string(
    "<text x=\"76\" y=\"388\" fill=\"#94a3b8\" font-family=\"ui-monospace,Consolas,monospace\" font-size=\"10\">t=",
  )
  sb.write_string(fmt_fixed(t0, 2) + " s</text>\n")
  sb.write_string(
    "<text x=\"696\" y=\"388\" text-anchor=\"end\" fill=\"#94a3b8\" font-family=\"ui-monospace,Consolas,monospace\" font-size=\"10\">t=",
  )
  sb.write_string(fmt_fixed(t1, 2) + " s</text>\n")

  // Marginal Hilbert Spectrum h(f) panel
  sb.write_string(
    "<rect x=\"724\" y=\"66\" width=\"204\" height=\"300\" fill=\"#111827\" stroke=\"#334155\"/>\n",
  )
  sb.write_string(
    "<text x=\"826\" y=\"58\" text-anchor=\"middle\" fill=\"#cbd5e1\" font-family=\"ui-monospace,Consolas,monospace\" font-size=\"11\">Marginal h(f)</text>\n",
  )
  if max_marg > 0.0 {
    let mpts = StringBuilder(capacity=nf * 16)
    for fb in 0..<nf {
      let mx = marg_x +
        6.0 +
        spectrum.marginal_spectrum[fb] / max_marg * (marg_w - 14.0)
      let my = map_y + map_h - (fb.to_double() + 0.5) * cell_h
      if fb > 0 {
        mpts.write_char(' ')
      }
      mpts.write_string(fmt_fixed(mx, 1))
      mpts.write_char(',')
      mpts.write_string(fmt_fixed(my, 1))
    }
    sb.write_string(
      "<polyline fill=\"none\" stroke=\"#38bdf8\" stroke-width=\"1.6\" points=\"",
    )
    sb.write_string(mpts.to_string())
    sb.write_string("\"/>\n")
  }

  let _ = width
  let _ = height
  sb.write_string("</svg>\n")
  Ok(sb.to_string())
}

///|
/// Render a 100% offline self-contained HTML5 analysis report embedding KPI summary cards,
/// per-IMF audit/instantaneous-frequency table, stacked IMF SVG, and Hilbert-Huang spectrum SVG.
pub fn render_html_report(
  result : DecomposeResult,
  cert : EmdAuditCertificate,
  spectrum : HilbertSpectrum,
  title~ : String = "MoonBit PyEMD Analysis Report",
) -> Result[String, PyEmdError] {
  let imf_svg = match
    render_decomposition_svg(result, cert, title=title + " — IMFs") {
    Err(e) => return Err(e)
    Ok(s) => s
  }
  let hht_svg = match
    render_hilbert_svg(spectrum, title=title + " — Hilbert-Huang Spectrum") {
    Err(e) => return Err(e)
    Ok(s) => s
  }

  let sb = StringBuilder(capacity=imf_svg.length() + hht_svg.length() + 4096)
  sb.write_string(
    "<!DOCTYPE html>\n<html lang=\"en\">\n<head>\n<meta charset=\"utf-8\"/>\n",
  )
  sb.write_string(
    "<meta name=\"viewport\" content=\"width=device-width,initial-scale=1\"/>\n",
  )
  sb.write_string("<title>" + xml_escape(title) + "</title>\n")
  sb.write_string(
    "<style>body{margin:0;padding:24px;background:#0b1120;color:#e2e8f0;font-family:ui-monospace,SFMono-Regular,Consolas,monospace}h1,h2{color:#f8fafc}.grid{display:grid;grid-template-columns:repeat(auto-fit,minmax(180px,1fr));gap:12px;margin:16px 0}.card{background:#111827;border:1px solid #334155;border-radius:8px;padding:12px}.k{font-size:11px;color:#94a3b8;text-transform:uppercase}.v{font-size:16px;font-weight:700;margin-top:4px;color:#38bdf8}.ok{color:#34d399}.fail{color:#f87171}table{width:100%;border-collapse:collapse;margin:16px 0;background:#111827;border:1px solid #334155}th,td{padding:8px 10px;border-bottom:1px solid #1f2937;text-align:right;font-size:12px}th:first-child,td:first-child{text-align:left}th{color:#94a3b8;background:#1e293b}.panel{margin:20px 0;overflow-x:auto}</style>\n",
  )
  sb.write_string("</head>\n<body>\n")
  sb.write_string("<h1>" + xml_escape(title) + "</h1>\n")

  // KPI cards
  let status_cls = if cert.certified { "v ok" } else { "v fail" }
  let status_str = if cert.certified { "CERTIFIED" } else { "FAILED" }
  sb.write_string("<div class=\"grid\">")
  sb.write_string(
    "<div class=\"card\"><div class=\"k\">Audit Status</div><div class=\"" +
    status_cls +
    "\">" +
    status_str +
    "</div></div>",
  )
  sb.write_string(
    "<div class=\"card\"><div class=\"k\">Algorithm</div><div class=\"v\">" +
    cert.algorithm.to_upper() +
    "</div></div>",
  )
  sb.write_string(
    "<div class=\"card\"><div class=\"k\">Samples / IMFs</div><div class=\"v\">" +
    cert.sample_count.to_string() +
    " / " +
    cert.imf_count.to_string() +
    "</div></div>",
  )
  sb.write_string(
    "<div class=\"card\"><div class=\"k\">Max Reconstruction Err</div><div class=\"v\">" +
    fmt_sci(cert.max_abs_reconstruction_error) +
    "</div></div>",
  )
  sb.write_string(
    "<div class=\"card\"><div class=\"k\">Index of Orthogonality</div><div class=\"v\">" +
    fmt_fixed(cert.index_of_orthogonality, 4) +
    "</div></div>",
  )
  sb.write_string(
    "<div class=\"card\"><div class=\"k\">SHA-256 Digest</div><div class=\"v\">" +
    cert.digest_sha256_hex.clamped_view(start=0, end=16).to_owned() +
    "</div></div>",
  )
  sb.write_string("</div>\n")

  // Per-IMF table
  sb.write_string(
    "<h2>Intrinsic Mode Functions &amp; Hilbert Instantaneous Attributes</h2>\n",
  )
  sb.write_string(
    "<table><thead><tr><th>Mode</th><th>Extrema (Max/Min)</th><th>Zero Crossings</th><th>|Ext-ZC|</th><th>Energy %</th><th>Mean Inst. Freq (Hz)</th><th>Status</th></tr></thead><tbody>\n",
  )
  for k in 0..<cert.imf_audits.length() {
    let a = cert.imf_audits[k]
    let mean_f = if k < spectrum.modes.length() {
      spectrum.modes[k].mean_freq_hz
    } else {
      0.0
    }
    sb.write_string("<tr><td>IMF " + (k + 1).to_string() + "</td><td>")
    sb.write_string(a.n_maxima.to_string() + " / " + a.n_minima.to_string())
    sb.write_string("</td><td>" + a.n_zero_crossings.to_string() + "</td><td>")
    sb.write_string(a.extrema_zc_diff.to_string() + "</td><td>")
    sb.write_string(fmt_fixed(a.energy_fraction * 100.0, 2) + "%</td><td>")
    sb.write_string(fmt_fixed(mean_f, 3) + "</td><td>")
    sb.write_string(if a.proto_imf_valid { "OK" } else { "WARN" })
    sb.write_string("</td></tr>\n")
  }
  sb.write_string("</tbody></table>\n")

  sb.write_string(
    "<h2>1. Empirical Mode Decomposition</h2>\n<div class=\"panel\">\n",
  )
  sb.write_string(imf_svg)
  sb.write_string("</div>\n")

  sb.write_string(
    "<h2>2. Hilbert-Huang Time-Frequency Spectrum</h2>\n<div class=\"panel\">\n",
  )
  sb.write_string(hht_svg)
  sb.write_string("</div>\n")

  sb.write_string("</body>\n</html>\n")
  Ok(sb.to_string())
}
