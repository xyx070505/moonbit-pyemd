#!/usr/bin/env python3
"""Offline cross-verification against upstream `laszukdawid/PyEMD` (`pip install EMD-signal`).

External upstream PyEMD runs strictly offline in `verification/` and GitHub Actions CI —
it is never bundled, imported, or linked into the MoonBit package.
"""

from __future__ import annotations

import argparse
import json
import os
import subprocess
import sys
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[1]
JS_BUNDLE = ROOT / "_build" / "js" / "release" / "build" / "js" / "js.js"


def call_moonbit(fn_name: str, args: list) -> dict:
    script = (
        f"const m = require({json.dumps(str(JS_BUNDLE))});"
        f"const args = JSON.parse(process.env.PYEMD_ARGS);"
        f"process.stdout.write(m[{json.dumps(fn_name)}](...args));"
    )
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


def pearson_corr(a: np.ndarray, b: np.ndarray) -> float:
    a0 = a - np.mean(a)
    b0 = b - np.mean(b)
    denom = float(np.linalg.norm(a0) * np.linalg.norm(b0))
    if denom < 1e-15:
        return 1.0 if float(np.linalg.norm(a - b)) < 1e-12 else 0.0
    return float(np.dot(a0, b0) / denom)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--strict",
        action="store_true",
        help="Fail if upstream PyEMD (`EMD-signal`) is not installed (enabled in CI).",
    )
    args = parser.parse_args()

    try:
        from PyEMD import CEEMDAN, EEMD, EMD
    except ImportError:
        if args.strict:
            print("ERROR: upstream PyEMD (`EMD-signal`) is not installed in --strict mode.", file=sys.stderr)
            return 1
        print("SKIP: upstream PyEMD (`EMD-signal`) not installed locally; run `pip install EMD-signal` or CI.")
        return 0

    assert JS_BUNDLE.is_file(), f"Missing release JS bundle {JS_BUNDLE}"

    # 1. Standard EMD cross-check on two_tone and chirp_combo
    for sig_name in ("two_tone", "chirp_combo", "pure_cosine"):
        mb = call_moonbit(
            "run_decompose_signal_json",
            ["emd", sig_name, 256.0, 512, "not_a_knot", "mirror", -1, 1, 0.05, 0.005, "", False, 0, 0, "simple"],
        )
        assert mb["ok"] is True
        t = np.asarray(mb["result"]["time"], dtype=np.float64)
        s = np.asarray(mb["result"]["signal"], dtype=np.float64)
        mb_imfs = [np.asarray(c, dtype=np.float64) for c in mb["result"]["imfs"]]
        mb_res = np.asarray(mb["result"]["residue"], dtype=np.float64)

        py_emd = EMD(spline_kind="cubic")
        py_all = py_emd.emd(s, t)
        if py_all.ndim == 1:
            py_all = py_all[np.newaxis, :]
        if py_all.shape[0] == 1:
            py_imfs = [py_all[0]]
            py_res = s - py_all[0]
        else:
            py_imfs = [py_all[k] for k in range(py_all.shape[0] - 1)]
            py_res = py_all[-1]

        # Compare primary modes (IMF 0 correlation > 0.98 on well-separated benchmarks)
        corr0 = pearson_corr(mb_imfs[0], py_imfs[0])
        rec_mb = float(np.max(np.abs(np.sum(mb_imfs, axis=0) + mb_res - s)))
        rec_py = float(np.max(np.abs(np.sum(py_all, axis=0) - s)))
        print(
            f"[PASS] EMD '{sig_name:11s}' vs upstream PyEMD | mb_imfs={len(mb_imfs)}, py_imfs={len(py_imfs)} "
            f"| corr(IMF0)={corr0:.6f} | rec_mb={rec_mb:.2e} vs rec_py={rec_py:.2e}"
        )
        assert corr0 > 0.98, f"Low IMF0 correlation on {sig_name}: {corr0}"
        assert rec_mb < 1e-12

        if sig_name in ("two_tone", "chirp_combo") and len(mb_imfs) >= 2 and len(py_imfs) >= 2:
            corr1 = pearson_corr(mb_imfs[1], py_imfs[1])
            corr_r = pearson_corr(mb_res, py_res)
            print(f"       IMF1 corr={corr1:.6f} | Residue corr={corr_r:.6f}")
            assert corr1 > 0.98, f"Low IMF1 correlation on {sig_name}: {corr1}"

    # 2. EEMD cross-check on two_tone
    # Note: Wu & Huang (2009) and moonbit-pyemd scale white noise by signal std (`noise_width * std(S)`),
    # whereas upstream `PyEMD.EEMD` scales by peak-to-peak range (`noise_width * (max(S) - min(S))`).
    # Match the physical injected Gaussian noise standard deviation for an apples-to-apples comparison.
    mb_noise_width = 0.04
    mb_eemd = call_moonbit(
        "run_decompose_signal_json",
        ["eemd", "two_tone", 256.0, 256, "not_a_knot", "mirror", 3, 25, mb_noise_width, 0.005, "20261225", False, 0, 0, "simple"],
    )
    t = np.asarray(mb_eemd["result"]["time"], dtype=np.float64)
    s = np.asarray(mb_eemd["result"]["signal"], dtype=np.float64)
    sig_range = float(np.max(s) - np.min(s))
    py_noise_width = mb_noise_width * float(np.std(s)) / sig_range
    py_eemd = EEMD(trials=25, noise_width=py_noise_width, parallel=False)
    py_eemd.noise_seed(20261225)
    py_e_imfs = py_eemd.eemd(s, t, max_imf=3)
    corr_e0 = pearson_corr(np.asarray(mb_eemd["result"]["imfs"][0]), py_e_imfs[0])
    print(f"[PASS] EEMD 'two_tone' vs upstream PyEMD (matched noise std) | corr(IMF0)={corr_e0:.6f}")
    assert corr_e0 > 0.98

    # 3. CEEMDAN cross-check on two_tone
    mb_ce = call_moonbit(
        "run_decompose_signal_json",
        ["ceemdan", "two_tone", 256.0, 256, "not_a_knot", "mirror", 3, 20, 0.05, 0.005, "20261225", False, 0, 0, "simple"],
    )
    py_ce = CEEMDAN(trials=20, epsilon=0.005, parallel=False)
    py_ce.noise_seed(20261225)
    py_c_imfs = py_ce.ceemdan(s, t, max_imf=3)
    corr_c0 = pearson_corr(np.asarray(mb_ce["result"]["imfs"][0]), py_c_imfs[0])
    print(f"[PASS] CEEMDAN 'two_tone' vs upstream PyEMD | corr(IMF0)={corr_c0:.6f}")
    assert corr_c0 > 0.95

    print("PASS Upstream laszukdawid/PyEMD cross-verification passed!")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
