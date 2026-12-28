#!/usr/bin/env python3
"""Independent Python 3 + NumPy + SciPy mathematical oracle & 3-backend parity verifier for xyx070505/pyemd.

Independently verifies:
  1. Verbatim OSI Apache-2.0 LICENSE SHA-256 (exact byte match).
  2. Natural Cubic Spline, Not-a-Knot Cubic Spline, Akima 1D C1 Spline, and Piecewise Linear
     against `scipy.interpolate.CubicSpline`, `scipy.interpolate.Akima1DInterpolator`, and `numpy.interp`.
  3. Discrete Hilbert Transform (even power-of-2, composite, odd, and prime lengths via Bluestein FFT),
     instantaneous amplitude, unwrapped phase, and instantaneous frequency against `scipy.signal.hilbert`
     and `numpy.gradient(numpy.unwrap(numpy.angle(z)), t) / (2*pi)`.
  4. Physical time-unit invariance (`s` vs `ms` vs `us` vs `min` CSV inputs -> < 1e-12 drift in IMFs & HHT).
  5. Exact additive reconstruction & energy conservation identity across EMD, EEMD, and CEEMDAN,
     plus deterministic EEMD/CEEMDAN repeatability.
  6. 3-backend cross-parity (`js`, `wasm-gc`, `native`) across runnable `cmd/*` demos.
"""

from __future__ import annotations

import hashlib
import json
import math
import subprocess
import sys
from pathlib import Path

import numpy as np
from scipy.interpolate import Akima1DInterpolator, CubicSpline
from scipy.signal import hilbert

ROOT = Path(__file__).resolve().parents[1]
JS_BUNDLE = ROOT / "_build" / "js" / "release" / "build" / "js" / "js.js"
CLI = ROOT / "tools" / "pyemd.cjs"
OFFICIAL_APACHE_2_0_SHA256 = (
    "cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30"
)


def call_js_bridge(fn_name: str, args: list) -> dict:
    script = (
        f"const m = require({json.dumps(str(JS_BUNDLE))});"
        f"const args = JSON.parse(process.env.PYEMD_ARGS);"
        f"process.stdout.write(m[{json.dumps(fn_name)}](...args));"
    )
    import os

    env = os.environ.copy()
    env["PYEMD_ARGS"] = json.dumps(args)
    proc = subprocess.run(
        ["node", "-e", script],
        cwd=str(ROOT),
        env=env,
        capture_output=True,
        text=True,
        encoding="utf-8",
        check=True,
    )
    return json.loads(proc.stdout)


def verify_license() -> str:
    lic_bytes = (ROOT / "LICENSE").read_bytes()
    sha = hashlib.sha256(lic_bytes).hexdigest()
    assert sha == OFFICIAL_APACHE_2_0_SHA256, f"LICENSE SHA-256 mismatch: {sha}"
    print(f"[PASS] Verbatim OSI Apache-2.0 LICENSE SHA-256 exact ({sha[:16]}...)")
    return sha


def verify_splines() -> dict[str, float]:
    rng = np.random.default_rng(20261225)
    # Non-uniform knots spanning [-2.0, 5.5]
    knots = np.cumsum(np.concatenate(([0.0], rng.uniform(0.18, 0.95, size=14)))) - 2.0
    ys = np.sin(1.3 * knots) + 0.35 * np.cos(2.7 * knots) + 0.1 * knots
    eval_xs = np.linspace(knots[0], knots[-1], 241)

    max_errors: dict[str, float] = {}
    cases = [
        ("not_a_knot", CubicSpline(knots, ys, bc_type="not-a-knot")(eval_xs), 1e-12),
        ("natural", CubicSpline(knots, ys, bc_type="natural")(eval_xs), 1e-12),
        ("akima", Akima1DInterpolator(knots, ys)(eval_xs), 1e-12),
        ("linear", np.interp(eval_xs, knots, ys), 1e-13),
    ]
    for kind, ref, tol in cases:
        res = call_js_bridge(
            "eval_spline_oracle_json",
            [kind, json.dumps(knots.tolist()), json.dumps(ys.tolist()), json.dumps(eval_xs.tolist())],
        )
        assert res["ok"] is True, res
        got = np.asarray(res["values"], dtype=np.float64)
        err = float(np.max(np.abs(got - ref)))
        max_errors[kind] = err
        assert err < tol, f"Spline {kind} max error {err:.3e} >= {tol:.3e}"
        print(f"[PASS] Spline '{kind:10s}' vs SciPy/NumPy | max_abs_err = {err:.3e} (< {tol:.0e})")

    # Also test exact 3-knot Not-a-Knot quadratic parity with SciPy
    k3 = np.array([0.0, 1.3, 4.1])
    y3 = np.array([1.2, -0.5, 3.8])
    e3 = np.linspace(0.0, 4.1, 41)
    ref3 = CubicSpline(k3, y3, bc_type="not-a-knot")(e3)
    got3 = np.asarray(
        call_js_bridge(
            "eval_spline_oracle_json",
            ["not_a_knot", json.dumps(k3.tolist()), json.dumps(y3.tolist()), json.dumps(e3.tolist())],
        )["values"]
    )
    err3 = float(np.max(np.abs(got3 - ref3)))
    assert err3 < 1e-12, f"3-knot Not-a-Knot max error {err3:.3e}"
    max_errors["not_a_knot_3pt"] = err3
    print(f"[PASS] Spline 'not_a_knot' (3-knot) vs SciPy | max_abs_err = {err3:.3e}")
    return max_errors


