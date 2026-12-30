# MoonBit PyEMD (`xyx070505/pyemd`)

Clean-room pure MoonBit port of [`laszukdawid/PyEMD`](https://github.com/laszukdawid/PyEMD) (Apache-2.0) for **Empirical Mode Decomposition (`EMD`)**, **Ensemble EMD (`EEMD`)**, **Complete Ensemble EMD with Adaptive Noise (`CEEMDAN`)**, and the **Hilbert-Huang Transform (`HHT`)** (built for MoonBit 1.0).

- **Zero third-party runtime dependencies** (only `moonbitlang/core`), **zero C FFI**.
- **3-backend support**: JavaScript (`js`), WebAssembly GC (`wasm-gc`, preferred target), and Native (`native`), built and verified with `moonc >= 1.0.0-rc3` (`moonc v1.0.0-rc3+59b6157b9`) under `--deny-warn` in both debug and `--release` test modes.
- **Fail-closed engineering**: Pure MoonBit UTF-8 / UTF-16 LE & BE BOM byte decoder (`parse_timeseries_bytes`), 1-based line diagnostics on CSV/TSV/JSON inputs (rejecting unknown `# KEY: VAL` / `# KEY = VAL` directives and header-vs-directive unit conflicts), physical time-unit invariance (`s`, `ms`, `us`, `ns`, `min`, self-contained `sample`), independent conservation & orthogonality audit certificates (`EmdAuditCertificate` with NaN-proof `AuditThresholds::validate`), selective IMF reconstruction (`reconstruct_selected`), Hilbert envelope demodulation (`envelope_spectrum`), regression `diff` gate, and zero-dependency offline **SVG** & **HTML5** visualizers.

> **Published on Mooncakes.io**: [`xyx070505/pyemd@0.2.1`](https://mooncakes.io/docs/xyx070505/pyemd) (`moon add xyx070505/pyemd@0.2.1`) — verified live (`HTTP 200`, `40 PASS / 0 WARN / 0 FAIL`) with green 3-backend debug & `--release` GitHub Actions CI on `moonc >= 1.0.0-rc3` ([Run `52773555984`](https://github.com/xyx070505/moonbit-pyemd/actions/runs/52773555984)).

## Installation

```bash
moon add xyx070505/pyemd
```

---

## Feature Matrix

| Layer | Module(s) | Highlights |
|---|---|---|
| **Extrema & Boundary Extension** | `extrema.mbt` | Strict local maxima/minima with exact flat-plateau midpoint handling, zero-crossings, 3-point parabolic vertex refinement (`parabol`), and Rilling (2003) `Mirror`, `Symmetric`, and `Clamped` boundary extensions. |
| **Envelope Splines** | `spline.mbt` | $O(n)$ tridiagonal `NotAKnot` cubic spline (exact `scipy.interpolate.CubicSpline` parity: `6.11e-16`), `Natural` cubic spline (`4.44e-16`), `Akima` 1D $C^1$ spline (`5.00e-16`), and `PiecewiseLinear` (`0.00e+00`). |
| **Adaptive Decomposition** | `emd.mbt`, `eemd.mbt`, `prng.mbt` | `emd` (Cauchy/SD + scaled variance, Rilling `(theta1, theta2, alpha)`, Huang S-number, `FIXE`), deterministic `eemd` & Torres (2011) `ceemdan` driven by `SplitMix64` + Box-Muller Gaussian white noise with exact additive reconstruction (`<= 4.44e-16`). |
| **Hilbert-Huang Transform** | `hilbert.mbt` | Pure MoonBit Radix-2 + arbitrary-length **Bluestein Chirp-Z FFT** ($O(N \log N)$ for prime/odd/composite $N$), Marple (1999) Discrete Hilbert Transform (`8.68e-14` vs `scipy.signal.hilbert`), phase unwrapping, instantaneous frequency (`2.26e-12` Hz), `envelope_spectrum()` demodulation (`7.18e-13` vs SciPy/NumPy), trapezoidal non-uniform marginal spectrum $h(f)$, and 2D time-frequency matrix $H(f, t)$. |
| **Fail-Closed I/O & Benchmarks** | `parser.mbt`, `signals.mbt` | Pure MoonBit `parse_timeseries_bytes` (UTF-8/BOM + UTF-16 LE/BE BOM), CSV/TSV/JSON parser with CRLF/LF, Fortran `D`-exponents, `# TIME_UNIT`/`# SAMPLE_RATE`/`# LABEL` (`:` or `=`), self-contained `sample` CSV roundtrip, conflict & unknown-directive rejection, plus 8 built-in deterministic benchmark signals. |
| **Audit, Reconstruction & Diff** | `audit.mbt` | Independent `audit()` with `AuditThresholds::validate()` checking additive reconstruction, exact inner-product energy identity, Huang Index of Orthogonality (IO), per-IMF extrema/zero-crossing consistency, residue monotonicity, and FIPS 180-4 SHA-256 digest; `reconstruct_selected()` selective IMF filtering/detrending; `diff_results()` NaN-safe snapshot regression gate. |
| **Offline Visualization & CLI** | `render.mbt`, `js/api.mbt`, `tools/pyemd.cjs` | Pure MoonBit stacked IMF SVG, Hilbert-Huang Viridis heatmap + marginal spectrum SVG, self-contained offline HTML5 report, and Node.js CJS CLI (`emd`, `eemd`, `ceemdan`, `hht`, `audit`, `diff`, `render-svg`, `render-html`) with deterministic exit codes `0`/`2`/`3`. |

---

## Quick Start

### 1. Build, Test (Debug & Release) & Verify (All 3 Backends)

```bash
python3 tools/check-moonc-version.py
moon fmt --check
moon info --target wasm-gc
moon check --target all --deny-warn
moon test --target js --deny-warn
moon test --target wasm-gc --deny-warn
moon test --target native --deny-warn
moon test --target js --release --deny-warn
moon test --target wasm-gc --release --deny-warn
moon test --target native --release --deny-warn
moon build --target js --release --deny-warn
moon build --target wasm-gc --release --deny-warn
moon build --target native --release --deny-warn
```

Executable public API examples are maintained in [README.mbt.md](README.mbt.md) and automatically executed by `moon test`.

### 2. Runnable MoonBit Demos (`cmd/*`)

```bash
# Multi-component linear chirp (4 -> 20 Hz) + 1.5 Hz carrier + quadratic trend
moon run cmd/main --target js

# Biomedical ECG baseline wander & 50 Hz powerline separation via CEEMDAN
moon run cmd/ecg_wander --target wasm-gc

# Rotating bearing 12 Hz fault impulse demodulation via deterministic EEMD + Hilbert envelope
moon run cmd/bearing_fault --target native

# Export self-contained offline HTML5 report (IMFs + Hilbert-Huang spectrum)
moon run cmd/render_report --target wasm-gc > chirp_report.html

# Measure 5-run median Release performance across JS, Wasm-GC, and Native
python3 tools/bench_perf.py
```

### 3. Node.js CLI (`tools/pyemd.cjs`)

```bash
# Decompose CSV with atomic --exclusive JSON snapshot output
node tools/pyemd.cjs emd examples/chirp_combo.csv --out chirp_emd.json --exclusive

# Deterministic CEEMDAN on ECG baseline wander fixture
node tools/pyemd.cjs ceemdan examples/ecg_wander.csv --trials 12 --epsilon 0.015 --max-imf 5

# Compute Hilbert-Huang Transform time-frequency matrix
node tools/pyemd.cjs hht examples/chirp_combo.csv --freq-bins 64 --time-bins 48

# Fail-closed audit gate (exit 0 = certified, exit 3 = gate fail, exit 2 = parse/IO error)
node tools/pyemd.cjs audit examples/two_tone_ms.csv --max-io 0.25

# Snapshot regression diff gate
node tools/pyemd.cjs diff chirp_emd.json chirp_emd.json --tol 1e-12

# Render offline SVG charts and self-contained HTML5 report
node tools/pyemd.cjs render-svg examples/bearing_fault.csv --kind imf --out bearing_imfs.svg --exclusive
node tools/pyemd.cjs render-svg examples/chirp_combo.csv --kind hht --out chirp_hht.svg --exclusive
node tools/pyemd.cjs render-html examples/chirp_combo.csv --out chirp_report.html --exclusive
```

---

## Verification & Documentation

- [README.mbt.md](README.mbt.md): Executable `mbt check` API guide (6 doc-tests verified on JS, Wasm-GC, and Native).
- [VALIDATION.md](VALIDATION.md): Independent Python + NumPy/SciPy oracle measurements, 3-backend parity (debug + `--release`), 34 CLI contract checks, 10 package mutant rejections (incl. `verification/` exclusion), and upstream PyEMD cross-verification protocol.
- [PROPOSAL.md](PROPOSAL.md): Full 8-section MoonBit Hackathon 2026 specification, dated ecosystem overlap receipt, adjacent-package comparison, and conformance scope.
- [SOURCES.md](SOURCES.md): Three-tier provenance and legal isolation matrix.
- [NOTICE](NOTICE) & [LICENSE](LICENSE): Verbatim OSI Apache-2.0 license with upstream `laszukdawid/PyEMD` attribution.
