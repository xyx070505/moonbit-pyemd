# Verification & Empirical Validation Report (`VALIDATION.md`)

This document records the empirically measured verification results for **`moonbit-pyemd`** (`xyx070505/pyemd@0.2.1`) under MoonBit `moonc v1.0.0-rc3+59b6157b9` (`moonc >= 1.0.0-rc3`, `moon 0.1.20261218`, `moonrun 0.1.20261218`), Python `3.13.9` (`numpy 2.5.1`, `scipy 1.18.1`), and Node.js `v24.18.0`.

---

## 1. Independent Python + NumPy / SciPy Mathematical Oracle (`verification/verify_oracle.py`)

External Python/SciPy reference engines run **strictly offline** in `verification/` and GitHub Actions CI and are never bundled into the MoonBit package.

| Verification Target | Reference Oracle | Test Coverage | Measured Max Error | Gate Threshold | Status |
|---|---|---|---|---|---|
| **Not-a-Knot Cubic Spline** | `scipy.interpolate.CubicSpline(..., bc_type="not-a-knot")` | 15 non-uniform knots, 241 eval points | **`6.106e-16`** | `< 1e-12` | PASS |
| **Not-a-Knot Cubic Spline (3-knot)** | `scipy.interpolate.CubicSpline(..., bc_type="not-a-knot")` | 3 non-uniform knots, 41 eval points | **`1.776e-15`** | `< 1e-12` | PASS |
| **Natural Cubic Spline** | `scipy.interpolate.CubicSpline(..., bc_type="natural")` | 15 non-uniform knots, 241 eval points | **`4.441e-16`** | `< 1e-12` | PASS |
| **Akima 1D $C^1$ Spline** | `scipy.interpolate.Akima1DInterpolator` | 15 non-uniform knots, 241 eval points | **`4.996e-16`** | `< 1e-12` | PASS |
| **Piecewise Linear Spline** | `numpy.interp` | 15 non-uniform knots, 241 eval points | **`0.000e+00`** | `< 1e-13` | PASS |
| **Discrete Hilbert Analytic Signal** | `scipy.signal.hilbert` | 7 lengths incl. power-of-2 (`64, 256`), composite (`100, 155`), and primes (`127, 251, 313`) via Bluestein Chirp-Z FFT | **`8.682e-14`** | `< 1e-11` | PASS |
| **Instantaneous Amplitude $|z(t)|$** | `np.abs(scipy.signal.hilbert(x))` | All 7 lengths on AM-FM chirp | **`8.704e-14`** | `< 1e-11` | PASS |
| **Instantaneous Frequency $f(t)$** | `np.gradient(np.unwrap(np.angle(z)), t) / (2*pi)` | All 7 lengths on AM-FM chirp | **`2.260e-12` Hz** | `< 1e-10` Hz | PASS |
| **Hilbert Envelope Spectrum** | `np.abs(np.fft.rfft(np.abs(hilbert(x)) - mean))` | Even (`N=256`) and prime (`N=251`) AM signals | **`7.176e-13`** | `< 1e-11` | PASS |
| **Physical Time-Unit & UTF-16 BOM Invariance** | Identical `two_tone` CSV in `s`, `ms`, `us`, `ns`, `min`, self-contained `sample`, plus UTF-16 LE/BE BOM | Full CSV/Bytes -> parse -> EMD -> HHT pipeline (default `sr=1.0`) | **`4.996e-15`** | `< 1e-11` | PASS |
| **Exact Additive Reconstruction** | Independent NumPy sum $\|\sum_k c_k + r - x\|_\infty$ | `EMD`, `EEMD`, `CEEMDAN` across `chirp_combo`, `two_tone`, `mode_mixing`, `ecg_wander` | **`4.441e-16`** | `< 1e-12` | PASS |
| **Energy Conservation Identity** | $\|x\|^2 = \sum \|c_j\|^2 + 2\sum_{j<k}\langle c_j, c_k\rangle$ | Relative energy residual across EMD/EEMD/CEEMDAN | **`7.415e-16`** | `< 1e-12` | PASS |
| **Verbatim OSI Apache-2.0 LICENSE** | Official OSI SHA-256 | Byte-exact LF file `LICENSE` (11,358 B) | **`cfc7749b...523d30`** | Exact match | PASS |

---

## 2. Three-Backend Test Suite & Cross-Backend Parity (`js`, `wasm-gc`, `native`)

### Unit, Invariant & Executable Documentation Tests (`moon test --deny-warn` & `--release --deny-warn`)

| Backend | Debug (`--deny-warn`) | Release (`--release --deny-warn`) | Core + `README.mbt.md` Doc-Tests | Warnings |
|---|---|---|---|---|
| `js` | **42 / 42** | **42 / 42** | 36 core + 6 doc-tests | 0 (`--deny-warn`) |
| `wasm-gc` | **42 / 42** | **42 / 42** | 36 core + 6 doc-tests | 0 (`--deny-warn`) |
| `native` | **42 / 42** | **42 / 42** | 36 core + 6 doc-tests | 0 (`--deny-warn`) |

