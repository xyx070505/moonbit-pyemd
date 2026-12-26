#!/usr/bin/env python3
"""Measure 5-run median Release wall-clock timings of cmd/main and cmd/bearing_fault
across JS (Node.js), Wasm-GC (moonrun), and Native backends."""

from __future__ import annotations

import json
import os
import statistics
import subprocess
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

WORKLOADS = [
    ("main", "cmd/main (512-pt chirp_combo EMD + HHT + SHA-256 audit)"),
    (
        "bearing_fault",
        "cmd/bearing_fault (512-pt bearing_fault 16-trial EEMD + Hilbert envelope demodulation)",
    ),
]


def artifact_cmd(demo: str, target: str) -> list[str]:
    if target == "js":
        p = ROOT / "_build" / "js" / "release" / "build" / "cmd" / demo / f"{demo}.js"
        if not p.is_file():
            raise FileNotFoundError(
                f"Missing JS release artifact {p}; run: moon build --target js --release --deny-warn"
            )
        return ["node", str(p)]
    if target == "wasm-gc":
        p = (
            ROOT
            / "_build"
            / "wasm-gc"
            / "release"
            / "build"
            / "cmd"
            / demo
            / f"{demo}.wasm"
        )
        if not p.is_file():
            raise FileNotFoundError(
                f"Missing Wasm-GC release artifact {p}; run: moon build --target wasm-gc --release --deny-warn"
            )
        return ["moonrun", str(p)]
    if target == "native":
        base_dir = ROOT / "_build" / "native" / "release" / "build" / "cmd" / demo
        candidates = (
            [base_dir / f"{demo}.exe", base_dir / demo]
            if os.name == "nt"
            else [base_dir / f"{demo}.exe", base_dir / demo]
        )
        for cand in candidates:
            if cand.is_file():
                return [str(cand)]
        raise FileNotFoundError(
            f"Missing Native release artifact in {base_dir}; run: moon build --target native --release --deny-warn"
        )
    raise ValueError(f"Unsupported target: {target}")


def run_benchmark(demo: str, label: str, runs: int = 5) -> dict[str, dict[str, float]]:
    print(f"Release benchmark: {label} (median of {runs} runs)")
    stats: dict[str, dict[str, float]] = {}
    for target in ("js", "wasm-gc", "native"):
        cmd = artifact_cmd(demo, target)
        # Warmup + sanity check that JSON output is certified
        warm = subprocess.run(
            cmd,
            cwd=str(ROOT),
            check=True,
            capture_output=True,
            text=True,
            encoding="utf-8",
        )
        lines = [ln.strip() for ln in warm.stdout.splitlines() if ln.strip().startswith("{")]
        assert lines, f"Expected JSON output from {demo} [{target}]"
        payload = json.loads(lines[-1])
        assert payload.get("certified") is True, f"Uncertified output from {demo} [{target}]: {payload}"

        times_ms: list[float] = []
        for _ in range(runs):
            t0 = time.perf_counter()
            subprocess.run(cmd, cwd=str(ROOT), check=True, capture_output=True)
            times_ms.append((time.perf_counter() - t0) * 1000.0)
        med = statistics.median(times_ms)
        mn = min(times_ms)
        mx = max(times_ms)
        stats[target] = {
            "median_ms": round(med, 2),
            "min_ms": round(mn, 2),
            "max_ms": round(mx, 2),
        }
        print(f"  {target:7s}: median = {med:7.2f} ms (min = {mn:7.2f} ms, max = {mx:7.2f} ms)")
    return stats


def main() -> int:
    summary = {}
    for demo, label in WORKLOADS:
        summary[demo] = run_benchmark(demo, label, runs=5)
    print("\n=== BENCHMARK SUMMARY JSON ===")
    print(json.dumps(summary, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