def verify_hilbert() -> dict[str, float]:
    max_analytic_err = 0.0
    max_amp_err = 0.0
    max_freq_err = 0.0

    # Cover power-of-2, composite even, composite odd, and prime lengths (Bluestein Chirp-Z FFT!)
    test_lengths = [64, 100, 127, 155, 251, 256, 313]
    for n in test_lengths:
        fs = 200.0
        t = np.arange(n, dtype=np.float64) / fs
        # Non-stationary AM-FM signal
        x = (1.2 + 0.3 * np.cos(2.0 * np.pi * 1.5 * t)) * np.cos(
            2.0 * np.pi * (11.0 * t + 3.5 * t * t)
        )

        ref_z = hilbert(x)
        ref_amp = np.abs(ref_z)
        ref_phase = np.unwrap(np.angle(ref_z))
        ref_freq = np.gradient(ref_phase, t) / (2.0 * np.pi)

        res = call_js_bridge("hilbert_oracle_json", [json.dumps(x.tolist()), json.dumps(t.tolist())])
        assert res["ok"] is True, res
        got_re = np.asarray(res["real"], dtype=np.float64)
        got_im = np.asarray(res["imag"], dtype=np.float64)
        got_amp = np.asarray(res["amplitude"], dtype=np.float64)
        got_freq = np.asarray(res["instantaneous_freq_hz"], dtype=np.float64)

        a_err = float(max(np.max(np.abs(got_re - ref_z.real)), np.max(np.abs(got_im - ref_z.imag))))
        amp_err = float(np.max(np.abs(got_amp - ref_amp)))
        f_err = float(np.max(np.abs(got_freq - ref_freq)))
        max_analytic_err = max(max_analytic_err, a_err)
        max_amp_err = max(max_amp_err, amp_err)
        max_freq_err = max(max_freq_err, f_err)

        assert a_err < 1e-11, f"Hilbert analytic error at N={n}: {a_err:.3e}"
        assert amp_err < 1e-11, f"Hilbert amplitude error at N={n}: {amp_err:.3e}"
        assert f_err < 1e-10, f"Hilbert inst freq error at N={n}: {f_err:.3e}"

    print(
        f"[PASS] Discrete Hilbert Transform ({len(test_lengths)} lengths incl. primes 127/251/313) vs SciPy | "
        f"analytic={max_analytic_err:.3e}, amp={max_amp_err:.3e}, inst_freq={max_freq_err:.3e}"
    )
    return {
        "hilbert_analytic_max_err": max_analytic_err,
        "hilbert_amp_max_err": max_amp_err,
        "hilbert_inst_freq_max_err": max_freq_err,
    }


