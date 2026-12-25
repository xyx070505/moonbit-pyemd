///|
test "parser supports UTF-8 BOM, CRLF, TSV, Fortran D-exponents, 1-col, and JSON" {
  let bom_crlf = "\u{FEFF}# LABEL: bom_demo\r\n# TIME_UNIT: s\r\ntime,value\r\n0.0,1.0D0\r\n0.25,2.5d-1\r\n0.5,-1.0D0\r\n0.75,0.0\r\n"
  let ts = @pyemd.parse_timeseries(bom_crlf).unwrap()
  assert_eq(ts.label, "bom_demo")
  assert_eq(ts.values.length(), 4)
  assert_true((ts.values[0] - 1.0).abs() < 1.0e-12)
  assert_true((ts.values[1] - 0.25).abs() < 1.0e-12)

  // TSV with 1-col values and SAMPLE_RATE directive
  let tsv = "# SAMPLE_RATE: 100\nvalue\n1.0\n-1.0\n1.0\n-1.0\n"
  let ts1 = @pyemd.parse_timeseries(tsv).unwrap()
  assert_true((ts1.sample_rate_hz - 100.0).abs() < 1.0e-12)
  assert_true((ts1.time[2] - 0.02).abs() < 1.0e-12)

  // JSON with ms units
  let js = "{\"label\":\"json_ms\",\"time_unit\":\"ms\",\"time\":[0,10,20,30],\"values\":[1.0,-1.0,1.0,-1.0]}"
  let tsj = @pyemd.parse_timeseries(js).unwrap()
  assert_eq(tsj.label, "json_ms")
  assert_true((tsj.time[3] - 0.03).abs() < 1.0e-12)
}

///|
test "physical time-unit invariance: s, ms, us, min, and sample produce identical IMFs and HHT frequencies" {
  let base = @pyemd.generate_signal(
    "two_tone",
    sample_rate_hz=256.0,
    samples=128,
  ).unwrap()
  let res_base = @pyemd.emd(base.values, time=Some(base.time)).unwrap()
  let hht_base = @pyemd.hilbert_huang_transform(res_base).unwrap()

  for unit in ["s", "ms", "us", "min", "sample"] {
    let csv = @pyemd.format_timeseries_csv(base, output_unit=unit).unwrap()
    let parsed = @pyemd.parse_timeseries(csv, default_sample_rate_hz=256.0).unwrap()
    assert_true(max_abs_diff(parsed.time, base.time) < 1.0e-12)
    assert_true(max_abs_diff(parsed.values, base.values) < 1.0e-12)

    let res_u = @pyemd.emd(parsed.values, time=Some(parsed.time)).unwrap()
    let diff = @pyemd.diff_results(res_base, res_u, tolerance=1.0e-11).unwrap()
    assert_true(diff.passed)

    let hht_u = @pyemd.hilbert_huang_transform(res_u).unwrap()
    for k in 0..<hht_base.modes.length() {
      assert_true(
        (hht_base.modes[k].mean_freq_hz - hht_u.modes[k].mean_freq_hz).abs() <
        1.0e-10,
      )
    }
  }
}

///|
test "parser fails closed with 1-based line diagnostics on semantic directives, NaN, non-monotonic time, and U+FFFD" {
  // Unknown semantic directives must NEVER be silently ignored
  for
    bad_dir in [
      "# UNIT: ms", "# SCALE: 2.0", "# MODE: fast", "# ENDIAN: little",
    ] {
    let txt = bad_dir + "\n0,1\n1,2\n2,1\n3,0\n"
    match @pyemd.parse_timeseries(txt) {
      Err(ParseError(line, _)) => assert_eq(line, 1)
      _ => abort("Expected ParseError at line 1 for " + bad_dir)
    }
  }

  // NaN on line 4
  let nan_csv = "time,value\n0.0,1.0\n0.1,2.0\n0.2,NaN\n0.3,1.0\n"
  match @pyemd.parse_timeseries(nan_csv) {
    Err(ParseError(line, _)) => assert_eq(line, 4)
    _ => abort("Expected ParseError at line 4 for NaN")
  }

  // Non-monotonic time on line 4
  let non_mono = "time,value\n0.0,1.0\n0.5,2.0\n0.5,1.0\n1.0,0.0\n"
  match @pyemd.parse_timeseries(non_mono) {
    Err(NonMonotonicTime(line, _, _)) => assert_eq(line, 4)
    _ => abort("Expected NonMonotonicTime at line 4")
  }

  // U+FFFD replacement character rejected
  assert_true(@pyemd.parse_timeseries("0,1\n1,\u{FFFD}\n2,1\n3,0\n") is Err(_))

  // Unknown JSON semantic field rejected
  assert_true(
    @pyemd.parse_timeseries("{\"values\":[1,2,1,2],\"scale\":10}") is Err(_),
  )
}

///|
test "decompose snapshot JSON round-trips with zero drift" {
  let ts = @pyemd.generate_signal("two_tone", sample_rate_hz=256.0, samples=128).unwrap()
  let res = @pyemd.emd(ts.values, time=Some(ts.time)).unwrap()
  let json_text = ToJson::to_json(res).stringify()
  let parsed = @pyemd.parse_decompose_snapshot_json(json_text).unwrap()
  let diff = @pyemd.diff_results(res, parsed, tolerance=1.0e-12).unwrap()
  assert_true(diff.passed)
}

///|
test "render_decomposition_svg, render_hilbert_svg, and render_html_report escape XML and produce offline output" {
  let ts = @pyemd.generate_signal(
    "bearing_fault",
    sample_rate_hz=256.0,
    samples=256,
  ).unwrap()
  let res = @pyemd.emd(ts.values, time=Some(ts.time)).unwrap()
  let cert = @pyemd.audit(res).unwrap()
  let hht = @pyemd.hilbert_huang_transform(res, n_freq_bins=32, n_time_bins=32).unwrap()

  let title = "Bearing <Fault> & \"Audit\""
  let svg = @pyemd.render_decomposition_svg(res, cert, title~).unwrap()
  assert_true(svg.has_prefix("<svg "))
  assert_true(svg.contains("</svg>"))
  assert_true(svg.contains("Bearing &lt;Fault&gt; &amp; &quot;Audit&quot;"))
  assert_true(svg.contains("AUDIT CERTIFIED"))

  let hht_svg = @pyemd.render_hilbert_svg(hht, title="HHT <Spectrum>").unwrap()
  assert_true(hht_svg.has_prefix("<svg "))
  assert_true(hht_svg.contains("HHT &lt;Spectrum&gt;"))
  assert_true(hht_svg.contains("Marginal h(f)"))

  let html = @pyemd.render_html_report(res, cert, hht, title~).unwrap()
  assert_true(html.has_prefix("<!DOCTYPE html>"))
  assert_true(html.contains("</html>"))
  assert_true(html.contains("CERTIFIED"))
  assert_false(html.contains("<script"))
  assert_false(html.contains("https://"))
}