### Cross-Backend Demo & Standalone Consumer Parity

| Workload | `js` | `wasm-gc` | `native` | Cross-Backend Consistency |
|---|---|---|---|---|
| `cmd/main` (`chirp_combo` EMD+HHT) | 2 IMFs, `rec_err=4.44e-16`, `IO=0.0224`, `f0=12.27 Hz`, `f1=1.50 Hz`, Certified | 2 IMFs, Certified | 2 IMFs, Certified | Exact IMF count & numerical parity `< 1e-10` |
| `cmd/ecg_wander` (CEEMDAN 16 trials) | 6 IMFs, `rec_err=2.22e-16`, Certified | 6 IMFs, Certified | 6 IMFs, Certified | Exact IMF count & numerical parity `< 1e-10` |
| `cmd/bearing_fault` (EEMD 16 trials) | 5 IMFs, `fault_hz=12.0 Hz`, `rec_err=2.22e-16`, Certified | 5 IMFs, `fault_hz=12.0 Hz`, Certified | 5 IMFs, `fault_hz=12.0 Hz`, `rec_err=4.44e-16`, Certified | Exact `12 Hz` fault recovery & parity `< 1e-10` |
| `examples/public_consumer` (`tools/ci-public-consumer.py`) | 2 IMFs, UTF-16 LE BOM + `reconstruct_selected` + `envelope_spectrum`, Certified, `html=24981 B` | 2 IMFs, Certified, `html=24981 B` | 2 IMFs, Certified, `html=24981 B` | JS & Wasm-GC bit-exact SHA-256 on EMD/EEMD; Native `< 1e-12` (1-ULP platform `libm` trig) |

### Release End-to-End Performance Benchmark (`tools/bench_perf.py`, 5-Run Median under `moonc v1.0.0-rc3`)

Each workload runs a warmup pass (asserting `certified == true`) followed by 5 timed end-to-end Release process executions across `js` (Node.js `v24.18.0`), `wasm-gc` (`moonrun 0.1.20261218`), and `native` release binary:

| Workload | `js` Median (Min) | `wasm-gc` Median (Min) | `native` Median (Min) | Native vs JS Speedup |
|---|---|---|---|---|
| `cmd/main` (512-pt `chirp_combo` EMD + HHT + SHA-256 audit) | `123.37 ms` (`118.63 ms`) | `51.77 ms` (`49.87 ms`) | `36.10 ms` (`25.16 ms`) | **3.42×** |
| `cmd/bearing_fault` (512-pt 16-trial EEMD + Hilbert envelope demodulation) | `310.93 ms` (`283.01 ms`) | `107.14 ms` (`101.78 ms`) | `69.04 ms` (`62.56 ms`) | **4.50×** |

---

## 3. CLI Contract, Package Archive & Upstream PyEMD Verification

- **Node.js CLI Subprocess Contract Suite (`tools/ci-consumers.py`)**: **34 / 34 PASS** covering `signals`, `emd`, `eemd`, `ceemdan`, `hht`, `audit` (normal & `--snapshot`), `diff`, `render-svg` (`--kind imf|hht`), `render-html`, `--stdin` / `-`, `--out --exclusive` atomic hard-link publish & overwrite refusal, exit codes `0` / `2` / `3`, strict UTF-8 rejection of invalid byte sequences, **UTF-16 LE/BE BOM decoding & truncated UTF-16 rejection**, UTF-8 BOM + CRLF handling, fail-closed rejection of unknown semantic directives (`# UNIT: ms` and `# UNIT = ms`), directive-vs-header time-unit conflict rejection, full `--rilling`/`--extrema`/`--max-freq` flag forwarding & conflicting stop-mode rejection, self-contained `sample`-unit CSV roundtrip, and Unicode/space cross-CWD paths.
- **Mooncakes Package Archive & Mutant Gate (`tools/ci-package.py` + `tools/verify-package.py`)**: Real `moon package --list` ZIP verified cleanly with exact OSI Apache-2.0 `LICENSE` SHA-256, verbatim `laszukdawid/PyEMD` (`Copyright 2017 Dawid Laszuk`) attribution in `NOTICE`, `SOURCES.md` included, and `verification/` excluded via `.moonignore`; **10 / 10 adversarial mutants rejected** (`missing-readme`, `altered-license`, `missing-notice`, `credential`, `build-artifact`, `unsafe-path`, `missing-emd`, `stale-hilbert`, `extra-source`, `leaked-verification`).
- **Upstream `laszukdawid/PyEMD` Cross-Verification (`verification/verify_pyemd.py`)**: Compares `emd`, `eemd`, and `ceemdan` directly against `EMD-signal` (`from PyEMD import EMD, EEMD, CEEMDAN`), measuring Pearson correlation **`1.000000`** on `two_tone` / `chirp_combo` / `pure_cosine` EMD, **`0.999678`** on matched physical noise-std EEMD, and **`0.999994`** on CEEMDAN, plus exact additive reconstruction. Executed in `.github/workflows/ci.yml` with `--strict` after `pip install EMD-signal`.