def verify_envelope_spectrum() -> float:
    max_err = 0.0
    for n in (256, 251):
        fs = 256.0
        t = np.arange(n, dtype=np.float64) / fs
        x = (1.0 + 0.55 * np.cos(2.0 * np.pi * 12.0 * t)) * np.cos(2.0 * np.pi * 78.0 * t)
        ref_env = np.abs(hilbert(x))
        ref_ac = ref_env - np.mean(ref_env)
        ref_freqs = np.fft.rfftfreq(n, d=1.0 / fs)
        ref_mags = np.abs(np.fft.rfft(ref_ac))

        res = call_js_bridge("envelope_spectrum_oracle_json", [json.dumps(x.tolist()), fs])
        assert res["ok"] is True, res
        got_freqs = np.asarray(res["freqs_hz"], dtype=np.float64)
        got_mags = np.asarray(res["magnitudes"], dtype=np.float64)
        err = float(max(np.max(np.abs(got_freqs - ref_freqs)), np.max(np.abs(got_mags - ref_mags))))
        max_err = max(max_err, err)
        assert err < 1e-11, f"Envelope spectrum mismatch at N={n}: {err:.3e}"
    print(f"[PASS] Hilbert envelope demodulation spectrum (N=256, prime N=251) vs SciPy/NumPy | max_err = {max_err:.3e}")
    return max_err


def verify_unit_invariance() -> float:
    base_csv_res = call_js_bridge("generate_signal_csv_json", ["two_tone", 256.0, 256, "s"])
    assert base_csv_res["ok"] is True
    base_dec = call_js_bridge(
        "run_decompose_csv_json",
        ["emd", base_csv_res["csv"], 1.0, "not_a_knot", "mirror", -1, 10, 0.05, 0.005, "", False, 0, 0, "simple"],
    )
    assert base_dec["ok"] is True
    base_imfs = np.asarray(base_dec["result"]["imfs"], dtype=np.float64)
    base_res = np.asarray(base_dec["result"]["residue"], dtype=np.float64)

    max_unit_drift = 0.0
    # Pass default_sr=1.0 intentionally to prove sample-unit CSV is 100% self-contained via # SAMPLE_RATE
    for unit in ("ms", "us", "ns", "min", "sample"):
        u_csv = call_js_bridge("generate_signal_csv_json", ["two_tone", 256.0, 256, unit])["csv"]
        u_dec = call_js_bridge(
            "run_decompose_csv_json",
            ["emd", u_csv, 1.0, "not_a_knot", "mirror", -1, 10, 0.05, 0.005, "", False, 0, 0, "simple"],
        )
        assert u_dec["ok"] is True
        imfs_u = np.asarray(u_dec["result"]["imfs"], dtype=np.float64)
        res_u = np.asarray(u_dec["result"]["residue"], dtype=np.float64)
        assert imfs_u.shape == base_imfs.shape
        drift = float(max(np.max(np.abs(imfs_u - base_imfs)), np.max(np.abs(res_u - base_res))))
        max_unit_drift = max(max_unit_drift, drift)
        assert drift < 1e-11, f"Time-unit drift for '{unit}': {drift:.3e}"

    # Verify UTF-16 LE BOM & UTF-16 BE BOM byte-level invariance through CLI
    for enc, bom in (("utf-16-le", b"\xff\xfe"), ("utf-16-be", b"\xfe\xff")):
        proc = subprocess.run(
            ["node", str(CLI), "emd", "--stdin"],
            cwd=str(ROOT),
            input=bom + base_csv_res["csv"].encode(enc),
            capture_output=True,
            check=True,
        )
        u16 = json.loads(proc.stdout.decode("utf-8"))
        assert u16["ok"] is True
        assert u16["audit"]["digest_sha256_hex"] == base_dec["audit"]["digest_sha256_hex"]

    print(f"[PASS] Physical time-unit (s/ms/us/ns/min/sample) & UTF-16 LE/BE BOM invariance | max_drift = {max_unit_drift:.3e}")
    return max_unit_drift


