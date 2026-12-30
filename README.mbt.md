# MoonBit PyEMD (`xyx070505/pyemd`) — Executable Public API Guide

Clean-room pure MoonBit 1.0 (`moonc >= 1.0.0-rc3`) port of [`laszukdawid/PyEMD`](https://github.com/laszukdawid/PyEMD) (Apache-2.0) published on [mooncakes.io](https://mooncakes.io/docs/xyx070505/pyemd).

```bash
moon add xyx070505/pyemd
```

| Feature | Public API | Verified Targets |
|---|---|---|
| Extrema & Rilling Mirror Boundaries | `find_extrema`, `extract_extrema_points`, `prepare_envelope_points` | `js`, `wasm-gc`, `native` |
| Envelope Splines (`NotAKnot`, `Natural`, `Akima`, `Linear`) | `fit_cubic_spline`, `CubicSpline::eval`, `CubicSpline::eval_array` | `js`, `wasm-gc`, `native` |
| Adaptive Decomposition (`EMD`, `EEMD`, `CEEMDAN`) | `emd`, `eemd`, `ceemdan`, `reconstruct_selected` | `js`, `wasm-gc`, `native` |
| Hilbert-Huang Transform & Envelope Demodulation | `fft_complex`, `ifft_complex`, `hilbert_analytic`, `envelope_spectrum`, `hilbert_huang_transform` | `js`, `wasm-gc`, `native` |
| Fail-Closed I/O, Audit, Diff & Offline Visualization | `parse_timeseries_bytes`, `parse_timeseries`, `audit`, `diff_results`, `render_decomposition_svg`, `render_hilbert_svg`, `render_html_report` | `js`, `wasm-gc`, `native` |

All code examples below are executable MoonBit documentation tests (`mbt check`) compiled and executed automatically by `moon test` (debug and `--release`) across JavaScript (`js`), WebAssembly GC (`wasm-gc`), and Native (`native`).

## 1. Empirical Mode Decomposition (`emd`), Audit Certificate, and Hilbert-Huang Transform (`HHT`)

```mbt check
///|
test "readme emd, independent audit certificate, and hht" {
  let ts = @pyemd.generate_signal("two_tone", sample_rate_hz=256.0, samples=256).unwrap()
  let res = @pyemd.emd(ts.values, time=Some(ts.time)).unwrap()
  assert_true(res.imfs.length() >= 2)

  let cert = @pyemd.audit(res).unwrap()
  assert_true(cert.certified)
  assert_true(cert.max_abs_reconstruction_error < 1.0e-12)
  assert_true(cert.residue_is_monotonic)
  assert_eq(cert.digest_sha256_hex.length(), 64)

  let hht = @pyemd.hilbert_huang_transform(res, n_freq_bins=32, n_time_bins=32).unwrap()
  assert_true((hht.modes[0].mean_freq_hz - 25.0).abs() < 2.0)
  assert_true((hht.modes[1].mean_freq_hz - 5.0).abs() < 1.5)
}
```

## 2. Deterministic EEMD & CEEMDAN with Fixed SplitMix64 Seed

```mbt check
///|
test "readme deterministic eemd and ceemdan exact reconstruction" {
  let ts = @pyemd.generate_signal(
    "mode_mixing",
    sample_rate_hz=256.0,
    samples=192,
  ).unwrap()

  let eemd_cfg : @pyemd.EemdConfig = {
    emd: { ..@pyemd.EmdConfig::default(), max_imf: 3, },
    trials: 8,
    noise_width: 0.06,
    seed: 20261225UL,
  }
  let e1 = @pyemd.eemd(ts.values, time=Some(ts.time), config=eemd_cfg).unwrap()
  let e2 = @pyemd.eemd(ts.values, time=Some(ts.time), config=eemd_cfg).unwrap()
  let d = @pyemd.diff_results(e1, e2, tolerance=0.0).unwrap()
  assert_true(d.passed)

  let ceemdan_cfg : @pyemd.CeemdanConfig = {
    emd: { ..@pyemd.EmdConfig::default(), max_imf: 3, },
    trials: 8,
    epsilon: 0.015,
    seed: 20261225UL,
  }
  let c = @pyemd.ceemdan(ts.values, time=Some(ts.time), config=ceemdan_cfg).unwrap()
  let cert = @pyemd.audit(c, thresholds={
    ..@pyemd.AuditThresholds::default(),
    require_monotonic_residue: false,
    max_orthogonality_index: 0.5,
  }).unwrap()
  assert_true(cert.certified)
  assert_true(cert.max_abs_reconstruction_error < 1.0e-12)
}
```

## 3. Rilling Stopping Criterion & Custom Spline Envelopes (`NotAKnot`, `Natural`, `Akima`, `PiecewiseLinear`)

```mbt check
///|
test "readme rilling stopping and spline envelope options" {
  let ts = @pyemd.generate_signal(
    "chirp_combo",
    sample_rate_hz=256.0,
    samples=256,
  ).unwrap()
  let cfg = @pyemd.EmdConfig::rilling(
    theta1=0.05,
    theta2=0.5,
    alpha=0.05,
    spline_kind=Akima,
  )
  let res = @pyemd.emd(ts.values, time=Some(ts.time), config=cfg).unwrap()
  let cert = @pyemd.audit(res, thresholds={
    ..@pyemd.AuditThresholds::default(),
    max_orthogonality_index: 0.5,
  }).unwrap()
  assert_true(cert.certified)
  assert_true(cert.max_abs_reconstruction_error < 1.0e-12)
}
```

## 4. Fail-Closed Time-Series Parser, Time-Unit Invariance (`s` vs `ms`), and Snapshot Diff Gate

```mbt check
///|
test "readme fail-closed parser, time-unit invariance, and diff gate" {
  let base = @pyemd.generate_signal(
    "two_tone",
    sample_rate_hz=256.0,
    samples=128,
  ).unwrap()
  let csv_ms = @pyemd.format_timeseries_csv(base, output_unit="ms").unwrap()
  let parsed_ms = @pyemd.parse_timeseries(csv_ms).unwrap()

  let r_base = @pyemd.emd(base.values, time=Some(base.time)).unwrap()
  let r_ms = @pyemd.emd(parsed_ms.values, time=Some(parsed_ms.time)).unwrap()
  let diff = @pyemd.diff_results(r_base, r_ms, tolerance=1.0e-11).unwrap()
  assert_true(diff.passed)

  // Unknown semantic directives fail closed with 1-based line number
  assert_true(
    @pyemd.parse_timeseries("# UNIT: ms\n0,1\n1,-1\n2,1\n3,-1\n") is Err(_),
  )
}
```

## 5. Pure MoonBit Offline SVG & HTML5 Report Generation

```mbt check
///|
test "readme offline svg and html report export" {
  let ts = @pyemd.generate_signal(
    "bearing_fault",
    sample_rate_hz=256.0,
    samples=256,
  ).unwrap()
  let res = @pyemd.emd(ts.values, time=Some(ts.time)).unwrap()
  let cert = @pyemd.audit(res).unwrap()
  let hht = @pyemd.hilbert_huang_transform(res, n_freq_bins=32, n_time_bins=32).unwrap()

  let imf_svg = @pyemd.render_decomposition_svg(
    res,
    cert,
    title="Bearing Fault EMD",
  ).unwrap()
  let hht_svg = @pyemd.render_hilbert_svg(hht, title="Bearing Fault HHT").unwrap()
  let html = @pyemd.render_html_report(
    res,
    cert,
    hht,
    title="Bearing Fault Full Report",
  ).unwrap()

  assert_true(imf_svg.has_prefix("<svg "))
  assert_true(hht_svg.has_prefix("<svg "))
  assert_true(html.has_prefix("<!DOCTYPE html>"))
  assert_true(html.contains("CERTIFIED"))
}
```

## 6. Pure MoonBit UTF-16 BOM Decoding, Selective IMF Reconstruction & Envelope Demodulation

```mbt check
///|
test "readme utf16 bytes, selective reconstruction, and envelope spectrum" {
  let ts = @pyemd.generate_signal(
    "bearing_fault",
    sample_rate_hz=256.0,
    samples=256,
  ).unwrap()
  let csv_sample = @pyemd.format_timeseries_csv(ts, output_unit="sample").unwrap()
  let le_bytes : Array[Byte] = [b'\xFF', b'\xFE']
  for ch in csv_sample {
    let c = ch.to_int()
    le_bytes.push((c & 0xFF).to_byte())
    le_bytes.push(((c >> 8) & 0xFF).to_byte())
  }
  let parsed = @pyemd.parse_timeseries_bytes(Bytes::from_array(le_bytes)).unwrap()
  let res = @pyemd.emd(parsed.values, time=Some(parsed.time)).unwrap()

  let all_idx = Array::makei(res.imfs.length(), fn(i) { i })
  let detrended = @pyemd.reconstruct_selected(
    res,
    all_idx,
    include_residue=false,
  ).unwrap()
  assert_eq(detrended.length(), ts.values.length())

  let (freqs, mags) = @pyemd.envelope_spectrum(
    res.imfs[0],
    sample_rate_hz=parsed.sample_rate_hz,
  ).unwrap()
  assert_eq(freqs.length(), 129)
  assert_eq(mags.length(), 129)
}
```