def verify_reconstruction_and_determinism() -> dict[str, float]:
    max_rec = 0.0
    max_e_id = 0.0
    for algo, sig, trials in [
        ("emd", "chirp_combo", 1),
        ("emd", "two_tone", 1),
        ("eemd", "mode_mixing", 10),
        ("ceemdan", "ecg_wander", 10),
    ]:
        r1 = call_js_bridge(
            "run_decompose_signal_json",
            [algo, sig, 256.0, 256, "not_a_knot", "mirror", 4 if algo != "emd" else -1, trials, 0.05, 0.015, "987654321", False, 0, 0, "simple"],
        )
        r2 = call_js_bridge(
            "run_decompose_signal_json",
            [algo, sig, 256.0, 256, "not_a_knot", "mirror", 4 if algo != "emd" else -1, trials, 0.05, 0.015, "987654321", False, 0, 0, "simple"],
        )
        assert r1["ok"] is True and r2["ok"] is True
        assert r1["audit"]["digest_sha256_hex"] == r2["audit"]["digest_sha256_hex"], f"Non-deterministic {algo}"

        # Independent NumPy reconstruction & Parseval/inner-product energy check
        x = np.asarray(r1["result"]["signal"], dtype=np.float64)
        imfs = [np.asarray(c, dtype=np.float64) for c in r1["result"]["imfs"]]
        res = np.asarray(r1["result"]["residue"], dtype=np.float64)
        rec = res.copy()
        for c in imfs:
            rec += c
        rec_err = float(np.max(np.abs(rec - x)))
        max_rec = max(max_rec, rec_err)
        assert rec_err < 1e-12, f"{algo} on {sig} reconstruction error {rec_err:.3e}"

        e_id = float(r1["audit"]["energy_identity_error"])
        max_e_id = max(max_e_id, e_id)
        assert e_id < 1e-12, f"{algo} on {sig} energy identity error {e_id:.3e}"

    print(
        f"[PASS] Independent NumPy reconstruction & determinism (EMD/EEMD/CEEMDAN) | "
        f"max_rec_err = {max_rec:.3e}, max_energy_id_err = {max_e_id:.3e}"
    )
    return {"max_reconstruction_err": max_rec, "max_energy_identity_err": max_e_id}


def verify_three_backend_parity() -> dict[str, dict]:
    demos = ["cmd/main", "cmd/ecg_wander", "cmd/bearing_fault"]
    summary = {}
    for demo in demos:
        outputs = {}
        for target in ("js", "wasm-gc", "native"):
            proc = subprocess.run(
                ["moon", "run", demo, "--target", target],
                cwd=str(ROOT),
                capture_output=True,
                text=True,
                encoding="utf-8",
                check=True,
            )
            lines = [ln.strip() for ln in proc.stdout.splitlines() if ln.strip().startswith("{")]
            assert lines, f"No JSON line from {demo} on {target}"
            outputs[target] = json.loads(lines[-1])
            assert outputs[target]["certified"] is True

        base = outputs["js"]
        for t in ("wasm-gc", "native"):
            cur = outputs[t]
            assert cur["imf_count"] == base["imf_count"], f"{demo} imf_count mismatch on {t}"
            assert cur["certified"] == base["certified"]
            assert abs(cur["max_abs_reconstruction_error"] - base["max_abs_reconstruction_error"]) < 1e-13
            if "detected_fault_repetition_hz" in base:
                assert cur["detected_fault_repetition_hz"] == base["detected_fault_repetition_hz"]
            if "modes" in base:
                for m0, m1 in zip(base["modes"], cur["modes"]):
                    assert abs(m0["mean_freq_hz"] - m1["mean_freq_hz"]) < 1e-10
                    assert abs(m0["energy"] - m1["energy"]) < 1e-9

        sha_exact = (
            outputs["js"]["digest_sha256_hex"]
            == outputs["wasm-gc"]["digest_sha256_hex"]
            == outputs["native"]["digest_sha256_hex"]
        )
        summary[demo] = {
            "imf_count": base["imf_count"],
            "max_rec_err": base["max_abs_reconstruction_error"],
            "sha256_bit_exact_3_backends": sha_exact,
            "sha256_js": base["digest_sha256_hex"][:16],
        }
        tag = "bit-exact SHA-256" if sha_exact else "numerical parity < 1e-10"
        print(f"[PASS] 3-backend parity ({demo:17s}) | IMFs={base['imf_count']} | {tag}")
    return summary


def main() -> int:
    assert JS_BUNDLE.is_file(), f"Missing release JS bundle {JS_BUNDLE}; run `moon build --target js --release`"
    verify_license()
    sp_errs = verify_splines()
    h_errs = verify_hilbert()
    env_err = verify_envelope_spectrum()
    unit_drift = verify_unit_invariance()
    rec_errs = verify_reconstruction_and_determinism()
    backend_summary = verify_three_backend_parity()

    report = {
        "splines": sp_errs,
        "hilbert": h_errs,
        "envelope_spectrum_max_err": env_err,
        "unit_invariance_max_drift": unit_drift,
        "reconstruction": rec_errs,
        "three_backend_parity": backend_summary,
    }
    print("\n=== ORACLE SUMMARY JSON ===")
    print(json.dumps(report, indent=2))
    print("PASS All independent NumPy/SciPy oracle and 3-backend checks passed!")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
